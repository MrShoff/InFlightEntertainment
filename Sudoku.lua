-- Sudoku: Easy / Medium / Hard daily puzzles plus unlimited practice puzzles.
-- Competitive-solver controls: Normal / Corner / Centre / Colour input modes (Space cycles;
-- Shift, Ctrl, Ctrl+Shift pick one per entry), multi-cell selection, undo/redo, erase,
-- hints, conflict highlighting, optional "show mistakes", a timer that pauses while the
-- window is hidden, and per-difficulty records. The current puzzle of every slot
-- (daily/practice x difficulty) is kept in IFE.db.sudoku and survives /reload.
local _, IFE = ...
local T = IFE.THEME

local DIFFS = { "easy", "medium", "hard" }
local DIFF_NAME = { easy = "Easy", medium = "Medium", hard = "Hard" }
local DAILY_OFFSET = { easy = 0, medium = 37, hard = 71 }

-- Classic palette: dark slots in gold box lines; givens white, your entries blue,
-- hint-filled cells gold, conflicts red.
local C = {
    boxLine = "#b08a50", thinLine = "#3d3122", cell = "#17120d",
    peer = "#2c2318", same = "#4e3a16", sel = "#1f6478", selNotes = "#7a5212", conflict = "#4f1a13",
    given = "#ffffff", entry = "#79c3ff", hint = "#ffd100", wrong = "#ff5a4a",
    note = "#c4ae86", center = "#f2e6c8", key = "#3a2e22",
}
-- input modes (Space cycles them); the selection colour shows which one is active
local MODES = { "normal", "corner", "center", "color" }
local MODE_NAME = { normal = "Normal", corner = "Corner", center = "Centre", color = "Colour" }
local MODE_SEL = { normal = "#1f6478", corner = "#7a5212", center = "#5b3a7a", color = "#2f6a3a" }
-- cell colours 1-9 for Colour mode
local PALETTE = { "#9a9a9a", "#d9534f", "#e8913a", "#e8d23a", "#5cb85c", "#3ab0b0", "#4a7fd9", "#9a5cd9", "#d95ca8" }

-- held modifiers pick a mode for one entry: Shift = corner, Ctrl = centre, Ctrl+Shift = colour
local function ModifierMode()
    local ctrl = IsControlKeyDown and IsControlKeyDown()
    local shift = IsShiftKeyDown and IsShiftKeyDown()
    if ctrl and shift then return "color" elseif ctrl then return "center" elseif shift then return "corner" end
end
local CELL, THIN, THICK = 48, 1, 3
local BOXW = CELL * 3 + THIN * 2
local GRIDW = BOXW * 3 + THICK * 2
local BOARDW = GRIDW + 18 -- gold outer ring + Classic edge
local UNDO_MAX = 200

-- geometry tables
local ROW, COL, BOX, PEERS = {}, {}, {}, {}
for i = 1, 81 do
    ROW[i] = math.floor((i - 1) / 9) + 1
    COL[i] = (i - 1) % 9 + 1
    BOX[i] = math.floor((ROW[i] - 1) / 3) * 3 + math.floor((COL[i] - 1) / 3) + 1
end
for i = 1, 81 do
    local p = {}
    for j = 1, 81 do
        if j ~= i and (ROW[j] == ROW[i] or COL[j] == COL[i] or BOX[j] == BOX[i]) then p[#p + 1] = j end
    end
    PEERS[i] = p
end
local function IsPeer(i, j) return ROW[i] == ROW[j] or COL[i] == COL[j] or BOX[i] == BOX[j] end

local function Clock(s)
    s = math.floor(s or 0)
    if s >= 3600 then return string.format("%d:%02d:%02d", math.floor(s / 3600), math.floor(s / 60) % 60, s % 60) end
    return string.format("%d:%02d", math.floor(s / 60), s % 60)
end

local function List(diff)
    local P = InFlightEntertainment_SudokuPuzzles
    return P and P[diff] or {}
end

local function DailyIndex(diff, day)
    local n = #List(diff)
    if n == 0 then return nil end
    return (day + DAILY_OFFSET[diff]) % n + 1
end

local function DayLabel(day)
    local t = day * 86400 + 43200
    return date("%b ", t) .. tonumber(date("%d", t))
end

local function DB()
    local d = IFE.db.sudoku
    if type(d.games) ~= "table" then d.games = {} end
    if type(d.stats) ~= "table" then d.stats = {} end
    for _, k in ipairs(DIFFS) do
        if type(d.stats[k]) ~= "table" then d.stats[k] = { solved = 0, daily = 0 } end
    end
    if d.showMistakes == nil then d.showMistakes = false end
    if not DIFF_NAME[d.diff or ""] then d.diff = "easy" end
    if d.mode ~= "daily" and d.mode ~= "practice" then d.mode = "daily" end
    return d
end

local function NewRecord(mode, diff, idx, day)
    local e = List(diff)[idx]
    return { mode = mode, diff = diff, idx = idx, day = day, cells = e:sub(1, 81),
        notes = {}, center = {}, color = {}, locked = {}, time = 0, mistakes = 0, hints = 0, done = false }
end

-- a saved record still matches the puzzle bank (it may have been regenerated)
local function Valid(rec, diff)
    if type(rec) ~= "table" or rec.diff ~= diff or type(rec.idx) ~= "number" then return false end
    local e = List(diff)[rec.idx]
    if not e or type(rec.cells) ~= "string" or #rec.cells ~= 81 or not rec.cells:match("^%d+$") then return false end
    for i = 1, 81 do
        local g = e:sub(i, i)
        if g ~= "0" and rec.cells:sub(i, i) ~= g then return false end
    end
    if type(rec.notes) ~= "table" then rec.notes = {} end
    if type(rec.center) ~= "table" then rec.center = {} end
    if type(rec.color) ~= "table" then rec.color = {} end
    if type(rec.locked) ~= "table" then rec.locked = {} end
    rec.time, rec.mistakes, rec.hints = tonumber(rec.time) or 0, tonumber(rec.mistakes) or 0, tonumber(rec.hints) or 0
    return true
end

local S = {}
S.__index = S

---------------------------------------------------------------------------
-- Construction
---------------------------------------------------------------------------
function S:Build()
    local f = self.frame

    -- top bar: difficulty tabs | puzzle title | daily / new puzzle
    self.diffBtns = {}
    for n, k in ipairs(DIFFS) do
        local b = IFE.Button(f, 74, 22, DIFF_NAME[k], { size = 12 }, function() self:SetDifficulty(k) end)
        b:SetPoint("TOPLEFT", (n - 1) * 78, -3)
        IFE.Tooltip(b, DIFF_NAME[k], k == "easy" and "Solvable with singles alone." or
            k == "medium" and "Needs pairs and pointing / box-line reductions." or
            "Needs triples, X-wings, XY-wings and friends. Never needs guessing.")
        self.diffBtns[k] = b
    end
    self.newBtn = IFE.Button(f, 100, 22, "New Puzzle", { size = 12 }, function() self:LoadPractice(DB().diff, true) end)
    self.newBtn:SetPoint("TOPRIGHT", -2, -3)
    IFE.Tooltip(self.newBtn, "New Puzzle", "Start a random practice puzzle at this difficulty.")
    self.dailyBtn = IFE.Button(f, 100, 22, "Daily Puzzle", { size = 12 }, function() self:LoadDaily(DB().diff) end)
    self.dailyBtn:SetPoint("RIGHT", self.newBtn, "LEFT", -4, 0)
    IFE.Tooltip(self.dailyBtn, "Daily Puzzle", "Today's puzzle at this difficulty. A new one every day.")
    self.title = IFE.Label(f, "GameFontNormalLarge", "heading")
    self.title:SetPoint("TOP", 18, -6)
    local sep = IFE.Divider(f, "BORDER")
    sep:SetPoint("TOPLEFT", 0, -30); sep:SetPoint("TOPRIGHT", 0, -30)

    -- board: Classic edge around gold box lines, dark cells
    local board = CreateFrame("Frame", nil, f)
    board:SetSize(BOARDW, BOARDW)
    board:SetPoint("TOPLEFT", 0, -38)
    IFE.Edge(board, T.edge, 16)
    local ring = IFE.Rect(board, "BACKGROUND", C.boxLine)
    ring:SetPoint("TOPLEFT", 6, -6); ring:SetPoint("BOTTOMRIGHT", -6, 6)
    self.board = board
    local grid = CreateFrame("Frame", nil, board)
    grid:SetSize(GRIDW, GRIDW)
    grid:SetPoint("CENTER")
    for b = 0, 8 do
        local t = IFE.Rect(grid, "BORDER", C.thinLine)
        t:SetSize(BOXW, BOXW)
        t:SetPoint("TOPLEFT", (b % 3) * (BOXW + THICK), -math.floor(b / 3) * (BOXW + THICK))
    end
    self.cells = {}
    for i = 1, 81 do
        local r, c = ROW[i] - 1, COL[i] - 1
        local cell = CreateFrame("Button", nil, grid)
        cell:SetSize(CELL, CELL)
        cell:SetPoint("TOPLEFT", math.floor(c / 3) * (BOXW + THICK) + (c % 3) * (CELL + THIN),
            -(math.floor(r / 3) * (BOXW + THICK) + (r % 3) * (CELL + THIN)))
        cell.bg = IFE.Rect(cell, "BACKGROUND", C.cell)
        cell.bg:SetAllPoints()
        -- Colour mode tint, inset so the selection colour still shows as a ring around it
        cell.tint = IFE.Rect(cell, "BORDER", "#ffffff", 0.45)
        cell.tint:SetPoint("TOPLEFT", 3, -3); cell.tint:SetPoint("BOTTOMRIGHT", -3, 3)
        cell.tint:Hide()
        local hl = IFE.Rect(cell, "HIGHLIGHT", "#ffffff", 0.07)
        hl:SetAllPoints()
        cell.digit = IFE.Text(cell, 26, C.given, IFE.FONT, "OUTLINE")
        cell.digit:SetPoint("CENTER", 0, 1)
        cell.notes = {}
        for d = 1, 9 do
            local n = IFE.Text(cell, 11, C.note, IFE.FONT_PLAIN)
            n:SetPoint("CENTER", ((d - 1) % 3 - 1) * 15, -(math.floor((d - 1) / 3) - 1) * 14)
            cell.notes[d] = n
        end
        -- centre notes: the cell's full candidate list (e.g. a hidden pair narrowed to a naked pair)
        cell.center = IFE.Text(cell, 12, C.center, IFE.FONT_PLAIN)
        cell.center:SetPoint("CENTER", 0, 0)
        -- click selects; drag, Ctrl+click or Shift+click selects several cells
        cell:SetScript("OnMouseDown", function(_, btn) if btn == "LeftButton" then self:CellDown(i) end end)
        cell:SetScript("OnEnter", function() self:CellEnter(i) end)
        cell:SetScript("OnClick", function() self:CellClick(i) end)
        self.cells[i] = cell
    end

    self.info = IFE.Label(f, "GameFontHighlightSmall", "muted")
    self.info:SetPoint("TOP", board, "BOTTOM", 0, -10)

    self:BuildSide()

    self.toast = IFE.Toast(f)
    self.toast:SetPoint("TOP", board, "TOP", 0, -8)

    self:BuildSummary()

    -- timer (OnUpdate only runs while the window is shown, so it pauses when hidden)
    local ticker = CreateFrame("Frame", nil, f)
    ticker:SetScript("OnUpdate", function(_, e) self:Tick(e) end)
    self.tickAcc = 0

    -- physical keyboard
    f:SetScript("OnKeyDown", function(_, key) self:OnKey(key) end)
    local ev = CreateFrame("Frame", nil, f)
    ev:RegisterEvent("PLAYER_REGEN_DISABLED")
    ev:RegisterEvent("PLAYER_REGEN_ENABLED")
    ev:SetScript("OnEvent", function(_, event)
        IFE.NoteCombatEvent(event)
        self:UpdateKeyboardCapture()
    end)
end

function S:BuildSide()
    local f = self.frame
    local side = CreateFrame("Frame", nil, f)
    side:SetPoint("TOPLEFT", self.board, "TOPRIGHT", 10, 0)
    side:SetSize(676 - BOARDW - 10, BOARDW)
    IFE.Skin(side, "panel")
    self.side = side

    local tl = IFE.Label(side, "GameFontNormal", "heading")
    tl:SetPoint("TOP", 0, -16)
    tl:SetText("Time")
    self.timer = IFE.Label(side, "GameFontHighlightHuge")
    self.timer:SetPoint("TOP", 0, -34)
    self.counts = IFE.Label(side, "GameFontHighlightSmall", "muted")
    self.counts:SetPoint("TOP", 0, -68)
    local d1 = IFE.Divider(side)
    d1:SetPoint("TOPLEFT", 14, -88); d1:SetPoint("TOPRIGHT", -14, -88)

    -- number pad
    local KW, KH, KG = 54, 44, 6
    local pad = CreateFrame("Frame", nil, side)
    pad:SetSize(3 * KW + 2 * KG, 3 * KH + 2 * KG)
    pad:SetPoint("TOP", 0, -98)
    self.pad = {}
    for d = 1, 9 do
        local b = IFE.Button(pad, KW, KH, tostring(d), { kind = "key", bg = C.key, fg = "#ffffff", size = 20 }, function()
            self:Input(d, ModifierMode())
        end)
        b:SetPoint("TOPLEFT", ((d - 1) % 3) * (KW + KG), -math.floor((d - 1) / 3) * (KH + KG))
        b.count = IFE.Text(b, 10, C.note, IFE.FONT_PLAIN)
        b.count:SetPoint("BOTTOMRIGHT", -6, 5)
        b.swatch = IFE.Rect(b, "ARTWORK", PALETTE[d], 0.85)
        b.swatch:SetPoint("TOPLEFT", 7, -7); b.swatch:SetPoint("BOTTOMRIGHT", -7, 7)
        b.swatch:Hide()
        self.pad[d] = b
    end

    -- tools
    local TW = (pad:GetWidth() - 6) / 2
    local function tool(label, col, row, fn, tip, w)
        local b = IFE.Button(side, w or TW, 24, label, { size = 12 }, fn)
        b:SetPoint("TOPLEFT", pad, "BOTTOMLEFT", col * (TW + 6), -12 - row * 30)
        IFE.Tooltip(b, tip[1], tip[2])
        return b
    end
    self.undoBtn = tool("Undo", 0, 0, function() self:Undo() end, { "Undo", "Take back your last move (Ctrl+Z)." })
    self.redoBtn = tool("Redo", 1, 0, function() self:Redo() end, { "Redo", "Put back a move you undid (Ctrl+Y or Ctrl+Shift+Z)." })
    self.eraseBtn = tool("Erase", 0, 1, function() self:Erase() end,
        { "Erase", "Clear the selected cells (Backspace, Delete or 0): digits first, then notes, then colours." })
    self.hintBtn = tool("Hint", 1, 1, function() self:Hint() end, { "Hint", "Reveal the selected cell. Hints are counted, and a hinted solve doesn't set a best time." })
    self.modeBtn = tool("Mode: Normal", 0, 2, function() self:CycleMode() end, { "Input mode (Space)",
        "Normal: digits are answers.\nCorner: small pencil marks.\nCentre: a cell's exact candidates, e.g. a hidden pair narrowed to a naked pair.\nColour: 1-9 tint the selected cells.\n\n" ..
        "Hold Shift for corner, Ctrl for centre, Ctrl+Shift for colour, whatever the mode. N switches between Normal and Corner.\n\n" ..
        "Select several cells by dragging, Ctrl+click or Shift+click, or Ctrl/Shift+arrows." }, pad:GetWidth())

    self.mistakeBox = IFE.Check(side, "Show mistakes", function() return DB().showMistakes end, function()
        local d = DB(); d.showMistakes = not d.showMistakes
        self:Refresh()
    end)
    self.mistakeBox:SetPoint("TOPLEFT", pad, "BOTTOMLEFT", 0, -102)
    IFE.Tooltip(self.mistakeBox, "Show mistakes", "When checked, a wrong digit turns red as soon as you place it. Clashing digits are always red.")

    local d2 = IFE.Divider(side)
    d2:SetPoint("TOPLEFT", 14, -380); d2:SetPoint("TOPRIGHT", -14, -380)
    self.recTitle = IFE.Label(side, "GameFontNormal", "heading")
    self.recTitle:SetPoint("TOP", 0, -390)
    self.recLine1 = IFE.Label(side, "GameFontHighlightSmall")
    self.recLine1:SetPoint("TOP", 0, -410)
    self.recLine2 = IFE.Label(side, "GameFontHighlightSmall", "muted")
    self.recLine2:SetPoint("TOP", 0, -428)
end

function S:BuildSummary()
    local p = CreateFrame("Frame", nil, self.frame)
    p:SetSize(330, 250)
    p:SetPoint("CENTER", self.board, "CENTER", 0, 0)
    p:SetFrameLevel(self.frame:GetFrameLevel() + 30)
    p:EnableMouse(true)
    IFE.Skin(p, "window")
    local close = IFE.CloseButton(p, function() p:Hide() end)
    close:SetPoint("TOPRIGHT", -4, -4)
    p.title = IFE.Label(p, "GameFontNormalHuge", "heading")
    p.title:SetPoint("TOP", 0, -24)
    p.title:SetText("Puzzle Solved!")
    p.sub = IFE.Label(p, "GameFontHighlight", "muted")
    p.sub:SetPoint("TOP", p.title, "BOTTOM", 0, -6)
    local rule = IFE.Divider(p)
    rule:SetPoint("TOPLEFT", 30, -78); rule:SetPoint("TOPRIGHT", -30, -78)
    p.rows = {}
    local names = { "Time", "Mistakes", "Hints", "Best time" }
    for n, name in ipairs(names) do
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
    p.new = IFE.Button(p, 130, 26, "New Puzzle", { size = 13 }, function()
        p:Hide(); self:LoadPractice(DB().diff, true)
    end)
    p.new:SetPoint("BOTTOMLEFT", 30, 20)
    p.ok = IFE.Button(p, 130, 26, "Close", { size = 13 }, function() p:Hide() end)
    p.ok:SetPoint("BOTTOMRIGHT", -30, 20)
    p:Hide()
    self.summary = p
end

---------------------------------------------------------------------------
-- Keyboard (the usual competitive-solver keys): 1-9 / numpad enter in the current mode
-- (Shift corner, Ctrl centre, Ctrl+Shift colour); Backspace/Delete/0 clear; arrows or
-- WASD move (Ctrl/Shift extend the selection); Space cycles modes, N toggles corner;
-- Ctrl+Z undo, Ctrl+Y / Ctrl+Shift+Z redo. These go to the game while it's open;
-- everything else (Escape, chat, bindings) still reaches the client.
---------------------------------------------------------------------------
function S:UpdateKeyboardCapture()
    local want = self.frame:IsVisible() and not IFE.InCombat()
    pcall(self.frame.EnableKeyboard, self.frame, want and true or false)
    if want then pcall(self.frame.SetPropagateKeyboardInput, self.frame, true) end
end

local MOVES = { UP = { -1, 0 }, DOWN = { 1, 0 }, LEFT = { 0, -1 }, RIGHT = { 0, 1 },
    W = { -1, 0 }, S = { 1, 0 }, A = { 0, -1 }, D = { 0, 1 } }

function S:OnKey(key)
    local action
    local g = self.g
    if g and not g.done and not self.summary:IsShown() and not IsAltKeyDown() then
        local ctrl = IsControlKeyDown()
        local shift = IsShiftKeyDown and IsShiftKeyDown()
        local d = key:match("^NUMPAD(%d)$") or key:match("^(%d)$")
        if ctrl and key == "Z" then
            action = shift and function() self:Redo() end or function() self:Undo() end
        elseif ctrl and key == "Y" then
            action = function() self:Redo() end
        elseif d and self.sel then
            d = tonumber(d)
            if d == 0 then action = function() self:Erase() end
            else
                local how = ModifierMode()
                action = function() self:Input(d, how) end
            end
        elseif (key == "BACKSPACE" or key == "DELETE") and self.sel then
            action = function() self:Erase() end
        elseif MOVES[key] then
            local extend = ctrl or shift
            action = function() self:Move(MOVES[key][1], MOVES[key][2], extend) end
        elseif key == "SPACE" and not ctrl then
            action = function() self:CycleMode() end
        elseif key == "N" and not ctrl then
            action = function() self:ToggleNotes() end
        end
    end
    if IFE.InCombat() then action = nil end -- combat: keys belong to the player, not the game
    if not InCombatLockdown() then pcall(self.frame.SetPropagateKeyboardInput, self.frame, action == nil) end
    if action then action() end
end

---------------------------------------------------------------------------
-- Game state
---------------------------------------------------------------------------
function S:Fixed(i) return self.puz[i] ~= 0 or self.g.locked[i] == true end

-- notes are saved as digit strings per cell ("27"): g.notes = corner marks, g.center = centre marks
local function MarkHas(t, i, d)
    local s = t[i]
    return type(s) == "string" and s:find(tostring(d), 1, true) ~= nil
end

local function MarkSet(t, i, d, on)
    local s = ""
    for k = 1, 9 do
        local has = (k == d) and on or (k ~= d and MarkHas(t, i, k))
        if has then s = s .. k end
    end
    t[i] = s ~= "" and s or nil
end

function S:HasNote(i, d) return MarkHas(self.g.notes, i, d) end
function S:SetNote(i, d, on) MarkSet(self.g.notes, i, d, on) end
function S:HasCenter(i, d) return MarkHas(self.g.center, i, d) end
function S:SetCenter(i, d, on) MarkSet(self.g.center, i, d, on) end

function S:SaveCells()
    self.g.cells = table.concat(self.v)
    self.g.started = true
end

-- one undo step = the before-state of every cell it touched: { i, digit, corner, centre, colour }
function S:Snap(i)
    local g = self.g
    return { i, self.v[i], g.notes[i], g.center[i], g.color[i] }
end

function S:Restore(c)
    local i, g = c[1], self.g
    if not self:Fixed(i) then -- a hint may have locked the cell since
        self.v[i] = c[2]
        g.notes[i], g.center[i] = c[3], c[4]
    end
    g.color[i] = c[5] -- colours work on any cell
end

function S:Push(changes)
    local u = self.undo
    u[#u + 1] = changes
    if #u > UNDO_MAX then table.remove(u, 1) end
    self.redo = {} -- a new move ends the redo chain
end

function S:Load(rec)
    self.g = rec
    local e = List(rec.diff)[rec.idx]
    self.puz, self.sol, self.v = {}, {}, {}
    for i = 1, 81 do
        self.puz[i] = tonumber(e:sub(i, i))
        self.sol[i] = tonumber(e:sub(81 + i, 81 + i))
        self.v[i] = tonumber(rec.cells:sub(i, i))
    end
    self.undo, self.redo = {}, {}
    self.sel, self.selSet = nil, {}
    self.mode = self.mode or "normal"
    self.summary:Hide()
    self.toast:Hide()
    self:Refresh()
end

function S:LoadDaily(diff)
    local d = DB()
    local day = IFE.DayNumber()
    local idx = DailyIndex(diff, day)
    if not idx then return end
    local key = "daily_" .. diff
    local rec = d.games[key]
    -- Keep today's record even if the bank grew and today's index moved: it still
    -- validates against its own saved idx, and replacing it would lose progress.
    if not Valid(rec, diff) or rec.day ~= day then
        rec = NewRecord("daily", diff, idx, day)
        d.games[key] = rec
    end
    d.mode, d.diff = "daily", diff
    self:Load(rec)
end

function S:LoadPractice(diff, fresh)
    local d = DB()
    local list = List(diff)
    if #list == 0 then return end
    local key = "practice_" .. diff
    local rec = d.games[key]
    if fresh or not Valid(rec, diff) or rec.done then
        local avoid = { [DailyIndex(diff, IFE.DayNumber())] = true }
        if rec and rec.idx then avoid[rec.idx] = true end
        local idx
        for _ = 1, 20 do
            idx = math.random(#list)
            if not avoid[idx] then break end
        end
        rec = NewRecord("practice", diff, idx)
        d.games[key] = rec
    end
    d.mode, d.diff = "practice", diff
    self:Load(rec)
end

function S:SetDifficulty(diff)
    if DB().mode == "practice" then self:LoadPractice(diff) else self:LoadDaily(diff) end
end

function S:IsSolved()
    for i = 1, 81 do if self.v[i] ~= self.sol[i] then return false end end
    return true
end

function S:Conflicts()
    local bad = {}
    for i = 1, 81 do
        local v = self.v[i]
        if v ~= 0 then
            for _, j in ipairs(PEERS[i]) do
                if self.v[j] == v then bad[i] = true; break end
            end
        end
    end
    return bad
end

---------------------------------------------------------------------------
-- Player actions
---------------------------------------------------------------------------
-- Selection: self.sel is the cursor, self.selSet every selected cell (the cursor included).
function S:Select(i, add)
    if not self.g or self.g.done then return end
    if add then
        if self.selSet[i] and i ~= self.sel then -- Ctrl/Shift+click a selected cell: deselect it
            self.selSet[i] = nil
            self:Refresh()
            return false
        end
        self.selSet[i] = true
    else
        self.selSet = { [i] = true }
    end
    self.sel = i
    self:Refresh()
    return true
end

function S:Selected()
    local out = {}
    for i = 1, 81 do if self.selSet[i] then out[#out + 1] = i end end
    return out
end

local function AddKey()
    return (IsControlKeyDown and IsControlKeyDown()) or (IsShiftKeyDown and IsShiftKeyDown()) or false
end

-- mouse: press selects (Ctrl/Shift add), dragging over cells adds them; OnClick is the
-- fallback for clicks that didn't come with a mouse-down (keyboard-driven clicks)
function S:CellDown(i)
    self.downAt = i
    self.dragging = self:Select(i, AddKey()) ~= false
end

function S:CellEnter(i)
    if not self.dragging then return end
    if not (IsMouseButtonDown and IsMouseButtonDown("LeftButton")) then self.dragging = false; return end
    if not self.selSet[i] and self.g and not self.g.done then
        self.selSet[i] = true
        self.sel = i
        self:Refresh()
    end
end

function S:CellClick(i)
    local handled = self.downAt == i
    self.downAt, self.dragging = nil, false
    if not handled then self:Select(i, AddKey()) end
end

function S:Move(dr, dc, extend)
    local i
    if not self.sel then i = 41 else
        local r, c = (ROW[self.sel] - 1 + dr) % 9, (COL[self.sel] - 1 + dc) % 9
        i = r * 9 + c + 1
    end
    if extend then self.selSet[i] = true else self.selSet = { [i] = true } end
    self.sel = i
    self:Refresh()
end

function S:SetMode(mode)
    self.mode = mode
    self:Refresh()
end

function S:CycleMode()
    for n, m in ipairs(MODES) do
        if m == self.mode then return self:SetMode(MODES[n % #MODES + 1]) end
    end
    self:SetMode("normal")
end

-- N: the classic pencil toggle, Normal <-> Corner
function S:ToggleNotes()
    self:SetMode(self.mode == "corner" and "normal" or "corner")
end

-- Enter digit d into every selected cell. how: "normal" / "corner" / "center" / "color",
-- or nil for the current mode. Notes and colours toggle: if every target already has
-- the mark it's removed, otherwise it's added to all of them.
function S:Input(d, how)
    local g = self.g
    if g and not g.done and not self.sel then self.toast:Show_("Select a cell first", 1.2); return end
    if not g or g.done or not self.sel then return end
    local mode = how or self.mode
    local cells = self:Selected()

    if mode == "color" then
        local all = true
        for _, i in ipairs(cells) do if g.color[i] ~= d then all = false end end
        local ch = {}
        for _, i in ipairs(cells) do ch[#ch + 1] = self:Snap(i) end
        self:Push(ch)
        for _, i in ipairs(cells) do g.color[i] = (not all) and d or nil end
        g.started = true
        self:Refresh()
        return
    end

    local edit = {}
    for _, i in ipairs(cells) do if not self:Fixed(i) then edit[#edit + 1] = i end end
    if #edit == 0 then return end

    if mode == "corner" or mode == "center" then
        local open = {}
        for _, i in ipairs(edit) do if self.v[i] == 0 then open[#open + 1] = i end end -- notes only go in empty cells
        if #open == 0 then return end
        local has = mode == "corner" and self.HasNote or self.HasCenter
        local set = mode == "corner" and self.SetNote or self.SetCenter
        local all = true
        for _, i in ipairs(open) do if not has(self, i, d) then all = false end end
        local ch = {}
        for _, i in ipairs(open) do ch[#ch + 1] = self:Snap(i) end
        self:Push(ch)
        for _, i in ipairs(open) do set(self, i, d, not all) end
        g.started = true
        self:Refresh()
        return
    end

    -- normal: place the digit (typing the same digit again clears it)
    local same = true
    for _, i in ipairs(edit) do if self.v[i] ~= d then same = false end end
    local touched, ch = {}, {}
    local function snap(j) if not touched[j] then touched[j] = true; ch[#ch + 1] = self:Snap(j) end end
    for _, i in ipairs(edit) do snap(i) end
    if same then
        self:Push(ch)
        for _, i in ipairs(edit) do self.v[i] = 0 end
        self:SaveCells()
        self:Refresh()
        return
    end
    for _, i in ipairs(edit) do
        for _, j in ipairs(PEERS[i]) do
            if self:HasNote(j, d) or self:HasCenter(j, d) then snap(j) end
        end
    end
    self:Push(ch)
    for _, i in ipairs(edit) do
        if self.v[i] ~= d and d ~= self.sol[i] then g.mistakes = g.mistakes + 1 end
        self.v[i] = d
        g.notes[i], g.center[i] = nil, nil
        for _, j in ipairs(PEERS[i]) do self:SetNote(j, d, false); self:SetCenter(j, d, false) end
    end
    self:SaveCells()
    self:Refresh()
    if self:IsSolved() then self:Complete() end
end

-- Clear the selected cells: digits first; then notes (Corner/Centre mode clear their own
-- kind first, Normal clears both); then colours. Colour mode clears colours.
function S:Erase()
    local g = self.g
    if not g or g.done or not self.sel then return end
    local cells = self:Selected()
    local edit = {}
    for _, i in ipairs(cells) do if not self:Fixed(i) then edit[#edit + 1] = i end end
    local function any(list, f) for _, i in ipairs(list) do if f(i) then return true end end return false end
    local mode, kind = self.mode
    if mode == "color" then kind = "color"
    elseif any(edit, function(i) return self.v[i] ~= 0 end) then kind = "digit"
    elseif mode == "corner" and any(edit, function(i) return g.notes[i] end) then kind = "corner"
    elseif mode == "center" and any(edit, function(i) return g.center[i] end) then kind = "center"
    elseif any(edit, function(i) return g.notes[i] or g.center[i] end) then kind = "notes"
    else kind = "color" end
    local targets = kind == "color" and cells or edit
    if kind == "color" and not any(cells, function(i) return g.color[i] end) then return end
    local ch = {}
    for _, i in ipairs(targets) do ch[#ch + 1] = self:Snap(i) end
    self:Push(ch)
    for _, i in ipairs(targets) do
        if kind == "digit" then self.v[i] = 0
        elseif kind == "corner" then g.notes[i] = nil
        elseif kind == "center" then g.center[i] = nil
        elseif kind == "notes" then g.notes[i], g.center[i] = nil, nil
        else g.color[i] = nil end
    end
    if kind == "digit" then self:SaveCells() end
    self:Refresh()
end

function S:Step(from, to, empty)
    local g = self.g
    if not g or g.done then return end
    local changes = table.remove(from)
    if not changes then self.toast:Show_(empty, 1.2); return end
    local back = {}
    for _, c in ipairs(changes) do back[#back + 1] = self:Snap(c[1]) end
    for _, c in ipairs(changes) do self:Restore(c) end
    to[#to + 1] = back
    if #to > UNDO_MAX then table.remove(to, 1) end
    self.sel = changes[1][1]
    self.selSet = { [self.sel] = true }
    self:SaveCells()
    self:Refresh()
    if self:IsSolved() then self:Complete() end
end

function S:Undo() self:Step(self.undo, self.redo, "Nothing to undo") end
function S:Redo() self:Step(self.redo, self.undo, "Nothing to redo") end

function S:Hint()
    local g = self.g
    if not g or g.done then return end
    local i = self.sel
    if not i or self:Fixed(i) or self.v[i] == self.sol[i] then
        i = nil
        local start = self.sel or 0
        for k = 1, 81 do
            local j = (start + k - 1) % 81 + 1
            if not self:Fixed(j) and self.v[j] ~= self.sol[j] then i = j; break end
        end
    end
    if not i then return end
    local d = self.sol[i]
    self.v[i] = d
    g.notes[i], g.center[i] = nil, nil
    g.locked[i] = true
    for _, j in ipairs(PEERS[i]) do self:SetNote(j, d, false); self:SetCenter(j, d, false) end
    g.hints = g.hints + 1
    self.sel, self.selSet = i, { [i] = true }
    self:SaveCells()
    self:Refresh()
    if self:IsSolved() then self:Complete() end
end

function S:Complete()
    local g = self.g
    g.done = true
    g.time = math.floor(g.time)
    self.sel, self.selSet = nil, {}
    local st = DB().stats[g.diff]
    st.solved = (st.solved or 0) + 1
    if g.mode == "daily" then
        -- one daily per difficulty per day, even if today's record was replaced and solved again
        local day = tonumber(g.day) or IFE.DayNumber()
        if tonumber(st.lastDailyDay) ~= day then
            st.daily = (tonumber(st.daily) or 0) + 1
            st.lastDailyDay = day
        end
    end
    local best = false
    if g.hints == 0 and (not st.best or g.time < st.best) then st.best = g.time; best = true end
    g.newBest = best
    self:Refresh()
    self.toast:Show_(best and "Solved! A new best time" or "Solved!", 2.5)
    self:ShowSummary()
end

function S:ShowSummary()
    local g, p = self.g, self.summary
    local st = DB().stats[g.diff]
    p.sub:SetText(self:TitleText())
    p.rows[1]:SetText(Clock(g.time))
    p.rows[2]:SetText(tostring(g.mistakes))
    p.rows[3]:SetText(tostring(g.hints))
    p.rows[4]:SetText(st.best and Clock(st.best) or "-")
    if g.newBest then p.note:SetText("New best time for " .. DIFF_NAME[g.diff] .. "!")
    elseif g.hints > 0 then p.note:SetText("Hinted solves don't count toward the best time.")
    else p.note:SetText(DIFF_NAME[g.diff] .. " puzzles solved: " .. st.solved) end
    p:Show()
end

function S:Tick(e)
    local g = self.g
    if not g or g.done or not self.frame:IsVisible() then return end
    if e > 1 then e = 1 end -- a long hitch (loading screen) isn't play time
    g.time = g.time + e
    self.tickAcc = self.tickAcc + e
    if self.tickAcc >= 0.2 then
        self.tickAcc = 0
        self.timer:SetText(Clock(g.time))
    end
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------
function S:TitleText()
    local g = self.g
    if g.mode == "daily" then return "Daily " .. DIFF_NAME[g.diff] .. "  -  " .. DayLabel(g.day) end
    return "Practice " .. DIFF_NAME[g.diff] .. "  #" .. g.idx
end

-- centre notes: one line up to four digits, two lines beyond; the selected digit is gold
local function CenterText(s, selV)
    local out = {}
    for k = 1, #s do
        local ch = s:sub(k, k)
        if tonumber(ch) == selV then ch = "|cff" .. C.hint:sub(2) .. ch .. "|r" end
        out[#out + 1] = ch
        if #s > 4 and k == math.ceil(#s / 2) then out[#out + 1] = "\n" end
    end
    return table.concat(out)
end

function S:Refresh()
    local g = self.g
    if not g then return end
    local d = DB()
    local sel = self.sel
    local selV = sel and self.v[sel] or 0
    local bad = self:Conflicts()
    local showM = d.showMistakes
    local placed = { 0, 0, 0, 0, 0, 0, 0, 0, 0 }
    local nSel = 0
    for _ in pairs(self.selSet) do nSel = nSel + 1 end
    local single = nSel <= 1 -- row/column/box shading only for a single cursor
    for i = 1, 81 do
        local cell, v = self.cells[i], self.v[i]
        local bg = C.cell
        if sel then
            if self.selSet[i] then bg = MODE_SEL[self.mode] -- the selection colour shows the input mode
            elseif selV ~= 0 and v == selV then bg = C.same
            elseif single and IsPeer(i, sel) then bg = C.peer end
        end
        if bad[i] and not self.selSet[i] then bg = C.conflict end
        IFE.SetColor(cell.bg, bg)
        local tint = g.color[i] and PALETTE[g.color[i]]
        if tint then IFE.SetColor(cell.tint, tint, 0.45); cell.tint:Show() else cell.tint:Hide() end
        if v ~= 0 then
            placed[v] = placed[v] + 1
            local col
            if self.puz[i] ~= 0 then col = bad[i] and C.wrong or C.given
            elseif g.locked[i] then col = C.hint
            elseif bad[i] or (showM and v ~= self.sol[i]) then col = C.wrong
            else col = C.entry end
            cell.digit:SetText(tostring(v))
            cell.digit:SetTextColor(IFE.Hex(col))
            for n = 1, 9 do cell.notes[n]:SetText("") end
            cell.center:SetText("")
        else
            cell.digit:SetText("")
            local cs = g.center[i]
            cell.center:SetText(cs and CenterText(cs, selV) or "")
            for n = 1, 9 do -- a cell's centre notes replace its corner notes on screen (both are kept)
                local on = not cs and self:HasNote(i, n)
                cell.notes[n]:SetText(on and tostring(n) or "")
                if on then cell.notes[n]:SetTextColor(IFE.Hex(n == selV and C.hint or C.note)) end
            end
        end
    end
    for n = 1, 9 do
        local b, left = self.pad[n], 9 - placed[n]
        local colorMode = self.mode == "color"
        b.count:SetText((left > 0 and not colorMode) and tostring(left) or "")
        b:SetAlpha((left > 0 or colorMode) and 1 or 0.45)
        b:SetStyleColors(nil, self.mode == "corner" and C.note or self.mode == "center" and C.center or "#ffffff")
        if colorMode then b.swatch:Show() else b.swatch:Hide() end
    end
    for _, k in ipairs(DIFFS) do
        local b = self.diffBtns[k]
        if k == g.diff then b:LockHighlight(); b:SetStyleColors(nil, "#ffffff")
        else b:UnlockHighlight(); b.fg = T.heading; b.text:SetTextColor(T.heading[1], T.heading[2], T.heading[3]) end
    end
    self.modeBtn:SetLabel("Mode: " .. MODE_NAME[self.mode])
    if self.mode ~= "normal" then self.modeBtn:LockHighlight() else self.modeBtn:UnlockHighlight() end
    self.title:SetText(self:TitleText())
    self.timer:SetText(Clock(g.time))
    self.counts:SetText("Mistakes " .. g.mistakes .. "     Hints " .. g.hints)
    local st = d.stats[g.diff]
    self.recTitle:SetText(DIFF_NAME[g.diff] .. " Record")
    self.recLine1:SetText("Solved " .. (st.solved or 0) .. "     Best " .. (st.best and Clock(st.best) or "-"))
    self.recLine2:SetText("Daily puzzles solved: " .. (st.daily or 0))
    if g.done then
        self.info:SetText(string.format("Solved in %s with %d hint%s.  Try another with New Puzzle.", Clock(g.time), g.hints, g.hints == 1 and "" or "s"))
    elseif self.mode == "corner" then
        self.info:SetText("Corner mode: 1-9 pencil small notes.  Space changes mode.")
    elseif self.mode == "center" then
        self.info:SetText("Centre mode: 1-9 list a cell's candidates.  Space changes mode.")
    elseif self.mode == "color" then
        self.info:SetText("Colour mode: 1-9 tint the selected cells.  Space changes mode.")
    else
        self.info:SetText("1-9 place.  Shift: corner, Ctrl: centre.  Space: mode.  Drag or Ctrl+click: multi-select.")
    end
    local playing = not g.done
    self.undoBtn:SetEnabled(playing); self.redoBtn:SetEnabled(playing); self.eraseBtn:SetEnabled(playing)
    self.hintBtn:SetEnabled(playing); self.modeBtn:SetEnabled(playing)
end

function S:OnShow()
    local d = DB()
    local g = self.g
    if not g then
        if d.mode == "practice" then self:LoadPractice(d.diff) else self:LoadDaily(d.diff) end
    elseif g.mode == "daily" and g.day ~= IFE.DayNumber() and (g.done or not g.started) then
        self:LoadDaily(g.diff) -- a new day: move on to today's puzzle
    else
        self:Refresh()
    end
    self:UpdateKeyboardCapture()
end

function S:OnHide()
    pcall(self.frame.EnableKeyboard, self.frame, false)
end

---------------------------------------------------------------------------
IFE:RegisterGame({
    key = "sudoku",
    title = "Sudoku",
    accent = "#d1a86e",
    description = "Fill the grid so every row, column and box holds 1 to 9. Daily Easy, Medium and Hard puzzles, plus practice.",
    create = function(f)
        local self = setmetatable({ frame = f }, S)
        self:Build()
        f:HookScript("OnHide", function() self:OnHide() end)
        return self
    end,
    status = function()
        local d = DB()
        local today = IFE.DayNumber()
        local solved, going = 0, 0
        for _, k in ipairs(DIFFS) do
            local r = d.games["daily_" .. k]
            if type(r) == "table" and r.day == today then
                if r.done then solved = solved + 1 elseif r.started then going = going + 1 end
            end
        end
        if solved == 3 then return "All three daily puzzles solved today" end
        if solved > 0 or going > 0 then
            return "Today's dailies: " .. solved .. "/3 solved" .. (going > 0 and (", " .. going .. " in progress") or "")
        end
        return "Today's Easy, Medium and Hard puzzles await"
    end,
    drawIcon = function(icon)
        local frame = IFE.Rect(icon, "ARTWORK", C.boxLine, 1, 0)
        frame:SetSize(84, 84); frame:SetPoint("CENTER")
        local digits = { 5, 0, 3, 0, 7, 0, 1, 0, 9 }
        for k = 0, 8 do
            local x, y = 2 + (k % 3) * 27, -2 - math.floor(k / 3) * 27
            local cell = IFE.Rect(icon, "ARTWORK", k == 4 and C.sel or C.peer, 1, 1)
            cell:SetSize(26, 26)
            cell:SetPoint("TOPLEFT", x, y)
            local dg = digits[k + 1]
            if dg ~= 0 then
                local t = IFE.Text(icon, 20, k == 4 and C.entry or C.given, IFE.FONT, "OUTLINE")
                t:SetPoint("CENTER", cell, "CENTER", 0, 0)
                t:SetText(tostring(dg))
            elseif k == 1 then
                local t = IFE.Text(icon, 9, C.note, IFE.FONT_PLAIN)
                t:SetPoint("CENTER", cell, "CENTER", 0, 0)
                t:SetText("2  4\n  8")
            end
        end
    end,
})
