-- Memory Match: deals, daily determinism, match / mismatch / flip-back timing, wins and
-- stats, keyboard, timer pause, save/restore across a simulated /reload, menu status.
local IFE = InFlightEntertainment
local function fire(event, ...) for _, f in ipairs(ALL) do f:Fire("OnEvent", event, ...) end end

-- mock additions: texcoords, blend, alpha, keyboard state, sounds
local Obj = getmetatable(UIParent)
function Obj:SetTexCoord(...) self.tc = { ... } end
function Obj:EnableKeyboard(e) self.keyboard = e end
function Obj:SetPropagateKeyboardInput(p) self.propagate = p end
function Obj:SetAlpha(a) self.alpha = a end
SOUNDKIT = { LOOT_WINDOW_COIN_SOUND = 120, IG_QUEST_LOG_ABANDON_QUEST = 846, IG_QUEST_LIST_COMPLETE = 878 }
local played = {}
function PlaySound(id) played[id] = (played[id] or 0) + 1 end
local COMBAT = false
function InCombatLockdown() return COMBAT end

fire("ADDON_LOADED", "InFlightEntertainment"); fire("PLAYER_LOGIN")
local def
for _, d in ipairs(IFE.games) do if d.key == "memory" then def = d end end
assert(def and def.title == "Memory Match" and def.description and def.accent, "registered")
assert(def.status(nil) == "Today's Small, Medium and Large boards await", "fresh status: " .. def.status(nil))
do -- the menu icon draws into an 84x84 box
    local box = CreateFrame("Frame", nil, UIParent); box:SetSize(84, 84)
    def.drawIcon(box)
    assert(#box.children >= 4, "icon drawn")
end

assert(IFE:StartGame("memory"), "opens")
local G = IFE.instances.memory
assert(G and G.frame:IsShown(), "instance shown")
assert(G.g and G.g.mode == "daily" and G.g.size == "small", "starts on the daily small board")
assert(G.frame.keyboard == true and G.frame.propagate == true, "keyboard captured with propagation")

local SIZES = { small = { 4, 4 }, medium = { 5, 6 }, large = { 6, 6 } }

-------------------------------------------------- deal validity
local function checkDeal(icons, layout, n)
    assert(#layout == n and #icons == n / 2, "deal size")
    local count, distinct = {}, {}
    for _, k in ipairs(layout) do count[k] = (count[k] or 0) + 1 end
    for k = 1, n / 2 do
        assert(count[k] == 2, "icon " .. k .. " appears exactly twice")
        assert(type(icons[k]) == "string" and icons[k]:match("^Interface\\Icons\\"), "icon path")
        assert(not distinct[icons[k]], "icons are distinct")
        distinct[icons[k]] = true
    end
end
for key, rc in pairs(SIZES) do
    local n = rc[1] * rc[2]
    for seed = 1, 40 do
        local icons, layout = IFE.MemoryDeal(key, seed * 7777)
        checkDeal(icons, layout, n)
    end
end
print("memory: deals valid for all sizes")

-------------------------------------------------- layout fits the content area, cards pooled
for key, rc in pairs(SIZES) do
    G:SetSize_(key)
    assert(G.g.size == key and G.n == rc[1] * rc[2], "size " .. key)
    assert(G.board.w <= 676 and G.board.h <= 548 - 80 - 18, "board fits: " .. key .. " " .. G.board.w .. "x" .. G.board.h)
    local shown = 0
    for _, c in ipairs(G.cards) do if c.shown then shown = shown + 1 end end
    assert(shown == G.n, "exactly n cards shown")
    assert(G.cards[1].w >= 60, "generous cards")
end
assert(#G.cards == 36, "card pool caps at 36")
local pooled = G.cards[1]
G:SetSize_("small"); G:SetSize_("large")
assert(G.cards[1] == pooled and #G.cards == 36, "cards reused")
print("memory: sizes fit, cards pooled")

-------------------------------------------------- daily determinism
G:LoadDaily("medium")
local d1 = G.g
local icons2, layout2 = IFE.MemoryDeal("medium", d1.seed)
for i = 1, 30 do assert(layout2[i] == d1.layout[i], "same layout") end
for k = 1, 15 do assert(icons2[k] == d1.icons[k], "same icons") end
IFE.db.memory.games.daily_medium = nil
G:LoadDaily("medium")
assert(G.g ~= d1 and G.g.seed == d1.seed, "regenerated daily has the same seed")
for i = 1, 30 do assert(G.g.layout[i] == d1.layout[i], "regenerated daily layout identical") end
local other = IFE.db.memory.games.daily_small
assert(other and other.seed ~= d1.seed, "each size has its own daily")
G:LoadRandom("medium", true)
local r1 = G.g
G:LoadRandom("medium", true)
assert(G.g ~= r1 and G.g.mode == "random", "New Game deals a fresh random board")
print("memory: daily boards deterministic")

-------------------------------------------------- helpers
local function pairOf(i)
    for j = 1, G.n do if j ~= i and G.g.layout[j] == G.g.layout[i] then return j end end
end
local function nonMatch(i)
    for j = 1, G.n do if G.g.layout[j] ~= G.g.layout[i] and not G.matched[j] then return j end end
end
local function click(i) G.cards[i]:Fire("OnClick", "LeftButton") end
local function settle() RunUpdates(10) end

-------------------------------------------------- match, mismatch, flip-back timing
G:LoadRandom("small", true)
local g = G.g
local st = IFE.db.memory.stats.small
local played0 = st.played
assert(not g.started, "not started before the first card")
click(1)
assert(g.started and st.played == played0 + 1, "first card starts the game")
assert(G.cards[1].want == true and #G.up == 1 and g.moves == 0, "one card up, no move yet")
settle()
assert(G.cards[1].showing and G.cards[1].face.shown and not G.cards[1].back.shown and G.cards[1].icon.shown, "face shown after the flip")
assert(G.cards[1].icon.texture == g.icons[g.layout[1]], "icon painted")
click(1)
assert(#G.up == 1 and g.moves == 0, "clicking the same card again does nothing")

local m = nonMatch(1)
click(m)
assert(g.moves == 1 and #G.up == 2, "a mismatch counts a move and both stay up")
assert(not G.matched[1] and not G.matched[m], "mismatch isn't matched")
RunTimers(0.5); settle()
assert(G.cards[1].showing and G.cards[m].showing, "still up during the pause")
RunTimers(0.6); settle()
assert(#G.up == 0 and not G.cards[1].showing and not G.cards[m].showing, "mismatch turns back after the delay")
assert(G.cards[1].back.shown and not G.cards[1].icon.shown, "back painted again")

-- flip animation squashes horizontally mid-turn
click(1)
RunUpdates(1)
local cs = G.cards[1].cs
assert(G.cards[1].body.w < cs and G.cards[1].body.h == cs, "card squashes horizontally during a flip")
settle()
assert(G.cards[1].body.w == cs, "full width again after the flip")

-- clicking during the delay flips the pair back at once and continues with the new card
click(m)
assert(#G.up == 2 and g.moves == 2, "second mismatch")
local third = nonMatch(1)
for j = 1, G.n do if j ~= 1 and j ~= m and g.layout[j] ~= g.layout[1] and g.layout[j] ~= g.layout[m] then third = j break end end
click(third)
assert(#G.up == 1 and G.up[1] == third, "click during the pause: pair turned back, new card up")
assert(G.cards[1].want == false and G.cards[m].want == false and G.cards[third].want == true, "targets")
RunTimers(2); settle()
assert(#G.up == 1 and G.cards[third].showing, "the old timer doesn't turn the new card back")
-- clicking one of the two mismatched cards during the pause turns it up as a new first card
local miss = nonMatch(third)
click(miss); assert(#G.up == 2, "mismatch again")
click(third)
assert(#G.up == 1 and G.up[1] == third and G.cards[third].want == true, "re-clicking a mismatched card restarts with it")
click(third) -- (same card again: ignored)
assert(#G.up == 1, "still one up")
G:FlipBack(); settle()

-- a match stays up, glows, and can't be clicked again
local a = 1
local b = pairOf(a)
local moves0 = g.moves
click(a); click(b)
assert(G.matched[a] and G.matched[b] and #G.up == 0 and g.moves == moves0 + 1, "match recorded")
assert(G.cards[a].glow.shown and G.cards[b].glow.shown, "match glow")
assert(played[SOUNDKIT.LOOT_WINDOW_COIN_SOUND], "match sound")
RunUpdates(20)
assert(not G.cards[a].glow.shown, "glow fades out")
assert(g.matched:sub(a, a) == "1" and g.matched:sub(b, b) == "1", "match saved")
click(a)
assert(#G.up == 0 and g.moves == moves0 + 1, "a matched card can't be turned")
click(nonMatch(a)); click(b)
assert(#G.up == 1 and g.moves == moves0 + 1, "a matched card can't be the second card either")
G:FlipBack(); settle()
RunTimers(5)
print("memory: match / mismatch / flip-back timing OK")

-------------------------------------------------- timer pauses while hidden
local t0 = g.time
RunUpdates(20)
assert(math.abs(g.time - (t0 + 1)) < 1e-6, "timer runs while shown")
IFE.frame:Hide()
assert(G.frame.keyboard == false, "keyboard released when hidden")
RunUpdates(40)
assert(math.abs(g.time - (t0 + 1)) < 1e-6, "timer paused while hidden")
IFE.frame:Show()
assert(G.frame.keyboard == true, "keyboard back on show")
RunUpdates(10)
assert(math.abs(g.time - (t0 + 1.5)) < 1e-6, "timer resumes")
print("memory: timer pause OK")

-------------------------------------------------- save / restore across a simulated /reload
local saveMoves, saveTime, saveMatched = g.moves, g.time, g.matched
local up1 = nonMatch(a)
click(up1) -- a half-turned pair isn't saved
-- reload: drop the instance and rebuild it from the saved variables
local sv = IFE.db
IFE.frame:Hide()
G.frame:Hide() -- the old instance is gone after a reload
IFE.instances.memory = nil
IFE.db = sv
assert(IFE:StartGame("memory"))
local G2 = IFE.instances.memory
assert(G2 ~= G and G2.g == sv.memory.games.random_small, "restored the random small board in progress")
assert(IFE.MemoryValid(G2.g, "small"), "saved record valid")
assert(G2.g.moves == saveMoves and G2.g.time == saveTime and G2.g.matched == saveMatched, "moves, time, matches restored")
assert(G2.matched[a] and G2.matched[b] and G2.cards[a].showing and G2.cards[a].icon.shown, "matched pair face up")
assert(#G2.up == 0 and not G2.cards[up1].showing, "the half-turned card comes back face down")
G = G2
-- a corrupt record is replaced with a fresh one
sv.memory.games.random_medium = { mode = "random", size = "medium", seed = 5, icons = {}, layout = {}, matched = "x" }
G:LoadRandom("medium")
assert(G.g ~= nil and #G.g.layout == 30 and G.g.moves == 0, "corrupt save replaced")
local bad = { mode = "random", size = "small", seed = 5, icons = {}, layout = {}, matched = string.rep("0", 16) }
bad.icons, bad.layout = IFE.MemoryDeal("small", 5)
assert(IFE.MemoryValid(bad, "small"), "good record accepted")
bad.layout[1] = bad.layout[1] % 8 + 1
assert(not IFE.MemoryValid(bad, "small"), "unbalanced layout rejected")
print("memory: save / restore OK")

-------------------------------------------------- keyboard path (also wins the daily small board)
G:LoadDaily("small")
g = G.g
st = IFE.db.memory.stats.small
local won0, daily0 = st.won, st.daily
G.frame:Fire("OnKeyDown", "ESCAPE"); assert(G.frame.propagate == true, "Escape passes through")
G.frame:Fire("OnKeyDown", "SPACE"); assert(G.frame.propagate == true and #G.up == 0, "Space without a cursor passes through")
G.frame:Fire("OnKeyDown", "RIGHT"); assert(G.frame.propagate == false and G.cursor == 1 and G.cursorFrame.shown, "first arrow shows the cursor")
G.frame:Fire("OnKeyDown", "LEFT"); assert(G.cursor == 4, "wraps left")
G.frame:Fire("OnKeyDown", "DOWN"); assert(G.cursor == 8, "down a row")
G.frame:Fire("OnKeyDown", "UP"); G.frame:Fire("OnKeyDown", "UP"); assert(G.cursor == 16, "wraps up")
G.frame:Fire("OnKeyDown", "Q"); assert(G.frame.propagate == true, "other keys pass through")
COMBAT = true
G:UpdateKeyboardCapture(); assert(G.frame.keyboard == false, "keyboard off in combat")
COMBAT = false
G:UpdateKeyboardCapture(); assert(G.frame.keyboard == true, "keyboard back after combat")
local function goTo(i)
    while G.cursor ~= i do
        local r, c = math.floor((G.cursor - 1) / 4), (G.cursor - 1) % 4
        local tr, tc = math.floor((i - 1) / 4), (i - 1) % 4
        if r ~= tr then G.frame:Fire("OnKeyDown", "DOWN") else G.frame:Fire("OnKeyDown", "RIGHT") end
    end
end
-- a perfect game by keyboard: every pair in one move each
local done = {}
for i = 1, 16 do
    if not done[i] then
        local j = pairOf(i)
        done[i], done[j] = true, true
        goTo(i); G.frame:Fire("OnKeyDown", "ENTER"); assert(G.frame.propagate == false, "Enter swallowed")
        goTo(j); G.frame:Fire("OnKeyDown", "SPACE")
        RunUpdates(2)
    end
end
assert(g.done and g.won and g.moves == 8, "perfect keyboard game won in 8 moves")
assert(st.won == won0 + 1 and st.daily == daily0 + 1, "win counted")
assert(st.fewest == 8 and st.best == g.time and g.newBest and g.newFewest, "bests recorded")
assert(G.summary.shown and G.summary.title.text == "All Pairs Found!", "win panel")
assert(G.summary.rows[2].text:match("^8"), "moves on the win panel")
assert(G.summary.rows[5].text:match("^" .. st.won .. " of"), "games won on the win panel")
assert(played[SOUNDKIT.IG_QUEST_LIST_COMPLETE], "win sound")
local tDone = g.time
RunUpdates(20)
assert(g.time == tDone, "timer stopped after the win")
G.frame:Fire("OnKeyDown", "SPACE"); assert(G.frame.propagate == true, "keys pass through once the board is done")
G.summary:Hide()
click(1); assert(G.summary.shown, "clicking a finished board brings the result back")
print("memory: keyboard + win OK")

-------------------------------------------------- status line
local s = def.status(G)
assert(s:match("^Daily Small: 8 moves") and s:match("1/3 cleared"), "status after a daily win: " .. s)
G:LoadDaily("large")
click(1)
s = def.status(G)
assert(s == "Daily Large in progress, 0 moves", "status: " .. s)
click(nonMatch(1))
s = def.status(G)
assert(s == "Daily Large in progress, 1 move", "status: " .. s)
print("memory: status '" .. s .. "'")

-------------------------------------------------- New Game from the win panel; a worse win keeps the bests
G:LoadDaily("small") -- done: shows the finished board
assert(G.g.done, "finished daily stays finished")
G.summary.new:Click()
assert(G.g.mode == "random" and not G.g.done and not G.summary.shown, "New Game from the win panel")
g = G.g
local firstMiss = true
for i = 1, 16 do
    if not G.matched[i] then
        local j = pairOf(i)
        if firstMiss then click(i); click(nonMatch(i)); firstMiss = false end
        click(i); click(j)
    end
end
assert(g.done and g.moves == 9, "won in 9 moves")
assert(st.fewest == 8 and not g.newFewest, "fewest moves kept")
assert(st.won == won0 + 2, "second win counted")
print("memory: stats OK")

-------------------------------------------------- combat: REGEN_DISABLED fires before lockdown starts
-- (InCombatLockdown() is still false in its handler): keyboard released, keys ignored
G:LoadDaily("large")
g = G.g
G.frame:Fire("OnKeyDown", "RIGHT")
local cur0, moves1, up0 = G.cursor, g.moves, #G.up
assert(cur0 and not COMBAT)
fire("PLAYER_REGEN_DISABLED")
assert(G.frame.keyboard == false, "keyboard released as combat starts")
G.frame:Fire("OnKeyDown", "RIGHT"); G.frame:Fire("OnKeyDown", "ENTER"); G.frame:Fire("OnKeyDown", "SPACE")
assert(G.cursor == cur0 and g.moves == moves1 and #G.up == up0, "no key actions in combat")
assert(G.frame.propagate == true, "keys reach the client in combat")
fire("PLAYER_REGEN_ENABLED")
assert(G.frame.keyboard == true, "keyboard back after combat")
G.frame:Fire("OnKeyDown", "RIGHT"); assert(G.cursor ~= cur0, "keys work again")
print("memory: no key actions during combat OK")

-------------------------------------------------- a finished board survives a failed art check
local finished = IFE.db.memory.games.daily_small
assert(finished.done and finished.won)
local inProgress = IFE.db.memory.games.daily_large
local realHasArt = IFE.HasArt
IFE.HasArt = function() return false end
G:LoadDaily("small")
assert(G.g == finished and IFE.db.memory.games.daily_small == finished and finished.done, "finished board kept")
G:LoadDaily("large")
assert(G.g ~= inProgress and not G.g.done, "an unfinished board with missing art is still re-dealt")
IFE.HasArt = realHasArt
print("memory: finished board kept when art is missing OK")

-------------------------------------------------- today's daily replaced and won again: counted once
assert(st.lastDailyDay == IFE.DayNumber())
local daily1, won1 = st.daily, st.won
IFE.db.memory.games.daily_small = nil
G:LoadDaily("small")
g = G.g
assert(not g.done and g.mode == "daily")
for i = 1, 16 do
    if not G.matched[i] then click(i); click(pairOf(i)) end
end
assert(g.done and st.won == won1 + 1 and st.daily == daily1, "today's daily counted once")
print("memory: daily stat counted once per day OK")

print("MEMORY PASSED")
