-- Sliding Tiles: merge rules (all four directions), spawning, game over, the 2048 panel +
-- Keep Going, score/best, undo limits, input during animation, swipes + arrow buttons,
-- key capture (combat, Escape, modifiers, panels), save/restore across a /reload, status.
local IFE = InFlightEntertainment
local function fire(event, ...) for _, f in ipairs(ALL) do f:Fire("OnEvent", event, ...) end end

-- mock additions: keyboard state, texcoords/clipping, sounds, combat + modifier flags
local Obj = getmetatable(UIParent)
function Obj:SetTexCoord(...) self.tc = { ... } end
function Obj:SetClipsChildren(c) self.clips = c end
function Obj:EnableKeyboard(e) self.keyboard = e end
function Obj:SetPropagateKeyboardInput(p) self.propagate = p end
SOUNDKIT = { IG_QUEST_LOG_ABANDON_QUEST = 846, IG_QUEST_LIST_COMPLETE = 878 }
local played = {}
function PlaySound(id) played[id] = (played[id] or 0) + 1 end
local COMBAT, CTRL = false, false
function InCombatLockdown() return COMBAT end
function IsControlKeyDown() return CTRL end

fire("ADDON_LOADED", "InFlightEntertainment"); fire("PLAYER_LOGIN")
local F = IFE.frame
SlashCmdList.INFLIGHTENTERTAINMENT("")
assert(IFE:StartGame("slidetiles"), "game registered")
local S = IFE.instances.slidetiles
assert(S and S.frame:IsShown() and S.g and S.grid.clips, "Sliding Tiles opens")
local def; for _, g in ipairs(IFE.games) do if g.key == "slidetiles" then def = g end end
assert(def.title == "Sliding Tiles" and def.description and def.accent, "registered definition")
local db = IFE.db.slidetiles

local function str(t) local o = {} for i = 1, #t do o[i] = tostring(t[i]) end return table.concat(o, ",") end
local function count(t) local n = 0 for i = 1, 16 do if t[i] > 0 then n = n + 1 end end return n end
local function sum(t) local n = 0 for i = 1, 16 do n = n + t[i] end return n end

-- a fresh game has exactly two tiles
assert(count(S:Values()) == 2, "two starting tiles")
for _, v in ipairs(S:Values()) do assert(v == 0 or v == 2 or v == 4, "start tiles are 2 or 4") end
print("slidetiles: opened, two starting tiles OK")

-------------------------------------------------- merge rules on one line
local cases = {
    { { 2, 2, 2, 2 }, { 4, 4, 0, 0 }, 8 },
    { { 2, 2, 4, 4 }, { 4, 8, 0, 0 }, 12 },
    { { 4, 4, 8, 0 }, { 8, 8, 0, 0 }, 8 },   -- not 16: a merged tile can't merge again
    { { 2, 2, 2, 0 }, { 4, 2, 0, 0 }, 4 },   -- the pair nearest the wall merges first
    { { 2, 0, 0, 2 }, { 4, 0, 0, 0 }, 4 },
    { { 8, 0, 8, 8 }, { 16, 8, 0, 0 }, 16 },
    { { 2, 4, 8, 16 }, { 2, 4, 8, 16 }, 0 },
    { { 0, 0, 0, 2 }, { 2, 0, 0, 0 }, 0 },
    { { 0, 0, 0, 0 }, { 0, 0, 0, 0 }, 0 },
    { { 4, 2, 2, 0 }, { 4, 4, 0, 0 }, 4 },
    { { 1024, 1024, 0, 0 }, { 2048, 0, 0, 0 }, 2048 },
}
for _, c in ipairs(cases) do
    local out, gained = S.SlideLine(c[1])
    assert(str(out) == str(c[2]) and gained == c[3], "SlideLine " .. str(c[1]) .. " -> " .. str(out) .. " (+" .. gained .. ")")
end
print("slidetiles: line merge rules OK (" .. #cases .. " cases)")

-------------------------------------------------- the whole board, all four directions
-- expected: values after the slide; exactly one new 2/4 must appear in a cell expected empty
local function check(board, dir, expected, points)
    S:SetBoard(board, 4242)
    local score0 = S.g.score
    assert(S:Move(dir), dir .. " should change the board")
    S:Finish()
    local got, extra = S:Values(), 0
    for i = 1, 16 do
        if expected[i] > 0 then
            assert(got[i] == expected[i], dir .. ": cell " .. i .. " = " .. got[i] .. ", want " .. expected[i] .. " (" .. str(got) .. ")")
        elseif got[i] > 0 then
            assert(got[i] == 2 or got[i] == 4, "spawned tile is 2 or 4")
            extra = extra + 1
        end
    end
    assert(extra == 1, dir .. ": exactly one new tile, got " .. extra)
    assert(S.g.score - score0 == points, dir .. ": score +" .. (S.g.score - score0) .. ", want +" .. points)
end
local Z = 0
check({ 2, 2, 2, 2,  Z, Z, Z, Z,  Z, Z, Z, Z,  Z, Z, Z, Z }, "left",
      { 4, 4, Z, Z,  Z, Z, Z, Z,  Z, Z, Z, Z,  Z, Z, Z, Z }, 8)
check({ 2, 2, 2, 2,  Z, Z, Z, Z,  Z, Z, Z, Z,  Z, Z, Z, Z }, "right",
      { Z, Z, 4, 4,  Z, Z, Z, Z,  Z, Z, Z, Z,  Z, Z, Z, Z }, 8)
check({ 2, 2, 2, Z,  Z, Z, Z, Z,  Z, Z, Z, Z,  Z, Z, Z, Z }, "right",
      { Z, Z, 2, 4,  Z, Z, Z, Z,  Z, Z, Z, Z,  Z, Z, Z, Z }, 4)
check({ 2, 2, 4, 4,  4, 4, 8, Z,  Z, Z, Z, Z,  Z, Z, Z, Z }, "left",
      { 4, 8, Z, Z,  8, 8, Z, Z,  Z, Z, Z, Z,  Z, Z, Z, Z }, 20)
check({ 2, 4, Z, Z,  2, 4, Z, Z,  2, 8, Z, Z,  2, 8, Z, Z }, "up",
      { 4, 8, Z, Z,  4, 16, Z, Z, Z, Z, Z, Z,  Z, Z, Z, Z }, 32)
check({ 2, Z, Z, Z,  2, Z, Z, Z,  2, Z, Z, Z,  Z, Z, Z, Z }, "down",
      { Z, Z, Z, Z,  Z, Z, Z, Z,  2, Z, Z, Z,  4, Z, Z, Z }, 4)
check({ 4, Z, Z, Z,  4, Z, Z, Z,  8, Z, Z, Z,  Z, Z, Z, Z }, "up",
      { 8, Z, Z, Z,  8, Z, Z, Z,  Z, Z, Z, Z,  Z, Z, Z, Z }, 8)
check({ Z, Z, Z, Z,  Z, Z, Z, Z,  Z, Z, Z, Z,  2, Z, 2, 16 }, "left",
      { Z, Z, Z, Z,  Z, Z, Z, Z,  Z, Z, Z, Z,  4, 16, Z, Z }, 4)
print("slidetiles: board moves in all four directions OK")

-------------------------------------------------- no spawn after a move that changes nothing
S:SetBoard({ 2, 4, 8, 16,  Z, Z, Z, Z,  Z, Z, Z, Z,  Z, Z, Z, Z }, 99)
local before, seed0, moves0, score0, undo0 = str(S:Values()), S.seed, S.g.moves, S.g.score, S.g.undo
assert(S:Move("left") == false and S:Move("up") == false, "blocked moves")
assert(str(S:Values()) == before and S.seed == seed0 and S.g.moves == moves0 and S.g.score == score0 and S.g.undo == undo0,
    "a move that changes nothing: no spawn, no RNG draw, no undo point")
assert(S.anim == nil, "no animation either")
assert(S:Move("down"), "but down works")
assert(count(S:Values()) == 5, "and spawns one tile")
print("slidetiles: spawn only after a changing move OK")

-------------------------------------------------- spawn odds + determinism
do
    local fours, n = 0, 4000
    S:SetBoard({}, 12345)
    for _ = 1, n do
        S.cells = {}
        local at, v = S:Spawn()
        assert(at >= 1 and at <= 16 and (v == 2 or v == 4))
        if v == 4 then fours = fours + 1 end
    end
    assert(fours > n * 0.07 and fours < n * 0.13, "about 10% fours: " .. fours .. "/" .. n)
    S:SetBoard({}, 1)
    -- only empty cells are used
    S:SetBoard({ 2, 4, 2, 4,  4, 2, 4, 2,  2, 4, 2, 4,  4, 2, 4, Z }, 777)
    assert(S:Spawn() == 16, "the one empty cell")
    local function play(seed)
        S:NewGame(seed)
        local dirs = { "left", "up", "right", "down" }
        for k = 1, 60 do S:Move(dirs[(k * 7) % 4 + 1]) end
        S:Finish()
        return str(S:Values()) .. "|" .. S.g.score
    end
    assert(play(31337) == play(31337), "same seed + moves -> same game")
    assert(play(31337) ~= play(4), "different seeds differ")
    print(string.format("slidetiles: spawn odds %.1f%% fours, deterministic RNG OK", fours / n * 100))
end

-------------------------------------------------- property check: tile total rises only by the spawned tile
do
    local dirs = { "left", "up", "right", "down" }
    for _, seed in ipairs({ 1, 2, 3, 99, 2024 }) do
        S:NewGame(seed)
        local guard = 0
        while not S.g.over and guard < 3000 do
            guard = guard + 1
            local v0, sc0 = S:Values(), S.g.score
            local dir = dirs[S:Rand(4)] -- uses the game's RNG: still deterministic
            local seedBefore = S.seed
            local snapshot = str(v0)
            if S:Move(dir) then
                local v1 = S:Values()
                local diff = sum(v1) - sum(v0)
                assert(diff == 2 or diff == 4, "tile total grows by the spawned tile only")
                assert(S.g.score >= sc0 and (S.g.score - sc0) % 4 == 0, "score from merges")
                if S.panel.kind == "win" then S:KeepGoing() end
            else
                assert(str(S:Values()) == snapshot, "no-op move leaves the board")
            end
            S:Finish()
        end
        assert(S.g.over and not S:CanMove(), "seed " .. seed .. ": random play ends in game over")
        assert(S.panel:IsShown() and S.panel.kind == "over", "over panel")
    end
    assert(#S.views <= 24, "tile frames pooled: " .. #S.views)
    print("slidetiles: random games end cleanly; " .. #S.views .. " pooled tile frames")
end

-------------------------------------------------- game over + undo limits
S:NewGame(5)
local stuckBoard = { 2, 4, 2, 4,  4, 2, 4, 2,  2, 4, 2, 8,  4, 2, 8, 8 }
S:SetBoard(stuckBoard, 555)
local best0, playedBefore = db.best, db.played
local thud = played[846] or 0
assert(S:Move("left"), "the last merge")
assert(db.played == playedBefore + 1, "a game counts once its first move is made")
assert(S.g.over and S.panel:IsShown() and S.panel.kind == "over", "no moves left -> game over panel")
assert((played[846] or 0) == thud + 1, "game over sound")
assert(S.panel.title.text == "No Moves Left" and S.panel.b:IsShown() and S.panel.b.text.text == "Undo (2 left)", "over panel offers undo")
assert(S:Move("right") == false and S:Move("up") == false, "no moves after game over")
assert(not S:InProgress(), "a finished game is not in progress")
local overBoard = str(S:Values())
local scoreOver = S.g.score
S.panel.b:Click() -- undo from the panel
assert(not S.g.over and not S.panel:IsShown() and S.g.undos == 1, "undo from the game-over panel")
assert(str(S:Values()) == str(stuckBoard) and S.g.score == scoreOver - 16, "board + score restored")
assert(S.undoBtn.enabled == false and S:Undo() == false and S.g.undos == 1, "only one step back")
assert(S:Move("left") and str(S:Values()) == overBoard, "same move -> same new tile (RNG restored)")
assert(S.undoBtn.enabled == true, "the side Undo button works on the over panel too")
S:Undo(); assert(S.g.undos == 0 and not S.g.over, "second undo")
S:Move("left"); assert(S.g.over)
assert(not S.panel.b:IsShown(), "no undo offer when none are left")
assert(S:Undo() == false and S.toast.text.text == "No undos left this game.", "undo limit reached")
assert(db.played == playedBefore + 1, "undo doesn't count extra games")
-- the panel's New Game starts straight away (nothing in progress to lose)
S.panel.a:Click()
assert(S.g.score == 0 and S.g.undos == 2 and count(S:Values()) == 2 and not S.panel:IsShown(), "new game from the over panel")
print("slidetiles: game over, undo (2 per game, one step) OK")

-------------------------------------------------- reaching 2048: panel + Keep Going
S:NewGame(8)
S:SetBoard({ 1024, 1024, Z, Z,  2, Z, Z, Z,  Z, Z, Z, Z,  Z, Z, Z, Z }, 8)
local wins0, cheer = db.wins, played[878] or 0
assert(S:Move("left"))
assert(S.g.won and S.panel:IsShown() and S.panel.kind == "win", "2048 -> you made it")
assert(S.panel.title.text == "You made it!" and S.panel.a.text.text == "Keep Going", "panel text")
assert(db.wins == wins0 + 1 and (played[878] or 0) == cheer + 1, "win counted + fanfare")
assert(db.bestTile == 2048, "best tile recorded")
assert(S:Move("right") == false, "board frozen while the panel is open")
-- keys reach the game client while the panel is open
S.frame:Fire("OnKeyDown", "LEFT"); assert(S.frame.propagate == true, "panel open -> arrows pass through")
S.panel.a:Click()
assert(not S.panel:IsShown() and S.g.keepGoing, "Keep Going")
assert(S:Move("right"), "play on after 2048")
S:SetBoard({ 1024, 1024, 2048, Z,  Z, Z, Z, Z,  Z, Z, Z, Z,  Z, Z, Z, Z }, 8)
assert(S:Move("left") and not S.panel:IsShown() and db.wins == wins0 + 1, "a second 2048 doesn't nag")
S:Finish()
assert(S:Values()[1] == 2048 and S:Values()[2] == 2048, "two artifacts side by side")
-- win and stuck on the same move: the win panel first, then game over after Keep Going
S:NewGame(9)
S:SetBoard({ 2, 4, 2, 4,  4, 2, 4, 2,  2, 4, 2, 8,  4, 2, 1024, 1024 }, 555)
assert(S:Move("left") and S.panel.kind == "win" and not S.g.over, "win panel before game over")
S.panel.a:Click()
assert(S.g.over and S.panel.kind == "over", "then game over")
print("slidetiles: 2048 panel + Keep Going OK")

-------------------------------------------------- score, best, New Game confirmation
S:NewGame(10)
db.best = 0
S:SetBoard({ 8, 8, 4, 4,  Z, Z, Z, Z,  Z, Z, Z, Z,  Z, Z, Z, Z }, 10)
S:Move("left")
assert(S.g.score == 24 and db.best == 24, "score 16 + 8 and best follows")
assert(S.scoreText.text == "24" and S.bestText.text == "Best: 24", "HUD")
assert(S:InProgress(), "in progress")
S.newBtn:Click()
assert(S.panel:IsShown() and S.panel.kind == "confirm" and S.g.score == 24, "New Game asks first")
S.frame:Fire("OnKeyDown", "UP"); assert(S.frame.propagate == true and S.g.score == 24, "keys pass through during the question")
S.panel.b:Click()
assert(not S.panel:IsShown() and S.g.score == 24, "Keep Playing")
S.newBtn:Click(); S.panel.a:Click()
assert(S.g.score == 0 and S.g.moves == 0 and db.best == 24 and not S.panel:IsShown(), "New Game; best kept")
S.newBtn:Click()
assert(not S.panel:IsShown(), "no question before the first move")
S:SetBoard({ 1024, 512, 4, Z,  Z, Z, Z, Z,  Z, Z, Z, Z,  Z, Z, Z, Z }, 10)
assert(S.topText.text:find("1024") and S.topText.text:find("Legendary"), "top item shows its quality: " .. S.topText.text)
print("slidetiles: score, best, New Game confirmation OK")

-------------------------------------------------- tiers + drawing
assert(S.TierOf(2).name == "Poor" and S.TierOf(4).name == "Poor" and S.TierOf(8).name == "Common")
assert(S.TierOf(64).name == "Uncommon" and S.TierOf(128).name == "Rare" and S.TierOf(512).name == "Epic")
assert(S.TierOf(1024).name == "Legendary" and S.TierOf(2048).name == "Artifact" and S.TierOf(4096).name == "Heirloom")
assert(S.TierOf(65536).name == "Titanforged")
S:Finish()
local shown = 0
for _, v in ipairs(S.views) do if v.frame.shown then shown = shown + 1 end end
assert(shown == count(S:Values()), "one visible tile frame per tile (" .. shown .. ")")
local p1 = S.cells[1]
assert(p1.view.shownV == 1024 and p1.view.num.text == "1024", "tile shows its number")
p1.view.frame:Fire("OnEnter")
p1.view.frame:Fire("OnLeave")
print("slidetiles: quality tiers + tile drawing OK")

-------------------------------------------------- animation + input during animation
local animBoard = { Z, Z, 2, 2,  Z, 4, Z, Z,  8, Z, Z, 8,  Z, Z, Z, Z }
S:SetBoard(animBoard, 321); S.g.score = 0
S:Move("left")
local afterA = (function() S:Finish(); S:Move("down"); S:Finish(); return str(S:Values()) .. S.g.score end)()
S:SetBoard(animBoard, 321); S.g.score = 0
S:Move("left")
assert(S.anim, "slide animating")
local merged = S.cells[1]
assert(merged.v == 4 and merged.view.shownV == 2, "merged tile shows its old value while sliding")
RunUpdates(1)
assert(merged.view.x > 0 and merged.view.x < 2, "tile part-way along: x=" .. merged.view.x)
RunUpdates(1) -- 0.1 s: slide over, pop under way
assert(S.anim and merged.view.shownV == 4 and merged.view.x == 0, "pop shows the new value in place")
S:Move("down") -- mid-animation: the first move snaps to its end, then this one applies
S:Finish()
assert(str(S:Values()) .. S.g.score == afterA, "input during an animation = same result as waiting")
S:Move("up")
RunUpdates(10)
assert(S.anim == nil, "animation finishes on its own")
-- hidden window: animation snapped, nothing left half-drawn
S:Move("left"); F:Hide(); assert(S.anim == nil, "closing the window finishes the animation")
SlashCmdList.INFLIGHTENTERTAINMENT("")
assert(S.frame:IsVisible(), "back in the game")
print("slidetiles: slide/merge/spawn animation + input during animation OK")

-------------------------------------------------- swipes + arrow buttons
S:SetBoard({ 2, 2, Z, Z,  Z, Z, Z, Z,  Z, Z, Z, Z,  Z, Z, Z, Z }, 50)
CURSOR = { 300, 300 }; MOUSEDOWN = true
S.grid:Fire("OnMouseDown", "LeftButton")
CURSOR = { 310, 302 }; RunUpdates(1)
assert(S.g.moves == 0 or S:Values()[1] == 2, "a short drag does nothing")
local m0 = S.g.moves
CURSOR = { 250, 305 }; RunUpdates(1)
assert(S.g.moves == m0 + 1 and S.cells[1].v == 4, "a drag left slides left while the button is held")
CURSOR = { 400, 305 }; RunUpdates(1)
assert(S.g.moves == m0 + 1, "one swipe = one move")
MOUSEDOWN = false; S.grid:Fire("OnMouseUp", "LeftButton")
S:Finish()
-- quick flick, released before the next frame: decided on release (screen y is up)
S:SetBoard({ 2, Z, Z, Z,  Z, Z, Z, Z,  Z, Z, Z, Z,  2, Z, Z, Z }, 50)
CURSOR = { 300, 300 }; MOUSEDOWN = true; S.grid:Fire("OnMouseDown", "LeftButton")
CURSOR = { 302, 360 }; MOUSEDOWN = false; S.grid:Fire("OnMouseUp", "LeftButton")
S:Finish()
assert(S.cells[1] and S.cells[1].v == 4, "flick up merges the column upward")
S:SetBoard({ 2, Z, Z, 2,  Z, Z, Z, Z,  Z, Z, Z, Z,  Z, Z, Z, Z }, 50)
S.arrows.right:Click(); S:Finish()
assert(S.cells[4] and S.cells[4].v == 4, "right arrow button")
S.arrows.down:Click(); S:Finish()
assert(S.cells[16] and S.cells[16].v == 4, "down arrow button")
print("slidetiles: swipes + arrow buttons OK")

-------------------------------------------------- keyboard capture
assert(S.frame.keyboard == true and S.frame.propagate == true, "keyboard on, propagating, while shown")
S:SetBoard({ Z, Z, Z, 2,  Z, Z, Z, Z,  Z, Z, Z, Z,  Z, Z, Z, Z }, 60)
local function key(k) S.frame:Fire("OnKeyDown", k) end
key("A"); assert(S.frame.propagate == false and S.cells[1] and S.cells[1].v == 2, "A slides left and is swallowed")
S:Finish()
key("ESCAPE"); assert(S.frame.propagate == true, "Escape always passes through")
key("Q"); assert(S.frame.propagate == true, "other keys pass through")
key("ENTER"); assert(S.frame.propagate == true, "Enter (chat) passes through")
local mv = S.g.moves
CTRL = true; key("D"); assert(S.frame.propagate == true and S.g.moves == mv, "Ctrl+D passes through")
CTRL = false
key("RIGHT"); assert(S.frame.propagate == false and S.g.moves == mv + 1, "Right arrow")
S:Finish()
for _, k in ipairs({ "W", "S", "D", "UP", "DOWN", "LEFT" }) do key(k); assert(S.frame.propagate == false, k .. " swallowed") ; S:Finish() end
-- combat: keyboard released, keys ignored
COMBAT = true; fire("PLAYER_REGEN_DISABLED")
assert(S.frame.keyboard == false, "combat releases the keyboard")
mv = S.g.moves; local vb = str(S:Values())
key("LEFT"); key("UP"); assert(S.g.moves == mv and str(S:Values()) == vb, "no moves from keys in combat")
COMBAT = false; fire("PLAYER_REGEN_ENABLED")
assert(S.frame.keyboard == true and S.frame.propagate == true, "keyboard back after combat")
-- REGEN_DISABLED fires before lockdown starts: InCombatLockdown() is still false in its handler
fire("PLAYER_REGEN_DISABLED")
assert(S.frame.keyboard == false, "keyboard released as combat starts")
mv = S.g.moves; vb = str(S:Values())
key("LEFT"); key("UP"); key("RIGHT")
assert(S.g.moves == mv and str(S:Values()) == vb and S.frame.propagate == true, "no moves from keys as combat starts")
fire("PLAYER_REGEN_ENABLED")
assert(S.frame.keyboard == true and S.frame.propagate == true, "keyboard back after combat")
-- hidden: released
F:Hide(); assert(S.frame.keyboard == false, "closing the window releases the keyboard")
SlashCmdList.INFLIGHTENTERTAINMENT(""); assert(S.frame.keyboard == true, "reopened: captured again")
local btnBack = (function()
    local function find(root) if root.text and type(root.text) == "table" and root.text.text == "< Back to Menu" then return root end
        for _, c in ipairs(root.children) do local r = find(c) if r then return r end end end
    return find(F)
end)()
btnBack:Click(); assert(not S.frame:IsShown() and S.frame.keyboard == false, "back to the menu releases the keyboard")
IFE:StartGame("slidetiles"); assert(S.frame.keyboard == true)
print("slidetiles: key capture, Escape, Ctrl, combat, hide OK")

-------------------------------------------------- save / restore across a simulated /reload
local function deepcopy(v) if type(v) ~= "table" then return v end local o = {} for k, x in pairs(v) do o[k] = deepcopy(x) end return o end
local holder = CreateFrame("Frame", nil, UIParent)
local function reload()
    InFlightEntertainmentDB = deepcopy(InFlightEntertainmentDB)
    IFE.db = InFlightEntertainmentDB
    local Y = def.create(holder); Y.frame = holder; Y:OnShow()
    return Y
end
S:NewGame(2468)
for _, d in ipairs({ "left", "up", "right", "down", "left", "up" }) do S:Move(d) end
S:Move("left") -- leave an animation running: the saved board is already final
local snap = { board = S:Encode(), score = S.g.score, seed = S.seed, moves = S.g.moves, undos = S.g.undos, undo = S.g.undo.board }
local R = reload()
assert(R:Encode() == snap.board and R.g.score == snap.score and R.seed == snap.seed and R.g.moves == snap.moves, "board, score, RNG restored")
assert(R.g.undos == snap.undos and R.g.undo and R.g.undo.board == snap.undo, "undo restored")
S:Finish()
-- both play on identically from here
for _, d in ipairs({ "down", "right", "up" }) do S:Move(d); R:Move(d) end
S:Finish(); R:Finish()
assert(S:Encode() == R:Encode() and S.g.score == R.g.score, "restored game plays on identically")
R:Undo(); assert(R.g.undos == snap.undos - 1, "undo works after the reload")
-- the 2048 panel survives a reload until Keep Going
R:NewGame(3)
R:SetBoard({ 1024, 1024, Z, Z,  Z, Z, Z, Z,  Z, Z, Z, Z,  Z, Z, Z, Z }, 3)
R:Move("left")
local R2 = reload()
assert(R2.panel:IsShown() and R2.panel.kind == "win" and R2.g.won, "win panel restored")
R2.panel.a:Click(); local R3 = reload()
assert(not R3.panel:IsShown() and R3.g.keepGoing, "Keep Going remembered")
-- a finished game reloads as finished
R3:SetBoard(stuckBoard, 555); R3:Move("left"); assert(R3.g.over)
local R4 = reload()
assert(R4.g.over and R4.panel.kind == "over", "game over restored")
-- corrupt saves: a fresh game, no error
IFE.db.slidetiles.game = { board = "garbage", seed = 5 }
local R5 = reload()
assert(R5.g.score == 0 and count(R5:Values()) == 2, "corrupt board -> new game")
IFE.db.slidetiles.game = { board = "0000000000000000", seed = -1 }
assert(count(reload():Values()) == 2, "bad seed -> new game")
IFE.db.slidetiles.game = nil
assert(count(reload():Values()) == 2, "no save -> new game")
holder:Hide()
print("slidetiles: save/restore across reload OK")

-------------------------------------------------- menu status + icon
IFE.db.slidetiles.best, IFE.db.slidetiles.bestTile = 12480, 1024
assert(def.status(S) == "Best 12,480  -  top item 1024 Legendary", "status: " .. def.status(S))
IFE.db.slidetiles.best, IFE.db.slidetiles.bestTile = 0, 0
assert(def.status(nil) == "Merge loot up to Artifact quality")
local icon = CreateFrame("Frame", nil, UIParent); icon:SetSize(84, 84)
def.drawIcon(icon)
assert(#icon.children >= 5, "icon drawn")
F:Hide()
print("SLIDETILES PASSED")
