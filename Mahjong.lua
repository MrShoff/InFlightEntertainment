-- Mahjong: tile-matching solitaire on stacked layouts (Data/MahjongLayouts.lua).
-- A tile is free when nothing lies on it and its left or right side is open; click two
-- free matching tiles to take them off. Herbs match any herb and seasons any season.
-- Every deal is built by reverse play (pairs are placed onto spots that would be free),
-- so it can always be cleared. Daily deal per layout plus random deals, undo, hints,
-- shuffle (re-dealt solvably when possible), a timer that pauses while the window is
-- hidden, and best times per layout. The deal in progress is kept in IFE.db.mahjong.
local _, IFE = ...
local T = IFE.THEME

local M = {}        -- rules + deal generator (also used by the tests)
IFE.Mahjong = M

local TEX_TILE = IFE.MEDIA .. "mahjong_tile"
local TEX_FACES = IFE.MEDIA .. "mahjong_faces"
local TEX_GLOW = IFE.MEDIA .. "mahjong_glow"
local MAX_TILES = 144
local ASPECT = 1.3          -- tile face height / width
local UNDO_MAX = 150
local BOARD_W, BOARD_H = 676, 470

local COL = {
    face = { 1, .96, .86 }, faceSel = { 1, .84, .46 }, faceDim = { .76, .72, .66 },
    side = { .16, .44, .34 }, artDim = { .78, .78, .78 },
    sel = { 1, .78, .2 }, hint = { .3, .95, .45 }, faceHint = { .84, 1, .84 },
}

---------------------------------------------------------------------------
-- Faces: 1-9 Coins, 10-18 Staves, 19-27 Runes, 28-31 Winds, 32-34 Dragons,
-- 35-38 Herbs (any herb matches any herb), 39-42 Seasons (likewise).
-- Kinds 1-34 are the faces themselves, kind 35 = herbs, kind 36 = seasons.
---------------------------------------------------------------------------
M.NUM_FACES, M.NUM_KINDS = 42, 36
local FACE_NAMES = {}
do
    local suits = { "Coins", "Staves", "Runes" }
    for s = 1, 3 do for n = 1, 9 do FACE_NAMES[(s - 1) * 9 + n] = n .. " of " .. suits[s] end end
    local rest = { "North Wind", "East Wind", "South Wind", "West Wind", "Fire Dragon", "Nature Dragon", "Frost Dragon",
        "Peacebloom", "Silverleaf", "Mageroyal", "Briarthorn", "Spring", "Summer", "Autumn", "Winter" }
    for k, n in ipairs(rest) do FACE_NAMES[27 + k] = n end
end
M.FACE_NAMES = FACE_NAMES

function M.Kind(f)
    if f <= 34 then return f end
    return f <= 38 and 35 or 36
end
function M.Matches(a, b) return a ~= nil and b ~= nil and a > 0 and b > 0 and M.Kind(a) == M.Kind(b) end

-- texcoords of a face in the 512x512 atlas (8 columns of 64x85 cells)
function M.FaceCoords(f)
    local c, r = (f - 1) % 8, math.floor((f - 1) / 8)
    return c / 8, (c + 1) / 8, r * 85 / 512, (r + 1) * 85 / 512
end

-- Park-Miller generator: the same seed gives the same deal on every client.
function M.RNG(seed)
    local s = math.floor(tonumber(seed) or 1) % 2147483646 + 1
    return function(n)
        s = (s * 16807) % 2147483647
        return n and (s % n + 1) or s
    end
end
local function Shuffle(t, rng)
    for i = #t, 2, -1 do
        local j = rng(i)
        t[i], t[j] = t[j], t[i]
    end
    return t
end

---------------------------------------------------------------------------
-- Layout geometry (half-tile units: a tile covers x..x+2, y..y+2 on layer z)
---------------------------------------------------------------------------
local compiled = {}

function M.Layouts() return InFlightEntertainment_MahjongLayouts or {} end

function M.Compile(def)
    local P = {}
    for _, r in ipairs(def.rows) do
        local z, y, x1, x2, step = r[1], r[2], r[3], r[4], r[5] or 2
        for x = x1, x2, step do P[#P + 1] = { x = x, y = y, z = z } end
    end
    table.sort(P, function(a, b)
        if a.z ~= b.z then return a.z < b.z end
        if a.y ~= b.y then return a.y < b.y end
        return a.x < b.x
    end)
    local L = { key = def.key, name = def.name, blurb = def.blurb, n = #P, pos = P,
        left = {}, right = {}, above = {}, below = {} }
    local minX, minY, maxX, maxY, maxZ = math.huge, math.huge, -math.huge, -math.huge, 0
    for i, p in ipairs(P) do
        L.left[i], L.right[i], L.above[i], L.below[i] = {}, {}, {}, {}
        minX, maxX = math.min(minX, p.x), math.max(maxX, p.x)
        minY, maxY = math.min(minY, p.y), math.max(maxY, p.y)
        maxZ = math.max(maxZ, p.z)
    end
    for i, p in ipairs(P) do
        for j, q in ipairs(P) do
            if i ~= j then
                local dx, dy = q.x - p.x, q.y - p.y
                local overlap = math.abs(dx) < 2 and math.abs(dy) < 2
                if q.z == p.z and math.abs(dy) < 2 then
                    if dx == -2 then table.insert(L.left[i], j)
                    elseif dx == 2 then table.insert(L.right[i], j) end
                elseif overlap and q.z > p.z then table.insert(L.above[i], j)
                elseif overlap and q.z < p.z then table.insert(L.below[i], j) end
            end
        end
    end
    L.minX, L.minY, L.maxX, L.maxY, L.maxZ = minX, minY, maxX, maxY, maxZ
    -- draw order: lower layers first; then right to left, top to bottom, so every tile's
    -- left/bottom side is covered by the face of the tile beside or below it
    local order = {}
    for i = 1, #P do order[i] = i end
    table.sort(order, function(a, b)
        local p, q = P[a], P[b]
        if p.z ~= q.z then return p.z < q.z end
        if p.x ~= q.x then return p.x > q.x end
        return p.y < q.y
    end)
    L.order = order
    return L
end

function M.Layout(key)
    if compiled[key] then return compiled[key] end
    for idx, def in ipairs(M.Layouts()) do
        if def.key == key then
            local L = M.Compile(def)
            L.index = idx
            compiled[key] = L
            return L
        end
    end
end

-- present[i] = true for tiles on the board
function M.IsFree(L, present, i)
    for _, j in ipairs(L.above[i]) do if present[j] then return false end end
    local blocked = false
    for _, j in ipairs(L.left[i]) do if present[j] then blocked = true; break end end
    if not blocked then return true end
    for _, j in ipairs(L.right[i]) do if present[j] then return false end end
    return true
end

-- every free matching pair { {i, j}, ... }
function M.FreePairs(L, present, faces)
    local byKind, pairs_ = {}, {}
    for i = 1, L.n do
        if present[i] and M.IsFree(L, present, i) then
            local k = M.Kind(faces[i])
            byKind[k] = byKind[k] or {}
            local list = byKind[k]
            for _, j in ipairs(list) do pairs_[#pairs_ + 1] = { j, i } end
            list[#list + 1] = i
        end
    end
    return pairs_
end

---------------------------------------------------------------------------
-- Reverse play: fill the positions in `inset` two at a time, each pair onto spots that
-- would both be free with it in place. Played backwards that order clears the board.
-- Rules that keep it from painting itself into a corner: a spot is only filled once
-- everything beneath it is, and never so that an empty run is left between two tiles
-- of a row (that gap could never be filled while staying free).
---------------------------------------------------------------------------
local function Gap(L, inset, placed, i, dir)
    local nb = L[dir]
    local stack, seen = {}, {}
    for _, q in ipairs(nb[i]) do
        if inset[q] and not placed[q] then stack[#stack + 1] = q; seen[q] = true end
    end
    while #stack > 0 do
        local r = table.remove(stack)
        for _, s in ipairs(nb[r]) do
            if inset[s] then
                if placed[s] then return true end
                if not seen[s] then seen[s] = true; stack[#stack + 1] = s end
            end
        end
    end
    return false
end

local function Placeable(L, inset, placed, i)
    if placed[i] or not inset[i] then return false end
    for _, j in ipairs(L.below[i]) do
        if inset[j] and not placed[j] then return false end
    end
    placed[i] = true
    local ok = M.IsFree(L, placed, i) and not Gap(L, inset, placed, i, "left") and not Gap(L, inset, placed, i, "right")
    placed[i] = nil
    return ok
end

local function Candidates(L, inset, placed, list)
    local c = {}
    for _, i in ipairs(list) do if Placeable(L, inset, placed, i) then c[#c + 1] = i end end
    return c
end

-- returns { a1, b1, a2, b2, ... } in placing order (remove from the end), or nil
function M.PlacePairs(L, inset, rng, attempts)
    local list = {}
    for i = 1, L.n do if inset[i] then list[#list + 1] = i end end
    local total = #list
    if total % 2 == 1 then return nil end
    for _ = 1, attempts or 60 do
        local placed, order = {}, {}
        local stuck = false
        while #order < total do
            local cands = Shuffle(Candidates(L, inset, placed, list), rng)
            local done = false
            for ai = 1, math.min(#cands, 6) do
                local a = cands[ai]
                placed[a] = true
                local c2 = Shuffle(Candidates(L, inset, placed, list), rng)
                for _, b in ipairs(c2) do
                    placed[b] = true
                    if M.IsFree(L, placed, a) then
                        order[#order + 1] = a; order[#order + 1] = b
                        done = true
                        break
                    end
                    placed[b] = nil
                end
                if done then break end
                placed[a] = nil
            end
            if not done then stuck = true; break end
        end
        if not stuck then return order end
    end
end

-- faces for a pair order: N/4 kinds with four tiles each (herbs/seasons: four different faces)
local function KindUnits(kind, rng)
    if kind <= 34 then return { { kind, kind }, { kind, kind } } end
    local base = kind == 35 and 35 or 39
    local f = Shuffle({ base, base + 1, base + 2, base + 3 }, rng)
    return { { f[1], f[2] }, { f[3], f[4] } }
end

function M.Deal(L, seed)
    local rng = M.RNG(seed)
    local inset = {}
    for i = 1, L.n do inset[i] = true end
    local order = M.PlacePairs(L, inset, rng, 400)
    if not order then return nil end
    local kinds = {}
    for k = 1, M.NUM_KINDS do kinds[k] = k end
    Shuffle(kinds, rng)
    local units, npairs, k = {}, L.n / 2, 0
    while #units < npairs do
        k = k % M.NUM_KINDS + 1
        for _, u in ipairs(KindUnits(kinds[k], rng)) do
            if #units < npairs then units[#units + 1] = u end
        end
    end
    Shuffle(units, rng)
    local faces = {}
    for p = 1, npairs do
        local u = units[p]
        faces[order[2 * p - 1]], faces[order[2 * p]] = u[1], u[2]
    end
    return faces, order
end

-- Re-deal the tiles still on the board. Solvable whenever reverse play can fill the
-- remaining spots; otherwise a random re-deal that still offers at least one move.
-- Returns newFaces, solvable (or nil when no shuffle can make a move).
function M.Redeal(L, present, faces, rng)
    local inset, kinds = {}, {}
    local count = 0
    for i = 1, L.n do
        if present[i] then
            inset[i] = true
            count = count + 1
            local k = M.Kind(faces[i])
            kinds[k] = kinds[k] or {}
            table.insert(kinds[k], faces[i])
        end
    end
    local units = {}
    for k = 1, M.NUM_KINDS do
        local list = kinds[k]
        if list then
            Shuffle(list, rng)
            for n = 1, #list - 1, 2 do units[#units + 1] = { list[n], list[n + 1] } end
        end
    end
    Shuffle(units, rng)
    local new = {}
    for i = 1, L.n do new[i] = faces[i] end
    local order = M.PlacePairs(L, inset, rng, 60)
    if order then
        for p = 1, #units do new[order[2 * p - 1]], new[order[2 * p]] = units[p][1], units[p][2] end
        return new, true, order
    end
    local free = {}
    for i = 1, L.n do if present[i] and M.IsFree(L, present, i) then free[#free + 1] = i end end
    if #free < 2 or #units == 0 then return nil end
    Shuffle(free, rng)
    local a, b = free[1], free[2]
    new[a], new[b] = units[1][1], units[1][2]
    local rest = {}
    for p = 2, #units do rest[#rest + 1] = units[p][1]; rest[#rest + 1] = units[p][2] end
    Shuffle(rest, rng)
    local n = 0
    for i = 1, L.n do
        if present[i] and i ~= a and i ~= b then n = n + 1; new[i] = rest[n] end
    end
    return new, false
end

---------------------------------------------------------------------------
-- Saved state
---------------------------------------------------------------------------
local function Clock(s)
    s = math.floor(s or 0)
    if s >= 3600 then return string.format("%d:%02d:%02d", math.floor(s / 3600), math.floor(s / 60) % 60, s % 60) end
    return string.format("%d:%02d", math.floor(s / 60), s % 60)
end

local function DayLabel(day)
    local t = day * 86400 + 43200
    return date("%b ", t) .. tonumber(date("%d", t))
end

local function Encode(faces, n)
    local t = {}
    for i = 1, n do t[i] = string.char(64 + faces[i]) end
    return table.concat(t)
end
local function Decode(s)
    local t = {}
    for i = 1, #s do t[i] = s:byte(i) - 64 end
    return t
end
local function ValidFaces(s, n)
    if type(s) ~= "string" or #s ~= n then return false end
    for i = 1, n do
        local f = s:byte(i) - 64
        if f < 1 or f > M.NUM_FACES then return false end
    end
    return true
end

local function DB()
    local d = IFE.db.mahjong
    if type(d.games) ~= "table" then d.games = {} end
    if type(d.stats) ~= "table" then d.stats = {} end
    if d.dim == nil then d.dim = true end
    d.won = tonumber(d.won) or 0
    if d.mode ~= "daily" and d.mode ~= "random" then d.mode = "daily" end
    if not M.Layout(d.layout or "") then
        local first = M.Layouts()[1]
        d.layout = first and first.key
    end
    return d
end
M.DB = DB

local function Stats(key)
    local d = DB()
    local st = d.stats[key]
    if type(st) ~= "table" then st = { won = 0, daily = 0 }; d.stats[key] = st end
    st.won, st.daily = tonumber(st.won) or 0, tonumber(st.daily) or 0
    return st
end

local function Valid(rec, L)
    if type(rec) ~= "table" or rec.layout ~= L.key or rec.n ~= L.n then return false end
    if not ValidFaces(rec.faces, L.n) or not ValidFaces(rec.start, L.n) then return false end
    if type(rec.gone) ~= "string" or #rec.gone ~= L.n or rec.gone:find("[^01]") then return false end
    if type(rec.undo) ~= "table" or rec.done == true then rec.undo = {} end -- a won deal needs no undo history
    local extra = #rec.undo - UNDO_MAX -- older saves kept up to 300 steps: keep the newest UNDO_MAX
    if extra > 0 then
        local u = {}
        for i = extra + 1, #rec.undo do u[#u + 1] = rec.undo[i] end
        rec.undo = u
    end
    rec.time, rec.hints, rec.shuffles = tonumber(rec.time) or 0, tonumber(rec.hints) or 0, tonumber(rec.shuffles) or 0
    return true
end

local function NewRecord(L, mode, seed, day)
    local faces = M.Deal(L, seed)
    if not faces then return nil end
    local s = Encode(faces, L.n)
    return { layout = L.key, n = L.n, mode = mode, seed = seed, day = day, start = s, faces = s,
        gone = string.rep("0", L.n), undo = {}, time = 0, hints = 0, shuffles = 0, done = false }
end

local function DailySeed(L, day) return day * 97 + L.index * 7919 end

---------------------------------------------------------------------------
-- UI
---------------------------------------------------------------------------
local G = {}
G.__index = G

function G:Build()
    local f = self.frame

    -- top bar: layout picker | deal title | daily / new deal
    self.prevBtn = IFE.Button(f, 26, 22, "<", { size = 12 }, function() self:CycleLayout(-1) end)
    self.prevBtn:SetPoint("TOPLEFT", 0, -3)
    self.nextBtn = IFE.Button(f, 26, 22, ">", { size = 12 }, function() self:CycleLayout(1) end)
    self.nextBtn:SetPoint("TOPLEFT", 194, -3)
    self.layoutName = IFE.Label(f, "GameFontNormal", "heading")
    self.layoutName:SetPoint("TOP", f, "TOPLEFT", 110, -8)
    self.layoutName:SetWordWrap(false)
    local pick = CreateFrame("Frame", nil, f)
    pick:SetSize(160, 24); pick:SetPoint("TOPLEFT", 30, -2); pick:EnableMouse(true)
    IFE.Tooltip(pick, function() return self.L and self.L.name or "Layout" end,
        function() return self.L and (self.L.blurb .. "\n" .. self.L.n .. " tiles. Use the arrows to pick another layout.") or "" end)
    self.newBtn = IFE.Button(f, 96, 22, "New Deal", { size = 12 }, function() self:LoadRandom(DB().layout, true) end)
    self.newBtn:SetPoint("TOPRIGHT", -2, -3)
    IFE.Tooltip(self.newBtn, "New Deal", "Deal a fresh random board on this layout. Every deal can be cleared.")
    self.dailyBtn = IFE.Button(f, 96, 22, "Daily Deal", { size = 12 }, function() self:LoadDaily(DB().layout) end)
    self.dailyBtn:SetPoint("RIGHT", self.newBtn, "LEFT", -4, 0)
    IFE.Tooltip(self.dailyBtn, "Daily Deal", "Today's deal for this layout: the same board for everyone, new each day.")
    self.title = IFE.Label(f, "GameFontHighlight", "muted")
    self.title:SetPoint("TOP", 0, -8)
    local sep = IFE.Divider(f, "BORDER")
    sep:SetPoint("TOPLEFT", 0, -30); sep:SetPoint("TOPRIGHT", 0, -30)

    -- board: a Classic panel holding a pool of tile buttons
    local board = CreateFrame("Frame", nil, f)
    board:SetSize(BOARD_W, BOARD_H)
    board:SetPoint("TOPLEFT", 0, -36)
    IFE.Skin(board, "panel")
    self.board = board
    self.tiles = {}
    for k = 1, MAX_TILES do self.tiles[k] = self:MakeTile(k) end

    -- bottom bar: tools, clock + record, dim option
    local function tool(label, n, fn, tip)
        local b = IFE.Button(f, 80, 24, label, { size = 12 }, fn)
        b:SetPoint("BOTTOMLEFT", (n - 1) * 84, 4)
        IFE.Tooltip(b, tip[1], tip[2])
        return b
    end
    self.undoBtn = tool("Undo", 1, function() self:Undo() end, { "Undo", "Put back the last pair (or undo a shuffle)." })
    self.hintBtn = tool("Hint", 2, function() self:Hint() end, { "Hint",
        "Light up a free matching pair; press again for another. Herbs match any herb and seasons any season. Hinted games don't set a best time." })
    self.shuffleBtn = tool("Shuffle", 3, function() self:Shuffle() end, { "Shuffle",
        "Re-deal the tiles left on the board. The new deal can still be cleared whenever the shape allows it. Shuffled games don't set a best time." })
    self.restartBtn = tool("Restart", 4, function() self:Restart() end, { "Restart", "Start this same deal again from the beginning." })
    self.clock = IFE.Label(f, "GameFontHighlight")
    self.clock:SetPoint("BOTTOMLEFT", 346, 20)
    self.clock:SetJustifyH("LEFT")
    self.record = IFE.Label(f, "GameFontNormalSmall", "muted")
    self.record:SetPoint("BOTTOMLEFT", 346, 4)
    self.record:SetJustifyH("LEFT")
    self.dimBox = IFE.Check(f, "Dim blocked", function() return DB().dim end, function()
        local d = DB(); d.dim = not d.dim
        self:Refresh()
    end, true)
    self.dimBox:SetPoint("BOTTOMRIGHT", -2, 3)
    IFE.Tooltip(self.dimBox, "Dim blocked tiles", "When checked, tiles that can't be taken yet are shaded darker.")

    self.toast = IFE.Toast(f)
    self.toast:SetPoint("TOP", board, "TOP", 0, -10)
    self.toast:SetFrameLevel(self.frame:GetFrameLevel() + 190) -- above the tile stack
    self:BuildWin()
    self:BuildStuck()

    -- timer (OnUpdate only runs while the window is shown, so it pauses when hidden)
    local ticker = CreateFrame("Frame", nil, f)
    ticker:SetScript("OnUpdate", function(_, e) self:Tick(e) end)
    self.tickAcc = 0
end

function G:MakeTile(k)
    local b = CreateFrame("Button", nil, self.board)
    b.shadow = b:CreateTexture(nil, "BACKGROUND", nil, -2)
    b.shadow:SetTexture(TEX_TILE)
    b.shadow:SetVertexColor(0, 0, 0, .38)
    b.side = b:CreateTexture(nil, "BACKGROUND", nil, 0)
    b.side:SetTexture(TEX_TILE)
    b.side:SetVertexColor(COL.side[1], COL.side[2], COL.side[3], 1)
    b.face = b:CreateTexture(nil, "BORDER")
    b.face:SetTexture(TEX_TILE)
    b.face:SetAllPoints()
    b.art = b:CreateTexture(nil, "ARTWORK")
    b.art:SetTexture(TEX_FACES)
    b.glow = b:CreateTexture(nil, "OVERLAY")
    b.glow:SetTexture(TEX_GLOW)
    b.glow:SetPoint("TOPLEFT", -2, 2); b.glow:SetPoint("BOTTOMRIGHT", 2, -2)
    b.glow:Hide()
    b.hl = b:CreateTexture(nil, "HIGHLIGHT")
    b.hl:SetTexture(TEX_TILE)
    b.hl:SetAllPoints()
    b.hl:SetBlendMode("ADD")
    b.hl:SetVertexColor(1, 1, 1, .16)
    b:SetScript("OnClick", function(btn) if btn.pos then self:Click(btn.pos) end end)
    b:Hide()
    return b
end

function G:BuildPanel(w, h, titleText)
    local p = CreateFrame("Frame", nil, self.frame)
    p:SetSize(w, h)
    p:SetPoint("CENTER", self.board, "CENTER", 0, 0)
    p:SetFrameLevel(self.frame:GetFrameLevel() + 200)
    p:EnableMouse(true)
    IFE.Skin(p, "window")
    local close = IFE.CloseButton(p, function() p:Hide() end)
    close:SetPoint("TOPRIGHT", -4, -4)
    p.title = IFE.Label(p, "GameFontNormalHuge", "heading")
    p.title:SetPoint("TOP", 0, -24)
    p.title:SetText(titleText)
    p.sub = IFE.Label(p, "GameFontHighlight", "muted")
    p.sub:SetPoint("TOP", p.title, "BOTTOM", 0, -6)
    p:Hide()
    return p
end

function G:BuildWin()
    local p = self:BuildPanel(330, 270, "Board Cleared!")
    local rule = IFE.Divider(p)
    rule:SetPoint("TOPLEFT", 30, -78); rule:SetPoint("TOPRIGHT", -30, -78)
    p.rows = {}
    for n, name in ipairs({ "Time", "Hints", "Shuffles", "Best time" }) do
        local y = -90 - (n - 1) * 22
        local l = IFE.Label(p, "GameFontNormal", "heading")
        l:SetPoint("TOPLEFT", 60, y)
        l:SetText(name)
        local v = IFE.Label(p, "GameFontHighlight")
        v:SetPoint("TOPRIGHT", -60, y)
        p.rows[n] = v
    end
    p.note = IFE.Label(p, "GameFontNormalSmall", "muted")
    p.note:SetPoint("TOP", 0, -184)
    p.note:SetWidth(280)
    p.new = IFE.Button(p, 130, 26, "New Deal", { size = 13 }, function() p:Hide(); self:LoadRandom(DB().layout, true) end)
    p.new:SetPoint("BOTTOMLEFT", 30, 20)
    p.ok = IFE.Button(p, 130, 26, "Close", { size = 13 }, function() p:Hide() end)
    p.ok:SetPoint("BOTTOMRIGHT", -30, 20)
    self.win = p
end

function G:BuildStuck()
    local p = self:BuildPanel(360, 190, "No Moves Left")
    p.sub:SetWidth(300)
    p.sub:SetText("No free tiles match. Shuffle the tiles that are left, take a move back, or start the deal again.")
    local bw = 96
    p.shuffle = IFE.Button(p, bw, 26, "Shuffle", { size = 13 }, function() p:Hide(); self:Shuffle() end)
    p.shuffle:SetPoint("BOTTOM", -(bw + 8), 22)
    p.undo = IFE.Button(p, bw, 26, "Undo", { size = 13 }, function() p:Hide(); self:Undo() end)
    p.undo:SetPoint("BOTTOM", 0, 22)
    p.restart = IFE.Button(p, bw, 26, "Restart", { size = 13 }, function() p:Hide(); self:Restart() end)
    p.restart:SetPoint("BOTTOM", bw + 8, 22)
    self.stuck = p
end

---------------------------------------------------------------------------
-- Board geometry: scale the layout to fit, layers stepped up and to the right
---------------------------------------------------------------------------
function G:Arrange()
    local L = self.L
    for k = 1, MAX_TILES do self.tiles[k]:Hide(); self.tiles[k].pos = nil end
    self.btn = {}
    local cols, rows = (L.maxX - L.minX + 2) / 2, (L.maxY - L.minY + 2) / 2
    local aw, ah = BOARD_W - 24, BOARD_H - 24
    local w = math.min(58, aw / (cols + 0.13 * (L.maxZ + 2)), ah / (rows * ASPECT + 0.13 * (L.maxZ + 2)))
    w = math.floor(w)
    local h = math.floor(w * ASPECT + 0.5)
    local t = math.max(3, math.floor(w * 0.12 + 0.5))
    local totalW = cols * w + (L.maxZ + 2) * t
    local totalH = rows * h + (L.maxZ + 2) * t
    local ox = math.floor((BOARD_W - totalW) / 2) + 2 * t
    local oy = math.floor((BOARD_H - totalH) / 2) + L.maxZ * t
    self.tileW, self.tileH, self.depth = w, h, t
    local inset = math.max(2, math.floor(w * 0.07 + 0.5))
    local level = self.board:GetFrameLevel() + 2
    for rank, i in ipairs(L.order) do
        local p = L.pos[i]
        local b = self.tiles[rank]
        b.pos = i
        self.btn[i] = b
        b:SetSize(w, h)
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", self.board, "TOPLEFT", ox + (p.x - L.minX) / 2 * w + p.z * t, -(oy + (p.y - L.minY) / 2 * h - p.z * t))
        b:SetFrameLevel(level + rank)
        b.side:ClearAllPoints()
        b.side:SetPoint("TOPLEFT", -t, -t); b.side:SetPoint("BOTTOMRIGHT", -t, -t)
        local s = t + math.ceil(t / 2)
        b.shadow:ClearAllPoints()
        b.shadow:SetPoint("TOPLEFT", -s, -s); b.shadow:SetPoint("BOTTOMRIGHT", -s, -s)
        b.art:ClearAllPoints()
        b.art:SetPoint("TOPLEFT", inset, -inset); b.art:SetPoint("BOTTOMRIGHT", -inset, inset)
    end
    self.arranged = L.key
end

---------------------------------------------------------------------------
-- Loading deals
---------------------------------------------------------------------------
function G:Load(rec)
    local L = M.Layout(rec.layout)
    self.L, self.g = L, rec
    self.faces = Decode(rec.faces)
    self.present = {}
    for i = 1, L.n do self.present[i] = rec.gone:sub(i, i) == "0" end
    if self.arranged ~= L.key then self:Arrange() end
    self.sel, self.hintPair, self.hintIdx = nil, nil, 0
    self.win:Hide(); self.stuck:Hide(); self.toast:Hide()
    self:Refresh()
    self:CheckStuck()
end

function G:LoadDaily(key)
    local d = DB()
    local L = M.Layout(key)
    if not L then return end
    local day = IFE.DayNumber()
    local slot = "daily_" .. key
    local rec = d.games[slot]
    if not Valid(rec, L) or rec.day ~= day then
        rec = NewRecord(L, "daily", DailySeed(L, day), day)
        if not rec then return end
        d.games[slot] = rec
    end
    d.mode, d.layout = "daily", key
    self:Load(rec)
end

function G:LoadRandom(key, fresh)
    local d = DB()
    local L = M.Layout(key)
    if not L then return end
    local slot = "random_" .. key
    local rec = d.games[slot]
    if fresh or not Valid(rec, L) or rec.done then
        rec = nil
        for _ = 1, 5 do
            rec = NewRecord(L, "random", math.random(1, 999999))
            if rec then break end
        end
        if not rec then return end
        d.games[slot] = rec
    end
    d.mode, d.layout = "random", key
    self:Load(rec)
end

function G:CycleLayout(dir)
    local list = M.Layouts()
    local cur = 1
    for i, def in ipairs(list) do if def.key == DB().layout then cur = i end end
    local key = list[(cur - 1 + dir) % #list + 1].key
    if DB().mode == "random" then self:LoadRandom(key) else self:LoadDaily(key) end
end

---------------------------------------------------------------------------
-- Play
---------------------------------------------------------------------------
function G:Save()
    local g, L = self.g, self.L
    g.faces = Encode(self.faces, L.n)
    local t = {}
    for i = 1, L.n do t[i] = self.present[i] and "0" or "1" end
    g.gone = table.concat(t)
end

function G:Left()
    local n = 0
    for i = 1, self.L.n do if self.present[i] then n = n + 1 end end
    return n
end

function G:Click(i)
    local g = self.g
    if not g or g.done or not self.present[i] then return end
    self.hintPair = nil
    if not M.IsFree(self.L, self.present, i) then
        self.toast:Show_("That tile is blocked", 1)
        self:Refresh()
        return
    end
    if self.sel == i then
        self.sel = nil
    elseif self.sel and M.Matches(self.faces[self.sel], self.faces[i]) then
        self:Remove(self.sel, i)
        return
    else
        self.sel = i
    end
    self:Refresh()
end

function G:Remove(a, b)
    local g = self.g
    self.present[a], self.present[b] = false, false
    local u = g.undo
    u[#u + 1] = a * 256 + b
    while #u > UNDO_MAX do table.remove(u, 1) end
    g.started = true
    self.sel = nil
    self:Save()
    if PlaySound and SOUNDKIT and SOUNDKIT.IG_ABILITY_ICON_DROP then pcall(PlaySound, SOUNDKIT.IG_ABILITY_ICON_DROP) end
    if self:Left() == 0 then self:Complete(); return end
    self:Refresh()
    self:CheckStuck()
end

function G:CheckStuck()
    local g = self.g
    if not g or g.done then self.stuck:Hide(); return false end
    if #M.FreePairs(self.L, self.present, self.faces) == 0 then
        self.stuck:Show()
        return true
    end
    self.stuck:Hide()
    return false
end

function G:Undo()
    local g = self.g
    if not g or g.done then return end
    local e = table.remove(g.undo)
    if not e then self.toast:Show_("Nothing to undo", 1.2); return end
    if type(e) == "string" then
        if ValidFaces(e, self.L.n) then self.faces = Decode(e) end
    else
        local a, b = math.floor(e / 256), e % 256
        if self.present[a] ~= nil then self.present[a] = true end
        if self.present[b] ~= nil then self.present[b] = true end
    end
    self.sel, self.hintPair = nil, nil
    self:Save()
    self.stuck:Hide()
    self:Refresh()
    self:CheckStuck()
end

function G:Hint()
    local g = self.g
    if not g or g.done then return end
    local list = M.FreePairs(self.L, self.present, self.faces)
    if #list == 0 then self:CheckStuck(); return end
    self.hintIdx = self.hintIdx % #list + 1
    self.hintPair = list[self.hintIdx]
    self.sel = nil
    g.hints = g.hints + 1
    g.started = true
    self:Refresh()
end

function G:Shuffle()
    local g = self.g
    if not g or g.done then return end
    local rng = M.RNG(math.random(1, 2147483000))
    local new, solvable = M.Redeal(self.L, self.present, self.faces, rng)
    if not new then
        self.toast:Show_("Shuffling can't free a pair here. Try Undo or Restart.", 2.5)
        return
    end
    local u = g.undo
    u[#u + 1] = Encode(self.faces, self.L.n)
    while #u > UNDO_MAX do table.remove(u, 1) end
    self.faces = new
    g.shuffles = g.shuffles + 1
    g.started = true
    self.sel, self.hintPair = nil, nil
    self:Save()
    self.stuck:Hide()
    self:Refresh()
    self.toast:Show_(solvable and "Shuffled" or "Shuffled (this shape may not clear completely)", 1.5)
    self:CheckStuck()
end

function G:Restart()
    local g = self.g
    if not g then return end
    g.faces = g.start
    g.gone = string.rep("0", self.L.n)
    g.undo = {}
    g.time, g.hints, g.shuffles = 0, 0, 0
    g.done, g.started, g.newBest = false, false, nil
    self:Load(g)
end

function G:Complete()
    local g = self.g
    g.done = true
    g.time = math.floor(g.time)
    g.undo = {} -- the deal is won: its undo history is no longer needed
    self.sel, self.hintPair = nil, nil
    local d = DB()
    local st = Stats(g.layout)
    st.won = st.won + 1
    d.won = d.won + 1
    if g.mode == "daily" then
        -- one daily per layout per day, even if today's record was replaced and won again
        local day = tonumber(g.day) or IFE.DayNumber()
        if tonumber(st.lastDailyDay) ~= day then
            st.daily = st.daily + 1
            st.lastDailyDay = day
        end
    end
    local best = false
    if g.hints == 0 and g.shuffles == 0 and (not st.best or g.time < st.best) then st.best = g.time; best = true end
    g.newBest = best
    if PlaySound and SOUNDKIT and SOUNDKIT.IG_QUEST_LIST_COMPLETE then pcall(PlaySound, SOUNDKIT.IG_QUEST_LIST_COMPLETE) end
    self:Refresh()
    self:ShowWin()
end

function G:ShowWin()
    local g, p = self.g, self.win
    local st = Stats(g.layout)
    p.sub:SetText(self:TitleText())
    p.rows[1]:SetText(Clock(g.time))
    p.rows[2]:SetText(tostring(g.hints))
    p.rows[3]:SetText(tostring(g.shuffles))
    p.rows[4]:SetText(st.best and Clock(st.best) or "-")
    if g.newBest then p.note:SetText("New best time on " .. self.L.name .. "!")
    elseif g.hints > 0 or g.shuffles > 0 then p.note:SetText("Games with hints or shuffles don't set a best time.")
    else p.note:SetText(self.L.name .. " boards cleared: " .. st.won) end
    p:Show()
end

function G:Tick(e)
    local g = self.g
    if not g or g.done or not self.frame:IsVisible() then return end
    if e > 1 then e = 1 end -- a long hitch (loading screen) isn't play time
    g.time = g.time + e
    self.tickAcc = self.tickAcc + e
    if self.tickAcc >= 0.2 then
        self.tickAcc = 0
        self:UpdateClock()
    end
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------
function G:TitleText()
    local g = self.g
    if g.mode == "daily" then return "Daily Deal  -  " .. DayLabel(g.day) end
    return "Deal #" .. g.seed
end

function G:UpdateClock()
    local left = self:Left()
    self.clock:SetText(Clock(self.g.time) .. "     " .. left .. " tile" .. (left == 1 and "" or "s") .. " left")
end

local function Tint(tex, c, a) tex:SetVertexColor(c[1], c[2], c[3], a or 1) end

function G:Refresh()
    local g, L = self.g, self.L
    if not g then return end
    local d = DB()
    local dim = d.dim
    local hp = self.hintPair
    for i = 1, L.n do
        local b = self.btn[i]
        if self.present[i] then
            local f = self.faces[i]
            b.art:SetTexCoord(M.FaceCoords(f))
            local free = M.IsFree(L, self.present, i)
            if i == self.sel then
                Tint(b.face, COL.faceSel); Tint(b.art, T.white)
                Tint(b.glow, COL.sel); b.glow:Show()
            elseif hp and (hp[1] == i or hp[2] == i) then
                Tint(b.face, COL.faceHint); Tint(b.art, T.white)
                Tint(b.glow, COL.hint); b.glow:Show()
            else
                b.glow:Hide()
                if dim and not free then Tint(b.face, COL.faceDim); Tint(b.art, COL.artDim)
                else Tint(b.face, COL.face); Tint(b.art, T.white) end
            end
            b:Show()
        else
            b:Hide()
        end
    end
    self.layoutName:SetText(L.name .. "  (" .. L.n .. ")")
    self.title:SetText(self:TitleText())
    if g.mode == "daily" then self.dailyBtn:LockHighlight() else self.dailyBtn:UnlockHighlight() end
    self:UpdateClock()
    local st = Stats(L.key)
    self.record:SetText("Best " .. (st.best and Clock(st.best) or "-") .. "   Cleared " .. st.won .. "   All boards " .. d.won)
    local playing = not g.done
    self.undoBtn:SetEnabled(playing and #g.undo > 0)
    self.hintBtn:SetEnabled(playing)
    self.shuffleBtn:SetEnabled(playing)
    self.restartBtn:SetEnabled(g.started == true or g.done == true)
end

function G:OnShow()
    local d = DB()
    local g = self.g
    if not g then
        if d.mode == "random" then self:LoadRandom(d.layout) else self:LoadDaily(d.layout) end
    elseif g.mode == "daily" and g.day ~= IFE.DayNumber() and (g.done or not g.started) then
        self:LoadDaily(g.layout) -- a new day: move on to today's deal
    else
        self:Refresh()
    end
end

---------------------------------------------------------------------------
IFE:RegisterGame({
    key = "mahjong",
    title = "Mahjong",
    accent = "#5fbf8f",
    description = "Clear the stacked tiles two at a time by matching free pairs. Seven layouts, a daily deal for each.",
    create = function(f)
        local self = setmetatable({ frame = f }, G)
        self:Build()
        return self
    end,
    status = function(inst)
        local d = DB()
        local L = M.Layout(d.layout or "")
        if not L then return "" end
        local rec = d.games[(d.mode == "random" and "random_" or "daily_") .. L.key]
        if type(rec) == "table" and rec.started and not rec.done and type(rec.gone) == "string" then
            local _, removed = rec.gone:gsub("1", "")
            return L.name .. ": " .. (L.n - removed) .. " tiles left, " .. Clock(rec.time)
        end
        if d.won > 0 then return "Boards cleared: " .. d.won .. "  -  today's deals await" end
        return "Today's deals await on " .. #M.Layouts() .. " layouts"
    end,
    drawIcon = function(icon)
        local spots = { { 6, -26, 32 }, { 26, -12, 1 }, { 46, -26, 35 } }
        for n, s in ipairs(spots) do
            local side = icon:CreateTexture(nil, "ARTWORK", nil, n * 2 - 2)
            side:SetTexture(TEX_TILE); side:SetSize(30, 40)
            side:SetPoint("TOPLEFT", s[1] - 4, s[2] - 4)
            side:SetVertexColor(COL.side[1], COL.side[2], COL.side[3], 1)
            local face = icon:CreateTexture(nil, "ARTWORK", nil, n * 2 - 1)
            face:SetTexture(TEX_TILE); face:SetSize(30, 40)
            face:SetPoint("TOPLEFT", s[1], s[2])
            face:SetVertexColor(COL.face[1], COL.face[2], COL.face[3], 1)
            local art = icon:CreateTexture(nil, "OVERLAY", nil, n)
            art:SetTexture(TEX_FACES)
            art:SetTexCoord(M.FaceCoords(s[3]))
            art:SetPoint("TOPLEFT", face, "TOPLEFT", 2, -2); art:SetPoint("BOTTOMRIGHT", face, "BOTTOMRIGHT", -2, 2)
        end
    end,
})
