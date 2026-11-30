"""Word Trails puzzle generator / validator for In-Flight Entertainment.

Writes Data/WordTrailsPuzzles.lua:
  InFlightEntertainment_WordTrails = {
    { clue = "...", grid = "ROW1/ROW2/.../ROW8",
      trail = "WORD i i i ...", words = { "WORD i i i ...", ... } },
  }
  Cells are numbered 1..48 row by row (6 columns x 8 rows). Each entry lists the cells of
  the word's path in reading order.

Every puzzle is a theme clue, one Trail word (names the theme, runs from one side of the
grid to the opposite side) and 5-8 theme words. Together they use all 48 letters once.

How a grid is made: a random Hamiltonian path through the 6x8 king-move grid (no two
diagonal links ever cross) is cut into the puzzle's words in a random order, each word read
forwards or backwards. A layout is kept only when
  * the Trail word touches two opposite edges (left+right or top+bottom),
  * every theme word (and the Trail word) can be traced in exactly one set of cells, so the
    answer tiling is unique,
  * no theme word has a 'shadow' copy elsewhere, and enough ordinary dictionary words
    (4-7 letters, from the Word Wheel dictionary) can be traced to earn hints.
The validator runs again over the written file.

The data file is APPEND-ONLY. Saved progress is keyed by each puzzle's Trail word (its id),
so Trail words must be unique (checked), and puzzles already in the file are kept verbatim:
layouts are random, so regenerating one would change its grid and drop in-progress saves.
Running the generator only lays out themes whose Trail word isn't in the file yet and
appends them at the end. Never remove, reorder or regenerate existing entries.

All themes, clues and word lists are original to In-Flight Entertainment.

Usage: python -I tools/wordtrails_gen.py [seed]
       python -I tools/wordtrails_gen.py --check     validate Data/WordTrailsPuzzles.lua only
"""
import os, random, re, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
OUT = os.path.join(ROOT, "Data", "WordTrailsPuzzles.lua")
DICT_SRC = os.path.join(ROOT, "Data", "WordWheelPuzzles.lua")
W, H = 6, 8
N = W * H
MIN_BONUS = 8          # traceable non-theme dictionary words a grid must offer
TIME_PER_THEME = 20.0  # seconds before giving up on a theme

# (clue, trail word, theme words)  - letters must total 48
THEMES = [
    # ---- general
    ("Pack your bags", "LUGGAGE", ["SUITCASE", "BACKPACK", "DUFFEL", "SATCHEL", "TRUNK", "HOLDALL"]),
    ("What's cooking?", "KITCHEN", ["SPATULA", "WHISK", "LADLE", "KETTLE", "TOASTER", "SKILLET", "BOWL"]),
    ("Check the sky", "WEATHER", ["THUNDER", "DRIZZLE", "BREEZE", "SLEET", "FROST", "RAINBOW", "HAIL"]),
    ("Strike up the band", "ORCHESTRA", ["VIOLIN", "CELLO", "FLUTE", "OBOE", "TRUMPET", "HARP", "TUBA", "DRUM"]),
    ("Green fingers", "GARDENING", ["SHOVEL", "RAKE", "TROWEL", "BULBS", "SHEARS", "SEEDS", "COMPOST"]),
    ("Rise and dine", "BREAKFAST", ["PANCAKE", "BACON", "TOAST", "CEREAL", "WAFFLE", "MUFFIN", "EGGS"]),
    ("Always room for more", "DESSERTS", ["PUDDING", "SUNDAE", "CRUMBLE", "BROWNIE", "MOUSSE", "CUSTARD"]),
    ("Making waves", "AQUATIC", ["DOLPHIN", "OCTOPUS", "CORAL", "WHALE", "SQUID", "OYSTER", "SHRIMP"]),
    ("Birds of a feather", "AVIARY", ["ROBIN", "SPARROW", "EAGLE", "HERON", "FALCON", "PARROT", "FLAMINGO"]),
    ("Branching out", "WOODLAND", ["MAPLE", "BIRCH", "WILLOW", "CEDAR", "SPRUCE", "ASPEN", "CHESTNUT"]),
    ("Pick of the bunch", "FRUITBOWL", ["BANANA", "CHERRY", "MANGO", "LEMON", "GRAPE", "PEACH", "APRICOT"]),
    ("Eat your greens", "VEGETABLES", ["CARROT", "POTATO", "CELERY", "TURNIP", "PARSNIP", "SPINACH"]),
    ("Turn up the heat", "SPICERACK", ["CUMIN", "NUTMEG", "GINGER", "PAPRIKA", "PEPPER", "CLOVE", "MACE"]),
    ("Out of this world", "PLANETS", ["MARS", "VENUS", "SATURN", "JUPITER", "NEPTUNE", "MERCURY", "EARTH"]),
    ("Paint by numbers", "COLOURS", ["CRIMSON", "SCARLET", "VIOLET", "INDIGO", "MAROON", "AMBER", "TEAL"]),
    ("Sleeping under the stars", "CAMPFIRE", ["TENT", "LANTERN", "COMPASS", "KINDLING", "CANTEEN", "HAMMOCK"]),
    ("Shore thing", "SEASIDE", ["BUCKET", "SPADE", "PARASOL", "SUNHAT", "PIER", "LIFEGUARD", "KITE"]),
    ("Roll up, roll up", "CIRCUS", ["CLOWN", "JUGGLER", "ACROBAT", "TRAPEZE", "UNICYCLE", "MAGICIAN"]),
    ("X marks the spot", "PIRATES", ["CANNON", "TREASURE", "CUTLASS", "CAPTAIN", "ANCHOR", "GALLEON"]),
    ("Hold the fort", "CASTLES", ["MOAT", "TOWER", "DUNGEON", "RAMPART", "TURRET", "BANNER", "THRONE"]),
    ("Bundle up", "LAYERS", ["SCARF", "MITTENS", "EARMUFFS", "PARKA", "SOCKS", "GLOVES", "JACKET"]),
    ("Fix it up", "TOOLBOX", ["HAMMER", "WRENCH", "CHISEL", "PLIERS", "MALLET", "LEVEL", "SANDER"]),
    ("Shall we?", "DANCES", ["WALTZ", "TANGO", "SALSA", "FOXTROT", "RUMBA", "POLKA", "BALLET", "JIVE"]),
    ("Get in shape", "SHAPES", ["CIRCLE", "SQUARE", "TRIANGLE", "OVAL", "HEXAGON", "DIAMOND", "STAR"]),
    ("Say cheese", "CHEESES", ["CHEDDAR", "GOUDA", "PANEER", "STILTON", "EDAM", "RICOTTA", "COLBY"]),
    ("Rising stars", "BAKERY", ["BAGUETTE", "BAGEL", "BRIOCHE", "DANISH", "PRETZEL", "SCONE", "LOAF"]),
    ("Creepy crawlies", "INSECTS", ["BEETLE", "APHID", "HORNET", "MOTH", "LADYBUG", "MANTIS", "TERMITE"]),
    ("Nine to five", "OFFICE", ["STAPLER", "PENCIL", "FOLDER", "PRINTER", "SCISSORS", "CALENDAR"]),
    ("Down on the farm", "FARMYARD", ["TRACTOR", "BARN", "CHICKEN", "HAYSTACK", "PIGLETS", "PADDOCK"]),
    ("A stitch in time", "SEWING", ["NEEDLE", "THREAD", "BUTTON", "THIMBLE", "BOBBIN", "PATTERN", "PINS"]),
    ("Treasure trove", "GEMSTONES", ["RUBY", "EMERALD", "SAPPHIRE", "TOPAZ", "OPAL", "GARNET", "PEARL"]),
    ("Lay of the land", "LANDSCAPE", ["VALLEY", "CANYON", "PLATEAU", "MOUNTAIN", "DESERT", "TUNDRA"]),
    ("Top that", "HEADWEAR", ["HOOD", "BOWLER", "FEDORA", "BONNET", "STETSON", "BEANIE", "TIARA"]),
    ("Well heeled", "FOOTWEAR", ["SANDAL", "SLIPPER", "LOAFER", "SNEAKER", "MOCCASIN", "WADERS"]),
    ("Sweet tooth", "CANDIES", ["TOFFEE", "FUDGE", "LOLLIPOP", "LICORICE", "GUMDROP", "CARAMEL"]),
    ("Hold your horses", "STABLES", ["SADDLE", "BRIDLE", "STIRRUP", "GALLOP", "PONY", "REINS", "HAYLOFT"]),
    ("Game on", "SPORTS", ["SOCCER", "TENNIS", "HOCKEY", "CRICKET", "RUGBY", "ROWING", "BOXING"]),
    ("Ready, set, bake", "BAKING", ["FLOUR", "SUGAR", "BUTTER", "YEAST", "OVEN", "RAISIN", "BATTER", "DOUGH"]),
    ("Break a leg", "PLAYHOUSE", ["STAGE", "SCRIPT", "COSTUME", "AUDIENCE", "ENCORE", "CURTAIN"]),
    ("Cold snap", "FREEZING", ["SLEDGE", "SNOWMAN", "ICICLE", "BLIZZARD", "SNOWBALL", "SKATE"]),
    # ---- Azeroth
    ("Choose your path", "CLASSES", ["WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE"]),
    ("Learn a trade", "PROFESSIONS", ["MINING", "ALCHEMY", "FISHING", "SKINNING", "TAILORING"]),
    ("Across the sea from Stormwind", "KALIMDOR", ["DUROTAR", "MULGORE", "ASHENVALE", "DARKSHORE", "DESOLACE"]),
    ("Capital idea", "CITIES", ["STORMWIND", "IRONFORGE", "ORGRIMMAR", "UNDERCITY", "EXODAR"]),
    ("Here be monsters", "MONSTERS", ["MURLOC", "KOBOLD", "GNOLL", "HARPY", "DRAGON", "TROGG", "CENTAUR"]),
    ("Saddle up", "MOUNTS", ["GRYPHON", "WYVERN", "RAPTOR", "KODO", "HIPPOGRYPH", "ELEKK", "WOLF"]),
    ("Bag space is precious", "INVENTORY", ["POTION", "ELIXIR", "SCROLL", "FLASK", "BANDAGE", "HERBS", "GOLD"]),
    ("Hocus pocus", "SPELLBOOK", ["FIREBALL", "FROSTBOLT", "POLYMORPH", "SMITE", "MOONFIRE"]),
    ("Suit up", "EQUIPMENT", ["HELM", "CLOAK", "BRACERS", "BELT", "RING", "TRINKET", "SABATONS"]),
    ("Grab a group", "DUNGEONS", ["DEADMINES", "STOCKADE", "MARAUDON", "RAGEFIRE", "ULDAMAN"]),
]

DIRS = [(-1, -1), (-1, 0), (-1, 1), (0, -1), (0, 1), (1, -1), (1, 0), (1, 1)]


def rc(i):
    return divmod(i, W)


def nbrs(i):
    r, c = rc(i)
    out = []
    for dr, dc in DIRS:
        rr, cc = r + dr, c + dc
        if 0 <= rr < H and 0 <= cc < W:
            out.append(rr * W + cc)
    return out


NB = [nbrs(i) for i in range(N)]


def diag_key(a, b):
    """For a diagonal link a-b, the 2x2 block it lives in and which diagonal it is."""
    (ra, ca), (rb, cb) = rc(a), rc(b)
    if ra == rb or ca == cb:
        return None
    top, left = min(ra, rb), min(ca, cb)
    main = (ra - rb) == (ca - cb)  # top-left to bottom-right
    return (top, left), main


def load_dict():
    src = open(DICT_SRC, encoding="utf-8").read()
    i = src.find("InFlightEntertainment_WordWheelDict")
    words = set()
    for n, s in re.findall(r'\[(\d)\]\s*=\s*"([^"]*)"', src[i:]):
        if 4 <= int(n) <= 7:
            words.update(s.split())
    return words


def build_trie(words):
    trie = {}
    for w in words:
        t = trie
        for ch in w:
            t = t.setdefault(ch, {})
        t["$"] = w
    return trie


def ham_path(rng, deadline):
    """Random Hamiltonian path on the king graph with no crossing diagonals."""
    start = rng.randrange(N)
    path, used, diags = [start], [False] * N, {}
    used[start] = True
    steps = [0]

    def free_deg(x):
        return sum(1 for y in NB[x] if not used[y])

    def rec():
        if len(path) == N:
            return True
        steps[0] += 1
        if steps[0] > 20000 or time.time() > deadline:
            return False
        cur = path[-1]
        cand = [y for y in NB[cur] if not used[y]]
        rng.shuffle(cand)
        cand.sort(key=free_deg)  # Warnsdorff
        for y in cand:
            dk = diag_key(cur, y)
            if dk and (dk[0] in diags):
                continue  # the other diagonal of this block is already a link
            used[y] = True
            path.append(y)
            if dk:
                diags[dk[0]] = dk[1]
            # prune: an unused cell with no unused neighbours that isn't the next step is dead
            ok = True
            for z in NB[y]:
                if not used[z] and free_deg(z) == 0 and len(path) < N - 1:
                    ok = False
                    break
            if ok and rec():
                return True
            if dk:
                del diags[dk[0]]
            path.pop()
            used[y] = False
        return False

    return path if rec() else None


def spans(cells):
    rows = {rc(i)[0] for i in cells}
    cols = {rc(i)[1] for i in cells}
    return (0 in cols and W - 1 in cols) or (0 in rows and H - 1 in rows)


def trace_sets(grid, word):
    """Every distinct cell set that spells `word` along an adjacent path."""
    found = set()

    def dfs(i, k, seen):
        if grid[i] != word[k]:
            return
        if k == len(word) - 1:
            found.add(frozenset(seen))
            return
        for j in NB[i]:
            if j not in seen:
                seen.append(j)
                dfs(j, k + 1, seen)
                seen.pop()

    for i in range(N):
        dfs(i, 0, [i])
    return found


def bonus_words(grid, trie, theme):
    out = set()

    def dfs(i, t, seen):
        ch = grid[i]
        if ch not in t:
            return
        t = t[ch]
        if "$" in t and t["$"] not in theme:
            out.add(t["$"])
        if len(seen) >= 7:
            return
        for j in NB[i]:
            if j not in seen:
                seen.add(j)
                dfs(j, t, seen)
                seen.discard(j)

    for i in range(N):
        dfs(i, trie, {i})
    return out


def try_layout(rng, trail, words, trie, deadline):
    path = ham_path(rng, deadline)
    if not path:
        return None
    allw = [trail] + words
    for _ in range(60):
        order = allw[:]
        rng.shuffle(order)
        pos, seg = 0, {}
        for w in order:
            cells = path[pos:pos + len(w)]
            pos += len(w)
            if rng.random() < 0.5:
                cells = cells[::-1]
            seg[w] = cells
        if not spans(seg[trail]):
            continue
        grid = [""] * N
        for w, cells in seg.items():
            for k, i in enumerate(cells):
                grid[i] = w[k]
        g = "".join(grid)
        if all(len(trace_sets(g, w)) == 1 for w in allw):
            bonus = bonus_words(g, trie, set(allw))
            if len(bonus) >= MIN_BONUS:
                return g, seg, bonus
    return None


def validate(clue, grid, trail, words):
    """trail/words: {word: [cells 0-based]}; raises AssertionError on any problem."""
    assert len(grid) == N and grid.isalpha() and grid.isupper(), clue
    allw = dict(words)
    allw[trail[0]] = trail[1]
    assert 5 <= len(words) <= 8, clue + ": 5-8 theme words"
    used = {}
    diags = {}
    for w, cells in allw.items():
        assert len(w) >= 4, w
        assert len(cells) == len(w), w
        for k, i in enumerate(cells):
            assert grid[i] == w[k], "letter mismatch in " + w
            assert i not in used, "cell reused by " + w + " and " + used.get(i, "")
            used[i] = w
            if k:
                a = cells[k - 1]
                assert i in NB[a], "not adjacent in " + w
                dk = diag_key(a, i)
                if dk:
                    assert dk[0] not in diags, "crossing lines at " + w
                    diags[dk[0]] = dk[1]
        assert len(trace_sets(grid, w)) == 1, w + " can be traced more than one way"
    assert len(used) == N, clue + ": not every cell used"
    assert spans(trail[1]), clue + ": trail does not span the grid"
    assert len(trail[0]) >= 6, clue + ": trail too short to span the grid"


def lua_entry(clue, grid, trail, seg_words):
    rows = "/".join(grid[r * W:(r + 1) * W] for r in range(H))

    def enc(w, cells):
        return '"' + w + " " + " ".join(str(i + 1) for i in cells) + '"'

    ws = ", ".join(enc(w, c) for w, c in seg_words)
    clue_s = clue.replace("\\", "\\\\").replace('"', '\\"')
    return '{ clue = "%s", grid = "%s",\n  trail = %s,\n  words = { %s } },' % (clue_s, rows, enc(*trail), ws)


ENTRY_RE = r'\{ clue = "((?:[^"\\]|\\.)*)", grid = "([A-Z/]+)",\s*trail = "([^"]+)",\s*words = \{([^}]*)\} \},?'


def existing_entries(path):
    """[(trail word, verbatim entry text)] already in the data file, in file order."""
    if not os.path.exists(path):
        return []
    src = open(path, encoding="utf-8").read()
    out = []
    for m in re.finditer(ENTRY_RE, src):
        text = m.group(0)
        out.append((m.group(3).split()[0], text if text.endswith(",") else text + ","))
    return out


def parse_lua(path):
    src = open(path, encoding="utf-8").read()
    out = []
    for m in re.finditer(ENTRY_RE, src):
        clue, rows, tr, ws = m.groups()
        grid = rows.replace("/", "")

        def dec(s):
            parts = s.split()
            return parts[0], [int(x) - 1 for x in parts[1:]]

        words = dict(dec(s) for s in re.findall(r'"([^"]+)"', ws))
        out.append((clue, grid, dec(tr), words))
    return out


def check_file():
    puzzles = parse_lua(OUT)
    seen = set()
    for clue, grid, trail, words in puzzles:
        validate(clue, grid, trail, words)
        # the Trail word is the puzzle's save id: it must be unique
        if trail[0] in seen:
            raise SystemExit("duplicate Trail word (puzzle id) %s in %s" % (trail[0], clue))
        seen.add(trail[0])
    print("validated %d puzzles in %s" % (len(puzzles), os.path.relpath(OUT, ROOT)))
    return len(puzzles)


HEADER_APPEND_ONLY = (
    "-- APPEND-ONLY: saves are keyed by each puzzle's Trail word (its id, which must be unique).\n"
    "-- Never remove, reorder or regenerate existing puzzles; add new ones at the end only.\n")


def main():
    if "--check" in sys.argv:
        check_file()
        return
    seed = int(sys.argv[1]) if len(sys.argv) > 1 else 20261130
    rng = random.Random(seed)
    trie = build_trie(load_dict())
    bad = False
    for clue, trail, words in THEMES:
        n = len(trail) + sum(len(w) for w in words)
        if n != N or len(set([trail] + words)) != len(words) + 1 or not (5 <= len(words) <= 8):
            print("BAD THEME %-30s letters=%d words=%d" % (clue, n, len(words)))
            bad = True
    trails = [t for _, t, _ in THEMES]
    for t in set(trails):
        if trails.count(t) > 1:
            print("DUPLICATE TRAIL WORD %s (it is the puzzle's save id)" % t)
            bad = True
    if bad:
        sys.exit(1)
    # append-only: keep every puzzle already in the file exactly as it is
    kept = existing_entries(OUT)
    have = set(t for t, _ in kept)
    entries, t0 = [text for _, text in kept], time.time()
    for clue, trail, words in THEMES:
        if trail in have:
            continue
        deadline = time.time() + TIME_PER_THEME
        res, tries = None, 0
        while not res and time.time() < deadline:
            tries += 1
            res = try_layout(rng, trail, words, trie, deadline)
        if not res:
            print("FAILED  %s" % clue)
            continue
        grid, seg, bonus = res
        tw = [(w, seg[w]) for w in words]
        validate(clue, grid, (trail, seg[trail]), dict(tw))
        entries.append(lua_entry(clue, grid, (trail, seg[trail]), tw))
        print("ok %-32s %-16s tries=%-3d bonus=%d" % (clue, trail, tries, len(bonus)))
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        f.write("-- Word Trails puzzles: generated by tools/wordtrails_gen.py (do not edit by hand).\n")
        f.write("-- 6 columns x 8 rows. grid = rows joined by '/'. trail/words = \"WORD cell cell ...\"\n")
        f.write("-- with cells numbered 1..48 row by row, in reading order. All themes are original.\n")
        f.write(HEADER_APPEND_ONLY)
        f.write("InFlightEntertainment_WordTrails = {\n")
        for e in entries:
            f.write(e + "\n")
        f.write("}\n")
    print("wrote %d puzzles (%d kept, %d new) in %.1fs" % (len(entries), len(kept), len(entries) - len(kept), time.time() - t0))
    check_file()


if __name__ == "__main__":
    main()
