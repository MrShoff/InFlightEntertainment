"""Word Wheel level generator for In-Flight Entertainment.

Writes Data/WordWheelPuzzles.lua:
  InFlightEntertainment_WordWheelDict    accepted words (grid + bonus), one space-separated
                                         string per word length
  InFlightEntertainment_WordWheelLevels  one entry per level:
      { "LETTERS", "WORD row col A|D", ... }   (row/col 1-based, A = across, D = down)

Vocabulary: the curated crossword fill list (tools/crossword_words.txt) plus the Wordle
answer list, i.e. common family-friendly words only. Grid words always come from that list.
Bonus-only words: simple "-S" plurals of it, plus tools/wordwheel_bonus.txt (ENABLE words in
common use, built by wordwheel_bonus.py) minus its OFFENSIVE list.

Levels get gradually larger: 4-letter wheels with 3-4 words, then 5 letters (4-6 words),
6 letters (6-8 words) and 7 letters (7-10 words). Layouts are crossword-style: every word
crosses another, no two words touch side by side, and every run of 2+ letters in the grid
is one of the level's words (checked again at the end).

Usage: python -I tools/wordwheel_gen.py [seed] [--out PATH]   full regeneration (new levels!)
       python -I tools/wordwheel_gen.py --dict-only            refresh accepted words, keep levels

SHIPPED LEVELS ARE APPEND-ONLY. Players' saved progress is keyed to level numbers, so never
run a full regeneration over Data/WordWheelPuzzles.lua: use --dict-only to refresh the accepted
words, or write a full run elsewhere with --out and append new levels by hand.
Full generation is deterministic: every set is sorted before it is iterated or fed to the rng,
so the same seed (and the same word lists) gives the same file.
"""
import os, random, re, sys, time
from collections import Counter

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
sys.path.insert(0, HERE)
from crossword_gen import load_vocab, WORDLE  # noqa: E402
from wordwheel_bonus import OFFENSIVE  # noqa: E402

OUT = os.path.join(ROOT, "Data", "WordWheelPuzzles.lua")
MAX_ROWS, MAX_COLS = 8, 13
# (wheel size, number of levels, min words, max words)
BANDS = [(4, 30, 3, 4), (5, 80, 4, 6), (6, 100, 6, 8), (7, 120, 7, 10)]

# never accept these, whatever list they came from
BLOCK = set("""ASS ASSES DAMN HELL CRAP PISS DICK COCK SLUT TITS BUTT BUTTS FART FARTS
NAZI KILL KILLS DRUG DRUGS BOOZE SEXY SEX HOE HOES VODKA WHISKEY""".split())
# 3-letter words that do not take a plain -S plural
NO_PLURAL3 = set("""AGO ALL AND ANY ARE BAD BIG BUT COY DID DRY DUG FAR FED FEW FOR FRY GOT
HAD HER HEY HID HIM HIS HOT HOW ICY LED LIT MAD MAY MEN MET NEW NOR NOT NOW OFF OLD OUR
PRY RAN RAW SAD SAT SHE SHY SLY SPY THE TOO TRY WAS WHO WHY WON YES YET YOU CRY FLY SKY
ITS GAS BUS HAS SIX BOX FIX FOX MIX TAX WAX ATE IVY DIM ODD ILL ASH""".split())


def wordle_guesses():
    text = open(WORDLE, encoding="utf-8").read()
    return set(re.findall(r"[A-Z]{5}", text.upper()))


def bonus_words():
    """The broader bonus-only list (tools/wordwheel_bonus.txt, built by wordwheel_bonus.py)."""
    path = os.path.join(HERE, "wordwheel_bonus.txt")
    return {l.strip() for l in open(path, encoding="utf-8") if l.strip() and not l.startswith("#")}


def build_dict():
    # base = grid vocabulary (unchanged, so the level layouts stay the same for a given seed)
    base = {w for w in load_vocab() if 3 <= len(w) <= 7 and w.isalpha()} - BLOCK
    five = wordle_guesses()
    extra = set()
    for w in base:
        p = w + "S"
        if w.endswith("S") or p in base or p in BLOCK:
            continue
        if len(w) == 3 and w not in NO_PLURAL3 and not re.search(r"[^AEIOU]Y$|X$|SH$|CH$|Z$", w):
            extra.add(p)
        elif len(w) == 4 and p in five:
            extra.add(p)
    extra |= {w for w in bonus_words() if 3 <= len(w) <= 7} - base
    extra -= OFFENSIVE
    return base, extra


def formable(word, letters):
    need = Counter(word)
    return all(letters[c] >= n for c, n in need.items())


# --------------------------------------------------------------------------- layout
def try_place(grid, word, r, c, d):
    """Return number of crossings if `word` fits at (r,c) going d ('A'/'D'), else -1."""
    dr, dc = (0, 1) if d == "A" else (1, 0)
    n = len(word)
    if (r - dr, c - dc) in grid or (r + dr * n, c + dc * n) in grid:
        return -1
    cross = 0
    for i, ch in enumerate(word):
        p = (r + dr * i, c + dc * i)
        g = grid.get(p)
        if g is not None:
            if g[0] != ch or g[1 if d == "A" else 2]:  # wrong letter, or already used this way
                return -1
            cross += 1
        else:
            # a new square may not touch anything on its sides
            s1 = (p[0] + dc, p[1] + dr)
            s2 = (p[0] - dc, p[1] - dr)
            if s1 in grid or s2 in grid:
                return -1
    if cross == len(word):
        return -1
    return cross


def put(grid, word, r, c, d):
    dr, dc = (0, 1) if d == "A" else (1, 0)
    for i, ch in enumerate(word):
        p = (r + dr * i, c + dc * i)
        g = grid.get(p, [ch, False, False])
        g[1 if d == "A" else 2] = True
        grid[p] = g


def bounds(grid):
    rs = [p[0] for p in grid]; cs = [p[1] for p in grid]
    return min(rs), max(rs), min(cs), max(cs)


def layout(words, n, rng):
    """Greedy crossword placement of the first n words that fit (words[0] always first).
    Returns (list of (word, r, c, d), rows, cols) or None."""
    grid, placed = {}, []
    first = words[0]
    d0 = "A"
    put(grid, first, 0, 0, d0)
    placed.append((first, 0, 0, d0))
    for w in words[1:]:
        if len(placed) >= n:
            break
        best = None
        for (pr, pc), g in list(grid.items()):
            for i, ch in enumerate(w):
                if ch != g[0]:
                    continue
                for d in ("A", "D"):
                    r, c = (pr, pc - i) if d == "A" else (pr - i, pc)
                    x = try_place(grid, w, r, c, d)
                    if x < 1:
                        continue
                    put_trial = dict((k, list(v)) for k, v in grid.items())
                    put(put_trial, w, r, c, d)
                    r0, r1, c0, c1 = bounds(put_trial)
                    h, wd = r1 - r0 + 1, c1 - c0 + 1
                    if h > MAX_ROWS or wd > MAX_COLS:
                        continue
                    score = max(h / MAX_ROWS, wd / MAX_COLS) - 0.15 * x + rng.random() * 0.2
                    if best is None or score < best[0]:
                        best = (score, r, c, d)
        if best is None:
            continue
        _, r, c, d = best
        put(grid, w, r, c, d)
        placed.append((w, r, c, d))
    if len(placed) < n:
        return None
    r0, r1, c0, c1 = bounds(grid)
    return [(w, r - r0 + 1, c - c0 + 1, d) for (w, r, c, d) in placed], r1 - r0 + 1, c1 - c0 + 1


def runs_ok(placed):
    """Every maximal run of 2+ letters is exactly one placed word."""
    cells = {}
    for w, r, c, d in placed:
        for i, ch in enumerate(w):
            p = (r, c + i) if d == "A" else (r + i, c)
            if cells.get(p, ch) != ch:
                return False
            cells[p] = ch
    want = {(w, r, c, d) for w, r, c, d in placed}
    got = set()
    for (r, c) in cells:
        for d, (dr, dc) in (("A", (0, 1)), ("D", (1, 0))):
            if (r - dr, c - dc) in cells or (r + dr, c + dc) not in cells:
                continue
            s, rr, cc = "", r, c
            while (rr, cc) in cells:
                s += cells[(rr, cc)]; rr += dr; cc += dc
            got.add((s, r, c, d))
    return got == want


# --------------------------------------------------------------------------- levels
def make_level(key, n_words, base, rng, used_words):
    letters = Counter(key)
    cands = [w for w in sorted(base) if len(w) <= len(key) and formable(w, letters) and w != key]
    if len(cands) < n_words - 1:
        return None
    best = None
    for attempt in range(40):
        # prefer longer words, a little fresh vocabulary, and some variety
        pool = sorted(cands, key=lambda w: -(len(w) + rng.random() * 2.5 - (0.8 if w in used_words else 0)))
        head = sorted(pool[: n_words - 1], key=lambda w: (-len(w), rng.random()))
        res = layout([key] + head + pool[n_words - 1:], n_words, rng)
        if not res:
            continue
        placed, h, w = res
        if not runs_ok(placed):
            continue
        score = h * w + rng.random()
        if best is None or score < best[0]:
            best = (score, placed, h, w)
        if attempt >= 6 and best:
            break
    return best


def dict_lines(allw):
    out = ["InFlightEntertainment_WordWheelDict = {"]
    for L in range(3, 8):
        ws = sorted(x for x in allw if len(x) == L)
        out.append('[%d] = "%s",' % (L, " ".join(ws)))
    out.append("}")
    return out


def dict_only():
    """Rewrite only the accepted-word table, keeping the shipped levels (and so players'
    saved progress) exactly as they are."""
    base, extra = build_dict()
    text = open(OUT, encoding="utf-8").read()
    start = text.index("InFlightEntertainment_WordWheelDict = {")
    end = text.index("InFlightEntertainment_WordWheelLevels")
    new = text[:start] + "\n".join(dict_lines(base | extra)) + "\n" + text[end:]
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        f.write(new)
    print("dictionary: %d curated + %d bonus-only words; levels kept" % (len(base), len(extra)))


def main():
    args = sys.argv[1:]
    if "--dict-only" in args:
        return dict_only()
    out_path = OUT
    if "--out" in args:
        i = args.index("--out")
        if i + 1 >= len(args):
            raise SystemExit("--out needs a path")
        out_path = os.path.abspath(args[i + 1])
        del args[i:i + 2]
    seed = int(args[0]) if args else 2026
    rng = random.Random(seed)
    t0 = time.time()
    base, extra = build_dict()
    print("dictionary: %d curated + %d plural bonus words" % (len(base), len(extra)))
    levels, used_sets, used_words = [], set(), Counter()
    for size, count, lo, hi in BANDS:
        keys = sorted(w for w in base if len(w) == size)
        rng.shuffle(keys)
        made = 0
        for i_key, key in enumerate(keys):
            if made >= count:
                break
            if time.time() - t0 > 240:
                raise SystemExit("timebox exceeded")
            sig = "".join(sorted(key))
            if sig in used_sets:
                continue
            n = lo + round((hi - lo) * made / max(1, count - 1))
            res = make_level(key, n, base, rng, used_words)
            if not res:
                continue
            _, placed, h, w = res
            used_sets.add(sig)
            for p in placed:
                used_words[p[0]] += 1
            wheel = list(key); rng.shuffle(wheel)
            levels.append(("".join(wheel), placed, h, w))
            made += 1
        if made < count:
            raise SystemExit("only %d levels of size %d" % (made, size))
        print("  %d-letter: %d levels, %d-%d words" % (size, made, lo, hi))

    # validate
    allw = base | extra
    for i, (wheel, placed, h, w) in enumerate(levels, 1):
        assert h <= MAX_ROWS and w <= MAX_COLS, i
        assert runs_ok(placed), i
        names = [p[0] for p in placed]
        assert len(set(names)) == len(names), i
        for nm in names:
            assert nm in base and formable(nm, Counter(wheel)), (i, nm)

    out = ["-- Word Wheel levels, generated by tools/wordwheel_gen.py (do not edit by hand).",
           "-- Dict: accepted words by length. Levels: { wheel letters, \"WORD row col A|D\", ... }"]
    out += dict_lines(allw)
    out.append("InFlightEntertainment_WordWheelLevels = {")
    for wheel, placed, h, w in levels:
        parts = ['"%s"' % wheel] + ['"%s %d %d %s"' % p for p in placed]
        out.append("{" + ",".join(parts) + "},")
    out.append("}")
    with open(out_path, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(out) + "\n")
    print("wrote %d levels to %s (%.1f KB) in %.1fs" % (len(levels), out_path, os.path.getsize(out_path) / 1024, time.time() - t0))


if __name__ == "__main__":
    main()
