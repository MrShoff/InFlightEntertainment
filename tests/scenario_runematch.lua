-- Rune Match: board generation, swap legality, clearing/gravity/refill, special runes,
-- cascades + scoring, level win/lose + stars, mouse input, hints, save/restore across a
-- simulated /reload, menu status.
local IFE = InFlightEntertainment
local function fire(event, ...) for _, f in ipairs(ALL) do f:Fire("OnEvent", event, ...) end end
local function find(root, pred) if pred(root) then return root end for _, c in ipairs(root.children) do local r = find(c, pred) if r then return r end end end

-- mock additions: texcoords, clipping, alpha, sounds
local Obj = getmetatable(UIParent)
function Obj:SetTexCoord(...) self.tc = { ... } end
function Obj:SetClipsChildren(c) self.clips = c end
function Obj:SetAlpha(a) assert(type(a) == "number", "alpha") self.alpha = a end
SOUNDKIT = { LOOT_WINDOW_COIN_SOUND = 120, IG_QUEST_LOG_ABANDON_QUEST = 846, IG_QUEST_LIST_COMPLETE = 878,
    IG_MAINMENU_OPTION_CHECKBOX_ON = 856, IG_MAINMENU_OPTION_CHECKBOX_OFF = 857 }
local played = {}
function PlaySound(id) played[id] = (played[id] or 0) + 1 end

fire("ADDON_LOADED", "InFlightEntertainment"); fire("PLAYER_LOGIN")
local F = IFE.frame
SlashCmdList.INFLIGHTENTERTAINMENT("")
local card = find(F, function(o) return o.def and o.def.key == "runematch" end)
assert(card, "Rune Match has a menu card")
assert(card.status.text == "Level 1  -  0 stars", "fresh status: " .. tostring(card.status.text))
assert(IFE:StartGame("runematch"))
local G = IFE.instances.runematch
assert(G and G.grid.clips == true, "board clips the falling runes")
assert(G.g.mode == "levels" and G.g.level == 1, "starts on level 1")
G:Finish()
assert(G.state == "idle", "drop-in animation finished")

local Idx, RC, N = G.Idx, G.RC, 64

-------------------------------------------------- generation: no lines, always a move
for s = 1, 300 do
    G:NewGame(s % 2 == 0 and "zen" or "levels", 1 + s % 10, s * 104729)
    assert(#G:FindGroups() == 0, "seed " .. s .. ": no ready-made lines")
    assert(G:FindMove(), "seed " .. s .. ": at least one legal swap")
    for i = 1, N do assert(G.cells[i].c >= 1 and G.cells[i].c <= G.colors, "colour range") end
end
print("runematch: 300 boards start without lines and with a legal move")

-------------------------------------------------- helpers: build boards by hand
-- base pattern has no lines: row r, col c -> ((c-1) + 2(r-1)) % 6 + 1
local function base()
    local rows = {}
    for r = 1, 8 do
        local t = {}
        for c = 1, 8 do t[c] = tostring(((c - 1) + 2 * (r - 1)) % 6 + 1) end
        rows[r] = t
    end
    return rows
end
-- rows: from base(); specials: { [idx] = "row"|"col"|"nova" }
local function setBoard(rows, specials, mode)
    G:NewGame(mode or "zen", 1, 4242); G:Finish()
    local s = {}
    for r = 1, 8 do for c = 1, 8 do
        local i = Idx(r, c)
        local sp = specials and specials[i]
        s[#s + 1] = rows[r][c] .. (sp == "row" and "r" or sp == "col" and "c" or sp == "nova" and "n" or ".")
    end end
    G:ResetVisuals()
    G.cells = G:Decode(table.concat(s), 6)
    G.colors = 6
    assert(G.cells, "decoded")
    G:Render()
end
local function put(rows, r, c, v) rows[r][c] = tostring(v) end
local function noHoles() for i = 1, N do assert(G.cells[i], "hole at " .. i) end end

do -- the base pattern really is line-free
    setBoard(base())
    assert(#G:FindGroups() == 0, "base pattern has no lines")
end

-------------------------------------------------- swap legality
do
    local rows = base() -- row 1: 1 2 3 4 5 6 1 2 -> make 6 6 3 6 ...: swapping (1,3)<->(1,4) lines up three 6s
    put(rows, 1, 1, 6); put(rows, 1, 2, 6); put(rows, 1, 4, 6)
    setBoard(rows, nil, "levels")
    G.g.moves = 10
    assert(#G:FindGroups() == 0, "no line yet")
    local before = G:Encode()
    -- not adjacent
    assert(not G:TrySwap(Idx(1, 1), Idx(1, 3)), "non-neighbours can't swap")
    assert(not G:TrySwap(Idx(1, 8), Idx(2, 1)), "row wrap isn't adjacent")
    -- adjacent but no match: bounces back
    local bad0 = played[857] or 0
    assert(not G:TrySwap(Idx(5, 5), Idx(5, 6)), "swap without a match is refused")
    assert(G.state == "busy", "bounce animation plays")
    assert(not G:TrySwap(Idx(1, 3), Idx(1, 4)), "no input while animating")
    G:Finish()
    assert(G:Encode() == before and G.g.moves == 10 and G.g.score == 0, "bounced back, no move spent")
    assert((played[857] or 0) == bad0 + 1, "bounce sound")
    -- legal
    assert(G:SwapMakesMatch(Idx(1, 3), Idx(1, 4)), "the legal swap is detected")
    assert(G:TrySwap(Idx(1, 4), Idx(1, 3)), "legal swap accepted (either direction)")
    assert(G.g.moves == 9, "a move spent")
    G:Finish()
    assert(G.g.score >= 30, "three runes scored")
    noHoles()
    assert(#G:FindGroups() == 0 and G.state == "idle", "board settles with no lines left")
end
print("runematch: swap legality OK")

-------------------------------------------------- clearing, gravity, refill
do
    local rows = base() -- row 4 cols 1-3 -> 2 2 2 (base row 4 is 1 2 3 ...): (4,1)=2, (4,3)=2
    put(rows, 4, 1, 2); put(rows, 4, 3, 2)
    setBoard(rows)
    local above = {}
    for r = 1, 3 do for c = 1, 3 do above[Idx(r, c)] = G.cells[Idx(r, c)] end end
    local keep = G.cells[Idx(5, 1)]
    G.g.score, G.chain = 0, 0
    local res = G:Resolve()
    assert(res and res.cleared == 3 and res.points == 30 and res.chain == 1, "three cleared for 30")
    assert(res.byColor[2] == 3 and G.g.cleared[2] == 3, "colour counts")
    for c = 1, 3 do assert(G.cells[Idx(4, c)] == nil, "cleared") end
    assert(#G.dying == 3, "cleared runes fade out")
    local dur = G:Collapse()
    assert(dur > 0, "fall animation")
    noHoles()
    for r = 1, 3 do for c = 1, 3 do
        assert(G.cells[Idx(r + 1, c)] == above[Idx(r, c)], "runes above fell one row")
    end end
    assert(G.cells[Idx(5, 1)] == keep, "runes below stay put")
    for c = 1, 3 do assert(G.cells[Idx(1, c)].fy == -1, "new rune drops in from above the board") end
    G:ReleaseDying()
end
print("runematch: clearing + gravity + refill OK")

-------------------------------------------------- special runes
do -- match 4 in a row -> Leyline (row) on the swapped cell
    local rows = base() -- row 4: 1 2 3 4 5 6 1 2 -> 4 4 3 4 5 ...; (5,3) = 4 swaps up into a line of four
    put(rows, 4, 1, 4); put(rows, 4, 2, 4); put(rows, 5, 3, 4)
    setBoard(rows)
    assert(#G:FindGroups() == 0, "no line yet")
    G.g.score = 0
    G.cells[Idx(5, 3)], G.cells[Idx(4, 3)] = G.cells[Idx(4, 3)], G.cells[Idx(5, 3)]
    G.swapA, G.swapB, G.chain = Idx(4, 3), Idx(5, 3), 0
    local res = G:Resolve()
    assert(res.cleared == 3 and #res.made == 1 and res.made[1].kind == "row" and res.made[1].cell == Idx(4, 3), "match 4 forges a Leyline where the rune landed")
    assert(G.cells[Idx(4, 3)].s == "row" and G.cells[Idx(4, 3)].c == 4, "Leyline keeps its school")
    assert(res.points == 30 + 30, "points + forge bonus")
    G:ReleaseDying()
end
do -- vertical 4 -> column Leyline in the middle when nothing was swapped
    local rows = base()
    for r = 2, 5 do put(rows, r, 8, 3) end -- column 8: base 2,4,6,2,4,6...
    setBoard(rows)
    G.chain = 0
    local groups = G:FindGroups()
    assert(#groups == 1 and groups[1].kind == "col", "vertical 4 makes a column Leyline")
    local res = G:Resolve()
    assert(res.made[1].cell == Idx(3, 8) or res.made[1].cell == Idx(4, 8), "placed mid-line")
    G:ReleaseDying()
end
do -- L shape -> Nova at the corner
    local rows = base()
    put(rows, 6, 1, 4); put(rows, 7, 1, 4); put(rows, 8, 1, 4); put(rows, 8, 2, 4); put(rows, 8, 3, 4)
    setBoard(rows)
    G.chain = 0
    local groups = G:FindGroups()
    assert(#groups == 1 and groups[1].kind == "nova" and #groups[1].list == 5, "an L is one group and forges a Nova")
    local res = G:Resolve()
    assert(res.made[1].cell == Idx(8, 1) and G.cells[Idx(8, 1)].s == "nova", "Nova at the corner")
    assert(res.cleared == 4, "the rest of the L clears")
    G:ReleaseDying()
end
do -- five in a row -> Nova
    local rows = base()
    for c = 2, 6 do put(rows, 7, c, 3) end
    setBoard(rows)
    local g = G:FindGroups()
    assert(#g == 1 and g[1].kind == "nova" and g[1].maxLen == 5, "match 5 forges a Nova")
end
do -- Leyline goes off: whole row clears
    local rows = base()
    put(rows, 4, 1, 2); put(rows, 4, 3, 2) -- 2 2 2 at row 4, cols 1-3
    setBoard(rows, { [Idx(4, 2)] = "row" })
    G.chain = 0
    local res = G:Resolve()
    assert(res.cleared == 8 and #res.blasts == 1 and res.blasts[1].kind == "row", "Leyline clears its row: " .. res.cleared)
    for c = 1, 8 do assert(G.cells[Idx(4, c)] == nil, "row emptied") end
    G:ReleaseDying()
    G:Collapse(); noHoles()
end
do -- column Leyline
    local rows = base()
    put(rows, 4, 1, 2); put(rows, 4, 3, 2)
    setBoard(rows, { [Idx(4, 3)] = "col" })
    G.chain = 0
    local res = G:Resolve()
    assert(res.cleared == 3 + 7, "column Leyline: 3 + 7 more: " .. res.cleared)
    G:ReleaseDying()
end
do -- Nova blast 3x3, and a chain: the Nova catches a Leyline
    local rows = base()
    put(rows, 4, 1, 2); put(rows, 4, 3, 2)
    setBoard(rows, { [Idx(4, 2)] = "nova", [Idx(5, 3)] = "row" })
    G.chain = 0
    local res = G:Resolve()
    assert(#res.blasts == 2, "Nova sets off the Leyline in its blast")
    -- 3x3 around (4,2) = rows 3-5 cols 1-3 (9) + row 5 (5 more outside)
    assert(res.cleared == 9 + 5, "nova + chained row: " .. res.cleared)
    G:ReleaseDying()
end
do -- render: specials get their overlay
    setBoard(base(), { [Idx(1, 1)] = "nova" })
    local v = G.cells[Idx(1, 1)].v
    assert(v and v.over.shown and v.over.tc[1] == 2 / 8, "Nova overlay drawn")
    assert(not G.cells[Idx(1, 2)].v.over.shown, "plain rune has no overlay")
end
print("runematch: Leyline + Nova runes, chains OK")

-------------------------------------------------- cascades + combo scoring
do
    -- col 1 rows 6-8 = 5 (vertical line); (5,1)=3 drops onto row 8 next to (8,2)=3,(8,3)=3
    local rows = base()
    put(rows, 6, 1, 5); put(rows, 7, 1, 5); put(rows, 8, 1, 5)
    put(rows, 5, 1, 3); put(rows, 8, 2, 3); put(rows, 8, 3, 3)
    -- keep the rest line-free: base row 8 = 3 4 5 6 1 2 3 4 -> (8,2)=3,(8,3)=3 next to (8,4)=6 fine
    setBoard(rows)
    assert(#G:FindGroups() == 1, "just the vertical line")
    G.g.score, G.chain = 0, 0
    local r1 = G:Resolve()
    assert(r1.chain == 1 and r1.points == 30, "first clear")
    G:ReleaseDying(); G:Collapse()
    for i = 1, N do G.cells[i].fx = nil end
    local r2 = G:Resolve()
    assert(r2 and r2.chain == 2 and r2.points >= 60 and r2.points % 20 == 0, "cascade scores double: " .. tostring(r2 and r2.points))
    assert(G.g.bestChain == 2, "best cascade tracked")
    G:ReleaseDying()
    -- the full animated cascade through the UI: combo label shows
    setBoard(rows)
    local up = rows -- a swap that keeps the setup: not needed; run Cascade directly
    G.chain = 0
    G:Cascade()
    assert(G.state == "busy")
    G:Finish()
    assert(G.combo.text:match("^Cascade x%d") and G.g.bestChain >= 2, "cascade banner")
    assert(G.state == "idle", "settles")
    noHoles()
end
print("runematch: cascades + multipliers OK")

-------------------------------------------------- dead board reshuffles
do
    -- stripes with no legal swap: rows alternate between two 3-colour patterns
    local dead = {}
    for r = 1, 8 do
        dead[r] = {}
        for c = 1, 8 do
            local v = (r % 2 == 1) and ({ 1, 2, 3 })[(c - 1) % 3 + 1] or ({ 4, 5, 6 })[(c - 1) % 3 + 1]
            dead[r][c] = tostring(v)
        end
    end
    setBoard(dead)
    assert(not G:FindMove() and #G:FindGroups() == 0, "test board is dead")
    local count = {}
    for i = 1, N do count[G.cells[i].c] = (count[G.cells[i].c] or 0) + 1 end
    G:Settle()
    assert(G.state == "busy" and G.toast:IsShown(), "reshuffle announced")
    G:Finish()
    assert(G:FindMove() and #G:FindGroups() == 0, "reshuffled board has a move and no lines")
    local after = {}
    for i = 1, N do after[G.cells[i].c] = (after[G.cells[i].c] or 0) + 1 end
    for k = 1, 6 do assert(count[k] == after[k], "same runes, new places") end
end
print("runematch: reshuffle OK")

-------------------------------------------------- hint after idling
do
    G:NewGame("zen", nil, 99); G:Finish()
    local upd = G.grid:GetScript("OnUpdate")
    for _ = 1, 40 do upd(G.grid, 0.1) end -- 4 s
    assert(not G.hintTex[1].shown, "no hint yet")
    for _ = 1, 15 do upd(G.grid, 0.1) end
    assert(G.hintTex[1].shown and G.hintTex[2].shown and G:SwapMakesMatch(G.hintA, G.hintB), "hint pulses a legal swap")
    local a1 = G.hintTex[1].alpha; upd(G.grid, 0.1)
    assert(G.hintTex[1].alpha ~= a1, "hint pulses")
    G:TrySwap(G.hintA, G.hintB)
    assert(not G.hintTex[1].shown, "hint cleared on a move")
    G:Finish()
    -- hidden window: everything freezes
    G:TrySwap(G:FindMove())
    local t0 = G.anim.t
    F:Hide(); upd(G.grid, 0.1)
    assert(G.anim.t == t0, "paused while hidden")
    F:Show(); upd(G.grid, 0.05)
    assert(G.anim == nil or G.anim.t ~= t0 or G.state ~= "busy", "resumes when shown")
    G:Finish()
end
print("runematch: idle hint + pause OK")

-------------------------------------------------- mouse: click-click and drag
do
    local rows = base()
    put(rows, 1, 1, 6); put(rows, 1, 2, 6); put(rows, 1, 4, 6)
    setBoard(rows)
    local function at(r, c) CURSOR = { (c - 0.5) * 56, 448 - (r - 0.5) * 56 } end
    local grid = G.grid
    -- click (1,3), click (1,4)
    at(1, 3); grid:Fire("OnMouseDown", "LeftButton"); grid:Fire("OnMouseUp", "LeftButton")
    assert(G.sel == Idx(1, 3) and G.selTex.shown, "first click selects")
    at(1, 3); grid:Fire("OnMouseDown", "LeftButton"); grid:Fire("OnMouseUp", "LeftButton")
    assert(G.sel == nil, "clicking it again deselects")
    at(1, 3); grid:Fire("OnMouseDown", "LeftButton"); grid:Fire("OnMouseUp", "LeftButton")
    at(6, 6); grid:Fire("OnMouseDown", "LeftButton"); grid:Fire("OnMouseUp", "LeftButton")
    assert(G.sel == Idx(6, 6), "a far click moves the selection")
    at(1, 3); grid:Fire("OnMouseDown", "LeftButton"); grid:Fire("OnMouseUp", "LeftButton")
    at(1, 4); grid:Fire("OnMouseDown", "LeftButton"); grid:Fire("OnMouseUp", "LeftButton")
    assert(G.state == "busy" and G.sel == nil, "second click on a neighbour swaps")
    G:Finish()
    -- drag: press on (1,3), move right half a cell while held
    setBoard(rows)
    at(1, 3); MOUSEDOWN = true; grid:Fire("OnMouseDown", "LeftButton")
    CURSOR = { 2.5 * 56 + 30, 448 - 28 }
    grid:GetScript("OnUpdate")(grid, 0.01)
    assert(G.state == "busy", "dragging onto a neighbour swaps")
    MOUSEDOWN = false; grid:Fire("OnMouseUp", "LeftButton")
    G:Finish()
    assert(G.sel == nil and G.state == "idle", "drag leaves nothing selected")
end
print("runematch: click-click + drag input OK")

-------------------------------------------------- level win / lose / stars / goals
do
    local d = IFE.db.runematch
    G:NewGame("levels", 1, 7); G:Finish()
    local L = G.LEVELS[1]
    assert(G.g.moves == L.moves and G.side and G.movesText.text == tostring(L.moves), "moves shown")
    assert(G.goalLine1.text == "Reach " .. (L.target >= 1000 and (math.floor(L.target / 1000) .. "," .. string.format("%03d", L.target % 1000)) or L.target) .. " points", "target shown: " .. G.goalLine1.text)
    G.g.moves = 5
    G.g.score = L.target
    local win0 = played[878] or 0
    G:Settle()
    assert(G.g.done and G.g.won and G.state == "over" and G.over:IsShown(), "target reached -> level complete")
    assert(G.g.bonus == 5 * L.bonus and G.g.score == L.target + 5 * L.bonus, "unused moves become bonus points")
    assert(G.g.stars == G:StarsFor(G.g.score, 1) and G.g.stars >= 1, "stars from the final score")
    assert(d.stars[1] == G.g.stars and d.unlocked == 2 and d.level == 2 and d.best[1] == G.g.score, "progress saved")
    assert(d.games.levels == nil, "finished board isn't kept")
    assert((played[878] or 0) == win0 + 1, "fanfare")
    assert(not G:TrySwap(G:FindMove()), "no play after the level ends")
    G.over.a:Click()
    assert(G.g.level == 2 and not G.over:IsShown() and G.state ~= "over", "Next Level")
    G:Finish()
    -- three stars
    G:NewGame("levels", 2, 8); G:Finish()
    G.g.score = G.LEVELS[2].stars[3]; G.g.moves = 0
    G:Settle()
    assert(G.g.won and G.g.stars == 3 and d.stars[2] == 3, "three stars")
    -- lose: out of moves
    G:NewGame("levels", 3, 9); G:Finish()
    G.g.moves = 0; G.g.score = 10
    G:Settle()
    assert(G.g.done and not G.g.won and G.over.title.text == "Out of Moves", "out of moves -> lost")
    assert(d.unlocked == 3 and (d.stars[3] or 0) == 0, "nothing unlocked by a loss")
    G.over.a:Click(); G:Finish()
    assert(G.g.level == 3 and G.g.moves == G.LEVELS[3].moves, "Try Again restarts the level")
    -- a school goal must be met too
    local gl
    for i, L2 in ipairs(G.LEVELS) do if L2.goal then gl = i break end end
    assert(gl, "some levels have a rune goal")
    d.unlocked = 64
    G:NewGame("levels", gl, 10); G:Finish()
    local L2 = G.LEVELS[gl]
    G.g.score = L2.target * 2
    G:Settle()
    assert(not G.g.done and G.state == "idle", "score alone isn't enough on a goal level")
    assert(G.goalIcon.shown and G.goalLine2.text:find(G.RUNES[L2.goal.color].name), "goal shown with its rune")
    G.g.cleared[L2.goal.color] = L2.goal.count
    G:Settle()
    assert(G.g.won, "goal + score -> complete")
    -- a real final move: one move left, target out of reach -> lost after the cascade
    G:NewGame("levels", 5, 11); G:Finish()
    G.g.moves = 1
    assert(G:TrySwap(G:FindMove()))
    G:Finish()
    assert(G.g.done and not G.g.won and G.g.moves == 0, "last move used -> lost")
    -- level select
    G.over.b:Click()
    assert(G.picker:IsShown(), "Choose Level opens the picker")
    assert(G.picker.btns[64].enabled and G.picker.btns[2].stars[1].shown, "unlocked levels with stars")
    d.unlocked = 4
    G:ShowPicker()
    assert(not G.picker.btns[5].enabled and G.picker.btns[4].enabled, "locked levels disabled")
    G.picker.btns[4]:Click(); G:Finish()
    assert(G.g.level == 4 and not G.picker:IsShown(), "picked a level")
    assert(#G.LEVELS >= 60, "60+ levels")
    for i, L3 in ipairs(G.LEVELS) do
        assert(L3.moves >= 10 and L3.target > 0 and L3.stars[1] < L3.stars[2] and L3.stars[2] < L3.stars[3], "level " .. i .. " sane")
        if L3.goal then assert(L3.goal.color <= L3.colors, "goal colour is on the board") end
    end
end
print("runematch: levels win/lose/stars/goals/picker OK")

-------------------------------------------------- zen best + save / restore across a /reload
local function deepcopy(v, seen)
    local t = type(v)
    assert(t ~= "function" and t ~= "userdata" and t ~= "thread", "saved data holds a " .. t)
    if t ~= "table" then return v end
    seen = seen or {}
    assert(not seen[v], "saved data has a cycle")
    seen[v] = true
    assert(getmetatable(v) == nil, "saved table has a metatable")
    local c = {}
    for k, x in pairs(v) do
        assert(type(k) == "string" or type(k) == "number", "saved key type")
        c[k] = deepcopy(x, seen)
    end
    seen[v] = nil
    return c
end
do
    -- a level in progress
    G:NewGame("levels", 4, 31); G:Finish()
    for _ = 1, 3 do assert(G:TrySwap(G:FindMove())); G:Finish() end
    local lvBoard, lvScore, lvMoves = G:Encode(), G.g.score, G.g.moves
    local lvCleared = G.g.cleared[G.LEVELS[4].goal and G.LEVELS[4].goal.color or 1] or 0
    -- zen in progress, best tracked live
    G.modeBtns.zen:Click()
    assert(G.g.mode == "zen" and G.title.text == "Zen" and not G.btnB.shown, "Zen mode")
    IFE.db.runematch.zenBest = 0
    for _ = 1, 4 do assert(G:TrySwap(G:FindMove())); G:Finish() end
    assert(IFE.db.runematch.zenBest == G.g.score and G.g.score > 0, "zen best follows the score")
    local zBoard, zScore = G:Encode(), G.g.score
    -- mid-animation reload: the last still board is what's saved
    G:TrySwap(G:FindMove())
    assert(G.state == "busy")
    local saved = deepcopy(InFlightEntertainmentDB)
    G.frame:Hide()
    IFE.instances.runematch = nil
    InFlightEntertainmentDB = saved
    IFE.db = saved
    assert(IFE:StartGame("runematch"))
    local G2 = IFE.instances.runematch
    assert(G2 ~= G, "a fresh instance")
    G = G2
    assert(G.state == "idle" and G.g.mode == "zen", "zen restored")
    assert(G:Encode() == zBoard and G.g.score == zScore, "zen board + score restored")
    assert(G.cells[1].v and G.cells[1].v.rune.shown, "board drawn")
    G.modeBtns.levels:Click()
    assert(G.g.mode == "levels" and G.g.level == 4, "level restored")
    assert(G:Encode() == lvBoard and G.g.score == lvScore and G.g.moves == lvMoves, "level board, score, moves restored")
    assert((G.g.cleared[G.LEVELS[4].goal and G.LEVELS[4].goal.color or 1] or 0) == lvCleared, "goal progress restored")
    assert(G:TrySwap(G:FindMove()), "playable after the reload"); G:Finish()
    -- a level saved as a string (older/edited save) still loads
    local lvBoard2, lvScore2 = G:Encode(), G.g.score
    G.modeBtns.zen:Click(); G:Finish()
    IFE.db.runematch.games.levels.level = "4"
    G.modeBtns.levels:Click()
    assert(G.g.mode == "levels" and G.g.level == 4 and G.colors == G.LEVELS[4].colors, "string level loads")
    assert(G:Encode() == lvBoard2 and G.g.score == lvScore2, "string-level board kept")
    G:Finish()
    -- corrupt save -> a fresh board, no error
    IFE.db.runematch.games.zen = { board = "garbage", score = 5 }
    G.modeBtns.zen:Click()
    assert(G.g.mode == "zen" and G.g.score == 0 and #G:FindGroups() == 0, "bad save ignored")
    G:Finish()
    -- New Board keeps the best
    local best = IFE.db.runematch.zenBest
    G.btnA:Click(); G:Finish()
    assert(G.g.score == 0 and IFE.db.runematch.zenBest == best, "New Board")
end
print("runematch: save/restore across reload OK")

-------------------------------------------------- menu status
local btnBack = find(F, function(o) return o.text and type(o.text) == "table" and o.text.text == "< Back to Menu" end)
btnBack:Click()
local d = IFE.db.runematch
local stars = 0 for _, s in pairs(d.stars) do stars = stars + s end
assert(card.status.text:match("^Level %d+  %-  " .. stars .. " stars  %-  Zen best [%d,]+$"), "status: " .. card.status.text)
print("runematch: status '" .. card.status.text .. "'")
F:Hide()
print("RUNEMATCH PASSED")
