-- Mahjong: layouts, solvable deals, free-tile rules, matching (incl. herb/season groups),
-- undo, hint, shuffle, stuck detection, win, save/restore across a reload, status.
local IFE = InFlightEntertainment
local function fire(event, ...) for _, f in ipairs(ALL) do f:Fire("OnEvent", event, ...) end end

-- mock additions: record texcoords / frame levels / vertex colours, game sounds
local Obj = getmetatable(UIParent)
function Obj:SetTexCoord(...) self.tc = { ... } end
function Obj:SetFrameLevel(l) self.level = l end
function Obj:SetVertexColor(r, g, b, a)
    assert(type(r) == "number" and type(g) == "number" and type(b) == "number", "bad vertex colour")
    self.vc = { r, g, b, a }
end
SOUNDKIT = { IG_ABILITY_ICON_DROP = 1, IG_QUEST_LIST_COMPLETE = 878 }
local played = {}
function PlaySound(id) played[id] = (played[id] or 0) + 1 end

fire("ADDON_LOADED", "InFlightEntertainment"); fire("PLAYER_LOGIN")
local F = IFE.frame
local M = IFE.Mahjong
assert(M, "engine exported")

-------------------------------------------------- independent rules (not the game's code)
local function kind(f) return f <= 34 and f or (f <= 38 and 35 or 36) end
local function expand(def)
    local P = {}
    for _, r in ipairs(def.rows) do
        for x = r[3], r[4], r[5] or 2 do P[#P + 1] = { x = x, y = r[2], z = r[1] } end
    end
    return P
end
local function tfree(P, present, i)
    local p = P[i]
    local l, r = false, false
    for j, q in ipairs(P) do
        if present[j] and j ~= i then
            local dx, dy = q.x - p.x, q.y - p.y
            if q.z > p.z and math.abs(dx) < 2 and math.abs(dy) < 2 then return false end
            if q.z == p.z and math.abs(dy) < 2 then
                if dx == -2 then l = true elseif dx == 2 then r = true end
            end
        end
    end
    return not (l and r)
end
-- clear a board by removing order's pairs from the end; true if every step is legal
local function replay(P, faces, order, present)
    if not present then present = {}; for i = 1, #P do present[i] = true end end
    for k = #order / 2, 1, -1 do
        local a, b = order[2 * k - 1], order[2 * k]
        if not (present[a] and present[b]) then return false, "missing tile" end
        if not tfree(P, present, a) or not tfree(P, present, b) then return false, "blocked at step " .. k end
        if kind(faces[a]) ~= kind(faces[b]) then return false, "mismatch at step " .. k end
        present[a], present[b] = false, false
    end
    for i = 1, #P do if present[i] then return false, "tiles left" end end
    return true
end

-------------------------------------------------- layouts
local defs = M.Layouts()
assert(#defs >= 5, "several layouts")
local seenKey, seenName, sizes = {}, {}, {}
local hasTurtle = false
for _, def in ipairs(defs) do
    assert(not seenKey[def.key] and not seenName[def.name], "unique layout " .. def.key)
    seenKey[def.key], seenName[def.name] = true, true
    local P = expand(def)
    assert(#P % 4 == 0 and #P <= 144, def.key .. ": tile count " .. #P .. " is a multiple of four")
    for i = 1, #P do
        local supported = P[i].z == 0
        for j = 1, #P do
            if i ~= j then
                local dx, dy = math.abs(P[i].x - P[j].x), math.abs(P[i].y - P[j].y)
                assert(not (P[i].z == P[j].z and dx < 2 and dy < 2), def.key .. ": overlapping tiles")
                if P[j].z == P[i].z - 1 and dx < 2 and dy < 2 then supported = true end
            end
        end
        assert(supported, def.key .. ": floating tile")
    end
    local L = M.Layout(def.key)
    assert(L.n == #P, "compiled count")
    local set = {}
    for _, p in ipairs(P) do set[p.x .. "," .. p.y .. "," .. p.z] = true end
    for _, p in ipairs(L.pos) do assert(set[p.x .. "," .. p.y .. "," .. p.z], "compiled positions match the data") end
    if #P == 144 then hasTurtle = true end
    sizes[#sizes + 1] = def.name .. " " .. #P
end
assert(hasTurtle, "a full 144-tile layout")
print("mahjong: layouts " .. table.concat(sizes, ", "))

-------------------------------------------------- every deal is solvable (reverse-play order replayed with our own rules)
local dealt = 0
for _, def in ipairs(defs) do
    local L = M.Layout(def.key)
    local P = L.pos
    local samples = L.n >= 100 and 25 or 40
    for s = 1, samples do
        local seed = s * 7717 + 13
        local faces, order = M.Deal(L, seed)
        assert(faces and order, def.key .. ": deal " .. seed .. " generated")
        local count = {}
        for i = 1, L.n do
            local f = faces[i]
            assert(type(f) == "number" and f >= 1 and f <= 42, "face id")
            count[kind(f)] = (count[kind(f)] or 0) + 1
        end
        for k, c in pairs(count) do assert(c == 4, def.key .. ": four tiles of each kind") end
        local ok, why = replay(P, faces, order)
        assert(ok, def.key .. " seed " .. seed .. " not solvable: " .. tostring(why))
        dealt = dealt + 1
    end
    -- same seed, same deal
    local a = M.Deal(L, 4242); local b = M.Deal(L, 4242)
    for i = 1, L.n do assert(a[i] == b[i], "deals are deterministic") end
end
-- the full layout uses every face, herbs and seasons included
local full = M.Layout("turtle")
local fa = M.Deal(full, 99)
local seenF = {}
for i = 1, full.n do seenF[fa[i]] = (seenF[fa[i]] or 0) + 1 end
for f = 1, 42 do assert(seenF[f] == (f <= 34 and 4 or 1), "144 tiles: four of each face, one of each herb/season") end
print("mahjong: " .. dealt .. " deals across " .. #defs .. " layouts all clear by replay")

-------------------------------------------------- free-tile rules
local gs = M.Layout("goldshire")
local function at(L, x, y, z) for i, p in ipairs(L.pos) do if p.x == x and p.y == y and p.z == z then return i end end end
local all = {}
for i = 1, gs.n do all[i] = true end
assert(M.IsFree(gs, all, at(gs, -2, 3, 0)), "wing tile is free")
assert(M.IsFree(gs, all, at(gs, 0, 0, 0)), "corner with an open left side is free")
assert(not M.IsFree(gs, all, at(gs, 0, 2, 0)), "wing + neighbour block both sides")
assert(not M.IsFree(gs, all, at(gs, 4, 2, 0)), "covered tile is not free")
assert(not M.IsFree(gs, all, at(gs, 4, 2, 1)), "half-covered tile (top layer offset) is not free")
assert(M.IsFree(gs, all, at(gs, 4, 3, 2)) and M.IsFree(gs, all, at(gs, 6, 3, 2)), "top pair is free")
local p2 = {}; for i = 1, gs.n do p2[i] = all[i] end
p2[at(gs, -2, 3, 0)] = false
assert(M.IsFree(gs, p2, at(gs, 0, 2, 0)), "removing the wing frees its neighbour")
-- the game's rule agrees with ours on random partial boards of every layout
local rng = M.RNG(5)
for _, def in ipairs(defs) do
    local L = M.Layout(def.key)
    for _ = 1, 20 do
        local pr = {}
        for i = 1, L.n do pr[i] = rng(3) > 1 end
        for i = 1, L.n do
            if pr[i] then assert(M.IsFree(L, pr, i) == tfree(L.pos, pr, i), def.key .. ": free rule mismatch") end
        end
    end
end
-- matching: identical faces, any herb with any herb, any season with any season
assert(M.Matches(5, 5) and not M.Matches(5, 6) and not M.Matches(9, 10), "suits match exactly")
assert(M.Matches(35, 38) and M.Matches(36, 37) and M.Matches(39, 42), "herb/season groups match within")
assert(not M.Matches(38, 39) and not M.Matches(34, 35), "groups don't cross")
print("mahjong: free-tile + matching rules OK")

-------------------------------------------------- open the game: today's deal
assert(IFE:StartGame("mahjong"), "game registered")
local G = IFE.instances.mahjong
assert(G and G.frame:IsShown(), "game opens")
local d = IFE.db.mahjong
assert(d.mode == "daily" and d.layout == defs[1].key, "starts on the first layout's daily deal")
assert(G.g.day == IFE.DayNumber() and G.g.mode == "daily", "daily record")
local function shownTiles()
    local n = 0
    for _, b in ipairs(G.tiles) do if b.shown then n = n + 1 end end
    return n
end
assert(shownTiles() == G.L.n, "one tile button per tile")
assert(#G.tiles == 144, "pool of 144 tiles")
-- tiles are drawn lower layers first
for i = 1, G.L.n do
    for j = 1, G.L.n do
        local a, b = G.L.pos[i], G.L.pos[j]
        if a.z < b.z then assert(G.btn[i].level < G.btn[j].level, "upper layers drawn above") end
    end
end
assert(G.btn[1].art.tc and #G.btn[1].art.tc == 4, "faces cut from the atlas")
local dailyFaces = G.g.faces
G:LoadDaily(defs[1].key)
assert(G.g.faces == dailyFaces, "daily deal stable within a day")
-- every layout fits the board
for _, def in ipairs(defs) do
    G:LoadDaily(def.key)
    local L = G.L
    assert(G.tileW >= 30, def.key .. ": tiles legible (" .. G.tileW .. "px)")
    local cols, rows = (L.maxX - L.minX + 2) / 2, (L.maxY - L.minY + 2) / 2
    assert(cols * G.tileW + (L.maxZ + 2) * G.depth <= 676 and rows * G.tileH + (L.maxZ + 2) * G.depth <= 470, def.key .. " fits")
    for i = 1, L.n do
        local pt = G.btn[i].points[1]
        assert(pt[4] >= 0 and pt[4] + G.tileW <= 676 and -pt[5] >= 0 and -pt[5] + G.tileH <= 470, def.key .. ": tile inside the board")
    end
end
assert(shownTiles() == 144, "turtle shows 144")
print("mahjong: daily deals load on every layout, sized to fit (turtle tiles " .. G.tileW .. "x" .. G.tileH .. ")")

-------------------------------------------------- clicking: blocked, select, match, undo
G:LoadRandom("goldshire", true)
local L = G.L
assert(G.g.mode == "random" and d.mode == "random", "random deal")
local function freeIdx(pred)
    for i = 1, L.n do if G.present[i] and tfree(L.pos, G.present, i) and (not pred or pred(i)) then return i end end
end
local function blockedIdx()
    for i = 1, L.n do if G.present[i] and not tfree(L.pos, G.present, i) then return i end end
end
local blk = blockedIdx()
G.btn[blk]:Click()
assert(G.sel == nil and G.toast.text.text == "That tile is blocked", "blocked tile can't be picked")
-- force a known position: two free matching tiles + a free non-match
local a = freeIdx()
local b = freeIdx(function(i) return i ~= a end)
local c = freeIdx(function(i) return i ~= a and i ~= b end)
G.faces[a], G.faces[b], G.faces[c] = 35, 37, 39 -- two herbs and a season
G:Refresh()
G.btn[a]:Click(); assert(G.sel == a, "select a free tile")
assert(G.btn[a].glow.shown, "selection glows")
G.btn[a]:Click(); assert(G.sel == nil, "click again to deselect")
G.btn[a]:Click(); G.btn[c]:Click()
assert(G.sel == c and G.present[a], "herb doesn't match a season: selection moves")
G.btn[a]:Click(); G.btn[b]:Click()
assert(not G.present[a] and not G.present[b] and G.sel == nil, "herb + herb removed")
assert(not G.btn[a].shown and G:Left() == L.n - 2, "removed tiles hidden")
assert(#G.g.undo == 1 and G.g.started, "move recorded")
assert(G.g.gone:sub(a, a) == "1" and G.g.gone:sub(b, b) == "1", "saved as gone")
G:Undo()
assert(G.present[a] and G.present[b] and #G.g.undo == 0 and G.g.gone == string.rep("0", L.n), "undo puts the pair back")
G:Undo(); assert(G.toast.text.text == "Nothing to undo", "empty undo")
print("mahjong: click / match / wildcard groups / undo OK")

-------------------------------------------------- dimming
local blkd = blockedIdx()
d.dim = true; G:Refresh()
assert(G.btn[blkd].face.vc[1] < 0.8, "blocked tiles dimmed")
d.dim = false; G:Refresh()
assert(G.btn[blkd].face.vc[1] > 0.9, "dimming off")
d.dim = true; G:Refresh()

-------------------------------------------------- hint
local h0 = G.g.hints
G:Hint()
local hp = G.hintPair
assert(hp and G.g.hints == h0 + 1, "hint counted")
assert(G.present[hp[1]] and G.present[hp[2]] and tfree(L.pos, G.present, hp[1]) and tfree(L.pos, G.present, hp[2]), "hinted tiles are free")
assert(kind(G.faces[hp[1]]) == kind(G.faces[hp[2]]), "hinted tiles match")
assert(G.btn[hp[1]].glow.shown and G.btn[hp[2]].glow.shown, "hinted pair lit")
G.btn[hp[1]]:Click(); G.btn[hp[2]]:Click()
assert(not G.present[hp[1]], "hinted pair removable")
print("mahjong: hint OK")

-------------------------------------------------- stuck detection + shuffle
G:Restart()
assert(G:Left() == L.n and #G.g.undo == 0 and G.g.hints == 0 and G.g.time == 0, "restart resets the deal")
-- make every free tile a different kind: no moves
local kinds = {}
for i = 1, L.n do kinds[i] = 0 end
local nextKind = 1
local frees = {}
for i = 1, L.n do if tfree(L.pos, G.present, i) then frees[#frees + 1] = i end end
-- give the free tiles distinct kinds and pair them up with blocked tiles so counts stay even
local faces = {}
local blockedList = {}
for i = 1, L.n do if not tfree(L.pos, G.present, i) then blockedList[#blockedList + 1] = i end end
for n, i in ipairs(frees) do faces[i] = n; faces[blockedList[n]] = n end
local k = #frees
for n = #frees + 1, #blockedList, 2 do k = k + 1; faces[blockedList[n]] = k; faces[blockedList[n + 1]] = k end
for i = 1, L.n do assert(faces[i], "crafted face") end
G.faces = faces; G:Save()
assert(G:CheckStuck() and G.stuck:IsShown(), "no moves left detected")
local before = {}
for i = 1, L.n do before[#before + 1] = faces[i] end
local beforeStr = G.g.faces
G.stuck.shuffle:Click()
assert(not G.stuck:IsShown() and G.g.shuffles == 1, "shuffle from the stuck panel")
assert(#M.FreePairs(L, G.present, G.faces) > 0, "a move after shuffling")
local function multiset(t, present)
    local m = {}
    for i = 1, #t do if not present or present[i] then m[t[i]] = (m[t[i]] or 0) + 1 end end
    return m
end
local m1, m2 = multiset(before), multiset(G.faces)
for f, n in pairs(m1) do assert(m2[f] == n, "shuffle keeps the same tiles") end
G:Undo()
assert(G.g.faces == beforeStr, "shuffle can be undone")
-- Redeal after some moves: the result clears by replay
G:LoadRandom("turtle", true)
local TL = G.L
for _ = 1, 10 do local pr = M.FreePairs(TL, G.present, G.faces)[1]; G:Click(pr[1]); G:Click(pr[2]) end
assert(G:Left() == 124, "ten pairs taken")
for s = 1, 8 do
    local new, solvable, order = M.Redeal(TL, G.present, G.faces, M.RNG(s))
    assert(new and solvable, "turtle mid-game re-deal is solvable")
    local pr = {}; for i = 1, TL.n do pr[i] = G.present[i] end
    local ok, why = replay(TL.pos, new, order, pr)
    assert(ok, "re-deal clears by replay: " .. tostring(why))
    local mA, mB = multiset(G.faces, G.present), multiset(new, G.present)
    for f, n in pairs(mA) do assert(mB[f] == n, "same tiles after re-deal") end
end
-- a shape no shuffle can fix: two tiles stacked
local MW = M.Layout("moonwell")
local i0, i1 = at(MW, 7, 5, 0), at(MW, 7, 5, 1)
local pr = {}; for i = 1, MW.n do pr[i] = (i == i0 or i == i1) end
local fz = {}; for i = 1, MW.n do fz[i] = 1 end
assert(M.Redeal(MW, pr, fz, M.RNG(1)) == nil, "stacked last pair can't be shuffled free")
print("mahjong: stuck detection, shuffle (solvable re-deal, undoable) OK")

-------------------------------------------------- winning
G:LoadRandom("crossroads", true)
L = G.L
local _, order = M.Deal(L, G.g.seed)
local won0 = d.won
for _ = 1, 31 do G:Tick(1) end
G:Tick(30)
assert(G.g.time == 32, "timer runs while shown; hitches count at most a second")
for kk = #order / 2, 1, -1 do
    G.btn[order[2 * kk - 1]]:Click(); G.btn[order[2 * kk]]:Click()
end
assert(G.g.done and G:Left() == 0, "board cleared by the deal's own solution")
assert(G.win:IsShown() and G.win.title.text == "Board Cleared!", "win panel")
local st = d.stats.crossroads
assert(st.won == 1 and d.won == won0 + 1 and st.best == G.g.time, "win + best time recorded")
assert(G.g.newBest and G.win.note.text:find("New best"), "new best flagged")
assert((played[878] or 0) >= 1, "win sound")
local t = G.g.time; G:Tick(5); assert(G.g.time == t, "clock stops when done")
G.win.ok:Click(); assert(not G.win:IsShown(), "close win panel")
-- a hinted win doesn't set a best time
G:LoadRandom("crossroads")
assert(not G.g.done, "finished random deal replaced")
_, order = M.Deal(L, G.g.seed)
G:Hint()
G.g.time = 1
for kk = #order / 2, 1, -1 do G:Click(order[2 * kk - 1]); G:Click(order[2 * kk]) end
assert(G.g.done and st.won == 2 and st.best ~= 1, "hinted games don't set a best")
G.win.ok:Click()
print("mahjong: win, stats and best times OK")

-------------------------------------------------- undo history: cleared on a win, capped at 150
assert(#G.g.undo == 0, "a won deal keeps no undo history")
G:LoadDaily("crossroads")
L = G.L
_, order = M.Deal(L, G.g.seed)
for kk = #order / 2, 1, -1 do G:Click(order[2 * kk - 1]); G:Click(order[2 * kk]) end
assert(G.g.done and #G.g.undo == 0, "won daily: undo cleared")
G.win.ok:Click()
-- a finished deal saved by an older version with its history: dropped on load
G.g.undo = { 1, 2, 3 }
G:LoadDaily("crossroads")
assert(G.g.done and #G.g.undo == 0, "finished save's undo history dropped")
-- the cap: never more than 150 steps
G:LoadRandom("turtle", true)
local u = G.g.undo
for i = 1, 200 do u[i] = i end
local pr1 = M.FreePairs(G.L, G.present, G.faces)[1]; G:Click(pr1[1]); G:Click(pr1[2])
assert(#G.g.undo == 150 and G.g.undo[1] == 52, "undo capped at 150, oldest dropped")
-- an older save holding up to 300 steps keeps its newest 150
u = {}
for i = 1, 300 do u[i] = i end
G.g.undo = u
G:LoadRandom("turtle")
assert(#G.g.undo == 150 and G.g.undo[1] == 151 and G.g.undo[150] == 300, "old long history trimmed to the newest 150")
assert(G:Left() == 142, "the board in progress is kept")
print("mahjong: undo cleared on win and capped OK")

-------------------------------------------------- today's daily replaced and won again: counted once
local stc = d.stats.crossroads
assert(stc.daily == 1 and stc.lastDailyDay == IFE.DayNumber())
local wonC = stc.won
d.games.daily_crossroads = nil
G:LoadDaily("crossroads")
assert(not G.g.done)
_, order = M.Deal(L, G.g.seed)
for kk = #order / 2, 1, -1 do G:Click(order[2 * kk - 1]); G:Click(order[2 * kk]) end
assert(G.g.done and stc.won == wonC + 1 and stc.daily == 1, "today's daily counted once")
G.win.ok:Click()
print("mahjong: daily stat counted once per day OK")

-------------------------------------------------- save / restore across a reload
G:LoadDaily("keep")
L = G.L
for _ = 1, 4 do local p = M.FreePairs(L, G.present, G.faces)[1]; G:Click(p[1]); G:Click(p[2]) end
G:Shuffle()
local p = M.FreePairs(L, G.present, G.faces)[1]; G:Click(p[1]); G:Click(p[2])
G:Tick(0.9); G:Tick(0.9)
local snap = { faces = G.g.faces, gone = G.g.gone, undo = #G.g.undo, time = G.g.time, left = G:Left() }
assert(snap.left == 62 and snap.undo == 6, "progress before reload")
-- simulate /reload: saved variables copied, fresh instance
local function copy(v) if type(v) ~= "table" then return v end local o = {} for k2, x in pairs(v) do o[k2] = copy(x) end return o end
InFlightEntertainmentDB = copy(InFlightEntertainmentDB)
IFE.db = InFlightEntertainmentDB
F:Hide()
IFE.instances.mahjong = nil
IFE:StartGame("mahjong")
local G2 = IFE.instances.mahjong
assert(G2 ~= G, "fresh instance")
assert(G2.L.key == "keep" and G2.g.mode == "daily", "layout + mode restored")
assert(G2.g.faces == snap.faces and G2.g.gone == snap.gone and G2:Left() == snap.left, "board restored")
assert(#G2.g.undo == snap.undo and math.abs(G2.g.time - snap.time) < 1e-9, "undo stack + time restored")
assert((function() local n = 0 for _, b in ipairs(G2.tiles) do if b.shown then n = n + 1 end end return n end)() == 62, "restored board drawn")
G2:Undo(); G2:Undo()
assert(G2:Left() == 64 and G2.g.faces ~= snap.faces, "undo after reload reaches back through the shuffle")
-- corrupt saved record -> a fresh deal instead of an error
IFE.db.mahjong.games.daily_keep.faces = "garbage"
G2:LoadDaily("keep")
assert(G2:Left() == 72 and #G2.g.faces == 72, "corrupt save replaced")
print("mahjong: save / restore across reload OK")

-------------------------------------------------- timer pauses while hidden, layouts cycle, status
local tm = G2.g.time
F:Hide(); G2:Tick(10); assert(G2.g.time == tm, "clock paused while hidden")
F:Show(); G2:Tick(0.5); assert(G2.g.time > tm, "clock resumes")
G2:CycleLayout(1)
assert(IFE.db.mahjong.layout == "portal" and G2.L.key == "portal", "next layout")
G2:CycleLayout(-1); G2:CycleLayout(-1)
assert(G2.L.key == "zeppelin", "previous layout")
local def
for _, g in ipairs(IFE.games) do if g.key == "mahjong" then def = g end end
assert(def.accent and def.description and def.drawIcon, "registered with card info")
local s1 = def.status(G2)
assert(type(s1) == "string" and s1 ~= "", "status line")
local pz = M.FreePairs(G2.L, G2.present, G2.faces)[1]; G2:Click(pz[1]); G2:Click(pz[2])
local s2 = def.status(G2)
assert(s2:find("Zeppelin: 62 tiles left"), "status shows progress: " .. s2)
local icon = CreateFrame("Frame", nil, UIParent); def.drawIcon(icon)
assert(#icon.children >= 6, "icon drawn")
print("mahjong: status '" .. s2 .. "' / '" .. s1 .. "'")

-- the menu shows the card + status
local btnBack
local function find(root, pred) if pred(root) then return root end for _, c in ipairs(root.children) do local r = find(c, pred) if r then return r end end end
btnBack = find(F, function(o) return o.text and type(o.text) == "table" and o.text.text == "< Back to Menu" end)
btnBack:Click()
local card = find(F, function(o) return o.def and o.def.key == "mahjong" end)
assert(card and card.status.text:find("Zeppelin"), "menu card status")
F:Hide()
print("MAHJONG PASSED")
