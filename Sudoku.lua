-- Sudoku: Easy / Medium / Hard daily puzzles plus unlimited practice puzzles.
-- Number pad + keyboard entry, pencil-mark notes (auto-cleared from peers), undo, erase,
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
    note = "#c4ae86", key = "#3a2e22",
}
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
        notes = {}, locked = {}, time = 0, mistakes = 0, hints = 0, done = false }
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
        cell:SetScript("OnClick", function() self:Select(i) end)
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
            self:Input(d)
        end)
        b:SetPoint("TOPLEFT", ((d - 1) % 3) * (KW + KG), -math.floor((d - 1) / 3) * (KH + KG))
        b.count = IFE.Text(b, 10, C.note, IFE.FONT_PLAIN)
        b.count:SetPoint("BOTTOMRIGHT", -6, 5)
        self.pad[d] = b
    end

    -- tools
    local TW = (pad:GetWidth() - 6) / 2
    local function tool(label, col, row, fn, tip)
        local b = IFE.Button(side, TW, 24, label, { size = 12 }, fn)
        b:SetPoint("TOPLEFT", pad, "BOTTOMLEFT", col * (TW + 6), -12 - row * 30)
        IFE.Tooltip(b, tip[1], tip[2])
        return b
    end
    self.undoBtn = tool("Undo", 0, 0, function() self:Undo() end, { "Undo", "Take back your last move (Ctrl-Z)." })
    self.eraseBtn = tool("Erase", 1, 0, function() self:Erase() end, { "Erase", "Clear the selected cell (Backspace, Delete or 0)." })
    self.notesBtn = tool("Notes: Off", 0, 1, function() self:ToggleNotes() end,
        { "Notes", "Pencil marks: digits go in as small notes instead of answers (N). Hold Shift to add a single note." })
    self.hintBtn = tool("Hint", 1, 1, function() self:Hint() end, { "Hint", "Reveal the selected cell. Hints are counted, and a hinted solve doesn't set a best time." })

    self.mistakeBox = IFE.Check(side, "Show mistakes", function() return DB().showMistakes end, function()
        local d = DB(); d.showMistakes = not d.showMistakes
        self:Refresh()
    end)
    self.mistakeBox:SetPoint("TOPLEFT", pad, "BOTTOMLEFT", 0, -74)
    IFE.Tooltip(self.mistakeBox, "Show mistakes", "When checked, a wrong digit turns red as soon as you place it. Clashing digits are always red.")

    local d2 = IFE.Divider(side)
    d2:SetPoint("TOPLEFT", 14, -354); d2:SetPoint("TOPRIGHT", -14, -354)
    self.recTitle = IFE.Label(side, "GameFontNormal", "heading")
    self.recTitle:SetPoint("TOP", 0, -366)
    self.recLine1 = IFE.Label(side, "GameFontHighlightSmall")
    self.recLine1:SetPoint("TOP", 0, -386)
    self.recLine2 = IFE.Label(side, "GameFontHighlightSmall", "muted")
    self.recLine2:SetPoint("TOP", 0, -404)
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
-- Keyboard: digits, Backspace/Delete/0, arrows, N, Ctrl-Z go to the game while
-- it's open; everything else (Escape, chat, movement) still reaches the client.
---------------------------------------------------------------------------
function S:UpdateKeyboardCapture()
    local want = self.frame:IsVisible() and not IFE.InCombat()
    pcall(self.frame.EnableKeyboard, self.frame, want and true or false)
    if want then pcall(self.frame.SetPropagateKeyboardInput, self.frame, true) end
end

local MOVES = { UP = { -1, 0 }, DOWN = { 1, 0 }, LEFT = { 0, -1 }, RIGHT = { 0, 1 } }

function S:OnKey(key)
    local action
    local g = self.g
    if g and not g.done and not self.summary:IsShown() and not IsAltKeyDown() then
        if IsControlKeyDown() then
            if key == "Z" then action = function() self:Undo() end end
        else
            local d = key:match("^NUMPAD(%d)$") or key:match("^(%d)$")
            if d and self.sel then
                d = tonumber(d)
                local shift = IsShiftKeyDown and IsShiftKeyDown()
                if d == 0 then action = function() self:Erase() end
                else action = function() self:Input(d, shift) end end
            elseif (key == "BACKSPACE" or key == "DELETE") and self.sel then
                action = function() self:Erase() end
            elseif MOVES[key] then
                action = function() self:Move(MOVES[key][1], MOVES[key][2]) end
            elseif key == "N" then
                action = function() self:ToggleNotes() end
            end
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

function S:HasNote(i, d)
    local s = self.g.notes[i]
    return s ~= nil and s:find(tostring(d), 1, true) ~= nil
end

function S:SetNote(i, d, on)
    local s = ""
    for k = 1, 9 do
        local has = (k == d) and on or (k ~= d and self:HasNote(i, k))
        if has then s = s .. k end
    end
    self.g.notes[i] = s ~= "" and s or nil
end

function S:SaveCells()
    self.g.cells = table.concat(self.v)
    self.g.started = true
end

function S:Push(changes)
    local u = self.undo
    u[#u + 1] = changes
    if #u > UNDO_MAX then table.remove(u, 1) end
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
    self.undo = {}
    self.sel = nil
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
function S:Select(i)
    if not self.g or self.g.done then return end
    self.sel = i
    self:Refresh()
end

function S:Move(dr, dc)
    if not self.sel then self.sel = 41 else
        local r, c = (ROW[self.sel] - 1 + dr) % 9, (COL[self.sel] - 1 + dc) % 9
        self.sel = r * 9 + c + 1
    end
    self:Refresh()
end

function S:ToggleNotes()
    self.notesMode = not self.notesMode
    self:Refresh()
end

function S:Input(d, asNote)
    local g, i = self.g, self.sel
    if g and not g.done and not i then self.toast:Show_("Select a cell first", 1.2); return end
    if not g or g.done or not i or self:Fixed(i) then return end
    if self.notesMode or asNote then
        if self.v[i] ~= 0 then return end -- notes only go in empty cells
        self:Push({ { i, 0, g.notes[i] } })
        self:SetNote(i, d, not self:HasNote(i, d))
        g.started = true
        self:Refresh()
        return
    end
    if self.v[i] == d then self:Erase(); return end -- typing the same digit again clears it
    local changes = { { i, self.v[i], g.notes[i] } }
    for _, j in ipairs(PEERS[i]) do
        if self:HasNote(j, d) then changes[#changes + 1] = { j, self.v[j], g.notes[j] } end
    end
    self:Push(changes)
    self.v[i] = d
    g.notes[i] = nil
    for n = 2, #changes do self:SetNote(changes[n][1], d, false) end
    if d ~= self.sol[i] then g.mistakes = g.mistakes + 1 end
    self:SaveCells()
    self:Refresh()
    if self:IsSolved() then self:Complete() end
end

function S:Erase()
    local g, i = self.g, self.sel
    if not g or g.done or not i or self:Fixed(i) then return end
    if self.v[i] == 0 and not g.notes[i] then return end
    self:Push({ { i, self.v[i], g.notes[i] } })
    if self.v[i] ~= 0 then self.v[i] = 0 else g.notes[i] = nil end
    self:SaveCells()
    self:Refresh()
end

function S:Undo()
    local g = self.g
    if not g or g.done then return end
    local changes = table.remove(self.undo)
    if not changes then self.toast:Show_("Nothing to undo", 1.2); return end
    for _, c in ipairs(changes) do
        local i = c[1]
        if not self:Fixed(i) then -- a hint may have locked the cell since
            self.v[i] = c[2]
            g.notes[i] = c[3]
        end
    end
    self.sel = changes[1][1]
    self:SaveCells()
    self:Refresh()
end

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
    g.notes[i] = nil
    g.locked[i] = true
    for _, j in ipairs(PEERS[i]) do if self:HasNote(j, d) then self:SetNote(j, d, false) end end
    g.hints = g.hints + 1
    self.sel = i
    self:SaveCells()
    self:Refresh()
    if self:IsSolved() then self:Complete() end
end

function S:Complete()
    local g = self.g
    g.done = true
    g.time = math.floor(g.time)
    self.sel = nil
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

function S:Refresh()
    local g = self.g
    if not g then return end
    local d = DB()
    local sel = self.sel
    local selV = sel and self.v[sel] or 0
    local bad = self:Conflicts()
    local showM = d.showMistakes
    local placed = { 0, 0, 0, 0, 0, 0, 0, 0, 0 }
    for i = 1, 81 do
        local cell, v = self.cells[i], self.v[i]
        local bg = C.cell
        if sel then
            if i == sel then bg = self.notesMode and C.selNotes or C.sel -- gold while pencilling notes, blue when placing digits
            elseif selV ~= 0 and v == selV then bg = C.same
            elseif IsPeer(i, sel) then bg = C.peer end
        end
        if bad[i] and i ~= sel then bg = C.conflict end
        IFE.SetColor(cell.bg, bg)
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
        else
            cell.digit:SetText("")
            for n = 1, 9 do
                local on = self:HasNote(i, n)
                cell.notes[n]:SetText(on and tostring(n) or "")
                if on then cell.notes[n]:SetTextColor(IFE.Hex(n == selV and C.hint or C.note)) end
            end
        end
    end
    for n = 1, 9 do
        local b, left = self.pad[n], 9 - placed[n]
        b.count:SetText(left > 0 and tostring(left) or "")
        b:SetAlpha(left > 0 and 1 or 0.45)
        b:SetStyleColors(nil, self.notesMode and C.note or "#ffffff")
    end
    for _, k in ipairs(DIFFS) do
        local b = self.diffBtns[k]
        if k == g.diff then b:LockHighlight(); b:SetStyleColors(nil, "#ffffff")
        else b:UnlockHighlight(); b.fg = T.heading; b.text:SetTextColor(T.heading[1], T.heading[2], T.heading[3]) end
    end
    self.notesBtn:SetLabel(self.notesMode and "Notes: On" or "Notes: Off")
    if self.notesMode then self.notesBtn:LockHighlight() else self.notesBtn:UnlockHighlight() end
    self.title:SetText(self:TitleText())
    self.timer:SetText(Clock(g.time))
    self.counts:SetText("Mistakes " .. g.mistakes .. "     Hints " .. g.hints)
    local st = d.stats[g.diff]
    self.recTitle:SetText(DIFF_NAME[g.diff] .. " Record")
    self.recLine1:SetText("Solved " .. (st.solved or 0) .. "     Best " .. (st.best and Clock(st.best) or "-"))
    self.recLine2:SetText("Daily puzzles solved: " .. (st.daily or 0))
    if g.done then
        self.info:SetText(string.format("Solved in %s with %d hint%s.  Try another with New Puzzle.", Clock(g.time), g.hints, g.hints == 1 and "" or "s"))
    elseif self.notesMode then
        self.info:SetText("Notes mode: digits are pencilled in.  Press N to switch back.")
    else
        self.info:SetText("Click a cell, then type 1-9.  Arrows move, N toggles notes, Ctrl-Z undoes.")
    end
    local playing = not g.done
    self.undoBtn:SetEnabled(playing); self.eraseBtn:SetEnabled(playing)
    self.hintBtn:SetEnabled(playing); self.notesBtn:SetEnabled(playing)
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
