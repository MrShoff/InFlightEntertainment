-- Word Trails: puzzle data checks, then play through the UI (drag and click tracing,
-- back-tracking, theme / Trail / ordinary / invalid / repeated words, hints, completion,
-- stats and streaks, archive) and restore progress across a simulated /reload.
local IFE = InFlightEntertainment
local function fire(event, ...) for _, f in ipairs(ALL) do f:Fire("OnEvent", event, ...) end end

-- mock additions: lines remember their colour
local Obj = getmetatable(UIParent)
function Obj:SetColorTexture(r, g, b, a)
  assert(type(r) == "number" and type(g) == "number" and type(b) == "number", "bad color")
  self.color = { r, g, b }
end
local realDay = IFE.DayNumber
local DAY = realDay()
IFE.DayNumber = function() return DAY end

fire("ADDON_LOADED", "InFlightEntertainment"); fire("PLAYER_LOGIN"); RunTimers(1)
local F = IFE.frame
SlashCmdList.INFLIGHTENTERTAINMENT("")
assert(F:IsShown(), "window open")

-------------------------------------------------- data
local L = InFlightEntertainment_WordTrails
local Parse, InDict, DailyId = IFE.WordTrailsParse, IFE.WordTrailsInDict, IFE.WordTrailsDailyId
assert(#L >= 40, "40+ puzzles, got " .. #L)
local COLS, ROWS = 6, 8
local function rc(i) return math.floor((i - 1) / COLS) + 1, (i - 1) % COLS + 1 end
local clues = {}
for id = 1, #L do
  local P = Parse(id)
  local e = L[id]
  assert(type(e.clue) == "string" and #e.clue > 2, "clue " .. id)
  assert(not clues[e.clue], "repeated clue " .. e.clue); clues[e.clue] = true
  local rows = {}
  for r in e.grid:gmatch("[^/]+") do rows[#rows + 1] = r end
  assert(#rows == ROWS, "8 rows in " .. id)
  for _, r in ipairs(rows) do assert(#r == COLS and r:match("^%u+$"), "row shape in " .. id) end
  assert(#P.grid == COLS * ROWS, "48 letters in " .. id)
  local theme = #P.words - 1
  assert(theme >= 5 and theme <= 8, "5-8 theme words in " .. id)
  assert(P.trail and P.words[#P.words] == P.trail, "one Trail word in " .. id)
  local used, diag, total = {}, {}, 0
  for _, w in ipairs(P.words) do
    assert(#w.word >= 4 and #w.word == #w.cells, "word length " .. w.word)
    total = total + #w.word
    for k, i in ipairs(w.cells) do
      assert(i >= 1 and i <= 48, "cell range")
      assert(P.grid:sub(i, i) == w.word:sub(k, k), "letters match for " .. w.word .. " in " .. id)
      assert(not used[i], "cells overlap in " .. id .. " (" .. w.word .. ")"); used[i] = w.word
      if k > 1 then
        local r1, c1 = rc(w.cells[k - 1]); local r2, c2 = rc(i)
        assert(math.max(math.abs(r1 - r2), math.abs(c1 - c2)) == 1, "adjacent letters in " .. w.word)
        if r1 ~= r2 and c1 ~= c2 then -- diagonal lines never cross each other
          local key = math.min(r1, r2) .. ":" .. math.min(c1, c2)
          assert(not diag[key], "crossing lines in " .. id); diag[key] = true
        end
      end
    end
  end
  assert(total == 48, "letters total 48 in " .. id)
  for i = 1, 48 do assert(used[i], "cell " .. i .. " unused in " .. id) end
  -- the Trail word touches two opposite edges
  local top, bot, left, right = false, false, false, false
  for _, i in ipairs(P.trail.cells) do
    local r, c = rc(i)
    top = top or r == 1; bot = bot or r == ROWS; left = left or c == 1; right = right or c == COLS
  end
  assert((top and bot) or (left and right), "trail spans the grid in " .. id)
  assert(#P.trail.word >= 6, "trail length in " .. id)
end
-- each puzzle's save id is its Trail word, and ids are unique
local ids = {}
for id = 1, #L do
  local key = IFE.WordTrailsKey(id)
  assert(key == Parse(id).trail.word, "puzzle id is the Trail word (" .. id .. ")")
  assert(not ids[key], "duplicate puzzle id " .. key); ids[key] = true
end
print(string.format("wordtrails data OK: %d puzzles", #L))

-- daily choice is deterministic and cycles through the set
assert(DailyId(DAY) == DailyId(DAY) and DailyId(DAY + #L) == DailyId(DAY), "daily determinism")
local seen = {}
for d = DAY, DAY + #L - 1 do seen[DailyId(d)] = true end
for i = 1, #L do assert(seen[i], "daily cycle covers puzzle " .. i) end
assert(InDict("BOAT") and not InDict("QZXV") and not InDict("CAT"), "dictionary")

-------------------------------------------------- open the game
local def
for _, d in ipairs(IFE.games) do if d.key == "wordtrails" then def = d end end
assert(def and def.title == "Word Trails" and def.drawIcon and def.accent, "registered")
assert(def.status() == "Today's trail is waiting", def.status())
local icon = CreateFrame("Frame", nil, UIParent); def.drawIcon(icon)
IFE:StartGame("wordtrails")
local G = IFE.instances.wordtrails
assert(G and G.mode == "daily" and G.P.id == DailyId(DAY), "today's puzzle loads")
assert(G.titleLabel.text == "Today's Trail", G.titleLabel.text)
assert(G.clueText.text:find(G.P.clue, 1, true), "clue shown")

-------------------------------------------------- input helpers
local board = G.board
local function at(i) local x, y = G:CursorFor(i); CURSOR[1], CURSOR[2] = x, y end
local function drag(cells)
  at(cells[1]); MOUSEDOWN = true
  board:Fire("OnMouseDown", "LeftButton")
  for k = 2, #cells do at(cells[k]); RunUpdates(1) end
  MOUSEDOWN = false
  board:Fire("OnMouseUp", "LeftButton")
end
local function click(i) at(i); board:Fire("OnMouseDown", "LeftButton"); board:Fire("OnMouseUp", "LeftButton") end
local function toast() return G.toast:IsShown() and G.toast.text.text or "" end
local function shownLines(pool) local n = 0 for _, l in ipairs(pool) do if l.shown then n = n + 1 end end return n end

-- search for traceable paths over free (unlocked) cells
local function tracePath(word)
  local P = G.P
  local function dfs(i, k, path, inP)
    if G.locked[i] or inP[i] or P.grid:sub(i, i) ~= word:sub(k, k) then return end
    path[k] = i; inP[i] = true
    if k == #word then return true end
    for j = 1, 48 do
      local r1, c1 = rc(i); local r2, c2 = rc(j)
      if math.max(math.abs(r1 - r2), math.abs(c1 - c2)) == 1 and dfs(j, k + 1, path, inP) then return true end
    end
    path[k] = nil; inP[i] = nil
  end
  for i = 1, 48 do local path = {} if dfs(i, 1, path, {}) then return path end end
end
local function bonusWords(n, avoid)
  local out = {}
  for len = 4, 5 do
    for w in InFlightEntertainment_WordWheelDict[len]:gmatch("%u+") do
      if not G.P.byWord[w] and not G.bonus[w] and not (avoid and avoid[w]) then
        local p = tracePath(w)
        if p then out[#out + 1] = { w, p }; if #out >= n then return out end end
      end
    end
  end
  return out
end
local function themeWord(trail)
  for _, e in ipairs(G.P.words) do if not G.found[e.word] and (e.trail and true or false) == trail then return e end end
end

-------------------------------------------------- drag tracing + back-tracking
local w1 = themeWord(false)
local c = w1.cells
-- drag: first two letters, then onto a third that isn't adjacent (ignored), back off the 2nd
at(c[1]); MOUSEDOWN = true; board:Fire("OnMouseDown", "LeftButton")
at(c[2]); RunUpdates(1)
assert(G:CurrentWord() == w1.word:sub(1, 2) and G.preview.text.text == w1.word:sub(1, 2), "drag selects")
assert(shownLines(G.selLines) >= 2, "link line + rubber band drawn")
at(c[1]); RunUpdates(1)
assert(G:CurrentWord() == w1.word:sub(1, 1), "dragging back takes the last letter off")
for k = 2, #c do at(c[k]); RunUpdates(1) end
assert(G:CurrentWord() == w1.word, "traced the whole word")
MOUSEDOWN = false; board:Fire("OnMouseUp", "LeftButton")
assert(G.found[w1.word] and toast() == w1.word, "theme word found by dragging: " .. toast())
assert(#G.sel == 0 and G.preview.text.text == "", "selection cleared")
for _, i in ipairs(c) do assert(G.locked[i], "found letters lock") end
assert(shownLines(G.foundLines) == #c - 1, "found word keeps its lines")
local themeR = G.foundLines[1].color
assert(math.abs(themeR[1] - 0x3f / 255) < 1e-6, "theme line colour")
assert(G.progressText.text == "1 of " .. #G.P.words .. " theme words found", G.progressText.text)
assert(IFE.db.wordtrails.daily.f[1] == w1.word, "found word saved")
assert(def.status() == "Today's trail: 1 of " .. #G.P.words .. " words found", def.status())
-- found letters can't start or join a word
click(c[1]); assert(#G.sel == 0, "locked letters are not selectable")
print("wordtrails: drag tracing OK (" .. w1.word .. ")")

-------------------------------------------------- click tracing + back-tracking
local w2 = themeWord(false)
c = w2.cells
click(c[1]); click(c[2]); click(c[3])
assert(G:CurrentWord() == w2.word:sub(1, 3), "click tracing builds the word")
click(c[1]); assert(G:CurrentWord() == w2.word:sub(1, 1), "clicking an earlier letter backs up to it")
for k = 2, #c do click(c[k]) end
assert(G:CurrentWord() == w2.word, "clicked the whole word")
-- click a far-away free cell: starts a new word
local far
for i = 1, 48 do
  local adj = false
  local r1, c1 = rc(i); local r2, c2 = rc(c[#c])
  adj = math.max(math.abs(r1 - r2), math.abs(c1 - c2)) <= 1
  if not adj and not G.locked[i] and not G.inSel[i] then far = i; break end
end
click(far); assert(#G.sel == 1 and G.sel[1] == far, "a non-adjacent click starts over")
-- clicking off the letters clears
G.frame:Fire("OnMouseDown", "LeftButton"); assert(#G.sel == 0, "click elsewhere clears")
for k = 1, #c do click(c[k]) end
click(c[#c]) -- the last letter again submits
assert(G.found[w2.word], "theme word found by clicking")
print("wordtrails: click tracing OK (" .. w2.word .. ")")

-------------------------------------------------- short / invalid / ordinary / repeated words
local fc = {}
for i = 1, 48 do if not G.locked[i] then fc[#fc + 1] = i end end
-- three free cells in a row (any adjacent chain)
local function chain(n, from)
  for s = from or 1, 48 do
    if not G.locked[s] then
      local path, inP = { s }, { [s] = true }
      local function ext()
        if #path == n then return true end
        local last = path[#path]
        for j = 1, 48 do
          local r1, c1 = rc(last); local r2, c2 = rc(j)
          if not G.locked[j] and not inP[j] and math.max(math.abs(r1 - r2), math.abs(c1 - c2)) == 1 then
            path[#path + 1] = j; inP[j] = true
            if ext() then return true end
            path[#path] = nil; inP[j] = nil
          end
        end
      end
      if ext() then return path end
    end
  end
end
drag(chain(3)); assert(toast() == "Too short", toast())
local junk
for s = 1, 48 do
  local p = chain(4, s)
  if p then
    local w = ""; for _, i in ipairs(p) do w = w .. G.P.grid:sub(i, i) end
    if not InDict(w) and not G.P.byWord[w] then junk = p; break end
  end
end
assert(junk, "found a non-word path")
if junk then
  local h0 = #G.rec.b
  drag(junk); assert(toast() == "Not a word" and #G.rec.b == h0, "invalid word: " .. toast())
end
local bw = bonusWords(7)
assert(#bw >= 7, "enough ordinary words in the grid")
assert(G.rec.h == 0 and G.rec.bp == 0 and not G.hintBtn.enabled, "no hints at the start")
G:Hint(); assert(toast():find("Find 3 more words"), "hint refused: " .. toast())
drag(bw[1][2]); assert(G.bonus[bw[1][1]] and G.rec.bp == 1, "ordinary word counts toward a hint")
assert(toast():find("1/3"), toast())
assert(G.pips[1].shown and not G.pips[2].shown, "meter pips")
drag(bw[1][2]); assert(toast() == "Already found" and G.rec.bp == 1, "repeated word")
drag(bw[2][2]); drag(bw[3][2])
assert(G.rec.h == 1 and G.rec.bp == 0 and toast():find("hint earned"), "3 words earn a hint: " .. toast())
assert(G.hintBtn.enabled and G.hintBtn.text.text == "Hint (1)", "hint button ready")
print("wordtrails: words + hint meter OK (" .. bw[1][1] .. ", " .. bw[2][1] .. ", " .. bw[3][1] .. ")")

-------------------------------------------------- hint use
local target = themeWord(false)
assert(G:Hint() == true and G.rec.hw == target.word and G.rec.hu == 1, "hint outlines the next theme word")
for i = 1, 48 do assert(G.cells[i].glow.shown == (G.P.owner[i] == target), "outline on the hinted word only") end
assert(not G.hintBtn.enabled, "one outline at a time")
drag(bw[4][2]); drag(bw[5][2]); drag(bw[6][2])
assert(G.rec.h == 1, "second hint banked")
assert(G:Hint() == false and toast() == "Find the outlined word first", toast())
drag(target.cells)
assert(G.found[target.word], "hinted word found")
for i = 1, 48 do assert(not G.cells[i].glow.shown, "outline gone once found") end
assert(G.hintBtn.enabled, "hint button back")
print("wordtrails: hints OK")

-------------------------------------------------- Trail word, then finish
local tr = themeWord(true)
drag(tr.cells)
assert(G.found[tr.word] and toast() == "Trail word!  " .. tr.word, "trail word celebrated: " .. toast())
local fl = G.cells[tr.cells[1]].bg.color
assert(math.abs(fl[3] - 0xc2 / 255) < 1e-6, "found word flashes")
RunUpdates(12)
for _, i in ipairs(tr.cells) do
  local col = G.cells[i].bg.color
  assert(math.abs(col[1] - 0xf2 / 255) < 1e-6 and math.abs(col[2] - 0xc9 / 255) < 1e-6, "trail letters gold")
end
local rest = {}
for _, e in ipairs(G.P.words) do if not G.found[e.word] then rest[#rest + 1] = e end end
for k = 1, #rest - 1 do drag(rest[k].cells) end
assert(not G.done, "not done before the last word")
G.elapsed = 125
drag(rest[#rest].cells)
assert(G.done and G.rec.done, "puzzle complete")
assert(#G.sel == 0, "nothing selected")
RunTimers(1.5)
local sp = G.statsPanel
assert(sp:IsShown() and sp.title.text == "Today's Trail complete!", "completion panel")
assert(sp.result.text:find("2:05") and sp.result.text:find("with 1 hint") and sp.result.text:find(tr.word), sp.result.text)
assert(sp.summary:IsShown(), "summary grid")
local s = IFE.db.wordtrails.stats
assert(s.solved == 1 and s.clean == 0 and s.dailies == 1 and s.streak == 1 and s.maxStreak == 1, "stats after a hinted daily")
assert(sp.nums[1].text == "1" and sp.nums[4].text == "1", "stats shown")
local log = G.rec.log
assert(log:sub(1, 2) == "ww" and log:find("h") and log:find("t"), "order log " .. log)
assert(sp.summary.order[#log].shown and not sp.summary.order[#log + 1].shown, "order strip")
assert(def.status():find("^Today's trail solved in 2:05"), def.status())
-- further input is ignored
click(1); assert(#G.sel == 0, "board locked when done")
print("wordtrails: completion OK (" .. G.P.clue .. ")")

-------------------------------------------------- streaks over the next days (no hints)
local function solveAll()
  for _, e in ipairs(G.P.words) do if not G.found[e.word] then drag(e.cells) end end
  RunTimers(1.5)
end
DAY = DAY + 1
G:LoadDaily()
assert(G.mode == "daily" and G.P.id == DailyId(DAY) and not G.done, "next day's puzzle")
solveAll()
assert(s.streak == 2 and s.maxStreak == 2 and s.clean == 1 and s.solved == 2, "streak grows; hint-free solve")
DAY = DAY + 2 -- missed a day
G:ShowStats(false)
assert(sp.title.text == "Statistics" and sp.nums[4].text == "0", "a missed day shows a broken streak")
G:LoadDaily(); solveAll()
assert(s.streak == 1 and s.maxStreak == 2 and s.dailies == 3, "streak restarts after a gap")
print("wordtrails: streaks OK")

-------------------------------------------------- archive
G:ShowArchive()
local ap = G.archivePanel
assert(ap:IsShown() and #ap.keys == #L, "archive lists every puzzle")
assert(G:PuzzleState(DailyId(DAY)) == "solved", "solved mark")
local pick
for i = 1, #L do if G:PuzzleState(i) == "fresh" then pick = i; break end end
assert(pick and ap.keys[pick].state == nil, "fresh puzzle")
ap.keys[pick]:Click()
assert(G.mode == "archive" and G.P.id == pick and not ap:IsShown(), "archive key opens the puzzle")
assert(G.titleLabel.text == "Word Trail #" .. pick, G.titleLabel.text)
local aw = themeWord(false)
drag(aw.cells)
local ab = bonusWords(1)[1]
drag(ab[2])
G.elapsed = 77
G:ShowArchive()
assert(G:PuzzleState(pick) == "started" and ap.keys[pick].state == "In progress", "in-progress mark")
ap:Hide()
print("wordtrails: archive OK (#" .. pick .. ")")

-------------------------------------------------- save / restore across a reload
F:Hide() -- OnHide saves
local function copy(t) local o = {} for k, v in pairs(t) do o[k] = type(v) == "table" and copy(v) or v end return o end
IFE.db.wordtrails = copy(IFE.db.wordtrails)
local f2 = CreateFrame("Frame", nil, UIParent)
local G2 = def.create(f2); G2.frame = f2
G2:OnShow()
G, board = G2, G2.board
assert(G2.mode == "archive" and G2.P.id == pick, "reopens the last puzzle")
assert(G2.found[aw.word] and G2.locked[aw.cells[1]] and G2.bonus[ab[1]] and G2.rec.bp == 1, "progress restored")
assert(G2.elapsed == 77, "time restored " .. tostring(G2.elapsed))
assert(shownLines(G2.foundLines) == #aw.cells - 1, "found lines redrawn")
-- today's solved daily is restored as done
G2:LoadDaily()
assert(G2.done and G2.mode == "daily", "solved daily stays solved")
-- a corrupt or stale record starts fresh
IFE.db.wordtrails.archive[IFE.WordTrailsKey(pick)].g = "XXXX"
G2:LoadPuzzle(pick)
assert(not G2.found[aw.word] and #G2.rec.f == 0, "stale save ignored")
-- restart
drag(aw.cells); G2:Restart()
assert(not G2.found[aw.word] and not G2.locked[aw.cells[1]], "restart clears the puzzle")
print("wordtrails: save/restore OK")

-------------------------------------------------- one-time migration of index-keyed saves
local Key = IFE.WordTrailsKey
local n = #L
local today = DailyId(DAY)
local A, B, C = 3, 7, 5
if A == today then A = 4 end
if B == today then B = 8 end
if C == today then C = 6 end
local dailyWord = Parse(today).words[1].word
local archWord = Parse(C).words[1].word
IFE.db.wordtrails = {
  solvedIds = { [A] = true, [B] = true, [999] = true },
  archive = { [C] = { g = L[C].grid, f = { archWord }, b = {}, bp = 0, h = 0, hu = 0, t = 12, log = "w" } },
  daily = { day = DAY, pid = today, g = L[today].grid, f = { dailyWord }, b = {}, bp = 0, h = 0, hu = 0, t = 30, log = "w" },
  last = { mode = "archive", pid = C },
  stats = { solved = 2, clean = 1, dailies = 0, streak = 0, maxStreak = 3 },
}
local db = IFE.db.wordtrails
local origOf = {}
for i = 1, n do origOf[L[i]] = i end
G2:ShowArchive(); G2.archivePanel:Hide()
assert(db.idKeys == true, "migration marked done")
assert(db.solvedIds[Key(A)] and db.solvedIds[Key(B)] and db.solvedIds[A] == nil and db.solvedIds[B] == nil, "solved ids moved to puzzle keys")
assert(db.solvedIds[999] == true, "unmappable keys left alone")
assert(db.archive[Key(C)] and db.archive[C] == nil and db.archive[Key(C)].t == 12, "archive moved to puzzle keys")
assert(db.daily.key == Key(today) and db.last.key == Key(C), "daily + last tagged with keys")
assert(db.stats.solved == 2 and db.stats.maxStreak == 3, "stats untouched")
assert(G2:PuzzleState(A) == "solved" and G2:PuzzleState(B) == "solved" and G2:PuzzleState(C) == "started", "marks after migration")
-- the migration never runs twice
db.solvedIds[1] = true
G2:ShowArchive(); G2.archivePanel:Hide()
assert(db.solvedIds[1] == true and (Key(1) == Key(A) or db.solvedIds[Key(1)] == nil), "no second migration")
db.solvedIds[1] = nil
-- reorder the data file: marks, archive progress and today's daily follow their puzzles
local orig = {}
for i = 1, n do orig[i] = L[i] end
for i = 1, n do L[i] = orig[n + 1 - i] end
local solvedHere = 0
for i = 1, n do
  local o = origOf[L[i]]
  local st = G2:PuzzleState(i)
  if o == A or o == B then assert(st == "solved", "solved mark follows puzzle " .. o); solvedHere = solvedHere + 1
  elseif o == C then assert(st == "started", "in-progress mark follows puzzle " .. o)
  elseif o == today then assert(st == "started", "today's daily follows its puzzle")
  else assert(st == "fresh", "puzzle " .. o .. " now at " .. i .. " is fresh, got " .. st) end
end
assert(solvedHere == 2, "two solved puzzles")
G2:LoadDaily()
assert(G2.mode == "daily" and G2.P.entry == orig[today] and G2.found[dailyWord] and G2.elapsed == 30, "today's daily kept its puzzle + progress")
G2:LoadPuzzle(n + 1 - C)
assert(G2.P.entry == orig[C] and G2.found[archWord] and G2.elapsed == 12, "archive progress follows its puzzle")
local f3 = CreateFrame("Frame", nil, UIParent)
local G3 = def.create(f3); G3.frame = f3; G3:OnShow()
assert(G3.mode == "archive" and G3.P.entry == orig[C], "last puzzle reopened by key")
for i = 1, n do L[i] = orig[i] end
print("wordtrails: index -> id migration, reorder-safe marks + daily OK")

IFE.DayNumber = realDay
print("WORDTRAILS PASSED")
