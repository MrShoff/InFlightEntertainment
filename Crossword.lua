-- Crossword: an American-style 7x7 crossword in the Classic WoW look.
-- Parchment squares with dark ink in a tooltip-edged grid, clue bar, clickable Across/Down
-- lists, Check/Reveal/Clear, timer, daily puzzle + archive, stats and saved progress.
-- Puzzles live in Data/Crosswords.lua (built and validated by tools/crossword_gen.py).
local _, IFE = ...
local T = IFE.THEME

local C = {
    paper = "#e9dcbc", ink = "#2a1d10", block = "#17110c", lines = "#3b2c1b", num = "#4a3826",
    word = "#bfd3df", sel = "#f2c94c", wrong = "#b3261e", fixed = "#2c5aa0",
    solved = "#538d4e", started = "#b59f3b", fresh = "#857560",
}
local GRID_PX, GAP, PAD = 376, 2, 6  -- 7x7: 52px squares
local LEFT_W, PANEL_X = 390, 402
local PANEL_H, VIEW_H, LIST_W = 512, 496, 256 -- clue panel / scroll viewport / list width
local MAX_CELLS = 64
local DIRNAME = { A = "Across", D = "Down" }
local HELP = "Space or click again: switch direction.  Tab or Enter: next clue."

-- The puzzle bank changed (5x5 minis -> 7x7). Progress saved against another bank is
-- dropped once; lifetime stats (solved count, streaks, best time) are kept.
local function DB()
    local db = IFE.db.crossword
    -- Only a real version number can reset: a missing/garbled global must never wipe progress.
    local bank = InFlightEntertainment_CrosswordsVersion
    if type(bank) == "number" and db.bank ~= bank then
        db.bank = bank
        db.archive, db.solvedIds, db.daily, db.last = {}, {}, nil, nil
    end
    db.archive = db.archive or {}
    db.solvedIds = db.solvedIds or {}
    db.stats = db.stats or {}
    local s = db.stats
    s.solved = s.solved or 0; s.dailies = s.dailies or 0
    s.streak = s.streak or 0; s.maxStreak = s.maxStreak or 0; s.clean = s.clean or 0
    return db
end

local function FmtTime(sec)
    sec = math.floor(sec or 0)
    if sec >= 3600 then return string.format("%d:%02d:%02d", math.floor(sec / 3600), math.floor(sec / 60) % 60, sec % 60) end
    return string.format("%d:%02d", math.floor(sec / 60), sec % 60)
end

local function Count() return #InFlightEntertainment_Crosswords end
local function DailyId(day) return (day % Count()) + 1 end

---------------------------------------------------------------------------
-- Puzzle model: cells[idx] (idx = (r-1)*W + c) with sol/num/A/D; words in clue order.
---------------------------------------------------------------------------
local cache = {}
local function Parse(id)
    if cache[id] then return cache[id] end
    local e = InFlightEntertainment_Crosswords[id]
    local rows = {}
    for r in e.g:gmatch("[^/]+") do rows[#rows + 1] = r end
    local H, W = #rows, #rows[1]
    local P = { id = id, W = W, H = H, cells = {}, across = {}, down = {}, words = {}, white = 0, numbersOk = true }
    local function white(r, c) return r >= 1 and r <= H and c >= 1 and c <= W and rows[r]:sub(c, c) ~= "#" end
    for r = 1, H do
        for c = 1, W do
            local ch = rows[r]:sub(c, c)
            local idx = (r - 1) * W + c
            P.cells[idx] = { r = r, c = c, idx = idx, sol = ch ~= "#" and ch or nil }
            if ch ~= "#" then P.white = P.white + 1 end
        end
    end
    local num = 0
    for r = 1, H do
        for c = 1, W do
            if white(r, c) then
                local a = not white(r, c - 1) and white(r, c + 1)
                local d = not white(r - 1, c) and white(r + 1, c)
                if a or d then num = num + 1; P.cells[(r - 1) * W + c].num = num end
                if a then
                    local w = { dir = "A", num = num, cells = {} }
                    local cc = c
                    while white(r, cc) do
                        local idx = (r - 1) * W + cc
                        w.cells[#w.cells + 1] = idx; P.cells[idx].A = w; cc = cc + 1
                    end
                    P.across[#P.across + 1] = w
                end
                if d then
                    local w = { dir = "D", num = num, cells = {} }
                    local rr = r
                    while white(rr, c) do
                        local idx = (rr - 1) * W + c
                        w.cells[#w.cells + 1] = idx; P.cells[idx].D = w; rr = rr + 1
                    end
                    P.down[#P.down + 1] = w
                end
            end
        end
    end
    local function attach(list, src)
        for k, w in ipairs(list) do
            if src[2 * k - 1] ~= w.num then P.numbersOk = false end
            w.clue = src[2 * k] or "?"
            w.answer = ""
            for _, idx in ipairs(w.cells) do w.answer = w.answer .. P.cells[idx].sol end
        end
        if #src ~= 2 * #list then P.numbersOk = false end
    end
    attach(P.across, e.a); attach(P.down, e.d)
    for _, w in ipairs(P.across) do P.words[#P.words + 1] = w end
    for _, w in ipairs(P.down) do P.words[#P.words + 1] = w end
    for i, w in ipairs(P.words) do w.order = i end
    cache[id] = P
    return P
end

local function CellString(P, letters, empty)
    local t = {}
    for i, cell in ipairs(P.cells) do t[i] = cell.sol and (letters[i] or empty) or "#" end
    return table.concat(t)
end

-- A saved record is only used if it belongs to this exact grid (same solution string and
-- black squares); anything else (old bank, edited data, corrupt save) starts fresh.
local function Valid(rec, id)
    local e = InFlightEntertainment_Crosswords[id]
    if type(rec) ~= "table" or not e or rec.g ~= e.g then return false end
    local P = Parse(id)
    local n = #P.cells
    if type(rec.l) ~= "string" or type(rec.m) ~= "string" or #rec.l ~= n or #rec.m ~= n then return false end
    for i, c in ipairs(P.cells) do
        if (rec.l:sub(i, i) == "#") ~= (c.sol == nil) then return false end
    end
    return true
end

-- Today's puzzle id. A daily record from today keeps the puzzle it was started on (if it still
-- validates), so appending puzzles to the bank mid-day can't switch today's crossword.
local function TodayId(day, d)
    if type(d) == "table" and d.day == day and type(d.pid) == "number" and Valid(d, d.pid) then return d.pid end
    return DailyId(day)
end

local X = {}
X.__index = X

---------------------------------------------------------------------------
-- Construction
---------------------------------------------------------------------------
function X:Build()
    local f = self.frame

    -- top bar
    self.titleLabel = IFE.Label(f, "GameFontNormalLarge", "heading")
    self.titleLabel:SetPoint("TOPLEFT", 4, -6)
    self.subLabel = IFE.Label(f, "GameFontHighlightSmall", "muted")
    self.subLabel:SetPoint("LEFT", self.titleLabel, "RIGHT", 10, -1)
    self.statsBtn = IFE.Button(f, 90, 22, "Statistics", { size = 12 }, function() self:ShowStats(false) end)
    self.statsBtn:SetPoint("TOPRIGHT", -2, -3)
    self.archiveBtn = IFE.Button(f, 80, 22, "Archive", { size = 12 }, function() self:ShowArchive() end)
    self.archiveBtn:SetPoint("RIGHT", self.statsBtn, "LEFT", -4, 0)
    IFE.Tooltip(self.archiveBtn, "Puzzle Archive", "Every crossword in the collection. Pick any one to solve; your progress on each is kept.")
    self.randomBtn = IFE.Button(f, 80, 22, "Random", { size = 12 }, function() self:LoadRandom() end)
    self.randomBtn:SetPoint("RIGHT", self.archiveBtn, "LEFT", -4, 0)
    IFE.Tooltip(self.randomBtn, "Random Puzzle", "Jump to a crossword you haven't solved yet. Handy on long flights.")
    self.dailyBtn = IFE.Button(f, 70, 22, "Today", { size = 12 }, function() self:LoadDaily() end)
    self.dailyBtn:SetPoint("RIGHT", self.randomBtn, "LEFT", -4, 0)
    IFE.Tooltip(self.dailyBtn, "Today's Crossword", "Back to today's daily puzzle (it counts toward your streak).")
    local sep = IFE.Divider(f, "BORDER")
    sep:SetPoint("TOPLEFT", 0, -30); sep:SetPoint("TOPRIGHT", 0, -30)

    -- clue bar
    local bar = CreateFrame("Frame", nil, f)
    bar:SetSize(LEFT_W, 52)
    bar:SetPoint("TOPLEFT", 0, -36)
    IFE.Skin(bar, "panel", { tooltip = true, inset = 3 })
    self.prevBtn = IFE.Button(bar, 26, 38, "<", { kind = "key", bg = C.fresh, size = 14 }, function() self:NextClue(-1) end)
    self.prevBtn:SetPoint("LEFT", 6, 0)
    self.nextBtn = IFE.Button(bar, 26, 38, ">", { kind = "key", bg = C.fresh, size = 14 }, function() self:NextClue(1) end)
    self.nextBtn:SetPoint("RIGHT", -6, 0)
    self.barTag = IFE.Label(bar, "GameFontNormalLarge", "heading")
    self.barTag:SetPoint("LEFT", self.prevBtn, "RIGHT", 8, 0)
    self.barTag:SetWidth(40); self.barTag:SetJustifyH("LEFT")
    self.barText = IFE.Label(bar, "GameFontHighlight")
    self.barText:SetPoint("LEFT", self.barTag, "RIGHT", 2, 0)
    self.barText:SetPoint("RIGHT", self.nextBtn, "LEFT", -6, 0)
    self.barText:SetJustifyH("LEFT")
    self.clueBar = bar

    -- grid: dark rule lines show through the gaps between parchment squares
    local holder = CreateFrame("Frame", nil, f)
    holder:SetPoint("TOP", f, "TOPLEFT", LEFT_W / 2, -94)
    holder.bg = IFE.Rect(holder, "BACKGROUND", C.lines)
    holder.bg:SetPoint("TOPLEFT", 3, -3); holder.bg:SetPoint("BOTTOMRIGHT", -3, 3)
    IFE.Edge(holder, T.edge, 14)
    self.holder = holder
    self.cellPool = {}

    -- Check / Reveal / Clear (each opens a small menu) and the timer
    local y = -94 - GRID_PX - 2 * PAD - 8
    self.popups = {}
    self.checkBtn = IFE.Button(f, 92, 24, "Check", { size = 12 }, function(b) self:TogglePopup("check", b) end)
    self.checkBtn:SetPoint("TOPLEFT", 0, y)
    self.revealBtn = IFE.Button(f, 92, 24, "Reveal", { size = 12 }, function(b) self:TogglePopup("reveal", b) end)
    self.revealBtn:SetPoint("LEFT", self.checkBtn, "RIGHT", 6, 0)
    self.clearBtn = IFE.Button(f, 80, 24, "Clear", { size = 12 }, function(b) self:TogglePopup("clear", b) end)
    self.clearBtn:SetPoint("LEFT", self.revealBtn, "RIGHT", 6, 0)
    IFE.Tooltip(self.checkBtn, "Check", "Mark wrong letters in red. Correct letters are locked in blue.")
    IFE.Tooltip(self.revealBtn, "Reveal", "Fill in the answer. Revealed squares get a small blue corner.")
    self:MakePopup("check", self.checkBtn, {
        { "Square", function() self:Check("cell") end }, { "Word", function() self:Check("word") end },
        { "Puzzle", function() self:Check("puzzle") end } })
    self:MakePopup("reveal", self.revealBtn, {
        { "Square", function() self:Reveal("cell") end }, { "Word", function() self:Reveal("word") end },
        { "Puzzle", function() self:Reveal("puzzle") end } })
    self:MakePopup("clear", self.clearBtn, {
        { "Word", function() self:Clear("word") end }, { "Puzzle", function() self:Clear("puzzle") end },
        { "Restart", function() self:Restart() end } })
    self.timerText = IFE.Label(f, "GameFontHighlightLarge")
    self.timerText:SetPoint("TOPRIGHT", f, "TOPLEFT", LEFT_W, y - 4)
    self.timerText:SetJustifyH("RIGHT")
    self.help = IFE.Label(f, "GameFontHighlightSmall", "muted")
    self.help:SetPoint("TOPLEFT", 0, y - 31)
    self.help:SetWidth(LEFT_W); self.help:SetJustifyH("LEFT")
    self.help:SetText(HELP)

    -- clue lists
    local panel = CreateFrame("Frame", nil, f)
    panel:SetPoint("TOPLEFT", PANEL_X, -36)
    panel:SetPoint("BOTTOMRIGHT", 0, 0)
    IFE.Skin(panel, "panel")
    -- the lists scroll (mouse wheel) when a grid has more clues than fit
    local sf = CreateFrame("ScrollFrame", nil, panel)
    sf:SetPoint("TOPLEFT", 8, -8); sf:SetPoint("BOTTOMRIGHT", -8, 8)
    local child = CreateFrame("Frame", nil, sf)
    child:SetSize(LIST_W, VIEW_H)
    sf:SetScrollChild(child)
    sf:EnableMouseWheel(true)
    sf:SetScript("OnMouseWheel", function(_, delta) self:ScrollClues(self.scroll - delta * 36) end)
    self.scrollFrame, self.cluePanel, self.scroll, self.listH = sf, child, 0, 0
    self.lists = {}
    for _, dir in ipairs({ "A", "D" }) do
        local head = IFE.Label(child, "GameFontNormal", "heading")
        head:SetText(DIRNAME[dir])
        local rule = IFE.Divider(child)
        rule:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -3)
        rule:SetWidth(LIST_W - 12)
        self.lists[dir] = { head = head, rows = {} }
    end

    self.toast = IFE.Toast(f)
    self.toast:SetPoint("TOP", holder, "TOP", 0, 10)

    self:BuildStats()
    self:BuildArchive()

    -- timer (only counts while the window is up and no panel covers the grid)
    local tick = CreateFrame("Frame", nil, f)
    tick:SetScript("OnUpdate", function(_, e) self:Tick(e) end)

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

function X:MakePopup(key, anchor, items)
    local p = CreateFrame("Frame", nil, self.frame)
    p:SetSize(112, #items * 26 + 16)
    p:SetPoint("BOTTOM", anchor, "TOP", 0, 2)
    p:SetFrameLevel(self.frame:GetFrameLevel() + 20)
    p:EnableMouse(true)
    IFE.Skin(p, "window", { tooltip = true, inset = 3 })
    p.buttons = {}
    for i, it in ipairs(items) do
        local b = IFE.Button(p, 96, 22, it[1], { size = 12 }, function() p:Hide(); it[2]() end)
        b:SetPoint("TOP", 0, -8 - (i - 1) * 26)
        p.buttons[it[1]] = b
    end
    p:Hide()
    self.popups[key] = p
end

function X:TogglePopup(key)
    for k, p in pairs(self.popups) do
        if k == key then p:SetShown(not p:IsShown()) else p:Hide() end
    end
end

function X:HidePopups() for _, p in pairs(self.popups) do p:Hide() end end

function X:GetCell(i)
    local cell = self.cellPool[i]
    if cell then return cell end
    cell = CreateFrame("Button", nil, self.holder)
    cell.bg = IFE.Rect(cell, "BACKGROUND", C.paper)
    cell.bg:SetAllPoints()
    cell.tint = IFE.Rect(cell, "BORDER", C.wrong, 0.22)
    cell.tint:SetAllPoints()
    cell.corner = IFE.Rect(cell, "ARTWORK", C.fixed)
    cell.corner:SetPoint("TOPRIGHT")
    cell.num = IFE.Text(cell, 10, C.num, IFE.FONT_PLAIN)
    cell.num:SetPoint("TOPLEFT", 3, -2)
    cell.letter = IFE.Text(cell, 30, C.ink, IFE.FONT)
    cell.letter:SetPoint("CENTER", 0, -3)
    cell:SetScript("OnClick", function(b) self:ClickCell(b.idx) end)
    self.cellPool[i] = cell
    return cell
end

function X:Layout()
    local P = self.P
    local size = math.floor((GRID_PX - (P.W - 1) * GAP) / P.W)
    local inner = size * P.W + GAP * (P.W - 1)
    self.holder:SetSize(inner + 2 * PAD, inner + 2 * PAD)
    for i = 1, math.max(MAX_CELLS, #self.cellPool) do
        local cell = self:GetCell(i)
        local c = P.cells[i]
        if c then
            cell.idx = i
            cell:SetSize(size, size)
            cell:ClearAllPoints()
            cell:SetPoint("TOPLEFT", PAD + (c.c - 1) * (size + GAP), -PAD - (c.r - 1) * (size + GAP))
            cell.letter:SetFont(IFE.FONT, math.floor(size * 0.54), "")
            cell.num:SetFont(IFE.FONT_PLAIN, math.max(10, math.floor(size * 0.22)), "")
            cell.corner:SetSize(math.floor(size / 6), math.floor(size / 6))
            cell.num:SetText(c.num and tostring(c.num) or "")
            cell:EnableMouse(c.sol ~= nil)
            cell:Show()
        else
            cell.idx = nil
            cell:Hide()
        end
    end

    -- clue lists: Across on top, Down underneath; one- or two-line rows
    local y = 4
    for _, dir in ipairs({ "A", "D" }) do
        local L = self.lists[dir]
        local words = dir == "A" and P.across or P.down
        L.head:ClearAllPoints()
        L.head:SetPoint("TOPLEFT", self.cluePanel, "TOPLEFT", 6, -y)
        y = y + 22
        for k = 1, math.max(#words, #L.rows) do
            local row = L.rows[k] or self:MakeClueRow(dir, k)
            local w = words[k]
            if w then
                row.word = w
                row.num:SetText(tostring(w.num))
                row.text:SetText(w.clue)
                local th = row.text.GetStringHeight and row.text:GetStringHeight()
                if type(th) ~= "number" or th <= 0 then th = (#w.clue > 40) and 24 or 12 end
                row.h = math.max(18, math.floor(th + 7))
                row.y = y
                row:SetHeight(row.h - 1)
                row:ClearAllPoints()
                row:SetPoint("TOPLEFT", self.cluePanel, "TOPLEFT", 0, -y)
                row:Show()
                y = y + row.h
            else
                row.word = nil
                row:Hide()
            end
        end
        y = y + 12
    end
    self.listH = y
    self.cluePanel:SetHeight(math.max(VIEW_H, y))
    self:ScrollClues(0)
end

function X:ScrollClues(v)
    local max = math.max(0, (self.listH or 0) - VIEW_H)
    self.scroll = math.max(0, math.min(max, v or 0))
    if self.scrollFrame.SetVerticalScroll then self.scrollFrame:SetVerticalScroll(self.scroll) end
end

-- keep the active clue in view
function X:ScrollToRow(row)
    if not row or not row.y then return end
    if row.y - 26 < self.scroll then
        self:ScrollClues(row.y - 26)
    elseif row.y + row.h > self.scroll + VIEW_H then
        self:ScrollClues(row.y + row.h - VIEW_H)
    end
end

function X:MakeClueRow(dir, k)
    local row = CreateFrame("Button", nil, self.cluePanel)
    row:SetSize(LIST_W, 18)
    row.bg = IFE.Rect(row, "BACKGROUND", "#000000", 0)
    row.bg:SetAllPoints()
    local hl = row:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    if IFE.HasArt(IFE.ART.rowHighlight) then
        hl:SetTexture(IFE.ART.rowHighlight); hl:SetBlendMode("ADD"); hl:SetAlpha(0.4)
    else
        hl:SetColorTexture(1, 1, 1, 0.06)
    end
    row.num = IFE.Label(row, "GameFontNormalSmall", "heading")
    row.num:SetPoint("TOPRIGHT", row, "TOPLEFT", 22, -4)
    row.num:SetJustifyH("RIGHT")
    row.text = IFE.Label(row, "GameFontHighlightSmall")
    row.text:SetPoint("TOPLEFT", 27, -4)
    row.text:SetWidth(LIST_W - 31)
    row.text:SetJustifyH("LEFT")
    if row.text.SetMaxLines then row.text:SetMaxLines(2) end
    row:SetScript("OnClick", function(b) if b.word then self:SelectWord(b.word) end end)
    self.lists[dir].rows[k] = row
    return row
end

---------------------------------------------------------------------------
-- Keyboard capture (as in Wordle): only the keys the puzzle uses are swallowed,
-- everything else (Escape, chat, bindings) still reaches the game. Off in combat.
---------------------------------------------------------------------------
local NAV = { SPACE = true, TAB = true, ENTER = true, BACKSPACE = true, DELETE = true,
    LEFT = true, RIGHT = true, UP = true, DOWN = true }

function X:UpdateKeyboardCapture()
    local want = self.frame:IsVisible() and not IFE.InCombat()
    pcall(self.frame.EnableKeyboard, self.frame, want and true or false)
    if want and not InCombatLockdown() then pcall(self.frame.SetPropagateKeyboardInput, self.frame, true) end
end

function X:OverlayShown()
    return self.statsPanel:IsShown() or self.archivePanel:IsShown()
end

function X:OnKey(key)
    local handled = false
    if self.P and not self.done and not (IsControlKeyDown() or IsAltKeyDown()) and not self:OverlayShown() then
        if NAV[key] or key:match("^%u$") then handled = true end
    end
    if IFE.InCombat() then handled = false end -- REGEN_DISABLED fires before lockdown: no game actions in combat
    if not InCombatLockdown() then pcall(self.frame.SetPropagateKeyboardInput, self.frame, not handled) end
    if handled then self:Input(key) end
end

local ARROWS = { LEFT = { "A", 0, -1 }, RIGHT = { "A", 0, 1 }, UP = { "D", -1, 0 }, DOWN = { "D", 1, 0 } }

function X:Input(key)
    if not self.P or self.done then return end
    self:HidePopups()
    local shift = IsShiftKeyDown and IsShiftKeyDown()
    if key:match("^%u$") then
        self:Type(key)
    elseif key == "BACKSPACE" then
        self:Backspace()
    elseif key == "DELETE" then
        if not self:Locked(self.sel) then self.letters[self.sel] = nil; self.marks[self.sel] = nil end
    elseif key == "SPACE" then
        self.dir = self.dir == "A" and "D" or "A"
    elseif key == "TAB" or key == "ENTER" then
        self:NextClue(shift and -1 or 1)
        return
    elseif ARROWS[key] then
        self:Arrow(ARROWS[key])
    end
    self:Changed()
end

---------------------------------------------------------------------------
-- Selection and movement
---------------------------------------------------------------------------
function X:Word(idx, dir) return self.P.cells[idx][dir or self.dir] end
function X:Locked(idx) local m = self.marks[idx]; return self.done or m == "r" or m == "c" end

local function PosIn(word, idx)
    for k, i in ipairs(word.cells) do if i == idx then return k end end
end

function X:FirstEmpty(word, after)
    for k = (after or 0) + 1, #word.cells do
        local idx = word.cells[k]
        if not self.letters[idx] then return idx end
    end
end

function X:WordFull(word)
    for _, idx in ipairs(word.cells) do if not self.letters[idx] then return false end end
    return true
end

function X:ClickCell(idx)
    if not idx or not self.P.cells[idx].sol then return end
    self:HidePopups()
    if idx == self.sel then
        self.dir = self.dir == "A" and "D" or "A"
    else
        self.sel = idx
    end
    self:Refresh()
end

function X:SelectWord(word)
    self:HidePopups()
    self.dir = word.dir
    self.sel = self:FirstEmpty(word) or word.cells[1]
    self:Refresh()
end

-- Next/previous clue (across clues, then down clues), preferring clues with empty squares.
function X:NextClue(delta)
    local words, cur = self.P.words, self:Word(self.sel)
    local n, start = #words, cur and cur.order or 1
    for step = 1, n do
        local w = words[((start - 1 + delta * step) % n) + 1]
        if not self:WordFull(w) then self:SelectWord(w); return end
    end
    self:SelectWord(words[((start - 1 + delta) % n) + 1])
end

function X:Arrow(a)
    local dir, dr, dc = a[1], a[2], a[3]
    if self.dir ~= dir then self.dir = dir; return end -- first press turns to face that way
    local P, cell = self.P, self.P.cells[self.sel]
    local r, c = cell.r + dr, cell.c + dc
    while r >= 1 and r <= P.H and c >= 1 and c <= P.W do
        local idx = (r - 1) * P.W + c
        if P.cells[idx].sol then self.sel = idx; return end
        r, c = r + dr, c + dc
    end
end

function X:Type(ch)
    local idx = self.sel
    local word = self:Word(idx)
    local pos = PosIn(word, idx)
    local wasFilled = self.letters[idx] ~= nil
    if not self:Locked(idx) then
        self.letters[idx] = ch
        if self.marks[idx] == "x" then self.marks[idx] = nil end
    end
    if wasFilled then
        if word.cells[pos + 1] then self.sel = word.cells[pos + 1] end
    else
        local nxt = self:FirstEmpty(word, pos)
        if nxt then
            self.sel = nxt
        elseif self:WordFull(word) then
            if not self:AllFilled() then
                local before = self.sel
                self:NextClue(1)
                if self.sel == before then self.sel = idx end
            end
        else
            self.sel = self:FirstEmpty(word)
        end
    end
end

function X:Backspace()
    local idx = self.sel
    if self.letters[idx] and not self:Locked(idx) then
        self.letters[idx] = nil; self.marks[idx] = nil
        return
    end
    local word = self:Word(idx)
    local pos = PosIn(word, idx)
    if pos > 1 then
        idx = word.cells[pos - 1]
    else
        local words = self.P.words
        local prev = words[((word.order - 2) % #words) + 1]
        self.dir = prev.dir
        idx = prev.cells[#prev.cells]
    end
    self.sel = idx
    if not self:Locked(idx) then self.letters[idx] = nil; self.marks[idx] = nil end
end

---------------------------------------------------------------------------
-- Check / Reveal / Clear
---------------------------------------------------------------------------
function X:Scope(scope)
    if scope == "cell" then return { self.sel } end
    if scope == "word" then return self:Word(self.sel).cells end
    local t = {}
    for i, c in ipairs(self.P.cells) do if c.sol then t[#t + 1] = i end end
    return t
end

function X:Check(scope)
    if not self.P or self.done then return end
    local wrong, any = 0, false
    for _, idx in ipairs(self:Scope(scope)) do
        local l = self.letters[idx]
        if l and self.marks[idx] ~= "r" then
            any = true
            if l == self.P.cells[idx].sol then self.marks[idx] = "c" else self.marks[idx] = "x"; wrong = wrong + 1 end
        end
    end
    if any then self.usedCheck = true end
    if not any then
        self.toast:Show_("Nothing to check yet", 1.2)
    elseif wrong == 0 then
        self.toast:Show_("Looking good!", 1.2)
    else
        self.toast:Show_(wrong == 1 and "1 square is wrong" or (wrong .. " squares are wrong"), 1.4)
    end
    self:Changed()
end

function X:Reveal(scope)
    if not self.P or self.done then return end
    for _, idx in ipairs(self:Scope(scope)) do
        local sol = self.P.cells[idx].sol
        if self.letters[idx] ~= sol then
            self.letters[idx] = sol; self.marks[idx] = "r"; self.usedReveal = true
        elseif self.marks[idx] ~= "r" then
            self.marks[idx] = "c"
        end
    end
    self:Changed()
end

function X:Clear(scope)
    if not self.P or self.done then return end
    for _, idx in ipairs(self:Scope(scope)) do
        if not self:Locked(idx) then self.letters[idx] = nil; self.marks[idx] = nil end
    end
    self:Changed()
end

function X:Restart()
    if not self.P then return end
    self:Begin(self.P.id, self.mode, nil)
    self.toast:Show_("Puzzle cleared", 1.2)
    self:Save()
end

---------------------------------------------------------------------------
-- Completion
---------------------------------------------------------------------------
function X:AllFilled()
    for i, c in ipairs(self.P.cells) do if c.sol and not self.letters[i] then return false end end
    return true
end

function X:AllCorrect()
    for i, c in ipairs(self.P.cells) do if c.sol and self.letters[i] ~= c.sol then return false end end
    return true
end

function X:Changed()
    if not self.done and self:AllFilled() then
        if self:AllCorrect() then
            self:Finish()
        elseif not self.warned then
            self.warned = true
            self.toast:Show_("Not quite. Keep trying!", 1.8)
        end
    else
        self.warned = false
    end
    self:Save()
    self:Refresh()
end

function X:HelpText()
    if self.usedReveal then return "with a few reveals" end
    if self.usedCheck then return "with some checking" end
    return "without any help"
end

function X:Finish()
    self.done = true
    self:HidePopups()
    local db, s = DB(), DB().stats
    self.newBest = false
    local t = math.floor(self.elapsed)
    if not db.solvedIds[self.P.id] then db.solvedIds[self.P.id] = true; s.solved = s.solved + 1 end
    if not (self.usedCheck or self.usedReveal) then
        s.clean = s.clean + 1
        if not s.best or t < s.best then s.best = t; self.newBest = true end
    end
    if self.mode == "daily" and s.lastDaily ~= self.day then
        s.dailies = s.dailies + 1
        s.streak = (s.lastDaily == self.day - 1) and s.streak + 1 or 1
        s.lastDaily = self.day
        s.maxStreak = math.max(s.maxStreak, s.streak)
    end
    self.toast:Show_("Solved in " .. FmtTime(t) .. "!", 2)
    C_Timer.After(1.4, function() if self.frame:IsVisible() and self.done then self:ShowStats(true) end end)
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------
function X:Refresh()
    local P = self.P
    if not P then return end
    local word = self:Word(self.sel)
    local inWord = {}
    for _, idx in ipairs(word.cells) do inWord[idx] = true end
    for i, c in ipairs(P.cells) do
        local cell = self.cellPool[i]
        if not c.sol then
            IFE.SetColor(cell.bg, C.block)
            cell.letter:SetText(""); cell.tint:Hide(); cell.corner:Hide()
        else
            local bg = C.paper
            if not self.done then
                if i == self.sel then bg = C.sel elseif inWord[i] then bg = C.word end
            end
            IFE.SetColor(cell.bg, bg)
            local m = self.marks[i]
            cell.letter:SetText(self.letters[i] or "")
            cell.letter:SetTextColor(IFE.Hex((m == "x" and C.wrong) or ((m == "c" or m == "r") and C.fixed) or C.ink))
            cell.tint:SetShown(m == "x")
            cell.corner:SetShown(m == "r")
        end
    end
    self.barTag:SetText(word.num .. word.dir)
    self.barText:SetText(word.clue)

    -- clue lists: active clue, crossing clue, completed clues greyed
    local cross = self:Word(self.sel, self.dir == "A" and "D" or "A")
    for _, dir in ipairs({ "A", "D" }) do
        for _, row in ipairs(self.lists[dir].rows) do
            local w = row.word
            if w then
                if w == word and not self.done then
                    IFE.SetColor(row.bg, "#86561a", 0.75)
                    self:ScrollToRow(row)
                elseif w == cross and not self.done then
                    IFE.SetColor(row.bg, "#86561a", 0.25)
                else
                    IFE.SetColor(row.bg, "#000000", 0)
                end
                local full = self:WordFull(w)
                row.text:SetTextColor(IFE.RGB(full and T.disabled or T.white))
                row.num:SetTextColor(IFE.RGB(full and T.disabled or T.heading))
                row.full = full
            end
        end
    end
    self.timerText:SetText(FmtTime(self.elapsed))
    if self.mode == "daily" then
        self.titleLabel:SetText("Daily Crossword")
        self.subLabel:SetText(date("%A, %B %d"))
    else
        self.titleLabel:SetText("Crossword #" .. P.id)
        self.subLabel:SetText(P.W .. "x" .. P.H .. (DB().solvedIds[P.id] and "  (solved before)" or ""))
    end
    self.dailyBtn:SetEnabled(self.mode ~= "daily")
    for _, b in ipairs({ self.checkBtn, self.revealBtn, self.clearBtn }) do b:SetEnabled(not self.done) end
    self.popups.clear.buttons.Restart:SetEnabled(true)
    self.clearBtn:SetEnabled(true)
end

function X:Tick(e)
    if not self.P or self.done or not self.frame:IsVisible() or self:OverlayShown() then return end
    self.elapsed = self.elapsed + e
    local s = math.floor(self.elapsed)
    if s ~= self.shownSec then
        self.shownSec = s
        self.timerText:SetText(FmtTime(s))
        if s % 5 == 0 then self:Save() end
    end
end

---------------------------------------------------------------------------
-- Loading and saving
---------------------------------------------------------------------------
function X:Save()
    if not self.P then return end
    local db = DB()
    local rec = {
        l = CellString(self.P, self.letters, "."), m = CellString(self.P, self.marks, "."),
        t = math.floor(self.elapsed), ck = self.usedCheck or nil, rv = self.usedReveal or nil,
        done = self.done or nil, g = InFlightEntertainment_Crosswords[self.P.id].g,
    }
    if self.mode == "daily" then
        rec.day, rec.pid = self.day, self.P.id
        db.daily = rec
    else
        db.archive[self.P.id] = rec
    end
    db.last = { mode = self.mode, pid = self.P.id }
end

function X:Begin(id, mode, rec)
    self:HidePopups()
    self.statsPanel:Hide(); self.archivePanel:Hide()
    self.toast:Hide()
    self.P = Parse(id)
    self.mode = mode
    self.letters, self.marks = {}, {}
    self.elapsed, self.shownSec = 0, nil
    self.usedCheck, self.usedReveal, self.done, self.warned = false, false, false, false
    local n = #self.P.cells
    if Valid(rec, id) then
        for i = 1, n do
            local l, m = rec.l:sub(i, i), rec.m:sub(i, i)
            if self.P.cells[i].sol then
                if l:match("%u") then self.letters[i] = l end
                if m == "x" or m == "c" or m == "r" then self.marks[i] = m end
            end
        end
        self.elapsed = tonumber(rec.t) or 0
        self.usedCheck, self.usedReveal = rec.ck and true or false, rec.rv and true or false
        self.done = rec.done and self:AllCorrect() or false
    end
    self:Layout()
    self.dir = "A"
    local first = self.P.across[1]
    self.sel = self:FirstEmpty(first) or first.cells[1]
    if not self:FirstEmpty(first) then
        for _, w in ipairs(self.P.words) do
            local e = self:FirstEmpty(w)
            if e then self.sel, self.dir = e, w.dir; break end
        end
    end
    self:Refresh()
end

function X:LoadDaily()
    self.day = IFE.DayNumber()
    local d = DB().daily
    local id = TodayId(self.day, d)
    self:Begin(id, "daily", (d and d.day == self.day and d.pid == id and Valid(d, id)) and d or nil)
    self:Save()
end

function X:LoadPuzzle(id)
    self:Begin(id, "archive", DB().archive[id])
    self:Save()
end

function X:LoadRandom()
    local db, pool = DB(), {}
    local today = TodayId(IFE.DayNumber(), db.daily)
    for i = 1, Count() do
        if not db.solvedIds[i] and i ~= today and not (self.P and self.P.id == i) then pool[#pool + 1] = i end
    end
    if #pool == 0 then
        for i = 1, Count() do if not (self.P and self.P.id == i) then pool[#pool + 1] = i end end
    end
    local id = pool[math.random(#pool)]
    self:LoadPuzzle(id)
    if self.done then self:Restart() end -- everything solved: play a solved one again
end

---------------------------------------------------------------------------
-- Statistics / summary panel
---------------------------------------------------------------------------
function X:BuildStats()
    local p = CreateFrame("Frame", nil, self.frame)
    p:SetSize(460, 340)
    p:SetPoint("CENTER", 0, 10)
    p:SetFrameLevel(self.frame:GetFrameLevel() + 30)
    p:EnableMouse(true)
    IFE.Skin(p, "window")
    local close = IFE.CloseButton(p, function() p:Hide() end)
    close:SetPoint("TOPRIGHT", -4, -4)
    p.title = IFE.Label(p, "GameFontNormalHuge", "heading")
    p.title:SetPoint("TOP", 0, -22)
    p.result = IFE.Label(p, "GameFontHighlight", "muted")
    p.result:SetPoint("TOP", p.title, "BOTTOM", 0, -10)
    p.result:SetWidth(400)
    local rule = IFE.Divider(p)
    rule:SetPoint("TOPLEFT", 36, -100); rule:SetPoint("TOPRIGHT", -36, -100)
    p.nums = {}
    local labels = { "Solved", "Dailies", "Current\nStreak", "Max\nStreak", "Best Time\n(no help)" }
    for i, l in ipairs(labels) do
        local n = IFE.Label(p, "GameFontHighlightHuge")
        n:SetPoint("TOP", p, "TOPLEFT", 70 + (i - 1) * 80, -116)
        local lt = IFE.Label(p, "GameFontHighlightSmall", "muted")
        lt:SetPoint("TOP", n, "BOTTOM", 0, -4)
        lt:SetText(l)
        p.nums[i] = n
    end
    local nt = IFE.Label(p, "GameFontNormal", "heading")
    nt:SetPoint("BOTTOMLEFT", 40, 64)
    nt:SetText("Next Daily Crossword")
    p.countdown = IFE.Label(p, "GameFontHighlightHuge")
    p.countdown:SetPoint("TOPLEFT", nt, "BOTTOMLEFT", 0, -6)
    p.random = IFE.Button(p, 150, 26, "Random Puzzle", { size = 13 }, function() self:LoadRandom() end)
    p.random:SetPoint("BOTTOMRIGHT", -36, 50)
    p.archive = IFE.Button(p, 150, 26, "Puzzle Archive", { size = 13 }, function() p:Hide(); self:ShowArchive() end)
    p.archive:SetPoint("TOP", p.random, "BOTTOM", 0, -4)
    p.elapsed = 0
    p:SetScript("OnUpdate", function(_, e)
        p.elapsed = p.elapsed + e
        if p.elapsed < 0.25 then return end
        p.elapsed = 0
        local s = IFE.SecondsUntilMidnight()
        p.countdown:SetText(string.format("%02d:%02d:%02d", math.floor(s / 3600), math.floor(s / 60) % 60, s % 60))
    end)
    p:Hide()
    self.statsPanel = p
end

function X:ShowStats(finished)
    self:HidePopups()
    self.archivePanel:Hide()
    local p, s = self.statsPanel, DB().stats
    if finished then
        p.title:SetText(self.mode == "daily" and "You solved today's crossword!" or "Puzzle solved!")
        p.result:SetText("Finished in " .. FmtTime(self.elapsed) .. " " .. self:HelpText() .. "." .. (self.newBest and "\nThat's a new best time!" or ""))
    else
        p.title:SetText("Statistics")
        local here = 0
        for id in pairs(DB().solvedIds) do if InFlightEntertainment_Crosswords[id] then here = here + 1 end end
        p.result:SetText(string.format("%d of %d puzzles in the archive solved (%d without any help, all time).", here, Count(), s.clean))
    end
    local streak = s.streak
    if s.lastDaily and s.lastDaily < IFE.DayNumber() - 1 then streak = 0 end
    p.nums[1]:SetText(tostring(s.solved))
    p.nums[2]:SetText(tostring(s.dailies))
    p.nums[3]:SetText(tostring(streak))
    p.nums[4]:SetText(tostring(s.maxStreak))
    p.nums[5]:SetText(s.best and FmtTime(s.best) or "-")
    p:Show()
end

---------------------------------------------------------------------------
-- Archive panel: every puzzle as a numbered key, coloured by progress
---------------------------------------------------------------------------
local PER_ROW = 10
function X:BuildArchive()
    local p = CreateFrame("Frame", nil, self.frame)
    p:SetSize(560, 450)
    p:SetPoint("CENTER", 0, 0)
    p:SetFrameLevel(self.frame:GetFrameLevel() + 30)
    p:EnableMouse(true)
    IFE.Skin(p, "window")
    local close = IFE.CloseButton(p, function() p:Hide() end)
    close:SetPoint("TOPRIGHT", -4, -4)
    local title = IFE.Label(p, "GameFontNormalLarge", "heading")
    title:SetPoint("TOP", 0, -20)
    title:SetText("Puzzle Archive")
    p.sub = IFE.Label(p, "GameFontHighlightSmall", "muted")
    p.sub:SetPoint("TOP", title, "BOTTOM", 0, -6)
    local rule = IFE.Divider(p)
    rule:SetPoint("TOPLEFT", 30, -58); rule:SetPoint("TOPRIGHT", -30, -58)
    p.keys = {}
    local n = Count()
    local kw, kh, gap = 44, 30, 6
    local x0 = (560 - (PER_ROW * kw + (PER_ROW - 1) * gap)) / 2
    for i = 1, n do
        local b = IFE.Button(p, kw, kh, tostring(i), { kind = "key", bg = C.fresh, size = 13 }, function() self:LoadPuzzle(i) end)
        b:SetPoint("TOPLEFT", x0 + ((i - 1) % PER_ROW) * (kw + gap), -70 - math.floor((i - 1) / PER_ROW) * (kh + gap))
        p.keys[i] = b
    end
    local legend = IFE.Label(p, "GameFontHighlightSmall", "muted")
    legend:SetPoint("BOTTOMLEFT", 30, 26)
    legend:SetText("|cff6aaa64Green|r: solved    |cffc9b458Gold|r: in progress    Grey: not started")
    p.random = IFE.Button(p, 160, 26, "Random Unsolved", { size = 13 }, function() self:LoadRandom() end)
    p.random:SetPoint("BOTTOMRIGHT", -28, 20)
    p:Hide()
    self.archivePanel = p
end

function X:ShowArchive()
    self:HidePopups()
    self.statsPanel:Hide()
    local db, p = DB(), self.archivePanel
    local solved = 0
    for i, b in ipairs(p.keys) do
        local rec = Valid(db.archive[i], i) and db.archive[i]
        local color = C.fresh
        if db.solvedIds[i] then color = C.solved; solved = solved + 1
        elseif rec and rec.l and rec.l:find("%u") then color = C.started end
        b:SetStyleColors(color)
    end
    p.sub:SetText(string.format("%d puzzles, %d solved. Pick one to play.", #p.keys, solved))
    p:Show()
end

---------------------------------------------------------------------------
function X:OnShow()
    if not self.P then
        local last = DB().last
        if last and last.mode == "archive" and InFlightEntertainment_Crosswords[last.pid] then
            self:LoadPuzzle(last.pid)
        else
            self:LoadDaily()
        end
    elseif self.mode == "daily" and self.day ~= IFE.DayNumber() then
        self:LoadDaily()
    end
    self:UpdateKeyboardCapture()
end

function X:OnHide()
    self:HidePopups()
    if self.P then self:Save() end
    pcall(self.frame.EnableKeyboard, self.frame, false)
end

-- exported for the offline tests
IFE.CrosswordParse = Parse

IFE:RegisterGame({
    key = "crossword",
    title = "Crossword",
    accent = "#6fa8dc",
    description = "A 7x7 crossword with a fresh grid every day, plus an archive of puzzles for long flights.",
    create = function(f)
        local self = setmetatable({ frame = f }, X)
        self:Build()
        f:HookScript("OnHide", function() self:OnHide() end)
        return self
    end,
    status = function()
        local db = DB()
        local d, today = db.daily, IFE.DayNumber()
        if d and d.day == today and d.pid == TodayId(today, d) and Valid(d, d.pid) then
            if d.done then return "Today's crossword solved in " .. FmtTime(d.t) end
            local filled = select(2, (d.l or ""):gsub("%u", ""))
            if filled > 0 then -- (l holds letters and '#'; count letters only)
                return string.format("Today's crossword in progress (%d/%d squares)", filled, Parse(d.pid).white)
            end
        end
        return "Today's crossword is waiting"
    end,
    drawIcon = function(icon)
        -- 4x4 grid motif: parchment squares, two black corners, a highlighted word
        local bg = IFE.Rect(icon, "BACKGROUND", C.lines)
        bg:SetPoint("TOPLEFT", 2, -2); bg:SetPoint("BOTTOMRIGHT", -2, 2)
        local pattern = { "#...", "....", "....", "...#" }
        local letters = { [5] = "M", [6] = "I", [7] = "N", [8] = "I" }
        for r = 1, 4 do
            for c = 1, 4 do
                local i = (r - 1) * 4 + c
                local hex = C.paper
                if pattern[r]:sub(c, c) == "#" then hex = C.block elseif i == 6 then hex = C.sel elseif r == 2 then hex = C.word end
                local t = IFE.Rect(icon, "ARTWORK", hex)
                t:SetSize(18, 18)
                t:SetPoint("TOPLEFT", 4 + (c - 1) * 19.5, -4 - (r - 1) * 19.5)
                if letters[i] then
                    local fs = IFE.Text(icon, 13, C.ink, IFE.FONT)
                    fs:SetPoint("CENTER", t, "CENTER", 0, -1)
                    fs:SetText(letters[i])
                end
            end
        end
    end,
})
