-- Word Trails: a themed 6x8 letter grid where every letter belongs to a hidden word.
-- Trace words through neighbouring letters (any of 8 directions, bends allowed) by dragging,
-- or by clicking letters one at a time and clicking the last one again to submit.
-- Theme words lock in green; the Trail word, which names the theme and runs from one side
-- of the grid to the other, locks in gold. Ordinary words of 4+ letters fill the hint meter
-- (3 words = 1 hint); a hint outlines one theme word. Daily puzzle + archive, stats, saves.
-- Puzzles live in Data/WordTrailsPuzzles.lua (built and validated by tools/wordtrails_gen.py).
local _, IFE = ...
local T = IFE.THEME

local C = {
    paper = "#e9dcbc", edge = "#3b2c1b", ink = "#2a1d10",
    sel = "#e0a35f", selLine = "#9c5a22",
    theme = "#9cc985", themeLine = "#3f7a34",
    trail = "#f2c94c", trailLine = "#b07d12",
    hint = "#3d9bff", flash = "#fff4c2",
    good = "#6aaa64", bad = "#e06666", bonus = "#e6b85c",
    solved = "#538d4e", started = "#b59f3b", fresh = "#857560",
}
local COLS, ROWS = 6, 8
local NCELL = COLS * ROWS
local S, GAP, PAD = 52, 5, 10
local BW, BH = 2 * PAD + COLS * S + (COLS - 1) * GAP, 2 * PAD + ROWS * S + (ROWS - 1) * GAP
local TOP = 36
local SIDE_X = BW + 12
local WORDS_PER_HINT, MIN_LEN, DICT_MAX = 3, 4, 7
local LINE_THICK = 9

local function Count() return #InFlightEntertainment_WordTrails end
local function DailyId(day) return (day % Count()) + 1 end

-- Saved progress is keyed by a stable puzzle key (the Trail word, unique per puzzle), not by its
-- position in the data file, so reordering or inserting puzzles can't move solved marks around.
local function Key(i)
    local e = InFlightEntertainment_WordTrails[i]
    if type(e) ~= "table" then return nil end
    return e.id or (type(e.trail) == "string" and e.trail:match("^(%u+)")) or nil
end

local function IndexOf(key)
    if type(key) ~= "string" then return nil end
    for i = 1, Count() do if Key(i) == key then return i end end
end

local function FmtTime(sec)
    sec = math.floor(sec or 0)
    if sec >= 3600 then return string.format("%d:%02d:%02d", math.floor(sec / 3600), math.floor(sec / 60) % 60, sec % 60) end
    return string.format("%d:%02d", math.floor(sec / 60), sec % 60)
end

local function DB()
    local db = IFE.db.wordtrails
    db.archive = type(db.archive) == "table" and db.archive or {}
    db.solvedIds = type(db.solvedIds) == "table" and db.solvedIds or {}
    db.stats = type(db.stats) == "table" and db.stats or {}
    if not db.idKeys then
        -- One-time move from index keys to puzzle keys. Saves were made against the data file
        -- that ships with this change, so index i means the puzzle at index i today. Keys that
        -- don't map to a puzzle are left as they are.
        for _, t in ipairs({ db.solvedIds, db.archive }) do
            local moved = {}
            for k, v in pairs(t) do
                local key = type(k) == "number" and Key(k)
                if key then moved[k] = key end
            end
            for k, key in pairs(moved) do
                if t[key] == nil then t[key] = t[k] end
                t[k] = nil
            end
        end
        if type(db.daily) == "table" and db.daily.key == nil then db.daily.key = Key(db.daily.pid) end
        if type(db.last) == "table" and db.last.key == nil then db.last.key = Key(db.last.pid) end
        db.idKeys = true
    end
    local s = db.stats
    s.solved = s.solved or 0; s.clean = s.clean or 0; s.dailies = s.dailies or 0
    s.streak = s.streak or 0; s.maxStreak = s.maxStreak or 0
    return db
end

-- Dictionary: the Word Wheel word list (one space-separated string per length 3-7),
-- searched in place with a plain find rather than copied into a table.
local padded = {}
local function InDict(w)
    local n = #w
    if n < MIN_LEN or n > DICT_MAX then return false end
    local s = padded[n]
    if not s then
        local raw = InFlightEntertainment_WordWheelDict and InFlightEntertainment_WordWheelDict[n]
        if not raw then return false end
        s = " " .. raw .. " "
        padded[n] = s
    end
    return s:find(" " .. w .. " ", 1, true) ~= nil
end

local function RowCol(i) return math.floor((i - 1) / COLS) + 1, (i - 1) % COLS + 1 end
local function Adjacent(a, b)
    if a == b then return false end
    local ra, ca = RowCol(a)
    local rb, cb = RowCol(b)
    return math.abs(ra - rb) <= 1 and math.abs(ca - cb) <= 1
end

---------------------------------------------------------------------------
-- Puzzle model
---------------------------------------------------------------------------
local cache = {}
local function Parse(id)
    local e = InFlightEntertainment_WordTrails[id]
    if cache[id] and cache[id].entry == e then return cache[id] end
    local P = { id = id, entry = e, clue = e.clue, grid = e.grid:gsub("/", ""), words = {}, byWord = {}, owner = {} }
    local function add(s, isTrail)
        local w = s:match("^(%u+)")
        local entry = { word = w, trail = isTrail, cells = {} }
        for n in s:gmatch(" (%d+)") do entry.cells[#entry.cells + 1] = tonumber(n) end
        P.words[#P.words + 1] = entry
        P.byWord[w] = entry
        for _, i in ipairs(entry.cells) do P.owner[i] = entry end
        if isTrail then P.trail = entry end
    end
    for _, s in ipairs(e.words) do add(s, false) end
    add(e.trail, true) -- last: hints offer theme words before the Trail word
    cache[id] = P
    return P
end

local function Valid(rec, id)
    local e = InFlightEntertainment_WordTrails[id]
    return type(rec) == "table" and e ~= nil and rec.g == e.grid
end

-- Today's puzzle index, and whether the daily record d belongs to it. A daily record from
-- today keeps the puzzle it was played on, so bank changes mid-day can't switch today's trail.
local function TodayId(day, d)
    if type(d) == "table" and d.day == day then
        if d.key ~= nil then
            local i = (Key(d.pid) == d.key) and d.pid or IndexOf(d.key)
            if i and Valid(d, i) then return i, true end
        elseif type(d.pid) == "number" and Valid(d, d.pid) then
            return d.pid, true
        end
    end
    return DailyId(day), false
end

local G = {}
G.__index = G

---------------------------------------------------------------------------
-- Construction
---------------------------------------------------------------------------
function G:Build()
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
    IFE.Tooltip(self.archiveBtn, "Trail Archive", "Every Word Trails puzzle. Pick any one to play; your progress on each is kept.")
    self.randomBtn = IFE.Button(f, 80, 22, "Random", { size = 12 }, function() self:LoadRandom() end)
    self.randomBtn:SetPoint("RIGHT", self.archiveBtn, "LEFT", -4, 0)
    IFE.Tooltip(self.randomBtn, "Random Puzzle", "Jump to a puzzle you haven't solved yet.")
    self.dailyBtn = IFE.Button(f, 70, 22, "Today", { size = 12 }, function() self:LoadDaily() end)
    self.dailyBtn:SetPoint("RIGHT", self.randomBtn, "LEFT", -4, 0)
    IFE.Tooltip(self.dailyBtn, "Today's Trail", "Back to today's puzzle (it counts toward your daily streak).")
    local sep = IFE.Divider(f, "BORDER")
    sep:SetPoint("TOPLEFT", 0, -30); sep:SetPoint("TOPRIGHT", 0, -30)

    -- clicking anywhere off the letters clears a half-built word
    f:EnableMouse(true)
    f:SetScript("OnMouseDown", function() self:ClearSelection() end)

    -- the board: parchment squares (textures), word lines (ARTWORK) and letters (OVERLAY)
    local board = CreateFrame("Frame", nil, f)
    board:SetSize(BW, BH)
    board:SetPoint("TOPLEFT", 0, -TOP)
    IFE.Skin(board, "panel")
    board:EnableMouse(true)
    board:SetScript("OnMouseDown", function(_, button)
        if button == nil or button == "LeftButton" then self:Press(self:CellAtCursor(true)) end
    end)
    board:SetScript("OnMouseUp", function() self:Release() end)
    board:SetScript("OnUpdate", function(_, e) self:OnUpdate(e) end)
    self.board = board

    self.cells = {}
    for i = 1, NCELL do
        local r, c = RowCol(i)
        local x, y = PAD + (c - 1) * (S + GAP), PAD + (r - 1) * (S + GAP)
        local v = { cx = x + S / 2, cy = y + S / 2 }
        v.glow = IFE.Rect(board, "BACKGROUND", C.hint, 1, 2)
        v.glow:SetPoint("TOPLEFT", x - 3, -(y - 3)); v.glow:SetSize(S + 6, S + 6)
        v.glow:Hide()
        v.edge = IFE.Rect(board, "BORDER", C.edge, 1, 0)
        v.edge:SetPoint("TOPLEFT", x, -y); v.edge:SetSize(S, S)
        v.bg = IFE.Rect(board, "BORDER", C.paper, 1, 1)
        v.bg:SetPoint("TOPLEFT", x + 1, -(y + 1)); v.bg:SetSize(S - 2, S - 2)
        v.letter = IFE.Text(board, 26, C.ink, IFE.FONT, "")
        v.letter:SetPoint("CENTER", board, "TOPLEFT", v.cx, -v.cy - 1)
        self.cells[i] = v
    end

    -- pooled lines: found words, and the word being traced (+ rubber band to the cursor)
    local function MakeLines(n, sub)
        if not board.CreateLine then return nil end
        local pool = {}
        for k = 1, n do
            local ln = board:CreateLine(nil, "ARTWORK", nil, sub)
            if not ln then return nil end
            ln:SetThickness(LINE_THICK)
            ln:Hide()
            pool[k] = ln
        end
        return pool
    end
    self.foundLines = MakeLines(NCELL, 0)
    self.selLines = MakeLines(NCELL, 1)

    -- side panel: theme, progress, current word, hint meter
    local side = CreateFrame("Frame", nil, f)
    side:SetPoint("TOPLEFT", SIDE_X, -TOP)
    side:SetPoint("BOTTOMRIGHT", 0, 0)
    IFE.Skin(side, "panel")
    self.side = side
    local sw = 676 - SIDE_X - 36
    local th = IFE.Label(side, "GameFontNormal", "heading")
    th:SetPoint("TOP", 0, -18); th:SetText("Theme")
    self.clueText = IFE.Label(side, "GameFontHighlightLarge")
    self.clueText:SetPoint("TOP", th, "BOTTOM", 0, -8)
    self.clueText:SetWidth(sw)
    local r1 = IFE.Divider(side); r1:SetPoint("TOPLEFT", 18, -86); r1:SetPoint("TOPRIGHT", -18, -86)
    self.progressText = IFE.Label(side, "GameFontNormal", "heading")
    self.progressText:SetPoint("TOP", 0, -96)
    self.foundText = IFE.Label(side, "GameFontHighlightSmall")
    self.foundText:SetPoint("TOP", self.progressText, "BOTTOM", 0, -8)
    self.foundText:SetWidth(sw)

    local pv = CreateFrame("Frame", nil, side)
    pv:SetSize(sw, 44)
    pv:SetPoint("TOP", 0, -196)
    IFE.Skin(pv, "panel", { tooltip = true, inset = 3 })
    pv.text = IFE.Text(pv, 22, "#ffffff", IFE.FONT, "OUTLINE")
    pv.text:SetPoint("CENTER", 0, 0)
    pv.text:SetWordWrap(false)
    self.preview = pv
    local shake = pv:CreateAnimationGroup()
    for i, dx in ipairs({ -6, 12, -12, 12, -6 }) do
        local a = shake:CreateAnimation("Translation"); a:SetOffset(dx, 0); a:SetDuration(0.05); a:SetOrder(i)
    end
    self.shake = shake

    local r2 = IFE.Divider(side); r2:SetPoint("TOPLEFT", 18, -256); r2:SetPoint("TOPRIGHT", -18, -256)
    local mh = IFE.Label(side, "GameFontNormal", "heading")
    mh:SetPoint("TOP", 0, -268); mh:SetText("Hint Meter")
    self.pips = {}
    local pw, pgap = 56, 8
    local px0 = -(WORDS_PER_HINT * pw + (WORDS_PER_HINT - 1) * pgap) / 2
    for k = 1, WORDS_PER_HINT do
        local back = IFE.Rect(side, "ARTWORK", "#000000", 0.55)
        back:SetSize(pw, 12)
        back:SetPoint("TOPLEFT", side, "TOP", px0 + (k - 1) * (pw + pgap), -292)
        local fill = IFE.Bar(side, C.bonus, "OVERLAY")
        fill:SetPoint("TOPLEFT", back, "TOPLEFT", 1, -1); fill:SetSize(pw - 2, 10)
        self.pips[k] = fill
    end
    self.meterText = IFE.Label(side, "GameFontHighlightSmall", "muted")
    self.meterText:SetPoint("TOP", 0, -312)
    IFE.Tooltip(mh, "Hint Meter", "Every " .. WORDS_PER_HINT .. " ordinary words of " .. MIN_LEN .. "+ letters that aren't theme words earn one hint.")
    self.hintBtn = IFE.Button(side, 150, 26, "Hint", { size = 13 }, function() self:Hint() end)
    self.hintBtn:SetPoint("TOP", 0, -336)
    IFE.Tooltip(self.hintBtn, "Hint", "Outline the letters of one theme word. You still trace it yourself.")

    self.timerText = IFE.Label(side, "GameFontHighlightLarge")
    self.timerText:SetPoint("TOP", 0, -378)
    self.help = IFE.Label(side, "GameFontHighlightSmall", "muted")
    self.help:SetPoint("BOTTOM", 0, 16)
    self.help:SetWidth(sw)
    self.help:SetText("Drag across neighbouring letters, or click them one by one and click the last letter again to submit.")

    self.toast = IFE.Toast(f)
    self.toast:SetPoint("TOP", board, "TOP", 0, 8)

    self:BuildStats()
    self:BuildArchive()

    local tick = CreateFrame("Frame", nil, f)
    tick:SetScript("OnUpdate", function(_, e) self:Tick(e) end)
end

---------------------------------------------------------------------------
-- Tracing
---------------------------------------------------------------------------
-- cursor in board coordinates, measured from the top-left corner
function G:CursorXY()
    local x, y = GetCursorPosition()
    local s = self.board:GetEffectiveScale() or 1
    return x / s - (self.board:GetLeft() or 0), BH - (y / s - (self.board:GetBottom() or 0))
end

-- cell under the cursor; `loose` (clicks) takes the whole square plus half the gap,
-- otherwise (dragging) only a circle in the middle so diagonals don't clip a neighbour
function G:CellAtCursor(loose)
    local x, y = self:CursorXY()
    local c = math.floor((x - PAD + GAP / 2) / (S + GAP)) + 1
    local r = math.floor((y - PAD + GAP / 2) / (S + GAP)) + 1
    if c < 1 or c > COLS or r < 1 or r > ROWS then return nil end
    local i = (r - 1) * COLS + c
    if loose then return i end
    local v = self.cells[i]
    local rad = S * 0.42
    if (x - v.cx) ^ 2 + (y - v.cy) ^ 2 <= rad * rad then return i end
end

-- exported for tests: the cursor position over a cell's centre (mock frames sit at 0,0)
function G:CursorFor(i)
    local v = self.cells[i]
    return v.cx, BH - v.cy
end

function G:Selectable(i) return i and not self.locked[i] end

function G:Press(i)
    if not self.P or self.done or self:OverlayShown() then return end
    if not self:Selectable(i) then self:ClearSelection(); return end
    local sel, n = self.sel, #self.sel
    self.moved = false
    if n > 0 then
        if sel[n] == i then -- clicking the last letter again submits
            self:Submit()
            return
        end
        local pos = self.inSel[i]
        if pos then -- back-track to an earlier letter of the word
            for k = n, pos + 1, -1 do self.inSel[sel[k]] = nil; sel[k] = nil end
            self.dragging = true
            self:RefreshSelection()
            return
        end
        if Adjacent(sel[n], i) then
            self:AddCell(i)
            self.dragging = true
            return
        end
    end
    wipe(sel); wipe(self.inSel)
    self.dragging = true
    self:AddCell(i)
end

function G:Release()
    if not self.dragging then return end
    self.dragging = false
    if self.moved then
        if #self.sel >= 2 then self:Submit() else self:ClearSelection() end
    else
        self:RefreshSelection() -- a click: keep building the word letter by letter
    end
end

function G:AddCell(i)
    self.sel[#self.sel + 1] = i
    self.inSel[i] = #self.sel
    self:RefreshSelection()
end

function G:OnUpdate(e)
    if self.flashT then
        self.flashT = self.flashT - e
        if self.flashT <= 0 then self.flashT = nil; self.flash = nil; self:RenderCells() end
    end
    if not self.dragging then return end
    if IsMouseButtonDown and not IsMouseButtonDown("LeftButton") then self:Release() return end
    local i = self:CellAtCursor(false)
    local sel, n = self.sel, #self.sel
    if i and n > 0 and i ~= sel[n] then
        if n >= 2 and sel[n - 1] == i then -- dragging back onto the previous letter
            self.inSel[sel[n]] = nil
            sel[n] = nil
            self.moved = true
            self:RefreshSelection()
        elseif self:Selectable(i) and not self.inSel[i] and Adjacent(sel[n], i) then
            self.moved = true
            self:AddCell(i)
        end
    end
    self:UpdateBand()
end

function G:UpdateBand()
    local band = self.selLines and self.selLines[NCELL]
    if not band then return end
    local last = self.sel[#self.sel]
    if self.dragging and last then
        local x, y = self:CursorXY()
        local v = self.cells[last]
        band:SetStartPoint("TOPLEFT", self.board, v.cx, -v.cy)
        band:SetEndPoint("TOPLEFT", self.board, x, -y)
        band:Show()
    else
        band:Hide()
    end
end

function G:CurrentWord()
    local t = {}
    for k, i in ipairs(self.sel) do t[k] = self.P.grid:sub(i, i) end
    return table.concat(t)
end

-- draw a path through `cells` with lines from `pool` starting at index k; returns next k
function G:DrawPath(pool, k, cells, hex)
    if not pool then return k end
    local r, g, b = IFE.Hex(hex)
    for n = 2, #cells do
        local ln = pool[k]
        if not ln then break end
        local a, z = self.cells[cells[n - 1]], self.cells[cells[n]]
        ln:SetStartPoint("TOPLEFT", self.board, a.cx, -a.cy)
        ln:SetEndPoint("TOPLEFT", self.board, z.cx, -z.cy)
        ln:SetColorTexture(r, g, b, 0.75)
        ln:Show()
        k = k + 1
    end
    return k
end

function G:RefreshSelection()
    if self.selLines then
        local k = self:DrawPath(self.selLines, 1, self.sel, C.selLine)
        for n = k, NCELL - 1 do self.selLines[n]:Hide() end
        if not self.dragging then self.selLines[NCELL]:Hide() end
    end
    self:RenderCells()
    local w = self.P and self:CurrentWord() or ""
    if w ~= "" then self.preview.text:SetText(w) else self.preview.text:SetText("") end
end

function G:ClearSelection()
    if not self.sel then return end
    wipe(self.sel); wipe(self.inSel)
    self.dragging = false
    if self.P then self:RefreshSelection() end
end

---------------------------------------------------------------------------
-- Words and hints
---------------------------------------------------------------------------
function G:Say(msg, color, time)
    self.toast.text:SetTextColor(IFE.Hex(color or "#ffffff"))
    self.toast:Show_(msg, time or 1.3)
end

function G:Submit()
    local w = self:CurrentWord()
    local cells = {}
    for k, i in ipairs(self.sel) do cells[k] = i end
    self:ClearSelection()
    if #w <= 1 then return end
    if #w < MIN_LEN then self:Say("Too short", C.bad); self.shake:Play(); return "short" end
    local entry = self.P.byWord[w]
    if entry then
        if self.found[w] then self:Say("Already found"); return "again" end
        self:FindWord(entry, true)
        return entry.trail and "trail" or "theme"
    end
    if self.bonus[w] then self:Say("Already found"); return "again" end
    if InDict(w) then
        local rec = self.rec
        self.bonus[w] = true
        rec.b[#rec.b + 1] = w
        rec.bp = rec.bp + 1
        if rec.bp >= WORDS_PER_HINT then
            rec.bp = 0
            rec.h = rec.h + 1
            self:Say(w .. "  -  hint earned!", C.bonus, 1.8)
        else
            self:Say(w .. "  -  " .. rec.bp .. "/" .. WORDS_PER_HINT .. " toward a hint", C.bonus)
        end
        self:Save()
        self:RefreshSide()
        return "bonus"
    end
    self:Say("Not a word", C.bad)
    self.shake:Play()
    return "bad"
end

function G:FindWord(entry, fresh)
    local rec = self.rec
    self.found[entry.word] = true
    if fresh then
        rec.f[#rec.f + 1] = entry.word
        rec.log = (rec.log or "") .. (entry.trail and "t" or "w")
        if entry.trail then
            self:Say("Trail word!  " .. entry.word, C.trail, 2.2)
        else
            self:Say(entry.word, C.good, 1.3)
        end
        self.flash = {}
        for _, i in ipairs(entry.cells) do self.flash[i] = true end
        self.flashT = 0.5
    end
    for _, i in ipairs(entry.cells) do self.locked[i] = true end
    self:RenderFound()
    self:RenderCells()
    self:RefreshSide()
    if fresh then
        self:CheckComplete()
        self:Save()
    end
end

function G:HintWord()
    local hw = self.rec.hw
    if hw and self.P.byWord[hw] and not self.found[hw] then return hw end
end

function G:Hint()
    if not self.P or self.done then return false end
    local rec = self.rec
    if self:HintWord() then self:Say("Find the outlined word first"); return false end
    if rec.h <= 0 then
        self:Say(string.format("Find %d more words to earn a hint", WORDS_PER_HINT - rec.bp))
        return false
    end
    for _, e in ipairs(self.P.words) do
        if not self.found[e.word] then
            rec.h = rec.h - 1
            rec.hu = rec.hu + 1
            rec.hw = e.word
            rec.log = (rec.log or "") .. "h"
            self:ClearSelection()
            self:RenderCells()
            self:RefreshSide()
            self:Save()
            return true
        end
    end
    return false
end

function G:AllFound()
    for _, e in ipairs(self.P.words) do if not self.found[e.word] then return false end end
    return true
end

function G:CheckComplete()
    if self.done or not self:AllFound() then return end
    self.done = true
    self.rec.done = true
    self.rec.t = math.floor(self.elapsed)
    self:ClearSelection()
    local db, s = DB(), DB().stats
    self.newBest = false
    local t = math.floor(self.elapsed)
    local key = Key(self.P.id)
    if not db.solvedIds[key] then db.solvedIds[key] = true; s.solved = s.solved + 1 end
    if (self.rec.hu or 0) == 0 then
        s.clean = s.clean + 1
        if not s.best or t < s.best then s.best = t; self.newBest = true end
    end
    if self.mode == "daily" and s.lastDaily ~= self.day then
        s.dailies = s.dailies + 1
        s.streak = (s.lastDaily == self.day - 1) and s.streak + 1 or 1
        s.lastDaily = self.day
        s.maxStreak = math.max(s.maxStreak, s.streak)
    end
    self:RefreshSide()
    C_Timer.After(1.2, function() if self.done and self.frame:IsVisible() then self:ShowStats(true) end end)
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------
function G:RenderFound()
    if not self.foundLines then return end
    local k = 1
    for _, e in ipairs(self.P.words) do
        if self.found[e.word] then
            k = self:DrawPath(self.foundLines, k, e.cells, e.trail and C.trailLine or C.themeLine)
        end
    end
    for n = k, NCELL do self.foundLines[n]:Hide() end
end

function G:RenderCells()
    local P = self.P
    if not P then return end
    local hw = self:HintWord()
    local hinted = hw and P.byWord[hw]
    for i, v in ipairs(self.cells) do
        local owner = P.owner[i]
        local hex = C.paper
        if self.found[owner.word] then hex = owner.trail and C.trail or C.theme
        elseif self.inSel[i] then hex = C.sel end
        if self.flash and self.flash[i] then hex = C.flash end
        IFE.SetColor(v.bg, hex)
        v.letter:SetText(P.grid:sub(i, i))
        v.glow:SetShown(hinted == owner and true or false)
    end
end

function G:RefreshSide()
    local P, rec = self.P, self.rec
    if not P then return end
    self.clueText:SetText("\"" .. P.clue .. "\"")
    local nf, list = 0, {}
    for _, w in ipairs(rec.f) do
        local e = P.byWord[w]
        if e then
            nf = nf + 1
            list[#list + 1] = (e.trail and "|cfff2c94c" or "|cff9cc985") .. w .. "|r"
        end
    end
    self.progressText:SetText(string.format("%d of %d theme words found", nf, #P.words))
    self.foundText:SetText(#list > 0 and table.concat(list, "  ") or
        "|cff9d9d9dOne Trail word names the theme and stretches from one side of the grid to the other.|r")
    for k = 1, WORDS_PER_HINT do self.pips[k]:SetShown(k <= rec.bp) end
    self.meterText:SetText(string.format("%d/%d words toward the next hint", rec.bp, WORDS_PER_HINT))
    self.hintBtn:SetLabel("Hint (" .. rec.h .. ")")
    self.hintBtn:SetEnabled(rec.h > 0 and not self.done and not self:HintWord())
    self.timerText:SetText(FmtTime(self.elapsed))
    if self.mode == "daily" then
        self.titleLabel:SetText("Today's Trail")
        self.subLabel:SetText(date("%A, %B %d"))
    else
        self.titleLabel:SetText("Word Trail #" .. P.id)
        self.subLabel:SetText(DB().solvedIds[Key(P.id)] and "(solved before)" or "")
    end
    self.dailyBtn:SetEnabled(self.mode ~= "daily")
end

function G:Tick(e)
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
function G:Save()
    if not self.P then return end
    local db, rec = DB(), self.rec
    rec.t = math.floor(self.elapsed)
    rec.g = InFlightEntertainment_WordTrails[self.P.id].grid
    local key = Key(self.P.id)
    if self.mode == "daily" then
        rec.day, rec.pid, rec.key = self.day, self.P.id, key
        db.daily = rec
    else
        db.archive[key] = rec
    end
    db.last = { mode = self.mode, pid = self.P.id, key = key }
end

local function Fresh()
    return { f = {}, b = {}, bp = 0, h = 0, hu = 0, t = 0, log = "" }
end

function G:Begin(id, mode, rec)
    self.statsPanel:Hide(); self.archivePanel:Hide()
    self.toast:Hide()
    self.P = Parse(id)
    self.mode = mode
    if not Valid(rec, id) then rec = Fresh() end
    rec.f = type(rec.f) == "table" and rec.f or {}
    rec.b = type(rec.b) == "table" and rec.b or {}
    rec.bp = math.max(0, math.min(WORDS_PER_HINT - 1, tonumber(rec.bp) or 0))
    rec.h = math.max(0, tonumber(rec.h) or 0)
    rec.hu = math.max(0, tonumber(rec.hu) or 0)
    rec.log = type(rec.log) == "string" and rec.log or ""
    self.rec = rec
    self.found, self.bonus, self.locked = {}, {}, {}
    self.sel, self.inSel = self.sel or {}, self.inSel or {}
    wipe(self.sel); wipe(self.inSel)
    self.dragging, self.flash, self.flashT = false, nil, nil
    self.elapsed, self.shownSec = tonumber(rec.t) or 0, nil
    self.done = false
    local keep = {}
    for _, w in ipairs(rec.f) do
        local e = self.P.byWord[w]
        if e and not self.found[w] then
            keep[#keep + 1] = w
            self:FindWord(e, false)
        end
    end
    rec.f = keep
    for _, w in ipairs(rec.b) do self.bonus[w] = true end
    self.done = self:AllFound()
    rec.done = self.done or nil
    self:RenderFound()
    self:RefreshSelection()
    self:RefreshSide()
end

function G:LoadDaily()
    self.day = IFE.DayNumber()
    local d = DB().daily
    local id, own = TodayId(self.day, d)
    self:Begin(id, "daily", own and d or nil)
    self:Save()
end

function G:LoadPuzzle(id)
    self:Begin(id, "archive", DB().archive[Key(id)])
    self:Save()
end

function G:LoadRandom()
    local db, pool = DB(), {}
    local today = TodayId(IFE.DayNumber(), db.daily)
    for i = 1, Count() do
        if not db.solvedIds[Key(i)] and i ~= today and not (self.P and self.P.id == i) then pool[#pool + 1] = i end
    end
    if #pool == 0 then
        for i = 1, Count() do if not (self.P and self.P.id == i) then pool[#pool + 1] = i end end
    end
    local id = pool[math.random(#pool)]
    local key = Key(id)
    if Valid(db.archive[key], id) and db.archive[key].done then db.archive[key] = nil end -- replay a solved one fresh
    self:LoadPuzzle(id)
end

function G:Restart()
    if not self.P then return end
    self:Begin(self.P.id, self.mode, nil)
    self:Save()
end

---------------------------------------------------------------------------
-- Statistics / completion panel
---------------------------------------------------------------------------
function G:OverlayShown()
    return self.statsPanel:IsShown() or self.archivePanel:IsShown()
end

function G:BuildStats()
    local p = CreateFrame("Frame", nil, self.frame)
    p:SetSize(480, 420)
    p:SetPoint("CENTER", 0, 0)
    p:SetFrameLevel(self.frame:GetFrameLevel() + 30)
    p:EnableMouse(true)
    IFE.Skin(p, "window")
    local close = IFE.CloseButton(p, function() p:Hide() end)
    close:SetPoint("TOPRIGHT", -4, -4)
    p.title = IFE.Label(p, "GameFontNormalHuge", "heading")
    p.title:SetPoint("TOP", 0, -22)
    p.result = IFE.Label(p, "GameFontHighlight", "muted")
    p.result:SetPoint("TOP", p.title, "BOTTOM", 0, -10)
    p.result:SetWidth(420)
    local rule = IFE.Divider(p)
    rule:SetPoint("TOPLEFT", 36, -112); rule:SetPoint("TOPRIGHT", -36, -112)
    p.nums = {}
    local labels = { "Solved", "Hint-free", "Dailies", "Current\nStreak", "Max\nStreak" }
    for i, l in ipairs(labels) do
        local n = IFE.Label(p, "GameFontHighlightHuge")
        n:SetPoint("TOP", p, "TOPLEFT", 72 + (i - 1) * 84, -126)
        local lt = IFE.Label(p, "GameFontHighlightSmall", "muted")
        lt:SetPoint("TOP", n, "BOTTOM", 0, -4)
        lt:SetText(l)
        p.nums[i] = n
    end

    -- summary: the board in word colours, and the order things happened in
    local sum = CreateFrame("Frame", nil, p)
    sum:SetSize(420, 120)
    sum:SetPoint("TOP", 0, -196)
    p.summary = sum
    local ms, mg = 12, 2
    sum.cells = {}
    for i = 1, NCELL do
        local r, c = RowCol(i)
        local t = IFE.Rect(sum, "ARTWORK", C.paper)
        t:SetSize(ms, ms)
        t:SetPoint("TOPLEFT", 10 + (c - 1) * (ms + mg), -(r - 1) * (ms + mg))
        sum.cells[i] = t
    end
    local oh = IFE.Label(sum, "GameFontNormalSmall", "heading")
    oh:SetPoint("TOPLEFT", 120, 0); oh:SetText("How it went")
    sum.order = {}
    for k = 1, 24 do
        local t = IFE.Rect(sum, "ARTWORK", C.theme)
        t:SetSize(16, 16)
        t:SetPoint("TOPLEFT", 120 + ((k - 1) % 12) * 20, -20 - math.floor((k - 1) / 12) * 20)
        t:Hide()
        sum.order[k] = t
    end
    sum.legend = IFE.Label(sum, "GameFontHighlightSmall", "muted")
    sum.legend:SetPoint("TOPLEFT", 120, -68)
    sum.legend:SetWidth(290); sum.legend:SetJustifyH("LEFT")
    sum.legend:SetText("|cff9cc985Green|r: theme word   |cfff2c94cGold|r: Trail word   |cff3d9bffBlue|r: hint used")

    local nt = IFE.Label(p, "GameFontNormal", "heading")
    nt:SetPoint("BOTTOMLEFT", 40, 64)
    nt:SetText("Next Daily Trail")
    p.countdown = IFE.Label(p, "GameFontHighlightHuge")
    p.countdown:SetPoint("TOPLEFT", nt, "BOTTOMLEFT", 0, -6)
    p.random = IFE.Button(p, 150, 26, "Random Puzzle", { size = 13 }, function() self:LoadRandom() end)
    p.random:SetPoint("BOTTOMRIGHT", -36, 50)
    p.archive = IFE.Button(p, 150, 26, "Trail Archive", { size = 13 }, function() p:Hide(); self:ShowArchive() end)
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

function G:ShowStats(finished)
    self:ClearSelection()
    self.archivePanel:Hide()
    local p, s = self.statsPanel, DB().stats
    local showSummary = finished or (self.done and self.P)
    if finished then
        p.title:SetText(self.mode == "daily" and "Today's Trail complete!" or "Trail complete!")
        local hu = self.rec.hu or 0
        p.result:SetText(string.format("The Trail word was |cfff2c94c%s|r.\nFinished in %s %s.%s",
            self.P.trail.word, FmtTime(self.elapsed),
            hu == 0 and "without any hints" or (hu == 1 and "with 1 hint" or ("with " .. hu .. " hints")),
            self.newBest and "  A new best time!" or ""))
    else
        p.title:SetText("Statistics")
        local here = 0
        local solvedIds = DB().solvedIds
        for i = 1, Count() do if solvedIds[Key(i)] then here = here + 1 end end
        p.result:SetText(string.format("%d of %d puzzles solved (%d without hints).\nBest hint-free time: %s",
            here, Count(), s.clean, s.best and FmtTime(s.best) or "-"))
    end
    local streak = s.streak
    if s.lastDaily and s.lastDaily < IFE.DayNumber() - 1 then streak = 0 end
    p.nums[1]:SetText(tostring(s.solved))
    p.nums[2]:SetText(tostring(s.clean))
    p.nums[3]:SetText(tostring(s.dailies))
    p.nums[4]:SetText(tostring(streak))
    p.nums[5]:SetText(tostring(s.maxStreak))
    local sum = p.summary
    if showSummary then
        for i, t in ipairs(sum.cells) do
            local owner = self.P.owner[i]
            IFE.SetColor(t, self.found[owner.word] and (owner.trail and C.trail or C.theme) or C.paper)
        end
        local log = self.rec.log or ""
        for k, t in ipairs(sum.order) do
            local ch = log:sub(k, k)
            if ch == "" then
                t:Hide()
            else
                IFE.SetColor(t, ch == "t" and C.trail or (ch == "h" and C.hint or C.theme))
                t:Show()
            end
        end
        sum:Show()
    else
        sum:Hide()
    end
    p:Show()
end

---------------------------------------------------------------------------
-- Archive: every puzzle as a numbered key, coloured by progress
---------------------------------------------------------------------------
local PER_ROW = 10
function G:BuildArchive()
    local p = CreateFrame("Frame", nil, self.frame)
    p:SetSize(560, 420)
    p:SetPoint("CENTER", 0, 0)
    p:SetFrameLevel(self.frame:GetFrameLevel() + 30)
    p:EnableMouse(true)
    IFE.Skin(p, "window")
    local close = IFE.CloseButton(p, function() p:Hide() end)
    close:SetPoint("TOPRIGHT", -4, -4)
    local title = IFE.Label(p, "GameFontNormalLarge", "heading")
    title:SetPoint("TOP", 0, -20)
    title:SetText("Trail Archive")
    p.sub = IFE.Label(p, "GameFontHighlightSmall", "muted")
    p.sub:SetPoint("TOP", title, "BOTTOM", 0, -6)
    local rule = IFE.Divider(p)
    rule:SetPoint("TOPLEFT", 30, -58); rule:SetPoint("TOPRIGHT", -30, -58)
    p.keys = {}
    local kw, kh, gap = 44, 30, 6
    local x0 = (560 - (PER_ROW * kw + (PER_ROW - 1) * gap)) / 2
    for i = 1, Count() do
        local b = IFE.Button(p, kw, kh, tostring(i), { kind = "key", bg = C.fresh, size = 13 }, function() self:LoadPuzzle(i) end)
        b:SetPoint("TOPLEFT", x0 + ((i - 1) % PER_ROW) * (kw + gap), -70 - math.floor((i - 1) / PER_ROW) * (kh + gap))
        IFE.Tooltip(b, function() return "Word Trail #" .. i end, function()
            return "\"" .. InFlightEntertainment_WordTrails[i].clue .. "\"" .. (b.state and ("\n" .. b.state) or "")
        end)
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

-- "solved" / "started" / "fresh" for the archive and tests
function G:PuzzleState(i)
    local db = DB()
    if db.solvedIds[Key(i)] then return "solved" end
    local rec = db.archive[Key(i)]
    if Valid(rec, i) and ((type(rec.f) == "table" and #rec.f > 0) or (type(rec.b) == "table" and #rec.b > 0)) then return "started" end
    local d = db.daily
    local ti, own = TodayId(IFE.DayNumber(), d)
    if own and ti == i and type(d.f) == "table" and (#d.f > 0 or #(d.b or {}) > 0) then return "started" end
    return "fresh"
end

function G:ShowArchive()
    self:ClearSelection()
    self.statsPanel:Hide()
    local p = self.archivePanel
    local solved = 0
    for i, b in ipairs(p.keys) do
        local st = self:PuzzleState(i)
        b.state = st == "solved" and "Solved" or (st == "started" and "In progress" or nil)
        if st == "solved" then solved = solved + 1 end
        b:SetStyleColors(st == "solved" and C.solved or (st == "started" and C.started or C.fresh))
    end
    p.sub:SetText(string.format("%d puzzles, %d solved. Pick one to play.", #p.keys, solved))
    p:Show()
end

---------------------------------------------------------------------------
function G:OnShow()
    if not self.P then
        local last = DB().last
        local lastId = last and (last.key ~= nil and IndexOf(last.key) or (last.key == nil and last.pid))
        if last and last.mode == "archive" and lastId and InFlightEntertainment_WordTrails[lastId] then
            self:LoadPuzzle(lastId)
        else
            self:LoadDaily()
        end
    elseif self.mode == "daily" and self.day ~= IFE.DayNumber() then
        self:LoadDaily()
    end
end

function G:OnHide()
    self:ClearSelection()
    if self.P then self:Save() end
end

-- exported for the offline tests
IFE.WordTrailsParse = Parse
IFE.WordTrailsInDict = InDict
IFE.WordTrailsDailyId = DailyId
IFE.WordTrailsKey = Key

IFE:RegisterGame({
    key = "wordtrails",
    title = "Word Trails",
    accent = "#9cc985",
    description = "Every letter belongs to a hidden themed word. Find them all and the Trail word that runs across the grid.",
    create = function(f)
        local self = setmetatable({ frame = f }, G)
        self:Build()
        f:HookScript("OnHide", function() self:OnHide() end)
        return self
    end,
    status = function()
        local db = DB()
        local d, today = db.daily, IFE.DayNumber()
        local id, own = TodayId(today, d)
        if own then
            if d.done then return "Today's trail solved in " .. FmtTime(d.t) end
            local P, n = Parse(id), 0
            for _, w in ipairs(type(d.f) == "table" and d.f or {}) do if P.byWord[w] then n = n + 1 end end
            if n > 0 then return string.format("Today's trail: %d of %d words found", n, #P.words) end
        end
        return "Today's trail is waiting"
    end,
    drawIcon = function(icon)
        -- 4x4 parchment squares: a green theme word and a gold trail running across
        local bg = IFE.Rect(icon, "BACKGROUND", C.edge)
        bg:SetPoint("TOPLEFT", 2, -2); bg:SetPoint("BOTTOMRIGHT", -2, 2)
        local letters = { "W", "O", "R", "D", "T", "R", "A", "I", "L", "S", "E", "N", "P", "A", "T", "H" }
        local kind = { [1] = "t", [6] = "t", [7] = "t", [4] = "t", [3] = "t", [9] = "w", [13] = "w", [14] = "w", [15] = "w" }
        local pos = {}
        for i = 1, 16 do
            local r, c = math.floor((i - 1) / 4), (i - 1) % 4
            local hex = kind[i] == "t" and C.trail or (kind[i] == "w" and C.theme or C.paper)
            local t = IFE.Rect(icon, "BORDER", hex)
            t:SetSize(18, 18)
            t:SetPoint("TOPLEFT", 4 + c * 19.5, -4 - r * 19.5)
            pos[i] = { 13 + c * 19.5, -(13 + r * 19.5) }
            local fs = IFE.Text(icon, 12, C.ink, IFE.FONT)
            fs:SetPoint("CENTER", t, "CENTER", 0, -1)
            fs:SetText(letters[i])
        end
        if icon.CreateLine then
            local function link(a, b, hex)
                local ln = icon:CreateLine(nil, "ARTWORK")
                if not ln then return end
                ln:SetThickness(4)
                ln:SetColorTexture(IFE.Hex(hex))
                ln:SetStartPoint("TOPLEFT", icon, pos[a][1], pos[a][2])
                ln:SetEndPoint("TOPLEFT", icon, pos[b][1], pos[b][2])
            end
            link(1, 6, C.trailLine); link(6, 7, C.trailLine); link(7, 3, C.trailLine); link(3, 4, C.trailLine)
            link(9, 13, C.themeLine); link(13, 14, C.themeLine); link(14, 15, C.themeLine)
        end
    end,
})
