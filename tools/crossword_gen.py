"""Crossword generator / validator for In-Flight Entertainment.

Source files (all in tools/):
  crossword_words.txt  curated fill vocabulary ([3], [4], [6] sections; 5-letter words come
                       from Data/WordleWords.lua answers minus the [exclude] section)
  crossword_grids.txt  the frozen, filled grids: one puzzle per line, rows joined with '/',
                       '#' = black square. Puzzle numbers follow line order, so only append.
  crossword_clues.txt  original clues, "WORD: clue". A word may have several lines; its
                       uses across the puzzle set cycle through them.

Usage:
  python -I tools/crossword_gen.py fill N [seed]   fill N new grids and append them
  python -I tools/crossword_gen.py need            list grid words that have no clue yet
  python -I tools/crossword_gen.py validate        check everything, write nothing
  python -I tools/crossword_gen.py build           validate, then write Data/Crosswords.lua
"""
import os, random, re, sys, time
from collections import Counter, defaultdict

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
WORDS = os.path.join(HERE, "crossword_words.txt")
GRIDS = os.path.join(HERE, "crossword_grids.txt")
CLUES = os.path.join(HERE, "crossword_clues.txt")
WORDLE = os.path.join(ROOT, "Data", "WordleWords.lua")
OUT = os.path.join(ROOT, "Data", "Crosswords.lua")
MAX_CLUE = 64  # fits the clue bar and the two-line clue list rows
BLACKS = {6: (4, 10), 7: (6, 12), 8: (8, 16)}  # allowed black squares per grid size
BANK_VERSION = 2  # 1 = original 5x5 minis, 2 = 7x7 bank

# Black-square patterns ('.' = white), found by sampling legal symmetric shapes and keeping
# the ones that fill reliably from the clean vocabulary. Left-right mirrors are added
# automatically. Each is checked for legality before use.
TEMPLATES = {
    7: [".....##/.....##/......#/...#.../#....../##...../##.....",
        "##...../##...../#....../...#.../......#/.....##/.....##",
        "....###/.....##/......./...#.../......./##...../###....",
        "###..../##...../......./...#.../......./.....##/....###",
        "#....##/.....##/......./...#.../......./##...../##....#"],
    6: ["##..../#...../....../....../.....#/....##",
        "#...##/#...../....../....../.....#/##...#"],
}
for _ts in TEMPLATES.values():
    for _t in list(_ts):
        _m = "/".join(r[::-1] for r in _t.split("/"))
        if _m not in _ts: _ts.append(_m)
# share of puzzles per size, in fill order
SIZE_CYCLE = [7]


# --------------------------------------------------------------------------- vocabulary
def load_vocab():
    sections, cur = defaultdict(list), None
    for line in open(WORDS, encoding="utf-8"):
        line = line.split("#", 1)[0].strip() if not line.lstrip().startswith("#") else ""
        if not line:
            continue
        m = re.fullmatch(r"\[(\w+)\]", line)
        if m:
            cur = m.group(1); continue
        sections[cur].extend(line.split())
    words = set()
    for key in ("3", "4", "5", "6", "7"):
        for w in sections[key]:
            if len(w) != int(key) or not w.isalpha() or not w.isupper():
                raise SystemExit("bad word in [%s]: %s" % (key, w))
            words.add(w)
    text = open(WORDLE, encoding="utf-8").read()
    answers = text[:text.index("InFlightEntertainment_WordleGuesses")]
    exclude = set(sections["exclude"])
    for w in re.findall(r'"([A-Z]{5})"', answers):
        if w not in exclude:
            words.add(w)
    return words - exclude  # [exclude] applies to every length


# --------------------------------------------------------------------------- grid model
def parse_rows(s):
    rows = s.strip().split("/")
    return rows


def slots(rows):
    """Entries in standard numbering order: list of dicts {num, dir, cells}."""
    h, w = len(rows), len(rows[0])
    white = lambda r, c: 0 <= r < h and 0 <= c < w and rows[r][c] != "#"
    out, num = [], 0
    for r in range(h):
        for c in range(w):
            if not white(r, c):
                continue
            a = not white(r, c - 1) and white(r, c + 1)
            d = not white(r - 1, c) and white(r + 1, c)
            if a or d:
                num += 1
            if a:
                cells, cc = [], c
                while white(r, cc): cells.append((r, cc)); cc += 1
                out.append({"num": num, "dir": "A", "cells": cells})
            if d:
                cells, rr = [], r
                while white(rr, c): cells.append((rr, c)); rr += 1
                out.append({"num": num, "dir": "D", "cells": cells})
    return out


def grid_errors(rows):
    errs = []
    h = len(rows)
    if h not in BLACKS:
        errs.append("size %d" % h)
        return errs
    if any(len(r) != h for r in rows):
        errs.append("not square")
        return errs
    w = h
    for r in range(h):
        for c in range(w):
            if (rows[r][c] == "#") != (rows[h - 1 - r][w - 1 - c] == "#"):
                errs.append("not symmetric at %d,%d" % (r + 1, c + 1))
    # every white run (both directions) must be >= 3 long, so every white cell is in an
    # across and a down entry of legal length
    for r in range(h):
        for run in re.split("#+", rows[r]):
            if 0 < len(run) < 3: errs.append("short across run in row %d" % (r + 1))
    for c in range(w):
        col = "".join(rows[r][c] for r in range(h))
        for run in re.split("#+", col):
            if 0 < len(run) < 3: errs.append("short down run in col %d" % (c + 1))
    whites = [(r, c) for r in range(h) for c in range(w) if rows[r][c] != "#"]
    seen, stack = {whites[0]}, [whites[0]]
    while stack:
        r, c = stack.pop()
        for nr, nc in ((r + 1, c), (r - 1, c), (r, c + 1), (r, c - 1)):
            if 0 <= nr < h and 0 <= nc < w and rows[nr][nc] != "#" and (nr, nc) not in seen:
                seen.add((nr, nc)); stack.append((nr, nc))
    if len(seen) != len(whites):
        errs.append("white squares not connected")
    lo, hi = BLACKS[h]
    nb = sum(r.count("#") for r in rows)
    if not lo <= nb <= hi:
        errs.append("%d black squares (want %d-%d)" % (nb, lo, hi))
    # shape quality: not mostly 3-letter entries, and some long answers
    lens = [len(s["cells"]) for s in slots(rows)]
    if sum(1 for n in lens if n == 3) * 5 > len(lens) * 2:
        errs.append("too many 3-letter entries")
    if sum(1 for n in lens if n >= h - 1) < 4:
        errs.append("too few long entries")
    return errs


def entries(rows):
    res = []
    for s in slots(rows):
        res.append(dict(s, word="".join(rows[r][c] for r, c in s["cells"])))
    return res


# --------------------------------------------------------------------------- filler
class Filler:
    """Backtracking filler with bitset candidate sets and cell-domain propagation.

    Each word of length L has an index; idx[L][i][k] is a bitmask of the words with letter
    k at position i. Every open square keeps a 26-bit letter domain; propagation filters
    each entry's candidates by its squares' domains and narrows the domains in turn,
    until nothing changes. The most constrained entry is filled next."""
    FULL = (1 << 26) - 1

    def __init__(self, vocab, usage, prefer=()):
        self.words = defaultdict(list)
        for w in sorted(vocab):
            self.words[len(w)].append(w)
        self.idx, self.allm = {}, {}
        self.windex = {w: n for ws in self.words.values() for n, w in enumerate(ws)}
        for L, ws in self.words.items():
            t = [[0] * 26 for _ in range(L)]
            for n, w in enumerate(ws):
                bit = 1 << n
                for i, ch in enumerate(w):
                    t[i][ord(ch) - 65] |= bit
            self.idx[L] = t
            self.allm[L] = (1 << len(ws)) - 1
        self.usage, self.prefer = usage, set(prefer)

    @staticmethod
    def bits(x):
        while x:
            low = x & -x
            yield low.bit_length() - 1
            x ^= low

    def propagate(self, sl, dom, used, assigned):
        cands = {}
        changed = True
        while changed:
            changed = False
            for si, s in enumerate(sl):
                if si in assigned: continue
                L = len(s["cells"]); t = self.idx[L]
                cand = self.allm[L] & ~used.get(L, 0)
                for i, cell in enumerate(s["cells"]):
                    d = dom[cell]
                    if d != self.FULL:
                        m = 0
                        for k in self.bits(d): m |= t[i][k]
                        cand &= m
                        if not cand: return None
                cands[si] = cand
                for i, cell in enumerate(s["cells"]):
                    d, nd = dom[cell], 0
                    for k in self.bits(d):
                        if cand & t[i][k]: nd |= 1 << k
                    if nd != d:
                        if not nd: return None
                        dom[cell] = nd; changed = True
        return cands

    def fill(self, template, rng, budget=400, width=25):
        rows0 = parse_rows(template)
        sl = slots(rows0)
        dom0 = {(r, c): self.FULL for r, row in enumerate(rows0) for c, ch in enumerate(row) if ch != "#"}
        self.nodes = 0

        def score(w):  # long answers stay unique across the set; short ones may repeat a little
            pen = 2.0 if len(w) >= 6 else (1.0 if len(w) == 5 else 0.35)
            return rng.random() - pen * self.usage[w] + (0.8 if w in self.prefer and not self.usage[w] else 0)

        def rec(dom, used, assigned):
            self.nodes += 1
            if self.nodes > budget: return None
            cands = self.propagate(sl, dom, used, assigned)
            if cands is None: return None
            if not cands: return dom
            si = min(cands, key=lambda k: bin(cands[k]).count("1"))
            s = sl[si]; L = len(s["cells"])
            ws = [self.words[L][n] for n in self.bits(cands[si])]
            ws.sort(key=score, reverse=True)
            for w in ws[:width]:
                nd = dict(dom)
                for cell, ch in zip(s["cells"], w): nd[cell] = 1 << (ord(ch) - 65)
                nu = dict(used); nu[L] = nu.get(L, 0) | (1 << self.windex[w])
                r = rec(nd, nu, assigned | {si})
                if r is not None: return r
                if self.nodes > budget: return None
            return None

        # a long answer may appear in at most two puzzles of the set
        used0 = {}
        for w, n in self.usage.items():
            if n >= 2 and len(w) >= 6 and w in self.words.get(len(w), ()):
                used0[len(w)] = used0.get(len(w), 0) | (1 << self.windex[w])
        dom = rec(dict(dom0), used0, frozenset())
        if dom is None: return None
        out = []
        for r, row in enumerate(rows0):
            out.append("".join("#" if ch == "#" else chr(65 + (dom[(r, c)].bit_length() - 1)) for c, ch in enumerate(row)))
        ws = [e["word"] for e in entries(out)]
        vocab_ok = all(w in self.words[len(w)] for w in ws)
        if vocab_ok and len(ws) == len(set(ws)):
            return out
        return None


# --------------------------------------------------------------------------- clues
def load_grids():
    if not os.path.exists(GRIDS): return []
    return [parse_rows(l) for l in open(GRIDS, encoding="utf-8") if l.strip()]


def load_clues():
    clues, errs = defaultdict(list), []
    if not os.path.exists(CLUES): return clues, errs
    for n, line in enumerate(open(CLUES, encoding="utf-8"), 1):
        line = line.rstrip("\n")
        if not line.strip() or line.startswith("#"): continue
        m = re.fullmatch(r"([A-Z]{3,8}): (\S.*)", line)
        if not m:
            errs.append("clues line %d malformed: %s" % (n, line)); continue
        clues[m.group(1)].append(m.group(2).strip())
    return clues, errs


def validate(vocab):
    grids = load_grids()
    clues, errs = load_clues()
    uses = Counter()
    puzzles = []
    for i, rows in enumerate(grids, 1):
        tag = "puzzle %d" % i
        ge = grid_errors(rows)
        if ge:
            errs += ["%s: %s" % (tag, e) for e in ge]; continue
        es = entries(rows)
        words = [e["word"] for e in es]
        if len(words) != len(set(words)):
            errs.append("%s: repeated answer %s" % (tag, [w for w, k in Counter(words).items() if k > 1]))
        across, down = [], []
        covered = Counter()
        for e in es:
            w = e["word"]
            for cell in e["cells"]: covered[cell] += 1
            if len(w) < 3: errs.append("%s: short entry %s" % (tag, w))
            if w not in vocab: errs.append("%s: %s is not in the word list" % (tag, w))
            options = clues.get(w)
            if not options:
                errs.append("%s: no clue for %s" % (tag, w)); continue
            clue = options[uses[w] % len(options)]
            uses[w] += 1
            if len(clue) > MAX_CLUE: errs.append("%s: clue too long for %s (%d)" % (tag, w, len(clue)))
            if re.search(r"\b%s\b" % w, clue.upper()): errs.append("%s: clue for %s contains the answer" % (tag, w))
            (across if e["dir"] == "A" else down).append((e["num"], clue, w))
        # every white cell in exactly one across and one down entry
        for r, row in enumerate(rows):
            for c, ch in enumerate(row):
                if ch != "#" and covered[(r, c)] != 2:
                    errs.append("%s: cell %d,%d is in %d entries" % (tag, r + 1, c + 1, covered[(r, c)]))
        # numbering: strictly increasing, starts at 1, no gaps
        nums = sorted({e["num"] for e in es})
        if nums != list(range(1, len(nums) + 1)): errs.append("%s: bad numbering %s" % (tag, nums))
        for lst in (across, down):
            if [n for n, _, _ in lst] != sorted(n for n, _, _ in lst): errs.append("%s: clue order" % tag)
        puzzles.append((rows, across, down))
    for w in clues:
        if w not in vocab: errs.append("clue for unknown word %s" % w)
    return puzzles, errs


def lua_str(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def write_lua(puzzles):
    out = ["-- Crossword puzzles: generated by tools/crossword_gen.py (do not edit by hand).",
           "-- g = rows joined by '/', '#' = black square. a/d = across/down clues in number",
           "-- order as { number, clue, ... }. All clues are original to In-Flight Entertainment.",
           "-- Bump the version whenever the bank changes: saved progress for another bank is dropped.",
           "InFlightEntertainment_CrosswordsVersion = %d" % BANK_VERSION,
           "InFlightEntertainment_Crosswords = {"]
    for rows, across, down in puzzles:
        a = ",".join("%d,%s" % (n, lua_str(c)) for n, c, _ in across)
        d = ",".join("%d,%s" % (n, lua_str(c)) for n, c, _ in down)
        out.append('{g="%s",\n a={%s},\n d={%s}},' % ("/".join(rows), a, d))
    out.append("}")
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(out) + "\n")


def main():
    cmd = sys.argv[1] if len(sys.argv) > 1 else "validate"
    vocab = load_vocab()
    for size, ts in TEMPLATES.items():
        for t in ts:
            e = grid_errors(parse_rows(t))
            if e: raise SystemExit("template %s illegal: %s" % (t, e))
    if cmd == "fill":
        n = int(sys.argv[2]); seed = int(sys.argv[3]) if len(sys.argv) > 3 else 1
        rng = random.Random(seed)
        grids = load_grids()
        usage = Counter(e["word"] for g in grids for e in entries(g))
        clues, _ = load_clues()
        f = Filler(vocab, usage, prefer=clues.keys())
        made, tries, rot = 0, 0, Counter()
        k = len(grids)
        while made < n and tries < 6 * n:
            tries += 1
            size = SIZE_CYCLE[(k + made) % len(SIZE_CYCLE)]
            t = TEMPLATES[size][rot[size] % len(TEMPLATES[size])]
            rot[size] += 1  # next try (success or not) uses the next pattern
            g, t0 = None, time.time()
            while time.time() - t0 < 20:  # time cap per grid, then move on
                g = f.fill(t, rng, budget=3000, width=40)
                if not g: continue
                ws = [e["word"] for e in entries(g)]
                reused = [w for w in ws if usage[w]]
                # at most three long answers that already appear elsewhere
                if sum(1 for w in reused if len(w) >= 6) <= 3:
                    break
                g = None
            if not g:
                print("skip", t, flush=True); continue
            for e in entries(g): usage[e["word"]] += 1
            with open(sys.argv[4] if len(sys.argv) > 4 else GRIDS, "a", encoding="utf-8", newline="\n") as fh:
                fh.write("/".join(g) + "\n")
            made += 1
            print(made, " ".join(g), " ", " ".join(e["word"] for e in entries(g)), flush=True)
    elif cmd == "need":
        clues, _ = load_clues()
        need = sorted({e["word"] for g in load_grids() for e in entries(g) if e["word"] not in clues})
        print(len(need), "words need clues"); print(" ".join(need))
    elif cmd in ("validate", "build"):
        puzzles, errs = validate(vocab)
        for e in errs: print("ERROR", e)
        sizes = Counter(len(p[0]) for p in puzzles)
        print("puzzles:", len(puzzles), "sizes:", dict(sizes), "errors:", len(errs))
        if errs: sys.exit(1)
        if cmd == "build":
            write_lua(puzzles); print("wrote", OUT, os.path.getsize(OUT), "bytes")
        print("VALIDATOR PASSED")
    else:
        print(__doc__)


if __name__ == "__main__":
    main()
