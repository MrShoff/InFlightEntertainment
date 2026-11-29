"""Sudoku puzzle bank generator for In-Flight Entertainment.

Writes Data/SudokuPuzzles.lua with ~150 puzzles per difficulty. Every puzzle:
  * has exactly one solution (checked with a backtracking solution counter),
  * has 180-degree rotationally symmetric givens,
  * is graded by a human-technique solver (no guessing):
      easy   = naked / hidden singles only
      medium = needs pairs, pointing or box/line reduction (nothing harder)
      hard   = needs triples/quads, X-wing, swordfish or XY-wing, and is still
               solved by those techniques alone.

Run:  python -I tools/sudoku_gen.py [--seed N] [--count N] [--verify]
Output is reproducible for a given seed (each attempt has its own derived seed,
so the multiprocessing pool doesn't change the result).
"""
import argparse, os, random, sys
from itertools import combinations
from multiprocessing import Pool

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "Data", "SudokuPuzzles.lua")
ALL = 0x3FE  # bits 1..9

ROW = [i // 9 for i in range(81)]
COL = [i % 9 for i in range(81)]
BOX = [(i // 27) * 3 + (i % 9) // 3 for i in range(81)]
UNITS = ([[r * 9 + c for c in range(9)] for r in range(9)] +
         [[r * 9 + c for r in range(9)] for c in range(9)] +
         [[(b // 3) * 27 + (b % 3) * 3 + (k // 3) * 9 + k % 3 for k in range(9)] for b in range(9)])
PEERS = [sorted({j for j in range(81) if j != i and (ROW[j] == ROW[i] or COL[j] == COL[i] or BOX[j] == BOX[i])})
         for i in range(81)]
PEERSET = [set(p) for p in PEERS]
POP = [bin(m).count("1") for m in range(1 << 10)]
DIGITS = [[d for d in range(1, 10) if m >> d & 1] for m in range(1 << 10)]


# ---------------------------------------------------------------- brute force
def count_solutions(grid, limit=2):
    """Number of solutions of grid (list of 81 ints, 0 = empty), stopping at limit."""
    g = list(grid)
    rows, cols, boxes = [0] * 9, [0] * 9, [0] * 9
    for i, v in enumerate(g):
        if v:
            b = 1 << v
            if rows[ROW[i]] & b or cols[COL[i]] & b or boxes[BOX[i]] & b:
                return 0
            rows[ROW[i]] |= b; cols[COL[i]] |= b; boxes[BOX[i]] |= b
    empties = [i for i in range(81) if not g[i]]
    count = 0

    def rec(n):
        nonlocal count
        if n == len(empties):
            count += 1
            return
        best, bestmask, bestn = -1, 0, 10
        for k in range(n, len(empties)):
            i = empties[k]
            m = ALL & ~(rows[ROW[i]] | cols[COL[i]] | boxes[BOX[i]])
            p = POP[m]
            if p < bestn:
                best, bestmask, bestn = k, m, p
                if p <= 1:
                    break
        if bestn == 0:
            return
        empties[n], empties[best] = empties[best], empties[n]
        i = empties[n]
        r, c, bx = ROW[i], COL[i], BOX[i]
        for d in DIGITS[bestmask]:
            b = 1 << d
            rows[r] |= b; cols[c] |= b; boxes[bx] |= b
            rec(n + 1)
            rows[r] &= ~b; cols[c] &= ~b; boxes[bx] &= ~b
            if count >= limit:
                break
        empties[n], empties[best] = empties[best], empties[n]

    rec(0)
    return count


def random_solution(rng):
    g = [0] * 81
    rows, cols, boxes = [0] * 9, [0] * 9, [0] * 9

    def rec(i):
        if i == 81:
            return True
        m = ALL & ~(rows[ROW[i]] | cols[COL[i]] | boxes[BOX[i]])
        ds = DIGITS[m][:]
        rng.shuffle(ds)
        for d in ds:
            b = 1 << d
            g[i] = d; rows[ROW[i]] |= b; cols[COL[i]] |= b; boxes[BOX[i]] |= b
            if rec(i + 1):
                return True
            rows[ROW[i]] &= ~b; cols[COL[i]] &= ~b; boxes[BOX[i]] &= ~b
        g[i] = 0
        return False

    rec(0)
    return g


# ---------------------------------------------------------------- human solver
class Human:
    def __init__(self, grid):
        self.v = list(grid)
        self.c = [0] * 81
        for i in range(81):
            if not self.v[i]:
                m = ALL
                for j in PEERS[i]:
                    if self.v[j]:
                        m &= ~(1 << self.v[j])
                self.c[i] = m
        self.used = set()

    def place(self, i, d):
        self.v[i] = d
        self.c[i] = 0
        b = ~(1 << d)
        for j in PEERS[i]:
            self.c[j] &= b

    def elim(self, cells, mask):
        changed = False
        for j in cells:
            if self.c[j] & mask:
                self.c[j] &= ~mask
                changed = True
        return changed

    # level 1 -------------------------------------------------------------
    def singles(self):
        for i in range(81):
            if not self.v[i] and POP[self.c[i]] == 1:
                self.place(i, DIGITS[self.c[i]][0]); return True
        for u in UNITS:
            for d in range(1, 10):
                b = 1 << d
                spots = [i for i in u if self.c[i] & b]
                if len(spots) == 1 and not any(self.v[i] == d for i in u):
                    self.place(spots[0], d); return True
        return False

    # level 2 -------------------------------------------------------------
    def intersections(self):
        for bx in range(9):
            u = UNITS[18 + bx]
            for d in range(1, 10):
                b = 1 << d
                spots = [i for i in u if self.c[i] & b]
                if len(spots) < 2:
                    continue
                rs, cs = {ROW[i] for i in spots}, {COL[i] for i in spots}
                if len(rs) == 1 and self.elim([j for j in UNITS[rs.pop()] if BOX[j] != bx], b):
                    return "pointing"
                if len(cs) == 1 and self.elim([j for j in UNITS[9 + cs.pop()] if BOX[j] != bx], b):
                    return "pointing"
        for li in range(18):
            u = UNITS[li]
            for d in range(1, 10):
                b = 1 << d
                spots = [i for i in u if self.c[i] & b]
                if len(spots) < 2:
                    continue
                bs = {BOX[i] for i in spots}
                if len(bs) == 1:
                    line = set(u)
                    if self.elim([j for j in UNITS[18 + bs.pop()] if j not in line], b):
                        return "box/line"
        return None

    def naked(self, k):
        for u in UNITS:
            cells = [i for i in u if not self.v[i] and 2 <= POP[self.c[i]] <= k]
            for combo in combinations(cells, k):
                m = 0
                for i in combo:
                    m |= self.c[i]
                if POP[m] == k:
                    others = [j for j in u if j not in combo and not self.v[j]]
                    if self.elim(others, m):
                        return True
        return False

    def hidden(self, k):
        for u in UNITS:
            placed = 0
            for i in u:
                if self.v[i]:
                    placed |= 1 << self.v[i]
            free = [d for d in range(1, 10) if not placed >> d & 1]
            if len(free) <= k:
                continue
            for combo in combinations(free, k):
                m = 0
                for d in combo:
                    m |= 1 << d
                spots = [i for i in u if self.c[i] & m]
                if len(spots) == k and all(any(self.c[i] >> d & 1 for i in spots) for d in combo):
                    if self.elim(spots, ALL & ~m):
                        return True
        return False

    # level 3 -------------------------------------------------------------
    def fish(self, n):
        for d in range(1, 10):
            b = 1 << d
            for base, cover in ((range(0, 9), 9), (range(9, 18), 0)):
                lines = []
                for li in base:
                    pos = [(COL[i] if cover == 9 else ROW[i]) for i in UNITS[li] if self.c[i] & b]
                    if 2 <= len(pos) <= n:
                        lines.append((li, set(pos)))
                for combo in combinations(lines, n):
                    cs = set()
                    for _, p in combo:
                        cs |= p
                    if len(cs) == n:
                        inside = set()
                        for li, _ in combo:
                            inside |= set(UNITS[li])
                        targets = [j for x in cs for j in UNITS[cover + x] if j not in inside]
                        if self.elim(targets, b):
                            return True
        return False

    def xy_wing(self):
        bi = [i for i in range(81) if not self.v[i] and POP[self.c[i]] == 2]
        for p in bi:
            x, y = DIGITS[self.c[p]]
            wings = [q for q in bi if q in PEERSET[p] and self.c[q] != self.c[p] and POP[self.c[q] & self.c[p]] == 1]
            for a in wings:
                for bq in wings:
                    if a >= bq:
                        continue
                    za, zb = self.c[a] & ~self.c[p], self.c[bq] & ~self.c[p]
                    if za != zb or (self.c[a] & self.c[p]) == (self.c[bq] & self.c[p]):
                        continue
                    targets = [j for j in PEERSET[a] & PEERSET[bq] if j != p and not self.v[j]]
                    if self.elim(targets, za):
                        return True
        return False

    def solve(self):
        """Returns the grade: 1 easy, 2 medium, 3 hard, 4 not solvable without guessing."""
        level = 1
        steps2 = (("pointing/box-line", lambda: self.intersections() is not None),
                  ("naked pair", lambda: self.naked(2)), ("hidden pair", lambda: self.hidden(2)))
        steps3 = (("naked triple", lambda: self.naked(3)), ("hidden triple", lambda: self.hidden(3)),
                  ("x-wing", lambda: self.fish(2)), ("xy-wing", self.xy_wing),
                  ("swordfish", lambda: self.fish(3)), ("naked quad", lambda: self.naked(4)),
                  ("hidden quad", lambda: self.hidden(4)))
        while True:
            if all(self.v):
                return level
            if any(not self.v[i] and not self.c[i] for i in range(81)):
                return 4  # contradiction (can't happen on a valid puzzle)
            if self.singles():
                continue
            progressed = False
            for lv, steps in ((2, steps2), (3, steps3)):
                for name, fn in steps:
                    if fn():
                        self.used.add(name)
                        level = max(level, lv)
                        progressed = True
                        break
                if progressed:
                    break
            if not progressed:
                return 4


def grade(grid, solution=None):
    h = Human(grid)
    g = h.solve()
    if g < 4 and solution is not None and h.v != solution:
        raise AssertionError("human solver produced a wrong grid")
    return g, h.used


# ---------------------------------------------------------------- generation
TARGET = {"easy": 1, "medium": 2, "hard": 3}


def make(args):
    diff, seed, k = args
    rng = random.Random("%s-%s-%d" % (seed, diff, k))
    sol = random_solution(rng)
    g = list(sol)
    pairs = list(range(41))  # cell i and its mirror 80 - i (40 is the centre)
    rng.shuffle(pairs)
    target = TARGET[diff]
    floor = rng.randint(32, 37) if diff == "easy" else 0
    removed = []
    for i in pairs:
        cells = {i, 80 - i}
        if 81 - sum(1 for x in g if not x) - len(cells) < floor:
            break
        old = [(j, g[j]) for j in cells]
        for j in cells:
            g[j] = 0
        ok = count_solutions(g) == 1
        if ok and diff == "easy":
            ok = grade(g, sol)[0] == 1
        if not ok:
            for j, v in old:
                g[j] = v
        else:
            removed.append(i)
    gr, used = grade(g, sol)
    # too hard: put symmetric clue pairs back until the grade comes down
    rng.shuffle(removed)
    while gr > target and removed:
        i = removed.pop()
        g[i], g[80 - i] = sol[i], sol[80 - i]
        gr, used = grade(g, sol)
    if gr != target:
        return None
    return "".join(map(str, g)) + "".join(map(str, sol)), sum(1 for x in g if x), sorted(used)


def verify(entry, diff):
    p, s = [int(ch) for ch in entry[:81]], [int(ch) for ch in entry[81:]]
    assert len(entry) == 162
    assert all(p[i] in (0, s[i]) for i in range(81)), "puzzle disagrees with solution"
    assert all(sorted(s[j] for j in u) == list(range(1, 10)) for u in UNITS), "bad solution"
    assert all((p[i] == 0) == (p[80 - i] == 0) for i in range(81)), "not symmetric"
    assert count_solutions(p) == 1, "not unique"
    assert grade(p, s)[0] == TARGET[diff], "wrong grade"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--seed", type=int, default=20261129)
    ap.add_argument("--count", type=int, default=150)
    ap.add_argument("--verify", action="store_true", help="re-check the existing data file and exit")
    a = ap.parse_args()
    if a.verify:
        import re
        text = open(OUT, encoding="utf-8").read()
        for diff in TARGET:
            block = re.search(diff + r"\s*=\s*\{(.*?)\}", text, re.S).group(1)
            entries = re.findall(r'"(\d{162})"', block)
            for e in entries:
                verify(e, diff)
            print(diff, len(entries), "verified (unique, graded %d)" % TARGET[diff])
        return
    out = {}
    with Pool() as pool:
        for diff in TARGET:
            got, k, info = [], 0, {}
            while len(got) < a.count:
                batch = [(diff, a.seed, k + j) for j in range(64)]
                k += 64
                for res in pool.map(make, batch):
                    if res and len(got) < a.count and res[0] not in got:
                        got.append(res[0])
                        for t in res[2]:
                            info[t] = info.get(t, 0) + 1
                        info["clues"] = info.get("clues", 0) + res[1]
            for e in got:
                verify(e, diff)
            out[diff] = got
            avg = info.pop("clues") / len(got)
            print("%-6s %d puzzles from %d attempts, avg clues %.1f, techniques %s" % (diff, len(got), k, avg, info))
            sys.stdout.flush()
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        f.write("-- Generated by tools/sudoku_gen.py (seed %d). Do not edit by hand.\n" % a.seed)
        f.write("-- Each entry: 81-char puzzle (0 = empty) followed by the 81-char solution.\n")
        f.write("-- Every puzzle has a unique solution and is graded by a human-technique solver.\n")
        f.write("InFlightEntertainment_SudokuPuzzles = {\n")
        for diff in TARGET:
            f.write("    %s = {\n" % diff)
            for e in out[diff]:
                f.write('        "%s",\n' % e)
            f.write("    },\n")
        f.write("}\n")
    print("wrote", OUT, os.path.getsize(OUT), "bytes")


if __name__ == "__main__":
    main()
