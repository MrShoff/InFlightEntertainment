-- Minesweeper: Easy 9x9, Medium 16x16 and Hard 30x16 boards. One daily board per
-- difficulty (the same layout for everyone, seeded from the day) plus unlimited random
-- boards. Left-click reveals, right-click (or Shift-click, or Flag Mode) flags, clicking a
-- satisfied number clears around it. The first click is always safe and opens an area
-- (a gold dot marks a guaranteed start). The board in progress for every slot
-- (daily/random x difficulty) lives in IFE.db.mines and survives /reload.
local _, IFE = ...
local T = IFE.THEME

local DIFFS = { "easy", "medium", "hard" }
local DIFF_NAME = { easy = "Easy", medium = "Medium", hard = "Hard" }
-- pitch = cell size + 1px grid line; chosen so each board fits the 676x548 content area
local SIZES = {
    easy = { rows = 9, cols = 9, mines = 10, pitch = 40 },
    medium = { rows = 16, cols = 16, mines = 40, pitch = 26 },
    hard = { rows = 16, cols = 30, mines = 99, pitch = 22 },
}
local DAILY_SALT = { easy = 11, medium = 23, hard = 37 }
local PAD = 5 -- board edge to grid
local BOARD_TOP = -80

local C = {
    grid = "#3a2e20", tileHi = "#8f7a58", tileSh = "#1c150e", tileFace = "#5d4b35",
    open = "#1b150f", boom = "#a3281a", ring = "#b08a50", led = "#0f0b08",
    counter = "#ff5a3c", timer = "#ffd100", start = "#ffd100", cursor = "#ffd100",
}
-- the traditional number colours, lifted so they read on the dark parchment
local NUM = { "#6aa6ff", "#58c458", "#ff5a4a", "#b48cff", "#e0883a", "#3fd0c8", "#ececec", "#a0a0a0" }

local TEX = { mine = IFE.MEDIA .. "mines_mine", flag = IFE.MEDIA .. "mines_flag",
    cross = IFE.MEDIA .. "mines_cross", dot = IFE.MEDIA .. "circle" }

local HIDDEN, OPEN, FLAG = 0, 1, 2

local function Clock(s)
    s = math.floor(s or 0)
    if s >= 3600 then return string.format("%d:%02d:%02d", math.floor(s / 3600), math.floor(s / 60) % 60, s % 60) end
    return string.format("%d:%02d", math.floor(s / 60), s % 60)
end

local function DayLabel(day)
    local t = day * 86400 + 43200
    return date("%b ", t) .. tonumber(date("%d", t))
end

-- Park-Miller generator: the same seed gives the same board on every client
local function RNG(seed)
    local s = math.floor(seed) % 2147483646 + 1
    return function(n)
        s = (s * 48271) % 2147483647
        return s % n + 1
    end
end

local function Neighbours(size, i)
    local r, c = math.floor((i - 1) / size.cols), (i - 1) % size.cols
    local t = {}
    for dr = -1, 1 do
        for dc = -1, 1 do
            local rr, cc = r + dr, c + dc
            if (dr ~= 0 or dc ~= 0) and rr >= 0 and rr < size.rows and cc >= 0 and cc < size.cols then
                t[#t + 1] = rr * size.cols + cc + 1
            end
        end
    end
    return t
end

local NB = {}
local function NBFor(diff)
    if not NB[diff] then
        local size, t = SIZES[diff], {}
        for i = 1, size.rows * size.cols do t[i] = Neighbours(size, i) end
        NB[diff] = t
    end
    return NB[diff]
end

-- Mines string ("0"/"1" per cell). The start cell and its neighbours are kept clear, so
-- it is always a zero and opens an area.
local function Generate(diff, seed)
    local size = SIZES[diff]
    local n = size.rows * size.cols
    local rand = RNG(seed)
    local start = rand(n)
    local clear = { [start] = true }
    for _, j in ipairs(NBFor(diff)[start]) do clear[j] = true end
    local pool = {}
    for i = 1, n do if not clear[i] then pool[#pool + 1] = i end end
    local m = {}
    for i = 1, n do m[i] = 0 end
    for k = 1, size.mines do
        local j = k - 1 + rand(#pool - k + 1)
        pool[k], pool[j] = pool[j], pool[k]
        m[pool[k]] = 1
    end
    return table.concat(m), start
end

local function DailySeed(diff, day) return day * 7919 + DAILY_SALT[diff] * 104729 end

local function DB()
    local d = IFE.db.mines
    if type(d.games) ~= "table" then d.games = {} end
    if type(d.stats) ~= "table" then d.stats = {} end
    for _, k in ipairs(DIFFS) do
        if type(d.stats[k]) ~= "table" then d.stats[k] = {} end
        local st = d.stats[k]
        st.played, st.won, st.daily = tonumber(st.played) or 0, tonumber(st.won) or 0, tonumber(st.daily) or 0
    end
    if not DIFF_NAME[d.diff or ""] then d.diff = "easy" end
    if d.mode ~= "daily" and d.mode ~= "random" then d.mode = "daily" end
    return d
end
IFE.MinesDB = DB

local function NewRecord(mode, diff, seed, day)
    local mines, start = Generate(diff, seed)
    local size = SIZES[diff]
    return { mode = mode, diff = diff, seed = seed, day = day, mines = mines, start = start,
        state = string.rep("0", size.rows * size.cols), time = 0, started = false, done = false }
end

-- a saved record is well formed for its difficulty
local function Valid(rec, diff)
    if type(rec) ~= "table" or rec.diff ~= diff or type(rec.seed) ~= "number" then return false end
    local size = SIZES[diff]
    local n = size.rows * size.cols
    if type(rec.mines) ~= "string" or #rec.mines ~= n or not rec.mines:match("^[01]+$") then return false end
    if type(rec.state) ~= "string" or #rec.state ~= n or not rec.state:match("^[012]+$") then return false end
    local count = 0
    for _ in rec.mines:gmatch("1") do count = count + 1 end
    if count ~= size.mines then return false end
    rec.time = tonumber(rec.time) or 0
    rec.start = tonumber(rec.start)
    return true
end

local M = {}
M.__index = M

---------------------------------------------------------------------------
-- Construction
---------------------------------------------------------------------------
function M:Build()
    local f = self.frame

    -- top bar: difficulty tabs | board title | daily / new board
    self.diffBtns = {}
    for n, k in ipairs(DIFFS) do
        local s = SIZES[k]
        local b = IFE.Button(f, 74, 22, DIFF_NAME[k], { size = 12 }, function() self:SetDifficulty(k) end)
        b:SetPoint("TOPLEFT", (n - 1) * 78, -3)
        IFE.Tooltip(b, DIFF_NAME[k], s.cols .. " x " .. s.rows .. " with " .. s.mines .. " mines.")
        self.diffBtns[k] = b
    end
    self.newBtn = IFE.Button(f, 100, 22, "New Board", { size = 12 }, function() self:LoadRandom(DB().diff, true) end)
    self.newBtn:SetPoint("TOPRIGHT", -2, -3)
    IFE.Tooltip(self.newBtn, "New Board", "Start a random board at this difficulty.")
    self.dailyBtn = IFE.Button(f, 100, 22, "Daily Board", { size = 12 }, function() self:LoadDaily(DB().diff) end)
    self.dailyBtn:SetPoint("RIGHT", self.newBtn, "LEFT", -4, 0)
    IFE.Tooltip(self.dailyBtn, "Daily Board", "Today's board at this difficulty: the same mines for everyone. A new one every day.")
    self.title = IFE.Label(f, "GameFontNormalLarge", "heading")
    self.title:SetPoint("TOP", 18, -6)
    local sep = IFE.Divider(f, "BORDER")
    sep:SetPoint("TOPLEFT", 0, -30); sep:SetPoint("TOPRIGHT", 0, -30)

    -- status strip: mine counter, flag mode | record | timer
    local function led(w, hex, iconPath)
        local box = CreateFrame("Frame", nil, f)
        box:SetSize(w, 34)
        IFE.Edge(box, T.edge, 12)
        local bg = IFE.Rect(box, "BACKGROUND", C.led)
        bg:SetPoint("TOPLEFT", 3, -3); bg:SetPoint("BOTTOMRIGHT", -3, 3)
        local ic = box:CreateTexture(nil, "ARTWORK")
        ic:SetTexture(iconPath)
        ic:SetSize(22, 22)
        ic:SetPoint("LEFT", 8, 0)
        box.ic = ic
        box.value = IFE.Text(box, 20, hex, IFE.FONT, "OUTLINE")
        box.value:SetPoint("RIGHT", -10, 0)
        box.value:SetJustifyH("RIGHT")
        return box
    end
    self.counter = led(92, C.counter, TEX.mine)
    self.counter:SetPoint("TOPLEFT", 0, -38)
    IFE.Tooltip(self.counter, "Mines left", "Mines on the board minus the flags you've placed.")
    self.flagBtn = IFE.Button(f, 132, 24, "Flag Mode: Off", { size = 12 }, function() self:ToggleFlagMode() end)
    self.flagBtn:SetPoint("LEFT", self.counter, "RIGHT", 8, 0)
    IFE.Tooltip(self.flagBtn, "Flag Mode", "When on, a left click plants or lifts a flag instead of digging. Right-click and Shift-click always flag.")
    self.clock = led(104, C.timer, TEX.dot)
    self.clock.ic:SetVertexColor(IFE.Hex(C.timer))
    self.clock.ic:SetSize(14, 14)
    self.clock:SetPoint("TOPRIGHT", 0, -38)
    self.clock.value:SetText("0:00")
    IFE.Tooltip(self.clock, "Time", "Starts with your first dig and pauses while the window is hidden.")
    self.record = IFE.Label(f, "GameFontHighlightSmall", "muted")
    self.record:SetPoint("RIGHT", self.clock, "LEFT", -12, 0)
    self.record:SetJustifyH("RIGHT")

    -- board: Classic edge, gold ring, grid lines showing between the cells
    local board = CreateFrame("Frame", nil, f)
    board:SetPoint("TOP", 0, BOARD_TOP)
    IFE.Edge(board, T.edge, 12)
    local ring = IFE.Rect(board, "BACKGROUND", C.ring)
    ring:SetPoint("TOPLEFT", 3, -3); ring:SetPoint("BOTTOMRIGHT", -3, 3)
    local gridBg = IFE.Rect(board, "BORDER", C.grid)
    gridBg:SetPoint("TOPLEFT", PAD, -PAD); gridBg:SetPoint("BOTTOMRIGHT", -PAD, PAD)
    self.board = board
    self.cells = {}

    -- keyboard cursor outline (one frame, moved between cells)
    local cur = CreateFrame("Frame", nil, board)
    cur:SetFrameLevel(board:GetFrameLevel() + 5)
    self.cursorBorder = IFE.Border(cur, C.cursor, 2, "OVERLAY")
    cur:Hide()
    self.cursorFrame = cur

    self.info = IFE.Label(f, "GameFontHighlightSmall", "muted")
    self.info:SetPoint("BOTTOM", 0, 4)

    self.toast = IFE.Toast(f)
    self.toast:SetPoint("TOP", board, "TOP", 0, -8)

    self:BuildSummary()

    -- timer (OnUpdate only runs while the window is shown, so it pauses when hidden)
    local ticker = CreateFrame("Frame", nil, f)
    ticker:SetScript("OnUpdate", function(_, e) self:Tick(e) end)
    self.tickAcc = 0

    f:SetScript("OnKeyDown", function(_, key) self:OnKey(key) end)
    local ev = CreateFrame("Frame", nil, f)
    ev:RegisterEvent("PLAYER_REGEN_DISABLED")
    ev:RegisterEvent("PLAYER_REGEN_ENABLED")
    ev:SetScript("OnEvent", function(_, event)
        IFE.NoteCombatEvent(event)
        self:UpdateKeyboardCapture()
    end)
end

-- Cells are pooled: created the first time a board needs that many, reused afterwards.
function M:Cell(i)
    local cell = self.cells[i]
    if cell then return cell end
    cell = CreateFrame("Button", nil, self.board)
    cell:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    -- raised tile: light top-left, dark bottom-right, face inset between them
    cell.hi = IFE.Rect(cell, "BACKGROUND", C.tileHi, 1, 0)
    cell.hi:SetAllPoints()
    cell.sh = IFE.Rect(cell, "BACKGROUND", C.tileSh, 1, 1)
    cell.face = IFE.Rect(cell, "BACKGROUND", C.tileFace, 1, 2)
    local hl = IFE.Rect(cell, "HIGHLIGHT", "#ffffff", 0.10)
    hl:SetAllPoints()
    cell.icon = cell:CreateTexture(nil, "ARTWORK")
    cell.icon:SetPoint("CENTER")
    cell.cross = cell:CreateTexture(nil, "OVERLAY")
    cell.cross:SetTexture(TEX.cross)
    cell.cross:SetPoint("CENTER")
    cell.cross:Hide()
    cell.num = IFE.Text(cell, 14, NUM[1], IFE.FONT, "OUTLINE")
    cell.num:SetPoint("CENTER", 0, 1)
    cell.idx = i
    cell:SetScript("OnClick", function(b, button) self:Click(b.idx, button, true) end)
    self.cells[i] = cell
    return cell
end

function M:Layout(diff)
    if self.layoutDiff == diff then return end
    self.layoutDiff = diff
    local size = SIZES[diff]
    local p = size.pitch
    local cs = p - 1
    local bev = cs >= 30 and 3 or 2
    local n = size.rows * size.cols
    self.board:SetSize(size.cols * p - 1 + PAD * 2, size.rows * p - 1 + PAD * 2)
    for i = 1, n do
        local cell = self:Cell(i)
        local r, c = math.floor((i - 1) / size.cols), (i - 1) % size.cols
        cell:SetSize(cs, cs)
        cell:ClearAllPoints()
        cell:SetPoint("TOPLEFT", PAD + c * p, -(PAD + r * p))
        cell.sh:ClearAllPoints()
        cell.sh:SetPoint("TOPLEFT", bev, -bev); cell.sh:SetPoint("BOTTOMRIGHT")
        cell.face:ClearAllPoints()
        cell.face:SetPoint("TOPLEFT", bev, -bev); cell.face:SetPoint("BOTTOMRIGHT", -bev, bev)
        cell.icon:SetSize(math.floor(cs * 0.78), math.floor(cs * 0.78))
        cell.cross:SetSize(cs - 2, cs - 2)
        cell.num:SetFont(IFE.FONT, math.floor(cs * 0.62), "OUTLINE")
        cell:Show()
    end
    for i = n + 1, #self.cells do self.cells[i]:Hide() end
    self.bev = bev
end

function M:BuildSummary()
    local p = CreateFrame("Frame", nil, self.frame)
    p:SetSize(330, 236)
    p:SetPoint("TOP", self.frame, "TOP", 0, -150)
    p:SetFrameLevel(self.frame:GetFrameLevel() + 30)
    p:EnableMouse(true)
    IFE.Skin(p, "window")
    local close = IFE.CloseButton(p, function() p:Hide() end)
    close:SetPoint("TOPRIGHT", -4, -4)
    p.title = IFE.Label(p, "GameFontNormalHuge", "heading")
    p.title:SetPoint("TOP", 0, -24)
    p.sub = IFE.Label(p, "GameFontHighlight", "muted")
    p.sub:SetPoint("TOP", p.title, "BOTTOM", 0, -6)
    local rule = IFE.Divider(p)
    rule:SetPoint("TOPLEFT", 30, -78); rule:SetPoint("TOPRIGHT", -30, -78)
    p.rows = {}
    for n, name in ipairs({ "Time", "Best time", "Won" }) do
        local y = -90 - (n - 1) * 22
        local l = IFE.Label(p, "GameFontNormal", "heading")
        l:SetPoint("TOPLEFT", 60, y)
        l:SetText(name)
        local v = IFE.Label(p, "GameFontHighlight")
        v:SetPoint("TOPRIGHT", -60, y)
        p.rows[n] = v
    end
    p.note = IFE.Label(p, "GameFontNormalSmall", "muted")
    p.note:SetPoint("TOP", 0, -162)
    p.new = IFE.Button(p, 130, 26, "New Board", { size = 13 }, function()
        p:Hide(); self:LoadRandom(DB().diff, true)
    end)
    p.new:SetPoint("BOTTOMLEFT", 30, 20)
    -- "Close" after a win, "Try Again" (same board) after a loss
    p.ok = IFE.Button(p, 130, 26, "Close", { size = 13 }, function()
        p:Hide()
        if self.g and self.g.done and not self.g.won then self:Retry() end
    end)
    p.ok:SetPoint("BOTTOMRIGHT", -30, 20)
    p:Hide()
    self.summary = p
end

---------------------------------------------------------------------------
-- Keyboard: arrows move a cursor; Space/Enter dig, F flags. Everything else (Escape,
-- chat, movement) still reaches the client.
---------------------------------------------------------------------------
function M:UpdateKeyboardCapture()
    local want = self.frame:IsVisible() and not IFE.InCombat()
    pcall(self.frame.EnableKeyboard, self.frame, want and true or false)
    if want then pcall(self.frame.SetPropagateKeyboardInput, self.frame, true) end
end

local MOVES = { UP = { -1, 0 }, DOWN = { 1, 0 }, LEFT = { 0, -1 }, RIGHT = { 0, 1 } }

function M:OnKey(key)
    local action
    local g = self.g
    if g and not g.done and not self.summary:IsShown() and not IsAltKeyDown() and not IsControlKeyDown() then
        if MOVES[key] then
            action = function() self:MoveCursor(MOVES[key][1], MOVES[key][2]) end
        elseif self.cursor and (key == "SPACE" or key == "ENTER") then
            action = function() self:Click(self.cursor, "LeftButton") end
        elseif self.cursor and key == "F" then
            action = function() self:Click(self.cursor, "RightButton") end
        end
    end
    if IFE.InCombat() then action = nil end -- combat: keys belong to the player, not the game
    if not InCombatLockdown() then pcall(self.frame.SetPropagateKeyboardInput, self.frame, action == nil) end
    if action then action() end
end

function M:MoveCursor(dr, dc)
    local size = SIZES[self.g.diff]
    if not self.cursor then
        self.cursor = math.floor(size.rows / 2) * size.cols + math.floor(size.cols / 2) + 1
    else
        local r = (math.floor((self.cursor - 1) / size.cols) + dr) % size.rows
        local c = ((self.cursor - 1) % size.cols + dc) % size.cols
        self.cursor = r * size.cols + c + 1
    end
    self:PlaceCursor()
end

function M:PlaceCursor()
    local cur = self.cursorFrame
    if self.cursor and self.g and not self.g.done then
        cur:ClearAllPoints()
        cur:SetAllPoints(self.cells[self.cursor])
        cur:Show()
    else
        cur:Hide()
    end
end

---------------------------------------------------------------------------
-- Game state
---------------------------------------------------------------------------
function M:Load(rec)
    self.g = rec
    local size = SIZES[rec.diff]
    self.size, self.nb = size, NBFor(rec.diff)
    self.n = size.rows * size.cols
    self.mine, self.st = {}, {}
    for i = 1, self.n do
        self.mine[i] = rec.mines:byte(i) == 49
        self.st[i] = rec.state:byte(i) - 48
    end
    self:Count()
    self.cursor = nil
    self.summary:Hide()
    self.toast:Hide()
    self:Layout(rec.diff)
    self:Refresh()
end

function M:Count()
    self.adj = {}
    for i = 1, self.n do
        local k = 0
        for _, j in ipairs(self.nb[i]) do if self.mine[j] then k = k + 1 end end
        self.adj[i] = k
    end
end

function M:Save()
    local g = self.g
    local m = {}
    for i = 1, self.n do m[i] = self.mine[i] and 1 or 0 end
    g.mines = table.concat(m)
    g.state = table.concat(self.st)
end

function M:LoadDaily(diff)
    local d = DB()
    local day = IFE.DayNumber()
    local key = "daily_" .. diff
    local rec = d.games[key]
    if not Valid(rec, diff) or rec.mode ~= "daily" or rec.day ~= day or rec.seed ~= DailySeed(diff, day) then
        rec = NewRecord("daily", diff, DailySeed(diff, day), day)
        d.games[key] = rec
    end
    d.mode, d.diff = "daily", diff
    self:Load(rec)
end

function M:LoadRandom(diff, fresh)
    local d = DB()
    local key = "random_" .. diff
    local rec = d.games[key]
    if fresh or not Valid(rec, diff) or rec.mode ~= "random" or rec.done then
        rec = NewRecord("random", diff, math.random(1, 2147483000))
        d.games[key] = rec
    end
    d.mode, d.diff = "random", diff
    self:Load(rec)
end

function M:SetDifficulty(diff)
    if DB().mode == "random" then self:LoadRandom(diff) else self:LoadDaily(diff) end
end

-- Same mines, fresh start (after a loss). Counts as a new game once you dig.
function M:Retry()
    local g = self.g
    if not g then return end
    g.state = string.rep("0", self.n)
    g.time, g.started, g.done, g.won, g.boom, g.newBest = 0, false, false, nil, nil, nil
    g.tries = (g.tries or 1) + 1
    self:Load(g)
end

function M:ToggleFlagMode()
    self.flagMode = not self.flagMode
    self:Refresh()
end

-- First dig: if the clicked cell or any neighbour holds a mine, move those mines elsewhere
-- (deterministically, so a daily stays the same board for the same click).
function M:MakeSafe(i)
    local zone = { [i] = true }
    for _, j in ipairs(self.nb[i]) do zone[j] = true end
    local moving = 0
    for j in pairs(zone) do if self.mine[j] then moving = moving + 1; self.mine[j] = false end end
    if moving == 0 then return end
    local free = {}
    for j = 1, self.n do if not zone[j] and not self.mine[j] then free[#free + 1] = j end end
    local rand = RNG(self.g.seed + i * 977)
    for k = 1, moving do
        local pick = k - 1 + rand(#free - k + 1)
        free[k], free[pick] = free[pick], free[k]
        self.mine[free[k]] = true
    end
    self:Count()
end

function M:Click(i, button, fromMouse)
    local g = self.g
    if g and g.done and fromMouse then self:ShowSummary() return end -- clicking a finished board brings the result back
    if not g or g.done or not i or i > self.n then return end
    if fromMouse then self.cursor = nil end
    local shift = IsShiftKeyDown and IsShiftKeyDown()
    local flag = button == "RightButton" or ((self.flagMode and true or false) ~= (shift and true or false))
    local s = self.st[i]
    if s == OPEN then
        self:Chord(i)
    elseif flag then
        self.st[i] = s == FLAG and HIDDEN or FLAG
        self:Save()
    elseif s == HIDDEN then
        self:Dig(i)
    end
    self:Refresh()
end

function M:Start(i)
    local g = self.g
    self:MakeSafe(i)
    g.started = true
    local st = DB().stats[g.diff]
    st.played = st.played + 1
end

-- reveal from i outwards across empty cells; returns true if a mine was hit
function M:Open(i)
    if self.st[i] ~= HIDDEN then return false end
    if self.mine[i] then return true end
    local stack = { i }
    while #stack > 0 do
        local j = table.remove(stack)
        if self.st[j] == HIDDEN and not self.mine[j] then
            self.st[j] = OPEN
            if self.adj[j] == 0 then
                for _, k in ipairs(self.nb[j]) do
                    if self.st[k] == HIDDEN then stack[#stack + 1] = k end
                end
            end
        end
    end
    return false
end

function M:Dig(i)
    if not self.g.started then self:Start(i) end
    if self:Open(i) then self:Lose(i) return end
    self:Save()
    self:CheckWin()
end

-- clicking an open number whose flags are all placed digs every other neighbour
function M:Chord(i)
    local need = self.adj[i]
    if need == 0 then return end
    local flags, hidden = 0, 0
    for _, j in ipairs(self.nb[i]) do
        if self.st[j] == FLAG then flags = flags + 1 elseif self.st[j] == HIDDEN then hidden = hidden + 1 end
    end
    if flags ~= need or hidden == 0 then return end
    local boom
    for _, j in ipairs(self.nb[i]) do
        if self:Open(j) and not boom then boom = j end
    end
    if boom then self:Lose(boom) return end
    self:Save()
    self:CheckWin()
end

function M:CheckWin()
    local opened = 0
    for i = 1, self.n do if self.st[i] == OPEN then opened = opened + 1 end end
    if opened == self.n - self.size.mines then self:Win() end
end

function M:Finish(won)
    local g = self.g
    g.done, g.won = true, won
    g.time = math.floor(g.time)
    self.cursor = nil
    self:Save()
end

function M:Win()
    local g = self.g
    for i = 1, self.n do if self.mine[i] then self.st[i] = FLAG end end
    self:Finish(true)
    local st = DB().stats[g.diff]
    st.won = st.won + 1
    if g.mode == "daily" then st.daily = st.daily + 1 end
    g.newBest = not st.best or g.time < st.best
    if g.newBest then st.best = g.time end
    if g.mode == "daily" and (not g.bestDaily or g.time < g.bestDaily) then g.bestDaily = g.time end
    if PlaySound and SOUNDKIT and SOUNDKIT.IG_QUEST_LIST_COMPLETE then pcall(PlaySound, SOUNDKIT.IG_QUEST_LIST_COMPLETE, "SFX") end
    self.toast:Show_(g.newBest and "Cleared! A new best time" or "Board cleared!", 2.5)
    self:ShowSummary()
end

function M:Lose(i)
    local g = self.g
    self.st[i] = OPEN
    g.boom = i
    self:Finish(false)
    if PlaySound and SOUNDKIT and SOUNDKIT.IG_QUEST_LOG_ABANDON_QUEST then pcall(PlaySound, SOUNDKIT.IG_QUEST_LOG_ABANDON_QUEST, "SFX") end
    self.toast:Show_("Boom!", 2)
    self:ShowSummary()
end

function M:ShowSummary()
    local g, p = self.g, self.summary
    local st = DB().stats[g.diff]
    p.title:SetText(g.won and "Board Cleared!" or "Boom!")
    p.sub:SetText(self:TitleText())
    p.rows[1]:SetText(g.won and Clock(g.time) or (Clock(g.time) .. " (lost)"))
    p.rows[2]:SetText(st.best and Clock(st.best) or "-")
    p.rows[3]:SetText(st.won .. " of " .. st.played)
    if g.won and g.newBest then p.note:SetText("New best time for " .. DIFF_NAME[g.diff] .. "!")
    elseif g.won then p.note:SetText(DIFF_NAME[g.diff] .. " boards cleared: " .. st.won)
    else p.note:SetText("Try Again replays the same board.") end
    p.ok:SetLabel(g.won and "Close" or "Try Again")
    p:Show()
end

function M:Tick(e)
    local g = self.g
    if not g or g.done or not g.started or not self.frame:IsVisible() then return end
    if e > 1 then e = 1 end -- a long hitch (loading screen) isn't play time
    g.time = g.time + e
    self.tickAcc = self.tickAcc + e
    if self.tickAcc >= 0.2 then
        self.tickAcc = 0
        self.clock.value:SetText(Clock(g.time))
    end
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------
function M:TitleText()
    local g = self.g
    if g.mode == "daily" then return "Daily " .. DIFF_NAME[g.diff] .. "  -  " .. DayLabel(g.day) end
    return "Random " .. DIFF_NAME[g.diff]
end

local function Tile(cell, raised, faceHex)
    if raised then
        IFE.SetColor(cell.hi, C.tileHi); IFE.SetColor(cell.sh, C.tileSh); IFE.SetColor(cell.face, faceHex or C.tileFace)
    else
        IFE.SetColor(cell.hi, faceHex or C.open); IFE.SetColor(cell.sh, faceHex or C.open); IFE.SetColor(cell.face, faceHex or C.open)
    end
end

function M:DrawCell(i)
    local g, cell, s = self.g, self.cells[i], self.st[i]
    local lost = g.done and not g.won
    local icon, cross, text = nil, false, ""
    if s == OPEN then
        if self.mine[i] then
            Tile(cell, false, C.boom); icon = TEX.mine
        else
            Tile(cell, false)
            local a = self.adj[i]
            if a > 0 then text = tostring(a); cell.num:SetTextColor(IFE.Hex(NUM[a])) end
        end
    elseif s == FLAG then
        if lost and not self.mine[i] then
            Tile(cell, false); icon = TEX.mine; cross = true -- a flag where there was no mine
        else
            Tile(cell, true); icon = TEX.flag
        end
    elseif lost and self.mine[i] then
        Tile(cell, false); icon = TEX.mine
    else
        Tile(cell, true)
        if not g.started and i == g.start then icon = TEX.dot end
    end
    cell.num:SetText(text)
    if icon then
        cell.icon:SetTexture(icon)
        if icon == TEX.dot then
            local d = math.floor((self.size.pitch - 1) * 0.36)
            cell.icon:SetSize(d, d); cell.icon:SetVertexColor(IFE.Hex(C.start))
        else
            local d = math.floor((self.size.pitch - 1) * 0.78)
            cell.icon:SetSize(d, d); cell.icon:SetVertexColor(1, 1, 1)
        end
        cell.icon:Show()
    else
        cell.icon:Hide()
    end
    cell.cross:SetShown(cross)
end

function M:FlagsLeft()
    local f = 0
    for i = 1, self.n do if self.st[i] == FLAG then f = f + 1 end end
    return self.size.mines - f
end

function M:Refresh()
    local g = self.g
    if not g then return end
    for i = 1, self.n do self:DrawCell(i) end
    self:PlaceCursor()
    for _, k in ipairs(DIFFS) do
        local b = self.diffBtns[k]
        if k == g.diff then b:LockHighlight(); b:SetStyleColors(nil, "#ffffff")
        else b:UnlockHighlight(); b.fg = T.heading; b.text:SetTextColor(T.heading[1], T.heading[2], T.heading[3]) end
    end
    self.title:SetText(self:TitleText())
    local left = self:FlagsLeft()
    self.counter.value:SetText(left < 0 and ("-" .. string.format("%02d", -left)) or string.format("%03d", left))
    self.clock.value:SetText(Clock(g.time))
    self.flagBtn:SetLabel(self.flagMode and "Flag Mode: On" or "Flag Mode: Off")
    if self.flagMode then self.flagBtn:LockHighlight() else self.flagBtn:UnlockHighlight() end
    self.flagBtn:SetEnabled(not g.done)
    local st = DB().stats[g.diff]
    self.record:SetText(string.format("Best %s     Won %d of %d", st.best and Clock(st.best) or "-", st.won, st.played))
    if g.done and g.won then
        self.info:SetText("Cleared in " .. Clock(g.time) .. ".  Try another with New Board.")
    elseif g.done then
        self.info:SetText("Boom!  Try Again replays this board; New Board deals a fresh one.")
    elseif self.flagMode then
        self.info:SetText("Flag mode: clicks plant flags.  Click an open number to clear around it.")
    elseif not g.started then
        self.info:SetText("Left-click digs, right-click flags.  The first dig is always safe; the gold dot opens an area.")
    else
        self.info:SetText("Left-click digs, right-click flags.  Click a number with all its flags placed to clear around it.")
    end
end

function M:OnShow()
    local d = DB()
    local g = self.g
    if not g then
        if d.mode == "random" then self:LoadRandom(d.diff) else self:LoadDaily(d.diff) end
    elseif g.mode == "daily" and g.day ~= IFE.DayNumber() and (g.done or not g.started) then
        self:LoadDaily(g.diff) -- a new day: move on to today's board
    else
        self:Refresh()
    end
    self:UpdateKeyboardCapture()
end

function M:OnHide()
    pcall(self.frame.EnableKeyboard, self.frame, false)
end

---------------------------------------------------------------------------
IFE:RegisterGame({
    key = "mines",
    title = "Minesweeper",
    accent = "#e0883a",
    description = "Clear the field without setting off a mine. Daily Easy, Medium and Hard boards, plus endless random ones.",
    create = function(f)
        local self = setmetatable({ frame = f }, M)
        self:Build()
        f:HookScript("OnHide", function() self:OnHide() end)
        return self
    end,
    status = function()
        local d = DB()
        local today = IFE.DayNumber()
        local cleared, going = {}, nil
        for _, k in ipairs(DIFFS) do
            local r = d.games["daily_" .. k]
            if type(r) == "table" and r.day == today then
                if r.won then cleared[#cleared + 1] = k
                elseif r.started and not r.done and not going then going = r end
            end
        end
        if #cleared == 3 then return "All three daily boards cleared today" end
        if going then return "Daily " .. DIFF_NAME[going.diff] .. " in progress, " .. Clock(going.time) end
        if #cleared > 0 then
            local r = d.games["daily_" .. cleared[#cleared]]
            return "Daily " .. DIFF_NAME[r.diff] .. ": " .. Clock(r.bestDaily or r.time) .. " (" .. #cleared .. "/3 cleared)"
        end
        return "Today's Easy, Medium and Hard boards await"
    end,
    drawIcon = function(icon)
        local ring = IFE.Rect(icon, "ARTWORK", C.ring, 1, 0)
        ring:SetSize(84, 84); ring:SetPoint("CENTER")
        -- 4x4 corner of a board: open numbers, a flag, hidden tiles and a mine
        local layout = { "1", "1", "h", "h", "1", "F", "2", "h", "1", "2", "M", "h", "", "1", "1", "1" }
        for k = 0, 15 do
            local v = layout[k + 1]
            local x, y = 2 + (k % 4) * 20, -2 - math.floor(k / 4) * 20
            local raised = v == "h" or v == "F"
            local base = IFE.Rect(icon, "ARTWORK", raised and C.tileHi or (v == "M" and C.boom or C.open), 1, 1)
            base:SetSize(19, 19); base:SetPoint("TOPLEFT", x, y)
            if raised then
                local face = IFE.Rect(icon, "ARTWORK", C.tileFace, 1, 2)
                face:SetSize(16, 16); face:SetPoint("TOPLEFT", x + 2, y - 2)
            end
            if v == "F" or v == "M" then
                local t = icon:CreateTexture(nil, "OVERLAY")
                t:SetTexture(v == "F" and TEX.flag or TEX.mine)
                t:SetSize(16, 16); t:SetPoint("CENTER", base, "CENTER", 0, 0)
            elseif v == "1" or v == "2" then
                local t = IFE.Text(icon, 13, NUM[tonumber(v)], IFE.FONT, "OUTLINE")
                t:SetPoint("CENTER", base, "CENTER", 0, 1)
                t:SetText(v)
            end
        end
    end,
})
