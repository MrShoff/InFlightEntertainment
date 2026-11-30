-- Minesweeper: generation, safe first dig, flood fill, flags, chording, win, loss,
-- daily determinism, timer, keyboard, save/restore across a simulated /reload, menu status.
local IFE = InFlightEntertainment
local function fire(event, ...) for _, f in ipairs(ALL) do f:Fire("OnEvent", event, ...) end end
local function find(root, pred) if pred(root) then return root end for _, c in ipairs(root.children) do local r = find(c, pred) if r then return r end end end

-- mock additions: keyboard state, shift key, shown icons
local Obj = getmetatable(UIParent)
function Obj:EnableKeyboard(e) self.keyboard = e end
function Obj:SetPropagateKeyboardInput(p) self.propagate = p end
local SHIFT = false
function IsShiftKeyDown() return SHIFT end
SOUNDKIT = { IG_QUEST_LIST_COMPLETE = 878, IG_QUEST_LOG_ABANDON_QUEST = 846 }
local played = {}
function PlaySound(id) played[id] = (played[id] or 0) + 1 end
local COMBAT = false
function InCombatLockdown() return COMBAT end

math.randomseed(42)
fire("ADDON_LOADED", "InFlightEntertainment"); fire("PLAYER_LOGIN")
SlashCmdList.INFLIGHTENTERTAINMENT("")
local F = IFE.frame
assert(F:IsShown())
local function card() return find(F, function(o) return o.def and o.def.key == "mines" end) end
assert(card(), "menu card")
-- the menu shows only six cards, so ask the game for its status line directly
local function status() local c = card() return c.def.status(IFE.instances.mines) end
assert(status() == "Today's Easy, Medium and Hard boards await", status())
local function back() find(F, function(o) return o.text and type(o.text) == "table" and o.text.text == "< Back to Menu" end):Click() end

assert(IFE:StartGame("mines"))
local G = IFE.instances.mines
assert(G and G.frame:IsShown() and G.g, "game open")
local day = IFE.DayNumber()
local g = G.g
assert(g.mode == "daily" and g.diff == "easy" and g.day == day, "opens on today's Easy daily")
assert(G.title.text:find("^Daily Easy"))
assert(G.frame.keyboard == true and G.frame.propagate == true, "keyboard captured with propagation")

local function count(t, v) local n = 0 for i = 1, #t do if t[i] == v then n = n + 1 end end return n end
local function mines() local n = 0 for i = 1, G.n do if G.mine[i] then n = n + 1 end end return n end
local function opened() return count(G.st, 1) end
local function L(i) G.cells[i]:Fire("OnClick", "LeftButton") end
local function R(i) G.cells[i]:Fire("OnClick", "RightButton") end
local function key(k) G.frame:Fire("OnKeyDown", k) end

-------------------------------------------------- generation
local SIZES = { easy = { 9, 9, 10 }, medium = { 16, 16, 40 }, hard = { 16, 30, 99 } }
for _, d in ipairs({ "easy", "medium", "hard" }) do
    G.diffBtns[d]:Click()
    local s = SIZES[d]
    assert(G.n == s[1] * s[2] and mines() == s[3], d .. " size/mines")
    assert(G.board.w == s[2] * G.size.pitch - 1 + 10 and G.board.w <= 676, d .. " fits width " .. G.board.w)
    assert(G.board.h + 80 + 20 <= 548, d .. " fits height " .. G.board.h)
    local st = G.g.start
    assert(not G.mine[st] and G.adj[st] == 0, "start cell is a zero")
    assert(G.cells[st].icon.shown and G.cells[st].icon.texture:find("circle$"), "start marker shown")
    for i = G.n + 1, #G.cells do assert(not G.cells[i].shown, "spare pooled cells hidden") end
    for i = 1, G.n do assert(G.cells[i].shown) end
end
local poolSize = #G.cells
assert(poolSize == 480, "pool grew to the Hard board")
G.diffBtns.easy:Click(); assert(#G.cells == poolSize, "cells reused")
print("mines: board sizes + generation OK")

-------------------------------------------------- daily determinism
local snapMines = G.g.mines
local copyRec = IFE.db.mines.games.daily_easy
IFE.db.mines.games.daily_easy = nil
G:LoadDaily("easy")
assert(G.g ~= copyRec and G.g.mines == snapMines and G.g.start == copyRec.start, "daily board is the same layout")
G.diffBtns.medium:Click(); local medMines = G.g.mines
assert(medMines ~= snapMines)
local realDay = IFE.DayNumber
IFE.DayNumber = function() return realDay() + 1 end
IFE.db.mines.games.daily_easy = nil
G:LoadDaily("easy"); assert(G.g.mines ~= snapMines and G.g.day == day + 1, "tomorrow differs")
IFE.DayNumber = realDay
IFE.db.mines.games.daily_easy = nil
G:LoadDaily("easy"); assert(G.g.mines == snapMines)
g = G.g
print("mines: daily determinism OK")

-------------------------------------------------- safe first click anywhere (random boards)
for trial = 1, 30 do
    G:LoadRandom("hard", true)
    assert(G.g.mode == "random" and mines() == 99)
    -- click a mine on purpose when there is one
    local target
    for i = 1, G.n do if G.mine[i] then target = i; break end end
    L(target)
    assert(not G.g.done and G.g.started, "first click never loses")
    assert(mines() == 99, "mine count kept after relocation")
    assert(G.st[target] == 1 and G.adj[target] == 0, "first click opens a zero")
    for _, j in ipairs(G.nb[target]) do assert(G.st[j] == 1, "area opened around the first click") end
end
-- relocation is deterministic for the same board + click
local function copy(t) if type(t) ~= "table" then return t end local r = {} for k, v in pairs(t) do r[copy(k)] = copy(v) end return r end
G:LoadRandom("hard", true)
local fresh = copy(G.g)
local target; for i = 1, G.n do if G.mine[i] then target = i; break end end
L(target); local after1 = G.g.mines
G:Load(copy(fresh)); L(target)
assert(G.g.mines == after1 and G.g.mines ~= fresh.mines, "same click, same relocation")
print("mines: safe first click (30 random Hard boards) OK")

-------------------------------------------------- reveal, flood fill, flags, chording on the daily
G.diffBtns.easy:Click()
assert(G.g.mode == "random" and G.g.diff == "easy", "random mode sticks across difficulties")
G.dailyBtn:Click(); g = G.g
assert(g.mode == "daily" and g.mines == snapMines and not g.started)
-- flags before the first dig don't start the clock
local someHidden = (g.start % 81) + 1
if G.mine[someHidden] then someHidden = someHidden + 1 end
R(someHidden); assert(G.st[someHidden] == 2 and G.counter.value.text == "009" and not g.started)
R(someHidden); assert(G.st[someHidden] == 0 and G.counter.value.text == "010")
RunUpdates(20); assert(g.time == 0, "timer waits for the first dig")
L(g.start)
assert(g.started and opened() > 1, "flood fill from the start")
assert(not G.cells[g.start].icon.shown, "start marker gone once started")
-- flood invariants: every opened zero has all neighbours open; no mine is open
for i = 1, G.n do
    if G.st[i] == 1 then
        assert(not G.mine[i])
        assert(G.cells[i].num.text == (G.adj[i] > 0 and tostring(G.adj[i]) or ""))
        if G.adj[i] == 0 then for _, j in ipairs(G.nb[i]) do assert(G.st[j] == 1, "zero opened its neighbours") end end
    end
end
assert(IFE.db.mines.stats.easy.played == 1)
-- clicking a flagged cell with the left button does nothing
local hid
for i = 1, G.n do if G.st[i] == 0 and not G.mine[i] then hid = i; break end end
R(hid); L(hid); assert(G.st[hid] == 2, "flag protects from digging")
R(hid); assert(G.st[hid] == 0)
-- flag mode toggles: left click flags, shift-left digs
G.flagBtn:Click(); assert(G.flagMode and G.flagBtn.text.text == "Flag Mode: On")
L(hid); assert(G.st[hid] == 2, "flag mode: left click flags")
L(hid); assert(G.st[hid] == 0)
SHIFT = true; L(hid); SHIFT = false
assert(G.st[hid] == 1, "shift-click digs in flag mode")
G.flagBtn:Click(); assert(not G.flagMode)
SHIFT = true; local hid2; for i = 1, G.n do if G.st[i] == 0 then hid2 = i; break end end
L(hid2); SHIFT = false; assert(G.st[hid2] == 2, "shift-click flags normally"); R(hid2)

-- chording: find an open number, flag its mines, click it
local chorded = false
for i = 1, G.n do
    if G.st[i] == 1 and G.adj[i] > 0 then
        local hiddenSafe = false
        for _, j in ipairs(G.nb[i]) do if G.st[j] == 0 and not G.mine[j] then hiddenSafe = true end end
        if hiddenSafe then
            L(i) -- unsatisfied: nothing happens
            for _, j in ipairs(G.nb[i]) do assert(not (G.st[j] == 1 and G.mine[j])) end
            local before = opened()
            assert(before == opened())
            for _, j in ipairs(G.nb[i]) do if G.mine[j] and G.st[j] == 0 then R(j) end end
            L(i)
            for _, j in ipairs(G.nb[i]) do assert(G.st[j] ~= 0, "chord opened every unflagged neighbour") end
            assert(opened() > before)
            chorded = true
            break
        end
    end
end
assert(chorded, "found a number to chord")
print("mines: flood fill, flags, flag mode, chording OK (" .. opened() .. " open)")

-------------------------------------------------- timer + keyboard
local t0 = g.time
RunUpdates(20); assert(g.time > t0, "timer runs")
local t1 = g.time
F:Hide(); RunUpdates(50); assert(g.time == t1, "timer paused while hidden"); assert(G.frame.keyboard == false)
F:Show(); assert(G.frame.keyboard == true)
key("ESCAPE"); assert(G.frame.propagate == true, "Escape passes through")
key("SPACE"); assert(G.frame.propagate == true, "Space passes through without a cursor")
key("UP"); assert(G.frame.propagate == false and G.cursor and G.cursorFrame.shown, "arrows show a cursor")
-- walk to a hidden safe cell and flag/dig it by keyboard
local tgt; for i = 1, G.n do if G.st[i] == 0 and not G.mine[i] then tgt = i; break end end
while G.cursor ~= tgt do
    local r, c = math.floor((G.cursor - 1) / 9), (G.cursor - 1) % 9
    local tr, tc = math.floor((tgt - 1) / 9), (tgt - 1) % 9
    if r ~= tr then key(r < tr and "DOWN" or "UP") else key(c < tc and "RIGHT" or "LEFT") end
end
key("F"); assert(G.st[tgt] == 2, "F flags"); key("F")
key("SPACE"); assert(G.st[tgt] == 1, "Space digs")
COMBAT = true; fire("PLAYER_REGEN_DISABLED"); assert(G.frame.keyboard == false, "no keyboard capture in combat")
COMBAT = false; fire("PLAYER_REGEN_ENABLED"); assert(G.frame.keyboard == true)
-- REGEN_DISABLED fires before lockdown starts: InCombatLockdown() is still false in its handler
do
    local cur, st0 = G.cursor, {}
    for i = 1, #G.st do st0[i] = G.st[i] end
    fire("PLAYER_REGEN_DISABLED")
    assert(G.frame.keyboard == false, "keyboard released as combat starts")
    key("RIGHT"); key("F"); key("SPACE"); key("ENTER")
    assert(G.cursor == cur and G.frame.propagate == true, "no cursor moves in combat")
    for i = 1, #G.st do assert(G.st[i] == st0[i], "no digs or flags in combat") end
    fire("PLAYER_REGEN_ENABLED"); assert(G.frame.keyboard == true, "keyboard back after combat")
end
L(tgt); assert(not G.cursorFrame.shown, "mouse click hides the cursor")
print("mines: timer + keyboard OK")

-------------------------------------------------- /reload: progress restored from SavedVariables
R((function() for i = 1, G.n do if G.st[i] == 0 then return i end end end)())
local snap = { state = table.concat(G.st), mines = g.mines, time = g.time, left = G.counter.value.text }
back()
local line = status()
assert(line:find("^Daily Easy in progress, %d+:%d%d$"), line)
G.frame:Hide(); IFE.instances.mines = nil
IFE.db.mines = copy(IFE.db.mines)
assert(IFE:StartGame("mines"))
local G2 = IFE.instances.mines
assert(G2 ~= G); G = G2; g = G.g
assert(g.mode == "daily" and table.concat(G.st) == snap.state and g.mines == snap.mines and g.time == snap.time)
assert(G.counter.value.text == snap.left and G.clock.value.text == string.format("%d:%02d", math.floor(g.time / 60), math.floor(g.time) % 60))
print("mines: progress restored after reload (" .. G.clock.value.text .. ", " .. opened() .. " open)")

-------------------------------------------------- win the daily
for i = 1, G.n do if not G.mine[i] and G.st[i] ~= 1 then if G.st[i] == 2 then R(i) end L(i) end end
assert(g.done and g.won, "daily cleared")
for i = 1, G.n do if G.mine[i] then assert(G.st[i] == 2, "mines auto-flagged on a win") end end
local st = IFE.db.mines.stats.easy
assert(st.won == 1 and st.played == 1 and st.daily == 1 and st.best == g.time, "stats")
assert(G.summary.shown and G.summary.title.text == "Board Cleared!" and G.summary.ok.text.text == "Close")
assert(G.summary.rows[3].text == "1 of 1" and G.toast.text.text == "Cleared! A new best time")
assert(played[878] == 1, "win sound")
key("UP"); assert(G.frame.propagate == true, "no capture once finished")
G.summary.ok:Click(); assert(not G.summary.shown)
L(1); assert(G.summary.shown, "clicking a finished board shows the result again"); G.summary.ok:Click()
back()
assert(status():find("^Daily Easy: %d+:%d%d %(1/3 cleared%)$"), status())
print("mines: daily won, menu: " .. status())

-------------------------------------------------- lose a random board, try again
assert(IFE:StartGame("mines")); G = IFE.instances.mines
assert(G.g.won, "cleared daily stays cleared")
G.newBtn:Click(); g = G.g
assert(g.mode == "random" and g.diff == "easy" and not g.started)
L(g.start)
local bomb; for i = 1, G.n do if G.mine[i] and G.st[i] == 0 then bomb = i; break end end
local wrong; for i = 1, G.n do if not G.mine[i] and G.st[i] == 0 then wrong = i; break end end
R(wrong); L(bomb)
assert(g.done and not g.won and g.boom == bomb, "dug a mine")
assert(G.cells[bomb].icon.texture:find("mines_mine$") and G.cells[bomb].icon.shown, "exploded mine drawn")
assert(G.cells[wrong].cross.shown, "wrong flag crossed out")
for i = 1, G.n do if G.mine[i] and i ~= bomb then assert(G.cells[i].icon.shown and G.cells[i].icon.texture:find("mines_mine$")) end end
assert(G.summary.title.text == "Boom!" and G.summary.ok.text.text == "Try Again" and played[846] == 1)
assert(st.played == 2 and st.won == 1)
local m0 = g.mines
G.summary.ok:Click()
assert(G.g == g and not g.done and not g.started and g.mines == m0 and opened() == 0 and g.time == 0, "same board again")
-- lose via a bad chord: flag the wrong neighbour of a number
L(g.start)
local done = false
for i = 1, G.n do
    if G.st[i] == 1 and G.adj[i] == 1 then
        local safe, mine
        for _, j in ipairs(G.nb[i]) do
            if G.st[j] == 0 then if G.mine[j] then mine = j else safe = safe or j end end
        end
        if safe and mine then
            R(safe); L(i)
            assert(g.done and not g.won and G.mine[g.boom], "bad chord loses")
            done = true; break
        end
    end
end
assert(done, "found a chord to get wrong")
assert(st.played == 3 and st.won == 1)
print("mines: losses + try again OK")

-------------------------------------------------- new day, corrupt saves
G.summary.new:Click(); assert(G.g ~= g and G.g.mode == "random" and not G.summary.shown)
G.diffBtns.hard:Click(); assert(G.g.diff == "hard" and G.g.mode == "random")
G.dailyBtn:Click(); assert(G.g.mode == "daily" and G.g.diff == "hard" and G.g.day == day)
IFE.DayNumber = function() return realDay() + 1 end
F:Hide(); F:Show()
assert(G.g.day == day + 1, "untouched daily moves on to a new day")
IFE.DayNumber = realDay
IFE.db.mines.games.daily_easy.state = "junk"
G.diffBtns.easy:Click()
assert(G.g.mode == "daily" and #G.g.state == 81 and not G.g.done, "invalid save replaced")
back()
F:Hide()
print("MINESWEEPER PASSED")
