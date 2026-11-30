-- Word Wheel: spell words by dragging across a wheel of letters (or by typing them).
-- Words that belong to the crossword-style grid above the wheel fill it in; any other
-- real word made from the wheel is a bonus word (every 10 earn a hint). Sequential levels
-- grow from 4-letter wheels to 7-letter ones. Levels and the word list live in
-- Data/WordWheelPuzzles.lua (built and validated by tools/wordwheel_gen.py).
local _, IFE = ...

local C = {
    paper = "#e9dcbc", blank = "#a8977a", lines = "#3b2c1b", ink = "#2a1d10", hint = "#2c5aa0",
    flash = "#f2c94c", disc = "#16120e", tile = "#e9dcbc", tileSel = "#f2c94c", line = "#f2c94c",
    good = "#6aaa64", bonus = "#f2c94c", bad = "#e06666",
}
local GRID_TOP, GRID_W, GRID_H, CELL_MAX, GAP = 38, 660, 262, 42, 2
local WHEEL, RADIUS, TILE = 196, 68, 48
local WHEEL_TOP = 346
local BONUS_PER_HINT, LEVELS_PER_HINT, START_HINTS = 10, 3, 3
local LINE_THICK = 7

local function DB()
    local db = IFE.db.wordwheel
    db.level = tonumber(db.level) or 1
    if db.hints == nil then db.hints = START_HINTS end
    db.bonusProgress = db.bonusProgress or 0
    db.found = type(db.found) == "table" and db.found or {}
    db.revealed = type(db.revealed) == "table" and db.revealed or {}
    db.bonus = type(db.bonus) == "table" and db.bonus or {}
    db.stats = type(db.stats) == "table" and db.stats or {}
    local s = db.stats
    s.levels = s.levels or 0; s.words = s.words or 0; s.bonus = s.bonus or 0
    return db
end

local function Count() return #InFlightEntertainment_WordWheelLevels end

-- accepted words (grid + bonus): one space-separated string per word length (~20k words).
-- Searched in place rather than copied into a table, to keep memory down.
local padded = {}
local function IsWord(w)
    if type(w) ~= "string" or not w:match("^%u+$") then return false end
    local n = #w
    local s = padded[n]
    if not s then
        local raw = InFlightEntertainment_WordWheelDict and InFlightEntertainment_WordWheelDict[n]
        if not raw then return false end
        s = " " .. raw .. " "
        padded[n] = s
    end
    return s:find(" " .. w .. " ", 1, true) ~= nil
end

local function Sorted(s)
    local t = {}
    for ch in s:gmatch(".") do t[#t + 1] = ch end
    table.sort(t)
    return table.concat(t)
end

-- can `word` be spelt from the wheel letters (each letter once)?
local function Formable(word, letters)
    local have = {}
    for ch in letters:gmatch(".") do have[ch] = (have[ch] or 0) + 1 end
    for ch in word:gmatch(".") do
        if not have[ch] or have[ch] == 0 then return false end
        have[ch] = have[ch] - 1
    end
    return true
end

---------------------------------------------------------------------------
-- Level model: words = { { word, r, c, dir, cells = { key... } } }, cells[key] = { r, c, ch }
---------------------------------------------------------------------------
local cache = {}
local function Parse(n)
    if cache[n] then return cache[n] end
    local e = InFlightEntertainment_WordWheelLevels[n]
    local P = { n = n, letters = e[1], sig = Sorted(e[1]), words = {}, byWord = {}, cells = {}, cellList = {}, rows = 0, cols = 0, ok = true }
    for i = 2, #e do
        local w, r, c, d = e[i]:match("^(%u+) (%d+) (%d+) ([AD])$")
        r, c = tonumber(r), tonumber(c)
        local entry = { word = w, r = r, c = c, dir = d, cells = {} }
        for k = 1, #w do
            local rr, cc = d == "D" and r + k - 1 or r, d == "A" and c + k - 1 or c
            local key = rr .. ":" .. cc
            local ch = w:sub(k, k)
            local cell = P.cells[key]
            if cell then
                if cell.ch ~= ch then P.ok = false end
            else
                cell = { r = rr, c = cc, ch = ch, key = key }
                P.cells[key] = cell
                P.cellList[#P.cellList + 1] = cell
            end
            entry.cells[k] = key
            P.rows, P.cols = math.max(P.rows, rr), math.max(P.cols, cc)
        end
        P.words[#P.words + 1] = entry
        P.byWord[w] = entry
    end
    table.sort(P.cellList, function(a, b) if a.r ~= b.r then return a.r < b.r end return a.c < b.c end)
    cache[n] = P
    return P
end
IFE.WordWheelParse = Parse
IFE.WordWheelIsWord = IsWord
IFE.WordWheelFormable = Formable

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
    self.wordsBtn = IFE.Button(f, 100, 22, "Level Info", { size = 12 }, function() self:ShowInfo() end)
    self.wordsBtn:SetPoint("TOPRIGHT", -2, -3)
    IFE.Tooltip(self.wordsBtn, "Level Info", "The words in this level, the bonus words you've found and your statistics.")
    local sep = IFE.Divider(f, "BORDER")
    sep:SetPoint("TOPLEFT", 0, -30); sep:SetPoint("TOPRIGHT", 0, -30)

    -- grid (cells are pooled textures on one holder frame)
    self.holder = CreateFrame("Frame", nil, f)
    self.holder:SetSize(10, 10)
    self.cellPool = {}

    -- word in progress
    local pv = CreateFrame("Frame", nil, f)
    pv:SetSize(60, 34)
    pv:SetPoint("TOP", 0, -(GRID_TOP + GRID_H + 6))
    IFE.Skin(pv, "panel", { tooltip = true, inset = 3 })
    pv.text = IFE.Text(pv, 20, "#ffffff", IFE.FONT, "OUTLINE")
    pv.text:SetPoint("CENTER", 0, 0)
    pv:Hide()
    self.preview = pv

    -- the wheel
    local wheel = CreateFrame("Frame", nil, f)
    wheel:SetSize(WHEEL, WHEEL)
    wheel:SetPoint("TOP", 0, -WHEEL_TOP)
    local shadow = wheel:CreateTexture(nil, "BACKGROUND", nil, -2)
    shadow:SetTexture(IFE.MEDIA .. "circle"); shadow:SetVertexColor(0, 0, 0, 0.5)
    shadow:SetPoint("TOPLEFT", -6, 6); shadow:SetPoint("BOTTOMRIGHT", 6, -6)
    local disc = wheel:CreateTexture(nil, "BACKGROUND", nil, -1)
    disc:SetTexture(IFE.MEDIA .. "circle"); disc:SetVertexColor(IFE.Hex(C.disc)); disc:SetAlpha(0.9)
    disc:SetAllPoints()
    local rim = wheel:CreateTexture(nil, "BORDER")
    rim:SetTexture(IFE.MEDIA .. "ring"); rim:SetVertexColor(IFE.RGB(IFE.THEME.edge))
    rim:SetAllPoints()
    local hub = wheel:CreateTexture(nil, "BORDER")
    hub:SetTexture(IFE.MEDIA .. "ring"); hub:SetVertexColor(IFE.RGB(IFE.THEME.edge)); hub:SetAlpha(0.35)
    hub:SetSize(44, 44); hub:SetPoint("CENTER")
    self.wheel = wheel

    -- connecting lines: one per link plus the rubber band to the cursor (pooled)
    self.lines = {}
    for i = 1, 7 do
        local ln = wheel.CreateLine and wheel:CreateLine(nil, "ARTWORK")
        if not ln then self.lines = nil; break end
        ln:SetThickness(LINE_THICK)
        ln:SetColorTexture(IFE.Hex(C.line))
        ln:SetAlpha(0.85)
        ln:Hide()
        self.lines[i] = ln
    end

    self.tiles = {}
    for i = 1, 7 do
        local t = CreateFrame("Button", nil, wheel)
        t:SetSize(TILE, TILE)
        t.bg = t:CreateTexture(nil, "BACKGROUND")
        t.bg:SetTexture(IFE.MEDIA .. "circle"); t.bg:SetAllPoints()
        t.edge = t:CreateTexture(nil, "BORDER")
        t.edge:SetTexture(IFE.MEDIA .. "ring"); t.edge:SetAllPoints()
        t.edge:SetVertexColor(IFE.Hex("#6b5a43"))
        t.letter = IFE.Text(t, 26, C.ink, IFE.FONT, "")
        t.letter:SetPoint("CENTER", 0, 0)
        t.index = i
        t:RegisterForClicks("LeftButtonUp")
        t:SetScript("OnMouseDown", function(_, button) if button == "LeftButton" or button == nil then self:DragStart(i) end end)
        t:SetScript("OnMouseUp", function() self:DragEnd() end)
        self.tiles[i] = t
    end
    wheel:SetScript("OnUpdate", function(_, e) self:OnUpdate(e) end)

    -- buttons either side of the wheel
    self.shuffleBtn = IFE.Button(f, 120, 26, "Shuffle", { size = 13 }, function() self:Shuffle() end)
    self.shuffleBtn:SetPoint("RIGHT", wheel, "LEFT", -48, 22)
    IFE.Tooltip(self.shuffleBtn, "Shuffle", "Rearrange the letters on the wheel (or press Space).")
    self.hintBtn = IFE.Button(f, 120, 26, "Hint", { size = 13 }, function() self:Hint() end)
    self.hintBtn:SetPoint("TOP", self.shuffleBtn, "BOTTOM", 0, -10)
    IFE.Tooltip(self.hintBtn, "Hint", function()
        return "Reveal one letter in the grid.\nYou earn a hint for every " .. BONUS_PER_HINT .. " bonus words and every " .. LEVELS_PER_HINT .. " levels you complete."
    end)

    local bp = CreateFrame("Frame", nil, f)
    bp:SetSize(150, 74)
    bp:SetPoint("LEFT", wheel, "RIGHT", 40, 14)
    IFE.Skin(bp, "panel", { tooltip = true, inset = 3 })
    bp.title = IFE.Label(bp, "GameFontNormal", "heading")
    bp.title:SetPoint("TOP", 0, -10)
    bp.title:SetText("Bonus Words")
    bp.track = IFE.Rect(bp, "ARTWORK", "#000000", 0.5)
    bp.track:SetPoint("TOPLEFT", 14, -32); bp.track:SetSize(122, 12)
    bp.bar = IFE.Bar(bp, C.bonus, "OVERLAY")
    bp.bar:SetPoint("TOPLEFT", bp.track, "TOPLEFT"); bp.bar:SetHeight(12)
    bp.count = IFE.Label(bp, "GameFontHighlightSmall", "muted")
    bp.count:SetPoint("TOP", bp.track, "BOTTOM", 0, -6)
    IFE.Tooltip(bp, "Bonus Words", "Real words that aren't in the grid. Every " .. BONUS_PER_HINT .. " bonus words earn a free hint.")
    self.bonusPanel = bp

    self.help = IFE.Label(f, "GameFontHighlightSmall", "muted")
    self.help:SetPoint("BOTTOMLEFT", 2, 2)
    self.help:SetWidth(170); self.help:SetJustifyH("LEFT")
    self.help:SetText("Drag across the letters, or type the word and press Enter.")

    self.toast = IFE.Toast(f)
    self.toast:SetPoint("TOP", 0, -(GRID_TOP + GRID_H + 4))

    local shake = pv:CreateAnimationGroup()
    for i, dx in ipairs({ -6, 12, -12, 12, -6 }) do
        local a = shake:CreateAnimation("Translation"); a:SetOffset(dx, 0); a:SetDuration(0.05); a:SetOrder(i)
    end
    self.shake = shake

    self:BuildDone()
    self:BuildInfo()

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

function G:GetCell(i)
    local cell = self.cellPool[i]
    if cell then return cell end
    local h = self.holder
    cell = {}
    cell.edge = IFE.Rect(h, "BACKGROUND", C.lines)
    cell.bg = IFE.Rect(h, "BORDER", C.blank)
    cell.bg:SetPoint("TOPLEFT", cell.edge, "TOPLEFT", 1, -1)
    cell.bg:SetPoint("BOTTOMRIGHT", cell.edge, "BOTTOMRIGHT", -1, 1)
    cell.letter = IFE.Text(h, 20, C.ink, IFE.FONT, "")
    cell.letter:SetPoint("CENTER", cell.edge, "CENTER", 0, -1)
    self.cellPool[i] = cell
    return cell
end

---------------------------------------------------------------------------
-- Keyboard capture: letters/Enter/Backspace/Space go to the game while it's open.
-- Everything else (Escape, movement keys with modifiers, chat) still reaches the client.
---------------------------------------------------------------------------
function G:UpdateKeyboardCapture()
    local want = self.frame:IsVisible() and not IFE.InCombat()
    pcall(self.frame.EnableKeyboard, self.frame, want and true or false)
    if want then pcall(self.frame.SetPropagateKeyboardInput, self.frame, true) end
end

function G:OnKey(key)
    local handled = false
    if not (IsControlKeyDown() or IsAltKeyDown()) and not self.infoPanel:IsShown() then
        if self.donePanel:IsShown() then
            handled = key == "ENTER" or key == "SPACE"
        elseif not self.complete then
            handled = key == "ENTER" or key == "BACKSPACE" or key == "SPACE" or key:match("^%u$") ~= nil
        end
    end
    if IFE.InCombat() then handled = false end -- combat: keys belong to the player, not the game
    if not InCombatLockdown() then pcall(self.frame.SetPropagateKeyboardInput, self.frame, not handled) end
    if not handled then return end
    if self.donePanel:IsShown() then self:NextLevel() return end
    self:Input(key)
end

-- typed input: letters pick the first free tile with that letter
function G:Input(k)
    if self.complete then return end
    if k == "ENTER" then
        self:Submit()
    elseif k == "BACKSPACE" then
        if #self.sel > 0 then self.sel[#self.sel] = nil; self:RefreshSelection() end
    elseif k == "SPACE" then
        self:Shuffle()
    elseif #k == 1 then
        if self.dragging then return end
        for i = 1, #self.P.letters do
            if self.tiles[i].ch == k and not self.used[i] then
                self:AddTile(i)
                return
            end
        end
        self.shake:Play()
    end
end

---------------------------------------------------------------------------
-- Wheel: layout, drag tracking, lines
---------------------------------------------------------------------------
local function SlotXY(slot, n)
    local a = math.pi / 2 - (slot - 1) * 2 * math.pi / n
    return WHEEL / 2 + RADIUS * math.cos(a), WHEEL / 2 + RADIUS * math.sin(a)
end

function G:PlaceTile(i, x, y)
    local t = self.tiles[i]
    t.x, t.y = x, y
    t:ClearAllPoints()
    t:SetPoint("CENTER", self.wheel, "BOTTOMLEFT", x, y)
end

function G:LayoutWheel(animate)
    local n = #self.P.letters
    for i = 1, 7 do
        local t = self.tiles[i]
        if i <= n then
            local x, y = SlotXY(self.slot[i], n)
            if animate then
                t.fromX, t.fromY, t.toX, t.toY = t.x or x, t.y or y, x, y
            else
                self:PlaceTile(i, x, y)
            end
            t:Show()
        else
            t:Hide()
        end
    end
    if animate then self.anim = 0 end
end

function G:Shuffle()
    if self.dragging then return end
    local n = #self.P.letters
    local old = {}
    for i = 1, n do old[i] = self.slot[i] end
    -- a fresh order that moves at least one letter
    for _ = 1, 10 do
        local perm = {}
        for i = 1, n do perm[i] = i end
        IFE.Shuffle(perm)
        local same = true
        for i = 1, n do if perm[i] ~= old[i] then same = false end end
        self.slot = perm
        if not same then break end
    end
    self:ClearSelection()
    self:LayoutWheel(true)
end

-- cursor position in wheel coordinates
function G:CursorXY()
    local x, y = GetCursorPosition()
    local s = self.wheel:GetEffectiveScale() or 1
    return x / s - (self.wheel:GetLeft() or 0), y / s - (self.wheel:GetBottom() or 0)
end

function G:TileAt(x, y)
    local r2 = (TILE / 2) * (TILE / 2)
    for i = 1, #self.P.letters do
        local t = self.tiles[i]
        if t.x and (x - t.x) ^ 2 + (y - t.y) ^ 2 <= r2 then return i end
    end
end

function G:DragStart(i)
    if self.complete or self.anim then return end
    self:ClearSelection()
    self.dragging = true
    self:AddTile(i)
end

function G:DragEnd()
    if not self.dragging then return end
    self.dragging = false
    if #self.sel >= 2 then self:Submit() else self:ClearSelection() end
end

function G:AddTile(i)
    if self.used[i] then return end
    self.used[i] = true
    self.sel[#self.sel + 1] = i
    self:RefreshSelection()
end

function G:OnUpdate(e)
    if self.anim then
        self.anim = self.anim + e
        local p = math.min(1, self.anim / 0.25)
        p = p * p * (3 - 2 * p)
        for i = 1, #self.P.letters do
            local t = self.tiles[i]
            if t.toX then self:PlaceTile(i, t.fromX + (t.toX - t.fromX) * p, t.fromY + (t.toY - t.fromY) * p) end
        end
        if p >= 1 then
            self.anim = nil
            for i = 1, 7 do self.tiles[i].toX = nil end
        end
    end
    if not self.dragging then return end
    if IsMouseButtonDown and not IsMouseButtonDown("LeftButton") then self:DragEnd() return end
    local x, y = self:CursorXY()
    local i = self:TileAt(x, y)
    if i then
        if not self.used[i] then
            self:AddTile(i)
        elseif #self.sel >= 2 and self.sel[#self.sel - 1] == i then
            -- dragging back onto the previous letter takes the last one off
            self.used[self.sel[#self.sel]] = nil
            self.sel[#self.sel] = nil
            self:RefreshSelection()
        end
    end
    self:UpdateBand(x, y)
end

function G:UpdateBand(x, y)
    local band = self.lines and self.lines[7]
    if not band then return end
    local last = self.sel[#self.sel]
    if self.dragging and last then
        band:SetStartPoint("CENTER", self.tiles[last])
        band:SetEndPoint("BOTTOMLEFT", self.wheel, x, y)
        band:Show()
    else
        band:Hide()
    end
end

function G:CurrentWord()
    local t = {}
    for k, i in ipairs(self.sel) do t[k] = self.tiles[i].ch end
    return table.concat(t)
end

function G:RefreshSelection()
    wipe(self.used)
    for _, i in ipairs(self.sel) do self.used[i] = true end
    for i = 1, 7 do
        local t = self.tiles[i]
        local on = self.used[i]
        t.bg:SetVertexColor(IFE.Hex(on and C.tileSel or C.tile))
        t.edge:SetVertexColor(IFE.Hex(on and "#ffffff" or "#6b5a43"))
    end
    if self.lines then
        for k = 1, 6 do
            local ln = self.lines[k]
            local a, b = self.sel[k], self.sel[k + 1]
            if a and b then
                ln:SetStartPoint("CENTER", self.tiles[a])
                ln:SetEndPoint("CENTER", self.tiles[b])
                ln:Show()
            else
                ln:Hide()
            end
        end
        if not self.dragging then self.lines[7]:Hide() end
    end
    local w = self:CurrentWord()
    if w == "" then
        self.preview:Hide()
    else
        self.toast:Hide()
        self.preview.text:SetText(w)
        self.preview:SetWidth(math.max(60, self.preview.text:GetStringWidth() + 34))
        self.preview:Show()
    end
end

function G:ClearSelection()
    wipe(self.sel)
    self:RefreshSelection()
end

---------------------------------------------------------------------------
-- Words, hints, levels
---------------------------------------------------------------------------
function G:Say(msg, color, time)
    self.toast.text:SetTextColor(IFE.Hex(color or "#ffffff"))
    self.toast:Show_(msg, time or 1.2)
end

function G:Submit()
    local w = self:CurrentWord()
    self:ClearSelection()
    if #w == 0 then return end
    if #w < 3 then self:Say("Too short", C.bad); self.shake:Play(); return "short" end
    local db = DB()
    local entry = self.P.byWord[w]
    if entry then
        if self.found[w] then self:Say("Already found", "#ffffff"); return "again" end
        self:FindWord(entry, true)
        return "found"
    end
    if IsWord(w) and Formable(w, self.P.letters) then
        if self.bonus[w] then self:Say("Bonus word already found", "#ffffff"); return "again" end
        self.bonus[w] = true
        db.bonus[#db.bonus + 1] = w
        db.stats.bonus = db.stats.bonus + 1
        db.bonusProgress = db.bonusProgress + 1
        if db.bonusProgress >= BONUS_PER_HINT then
            db.bonusProgress = 0
            db.hints = db.hints + 1
            self:Say("Bonus word!  +1 hint", C.bonus, 1.6)
        else
            self:Say("Bonus word!", C.bonus)
        end
        self:UpdateBar()
        return "bonus"
    end
    self:Say("Not a word", C.bad)
    self.shake:Play()
    return "bad"
end

function G:IsFilled(key)
    if self.revealed[key] then return true end
    for _, e in ipairs(self.P.words) do
        if self.found[e.word] then
            for _, k in ipairs(e.cells) do if k == key then return true end end
        end
    end
    return false
end

function G:FindWord(entry, fresh)
    local db = DB()
    self.found[entry.word] = true
    db.found[#db.found + 1] = entry.word
    db.stats.words = db.stats.words + 1
    if fresh then
        self:Say(entry.word, C.good, 1)
        self.flash = {}
        for _, k in ipairs(entry.cells) do self.flash[k] = true end
        local token = {}
        self.flashToken = token
        C_Timer.After(0.6, function()
            if self.flashToken == token then self.flash = nil; self:RenderGrid() end
        end)
    end
    self:RenderGrid()
    self:UpdateBar()
    self:CheckComplete()
end

-- words whose squares are all filled in (by hints) count as found
function G:SweepFilled()
    for _, e in ipairs(self.P.words) do
        if not self.found[e.word] then
            local all = true
            for _, k in ipairs(e.cells) do if not self:IsFilled(k) then all = false; break end end
            if all then self:FindWord(e, false) end
        end
    end
end

function G:Hint()
    if self.complete then return end
    local db = DB()
    if db.hints <= 0 then
        self:Say("No hints left: find bonus words to earn more", "#ffffff", 2)
        return false
    end
    for _, e in ipairs(self.P.words) do
        if not self.found[e.word] then
            for _, k in ipairs(e.cells) do
                if not self:IsFilled(k) then
                    self.revealed[k] = true
                    db.revealed[#db.revealed + 1] = k
                    db.hints = db.hints - 1
                    self:RenderGrid()
                    self:UpdateBar()
                    self:SweepFilled()
                    return true
                end
            end
        end
    end
    return false
end

function G:CheckComplete()
    if self.complete then return end
    for _, e in ipairs(self.P.words) do if not self.found[e.word] then return end end
    local db = DB()
    self.complete = true
    db.complete = true
    db.stats.levels = db.stats.levels + 1
    self.earned = (db.stats.levels % LEVELS_PER_HINT == 0)
    if self.earned then db.hints = db.hints + 1 end
    self:ClearSelection()
    self:UpdateBar()
    C_Timer.After(0.9, function()
        if self.complete and self.frame:IsVisible() then self:ShowDone() end
    end)
end

function G:NextLevel()
    local db = DB()
    self.donePanel:Hide()
    db.level = db.level % Count() + 1
    db.key, db.complete = nil, nil
    wipe(db.found); wipe(db.revealed); wipe(db.bonus)
    self:LoadLevel()
end

---------------------------------------------------------------------------
-- Loading and drawing
---------------------------------------------------------------------------
function G:LoadLevel()
    local db = DB()
    if db.level < 1 or db.level > Count() then db.level = 1 end
    local P = Parse(db.level)
    self.P = P
    -- saved progress only counts if it belongs to this exact level
    if db.key ~= P.sig then
        db.key, db.complete = P.sig, nil
        wipe(db.found); wipe(db.revealed); wipe(db.bonus)
    end
    self.found, self.revealed, self.bonus = {}, {}, {}
    for _, w in ipairs(db.found) do if P.byWord[w] then self.found[w] = true end end
    for _, k in ipairs(db.revealed) do if P.cells[k] then self.revealed[k] = true end end
    for _, w in ipairs(db.bonus) do self.bonus[w] = true end
    self.sel, self.used = {}, {}
    self.dragging, self.anim, self.flash = false, nil, nil
    self.complete = false
    local n = #P.letters
    self.slot = {}
    for i = 1, n do
        self.slot[i] = i
        self.tiles[i].ch = P.letters:sub(i, i)
        self.tiles[i].letter:SetText(self.tiles[i].ch)
    end
    IFE.Shuffle(self.slot)
    self:LayoutWheel(false)
    self:ClearSelection()
    self.toast:Hide()
    self:LayoutGrid()
    self:RenderGrid()
    self:UpdateBar()
    -- a level finished before a reload still waits for "Next Level"
    local all = true
    for _, e in ipairs(P.words) do if not self.found[e.word] then all = false end end
    if all then
        self.complete = true
        self.earned = false
        self:ShowDone()
    end
end

function G:LayoutGrid()
    local P = self.P
    local size = math.min(CELL_MAX,
        math.floor((GRID_W - (P.cols - 1) * GAP) / P.cols),
        math.floor((GRID_H - (P.rows - 1) * GAP) / P.rows))
    self.cellSize = size
    local w = P.cols * size + (P.cols - 1) * GAP
    local h = P.rows * size + (P.rows - 1) * GAP
    self.holder:SetSize(w, h)
    self.holder:ClearAllPoints()
    self.holder:SetPoint("TOP", self.frame, "TOP", 0, -(GRID_TOP + math.floor((GRID_H - h) / 2)))
    for i = 1, math.max(#P.cellList, #self.cellPool) do
        local cell = P.cellList[i]
        if cell then
            local v = self:GetCell(i)
            v.key = cell.key
            v.edge:ClearAllPoints()
            v.edge:SetSize(size, size)
            v.edge:SetPoint("TOPLEFT", self.holder, "TOPLEFT", (cell.c - 1) * (size + GAP), -(cell.r - 1) * (size + GAP))
            v.letter:SetFont(IFE.FONT, math.floor(size * 0.6), "")
            v.edge:Show(); v.bg:Show(); v.letter:Show()
        elseif self.cellPool[i] then
            local v = self.cellPool[i]
            v.key = nil
            v.edge:Hide(); v.bg:Hide(); v.letter:Hide()
        end
    end
end

function G:RenderGrid()
    local P = self.P
    for i, cell in ipairs(P.cellList) do
        local v = self.cellPool[i]
        local inWord = false
        for _, e in ipairs(P.words) do
            if self.found[e.word] then
                for _, k in ipairs(e.cells) do if k == cell.key then inWord = true; break end end
            end
            if inWord then break end
        end
        local shown = inWord or self.revealed[cell.key]
        IFE.SetColor(v.bg, (self.flash and self.flash[cell.key]) and C.flash or (shown and C.paper or C.blank))
        v.letter:SetText(shown and cell.ch or "")
        v.letter:SetTextColor(IFE.Hex((inWord or not self.revealed[cell.key]) and C.ink or C.hint))
        v.shown = shown and true or false
    end
end

function G:UpdateBar()
    local db = DB()
    local P = self.P
    local nf = 0
    for _, e in ipairs(P.words) do if self.found[e.word] then nf = nf + 1 end end
    self.titleLabel:SetText("Level " .. P.n)
    self.subLabel:SetText(string.format("%d of %d words  -  %d letters", nf, #P.words, #P.letters))
    self.hintBtn:SetLabel("Hint (" .. db.hints .. ")")
    self.hintBtn:SetEnabled(db.hints > 0 and not self.complete)
    self.shuffleBtn:SetEnabled(not self.complete)
    local bp = self.bonusPanel
    bp.bar:SetWidth(math.max(1, 122 * db.bonusProgress / BONUS_PER_HINT))
    bp.bar:SetShown(db.bonusProgress > 0)
    bp.count:SetText(string.format("%d / %d to next hint", db.bonusProgress, BONUS_PER_HINT))
end

---------------------------------------------------------------------------
-- Level complete panel
---------------------------------------------------------------------------
function G:BuildDone()
    local p = CreateFrame("Frame", nil, self.frame)
    p:SetSize(360, 210)
    p:SetPoint("CENTER", 0, 30)
    p:SetFrameLevel(self.frame:GetFrameLevel() + 30)
    p:EnableMouse(true)
    IFE.Skin(p, "window")
    p.title = IFE.Label(p, "GameFontNormalHuge", "heading")
    p.title:SetPoint("TOP", 0, -24)
    local rule = IFE.Divider(p)
    rule:SetPoint("TOPLEFT", 30, -58); rule:SetPoint("TOPRIGHT", -30, -58)
    p.body = IFE.Label(p, "GameFontHighlight")
    p.body:SetPoint("TOP", 0, -72)
    p.body:SetWidth(300)
    p.next = IFE.Button(p, 150, 28, "Next Level", { size = 13 }, function() self:NextLevel() end)
    p.next:SetPoint("BOTTOM", 0, 24)
    p:Hide()
    self.donePanel = p
end

function G:ShowDone()
    local db = DB()
    local p = self.donePanel
    p.title:SetText("Level " .. self.P.n .. " Complete!")
    local lines = { string.format("All %d words found.", #self.P.words) }
    local nb = 0
    for _ in pairs(self.bonus) do nb = nb + 1 end
    if nb > 0 then lines[#lines + 1] = string.format("Bonus words this level: %d", nb) end
    if self.earned then lines[#lines + 1] = "|cfff2c94cYou earned a hint!|r" end
    if self.P.n == Count() then lines[#lines + 1] = "That was the last level. Next goes back to level 1." end
    lines[#lines + 1] = string.format("Levels completed: %d", db.stats.levels)
    p.body:SetText(table.concat(lines, "\n"))
    self.infoPanel:Hide()
    p:Show()
end

---------------------------------------------------------------------------
-- Level info panel: word list, bonus words, statistics
---------------------------------------------------------------------------
function G:BuildInfo()
    local p = CreateFrame("Frame", nil, self.frame)
    p:SetSize(460, 440)
    p:SetPoint("CENTER", 0, 0)
    p:SetFrameLevel(self.frame:GetFrameLevel() + 40)
    p:EnableMouse(true)
    IFE.Skin(p, "window")
    local close = IFE.CloseButton(p, function() p:Hide() end)
    close:SetPoint("TOPRIGHT", -4, -4)
    p.title = IFE.Label(p, "GameFontNormalLarge", "heading")
    p.title:SetPoint("TOP", 0, -22)
    local h1 = IFE.Label(p, "GameFontNormal", "heading")
    h1:SetPoint("TOPLEFT", 30, -52); h1:SetText("Words")
    local r1 = IFE.Divider(p); r1:SetPoint("TOPLEFT", h1, "BOTTOMLEFT", 0, -3); r1:SetWidth(400)
    p.words = IFE.Label(p, "GameFontHighlight")
    p.words:SetPoint("TOPLEFT", h1, "BOTTOMLEFT", 0, -10)
    p.words:SetWidth(400); p.words:SetJustifyH("LEFT")
    local h2 = IFE.Label(p, "GameFontNormal", "heading")
    h2:SetPoint("TOPLEFT", 30, -196); h2:SetText("Bonus words this level")
    local r2 = IFE.Divider(p); r2:SetPoint("TOPLEFT", h2, "BOTTOMLEFT", 0, -3); r2:SetWidth(400)
    p.bonus = IFE.Label(p, "GameFontHighlightSmall")
    p.bonus:SetPoint("TOPLEFT", h2, "BOTTOMLEFT", 0, -10)
    p.bonus:SetWidth(400); p.bonus:SetJustifyH("LEFT")
    local h3 = IFE.Label(p, "GameFontNormal", "heading")
    h3:SetPoint("TOPLEFT", 30, -316); h3:SetText("Statistics")
    local r3 = IFE.Divider(p); r3:SetPoint("TOPLEFT", h3, "BOTTOMLEFT", 0, -3); r3:SetWidth(400)
    p.stats = IFE.Label(p, "GameFontHighlight")
    p.stats:SetPoint("TOPLEFT", h3, "BOTTOMLEFT", 0, -10)
    p.stats:SetWidth(400); p.stats:SetJustifyH("LEFT")
    p:Hide()
    self.infoPanel = p
end

function G:ShowInfo()
    local db = DB()
    local p, P = self.infoPanel, self.P
    p.title:SetText(string.format("Level %d of %d", P.n, Count()))
    local parts = {}
    for _, e in ipairs(P.words) do
        if self.found[e.word] then
            parts[#parts + 1] = "|cff6aaa64" .. e.word .. "|r"
        else
            local s = {}
            for k, key in ipairs(e.cells) do s[k] = self:IsFilled(key) and e.word:sub(k, k) or "_" end
            parts[#parts + 1] = "|cff9d9d9d" .. table.concat(s, " ") .. "|r"
        end
    end
    p.words:SetText(table.concat(parts, "    "))
    local b = {}
    for _, w in ipairs(db.bonus) do b[#b + 1] = w end
    p.bonus:SetText(#b > 0 and table.concat(b, ", ") or "None yet. Any real word you can make from the wheel counts.")
    p.stats:SetText(string.format("Levels completed: %d\nGrid words found: %d\nBonus words found: %d\nHints: %d   (bonus words toward next: %d/%d)",
        db.stats.levels, db.stats.words, db.stats.bonus, db.hints, db.bonusProgress, BONUS_PER_HINT))
    p:SetShown(not p:IsShown())
end

function G:OnShow()
    if not self.P then
        self:LoadLevel()
    elseif self.complete and not self.donePanel:IsShown() then
        self:ShowDone() -- the window was closed during the level-complete pause
    end
    self:UpdateKeyboardCapture()
end

function G:OnHide()
    self.dragging = false
    self:ClearSelection()
    pcall(self.frame.EnableKeyboard, self.frame, false)
end

---------------------------------------------------------------------------
IFE:RegisterGame({
    key = "wordwheel",
    title = "Word Wheel",
    accent = "#e6b85c",
    description = "Spell words from a wheel of letters to fill the grid. Hundreds of levels, bonus words and hints.",
    create = function(f)
        local self = setmetatable({ frame = f }, G)
        self:Build()
        f:HookScript("OnHide", function() self:OnHide() end)
        return self
    end,
    status = function()
        local db = IFE.db.wordwheel
        local n = tonumber(db.level) or 1
        if n < 1 or n > Count() then n = 1 end
        local P = Parse(n)
        local found = 0
        if db.key == P.sig and type(db.found) == "table" then
            for _, w in ipairs(db.found) do if P.byWord[w] then found = found + 1 end end
        end
        if found >= #P.words then return "Level " .. n .. " complete!" end
        if found > 0 then return string.format("Level %d: %d of %d words", n, found, #P.words) end
        return "Level " .. n .. " is waiting"
    end,
    drawIcon = function(icon)
        local disc = icon:CreateTexture(nil, "BACKGROUND")
        disc:SetTexture(IFE.MEDIA .. "circle"); disc:SetVertexColor(IFE.Hex(C.disc))
        disc:SetSize(80, 80); disc:SetPoint("CENTER")
        local rim = icon:CreateTexture(nil, "BORDER")
        rim:SetTexture(IFE.MEDIA .. "ring"); rim:SetVertexColor(IFE.RGB(IFE.THEME.edge))
        rim:SetSize(80, 80); rim:SetPoint("CENTER")
        local letters = { "W", "O", "R", "D", "S", "E" }
        local pts = {}
        for i = 1, #letters do
            local a = math.pi / 2 - (i - 1) * 2 * math.pi / #letters
            pts[i] = { 25 * math.cos(a), 25 * math.sin(a) }
        end
        -- W-O-R-D joined like a word being traced
        if icon.CreateLine then
            for i = 1, 3 do
                local ln = icon:CreateLine(nil, "BORDER")
                if ln then
                    ln:SetThickness(4)
                    ln:SetColorTexture(IFE.Hex(C.line))
                    ln:SetStartPoint("CENTER", icon, pts[i][1], pts[i][2])
                    ln:SetEndPoint("CENTER", icon, pts[i + 1][1], pts[i + 1][2])
                end
            end
        end
        for i, ch in ipairs(letters) do
            local x, y = pts[i][1], pts[i][2]
            local t = icon:CreateTexture(nil, "ARTWORK")
            t:SetTexture(IFE.MEDIA .. "circle")
            t:SetVertexColor(IFE.Hex(i <= 4 and C.tileSel or C.tile))
            t:SetSize(24, 24); t:SetPoint("CENTER", x, y)
            local fs = IFE.Text(icon, 14, C.ink, IFE.FONT, "")
            fs:SetPoint("CENTER", t, "CENTER", 0, 0)
            fs:SetText(ch)
        end
    end,
})
