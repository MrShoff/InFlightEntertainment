-- Hits and Blows: a code-breaking game in the bulls-and-cows / Mastermind family.
-- A hidden code of 4 gems; each guess is answered with Hits (right gem, right spot) and
-- Blows (right gem, wrong spot). 10 guesses. Normal: 6 gems, no repeats. Hard: 7 gems,
-- repeats allowed. A daily code per difficulty (with streaks) plus unlimited practice.
-- Every game in progress lives in IFE.db.hitsblows and survives /reload.
local _, IFE = ...
local T = IFE.THEME

local SLOTS, MAX_GUESSES = 4, 10
local DIFFS = { "normal", "hard" }
local DIFF = {
    normal = { name = "Normal", colors = 6, repeats = false },
    hard = { name = "Hard", colors = 7, repeats = true },
}
-- each gem has its own colour AND its own cut (see tools/hitsblows_art.py)
local GEMS = {
    { name = "Ruby", cut = "round", hex = "#d21c2c" },
    { name = "Sapphire", cut = "square", hex = "#2458de" },
    { name = "Emerald", cut = "emerald-cut", hex = "#1ea848" },
    { name = "Topaz", cut = "triangle", hex = "#f0c424" },
    { name = "Amethyst", cut = "diamond", hex = "#9640d2" },
    { name = "Moonstone", cut = "hexagon", hex = "#dee4ec" },
    { name = "Fire Opal", cut = "teardrop", hex = "#f47818" },
}
local C = { well = "#120e0a", active = "#d1a86e", key = "#2a2119", hole = "#0e0b08", miss = "#3a2e22" }
local WIN_MSG = { "Mind reader!", "Uncanny!", "Brilliant!", "Excellent!", "Great work!", "Well cracked!", "Nicely done!", "Solid!", "Close call!", "Phew!" }

local function GemTex(k) return IFE.MEDIA .. "hitsblows_gem" .. k end
local PEG_HIT, PEG_BLOW, SOCKET = IFE.MEDIA .. "hitsblows_hit", IFE.MEDIA .. "hitsblows_blow", IFE.MEDIA .. "hitsblows_socket"

---------------------------------------------------------------------------
-- Rules (pure functions, exposed on IFE.HitsBlows for the tests)
---------------------------------------------------------------------------
-- Hits = same gem in the same slot. Blows = gems in common (each code gem matched at
-- most once) minus the hits, so a repeated gem never scores more than it appears.
local function Score(code, guess)
    local hits, cc, gc = 0, {}, {}
    for i = 1, SLOTS do
        if code[i] == guess[i] then hits = hits + 1 end
        cc[code[i]] = (cc[code[i]] or 0) + 1
        gc[guess[i]] = (gc[guess[i]] or 0) + 1
    end
    local common = 0
    for g, n in pairs(gc) do common = common + math.min(n, cc[g] or 0) end
    return hits, common - hits
end

-- Park-Miller generator, exact in Lua 5.1 doubles (16807 * 2^31 < 2^53)
local function Rng(seed)
    local s = seed % 2147483646 + 1
    return function(n)
        s = (s * 16807) % 2147483647
        return s % n + 1
    end
end

local function MakeCode(diff, rand)
    local d, code = DIFF[diff], {}
    if d.repeats then
        for i = 1, SLOTS do code[i] = rand(d.colors) end
    else
        local pool = {}
        for k = 1, d.colors do pool[k] = k end
        for i = 1, SLOTS do -- partial Fisher-Yates
            local j = i + rand(d.colors - i + 1) - 1
            pool[i], pool[j] = pool[j], pool[i]
            code[i] = pool[i]
        end
    end
    return code
end

local function DailyCode(diff, day)
    local rand = Rng(day * 7919 + (diff == "hard" and 104729 or 1299709))
    for _ = 1, 4 do rand(2) end -- warm up so neighbouring days differ
    return MakeCode(diff, rand)
end

local function SameCode(a, b)
    for i = 1, SLOTS do if a[i] ~= b[i] then return false end end
    return true
end

local function CodeOK(c, diff, allowEmpty)
    if type(c) ~= "table" then return false end
    local n, seen = DIFF[diff].colors, {}
    for i = 1, SLOTS do
        local v = c[i]
        if type(v) ~= "number" or v ~= math.floor(v) or v < (allowEmpty and 0 or 1) or v > n then return false end
        if v > 0 and not DIFF[diff].repeats and not allowEmpty then
            if seen[v] then return false end
            seen[v] = true
        end
    end
    return true
end

local function DayLabel(day)
    local t = day * 86400 + 43200
    return date("%b ", t) .. tonumber(date("%d", t))
end

local function NewStats()
    return { played = 0, won = 0, streak = 0, maxStreak = 0, dist = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 }, practicePlayed = 0, practiceWon = 0 }
end

local function DB()
    local d = IFE.db.hitsblows
    if type(d.games) ~= "table" then d.games = {} end
    if type(d.stats) ~= "table" then d.stats = {} end
    for _, k in ipairs(DIFFS) do
        local s = d.stats[k]
        if type(s) ~= "table" then s = NewStats(); d.stats[k] = s end
        -- repair, never reset: numbers saved as strings are converted, and only values
        -- that can't be read at all fall back to the default
        for key, v in pairs(NewStats()) do
            if type(v) == "number" then
                s[key] = tonumber(s[key]) or v
            elseif type(s[key]) ~= "table" then
                s[key] = v
            end
        end
        for i = 1, MAX_GUESSES do s.dist[i] = tonumber(s.dist[i]) or 0 end
    end
    if not DIFF[d.diff or ""] then d.diff = "normal" end
    if d.mode ~= "daily" and d.mode ~= "practice" then d.mode = "daily" end
    return d
end

local function NewRecord(mode, diff, code, day)
    return { mode = mode, diff = diff, day = day, code = code, guesses = {}, current = { 0, 0, 0, 0 }, done = false, won = false }
end

-- a saved record is intact (and, for a daily, still the code for its day)
local function Valid(rec, diff, mode)
    if type(rec) ~= "table" or rec.diff ~= diff or rec.mode ~= mode then return false end
    if not CodeOK(rec.code, diff) then return false end
    if mode == "daily" and (type(rec.day) ~= "number" or not SameCode(rec.code, DailyCode(diff, rec.day))) then return false end
    if type(rec.guesses) ~= "table" or #rec.guesses > MAX_GUESSES then return false end
    for _, g in ipairs(rec.guesses) do if not CodeOK(g, diff) then return false end end
    if not CodeOK(rec.current, diff, true) then rec.current = { 0, 0, 0, 0 } end
    rec.done, rec.won = rec.done == true, rec.won == true
    return true
end

IFE.HitsBlows = { Score = Score, DailyCode = DailyCode, MakeCode = MakeCode, Rng = Rng, GEMS = GEMS, DIFF = DIFF, MAX = MAX_GUESSES }

local H = {}
H.__index = H

---------------------------------------------------------------------------
-- Construction
---------------------------------------------------------------------------
local function Pop(frame, scale)
    local g = frame:CreateAnimationGroup()
    local a = g:CreateAnimation("Scale"); a:SetScale(scale, scale); a:SetDuration(0.06); a:SetOrder(1)
    local b = g:CreateAnimation("Scale"); b:SetScale(1 / scale, 1 / scale); b:SetDuration(0.08); b:SetOrder(2)
    return g
end

-- a gem setting: gold-rimmed socket with a gem texture inside
local function MakeSlot(parent, size, kind)
    local s = CreateFrame(kind or "Frame", nil, parent)
    s:SetSize(size, size)
    s.socket = s:CreateTexture(nil, "BACKGROUND")
    s.socket:SetAllPoints()
    s.socket:SetTexture(SOCKET)
    s.gem = s:CreateTexture(nil, "ARTWORK")
    s.gem:SetPoint("CENTER", 0, 0)
    s.gem:SetSize(size - 4, size - 4)
    s.gem:Hide()
    s.pop = Pop(s, 1.15)
    function s:SetGem(k)
        self.value = k
        if k and k > 0 then self.gem:SetTexture(GemTex(k)); self.gem:Show() else self.gem:Hide() end
    end
    return s
end

local function Peg(parent, size)
    local p = parent:CreateTexture(nil, "ARTWORK")
    p:SetSize(size, size)
    function p:SetKind(kind)
        self.kind = kind
        if kind == "hit" then self:SetTexture(PEG_HIT); self:SetVertexColor(1, 1, 1)
        elseif kind == "blow" then self:SetTexture(PEG_BLOW); self:SetVertexColor(1, 1, 1)
        else self:SetTexture(IFE.MEDIA .. "circle"); self:SetVertexColor(IFE.Hex(C.hole)) end
    end
    p:SetKind(nil)
    return p
end

local BOARD_W, BOARD_H, ROW_H = 392, 500, 47
local SIDE_W = 676 - BOARD_W - 10

function H:Build()
    local f = self.frame

    -- top bar: difficulty tabs | title | practice/daily + statistics
    self.diffBtns = {}
    for n, k in ipairs(DIFFS) do
        local b = IFE.Button(f, 74, 22, DIFF[k].name, { size = 12 }, function() self:SetDifficulty(k) end)
        b:SetPoint("TOPLEFT", (n - 1) * 78, -3)
        IFE.Tooltip(b, DIFF[k].name, k == "normal"
            and "6 gems. The code holds 4 different gems, and your guesses can't repeat a gem either. 10 guesses."
            or "7 gems (Fire Opal joins the set) and the code may repeat a gem, e.g. Ruby Ruby Topaz Ruby. Each code gem scores at most once, so a repeated guess gem only earns as many Hits and Blows as the code has. Still 4 slots and 10 guesses.")
        self.diffBtns[k] = b
    end
    self.statsBtn = IFE.Button(f, 90, 22, "Statistics", { size = 12 }, function() self:ShowResults() end)
    self.statsBtn:SetPoint("TOPRIGHT", -2, -3)
    self.modeBtn = IFE.Button(f, 90, 22, "Practice", { size = 12 }, function() self:ToggleMode() end)
    self.modeBtn:SetPoint("RIGHT", self.statsBtn, "LEFT", -4, 0)
    IFE.Tooltip(self.modeBtn, "Practice / Daily", "Switch between today's daily code and unlimited practice codes. Practice games don't change your daily streak.")
    self.title = IFE.Label(f, "GameFontNormalLarge", "heading")
    self.title:SetPoint("TOP", 8, -6)
    local sep = IFE.Divider(f, "BORDER")
    sep:SetPoint("TOPLEFT", 0, -30); sep:SetPoint("TOPRIGHT", 0, -30)

    -- board: 10 guess rows
    local board = CreateFrame("Frame", nil, f)
    board:SetSize(BOARD_W, BOARD_H)
    board:SetPoint("TOPLEFT", 0, -38)
    IFE.Skin(board, "panel")
    self.board = board
    self.rows = {}
    for r = 1, MAX_GUESSES do
        local row = CreateFrame("Frame", nil, board)
        row:SetSize(BOARD_W - 20, ROW_H - 3)
        row:SetPoint("TOPLEFT", 10, -12 - (r - 1) * ROW_H)
        row.hl = IFE.Rect(row, "BACKGROUND", C.active, 0.16)
        row.hl:SetAllPoints()
        row.num = IFE.Label(row, "GameFontNormal", "muted")
        row.num:SetPoint("LEFT", 6, 0)
        row.num:SetText(tostring(r))
        row.slots = {}
        for i = 1, SLOTS do
            local s = MakeSlot(row, 40, "Button")
            s:SetPoint("LEFT", 30 + (i - 1) * 46, 0)
            s:SetScript("OnClick", function() self:RemoveAt(r, i) end)
            row.slots[i] = s
        end
        row.pegs = {}
        for k = 1, SLOTS do
            local p = Peg(row, 14)
            p:SetPoint("CENTER", row, "LEFT", 230 + ((k - 1) % 2) * 16, k <= 2 and 8 or -8)
            row.pegs[k] = p
        end
        row.score = IFE.Label(row, "GameFontHighlightSmall")
        row.score:SetPoint("LEFT", 256, 0)
        row.score:SetJustifyH("LEFT")
        row.pop = Pop(row, 1.03)
        local shake = row:CreateAnimationGroup()
        for i, dx in ipairs({ -6, 12, -12, 12, -12, 6 }) do
            local a = shake:CreateAnimation("Translation"); a:SetOffset(dx, 0); a:SetDuration(0.05); a:SetOrder(i)
        end
        row.shake = shake
        self.rows[r] = row
    end

    self:BuildSide()

    self.toast = IFE.Toast(f)
    self.toast:SetPoint("TOP", board, "TOP", 0, -6)

    self:BuildResults()
    self:BuildHelp()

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

function H:BuildSide()
    local side = CreateFrame("Frame", nil, self.frame)
    side:SetPoint("TOPLEFT", self.board, "TOPRIGHT", 10, 0)
    side:SetSize(SIDE_W, BOARD_H)
    IFE.Skin(side, "panel")
    self.side = side

    local st = IFE.Label(side, "GameFontNormal", "heading")
    st:SetPoint("TOP", 0, -16)
    st:SetText("Secret Code")
    self.secret = {}
    local sx = (SIDE_W - (SLOTS * 44 + (SLOTS - 1) * 8)) / 2
    for i = 1, SLOTS do
        local s = MakeSlot(side, 44)
        s:SetPoint("TOPLEFT", sx + (i - 1) * 52, -36)
        s.q = IFE.Label(s, "GameFontNormalLarge", "heading")
        s.q:SetPoint("CENTER", 0, 0)
        s.q:SetText("?")
        self.secret[i] = s
    end
    local d1 = IFE.Divider(side)
    d1:SetPoint("TOPLEFT", 14, -92); d1:SetPoint("TOPRIGHT", -14, -92)

    local pt = IFE.Label(side, "GameFontNormal", "heading")
    pt:SetPoint("TOP", 0, -102)
    pt:SetText("Choose Your Gems")
    self.palette = {}
    for k = 1, #GEMS do
        local b = IFE.Button(side, 56, 56, "", { kind = "key", bg = C.key }, function() self:AddGem(k) end)
        b.icon = b:CreateTexture(nil, "ARTWORK")
        b.icon:SetSize(44, 44)
        b.icon:SetPoint("CENTER", 0, 1)
        b.icon:SetTexture(GemTex(k))
        b.keyLabel = IFE.Text(b, 11, "#ffffff", IFE.FONT, "OUTLINE")
        b.keyLabel:SetPoint("BOTTOMRIGHT", -6, 5)
        b.keyLabel:SetText(tostring(k))
        IFE.Tooltip(b, GEMS[k].name, function()
            local s = "The " .. GEMS[k].cut .. " gem. Click it or press " .. k .. " to add it to your guess."
            if k == 7 then s = s .. "\nHard mode only." end
            return s
        end)
        self.palette[k] = b
    end

    self.removeBtn = IFE.Button(side, 112, 26, "Remove", { size = 13 }, function() self:RemoveLast() end)
    self.removeBtn:SetPoint("TOPLEFT", 18, -258)
    IFE.Tooltip(self.removeBtn, "Remove", "Take the last gem out of your guess (Backspace). Click a gem in the current row to remove that one.")
    self.submitBtn = IFE.Button(side, 112, 26, "Submit", { size = 13 }, function() self:Submit() end)
    self.submitBtn:SetPoint("TOPRIGHT", -18, -258)
    IFE.Tooltip(self.submitBtn, "Submit", "Lock in your guess (Enter).")
    self.progress = IFE.Label(side, "GameFontHighlightSmall", "muted")
    self.progress:SetPoint("TOP", 0, -294)

    local d2 = IFE.Divider(side)
    d2:SetPoint("TOPLEFT", 14, -316); d2:SetPoint("TOPRIGHT", -14, -316)
    local legend = {
        { PEG_HIT, "Hit", "right gem, right spot" },
        { PEG_BLOW, "Blow", "right gem, wrong spot" },
    }
    for n, l in ipairs(legend) do
        local y = -330 - (n - 1) * 24
        local p = side:CreateTexture(nil, "ARTWORK")
        p:SetSize(16, 16)
        p:SetPoint("TOPLEFT", 24, y)
        p:SetTexture(l[1])
        local t = IFE.Label(side, "GameFontNormalSmall", "heading")
        t:SetPoint("LEFT", p, "RIGHT", 8, 0)
        t:SetText(l[2])
        local t2 = IFE.Label(side, "GameFontHighlightSmall", "muted")
        t2:SetPoint("LEFT", p, "RIGHT", 46, 0)
        t2:SetText(l[3])
    end
    local d3 = IFE.Divider(side)
    d3:SetPoint("TOPLEFT", 14, -384); d3:SetPoint("TOPRIGHT", -14, -384)
    self.rules = IFE.Label(side, "GameFontHighlightSmall", "muted")
    self.rules:SetPoint("TOPLEFT", 18, -394)
    self.rules:SetPoint("TOPRIGHT", -18, -394)
    self.rules:SetJustifyH("CENTER")

    self.helpBtn = IFE.Button(side, 112, 24, "How to Play", { size = 12 }, function() self:ShowHelp() end)
    self.helpBtn:SetPoint("BOTTOMLEFT", 18, 16)
    self.newBtn = IFE.Button(side, 112, 24, "New Code", { size = 12 }, function() self:PracticeButton() end)
    self.newBtn:SetPoint("BOTTOMRIGHT", -18, 16)
    IFE.Tooltip(self.newBtn, "New Code", "Start a fresh practice code at this difficulty.")
end

function H:BuildResults()
    local p = CreateFrame("Frame", nil, self.frame)
    p:SetSize(500, 476)
    p:SetPoint("CENTER", 0, -10)
    p:SetFrameLevel(self.frame:GetFrameLevel() + 30)
    p:EnableMouse(true)
    IFE.Skin(p, "window")
    local close = IFE.CloseButton(p, function() p:Hide() end)
    close:SetPoint("TOPRIGHT", -4, -4)
    p.title = IFE.Label(p, "GameFontNormalHuge", "heading")
    p.title:SetPoint("TOP", 0, -20)
    p.sub = IFE.Label(p, "GameFontHighlight", "muted")
    p.sub:SetPoint("TOP", p.title, "BOTTOM", 0, -6)

    p.nums = {}
    for i, l in ipairs({ "Played", "Win %", "Current\nStreak", "Max\nStreak" }) do
        local n = IFE.Label(p, "GameFontHighlightHuge")
        n:SetPoint("TOP", p, "TOPLEFT", 100 + (i - 1) * 100, -74)
        local lt = IFE.Label(p, "GameFontHighlightSmall", "muted")
        lt:SetPoint("TOP", n, "BOTTOM", 0, -4)
        lt:SetText(l)
        p.nums[i] = n
    end
    local rule = IFE.Divider(p)
    rule:SetPoint("TOPLEFT", 30, -146); rule:SetPoint("TOPRIGHT", -30, -146)

    -- left: guess distribution (daily codes at this difficulty)
    p.distTitle = IFE.Label(p, "GameFontNormal", "heading")
    p.distTitle:SetPoint("TOPLEFT", 34, -156)
    p.bars = {}
    for i = 1, MAX_GUESSES do
        local y = -178 - (i - 1) * 20
        local num = IFE.Label(p, "GameFontHighlightSmall")
        num:SetPoint("TOPRIGHT", p, "TOPLEFT", 52, y - 2)
        num:SetText(tostring(i))
        local bar = IFE.Bar(p, C.miss)
        bar:SetPoint("TOPLEFT", 58, y)
        bar:SetHeight(16)
        local v = IFE.Label(p, "GameFontHighlightSmall")
        v:SetPoint("RIGHT", bar, "RIGHT", -4, 0)
        p.bars[i] = { bar = bar, value = v }
    end

    -- right: this game's grid (the shareable-looking summary) under the revealed code
    p.gameTitle = IFE.Label(p, "GameFontNormal", "heading")
    p.gameTitle:SetPoint("TOP", p, "TOPLEFT", 380, -156)
    p.code = {}
    for i = 1, SLOTS do
        local g = p:CreateTexture(nil, "ARTWORK")
        g:SetSize(26, 26)
        g:SetPoint("TOPLEFT", 380 - 60 + (i - 1) * 30, -176)
        p.code[i] = g
    end
    p.grid = {}
    for r = 1, MAX_GUESSES do
        local row = {}
        for k = 1, SLOTS do
            local pg = Peg(p, 13)
            pg:SetPoint("TOPLEFT", 380 - 36 + (k - 1) * 18, -210 - (r - 1) * 16)
            row[k] = pg
        end
        p.grid[r] = row
    end
    p.gameNote = IFE.Label(p, "GameFontHighlightSmall", "muted")
    p.gameNote:SetPoint("TOP", p, "TOPLEFT", 380, -240)
    p.gameNote:SetWidth(170)

    p.practice = IFE.Label(p, "GameFontHighlightSmall", "muted")
    p.practice:SetPoint("TOP", 0, -386)

    local nt = IFE.Label(p, "GameFontNormal", "heading")
    nt:SetPoint("BOTTOMLEFT", 34, 52)
    nt:SetText("Next daily code")
    p.countdown = IFE.Label(p, "GameFontHighlightLarge")
    p.countdown:SetPoint("TOPLEFT", nt, "BOTTOMLEFT", 0, -6)
    p.play = IFE.Button(p, 180, 28, "Play Practice Code", { size = 13 }, function()
        p:Hide(); self:PracticeButton()
    end)
    p.play:SetPoint("BOTTOMRIGHT", -34, 30)
    p.elapsed = 0
    p:SetScript("OnUpdate", function(_, e)
        p.elapsed = p.elapsed + e
        if p.elapsed < 0.25 then return end
        p.elapsed = 0
        local s = IFE.SecondsUntilMidnight()
        p.countdown:SetText(string.format("%02d:%02d:%02d", math.floor(s / 3600), math.floor(s / 60) % 60, s % 60))
    end)
    p:Hide()
    self.results = p
end

function H:BuildHelp()
    local p = CreateFrame("Frame", nil, self.frame)
    p:SetSize(470, 480)
    p:SetPoint("CENTER", 0, -10)
    p:SetFrameLevel(self.frame:GetFrameLevel() + 40)
    p:EnableMouse(true)
    IFE.Skin(p, "window")
    local close = IFE.CloseButton(p, function() p:Hide() end)
    close:SetPoint("TOPRIGHT", -4, -4)
    local title = IFE.Label(p, "GameFontNormalHuge", "heading")
    title:SetPoint("TOP", 0, -20)
    title:SetText("How to Play")
    local intro = IFE.Label(p, "GameFontHighlight")
    intro:SetPoint("TOPLEFT", 34, -56); intro:SetPoint("TOPRIGHT", -34, -56)
    intro:SetJustifyH("LEFT")
    intro:SetText("Crack the hidden code of 4 gems in 10 guesses. Pick gems from the palette (or press 1-6, 1-7 on Hard), then Submit (Enter). Backspace takes a gem back out.")

    -- worked example: code Ruby Sapphire Emerald Topaz, guess Ruby Emerald Amethyst Moonstone
    local function exampleRow(y, label, gems, pegs)
        local l = IFE.Label(p, "GameFontNormalSmall", "heading")
        l:SetPoint("TOPLEFT", 40, y - 10)
        l:SetText(label)
        for i, k in ipairs(gems) do
            local s = MakeSlot(p, 32)
            s:SetPoint("TOPLEFT", 120 + (i - 1) * 36, y)
            s:SetGem(k)
        end
        if pegs then
            for i, kind in ipairs(pegs) do
                local pg = Peg(p, 12)
                pg:SetPoint("TOPLEFT", 274 + ((i - 1) % 2) * 14, y - 3 - math.floor((i - 1) / 2) * 14)
                pg:SetKind(kind)
            end
            local t = IFE.Label(p, "GameFontHighlightSmall")
            t:SetPoint("TOPLEFT", 310, y - 10)
            t:SetText("1 hit  1 blow")
        end
    end
    exampleRow(-120, "Secret", { 1, 2, 3, 4 })
    exampleRow(-158, "Your guess", { 1, 3, 5, 6 }, { "hit", "blow" })
    local ex = IFE.Label(p, "GameFontHighlightSmall", "muted")
    ex:SetPoint("TOPLEFT", 40, -198); ex:SetPoint("TOPRIGHT", -40, -198)
    ex:SetJustifyH("LEFT")
    ex:SetText("The Ruby is in the right spot (a Hit). The Emerald is in the code but in another spot (a Blow). The pegs never tell you which gem earned them.")

    local body = IFE.Label(p, "GameFontHighlightSmall")
    body:SetPoint("TOPLEFT", 40, -250); body:SetPoint("TOPRIGHT", -40, -250)
    body:SetJustifyH("LEFT")
    body:SetSpacing(4)
    body:SetText("|cffffd100Normal|r  6 gems, all 4 code gems are different, and so are the gems in your guesses.\n"
        .. "|cffffd100Hard|r  7 gems, and the code may repeat a gem. Each code gem can score only once, so guessing Ruby Ruby Ruby Ruby against a code with one Ruby scores 1 Hit and no Blows.\n"
        .. "|cffffd100Daily|r  one code a day for each difficulty, the same for everyone. Win to keep your streak going.\n"
        .. "|cffffd100Practice|r  as many codes as you like. They don't touch your daily streak.\n"
        .. "Every gem has its own shape as well as its own colour.")
    local ok = IFE.Button(p, 120, 26, "Got it", { size = 13 }, function() p:Hide() end)
    ok:SetPoint("BOTTOM", 0, 20)
    p.ok = ok
    p:Hide()
    self.help = p
end

---------------------------------------------------------------------------
-- Keyboard: 1-6 (1-7 on Hard), Backspace/Delete, Enter go to the game while it's
-- open; everything else (Escape, chat, movement) still reaches the client.
---------------------------------------------------------------------------
function H:UpdateKeyboardCapture()
    local want = self.frame:IsVisible() and not IFE.InCombat()
    pcall(self.frame.EnableKeyboard, self.frame, want and true or false)
    if want then pcall(self.frame.SetPropagateKeyboardInput, self.frame, true) end
end

function H:OnKey(key)
    local action
    local g = self.g
    if g and not g.done and not self.results:IsShown() and not self.help:IsShown()
        and not (IsControlKeyDown() or IsAltKeyDown()) then
        local d = tonumber(key:match("^NUMPAD(%d)$") or key:match("^(%d)$") or "")
        if d and d >= 1 and d <= DIFF[g.diff].colors then
            action = function() self:AddGem(d) end
        elseif key == "BACKSPACE" or key == "DELETE" then
            action = function() self:RemoveLast() end
        elseif key == "ENTER" or key == "NUMPADENTER" then
            action = function() self:Submit() end
        end
    end
    if IFE.InCombat() then action = nil end -- combat: keys belong to the player, not the game
    if not InCombatLockdown() then pcall(self.frame.SetPropagateKeyboardInput, self.frame, action == nil) end
    if action then action() end
end

---------------------------------------------------------------------------
-- Game flow
---------------------------------------------------------------------------
function H:Playing() return self.g and not self.g.done end

function H:AddGem(k)
    local g = self.g
    if not self:Playing() or k < 1 or k > DIFF[g.diff].colors then return end
    local cur = g.current
    if not DIFF[g.diff].repeats then
        for i = 1, SLOTS do
            if cur[i] == k then self.toast:Show_("No repeated gems in Normal", 1.2); return end
        end
    end
    for i = 1, SLOTS do
        if cur[i] == 0 then
            cur[i] = k
            self:Refresh()
            self.rows[#g.guesses + 1].slots[i].pop:Play()
            return
        end
    end
    self.toast:Show_("Your guess is full: Submit or Remove", 1.2)
end

function H:RemoveLast()
    if not self:Playing() then return end
    local cur = self.g.current
    for i = SLOTS, 1, -1 do
        if cur[i] ~= 0 then cur[i] = 0; self:Refresh(); return end
    end
end

function H:RemoveAt(r, i)
    if not self:Playing() or r ~= #self.g.guesses + 1 then return end
    if self.g.current[i] ~= 0 then self.g.current[i] = 0; self:Refresh() end
end

function H:Submit()
    local g = self.g
    if not self:Playing() then return end
    local row = self.rows[#g.guesses + 1]
    for i = 1, SLOTS do
        if g.current[i] == 0 then
            row.shake:Play(); self.toast:Show_("Pick " .. SLOTS .. " gems first", 1.2); return
        end
    end
    local guess = {}
    for i = 1, SLOTS do guess[i] = g.current[i] end
    g.guesses[#g.guesses + 1] = guess
    g.current = { 0, 0, 0, 0 }
    local hits = Score(g.code, guess)
    if hits == SLOTS then g.done, g.won = true, true
    elseif #g.guesses >= MAX_GUESSES then g.done, g.won = true, false end
    self:Refresh()
    row.pop:Play()
    if g.done then
        self:RecordResult(g)
        if g.won then
            self.toast:Show_(WIN_MSG[#g.guesses] or "Cracked!", 2)
            if PlaySound and SOUNDKIT and SOUNDKIT.IG_QUEST_LIST_COMPLETE then pcall(PlaySound, SOUNDKIT.IG_QUEST_LIST_COMPLETE) end
        else
            self.toast:Show_("Out of guesses", 2)
        end
        C_Timer.After(1.2, function()
            if self.g == g and self.frame:IsVisible() then self:ShowResults() end
        end)
    end
end

function H:RecordResult(g)
    if g.recorded then return end
    g.recorded = true
    local s = DB().stats[g.diff]
    if g.mode ~= "daily" then
        s.practicePlayed = s.practicePlayed + 1
        if g.won then s.practiceWon = s.practiceWon + 1 end
        return
    end
    if s.lastDay and g.day <= s.lastDay then return end -- each day counts once
    s.lastDay = g.day
    s.played = s.played + 1
    if g.won then
        s.won = s.won + 1
        s.streak = (s.lastWinDay == g.day - 1) and s.streak + 1 or 1
        s.lastWinDay = g.day
        s.maxStreak = math.max(s.maxStreak, s.streak)
        s.dist[#g.guesses] = s.dist[#g.guesses] + 1
    else
        s.streak = 0
    end
end

local function CurrentStreak(s)
    if s.lastWinDay and s.lastWinDay < IFE.DayNumber() - 1 then return 0 end
    return s.streak
end

---------------------------------------------------------------------------
-- Loading codes
---------------------------------------------------------------------------
function H:Load(rec)
    self.g = rec
    self.results:Hide()
    self.toast:Hide()
    self:Refresh()
end

function H:LoadDaily(diff)
    local d = DB()
    local day = IFE.DayNumber()
    local key = "daily_" .. diff
    local rec = d.games[key]
    if not Valid(rec, diff, "daily") or rec.day ~= day then
        rec = NewRecord("daily", diff, DailyCode(diff, day), day)
        d.games[key] = rec
    end
    d.mode, d.diff = "daily", diff
    self:Load(rec)
end

function H:LoadPractice(diff, fresh)
    local d = DB()
    local key = "practice_" .. diff
    local rec = d.games[key]
    if fresh or not Valid(rec, diff, "practice") or rec.done then
        if rec and type(rec) == "table" and not rec.done and type(rec.guesses) == "table" and #rec.guesses > 0 and rec.mode == "practice" then
            -- abandoning a practice code part-way counts as a loss in the practice record
            local s = d.stats[diff]; s.practicePlayed = s.practicePlayed + 1
        end
        local code
        repeat code = MakeCode(diff, math.random) until not (rec and type(rec.code) == "table" and SameCode(code, rec.code))
        rec = NewRecord("practice", diff, code)
        d.games[key] = rec
    end
    d.mode, d.diff = "practice", diff
    self:Load(rec)
end

-- in practice: a fresh code; from the daily: back to the practice code you left
function H:PracticeButton()
    local g = self.g
    self:LoadPractice(DB().diff, g and g.mode == "practice")
end

function H:SetDifficulty(diff)
    if DB().mode == "practice" then self:LoadPractice(diff) else self:LoadDaily(diff) end
end

function H:ToggleMode()
    self.results:Hide()
    local d = DB()
    if d.mode == "daily" then self:LoadPractice(d.diff) else self:LoadDaily(d.diff) end
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------
function H:TitleText()
    local g = self.g
    local name = DIFF[g.diff].name
    if g.mode == "daily" then return "Daily " .. name .. "  -  " .. DayLabel(g.day) end
    return "Practice " .. name
end

local function ScoreText(h, b)
    return string.format("|cffffd100%d|r hit%s  |cffd8dce6%d|r blow%s", h, h == 1 and "" or "s", b, b == 1 and "" or "s")
end

local function SetPegs(pegs, h, b)
    for k = 1, SLOTS do pegs[k]:SetKind(k <= h and "hit" or (k <= h + b and "blow" or nil)) end
end

function H:Refresh()
    local g = self.g
    if not g then return end
    local d = DB()
    local rules = DIFF[g.diff]
    local active = not g.done and #g.guesses + 1 or nil
    for r = 1, MAX_GUESSES do
        local row, guess = self.rows[r], g.guesses[r]
        row.hl:SetShown(r == active)
        if guess then
            local h, b = Score(g.code, guess)
            for i = 1, SLOTS do row.slots[i]:SetGem(guess[i]) end
            SetPegs(row.pegs, h, b)
            row.score:SetText(ScoreText(h, b))
            row:SetAlpha(1)
        elseif r == active then
            for i = 1, SLOTS do row.slots[i]:SetGem(g.current[i]) end
            SetPegs(row.pegs, 0, 0)
            row.score:SetText("")
            row:SetAlpha(1)
        else
            for i = 1, SLOTS do row.slots[i]:SetGem(nil) end
            SetPegs(row.pegs, 0, 0)
            row.score:SetText("")
            row:SetAlpha(0.55)
        end
        row.num:SetTextColor(IFE.RGB(r == active and T.heading or T.muted))
    end

    for i = 1, SLOTS do
        local s = self.secret[i]
        s:SetGem(g.done and g.code[i] or nil)
        s.q:SetShown(not g.done)
    end

    -- palette: 3 + 3 on Normal, 4 + 3 on Hard
    local n = rules.colors
    local perRow = n <= 6 and 3 or 4
    for k, b in ipairs(self.palette) do
        if k > n then b:Hide() else
            b:Show()
            local row, col = math.floor((k - 1) / perRow), (k - 1) % perRow
            local inRow = math.min(perRow, n - row * perRow)
            local x0 = (SIDE_W - (inRow * 56 + (inRow - 1) * 8)) / 2
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", x0 + col * 64, -124 - row * 62)
            local used = false
            if not rules.repeats then for i = 1, SLOTS do if g.current[i] == k then used = true end end end
            b:SetEnabled(not g.done)
            b.icon:SetAlpha((g.done or used) and 0.35 or 1)
            b.icon:SetDesaturated(used)
        end
    end

    local filled = 0
    for i = 1, SLOTS do if g.current[i] ~= 0 then filled = filled + 1 end end
    self.removeBtn:SetEnabled(not g.done and filled > 0)
    self.submitBtn:SetEnabled(not g.done and filled == SLOTS)
    if g.done then
        self.progress:SetText(g.won and ("Cracked in " .. #g.guesses .. "/" .. MAX_GUESSES .. "!") or "Out of guesses. Better luck next code.")
    else
        self.progress:SetText("Guess " .. (#g.guesses + 1) .. " of " .. MAX_GUESSES .. "   (" .. (MAX_GUESSES - #g.guesses) .. " left)")
    end
    self.rules:SetText(rules.repeats
        and "Hard: 7 gems, and the code may repeat a gem. Each code gem scores only once."
        or "Normal: 6 gems, no gem appears twice in the code or in a guess.")

    for _, k in ipairs(DIFFS) do
        local b = self.diffBtns[k]
        if k == g.diff then b:LockHighlight(); b:SetStyleColors(nil, "#ffffff")
        else b:UnlockHighlight(); b.fg = T.heading; b.text:SetTextColor(T.heading[1], T.heading[2], T.heading[3]) end
    end
    self.modeBtn:SetLabel(g.mode == "daily" and "Practice" or "Daily")
    self.newBtn:SetLabel(g.mode == "daily" and "Practice" or "New Code")
    self.title:SetText(self:TitleText())
    if d.mode ~= g.mode then d.mode = g.mode end
end

function H:ShowResults()
    local g, p = self.g, self.results
    if not g then return end
    local s = DB().stats[g.diff]
    local name = DIFF[g.diff].name
    if g.done then
        p.title:SetText(g.won and "Code Cracked!" or "Out of Guesses")
    else
        p.title:SetText("Statistics")
    end
    p.sub:SetText(self:TitleText() .. (g.done and ("   " .. (g.won and #g.guesses or "X") .. "/" .. MAX_GUESSES) or ""))
    p.nums[1]:SetText(tostring(s.played))
    p.nums[2]:SetText(tostring(s.played > 0 and math.floor(s.won / s.played * 100 + 0.5) or 0))
    p.nums[3]:SetText(tostring(CurrentStreak(s)))
    p.nums[4]:SetText(tostring(s.maxStreak))
    p.distTitle:SetText("Daily " .. name .. " Guesses")
    local most = 1
    for i = 1, MAX_GUESSES do most = math.max(most, s.dist[i]) end
    local highlight = g.mode == "daily" and g.won and #g.guesses or nil
    for i = 1, MAX_GUESSES do
        local b = p.bars[i]
        b.bar:SetWidth(math.max(20, 190 * s.dist[i] / most))
        IFE.TintBar(b.bar, i == highlight and "#538d4e" or C.miss)
        b.value:SetText(tostring(s.dist[i]))
    end

    -- the game grid: one row of pegs per guess (hits, then blows, then misses)
    p.gameTitle:SetText(g.mode == "daily" and ("#" .. (g.day - 20000) .. "  " .. name) or ("Practice  " .. name))
    for i = 1, SLOTS do
        local t = p.code[i]
        if g.done then t:SetTexture(GemTex(g.code[i])); t:Show() else t:Hide() end
    end
    for r = 1, MAX_GUESSES do
        local guess = g.done and g.guesses[r]
        for k = 1, SLOTS do
            local pg = p.grid[r][k]
            if guess then
                local h, b = Score(g.code, guess)
                pg:SetKind(k <= h and "hit" or (k <= h + b and "blow" or nil))
                pg:Show()
            else
                pg:Hide()
            end
        end
    end
    if g.done then
        p.gameNote:ClearAllPoints()
        p.gameNote:SetPoint("TOP", p, "TOPLEFT", 380, -214 - #g.guesses * 16)
        p.gameNote:SetText(g.won and ("Solved in " .. #g.guesses .. "/" .. MAX_GUESSES) or "Not cracked this time")
    else
        p.gameNote:ClearAllPoints()
        p.gameNote:SetPoint("TOP", p, "TOPLEFT", 380, -186)
        p.gameNote:SetText("Finish this code to see your game grid here.")
    end
    p.practice:SetText(string.format("Practice %s: %d played, %d cracked", name, s.practicePlayed, s.practiceWon))
    p.play:SetLabel(g.mode == "practice" and "New Practice Code" or "Play Practice Code")
    self.help:Hide()
    p:Show()
end

function H:ShowHelp()
    self.results:Hide()
    self.help:Show()
end

function H:OnShow()
    local d = DB()
    local g = self.g
    if not g then
        if d.mode == "practice" then self:LoadPractice(d.diff) else self:LoadDaily(d.diff) end
    elseif g.mode == "daily" and g.day ~= IFE.DayNumber() and (g.done or #g.guesses == 0) then
        self:LoadDaily(g.diff) -- a new day: move on to today's code
    else
        self:Refresh()
    end
    if not d.seenHelp then
        d.seenHelp = true
        self:ShowHelp()
    end
    self:UpdateKeyboardCapture()
end

function H:OnHide()
    pcall(self.frame.EnableKeyboard, self.frame, false)
end

---------------------------------------------------------------------------
local function DailyLine(d, diff, today)
    local r = d.games["daily_" .. diff]
    if type(r) ~= "table" or r.day ~= today or type(r.guesses) ~= "table" then return nil end
    if r.done then return r.won and ("cracked in " .. #r.guesses .. "/" .. MAX_GUESSES) or "missed" end
    if #r.guesses > 0 then return #r.guesses .. "/" .. MAX_GUESSES .. " so far" end
end

IFE:RegisterGame({
    key = "hitsblows",
    title = "Hits and Blows",
    accent = "#e0b84a",
    description = "Crack a hidden code of four gems in ten guesses, guided by Hits and Blows. Daily Normal and Hard codes, plus practice.",
    create = function(f)
        local self = setmetatable({ frame = f }, H)
        self:Build()
        f:HookScript("OnHide", function() self:OnHide() end)
        return self
    end,
    status = function()
        local d = DB()
        local today = IFE.DayNumber()
        local n, h = DailyLine(d, "normal", today), DailyLine(d, "hard", today)
        if not n and not h then return "Today's Normal and Hard codes await" end
        return "Today: Normal " .. (n or "waiting") .. ", Hard " .. (h or "waiting")
    end,
    drawIcon = function(icon)
        local code = { 1, 2, 3, 4 }
        local x0 = (84 - (4 * 20)) / 2
        for i, k in ipairs(code) do
            local s = icon:CreateTexture(nil, "BACKGROUND")
            s:SetTexture(SOCKET)
            s:SetSize(22, 22)
            s:SetPoint("TOPLEFT", x0 + (i - 1) * 20 - 1, -14)
            local t = icon:CreateTexture(nil, "ARTWORK")
            t:SetTexture(GemTex(k))
            t:SetSize(20, 20)
            t:SetPoint("TOPLEFT", x0 + (i - 1) * 20, -15)
        end
        local row2 = { 1, 3, 6, 2 } -- 1 hit, 2 blows against the row above
        for i, k in ipairs(row2) do
            local t = icon:CreateTexture(nil, "ARTWORK")
            t:SetTexture(GemTex(k))
            t:SetSize(16, 16)
            t:SetPoint("TOPLEFT", 2 + (i - 1) * 16, -46)
        end
        local kinds = { "hit", "blow", "blow" }
        for i = 1, 4 do
            local pg = Peg(icon, 9)
            pg:SetPoint("TOPLEFT", 66 + ((i - 1) % 2) * 9, -44 - math.floor((i - 1) / 2) * 10)
            pg:SetKind(kinds[i])
        end
    end,
})
