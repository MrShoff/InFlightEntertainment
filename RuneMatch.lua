-- Rune Match: swap neighbouring runes to line up three or more of a kind.
-- Match 4 forges a Leyline Rune (clears its whole row or column when it goes off), match 5
-- or an L / T shape forges a Nova Rune (blasts the 3x3 around it). Cascades multiply the
-- score. Two modes: Levels (64 levels with a move limit, a score target and sometimes a
-- "clear N runes of one school" goal, 1-3 stars) and Zen (no limit, high score).
-- The board in progress of each mode is kept in IFE.db.runematch and survives /reload.
local _, IFE = ...
local T = IFE.THEME

local W, H = 8, 8
local N = W * H
local CELL, TILE = 56, 52
local GRID = CELL * W
local BOARDW = GRID + 18
local SHEET = IFE.MEDIA .. "runematch_sheet" -- addon file: loaded directly (no file ID to check)

local SWAP_T, CLEAR_T, SHUFFLE_T = 0.16, 0.22, 0.4
local HINT_DELAY = 5
local MAX_FRAME = 0.1

-- six schools of runes: colour + outline shape + carved glyph (see tools/runematch_art.py)
local RUNES = {
    { name = "Fire", hex = "#ff6a48", shape = "triangle" },
    { name = "Frost", hex = "#5aa8ff", shape = "diamond" },
    { name = "Nature", hex = "#5fd35a", shape = "hexagon" },
    { name = "Light", hex = "#ffd040", shape = "sun disc" },
    { name = "Arcane", hex = "#c27bff", shape = "star" },
    { name = "Moon", hex = "#d8e2ee", shape = "crescent" },
}
local FX = { row = 0, col = 1, nova = 2, hint = 3, star = 4, sparkle = 5, beam = 6, shock = 7 }
local SPECIAL_CODE = { row = "r", col = "c", nova = "n" }
local CODE_SPECIAL = { r = "row", c = "col", n = "nova" }
local SPECIAL_BONUS = { row = 30, col = 30, nova = 60 }

---------------------------------------------------------------------------
-- Levels: generated from a formula (moves, target, colours, optional school goal).
---------------------------------------------------------------------------
local NUM_LEVELS = 64
local LEVELS = {}
for i = 1, NUM_LEVELS do
    local colors = i <= 6 and 5 or 6
    local moves = 18 + (i % 4 == 0 and 4 or 0) + (i % 7 == 0 and -3 or 0) + (i > 40 and 2 or 0)
    -- points per move a careful player makes; tuned with a bot (5 colours cascade far more)
    local perMove = colors == 5 and (95 + i * 3) or (44 + math.floor(i * 0.55))
    local goal
    if i >= 4 and i % 3 == 1 then
        goal = { color = (i * 5) % colors + 1, count = math.floor(moves * (0.75 + i / 200) + 0.5) }
        perMove = perMove - 10 -- the school goal is the hard part
    end
    local target = math.floor(moves * perMove / 50 + 0.5) * 50
    LEVELS[i] = { moves = moves, target = target, colors = colors, goal = goal,
        stars = { target, math.floor(target * 1.3 / 50 + 0.5) * 50, math.floor(target * 1.6 / 50 + 0.5) * 50 },
        bonus = math.floor(target / moves / 10 + 0.5) * 10 }
end

local function Idx(r, c) return (r - 1) * W + c end
local function RC(i) return math.floor((i - 1) / W) + 1, (i - 1) % W + 1 end
local function Adjacent(a, b)
    if not a or not b then return false end
    local ra, ca = RC(a)
    local rb, cb = RC(b)
    return math.abs(ra - rb) + math.abs(ca - cb) == 1
end

local function Comma(n)
    local s = tostring(math.floor(n or 0))
    local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (out:gsub("^,", ""))
end

local function DB()
    local d = IFE.db.runematch
    if type(d.stars) ~= "table" then d.stars = {} end
    if type(d.best) ~= "table" then d.best = {} end
    if type(d.games) ~= "table" then d.games = {} end
    d.unlocked = math.max(1, math.min(NUM_LEVELS, tonumber(d.unlocked) or 1))
    d.level = math.max(1, math.min(d.unlocked, tonumber(d.level) or 1))
    d.zenBest = tonumber(d.zenBest) or 0
    if d.mode ~= "levels" and d.mode ~= "zen" then d.mode = "levels" end
    if d.sound == nil then d.sound = true end
    return d
end

local function TotalStars()
    local n = 0
    for _, s in pairs(DB().stars) do n = n + (tonumber(s) or 0) end
    return n
end

local function Sound(name)
    if not DB().sound then return end
    local id = SOUNDKIT and SOUNDKIT[name]
    if id and PlaySound then pcall(PlaySound, id, "SFX") end
end

local function SetCell(tex, row, col)
    tex:SetTexCoord(col / 8, (col + 1) / 8, row / 2, (row + 1) / 2)
end

local G = {}
G.__index = G
G.LEVELS = LEVELS
G.RUNES = RUNES
G.Idx, G.RC = Idx, RC

---------------------------------------------------------------------------
-- Deterministic random numbers (Park-Miller, exact in doubles)
---------------------------------------------------------------------------
function G:Rand(n)
    self.seed = (self.seed * 16807) % 2147483647
    return math.floor(self.seed / 2147483647 * n) + 1
end

local function FreshSeed()
    return (math.floor((time and time() or 0) + (GetTime and GetTime() or 0) * 1000) % 2147483646) + 1
end

---------------------------------------------------------------------------
-- Board logic (no drawing in here)
---------------------------------------------------------------------------
function G:NewPiece(c, s)
    self.pid = (self.pid or 0) + 1
    return { c = c, s = s, id = self.pid }
end

function G:Col(i) local p = self.cells[i]; return p and p.c end

-- Is cell i part of a horizontal or vertical line of 3+?
function G:RunAt(i)
    local c = self:Col(i)
    if not c then return false end
    local r, cc = RC(i)
    local n, k = 1, cc - 1
    while k >= 1 and self:Col(Idx(r, k)) == c do n = n + 1; k = k - 1 end
    k = cc + 1
    while k <= W and self:Col(Idx(r, k)) == c do n = n + 1; k = k + 1 end
    if n >= 3 then return true end
    n, k = 1, r - 1
    while k >= 1 and self:Col(Idx(k, cc)) == c do n = n + 1; k = k - 1 end
    k = r + 1
    while k <= H and self:Col(Idx(k, cc)) == c do n = n + 1; k = k + 1 end
    return n >= 3
end

function G:SwapMakesMatch(a, b)
    if not Adjacent(a, b) then return false end
    local cells = self.cells
    cells[a], cells[b] = cells[b], cells[a]
    local ok = self:RunAt(a) or self:RunAt(b)
    cells[a], cells[b] = cells[b], cells[a]
    return ok
end

-- All legal swaps as {a, b} pairs.
function G:AllMoves()
    local list = {}
    for i = 1, N do
        local r, c = RC(i)
        if c < W and self:SwapMakesMatch(i, i + 1) then list[#list + 1] = { i, i + 1 } end
        if r < H and self:SwapMakesMatch(i, i + W) then list[#list + 1] = { i, i + W } end
    end
    return list
end

function G:FindMove()
    for i = 1, N do
        local r, c = RC(i)
        if c < W and self:SwapMakesMatch(i, i + 1) then return i, i + 1 end
        if r < H and self:SwapMakesMatch(i, i + W) then return i, i + W end
    end
end

-- A fresh board with no lines and at least one legal swap.
function G:Generate()
    self.cells = {}
    for _ = 1, 500 do
        for i = 1, N do
            local r, c = RC(i)
            local col
            repeat
                col = self:Rand(self.colors)
            until not ((c > 2 and self:Col(i - 1) == col and self:Col(i - 2) == col)
                or (r > 2 and self:Col(i - W) == col and self:Col(i - 2 * W) == col))
            self.cells[i] = self:NewPiece(col)
        end
        if self:FindMove() then return end
    end
end

-- Lines of 3+ grouped into connected same-colour shapes (an L or T is one group).
function G:FindGroups()
    local runs = {}
    local function scan(len1, len2, at, dir)
        for a = 1, len1 do
            local b = 1
            while b <= len2 do
                local col = self:Col(at(a, b))
                local e = b
                while col and e + 1 <= len2 and self:Col(at(a, e + 1)) == col do e = e + 1 end
                if col and e - b + 1 >= 3 then
                    local cells = {}
                    for k = b, e do cells[#cells + 1] = at(a, k) end
                    runs[#runs + 1] = { cells = cells, dir = dir, color = col }
                end
                b = e + 1
            end
        end
    end
    scan(H, W, function(r, c) return Idx(r, c) end, "h")
    scan(W, H, function(c, r) return Idx(r, c) end, "v")
    if #runs == 0 then return {} end
    -- union-find over runs that share a cell
    local parent = {}
    for k = 1, #runs do parent[k] = k end
    local function find(k) while parent[k] ~= k do k = parent[k] end return k end
    local owner = {}
    for k, run in ipairs(runs) do
        for _, i in ipairs(run.cells) do
            if owner[i] then parent[find(k)] = find(owner[i]) else owner[i] = k end
        end
    end
    local byRoot, groups = {}, {}
    for k, run in ipairs(runs) do
        local root = find(k)
        local g = byRoot[root]
        if not g then
            g = { runs = {}, set = {}, list = {}, color = run.color, maxLen = 0 }
            byRoot[root] = g
            groups[#groups + 1] = g
        end
        g.runs[#g.runs + 1] = run
        if #run.cells > g.maxLen then g.maxLen, g.longest = #run.cells, run end
        if run.dir == "h" then g.hasH = true else g.hasV = true end
        for _, i in ipairs(run.cells) do
            if g.set[i] then g.cross = i else g.set[i] = true; g.list[#g.list + 1] = i end
        end
    end
    for _, g in ipairs(groups) do
        table.sort(g.list)
        if g.maxLen >= 5 or (g.hasH and g.hasV) then g.kind = "nova"
        elseif g.maxLen == 4 then g.kind = g.longest.dir == "h" and "row" or "col" end
    end
    return groups
end

-- Where a group's new special rune appears: the rune you moved, else the corner of an
-- L / T, else the middle of the longest line. Never on top of an existing special.
function G:SpawnCell(g)
    local cand = { self.swapA or 0, self.swapB or 0, g.cross or 0, g.longest.cells[math.ceil(#g.longest.cells / 2)] }
    for _, i in ipairs(g.list) do cand[#cand + 1] = i end
    for k = 1, #cand do
        local i = cand[k]
        if i and g.set[i] and self.cells[i] and not self.cells[i].s then return i end
    end
end

function G:BlastCells(i, kind)
    local r, c = RC(i)
    local out = {}
    if kind == "row" then
        for k = 1, W do out[#out + 1] = Idx(r, k) end
    elseif kind == "col" then
        for k = 1, H do out[#out + 1] = Idx(k, c) end
    else
        for rr = math.max(1, r - 1), math.min(H, r + 1) do
            for cc = math.max(1, c - 1), math.min(W, c + 1) do out[#out + 1] = Idx(rr, cc) end
        end
    end
    return out
end

-- One cascade step: clear every line, set off specials caught in it, forge new specials,
-- score. Cleared pieces move to self.dying (for the fade-out). Returns nil if no lines.
function G:Resolve()
    local groups = self:FindGroups()
    if #groups == 0 then return nil end
    self.chain = (self.chain or 0) + 1
    local clear, spawns, order = {}, {}, {}
    local function mark(i) if not clear[i] then clear[i] = true; order[#order + 1] = i end end
    local made = {}
    for _, g in ipairs(groups) do
        local at = g.kind and self:SpawnCell(g)
        if at then spawns[at] = g.kind; made[#made + 1] = { cell = at, kind = g.kind, color = g.color } end
    end
    for _, g in ipairs(groups) do
        for _, i in ipairs(g.list) do if not spawns[i] then mark(i) end end
    end
    -- specials caught in the clear go off, possibly setting off more
    local blasts = {}
    local q = 1
    while q <= #order do
        local i = order[q]; q = q + 1
        local p = self.cells[i]
        if p and p.s then
            blasts[#blasts + 1] = { cell = i, kind = p.s, color = p.c }
            for _, j in ipairs(self:BlastCells(i, p.s)) do
                if not spawns[j] then mark(j) end
            end
        end
    end
    local n, byColor = 0, {}
    self.dying = self.dying or {}
    for _, i in ipairs(order) do
        local p = self.cells[i]
        if p then
            n = n + 1
            byColor[p.c] = (byColor[p.c] or 0) + 1
            local r, c = RC(i)
            p.dx, p.dy = c - 1, r - 1
            self.dying[#self.dying + 1] = p
            self.cells[i] = nil
        end
    end
    local pts = n * 10 * self.chain
    for _, m in ipairs(made) do
        self.cells[m.cell].s = m.kind
        self.cells[m.cell].forged = true
        pts = pts + SPECIAL_BONUS[m.kind]
    end
    self.swapA, self.swapB = nil, nil
    local g = self.g
    if g then
        g.score = g.score + pts
        for c, k in pairs(byColor) do g.cleared[c] = (g.cleared[c] or 0) + k end
        if self.chain > (g.bestChain or 0) then g.bestChain = self.chain end
    end
    return { cleared = n, points = pts, chain = self.chain, blasts = blasts, made = made, byColor = byColor, groups = #groups }
end

-- Runes fall into the gaps; new ones drop in from above. Sets each moving piece's
-- start position for the fall animation and returns the animation length.
function G:Collapse()
    local longest = 0
    for c = 1, W do
        local write = H
        for r = H, 1, -1 do
            local p = self.cells[Idx(r, c)]
            if p then
                if r ~= write then
                    self.cells[Idx(write, c)], self.cells[Idx(r, c)] = p, nil
                    p.fx, p.fy = c - 1, r - 1
                    p.d = 0.08 + 0.035 * (write - r)
                    longest = math.max(longest, p.d)
                end
                write = write - 1
            end
        end
        local empty = write
        for r = empty, 1, -1 do
            local p = self:NewPiece(self:Rand(self.colors))
            self.cells[Idx(r, c)] = p
            p.fx, p.fy = c - 1, r - 1 - empty
            p.d = 0.08 + 0.035 * empty
            longest = math.max(longest, p.d)
        end
    end
    return longest
end

-- Shuffle the runes already on the board (specials stay special) until there is a legal
-- swap and no ready-made line; recolour from scratch in the (very rare) worst case.
function G:Reshuffle()
    local pieces, from = {}, {}
    for i = 1, N do pieces[i] = self.cells[i]; from[pieces[i]] = i end
    for _ = 1, 200 do
        for i = N, 2, -1 do
            local j = self:Rand(i)
            pieces[i], pieces[j] = pieces[j], pieces[i]
        end
        for i = 1, N do self.cells[i] = pieces[i] end
        if #self:FindGroups() == 0 and self:FindMove() then
            for p, i in pairs(from) do
                local r, c = RC(i)
                p.fx, p.fy, p.d = c - 1, r - 1, SHUFFLE_T
            end
            return true
        end
    end
    self:ResetVisuals()
    self:Generate()
    self:DropIn()
    return false
end

function G:Encode()
    local t = {}
    for i = 1, N do
        local p = self.cells[i]
        t[i] = string.char(48 + p.c) .. (p.s and SPECIAL_CODE[p.s] or ".")
    end
    return table.concat(t)
end

function G:Decode(s, colors)
    if type(s) ~= "string" or #s ~= N * 2 then return nil end
    local cells = {}
    for i = 1, N do
        local c = s:byte(i * 2 - 1) - 48
        local code = s:sub(i * 2, i * 2)
        if c < 1 or c > colors or not (code == "." or CODE_SPECIAL[code]) then return nil end
        cells[i] = self:NewPiece(c, CODE_SPECIAL[code])
    end
    return cells
end

---------------------------------------------------------------------------
-- Game flow
---------------------------------------------------------------------------
function G:Level() return self.g and self.g.mode == "levels" and LEVELS[self.g.level] end

function G:GoalsMet()
    local L, g = self:Level(), self.g
    if not L then return false end
    if g.score < L.target then return false end
    if L.goal and (g.cleared[L.goal.color] or 0) < L.goal.count then return false end
    return true
end

function G:StarsFor(score, level)
    local L = LEVELS[level]
    local n = 0
    for k = 1, 3 do if score >= L.stars[k] then n = k end end
    return n
end

-- Start a game. mode = "levels" | "zen"; seed optional (tests).
function G:NewGame(mode, level, seed)
    local d = DB()
    self:StopAnim()
    self.seed = seed or FreshSeed()
    mode = mode or d.mode
    level = math.max(1, math.min(level or d.level, NUM_LEVELS))
    self.g = { mode = mode, level = mode == "levels" and level or nil, score = 0, cleared = {}, bestChain = 0 }
    if mode == "levels" then
        local L = LEVELS[level]
        self.colors = L.colors
        self.g.moves = L.moves
        d.level = level
    else
        self.colors = 6
    end
    d.mode = mode
    self.over:Hide(); self.picker:Hide()
    self.newBest = false
    self:ResetVisuals()
    self:Generate()
    self:DropIn()
    self:Play("move", 0.5, function() self:Idle() end)
    self:Refresh()
end

-- Every rune falls in from above (new board / recolour).
function G:DropIn()
    for i = 1, N do
        local p = self.cells[i]
        local r, c = RC(i)
        p.fx, p.fy, p.d = c - 1, r - 1 - H, 0.2 + 0.035 * (H - r) + 0.02 * c
    end
end

-- Resume a saved board (or start fresh if the record doesn't fit).
function G:Load(mode)
    local d = DB()
    d.mode = mode
    local rec = d.games[mode]
    if type(rec) == "table" then rec.level = tonumber(rec.level) end -- older saves may hold it as a string
    if type(rec) == "table" and (mode == "zen" or (LEVELS[rec.level or 0] and tonumber(rec.moves))) then
        local colors = mode == "levels" and LEVELS[rec.level].colors or 6
        local cells = self:Decode(rec.board, colors)
        if cells then
            self:StopAnim()
            self:ResetVisuals()
            self.cells, self.colors = cells, colors
            self.seed = math.max(1, math.min(2147483646, math.floor(tonumber(rec.seed) or FreshSeed())))
            local cleared = {}
            if type(rec.cleared) == "table" then for k, v in pairs(rec.cleared) do cleared[tonumber(k) or k] = tonumber(v) or 0 end end
            self.g = { mode = mode, level = mode == "levels" and rec.level or nil, score = tonumber(rec.score) or 0,
                moves = mode == "levels" and math.max(0, tonumber(rec.moves)) or nil, cleared = cleared,
                bestChain = tonumber(rec.bestChain) or 0 }
            if mode == "levels" then d.level = rec.level end
            self.over:Hide(); self.picker:Hide()
            self.newBest = false
            if #self:FindGroups() > 0 or not self:FindMove() then self:Reshuffle() end
            for i = 1, N do self.cells[i].fx = nil end
            self.state = "idle"
            self:Idle()
            return true
        end
    end
    self:NewGame(mode, mode == "levels" and d.level or nil)
    return false
end

function G:Save()
    local g = self.g
    if not g or g.done or not self.cells then return end
    local cleared = {}
    for k, v in pairs(g.cleared) do cleared[k] = v end
    DB().games[g.mode] = { level = g.level, score = g.score, moves = g.moves, cleared = cleared,
        board = self:Encode(), seed = self.seed, bestChain = g.bestChain }
end

function G:Idle()
    self.state = "idle"
    self.idleT = 0
    self:HideHint()
    self:Save()
    self:Refresh()
end

-- Click / drag entry point. Returns true if the swap was legal.
function G:TrySwap(a, b)
    if self.state ~= "idle" or not Adjacent(a, b) then return false end
    self:Select(nil)
    self:HideHint()
    local valid = self:SwapMakesMatch(a, b)
    self:SwapCells(a, b)
    if not valid then
        Sound("IG_MAINMENU_OPTION_CHECKBOX_OFF")
        self:Play("move", SWAP_T, function()
            self:SwapCells(a, b)
            self:Play("move", SWAP_T, function() self:Idle() end)
        end)
        return false
    end
    if self.g.moves then self.g.moves = self.g.moves - 1 end
    self.swapA, self.swapB = b, a -- the rune you dragged lands on b
    self.chain = 0
    self:Play("move", SWAP_T, function() self:Cascade() end)
    return true
end

function G:SwapCells(a, b)
    local pa, pb = self.cells[a], self.cells[b]
    local ra, ca = RC(a)
    local rb, cb = RC(b)
    pa.fx, pa.fy, pa.d = ca - 1, ra - 1, SWAP_T
    pb.fx, pb.fy, pb.d = cb - 1, rb - 1, SWAP_T
    self.cells[a], self.cells[b] = pb, pa
end

function G:Cascade()
    local res = self:Resolve()
    if not res then return self:Settle() end
    self.lastResolve = res
    self:StartBlasts(res)
    if res.chain >= 2 then self:ShowCombo(res.chain) end
    if #res.blasts > 0 or #res.made > 0 then Sound("LOOT_WINDOW_COIN_SOUND") else Sound("IG_MAINMENU_OPTION_CHECKBOX_ON") end
    self:CheckZenBest()
    self:Refresh()
    self:Play("clear", CLEAR_T, function()
        self:ReleaseDying()
        local dur = self:Collapse()
        self:Play("move", math.max(dur, 0.05), function() self:Cascade() end)
    end)
end

function G:CheckZenBest()
    local g, d = self.g, DB()
    if g.mode == "zen" and g.score > d.zenBest then
        if d.zenBest > 0 and not self.newBest then self:Toast("New Zen best!") end
        d.zenBest = g.score
        self.newBest = true
    end
end

-- The board is still: end the level, reshuffle a dead board, or wait for the player.
function G:Settle()
    self.chain = 0
    for i = 1, N do self.cells[i].forged = nil end
    if self:CheckEnd() then return end
    if not self:FindMove() then
        self:Reshuffle()
        self:Toast("No moves left: the runes reshuffle.")
        self:Play("move", SHUFFLE_T, function() self:Idle() end)
        return
    end
    self:Idle()
end

function G:CheckEnd()
    local g, L = self.g, self:Level()
    if not L or g.done then return false end
    if self:GoalsMet() then
        g.bonus = g.moves * L.bonus
        g.score = g.score + g.bonus
        self:EndLevel(true)
        return true
    elseif g.moves <= 0 then
        self:EndLevel(false)
        return true
    end
    return false
end

function G:EndLevel(won)
    local g, d = self.g, DB()
    g.done, g.won = true, won
    self.state = "over"
    self:HideHint()
    d.games.levels = nil
    local lvl = g.level
    g.prevBest = d.best[lvl]
    if won then
        g.stars = self:StarsFor(g.score, lvl)
        d.stars[lvl] = math.max(tonumber(d.stars[lvl]) or 0, g.stars)
        d.best[lvl] = math.max(tonumber(d.best[lvl]) or 0, g.score)
        d.unlocked = math.max(d.unlocked, math.min(NUM_LEVELS, lvl + 1))
        d.level = math.min(NUM_LEVELS, lvl + 1)
        d.cleared = (d.cleared or 0) + 1
        Sound("IG_QUEST_LIST_COMPLETE")
    else
        g.stars = 0
        Sound("IG_QUEST_LOG_ABANDON_QUEST")
    end
    self:Refresh()
    self:ShowOver()
end

---------------------------------------------------------------------------
-- Animation: one phase at a time, driven by OnUpdate while the board is visible.
---------------------------------------------------------------------------
function G:Play(kind, dur, done)
    self.state = "busy"
    self.anim = { kind = kind, t = 0, dur = dur, done = done }
    self:Render()
end

function G:Step(dt)
    local a = self.anim
    if a then
        a.t = a.t + dt
        if a.t >= a.dur then
            self.anim = nil
            if a.kind == "move" then for i = 1, N do local p = self.cells[i]; if p then p.fx = nil end end end
            a.done()
        end
        self:Render()
    elseif self.state == "idle" then
        self.idleT = (self.idleT or 0) + dt
        if self.idleT >= HINT_DELAY and not self.hintA then self:ShowHint() end
        if self.hintA then
            local k = 0.45 + 0.4 * math.sin(self.idleT * 5)
            self.hintTex[1]:SetAlpha(k); self.hintTex[2]:SetAlpha(k)
        end
    end
    if self.comboT then
        self.comboT = self.comboT + dt
        if self.comboT >= 1.1 then self.combo:Hide(); self.comboT = nil
        else self.combo:SetAlpha(math.min(1, (1.1 - self.comboT) * 3)) end
    end
end

-- Run every queued phase to the end at once (mode switches, tests).
function G:Finish()
    local guard = 0
    while self.anim and guard < 10000 do self:Step(10); guard = guard + 1 end
end

function G:StopAnim()
    self.anim = nil
    self.dying = {}
    if self.fxUsed then for _, t in ipairs(self.fxPool) do t:Hide() end; self.fxUsed = 0 end
end

function G:Advance(elapsed)
    if not self.grid:IsVisible() then return end -- hidden: everything freezes
    if elapsed > MAX_FRAME then elapsed = MAX_FRAME end
    if elapsed < 0 then elapsed = 0 end
    self:Step(elapsed)
    self:DragCheck()
end

---------------------------------------------------------------------------
-- Drawing (pooled textures; nothing is created per frame)
---------------------------------------------------------------------------
function G:Visual(p)
    local v = p.v
    if v then return v end
    v = table.remove(self.free)
    if not v then
        local rune = self.grid:CreateTexture(nil, "ARTWORK", nil, 1)
        rune:SetTexture(SHEET)
        local over = self.grid:CreateTexture(nil, "ARTWORK", nil, 2)
        over:SetTexture(SHEET)
        v = { rune = rune, over = over }
        self.visuals[#self.visuals + 1] = v
    end
    v.c, v.s = nil, false
    p.v = v
    return v
end

function G:ReleaseVisual(p)
    local v = p.v
    if not v then return end
    v.rune:Hide(); v.over:Hide()
    p.v = nil
    self.free[#self.free + 1] = v
end

function G:ResetVisuals()
    if self.cells then for i = 1, N do local p = self.cells[i]; if p then p.v = nil end end end
    if self.dying then for _, p in ipairs(self.dying) do p.v = nil end end
    self.dying = {}
    self.free = {}
    for _, v in ipairs(self.visuals) do v.rune:Hide(); v.over:Hide(); self.free[#self.free + 1] = v end
end

function G:ReleaseDying()
    for _, p in ipairs(self.dying) do self:ReleaseVisual(p) end
    self.dying = {}
    for k = 1, (self.fxUsed or 0) do self.fxPool[k]:Hide() end
    self.fxUsed = 0
end

function G:Draw(p, x, y, scale, alpha)
    local v = self:Visual(p)
    if v.c ~= p.c then SetCell(v.rune, 0, p.c - 1); v.c = p.c end
    if v.s ~= (p.s or false) then
        v.s = p.s or false
        if p.s then SetCell(v.over, 1, FX[p.s]); v.over:Show() else v.over:Hide() end
    end
    local cx, cy, size = (x + 0.5) * CELL, -(y + 0.5) * CELL, TILE * scale
    v.rune:SetPoint("CENTER", self.grid, "TOPLEFT", cx, cy)
    v.rune:SetSize(size, size)
    v.rune:SetAlpha(alpha)
    v.rune:Show()
    if p.s then
        v.over:SetPoint("CENTER", self.grid, "TOPLEFT", cx, cy)
        v.over:SetSize(size * 0.86, size * 0.86)
        v.over:SetAlpha(alpha * (p.forged and 1 or 0.85))
    end
end

local function SmoothStep(k) return k * k * (3 - 2 * k) end

function G:Render()
    if not self.cells then return end
    local a = self.anim
    local t = a and a.t or 0
    for i = 1, N do
        local p = self.cells[i]
        if p then
            local r, c = RC(i)
            local x, y = c - 1, r - 1
            if p.fx and a and a.kind == "move" then
                local k = math.min(1, t / (p.d or SWAP_T))
                k = (p.d == SWAP_T or p.d == SHUFFLE_T) and SmoothStep(k) or k * k
                x, y = p.fx + (x - p.fx) * k, p.fy + (y - p.fy) * k
            end
            self:Draw(p, x, y, 1, 1)
        end
    end
    local k = (a and a.kind == "clear") and math.min(1, t / a.dur) or 0
    for _, p in ipairs(self.dying) do self:Draw(p, p.dx, p.dy, 1 + 0.4 * k, 1 - k) end
    for n = 1, (self.fxUsed or 0) do
        local f = self.fxPool[n]
        f:SetAlpha((1 - k) * 0.9)
        if f.grow then f:SetSize(f.grow * (0.6 + 0.6 * k), f.grow * (0.6 + 0.6 * k)) end
    end
    if self.selTex then self:PlaceSelection() end
end

function G:FxTex()
    self.fxUsed = (self.fxUsed or 0) + 1
    local t = self.fxPool[self.fxUsed]
    if not t then
        t = self.grid:CreateTexture(nil, "OVERLAY", nil, 3)
        t:SetTexture(SHEET)
        t:SetBlendMode("ADD")
        self.fxPool[self.fxUsed] = t
    end
    t:ClearAllPoints()
    t.grow = nil
    t:Show()
    return t
end

-- Leyline beams across their row / column, Nova shockwaves, sparkles where specials form.
function G:StartBlasts(res)
    for _, b in ipairs(res.blasts) do
        local r, c = RC(b.cell)
        local t = self:FxTex()
        local rr, gg, bb = IFE.Hex(RUNES[b.color].hex)
        t:SetVertexColor(rr, gg, bb)
        if b.kind == "row" then
            SetCell(t, 1, FX.beam)
            t:SetPoint("TOPLEFT", self.grid, "TOPLEFT", 0, -(r - 1) * CELL)
            t:SetSize(GRID, CELL)
        elseif b.kind == "col" then
            t:SetTexCoord(6 / 8, 0.5, 7 / 8, 0.5, 6 / 8, 1, 7 / 8, 1) -- the beam turned on its side
            t:SetPoint("TOPLEFT", self.grid, "TOPLEFT", (c - 1) * CELL, 0)
            t:SetSize(CELL, GRID)
        else
            SetCell(t, 1, FX.shock)
            t:SetPoint("CENTER", self.grid, "TOPLEFT", (c - 0.5) * CELL, -(r - 0.5) * CELL)
            t.grow = CELL * 3
        end
    end
    for _, m in ipairs(res.made) do
        local r, c = RC(m.cell)
        local t = self:FxTex()
        SetCell(t, 1, FX.sparkle)
        t:SetVertexColor(1, 1, 1)
        t:SetPoint("CENTER", self.grid, "TOPLEFT", (c - 0.5) * CELL, -(r - 0.5) * CELL)
        t.grow = CELL * 1.6
    end
end

function G:ShowCombo(chain)
    self.combo:SetText("Cascade x" .. chain .. "!")
    self.combo:SetAlpha(1)
    self.combo:Show()
    self.comboT = 0
end

function G:Toast(msg) self.toast:Show_(msg, 2.2) end

function G:Select(i)
    self.sel = i
    self:PlaceSelection()
end

function G:PlaceSelection()
    if self.sel then
        local r, c = RC(self.sel)
        self.selTex:SetPoint("CENTER", self.grid, "TOPLEFT", (c - 0.5) * CELL, -(r - 0.5) * CELL)
        self.selTex:Show()
    else
        self.selTex:Hide()
    end
end

function G:ShowHint()
    local a, b = self:FindMove()
    if not a then return end
    self.hintA, self.hintB = a, b
    for k, i in ipairs({ a, b }) do
        local r, c = RC(i)
        local t = self.hintTex[k]
        t:SetPoint("CENTER", self.grid, "TOPLEFT", (c - 0.5) * CELL, -(r - 0.5) * CELL)
        t:Show()
    end
end

function G:HideHint()
    self.hintA, self.hintB = nil, nil
    self.idleT = 0
    if self.hintTex then self.hintTex[1]:Hide(); self.hintTex[2]:Hide() end
end

---------------------------------------------------------------------------
-- Input: click one rune then a neighbour, or drag a rune onto a neighbour.
---------------------------------------------------------------------------
function G:CellAtCursor()
    local x, y = GetCursorPosition()
    local s = self.grid:GetEffectiveScale() or 1
    local left, bottom = self.grid:GetLeft(), self.grid:GetBottom()
    if not left or not bottom then return nil end
    x, y = x / s - left, GRID - (y / s - bottom)
    local c, r = math.floor(x / CELL) + 1, math.floor(y / CELL) + 1
    if c < 1 or c > W or r < 1 or r > H then return nil end
    return Idx(r, c), x, y
end

function G:Click(i)
    if self.state ~= "idle" or not i then return end
    self:HideHint()
    if not self.sel then self:Select(i)
    elseif self.sel == i then self:Select(nil)
    elseif Adjacent(self.sel, i) then self:TrySwap(self.sel, i)
    else self:Select(i) end
end

function G:MouseDown()
    local i, x, y = self:CellAtCursor()
    if not i then return end
    self.press = { cell = i, x = x, y = y }
end

-- While the button is held: a drag of half a cell picks the neighbour in that direction.
function G:DragCheck()
    local p = self.press
    if not p or p.used or not IsMouseButtonDown("LeftButton") then return end
    local _, x, y = self:CellAtCursor()
    if not x then return end
    local dx, dy = x - p.x, y - p.y
    if math.max(math.abs(dx), math.abs(dy)) < CELL * 0.45 then return end
    local r, c = RC(p.cell)
    if math.abs(dx) > math.abs(dy) then c = c + (dx > 0 and 1 or -1) else r = r + (dy > 0 and 1 or -1) end
    p.used = true
    if c >= 1 and c <= W and r >= 1 and r <= H and self.state == "idle" then self:TrySwap(p.cell, Idx(r, c)) end
end

function G:MouseUp()
    local p = self.press
    self.press = nil
    if not p or p.used then return end
    local i = self:CellAtCursor()
    if i == p.cell then self:Click(i)
    elseif i and Adjacent(i, p.cell) then self:TrySwap(p.cell, i) end
end

---------------------------------------------------------------------------
-- Construction
---------------------------------------------------------------------------
function G:Build()
    local f = self.frame
    self.visuals, self.free, self.dying, self.fxPool = {}, {}, {}, {}

    -- top bar: mode tabs | title | sound
    self.modeBtns = {}
    for n, m in ipairs({ { "levels", "Levels" }, { "zen", "Zen" } }) do
        local b = IFE.Button(f, 74, 22, m[2], { size = 12 }, function() self:SetMode(m[1]) end)
        b:SetPoint("TOPLEFT", (n - 1) * 78, -3)
        self.modeBtns[m[1]] = b
    end
    IFE.Tooltip(self.modeBtns.levels, "Levels", "64 levels. Reach the target score (and any rune goal) before you run out of moves. Earn up to three stars.")
    IFE.Tooltip(self.modeBtns.zen, "Zen", "No move limit and no goals. Just match runes and chase your best score.")
    self.title = IFE.Label(f, "GameFontNormalLarge", "heading")
    self.title:SetPoint("TOP", 0, -6)
    self.soundBtn = IFE.Check(f, "Sound", function() return DB().sound end, function()
        DB().sound = not DB().sound
        if DB().sound then Sound("IG_MAINMENU_OPTION_CHECKBOX_ON") end
    end, true)
    self.soundBtn:SetPoint("TOPRIGHT", -2, -1)
    local sep = IFE.Divider(f, "BORDER")
    sep:SetPoint("TOPLEFT", 0, -30); sep:SetPoint("TOPRIGHT", 0, -30)

    -- board: Classic edge, dark wells, clipped rune layer
    local board = CreateFrame("Frame", nil, f)
    board:SetSize(BOARDW, BOARDW)
    board:SetPoint("TOPLEFT", 0, -38)
    IFE.Edge(board, T.edge, 16)
    local back = IFE.Rect(board, "BACKGROUND", "#120d09", 0.92)
    back:SetPoint("TOPLEFT", 5, -5); back:SetPoint("BOTTOMRIGHT", -5, 5)
    self.board = board
    local grid = CreateFrame("Frame", nil, board)
    grid:SetSize(GRID, GRID)
    grid:SetPoint("CENTER")
    grid:SetClipsChildren(true)
    grid:EnableMouse(true)
    self.grid = grid
    for i = 1, N do
        local r, c = RC(i)
        local slot = grid:CreateTexture(nil, "BACKGROUND", nil, 1)
        slot:SetTexture(SHEET)
        SetCell(slot, 0, 6)
        slot:SetSize(CELL, CELL)
        slot:SetPoint("TOPLEFT", (c - 1) * CELL, -(r - 1) * CELL)
        local k = (r + c) % 2 == 0 and 1 or 0.82
        slot:SetVertexColor(k, k * 0.95, k * 0.9)
    end
    self.selTex = grid:CreateTexture(nil, "OVERLAY", nil, 1)
    self.selTex:SetTexture(SHEET); SetCell(self.selTex, 0, 7)
    self.selTex:SetSize(CELL, CELL); self.selTex:Hide()
    self.hintTex = {}
    for k = 1, 2 do
        local t = grid:CreateTexture(nil, "ARTWORK", nil, 0)
        t:SetTexture(SHEET); SetCell(t, 1, FX.hint)
        t:SetBlendMode("ADD"); t:SetSize(CELL * 1.15, CELL * 1.15); t:Hide()
        self.hintTex[k] = t
    end
    grid:SetScript("OnMouseDown", function(_, button) if button == "LeftButton" then self:MouseDown() end end)
    grid:SetScript("OnMouseUp", function(_, button) if button == "LeftButton" then self:MouseUp() end end)
    grid:SetScript("OnUpdate", function(_, e) self:Advance(e) end)

    local hud = CreateFrame("Frame", nil, board)
    hud:SetAllPoints(grid)
    hud:SetFrameLevel(grid:GetFrameLevel() + 5)
    self.combo = IFE.Text(hud, 30, "#ffd100", IFE.FONT, "THICKOUTLINE")
    self.combo:SetPoint("CENTER", 0, 40)
    self.combo:Hide()

    self.info = IFE.Label(f, "GameFontHighlightSmall", "muted")
    self.info:SetPoint("TOP", board, "BOTTOM", 0, -12)
    self.info:SetText("Swap two neighbouring runes (click both, or drag) to line up three or more.")

    self:BuildSide()
    self.toast = IFE.Toast(f)
    self.toast:SetPoint("TOP", board, "TOP", 0, -10)
    self:BuildOver()
    self:BuildPicker()
end

function G:BuildSide()
    local f = self.frame
    local side = CreateFrame("Frame", nil, f)
    side:SetPoint("TOPLEFT", self.board, "TOPRIGHT", 10, 0)
    side:SetSize(676 - BOARDW - 10, BOARDW)
    IFE.Skin(side, "panel")
    self.side = side
    local SW = 676 - BOARDW - 10

    local sl = IFE.Label(side, "GameFontNormal", "heading")
    sl:SetPoint("TOP", 0, -16); sl:SetText("Score")
    self.scoreText = IFE.Label(side, "GameFontHighlightHuge")
    self.scoreText:SetPoint("TOP", 0, -34)

    -- progress toward three stars (levels only)
    local bar = CreateFrame("Frame", nil, side)
    bar:SetSize(SW - 40, 12)
    bar:SetPoint("TOP", 0, -66)
    local bbg = IFE.Rect(bar, "BACKGROUND", "#000000", 0.6)
    bbg:SetAllPoints()
    self.barFill = IFE.Bar(bar, "#e0a030")
    self.barFill:SetPoint("TOPLEFT"); self.barFill:SetPoint("BOTTOMLEFT")
    self.barStars = {}
    for k = 1, 3 do
        local s = bar:CreateTexture(nil, "OVERLAY")
        s:SetTexture(SHEET); SetCell(s, 1, FX.star)
        s:SetSize(18, 18)
        self.barStars[k] = s
    end
    self.bar = bar

    local d1 = IFE.Divider(side)
    d1:SetPoint("TOPLEFT", 14, -92); d1:SetPoint("TOPRIGHT", -14, -92)
    self.movesLabel = IFE.Label(side, "GameFontNormal", "heading")
    self.movesLabel:SetPoint("TOP", 0, -102)
    self.movesText = IFE.Label(side, "GameFontHighlightHuge")
    self.movesText:SetPoint("TOP", 0, -120)

    local d2 = IFE.Divider(side)
    d2:SetPoint("TOPLEFT", 14, -156); d2:SetPoint("TOPRIGHT", -14, -156)
    self.goalTitle = IFE.Label(side, "GameFontNormal", "heading")
    self.goalTitle:SetPoint("TOP", 0, -166)
    self.goalLine1 = IFE.Label(side, "GameFontHighlightSmall")
    self.goalLine1:SetPoint("TOP", 0, -186)
    self.goalLine1:SetWidth(SW - 24)
    self.goalIcon = side:CreateTexture(nil, "ARTWORK")
    self.goalIcon:SetTexture(SHEET)
    self.goalIcon:SetSize(26, 26)
    self.goalIcon:SetPoint("TOPLEFT", 18, -204)
    self.goalLine2 = IFE.Label(side, "GameFontHighlightSmall")
    self.goalLine2:SetPoint("LEFT", self.goalIcon, "RIGHT", 6, 0)
    self.goalLine2:SetJustifyH("LEFT")

    -- legend: what the special runes do
    local d3 = IFE.Divider(side)
    d3:SetPoint("TOPLEFT", 14, -244); d3:SetPoint("TOPRIGHT", -14, -244)
    local function legend(y, fx, color, title, body)
        local rune = side:CreateTexture(nil, "ARTWORK", nil, 1)
        rune:SetTexture(SHEET); SetCell(rune, 0, color - 1)
        rune:SetSize(30, 30); rune:SetPoint("TOPLEFT", 14, y)
        local o = side:CreateTexture(nil, "ARTWORK", nil, 2)
        o:SetTexture(SHEET); SetCell(o, 1, fx)
        o:SetSize(26, 26); o:SetPoint("CENTER", rune, "CENTER")
        local t = IFE.Label(side, "GameFontNormalSmall", "heading")
        t:SetPoint("TOPLEFT", rune, "TOPRIGHT", 6, 0)
        t:SetText(title)
        local b = IFE.Label(side, "GameFontHighlightSmall", "muted")
        b:SetPoint("TOPLEFT", t, "BOTTOMLEFT", 0, -2)
        b:SetWidth(SW - 64); b:SetJustifyH("LEFT")
        b:SetText(body)
    end
    legend(-254, FX.row, 2, "Leyline Rune", "Match 4. Clears its whole row or column.")
    legend(-306, FX.nova, 5, "Nova Rune", "Match 5, or an L or T. Blasts the 3x3 around it.")

    local d4 = IFE.Divider(side)
    d4:SetPoint("TOPLEFT", 14, -360); d4:SetPoint("TOPRIGHT", -14, -360)
    local BW = SW - 40
    self.btnA = IFE.Button(side, BW, 24, "", { size = 12 }, function() self:ButtonA() end)
    self.btnA:SetPoint("TOP", 0, -372)
    self.btnB = IFE.Button(side, BW, 24, "", { size = 12 }, function() self:ButtonB() end)
    self.btnB:SetPoint("TOP", 0, -402)
    self.bestText = IFE.Label(side, "GameFontHighlightSmall", "muted")
    self.bestText:SetPoint("BOTTOM", 0, 14)
end

-- Level complete / out of moves.
function G:BuildOver()
    local p = CreateFrame("Frame", nil, self.frame)
    p:SetSize(310, 262)
    p:SetPoint("CENTER", self.board, "CENTER", 0, 0)
    p:SetFrameLevel(self.board:GetFrameLevel() + 30)
    p:EnableMouse(true)
    IFE.Skin(p, "window")
    p.title = IFE.Label(p, "GameFontNormalHuge", "heading")
    p.title:SetPoint("TOP", 0, -20)
    local rule = IFE.Divider(p)
    rule:SetPoint("TOPLEFT", 28, -50); rule:SetPoint("TOPRIGHT", -28, -50)
    p.stars = {}
    for k = 1, 3 do
        local s = p:CreateTexture(nil, "ARTWORK")
        s:SetTexture(SHEET); SetCell(s, 1, FX.star)
        local big = k == 2 and 56 or 44
        s:SetSize(big, big)
        s:SetPoint("TOP", (k - 2) * 58, k == 2 and -56 or -66)
        p.stars[k] = s
    end
    p.line1 = IFE.Label(p, "GameFontHighlightLarge")
    p.line1:SetPoint("TOP", 0, -124)
    p.line2 = IFE.Label(p, "GameFontHighlightSmall", "muted")
    p.line2:SetPoint("TOP", 0, -148)
    p.line2:SetWidth(270)
    p.line3 = IFE.Label(p, "GameFontNormalSmall", "#ff8000")
    p.line3:SetPoint("TOP", 0, -168)
    p.a = IFE.Button(p, 124, 26, "", { size = 13 }, function() self:OverA() end)
    p.a:SetPoint("BOTTOMLEFT", 24, 26)
    p.b = IFE.Button(p, 124, 26, "", { size = 13 }, function() self:OverB() end)
    p.b:SetPoint("BOTTOMRIGHT", -24, 26)
    p:Hide()
    self.over = p
end

-- Level select: an 8x8 grid of the 64 levels with their stars.
function G:BuildPicker()
    local p = CreateFrame("Frame", nil, self.frame)
    p:SetSize(BOARDW, BOARDW)
    p:SetPoint("CENTER", self.board, "CENTER")
    p:SetFrameLevel(self.board:GetFrameLevel() + 40)
    p:EnableMouse(true)
    IFE.Skin(p, "window")
    local title = IFE.Label(p, "GameFontNormalLarge", "heading")
    title:SetPoint("TOPLEFT", 20, -16)
    title:SetText("Choose a Level")
    p.total = IFE.Label(p, "GameFontHighlightSmall", "muted")
    p.total:SetPoint("LEFT", title, "RIGHT", 12, -1)
    p.close = IFE.Button(p, 70, 22, "Back", { size = 12 }, function() p:Hide() end)
    p.close:SetPoint("TOPRIGHT", -14, -12)
    local rule = IFE.Divider(p)
    rule:SetPoint("TOPLEFT", 16, -42); rule:SetPoint("TOPRIGHT", -16, -42)
    p.btns = {}
    local BW, BH, GX, GY = 50, 44, 3, 3
    local x0 = (BOARDW - (8 * BW + 7 * GX)) / 2
    for i = 1, NUM_LEVELS do
        local b = IFE.Button(p, BW, BH, tostring(i), { kind = "key", bg = "#3a2e22", fg = "#ffffff", size = 14 }, function()
            p:Hide()
            self:NewGame("levels", i)
        end)
        b:SetPoint("TOPLEFT", x0 + ((i - 1) % 8) * (BW + GX), -52 - math.floor((i - 1) / 8) * (BH + GY))
        b.text:ClearAllPoints(); b.text:SetPoint("TOP", 0, -8)
        b.stars = {}
        for k = 1, 3 do
            local s = b:CreateTexture(nil, "OVERLAY")
            s:SetTexture(SHEET); SetCell(s, 1, FX.star)
            s:SetSize(12, 12)
            s:SetPoint("BOTTOM", (k - 2) * 12, 6)
            b.stars[k] = s
        end
        p.btns[i] = b
    end
    p:Hide()
    self.picker = p
end

function G:ShowPicker()
    local d, p = DB(), self.picker
    p.total:SetText("Stars: " .. TotalStars() .. " / " .. NUM_LEVELS * 3)
    for i, b in ipairs(p.btns) do
        local open = i <= d.unlocked
        b:SetEnabled(open)
        local s = tonumber(d.stars[i]) or 0
        for k = 1, 3 do
            local st = b.stars[k]
            st:SetShown(open)
            if k <= s then st:SetVertexColor(1, 0.82, 0.1) else st:SetVertexColor(0.3, 0.3, 0.3) end
        end
        if self.g and self.g.mode == "levels" and self.g.level == i then b:LockHighlight() else b:UnlockHighlight() end
    end
    p:Show()
end

function G:ShowOver()
    local p, g, d = self.over, self.g, DB()
    local L = LEVELS[g.level]
    for k = 1, 3 do
        if k <= g.stars then p.stars[k]:SetVertexColor(1, 0.82, 0.1) else p.stars[k]:SetVertexColor(0.28, 0.28, 0.28) end
    end
    if g.won then
        p.title:SetText(g.level == NUM_LEVELS and "Runemaster!" or "Level " .. g.level .. " Complete!")
        p.line1:SetText("Score " .. Comma(g.score))
        p.line2:SetText(g.bonus and g.bonus > 0 and (g.moves .. " moves to spare: +" .. Comma(g.bonus) .. " bonus") or "Made it on the last move!")
        p.line3:SetText((not g.prevBest or g.score > g.prevBest) and g.prevBest and "New best for this level!" or "")
        if g.level < NUM_LEVELS then
            p.a:SetLabel("Next Level"); p.b:SetLabel("Replay")
        else
            p.a:SetLabel("Choose Level"); p.b:SetLabel("Replay")
        end
    else
        p.title:SetText("Out of Moves")
        p.line1:SetText("Score " .. Comma(g.score) .. " / " .. Comma(L.target))
        local miss = {}
        if g.score < L.target then miss[#miss + 1] = Comma(L.target - g.score) .. " points short" end
        if L.goal and (g.cleared[L.goal.color] or 0) < L.goal.count then
            miss[#miss + 1] = (L.goal.count - (g.cleared[L.goal.color] or 0)) .. " " .. RUNES[L.goal.color].name .. " runes to go"
        end
        p.line2:SetText(table.concat(miss, ", "))
        p.line3:SetText("")
        p.a:SetLabel("Try Again"); p.b:SetLabel("Choose Level")
    end
    p:Show()
end

function G:OverA()
    local g = self.g
    if g.won then
        if g.level < NUM_LEVELS then self:NewGame("levels", g.level + 1) else self.over:Hide(); self:ShowPicker() end
    else
        self:NewGame("levels", g.level)
    end
end

function G:OverB()
    local g = self.g
    if g.won then self:NewGame("levels", g.level) else self.over:Hide(); self:ShowPicker() end
end

function G:ButtonA()
    if self.g.mode == "levels" then self:ShowPicker() else self:Finish(); self:NewGame("zen") end
end

function G:ButtonB()
    if self.g.mode == "levels" then self:Finish(); self:NewGame("levels", self.g.level) end
end

function G:SetMode(mode)
    self:Finish()
    if self.g and self.g.mode == mode and not self.g.done then return end
    self.picker:Hide()
    self:Load(mode)
end

function G:Refresh()
    local g, d = self.g, DB()
    if not g then return end
    local L = self:Level()
    for m, b in pairs(self.modeBtns) do
        if m == g.mode then b:LockHighlight(); b:SetStyleColors(nil, "#ffffff")
        else b:UnlockHighlight(); b.fg = T.heading; b.text:SetTextColor(T.heading[1], T.heading[2], T.heading[3]) end
    end
    self.scoreText:SetText(Comma(g.score))
    if L then
        self.title:SetText("Level " .. g.level)
        self.bar:Show()
        local top = L.stars[3]
        local bw = self.bar:GetWidth()
        self.barFill:SetWidth(math.max(1, bw * math.min(1, g.score / top)))
        for k = 1, 3 do
            local s = self.barStars[k]
            s:SetPoint("CENTER", self.bar, "LEFT", bw * L.stars[k] / top - (k == 3 and 6 or 0), 0)
            if g.score >= L.stars[k] then s:SetVertexColor(1, 0.82, 0.1) else s:SetVertexColor(0.35, 0.35, 0.35) end
        end
        self.movesLabel:SetText("Moves Left")
        self.movesText:SetText(tostring(g.moves))
        self.goalTitle:SetText("Goal")
        self.goalLine1:SetText("Reach " .. Comma(L.target) .. " points")
        if L.goal then
            local have = math.min(L.goal.count, g.cleared[L.goal.color] or 0)
            SetCell(self.goalIcon, 0, L.goal.color - 1)
            self.goalIcon:Show()
            self.goalLine2:SetText(string.format("%s runes  %d / %d", RUNES[L.goal.color].name, have, L.goal.count))
            if have >= L.goal.count then self.goalLine2:SetTextColor(0.4, 1, 0.4) else self.goalLine2:SetTextColor(1, 1, 1) end
        else
            self.goalIcon:Hide()
            self.goalLine2:SetText("")
        end
        self.btnA:SetLabel("Choose Level"); self.btnB:SetLabel("Restart Level"); self.btnB:Show()
        local best = tonumber(d.best[g.level])
        self.bestText:SetText(best and ("Level best: " .. Comma(best)) or ("Stars earned: " .. TotalStars()))
    else
        self.title:SetText("Zen")
        self.bar:Hide()
        self.movesLabel:SetText("Best")
        self.movesText:SetText(Comma(d.zenBest))
        self.goalTitle:SetText("No Limits")
        self.goalLine1:SetText("No move limit. Match runes at your own pace.")
        self.goalIcon:Hide()
        self.goalLine2:SetText(g.bestChain > 1 and ("Longest cascade: x" .. g.bestChain) or "")
        self.goalLine2:SetTextColor(1, 1, 1)
        self.btnA:SetLabel("New Board"); self.btnB:Hide()
        self.bestText:SetText("Stars earned in Levels: " .. TotalStars())
    end
end

function G:OnShow()
    if not self.g then self:Load(DB().mode) end
    self:Refresh()
    self:Render()
end

function G:OnHide()
    self.press = nil
    self:HideHint()
end

---------------------------------------------------------------------------
IFE:RegisterGame({
    key = "runematch",
    title = "Rune Match",
    accent = "#b77bff",
    description = "Swap glowing runes to line up three or more. Forge Leyline and Nova runes across 64 levels, or relax in Zen.",
    create = function(f)
        local self = setmetatable({ frame = f }, G)
        self:Build()
        f:HookScript("OnHide", function() self:OnHide() end)
        return self
    end,
    status = function()
        local d = DB()
        local s = "Level " .. d.level .. "  -  " .. TotalStars() .. " stars"
        if d.zenBest > 0 then s = s .. "  -  Zen best " .. Comma(d.zenBest) end
        return s
    end,
    drawIcon = function(icon)
        local bg = icon:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetColorTexture(0.07, 0.05, 0.04, 1)
        local layout = { { 1, -20, 20 }, { 2, 20, 20 }, { 5, -20, -20 }, { 4, 20, -20 } }
        for _, l in ipairs(layout) do
            local t = icon:CreateTexture(nil, "ARTWORK")
            t:SetTexture(SHEET); SetCell(t, 0, l[1] - 1)
            t:SetSize(40, 40)
            t:SetPoint("CENTER", l[2], l[3])
        end
        local o = icon:CreateTexture(nil, "OVERLAY")
        o:SetTexture(SHEET); SetCell(o, 1, FX.nova)
        o:SetSize(34, 34)
        o:SetPoint("CENTER", 20, -20)
    end,
})
