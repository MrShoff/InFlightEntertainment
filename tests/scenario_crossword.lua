-- Crossword: data checks + a full play-through via the UI (clicks and keys).
if not IsShiftKeyDown then function IsShiftKeyDown() return SHIFT == true end end

local IFE = InFlightEntertainment
local function fire(event, ...) for _, f in ipairs(ALL) do f:Fire("OnEvent", event, ...) end end
local function find(root, pred) if pred(root) then return root end for _, c in ipairs(root.children) do local r = find(c, pred) if r then return r end end end
local function btnIn(root, label) return find(root, function(o) return o.text and type(o.text) == "table" and o.text.text == label end) end

-- a save from the old 5x5 bank: progress must be dropped cleanly, lifetime stats kept
local today0 = IFE.DayNumber()
InFlightEntertainmentDB = { crossword = {
  daily = { day = today0, pid = (today0 % 62) + 1, l = "#ABCDEFGHIJKLMNOPQRSTUVWX#", m = ".........................", t = 30 },
  archive = { [1] = { l = "ABC", m = "...", t = 5 }, [2] = { l = 12 } },
  solvedIds = { [1] = true, [7] = true }, last = { mode = "archive", pid = 7 },
  stats = { solved = 5, dailies = 3, streak = 0, maxStreak = 4, clean = 2 } } }
fire("ADDON_LOADED", "InFlightEntertainment"); fire("PLAYER_LOGIN"); RunTimers(1)
local F = IFE.frame
SlashCmdList.INFLIGHTENTERTAINMENT("")
assert(F:IsShown(), "window open")

-------------------------------------------------- data: every puzzle is a legal mini
local P = InFlightEntertainment_Crosswords
assert(#P >= 55, "about 60 puzzles, got " .. #P)
local Parse = IFE.CrosswordParse
local sizes = {}
for id = 1, #P do
  local p = Parse(id)
  assert(p.numbersOk, "clue numbers match the grid in puzzle " .. id)
  sizes[p.W] = (sizes[p.W] or 0) + 1
  assert(p.W == p.H and p.W >= 6 and p.W <= 8, "size " .. id)
  local blacks = 0
  for _, c in ipairs(p.cells) do if not c.sol then blacks = blacks + 1 end end
  assert(blacks <= p.W * p.W / 4, "black squares in puzzle " .. id)
  local seen = {}
  for _, w in ipairs(p.words) do
    assert(#w.cells >= 3, "entry length in puzzle " .. id)
    assert(type(w.clue) == "string" and #w.clue > 2, "clue text in puzzle " .. id)
    assert(not seen[w.answer], "repeated answer " .. w.answer .. " in puzzle " .. id)
    seen[w.answer] = true
  end
  for i, c in ipairs(p.cells) do
    local m = p.cells[#p.cells + 1 - i] -- 180-degree partner
    assert((c.sol == nil) == (m.sol == nil), "symmetry in puzzle " .. id)
    if c.sol then assert(c.A and c.D, "every white square is in an across and a down entry (" .. id .. ")") end
  end
end
assert((sizes[7] or 0) >= #P * 0.75, "mostly 7x7")
print("crossword data OK:", #P, "puzzles", "6x6:", sizes[6] or 0, "7x7:", sizes[7] or 0, "8x8:", sizes[8] or 0)

-------------------------------------------------- open the game from its menu card
local card = find(F, function(o) return o.def and o.def.key == "crossword" end)
assert(card.status.text == "Today's crossword is waiting", "card status before playing: " .. tostring(card.status.text))
card:Click()
local X = IFE.instances.crossword
assert(X and X.mode == "daily", "daily loads first")
local day = IFE.DayNumber()
assert(X.P.id == (day % #P) + 1, "daily chosen from the day number")
assert(X.titleLabel.text == "Daily Crossword")
assert(card.def.title == "Crossword")
assert(next(X.letters) == nil and X.elapsed == 0, "old-bank daily save discarded")
assert(next(IFE.db.crossword.solvedIds) == nil and IFE.db.crossword.stats.solved == 5, "old solved ids dropped, stats kept")

-- keyboard capture: only handled keys are swallowed
X.frame.SetPropagateKeyboardInput = function(self, v) self.prop = v end
local function key(k) X.frame:Fire("OnKeyDown", k) end
key("ESCAPE"); assert(X.frame.prop == true, "Escape passes through")
key("F1"); assert(X.frame.prop == true, "other keys pass through")

-- selection, direction toggles, arrows
local p = X.P
local first = p.across[1]
assert(X.sel == first.cells[1] and X.dir == "A", "starts on 1-Across")
assert(X.barTag.text == first.num .. "A" and X.barText.text == first.clue, "clue bar shows the active clue")
key("SPACE"); assert(X.dir == "D" and X.frame.prop == false, "Space toggles to Down (and is swallowed)")
X.cellPool[X.sel]:Click(); assert(X.dir == "A", "clicking the selected square toggles back")
key("RIGHT"); assert(X.sel == first.cells[2], "right arrow moves along the word")
key("DOWN"); assert(X.dir == "D" and X.sel == first.cells[2], "perpendicular arrow turns first")
key("DOWN"); assert(p.cells[X.sel].r == p.cells[first.cells[2]].r + 1, "then moves")
key("TAB"); assert(X:Word(X.sel) ~= nil, "tab moves to a clue")

-- clue list rows are clickable and highlight the active clue; the list scrolls to keep it in view
local function rowFor(w) for _, r in ipairs(X.lists[w.dir].rows) do if r.word == w then return r end end end
assert(X.listH > 0 and X.cellPool[p.across[1].cells[1]].w >= 44, "7x7 squares stay large")
local lastDown = p.down[#p.down]
rowFor(lastDown):Click()
local lr = rowFor(lastDown)
assert(lr.y + lr.h <= X.scroll + 496 and lr.y >= X.scroll, "active clue scrolled into view")
X.scrollFrame:Fire("OnMouseWheel", 1); assert(X.scroll >= 0)
rowFor(first):Click()
assert(X.dir == "A" and X.sel == first.cells[1], "clicking a clue selects it")

-- wrong letter -> check square marks red; typing over clears; backspace clears
local sol1 = p.cells[first.cells[1]].sol
local wrongL = sol1 == "Z" and "Q" or "Z"
key(wrongL); assert(X.letters[first.cells[1]] == wrongL and X.sel == first.cells[2], "typing fills and advances")
rowFor(first):Click()
assert(X.sel == first.cells[2], "clue click goes to the first empty square")
key("LEFT"); assert(X.sel == first.cells[1])
X.checkBtn:Click(); assert(X.popups.check:IsShown(), "check menu opens")
btnIn(X.popups.check, "Square"):Click()
assert(X.marks[first.cells[1]] == "x" and X.usedCheck, "wrong square marked")
assert(X.cellPool[first.cells[1]].tint.shown, "wrong square tinted red")
X.usedCheck = false -- (keep the daily a clean solve for the stats test below)
key("BACKSPACE"); assert(X.letters[first.cells[1]] == nil and X.marks[first.cells[1]] == nil, "backspace clears")

-- type the across answers through the keyboard
local function typeWord(w)
  rowFor(w):Click()
  for _, idx in ipairs(w.cells) do
    if not X.letters[idx] then
      assert(X.sel == idx, "cursor at the next empty square")
      key(p.cells[idx].sol)
    end
  end
end
for k = 1, #p.across - 1 do typeWord(p.across[k]) end
assert(rowFor(p.across[1]).full, "completed clues are greyed")

-- timer runs while visible, pauses while hidden
local t0 = X.elapsed
RunUpdates(40); assert(X.elapsed > t0 + 1.5, "timer runs")
F:Hide(); local t1 = X.elapsed; RunUpdates(40); assert(X.elapsed == t1, "timer pauses while hidden")
SlashCmdList.INFLIGHTENTERTAINMENT(""); assert(X.frame:IsVisible())

-- progress survives a /reload: a fresh instance restores letters, timer and position
local def; for _, g in ipairs(IFE.games) do if g.key == "crossword" then def = g end end
local holder = CreateFrame("Frame", nil, UIParent)
local Y = def.create(holder); Y.frame = holder; Y:OnShow()
assert(Y.P.id == X.P.id and Y.mode == "daily")
local filled = 0
for i, c in ipairs(p.cells) do
  if c.sol then assert(Y.letters[i] == X.letters[i], "letter restored"); if X.letters[i] then filled = filled + 1 end end
end
assert(filled > 0 and math.abs(Y.elapsed - math.floor(X.elapsed)) <= 1, "timer restored")
holder:Hide()
back = btnIn(F, "< Back to Menu"); back:Click()
assert(card.status.text:find("in progress"), "card shows progress: " .. card.status.text)
card:Click()

-- finish with the last across word -> solved
typeWord(p.across[#p.across])
assert(X.done, "puzzle complete")
local s = IFE.db.crossword.stats
assert(s.solved == 6 and s.dailies == 4 and s.streak == 1 and s.best, "stats after daily")
RunTimers(2)
assert(X.statsPanel:IsShown(), "summary appears")
assert(X.statsPanel.result.text:find("without any help"), X.statsPanel.result.text)
key("A"); assert(X.frame.prop == true, "keys pass through once solved")
X.statsPanel:Hide()
btnIn(F, "< Back to Menu"):Click()
assert(card.status.text:find("^Today's crossword solved in"), card.status.text)
card:Click()
print("crossword daily solved by keyboard OK, time", s.best)

-------------------------------------------------- archive: check + reveal
X.archiveBtn:Click(); assert(X.archivePanel:IsShown(), "archive opens")
local pick = (X.P.id + 5) % #P + 1 -- not today's or tomorrow's daily
X.archivePanel.keys[pick]:Click()
assert(X.mode == "archive" and X.P.id == pick and not X.archivePanel:IsShown(), "archive puzzle loads")
assert(X.titleLabel.text == "Crossword #" .. pick)
p = X.P
local w1 = p.across[1]
rowFor(w1):Click()
for _, idx in ipairs(w1.cells) do key(p.cells[idx].sol == "A" and "B" or "A") end
assert(X:Word(X.sel) ~= w1, "a filled word jumps to the next clue")
rowFor(w1):Click()
X.checkBtn:Click(); btnIn(X.popups.check, "Word"):Click()
local wrongs = 0
for _, idx in ipairs(w1.cells) do if X.marks[idx] == "x" then wrongs = wrongs + 1 end end
assert(wrongs >= 1 and X.usedCheck, "word check marks wrong letters")
rowFor(w1):Click()
X.revealBtn:Click(); btnIn(X.popups.reveal, "Word"):Click()
for _, idx in ipairs(w1.cells) do
  assert(X.letters[idx] == p.cells[idx].sol and (X.marks[idx] == "r" or X.marks[idx] == "c"), "word revealed")
end
assert(X.cellPool[w1.cells[1]].corner.shown or X.marks[w1.cells[1]] == "c", "revealed corner mark")
key(w1.answer:sub(1, 1) == "Q" and "Z" or "Q")
assert(X.letters[w1.cells[1]] == p.cells[w1.cells[1]].sol, "revealed letters are locked")
X.revealBtn:Click(); btnIn(X.popups.reveal, "Puzzle"):Click()
assert(X.done and X.usedReveal, "reveal puzzle completes it")
assert(s.solved == 7 and s.dailies == 4 and s.clean == 3, "archive solve counted, not clean")
RunTimers(2); assert(X.statsPanel.result.text:find("reveals"), X.statsPanel.result.text)
X.statsPanel:Hide()

-- clear / restart
X.clearBtn:Click(); btnIn(X.popups.clear, "Restart"):Click()
assert(not X.done and next(X.letters) == nil and X.elapsed == 0, "restart clears the grid")
X.revealBtn:Click(); btnIn(X.popups.reveal, "Square"):Click()
assert(X.letters[X.sel] == p.cells[X.sel].sol)
X.clearBtn:Click(); btnIn(X.popups.clear, "Puzzle"):Click()
assert(X.letters[X.sel], "clear keeps revealed letters")

-- random picks an unsolved puzzle that isn't today's
X.randomBtn:Click()
assert(X.mode == "archive" and not IFE.db.crossword.solvedIds[X.P.id] and X.P.id ~= (day % #P) + 1, "random unsolved")
X:ShowArchive()
assert(X.archivePanel.sub.text:find("2 solved"), X.archivePanel.sub.text)
X.archivePanel:Hide()
print("crossword archive / check / reveal / random OK")

-------------------------------------------------- next day: streak continues
X.dailyBtn:Click(); assert(X.mode == "daily" and X.done, "today's daily stays solved")
local realDay = IFE.DayNumber
IFE.DayNumber = function() return day + 1 end
F:Hide(); SlashCmdList.INFLIGHTENTERTAINMENT("")
assert(X.mode == "daily" and X.day == day + 1 and not X.done, "new daily after midnight")
p = X.P
for _, w in ipairs(p.across) do typeWord(w) end
assert(X.done and s.streak == 2 and s.maxStreak == 4 and s.dailies == 5, "streak 2")
IFE.DayNumber = realDay
RunTimers(3)

-- statistics panel
X:ShowStats(false); assert(X.statsPanel.nums[1].text == "8", "stats panel shows solved count")
assert(X.statsPanel.result.text:find("^3 of "), X.statsPanel.result.text)
-- the archive keys fit the panel
local kp = X.archivePanel.keys[#P].points[1]
assert(-kp[3] + 30 < 450 - 50, "archive keys fit")

-------------------------------------------------- appending puzzles mid-day keeps today's daily
IFE.DayNumber = function() return day + 1 end
local dpid = IFE.db.crossword.daily.pid
assert(IFE.db.crossword.daily.day == day + 1 and dpid == ((day + 1) % #P) + 1, "today's daily record")
local nOrig = #P
local added = 0
repeat P[#P + 1] = P[(#P % nOrig) + 1]; added = added + 1 until ((day + 1) % #P) + 1 ~= dpid
X:LoadDaily()
assert(X.mode == "daily" and X.P.id == dpid and X.done, "daily keeps its puzzle after the bank grows")
btnIn(F, "< Back to Menu"):Click()
assert(card.status.text:find("^Today's crossword solved in"), "status after append: " .. card.status.text)
card:Click()
for _ = 1, added do P[#P] = nil end
IFE.DayNumber = realDay
print("crossword: daily pinned across bank append OK")

-------------------------------------------------- a missing version global never wipes progress
local cw = IFE.db.crossword
local nSolved, nArch = 0, 0
for _ in pairs(cw.solvedIds) do nSolved = nSolved + 1 end
for _ in pairs(cw.archive) do nArch = nArch + 1 end
assert(nSolved > 0 and nArch > 0, "have progress to protect")
local ver = InFlightEntertainment_CrosswordsVersion
InFlightEntertainment_CrosswordsVersion = nil
X:ShowArchive(); X.archivePanel:Hide()
local m1, m2 = 0, 0
for _ in pairs(cw.solvedIds) do m1 = m1 + 1 end
for _ in pairs(cw.archive) do m2 = m2 + 1 end
assert(m1 == nSolved and m2 == nArch and cw.bank == ver, "nil version keeps archive + solved ids")
InFlightEntertainment_CrosswordsVersion = "2"
X:ShowArchive(); X.archivePanel:Hide()
assert(next(cw.solvedIds) and cw.bank == ver, "non-number version keeps progress")
InFlightEntertainment_CrosswordsVersion = ver
print("crossword: version guard OK")

-------------------------------------------------- combat: REGEN_DISABLED fires before lockdown
local unsolved
for i = 1, #P do if not cw.solvedIds[i] and not cw.archive[i] then unsolved = i; break end end
X:LoadPuzzle(unsolved)
X.frame.EnableKeyboard = function(self, e) self.kb = e end
assert(not X.done and X.letters[X.sel] == nil, "fresh puzzle")
local sel0, dir0 = X.sel, X.dir
fire("PLAYER_REGEN_DISABLED")
assert(X.frame.kb == false, "crossword: keyboard released as combat starts")
key("A"); key("SPACE"); key("RIGHT")
assert(X.letters[sel0] == nil and X.sel == sel0 and X.dir == dir0 and X.frame.prop == true, "crossword: no key actions in combat")
fire("PLAYER_REGEN_ENABLED")
assert(X.frame.kb == true, "crossword: capture restored after combat")
key("A"); assert(X.letters[sel0] == "A", "crossword: typing works after combat")
print("crossword: no key actions during combat OK")
print("CROSSWORD PASSED")
