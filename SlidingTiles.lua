-- Sliding Tiles: slide the whole 4x4 board; two equal pieces of loot that collide merge
-- into one of the next value, and the item quality rises with it (Poor grey up through
-- Common, Uncommon, Rare, Epic and Legendary to an Artifact at 2048, and beyond).
-- Every move that changes the board drops a new item (90% a 2, 10% a 4) into an empty cell.
-- The board, score, undo and random-number state live in IFE.db.slidetiles (survive /reload).
local _, IFE = ...
local T = IFE.THEME

local SIZE = 4
local N = SIZE * SIZE
local CELL, TILE = 108, 98
local GRID = CELL * SIZE
local BOARDW = GRID + 20
local SIDEW = 676 - BOARDW - 10

local SLIDE_T, POP_T = 0.1, 0.12
local MAX_FRAME = 0.1
local UNDOS = 2           -- per game, one step back at a time
local GOAL = 2048         -- the "you made it" tile
local SWIPE = 28          -- pixels of drag before a swipe counts

local GLOW = "Interface\\Buttons\\UI-ActionButton-Border" -- Blizzard's item-quality glow ring
local MOVE_KEYS = { UP = "up", W = "up", DOWN = "down", S = "down", LEFT = "left", A = "left", RIGHT = "right", D = "right" }

---------------------------------------------------------------------------
-- Quality tiers. Early tiers cover two values (the second one is tinted deeper),
-- Epic and up one value each. text = a lighter shade that stays readable on dark wood.
---------------------------------------------------------------------------
local TIERS = {
    { name = "Poor", hex = "#9d9d9d", text = "#d0d0d0", min = 2 },
    { name = "Common", hex = "#ffffff", text = "#ffffff", min = 8 },
    { name = "Uncommon", hex = "#1eff00", text = "#7dff6a", min = 32 },
    { name = "Rare", hex = "#0070dd", text = "#62b4ff", min = 128 },
    { name = "Epic", hex = "#a335ee", text = "#d39cff", min = 512 },
    { name = "Legendary", hex = "#ff8000", text = "#ffaa55", min = 1024 },
    { name = "Artifact", hex = "#e6cc80", text = "#f7e6b0", min = 2048 },
    { name = "Heirloom", hex = "#00ccff", text = "#8be9ff", min = 4096 },
    { name = "Titanforged", hex = "#ff4f8b", text = "#ff9cbd", min = 8192 },
}

local function TierOf(v)
    local tier, idx = TIERS[1], 1
    for k, t in ipairs(TIERS) do if v >= t.min then tier, idx = t, k end end
    return tier, idx
end

local function Comma(n)
    local s = tostring(math.floor(n or 0))
    local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (out:gsub("^,", ""))
end

local function Colored(v)
    local t = TierOf(v)
    return "|cff" .. t.text:gsub("#", "") .. v .. " " .. t.name .. "|r"
end

local function Idx(r, c) return (r - 1) * SIZE + c end
local function RC(i) return math.floor((i - 1) / SIZE) + 1, (i - 1) % SIZE + 1 end

-- Cell indices of one line, ordered from the side the tiles travel toward.
local LINES = { left = {}, right = {}, up = {}, down = {} }
for k = 1, SIZE do
    local l, r, u, d = {}, {}, {}, {}
    for j = 1, SIZE do
        l[j] = Idx(k, j); r[j] = Idx(k, SIZE + 1 - j)
        u[j] = Idx(j, k); d[j] = Idx(SIZE + 1 - j, k)
    end
    LINES.left[k], LINES.right[k], LINES.up[k], LINES.down[k] = l, r, u, d
end

local function DB()
    local d = IFE.db.slidetiles
    d.best = tonumber(d.best) or 0
    d.bestTile = tonumber(d.bestTile) or 0
    d.played = tonumber(d.played) or 0
    d.wins = tonumber(d.wins) or 0
    return d
end

local function Sound(name)
    local id = SOUNDKIT and SOUNDKIT[name]
    if id and PlaySound then pcall(PlaySound, id, "SFX") end
end

local G = {}
G.__index = G
G.TIERS, G.TierOf, G.UNDOS, G.GOAL = TIERS, TierOf, UNDOS, GOAL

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

local function CleanSeed(s)
    s = math.floor(tonumber(s) or 0)
    if s < 1 or s > 2147483646 then return nil end
    return s
end

---------------------------------------------------------------------------
-- Board logic (no drawing in here). cells[i] = { v = value, id } or nil.
---------------------------------------------------------------------------
-- Slide one line of values toward index 1 (pure; used by the board and the tests).
-- Each tile merges at most once; the pair nearest the wall merges first.
function G.SlideLine(vals)
    local out, gained, merged = {}, 0, false
    for _, v in ipairs(vals) do
        if v and v > 0 then
            if out[#out] == v and not merged then
                out[#out] = v * 2
                gained = gained + v * 2
                merged = true
            else
                out[#out + 1] = v
                merged = false
            end
        end
    end
    for k = #out + 1, #vals do out[k] = 0 end
    return out, gained
end

function G:NewTile(v)
    self.tid = (self.tid or 0) + 1
    return { v = v, id = self.tid }
end

function G:Values()
    local t = {}
    for i = 1, N do t[i] = self.cells[i] and self.cells[i].v or 0 end
    return t
end

function G:Empties()
    local list = {}
    for i = 1, N do if not self.cells[i] then list[#list + 1] = i end end
    return list
end

function G:TopTile()
    local m = 0
    for i = 1, N do local p = self.cells[i]; if p and p.v > m then m = p.v end end
    return m
end

function G:CanMove()
    for i = 1, N do
        local p = self.cells[i]
        if not p then return true end
        local r, c = RC(i)
        if c < SIZE and self.cells[i + 1] and self.cells[i + 1].v == p.v then return true end
        if r < SIZE and self.cells[i + SIZE] and self.cells[i + SIZE].v == p.v then return true end
    end
    return false
end

-- Slide every line. Records each tile's start cell (fx/fy) for the animation, the value
-- it showed before merging (oldV), and the tiles merged away (self.dying). Returns moved, points.
function G:Apply(dir)
    local lines = LINES[dir]
    if not lines then return false, 0 end
    local moved, gained = false, 0
    self.dying = {}
    for _, line in ipairs(lines) do
        local placed, slot, lastMerged = {}, 0, false
        local tiles = {}
        for _, i in ipairs(line) do
            local p = self.cells[i]
            if p then tiles[#tiles + 1] = { p = p, from = i } end
            self.cells[i] = nil
        end
        for _, e in ipairs(tiles) do
            local p, fr, fc = e.p, RC(e.from)
            p.fx, p.fy = fc - 1, fr - 1
            local target = placed[slot]
            if target and target.v == p.v and not lastMerged then
                target.oldV = target.oldV or target.v
                target.v = target.v * 2
                target.merged = true
                gained = gained + target.v
                lastMerged = true
                local tr, tc = RC(line[slot])
                p.tx, p.ty = tc - 1, tr - 1
                self.dying[#self.dying + 1] = p
                moved = true
            else
                slot = slot + 1
                placed[slot] = p
                self.cells[line[slot]] = p
                lastMerged = false
                if line[slot] ~= e.from then moved = true end
            end
        end
    end
    return moved, gained
end

-- Drop a new tile into a random empty cell: 90% a 2, 10% a 4.
function G:Spawn()
    local empty = self:Empties()
    if #empty == 0 then return nil end
    local at = empty[self:Rand(#empty)]
    local v = self:Rand(10) == 1 and 4 or 2
    local p = self:NewTile(v)
    p.born = true
    self.cells[at] = p
    return at, v
end

function G:Encode()
    local t = {}
    for i = 1, N do
        local v = self.cells[i] and self.cells[i].v or 0
        local e = 0
        while v > 1 do v = v / 2; e = e + 1 end
        t[i] = string.char(48 + e)
    end
    return table.concat(t)
end

function G:Decode(s)
    if type(s) ~= "string" or #s ~= N then return nil end
    local cells = {}
    for i = 1, N do
        local e = s:byte(i) - 48
        if e < 0 or e > 17 then return nil end -- 0 = empty, else the tile is 2^e
        if e > 0 then cells[i] = self:NewTile(2 ^ e) end
    end
    return cells
end

-- Test helper: lay out a board from 16 values (0 = empty).
function G:SetBoard(vals, seed)
    self:Finish()
    self:ResetVisuals()
    self.cells = {}
    for i = 1, N do
        local v = vals[i] or 0
        if v > 0 then self.cells[i] = self:NewTile(v) end
    end
    if seed then self.seed = seed end
    self.g.over = nil
    self:HidePanel()
    self:Render()
    self:Refresh()
end

---------------------------------------------------------------------------
-- Game flow
---------------------------------------------------------------------------
function G:NewGame(seed)
    self:Finish()
    self.seed = CleanSeed(seed) or FreshSeed()
    self.cells = {}
    self.g = { score = 0, moves = 0, undos = UNDOS }
    self:HidePanel()
    self:ResetVisuals()
    self:Spawn(); self:Spawn()
    self:StartAnim(true)
    self:Save()
    self:Refresh()
end

-- Is the player mid-game (so New Game should ask first)?
function G:InProgress()
    return self.g and self.g.moves > 0 and not self.g.over
end

function G:RequestNewGame()
    if self:InProgress() then
        self:ShowPanel("confirm")
    else
        self:NewGame()
    end
end

-- Movement is allowed when no panel covers the board.
function G:Ready()
    return self.g and not self.g.over and not self.panel:IsShown()
end

-- One move in a direction. Returns true if the board changed.
function G:Move(dir)
    if not LINES[dir] or not self:Ready() then return false end
    self:Finish() -- an animation still running snaps to its end first
    local snap = { board = self:Encode(), score = self.g.score, seed = self.seed, moves = self.g.moves }
    local moved, gained = self:Apply(dir)
    if not moved then
        self.dying = {}
        for i = 1, N do local p = self.cells[i]; if p then p.fx, p.fy = nil, nil end end
        return false
    end
    local g, d = self.g, DB()
    g.undo = snap
    g.score = g.score + gained
    g.moves = g.moves + 1
    if not g.counted then g.counted = true; d.played = d.played + 1 end
    self:Spawn()
    local top = self:TopTile()
    if g.score > d.best then d.best = g.score end
    if top > d.bestTile then d.bestTile = top end
    self:StartAnim(false)
    if top >= GOAL and not g.won then
        g.won = true
        d.wins = d.wins + 1
        Sound("IG_QUEST_LIST_COMPLETE")
        self:ShowPanel("win")
    elseif not self:CanMove() then
        self:EndGame()
    end
    self:Save()
    self:Refresh()
    return true
end

function G:EndGame()
    self.g.over = true
    Sound("IG_QUEST_LOG_ABANDON_QUEST")
    self:ShowPanel("over")
end

function G:CanUndo()
    local g = self.g
    return g and g.undo and g.undos > 0 and not (self.panel:IsShown() and self.panel.kind ~= "over") and true or false
end

-- Take back the last move: board, score and the random-number state all go back.
function G:Undo()
    if not self:CanUndo() then
        if self.g and self.g.undos <= 0 then self:Toast("No undos left this game.") end
        return false
    end
    self:Finish()
    local g, u = self.g, self.g.undo
    local cells = self:Decode(u.board)
    if not cells then return false end
    self:ResetVisuals()
    self.cells = cells
    self.seed = u.seed
    g.score, g.moves = u.score, u.moves
    g.undo = nil
    g.undos = g.undos - 1
    g.over = nil
    self:HidePanel()
    self:Render()
    self:Save()
    self:Refresh()
    return true
end

function G:KeepGoing()
    self.g.keepGoing = true
    self:HidePanel()
    if not self:CanMove() then self:EndGame() end
    self:Save()
    self:Refresh()
end

function G:Save()
    local g = self.g
    if not g or not self.cells then return end
    local u = g.undo
    DB().game = { board = self:Encode(), score = g.score, moves = g.moves, seed = self.seed, undos = g.undos,
        counted = g.counted, won = g.won, keepGoing = g.keepGoing, over = g.over,
        undo = u and { board = u.board, score = u.score, seed = u.seed, moves = u.moves } or nil }
end

-- Resume the saved game, or start a new one if there is none (or it doesn't fit).
function G:Load()
    local rec = DB().game
    if type(rec) == "table" then
        local cells = self:Decode(rec.board)
        local seed = CleanSeed(rec.seed)
        if cells and seed then
            self:Finish()
            self:ResetVisuals()
            self.cells, self.seed = cells, seed
            local g = { score = math.max(0, tonumber(rec.score) or 0), moves = math.max(0, tonumber(rec.moves) or 0),
                undos = math.max(0, math.min(UNDOS, tonumber(rec.undos) or 0)), counted = rec.counted and true or nil,
                won = rec.won and true or nil, keepGoing = rec.keepGoing and true or nil }
            local u = rec.undo
            if type(u) == "table" and self:Decode(u.board) and CleanSeed(u.seed) then
                g.undo = { board = u.board, score = tonumber(u.score) or 0, seed = CleanSeed(u.seed), moves = tonumber(u.moves) or 0 }
            end
            self.g = g
            self:HidePanel()
            if g.won and not g.keepGoing then self:ShowPanel("win")
            elseif not self:CanMove() then g.over = true; self:ShowPanel("over") end
            self:Render()
            self:Refresh()
            return true
        end
    end
    self:NewGame()
    return false
end

---------------------------------------------------------------------------
-- Animation: logic is already final; this only draws the way there.
-- Phase 1 (SLIDE_T): tiles glide to their cells, merged-away tiles slide into their partner.
-- Phase 2 (POP_T): merged tiles show the new value with a pop, the new tile grows in.
---------------------------------------------------------------------------
function G:StartAnim(spawnOnly)
    self.anim = { t = spawnOnly and SLIDE_T or 0 }
    self:Render()
end

function G:Step(dt)
    local a = self.anim
    if not a then return end
    a.t = a.t + dt
    if a.t >= SLIDE_T + POP_T then self:Finish() else self:Render() end
end

-- Snap any running animation to its end.
function G:Finish()
    if not self.cells then self.anim = nil; return end
    self.anim = nil
    for i = 1, N do
        local p = self.cells[i]
        if p then p.fx, p.fy, p.oldV, p.merged, p.born = nil, nil, nil, nil, nil end
    end
    if self.dying then
        for _, p in ipairs(self.dying) do self:ReleaseView(p) end
    end
    self.dying = {}
    self:Render()
end

function G:Advance(elapsed)
    if not self.grid:IsVisible() then return end
    if elapsed > MAX_FRAME then elapsed = MAX_FRAME end
    if elapsed < 0 then elapsed = 0 end
    self:Step(elapsed)
    self:DragCheck()
end

---------------------------------------------------------------------------
-- Drawing (pooled tile frames; nothing is created per frame)
---------------------------------------------------------------------------
function G:MakeView()
    local f = CreateFrame("Frame", nil, self.grid)
    f:SetSize(TILE, TILE)
    local glow = f:CreateTexture(nil, "BACKGROUND", nil, -2)
    glow:SetTexture(GLOW)
    glow:SetBlendMode("ADD")
    glow:SetPoint("CENTER")
    glow:Hide()
    local base = f:CreateTexture(nil, "BACKGROUND", nil, 1)
    base:SetPoint("TOPLEFT", 3, -3); base:SetPoint("BOTTOMRIGHT", -3, 3)
    IFE.Surface(base, { 0.15, 0.12, 0.095 })
    local tint = f:CreateTexture(nil, "BACKGROUND", nil, 2)
    tint:SetPoint("TOPLEFT", 3, -3); tint:SetPoint("BOTTOMRIGHT", -3, 3)
    tint:SetColorTexture(1, 1, 1, 0.2)
    local shine = f:CreateTexture(nil, "BORDER")
    shine:SetPoint("TOPLEFT", 4, -4); shine:SetPoint("TOPRIGHT", -4, -4)
    shine:SetHeight(TILE * 0.35)
    shine:SetColorTexture(1, 1, 1, 0.05)
    local edge = IFE.Edge(f, T.edge, 16)
    local num = IFE.Text(f, 36, "#ffffff", IFE.FONT, "OUTLINE")
    num:SetPoint("CENTER", 0, 1)
    num:SetWordWrap(false)
    local view = { frame = f, glow = glow, tint = tint, edge = edge, num = num }
    -- hover: the quality name (clicks pass through to the board for swipes)
    if f.SetMouseMotionEnabled then
        pcall(f.SetMouseMotionEnabled, f, true)
        pcall(f.SetMouseClickEnabled, f, false)
    end
    f:SetScript("OnEnter", function(frame)
        local v = view.shownV
        if not v then return end
        local tier = TierOf(v)
        GameTooltip:SetOwner(frame, "ANCHOR_RIGHT")
        GameTooltip:SetText(tier.name, IFE.Hex(tier.hex == "#0070dd" and tier.text or tier.hex))
        GameTooltip:AddLine(Comma(v) .. " - merge two to make " .. Colored(v * 2), T.muted[1], T.muted[2], T.muted[3], true)
        GameTooltip:Show()
    end)
    f:SetScript("OnLeave", function() GameTooltip:Hide() end)
    f:Hide()
    self.views[#self.views + 1] = view
    return view
end

function G:View(p)
    if p.view then return p.view end
    local view = table.remove(self.free) or self:MakeView()
    view.shownV = nil
    p.view = view
    return view
end

function G:ReleaseView(p)
    local view = p.view
    if not view then return end
    view.frame:Hide()
    view.shownV = nil
    p.view = nil
    self.free[#self.free + 1] = view
end

function G:ResetVisuals()
    if self.cells then for i = 1, N do local p = self.cells[i]; if p then p.view = nil end end end
    if self.dying then for _, p in ipairs(self.dying) do p.view = nil end end
    self.dying = {}
    self.free = {}
    for _, view in ipairs(self.views) do view.frame:Hide(); view.shownV = nil; self.free[#self.free + 1] = view end
end

-- Paint a view for a value (only when the value shown changes).
function G:Paint(view, v)
    if view.shownV == v then return end
    view.shownV = v
    local tier, k = TierOf(v)
    local second = tier.min ~= v -- the deeper half of a two-value tier
    local r, g, b = IFE.Hex(tier.hex)
    view.tint:SetColorTexture(r, g, b, (k >= 5 and 0.3) or (second and 0.26 or 0.13))
    view.edge:SetColor(tier.hex, second and 1 or 0.8)
    view.num:SetTextColor(IFE.Hex(tier.text))
    local digits = #tostring(v)
    view.num:SetFont(IFE.FONT, digits <= 2 and 38 or digits == 3 and 32 or digits == 4 and 26 or 20, "OUTLINE")
    view.num:SetText(tostring(v))
    if not IFE.HasArt(GLOW) then
        view.glow:Hide()
    elseif k >= 6 then
        view.glow:SetVertexColor(r, g, b)
        view.glow:SetAlpha(0.8)
        view.glow:SetSize(TILE * 1.72, TILE * 1.72)
        view.glow:Show()
    elseif k >= 4 then
        view.glow:SetVertexColor(r, g, b)
        view.glow:SetAlpha(k == 5 and 0.45 or 0.25)
        view.glow:SetSize(TILE * 1.72, TILE * 1.72)
        view.glow:Show()
    else
        view.glow:Hide()
    end
end

function G:Place(p, x, y, scale, v)
    local view = self:View(p)
    self:Paint(view, v)
    local f = view.frame
    f:ClearAllPoints()
    f:SetPoint("CENTER", self.grid, "TOPLEFT", (x + 0.5) * CELL, -(y + 0.5) * CELL)
    f:SetSize(TILE * scale, TILE * scale)
    f:Show()
    view.x, view.y, view.scale = x, y, scale
end

local function Smooth(k) return k * k * (3 - 2 * k) end

function G:Render()
    if not self.cells or not self.grid then return end
    local a = self.anim
    local t = a and a.t or SLIDE_T + POP_T
    local sliding = t < SLIDE_T
    local k = sliding and Smooth(t / SLIDE_T) or 1
    local pk = sliding and 0 or math.min(1, (t - SLIDE_T) / POP_T)
    for i = 1, N do
        local p = self.cells[i]
        if p then
            local r, c = RC(i)
            local x, y = c - 1, r - 1
            if p.born then
                if sliding then
                    if p.view then p.view.frame:Hide() end
                else
                    local s = 0.3 + 0.7 * (1 - (1 - pk) * (1 - pk))
                    self:Place(p, x, y, s, p.v)
                end
            else
                if p.fx and sliding then x, y = p.fx + (x - p.fx) * k, p.fy + (y - p.fy) * k end
                local s = 1
                if p.merged and not sliding and a then s = 1 + 0.16 * math.sin(pk * math.pi) end
                self:Place(p, x, y, s, (sliding and p.oldV) or p.v)
            end
        end
    end
    for _, p in ipairs(self.dying or {}) do
        if sliding then
            self:Place(p, p.fx + (p.tx - p.fx) * k, p.fy + (p.ty - p.fy) * k, 1, p.v)
        else
            self:ReleaseView(p)
        end
    end
end

function G:Toast(msg) self.toast:Show_(msg, 2.2) end

---------------------------------------------------------------------------
-- Input: keys, swipes on the board, the four arrow buttons
---------------------------------------------------------------------------
function G:UpdateKeyboardCapture()
    local want = self.frame:IsVisible() and not IFE.InCombat()
    pcall(self.frame.EnableKeyboard, self.frame, want and true or false)
    if want then pcall(self.frame.SetPropagateKeyboardInput, self.frame, true) end
end

function G:OnKey(key)
    local dir = MOVE_KEYS[key]
    local handled = dir and not (IsControlKeyDown() or IsAltKeyDown()) and self.frame:IsVisible() and self:Ready()
        and not IFE.InCombat()
    if not InCombatLockdown() then pcall(self.frame.SetPropagateKeyboardInput, self.frame, not handled) end
    if handled then self:Move(dir) end
end

function G:Cursor()
    local x, y = GetCursorPosition()
    local s = self.grid:GetEffectiveScale() or 1
    return x / s, y / s
end

local function SwipeDir(dx, dy)
    if math.abs(dx) > math.abs(dy) then return dx > 0 and "right" or "left" end
    return dy > 0 and "up" or "down"
end

function G:MouseDown()
    local x, y = self:Cursor()
    self.press = { x = x, y = y }
end

-- While the button is held: a long enough drag fires the move right away.
function G:DragCheck()
    local p = self.press
    if not p or p.used or not IsMouseButtonDown("LeftButton") then return end
    local x, y = self:Cursor()
    local dx, dy = x - p.x, y - p.y
    if math.max(math.abs(dx), math.abs(dy)) < SWIPE then return end
    p.used = true
    self:Move(SwipeDir(dx, dy))
end

function G:MouseUp()
    local p = self.press
    self.press = nil
    if not p or p.used then return end
    local x, y = self:Cursor()
    local dx, dy = x - p.x, y - p.y
    if math.max(math.abs(dx), math.abs(dy)) >= SWIPE * 0.7 then self:Move(SwipeDir(dx, dy)) end
end

---------------------------------------------------------------------------
-- Construction
---------------------------------------------------------------------------
function G:Build()
    local f = self.frame
    self.views, self.free, self.dying = {}, {}, {}

    local board = CreateFrame("Frame", nil, f)
    board:SetSize(BOARDW, BOARDW)
    board:SetPoint("TOPLEFT", 0, -4)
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
    for i = 1, N do -- empty slots: recessed dark wells
        local r, c = RC(i)
        local slot = grid:CreateTexture(nil, "BACKGROUND", nil, 1)
        IFE.Surface(slot, { 0.085, 0.068, 0.052 })
        slot:SetSize(TILE - 6, TILE - 6)
        slot:SetPoint("CENTER", grid, "TOPLEFT", (c - 0.5) * CELL, -(r - 0.5) * CELL)
        local rim = grid:CreateTexture(nil, "BACKGROUND", nil, 0)
        rim:SetColorTexture(T.edge[1], T.edge[2], T.edge[3], 0.12)
        rim:SetSize(TILE - 2, TILE - 2)
        rim:SetPoint("CENTER", slot, "CENTER")
    end
    grid:SetScript("OnMouseDown", function(_, button) if button == "LeftButton" then self:MouseDown() end end)
    grid:SetScript("OnMouseUp", function(_, button) if button == "LeftButton" then self:MouseUp() end end)
    grid:SetScript("OnUpdate", function(_, e) self:Advance(e) end)

    self.info = IFE.Label(f, "GameFontHighlightSmall", "muted")
    self.info:SetPoint("TOP", board, "BOTTOM", 0, -10)
    self.info:SetWidth(BOARDW)
    self.info:SetText("Arrow keys or WASD, a swipe on the board, or the arrows at the side. Two equal items merge into the next.")

    self:BuildSide()
    self.toast = IFE.Toast(f)
    self.toast:SetPoint("TOP", board, "TOP", 0, -12)
    self:BuildPanel()

    -- keyboard
    f:SetScript("OnKeyDown", function(_, key) self:OnKey(key) end)
    local ev = CreateFrame("Frame", nil, f)
    ev:RegisterEvent("PLAYER_REGEN_DISABLED")
    ev:RegisterEvent("PLAYER_REGEN_ENABLED")
    ev:SetScript("OnEvent", function(_, event)
        IFE.NoteCombatEvent(event)
        self:UpdateKeyboardCapture()
    end)
end

local ARROWS = {
    up = { "Interface\\ChatFrame\\UI-ChatIcon-ScrollUp-Up", "Interface\\ChatFrame\\UI-ChatIcon-ScrollUp-Down", "W / Up Arrow" },
    down = { "Interface\\ChatFrame\\UI-ChatIcon-ScrollDown-Up", "Interface\\ChatFrame\\UI-ChatIcon-ScrollDown-Down", "S / Down Arrow" },
    left = { "Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Up", "Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Down", "A / Left Arrow" },
    right = { "Interface\\Buttons\\UI-SpellbookIcon-NextPage-Up", "Interface\\Buttons\\UI-SpellbookIcon-NextPage-Down", "D / Right Arrow" },
}

function G:ArrowButton(parent, dir)
    local a = ARROWS[dir]
    local b
    if IFE.HasArt(a[1]) then
        b = CreateFrame("Button", nil, parent)
        b:SetSize(36, 36)
        b:SetNormalTexture(a[1])
        b:SetPushedTexture(a[2])
        b:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
        b:SetDisabledTexture(a[1])
        local dis = b:GetDisabledTexture()
        if dis then dis:SetDesaturated(true); dis:SetAlpha(0.5) end
        b:SetScript("OnClick", function() self:Move(dir) end)
    else
        local short = { up = "U", down = "D", left = "L", right = "R" }
        b = IFE.Button(parent, 36, 36, short[dir], { kind = "key", bg = "#3a2e22", size = 14 }, function() self:Move(dir) end)
    end
    b.dir = dir
    IFE.Tooltip(b, "Slide " .. dir:sub(1, 1):upper() .. dir:sub(2), "Key: " .. a[3])
    return b
end

function G:BuildSide()
    local f = self.frame
    local side = CreateFrame("Frame", nil, f)
    side:SetPoint("TOPLEFT", self.board, "TOPRIGHT", 10, 0)
    side:SetSize(SIDEW, BOARDW)
    IFE.Skin(side, "panel")
    self.side = side

    local sl = IFE.Label(side, "GameFontNormal", "heading")
    sl:SetPoint("TOP", 0, -16); sl:SetText("Score")
    self.scoreText = IFE.Label(side, "GameFontHighlightHuge")
    self.scoreText:SetPoint("TOP", 0, -34)
    self.bestText = IFE.Label(side, "GameFontHighlightSmall", "muted")
    self.bestText:SetPoint("TOP", 0, -62)

    local d1 = IFE.Divider(side)
    d1:SetPoint("TOPLEFT", 14, -80); d1:SetPoint("TOPRIGHT", -14, -80)
    local tl = IFE.Label(side, "GameFontNormal", "heading")
    tl:SetPoint("TOP", 0, -90); tl:SetText("Top Item")
    self.topText = IFE.Label(side, "GameFontNormalLarge")
    self.topText:SetPoint("TOP", 0, -108)
    self.bestTileText = IFE.Label(side, "GameFontHighlightSmall", "muted")
    self.bestTileText:SetPoint("TOP", 0, -130)
    self.playedText = IFE.Label(side, "GameFontHighlightSmall", "muted")
    self.playedText:SetPoint("TOP", 0, -146)

    local d2 = IFE.Divider(side)
    d2:SetPoint("TOPLEFT", 14, -166); d2:SetPoint("TOPRIGHT", -14, -166)
    self.arrows = {}
    local up = self:ArrowButton(side, "up"); up:SetPoint("TOP", 0, -174)
    local down = self:ArrowButton(side, "down"); down:SetPoint("TOP", up, "BOTTOM", 0, -2)
    local left = self:ArrowButton(side, "left"); left:SetPoint("RIGHT", down, "LEFT", -4, 0)
    local right = self:ArrowButton(side, "right"); right:SetPoint("LEFT", down, "RIGHT", 4, 0)
    self.arrows = { up = up, down = down, left = left, right = right }

    local d3 = IFE.Divider(side)
    d3:SetPoint("TOPLEFT", 14, -256); d3:SetPoint("TOPRIGHT", -14, -256)
    local BW = SIDEW - 40
    self.undoBtn = IFE.Button(side, BW, 24, "Undo", { size = 12 }, function() self:Undo() end)
    self.undoBtn:SetPoint("TOP", 0, -266)
    IFE.Tooltip(self.undoBtn, "Undo", "Take back your last move. You get " .. UNDOS .. " undos per game, one move back at a time. "
        .. "The board goes back exactly as it was, so making the same move again brings the same new item.")
    self.newBtn = IFE.Button(side, BW, 24, "New Game", { size = 12 }, function() self:RequestNewGame() end)
    self.newBtn:SetPoint("TOP", 0, -296)

    -- quality ladder legend
    local d4 = IFE.Divider(side)
    d4:SetPoint("TOPLEFT", 14, -332); d4:SetPoint("TOPRIGHT", -14, -332)
    local ll = IFE.Label(side, "GameFontNormalSmall", "heading")
    ll:SetPoint("TOP", 0, -340); ll:SetText("Quality Ladder")
    local rows = { { "2-4", 1 }, { "8-16", 2 }, { "32-64", 3 }, { "128-256", 4 }, { "512", 5 }, { "1024", 6 }, { "2048", 7 }, { "4096", 8 } }
    for n, row in ipairs(rows) do
        local col, line = (n - 1) >= 4 and 1 or 0, (n - 1) % 4
        local tier = TIERS[row[2]]
        local fs = IFE.Label(side, "GameFontHighlightSmall")
        fs:SetPoint("TOPLEFT", 14 + col * (SIDEW - 28) / 2, -358 - line * 15)
        fs:SetText(row[1] .. " |cff" .. tier.text:gsub("#", "") .. tier.name .. "|r")
        fs:SetJustifyH("LEFT")
    end
end

-- One overlay panel over the board: kind = "win" | "over" | "confirm".
function G:BuildPanel()
    local p = CreateFrame("Frame", nil, self.frame)
    p:SetSize(320, 216)
    p:SetPoint("CENTER", self.board, "CENTER", 0, 0)
    p:SetFrameLevel(self.board:GetFrameLevel() + 30)
    p:EnableMouse(true)
    IFE.Skin(p, "window")
    p.title = IFE.Label(p, "GameFontNormalHuge", "heading")
    p.title:SetPoint("TOP", 0, -22)
    local rule = IFE.Divider(p)
    rule:SetPoint("TOPLEFT", 28, -54); rule:SetPoint("TOPRIGHT", -28, -54)
    p.line1 = IFE.Label(p, "GameFontHighlightLarge")
    p.line1:SetPoint("TOP", 0, -68)
    p.line2 = IFE.Label(p, "GameFontHighlightSmall", "muted")
    p.line2:SetPoint("TOP", 0, -96)
    p.line2:SetWidth(280)
    p.line3 = IFE.Label(p, "GameFontNormalSmall", "#ff8000")
    p.line3:SetPoint("TOP", 0, -132)
    p.a = IFE.Button(p, 128, 26, "", { size = 13 }, function() self:PanelA() end)
    p.a:SetPoint("BOTTOMLEFT", 24, 24)
    p.b = IFE.Button(p, 128, 26, "", { size = 13 }, function() self:PanelB() end)
    p.b:SetPoint("BOTTOMRIGHT", -24, 24)
    p:Hide()
    self.panel = p
end

function G:ShowPanel(kind)
    local p, g, d = self.panel, self.g, DB()
    p.kind = kind
    p.b:Show()
    if kind == "win" then
        p.title:SetText("You made it!")
        p.line1:SetText("You forged an " .. Colored(GOAL) .. " item")
        p.line2:SetText("Score " .. Comma(g.score) .. " in " .. g.moves .. " moves. Keep going to chase Heirloom and beyond.")
        p.line3:SetText("")
        p.a:SetLabel("Keep Going"); p.b:SetLabel("New Game")
    elseif kind == "over" then
        p.title:SetText("No Moves Left")
        p.line1:SetText("Score " .. Comma(g.score))
        p.line2:SetText("Top item: " .. Colored(self:TopTile()) .. "   Best: " .. Comma(d.best))
        p.line3:SetText(g.score >= d.best and g.score > 0 and "New best score!" or "")
        p.a:SetLabel("New Game")
        if g.undo and g.undos > 0 then p.b:SetLabel("Undo (" .. g.undos .. " left)") else p.b:Hide() end
    else
        p.title:SetText("New Game?")
        p.line1:SetText("Score " .. Comma(g.score))
        p.line2:SetText("Your board in progress will be lost.")
        p.line3:SetText("")
        p.a:SetLabel("New Game"); p.b:SetLabel("Keep Playing")
    end
    p:Show()
end

function G:HidePanel()
    self.panel.kind = nil
    self.panel:Hide()
end

function G:PanelA()
    local kind = self.panel.kind
    if kind == "win" then self:KeepGoing() else self:NewGame() end
end

function G:PanelB()
    local kind = self.panel.kind
    if kind == "win" then self:NewGame()
    elseif kind == "over" then self:Undo()
    else self:HidePanel(); self:Refresh() end
end

function G:Refresh()
    local g, d = self.g, DB()
    if not g then return end
    self.scoreText:SetText(Comma(g.score))
    self.bestText:SetText("Best: " .. Comma(d.best))
    local top = self:TopTile()
    self.topText:SetText(top > 0 and Colored(top) or "-")
    self.bestTileText:SetText("Best ever: " .. (d.bestTile > 0 and Colored(d.bestTile) or "-"))
    self.playedText:SetText("Games played: " .. d.played)
    self.undoBtn:SetLabel("Undo (" .. g.undos .. " left)")
    self.undoBtn:SetEnabled(self:CanUndo())
    local ready = self:Ready() and true or false
    for _, b in pairs(self.arrows) do b:SetEnabled(ready) end
end

function G:OnShow()
    if not self.g then self:Load() end
    self:Refresh()
    self:Render()
    self:UpdateKeyboardCapture()
end

function G:OnHide()
    self.press = nil
    self:Finish()
    pcall(self.frame.EnableKeyboard, self.frame, false)
end

---------------------------------------------------------------------------
IFE:RegisterGame({
    key = "slidetiles",
    title = "Sliding Tiles",
    accent = "#e6cc80",
    description = "Slide the board to merge matching loot into rarer qualities. Climb from Poor grey to an Artifact.",
    create = function(f)
        local self = setmetatable({ frame = f }, G)
        self:Build()
        f:HookScript("OnHide", function() self:OnHide() end)
        self:Load()
        return self
    end,
    status = function()
        local d = DB()
        if d.bestTile <= 0 then return "Merge loot up to Artifact quality" end
        return "Best " .. Comma(d.best) .. "  -  top item " .. d.bestTile .. " " .. TierOf(d.bestTile).name
    end,
    drawIcon = function(icon)
        local bg = icon:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetColorTexture(0.07, 0.05, 0.04, 1)
        local layout = { { 8, -20, 20 }, { 32, 20, 20 }, { 128, -20, -20 }, { 1024, 20, -20 } }
        for _, l in ipairs(layout) do
            local tier = TierOf(l[1])
            local t = CreateFrame("Frame", nil, icon)
            t:SetSize(38, 38)
            t:SetPoint("CENTER", l[2], l[3])
            local base = t:CreateTexture(nil, "BACKGROUND")
            base:SetPoint("TOPLEFT", 2, -2); base:SetPoint("BOTTOMRIGHT", -2, 2)
            local r, g, b = IFE.Hex(tier.hex)
            base:SetColorTexture(r * 0.3, g * 0.3, b * 0.3, 1)
            IFE.Edge(t, tier.hex, 10)
            local num = IFE.Text(t, #tostring(l[1]) >= 4 and 11 or 15, tier.text, IFE.FONT, "OUTLINE")
            num:SetPoint("CENTER", 0, 0)
            num:SetText(tostring(l[1]))
        end
    end,
})
