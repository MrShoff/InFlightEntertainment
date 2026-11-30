-- Trivia of Azeroth: multiple-choice Warcraft trivia.
-- Daily Five: the same five questions for everyone each day (seeded from the day number),
-- one attempt, with a daily streak. Endless: keep answering until three strikes; best run saved.
-- Questions live in Data/TriviaQuestions.lua; seen ids are tracked so nothing repeats until
-- the pool (or the chosen category) runs dry. Everything, including a question in progress,
-- is saved in IFE.db.trivia so it survives /reload.
local _, IFE = ...

local DAILY_COUNT, STRIKES = 5, 3
local DAILY_PLAN = { "e", "e", "m", "m", "h" }
local C = {
    answer = "#3b3128", correct = "#4f8a3f", wrong = "#9c3426", dim = "#262019", text = "#ffffff",
    filter = "#4a3d2c", filterOn = "#8a5a1c", strike = "#c0392b", strikeOff = "#16120e",
}
local DIFF = { e = { "Easy", "#6aaa64" }, m = { "Medium", "#e0b040" }, h = { "Hard", "#e0603a" } }
local ICON = "Interface\\Icons\\INV_Misc_Book_09"
local ICON_OK, ICON_BAD = "Interface\\RaidFrame\\ReadyCheck-Ready", "Interface\\RaidFrame\\ReadyCheck-NotReady"

---------------------------------------------------------------------------
-- Question bank helpers. Rows: { id, cat, diff, question, answer, wrong1, wrong2, wrong3, fact }
---------------------------------------------------------------------------
local byId, catInfo
local function Bank()
    if not byId then
        byId, catInfo = {}, {}
        for _, c in ipairs(IFE.TriviaCategories or {}) do catInfo[c.key] = c end
        for _, q in ipairs(IFE.TriviaQuestions or {}) do byId[q[1]] = q end
    end
    return IFE.TriviaQuestions or {}
end

-- Park-Miller generator: deterministic across clients (math.random is not seedable per game).
local function Rng(seed)
    local s = math.floor(seed) % 2147483646 + 1
    local function nxt(n) s = s * 16807 % 2147483647; return s % n + 1 end
    for _ = 1, 3 do nxt(2) end
    return nxt
end

local function Perm(rnd)
    local o = { 1, 2, 3, 4 }
    for i = 4, 2, -1 do
        local j = rnd(i)
        o[i], o[j] = o[j], o[i]
    end
    return o
end

-- Today's five question ids: two easy, two medium, one hard, from different categories.
local dailyCache = {}
local function DailyIds(day)
    if dailyCache[day] then return dailyCache[day] end
    local qs = Bank()
    local rnd = Rng(day * 7919 + 104729)
    local ids, usedId, usedCat = {}, {}, {}
    for slot = 1, DAILY_COUNT do
        local diff = DAILY_PLAN[slot]
        local cands = {}
        for _, q in ipairs(qs) do
            if q[3] == diff and not usedId[q[1]] and not usedCat[q[2]] then cands[#cands + 1] = q end
        end
        if #cands == 0 then
            for _, q in ipairs(qs) do if not usedId[q[1]] then cands[#cands + 1] = q end end
        end
        local q = cands[rnd(#cands)]
        ids[slot], usedId[q[1]], usedCat[q[2]] = q[1], true, true
    end
    dailyCache[day] = ids
    return ids
end

-- The ids a daily record is played on. They're saved in the record the first time, so a bank
-- update mid-day (reordered or appended questions) can't swap today's questions. Records saved
-- before ids were stored are recomputed from the bank, as before, then pinned.
local function RecordIds(d)
    Bank()
    local ok = type(d.ids) == "table" and #d.ids == DAILY_COUNT
    if ok then for i = 1, DAILY_COUNT do if not byId[d.ids[i]] then ok = false end end end
    if not ok then
        local ids = {}
        for i, id in ipairs(DailyIds(d.day)) do ids[i] = id end
        d.ids = ids
    end
    return d.ids
end

local function DailyOrder(day, slot, id)
    return Perm(Rng(day * 31 + slot * 977 + id))
end

local function DB()
    local db = IFE.db.trivia
    db.stats = db.stats or {}
    local s = db.stats
    for _, k in ipairs({ "answered", "correct", "bestRun", "runs", "streak", "maxStreak", "dailyPlayed", "dailyCorrect", "perfect" }) do
        s[k] = s[k] or 0
    end
    s.catAnswered, s.catCorrect = s.catAnswered or {}, s.catCorrect or {}
    db.seen = db.seen or {}
    db.filter = db.filter or "all"
    return db
end

local function CurrentStreak(s)
    if not s.lastDay or s.lastDay < IFE.DayNumber() - 1 then return 0 end
    return s.streak
end

local function PlaySfx(key)
    if PlaySound and SOUNDKIT and SOUNDKIT[key] then pcall(PlaySound, SOUNDKIT[key]) end
end

local function Clock(sec)
    return string.format("%02d:%02d:%02d", math.floor(sec / 3600), math.floor(sec / 60) % 60, sec % 60)
end

local T = {}
T.__index = T

---------------------------------------------------------------------------
-- Construction
---------------------------------------------------------------------------
function T:Build()
    local f = self.frame

    -- top bar: mode tabs, title, statistics
    self.dailyBtn = IFE.Button(f, 104, 22, "Daily Five", { size = 12 }, function() self:SetMode("daily") end)
    self.dailyBtn:SetPoint("TOPLEFT", 2, -3)
    IFE.Tooltip(self.dailyBtn, "Daily Five", "The same five questions for everyone today. One attempt, so make it count.")
    self.endlessBtn = IFE.Button(f, 104, 22, "Endless", { size = 12 }, function() self:SetMode("endless") end)
    self.endlessBtn:SetPoint("LEFT", self.dailyBtn, "RIGHT", 4, 0)
    IFE.Tooltip(self.endlessBtn, "Endless", "Answer until you get three wrong. Questions don't repeat until you've seen them all.")
    self.statsBtn = IFE.Button(f, 90, 22, "Statistics", { size = 12 }, function() self:ShowStats() end)
    self.statsBtn:SetPoint("TOPRIGHT", -2, -3)
    self.modeLabel = IFE.Label(f, "GameFontNormalLarge", "heading")
    self.modeLabel:SetPoint("TOP", 0, -6)
    local sep = IFE.Divider(f, "BORDER")
    sep:SetPoint("TOPLEFT", 0, -30); sep:SetPoint("TOPRIGHT", 0, -30)

    -- info row: category + difficulty on the left, progress / strikes on the right
    self.catLabel = IFE.Label(f, "GameFontNormal", "heading")
    self.catLabel:SetPoint("TOPLEFT", 8, -42)
    self.catLabel:SetJustifyH("LEFT")
    self.catLabel:SetWordWrap(false)
    self.progress = IFE.Label(f, "GameFontHighlight")
    self.progress:SetPoint("TOPRIGHT", -8, -42)
    self.progress:SetJustifyH("RIGHT")
    self.pips = {}
    for i = 1, STRIKES do
        local p = CreateFrame("Frame", nil, f)
        p:SetSize(18, 18)
        p.bg = IFE.Rect(p, "BACKGROUND", C.strikeOff)
        p.bg:SetPoint("TOPLEFT", 3, -3); p.bg:SetPoint("BOTTOMRIGHT", -3, 3)
        IFE.Edge(p, IFE.THEME.edge, 10)
        self.pips[i] = p
    end
    IFE.Tooltip(self.pips[1], "Strikes", "Three wrong answers end the run.")

    -- question panel
    local qp = CreateFrame("Frame", nil, f)
    qp:SetPoint("TOPLEFT", 0, -64); qp:SetPoint("TOPRIGHT", 0, -64)
    qp:SetHeight(118)
    IFE.Skin(qp, "panel")
    self.qPanel = qp
    self.qText = IFE.Label(qp, "GameFontHighlightLarge")
    self.qText:SetPoint("CENTER", 0, 0)
    self.qText:SetWidth(620)
    self.qText:SetJustifyH("CENTER")

    -- four answers
    self.answers = {}
    for i = 1, 4 do
        local b = IFE.Button(f, 600, 40, "", { kind = "key", bg = C.answer, fg = C.text, size = 14 }, function() self:Pick(i) end)
        b:SetPoint("TOP", 0, -194 - (i - 1) * 48)
        b.num = IFE.Label(b, "GameFontNormalLarge", "heading")
        b.num:SetPoint("LEFT", 16, 0)
        b.num:SetText(tostring(i))
        self.answers[i] = b
    end

    -- review list (end-of-daily / end-of-run summary), sits where the answers are
    self.review = {}
    for i = 1, DAILY_COUNT do
        local row = CreateFrame("Frame", nil, f)
        row:SetSize(600, 38)
        row:SetPoint("TOP", 0, -192 - (i - 1) * 40)
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(20, 20)
        row.icon:SetPoint("LEFT", 4, 0)
        row.q = IFE.Label(row, "GameFontHighlightSmall", "muted")
        row.q:SetPoint("TOPLEFT", 32, -2); row.q:SetPoint("RIGHT", 0, 0)
        row.q:SetJustifyH("LEFT"); row.q:SetWordWrap(false)
        row.a = IFE.Label(row, "GameFontNormal", "heading")
        row.a:SetPoint("TOPLEFT", row.q, "BOTTOMLEFT", 0, -3); row.a:SetPoint("RIGHT", 0, 0)
        row.a:SetJustifyH("LEFT"); row.a:SetWordWrap(false)
        row:Hide()
        self.review[i] = row
    end

    -- feedback
    self.result = IFE.Label(f, "GameFontNormalLarge")
    self.result:SetPoint("TOP", 0, -392)
    self.result:SetWidth(640)
    self.fact = IFE.Label(f, "GameFontHighlight", "muted")
    self.fact:SetPoint("TOP", self.result, "BOTTOM", 0, -6)
    self.fact:SetWidth(600)
    self.nextBtn = IFE.Button(f, 170, 26, "Next Question", { size = 13 }, function() self:Next() end)
    self.nextBtn:SetPoint("TOP", 0, -464)

    -- category filter (Endless only)
    local fr = CreateFrame("Frame", nil, f)
    fr:SetSize(660, 24)
    fr:SetPoint("BOTTOM", 0, 6)
    self.filterRow = fr
    local fl = IFE.Label(fr, "GameFontNormalSmall", "heading")
    fl:SetPoint("LEFT", 0, 0)
    fl:SetText("Category:")
    self.filterBtns = {}
    local keys = { { key = "all", short = "All" } }
    for _, c in ipairs(IFE.TriviaCategories or {}) do keys[#keys + 1] = c end
    for i, c in ipairs(keys) do
        local b = IFE.Button(fr, 78, 24, c.short, { kind = "key", bg = C.filter, fg = C.text, size = 11 }, function() self:SetFilter(c.key) end)
        b:SetPoint("LEFT", 70 + (i - 1) * 83, 0)
        b.key = c.key
        if c.name then IFE.Tooltip(b, c.name, "Endless questions come only from this category.") end
        self.filterBtns[#self.filterBtns + 1] = b
    end
    self.hint = IFE.Label(f, "GameFontHighlightSmall", "muted")
    self.hint:SetPoint("BOTTOM", 0, 12)

    self.toast = IFE.Toast(f)
    self.toast:SetPoint("TOP", qp, "TOP", 0, 10)

    self:BuildStats()

    -- countdown on the finished Daily Five; rolls over to the new day at midnight
    self.elapsed = 0
    f:SetScript("OnUpdate", function(_, e)
        self.elapsed = self.elapsed + e
        if self.elapsed < 0.5 then return end
        self.elapsed = 0
        if self.mode == "daily" and self.view == "summary" then
            if self.day ~= IFE.DayNumber() then self:LoadDaily() else self:UpdateCountdown() end
        end
    end)

    -- physical keyboard: 1-4 answer, Enter/Space for Next
    f:SetScript("OnKeyDown", function(_, key) self:OnKey(key) end)
    local ev = CreateFrame("Frame", nil, f)
    ev:RegisterEvent("PLAYER_REGEN_DISABLED")
    ev:RegisterEvent("PLAYER_REGEN_ENABLED")
    ev:SetScript("OnEvent", function(_, event)
        IFE.NoteCombatEvent(event)
        self:UpdateKeyboardCapture()
    end)
end

---------------------------------------------------------------------------
-- Keyboard capture: only keys the game uses right now are swallowed; Escape,
-- movement and chat keys always reach the client. Off in combat.
---------------------------------------------------------------------------
function T:UpdateKeyboardCapture()
    local want = self.frame:IsVisible() and not IFE.InCombat()
    pcall(self.frame.EnableKeyboard, self.frame, want and true or false)
    if want and not InCombatLockdown() then pcall(self.frame.SetPropagateKeyboardInput, self.frame, true) end
end

local KEY_SLOT = { ["1"] = 1, ["2"] = 2, ["3"] = 3, ["4"] = 4, NUMPAD1 = 1, NUMPAD2 = 2, NUMPAD3 = 3, NUMPAD4 = 4 }

function T:OnKey(key)
    local action
    if not (IsControlKeyDown() or IsAltKeyDown()) and not self.statsPanel:IsShown() then
        if KEY_SLOT[key] and self.view == "question" and not self.picked then
            action = function() self:Pick(KEY_SLOT[key]) end
        elseif (key == "ENTER" or key == "SPACE") and self.nextBtn:IsShown() then
            action = function() self:Next() end
        end
    end
    if IFE.InCombat() then action = nil end -- REGEN_DISABLED fires before lockdown: no game actions in combat
    if not InCombatLockdown() then pcall(self.frame.SetPropagateKeyboardInput, self.frame, not action) end
    if action then action() end
end

---------------------------------------------------------------------------
-- Display
---------------------------------------------------------------------------
function T:ShowAnswersView(show)
    for _, b in ipairs(self.answers) do b:SetShown(show) end
    if show then for _, r in ipairs(self.review) do r:Hide() end end
end

function T:UpdateBar()
    local daily = self.mode == "daily"
    self.dailyBtn:SetEnabled(not daily)
    self.endlessBtn:SetEnabled(daily)
    self.modeLabel:SetText(daily and string.format("Daily Five  #%d", self.day - 20000) or "Endless")
    self.filterRow:SetShown(not daily)
    self.hint:SetShown(daily)
    self.hint:SetText("Everyone gets the same five questions today. One attempt, so make it count.")
    local filter = DB().filter
    for _, b in ipairs(self.filterBtns) do b:SetStyleColors(b.key == filter and C.filterOn or C.filter) end
    for _, p in ipairs(self.pips) do p:SetShown(not daily) end
    self:UpdateProgress()
end

function T:UpdateProgress()
    if self.mode == "daily" then
        local d = DB().daily
        if self.view == "summary" then
            self.progress:SetText(string.format("Score %d/%d", self:DailyScore(), DAILY_COUNT))
        else
            self.progress:SetText(string.format("Question %d of %d", d.idx, DAILY_COUNT))
        end
    else
        local e = DB().endless
        self.progress:SetText(string.format("Score %d", e.score))
        local x = -8 - (self.progress:GetStringWidth() + 10)
        for i = STRIKES, 1, -1 do
            local p = self.pips[i]
            p:ClearAllPoints()
            p:SetPoint("TOPRIGHT", self.frame, "TOPRIGHT", x - (STRIKES - i) * 20, -40)
            IFE.SetColor(p.bg, i <= e.strikes and C.strike or C.strikeOff)
        end
    end
end

-- Show question q with answer order; picked = slot already chosen (restored state) or nil.
function T:ShowQuestion(q, order, picked)
    self.view, self.q, self.order, self.picked = "question", q, order, nil
    self:ShowAnswersView(true)
    local d = DIFF[q[3]]
    local cat = catInfo[q[2]]
    self.catLabel:SetText((cat and cat.name or q[2]) .. "   " .. "|cff" .. d[2]:sub(2) .. d[1] .. "|r")
    self.qText:SetText(q[4])
    for slot, b in ipairs(self.answers) do
        b:SetLabel(q[4 + order[slot]])
        b:SetStyleColors(C.answer, C.text)
        b.num:SetTextColor(IFE.RGB(IFE.THEME.heading))
    end
    self.result:SetText("")
    self.fact:SetText("")
    self.nextBtn:Hide()
    if picked then self:ShowFeedback(picked) end
    self:UpdateProgress()
end

function T:ShowFeedback(slot)
    self.picked = slot
    local q, order = self.q, self.order
    local ok = order[slot] == 1
    for s, b in ipairs(self.answers) do
        if order[s] == 1 then
            b:SetStyleColors(C.correct, C.text)
        elseif s == slot then
            b:SetStyleColors(C.wrong, C.text)
        else
            b:SetStyleColors(C.dim, "#8c8273")
            b.num:SetTextColor(.5, .5, .5)
        end
    end
    if ok then
        self.result:SetText("|cff6aaa64Correct!|r")
    else
        self.result:SetText("|cffe05a4aNot quite.|r  The answer is |cffffd100" .. q[5] .. "|r.")
    end
    self.fact:SetText(q[9] or "")
    local label = "Next Question"
    if self.mode == "daily" then
        if DB().daily.done then label = "See Results" end
    elseif DB().endless.over then
        label = "See Results"
    end
    self.nextBtn:SetLabel(label)
    self.nextBtn:Show()
    self:UpdateProgress()
end

function T:ShowReview(log, title, body, button)
    self.view = "summary"
    self.q, self.picked = nil, nil
    self:ShowAnswersView(false)
    self.catLabel:SetText("")
    self.qText:SetText(title)
    for i, row in ipairs(self.review) do
        local entry = log[i]
        local q = entry and byId[entry.id]
        if q then
            row.q:SetText(q[4])
            row.a:SetText(q[5])
            local tex = entry.ok and ICON_OK or ICON_BAD
            if IFE.HasArt(tex) then row.icon:SetTexture(tex) else row.icon:SetColorTexture(IFE.Hex(entry.ok and C.correct or C.wrong)) end
            row:Show()
        else
            row:Hide()
        end
    end
    self.result:SetText(body or "")
    self.fact:SetText("")
    if button then
        self.nextBtn:SetLabel(button)
        self.nextBtn:Show()
    else
        self.nextBtn:Hide()
    end
    self:UpdateProgress()
end

---------------------------------------------------------------------------
-- Answering
---------------------------------------------------------------------------
function T:Record(q, ok)
    local db = DB()
    local s = db.stats
    s.answered = s.answered + 1
    if ok then s.correct = s.correct + 1 end
    s.catAnswered[q[2]] = (s.catAnswered[q[2]] or 0) + 1
    if ok then s.catCorrect[q[2]] = (s.catCorrect[q[2]] or 0) + 1 end
    db.seen[q[1]] = true
end

function T:Pick(slot)
    if self.view ~= "question" or self.picked or not self.q then return end
    local q, ok = self.q, self.order[slot] == 1
    local db = DB()
    self:Record(q, ok)
    if self.mode == "daily" then
        local d = db.daily
        d.results[d.idx] = ok
        d.picked = slot
        if #d.results >= DAILY_COUNT then self:FinishDaily() end
    else
        local e = db.endless
        e.picked = slot
        e.log = e.log or {}
        table.insert(e.log, 1, { id = q[1], ok = ok })
        while #e.log > DAILY_COUNT do table.remove(e.log) end
        if ok then e.score = e.score + 1 else e.strikes = e.strikes + 1 end
        if e.strikes >= STRIKES then
            e.over = true
            db.stats.runs = db.stats.runs + 1
            if e.score > db.stats.bestRun then
                db.stats.bestRun = e.score
                e.newBest = true
            end
        end
    end
    PlaySfx(ok and "LOOT_WINDOW_COIN_SOUND" or "IG_QUEST_LOG_ABANDON_QUEST")
    self:ShowFeedback(slot)
end

function T:Next()
    if self.view == "summary" then
        if self.mode == "daily" then self:SetMode("endless") else self:NewRun() end
        return
    end
    if not self.picked then return end
    local db = DB()
    if self.mode == "daily" then
        local d = db.daily
        if d.done then self:ShowDailySummary(true); return end
        d.idx, d.picked = d.idx + 1, nil
        self:ShowDailyQuestion()
    else
        local e = db.endless
        if e.over then self:ShowRunSummary(true); return end
        self:NextEndless()
    end
end

---------------------------------------------------------------------------
-- Daily Five
---------------------------------------------------------------------------
function T:DailyScore()
    local n = 0
    for _, ok in ipairs(DB().daily.results or {}) do if ok then n = n + 1 end end
    return n
end

function T:FinishDaily()
    local db = DB()
    local d, s = db.daily, db.stats
    if d.done then return end
    d.done = true
    local score = self:DailyScore()
    if s.lastDay ~= d.day then
        s.streak = (s.lastDay == d.day - 1) and s.streak + 1 or 1
        s.lastDay = d.day
        s.maxStreak = math.max(s.maxStreak, s.streak)
        s.dailyPlayed = s.dailyPlayed + 1
        s.dailyCorrect = s.dailyCorrect + score
        if score == DAILY_COUNT then s.perfect = s.perfect + 1 end
    end
end

function T:LoadDaily()
    local db = DB()
    self.day = IFE.DayNumber()
    if type(db.daily) ~= "table" or db.daily.day ~= self.day then
        db.daily = { day = self.day, idx = 1, results = {} }
    end
    local d = db.daily
    d.results = d.results or {}
    RecordIds(d)
    d.idx = math.max(1, math.min(DAILY_COUNT, d.idx or 1))
    if d.done then self:ShowDailySummary(false) else self:ShowDailyQuestion() end
end

function T:ShowDailyQuestion()
    local d = DB().daily
    local id = RecordIds(d)[d.idx]
    local q = byId[id]
    -- picked is only valid for the question it was made on
    local picked = d.results[d.idx] ~= nil and d.picked or nil
    self:ShowQuestion(q, DailyOrder(d.day, d.idx, id), picked)
end

local DAILY_WORDS = { [0] = "Back to the books!", "A start!", "Not bad.", "Well read!", "Scholarly!", "Perfect! Loremaster material." }

function T:ShowDailySummary(fresh)
    local d = DB().daily
    local ids = RecordIds(d)
    local log = {}
    for i = 1, DAILY_COUNT do log[i] = { id = ids[i], ok = d.results[i] } end
    local score = self:DailyScore()
    self:ShowReview(log, string.format("Daily Five complete: %d/%d\n|cffd1c7b0%s|r", score, DAILY_COUNT, DAILY_WORDS[score]), "", "Play Endless")
    self:UpdateCountdown()
    if fresh and score == DAILY_COUNT then PlaySfx("IG_QUEST_LIST_COMPLETE") end
end

function T:UpdateCountdown()
    local streak = CurrentStreak(DB().stats)
    local line = "Next Daily Five in |cffffffff" .. Clock(IFE.SecondsUntilMidnight()) .. "|r"
    if streak > 0 then line = line .. "     Streak: |cffffffff" .. streak .. "|r" end
    self.result:SetText(line)
end

---------------------------------------------------------------------------
-- Endless
---------------------------------------------------------------------------
function T:NewRun()
    local db = DB()
    db.endless = { score = 0, strikes = 0, log = {} }
    self:NextEndless()
end

function T:PickEndlessQuestion()
    local db = DB()
    local e, filter, seen = db.endless, db.filter, db.seen
    local pool = {}
    for _, q in ipairs(Bank()) do
        if filter == "all" or q[2] == filter then pool[#pool + 1] = q end
    end
    if #pool == 0 then pool = Bank(); filter = "all" end
    local function unseen()
        local t = {}
        for _, q in ipairs(pool) do if not seen[q[1]] and q[1] ~= e.lastId then t[#t + 1] = q end end
        return t
    end
    local cands = unseen()
    if #cands == 0 then
        for _, q in ipairs(pool) do seen[q[1]] = nil end -- pool exhausted: start over
        cands = unseen()
        if #cands == 0 then cands = pool end
        self.toast:Show_("You've seen every question here - reshuffling!", 2.5)
    end
    -- ease in: the first few questions of a run lean easy, then medium, then anything goes
    local allow = e.score < 3 and { e = true } or e.score < 8 and { e = true, m = true } or nil
    if allow then
        local tier = {}
        for _, q in ipairs(cands) do if allow[q[3]] then tier[#tier + 1] = q end end
        if #tier > 0 then cands = tier end
    end
    return cands[math.random(#cands)]
end

function T:NextEndless()
    local e = DB().endless
    local q = self:PickEndlessQuestion()
    e.id, e.order, e.picked, e.lastId = q[1], IFE.Shuffle({ 1, 2, 3, 4 }), nil, q[1]
    self:ShowQuestion(q, e.order)
end

function T:LoadEndless()
    local db = DB()
    if type(db.endless) ~= "table" or not db.endless.score then
        db.endless = { score = 0, strikes = 0, log = {} }
    end
    local e = db.endless
    e.log = e.log or {}
    if e.over and (not e.id or e.picked == nil or not byId[e.id]) then
        self:ShowRunSummary(false)
        return
    end
    local q = e.id and byId[e.id]
    if q and type(e.order) == "table" and #e.order == 4 then
        self:ShowQuestion(q, e.order, e.picked)
    else
        self:NextEndless()
    end
end

function T:ShowRunSummary(fresh)
    local db = DB()
    local e, s = db.endless, db.stats
    e.id, e.picked = nil, nil -- the run is over; a reload shows this summary again
    local title = string.format("Three strikes!  Final score: %d", e.score)
    local best = (e.newBest and e.score > 0) and "|cff6aaa64New best run!|r" or ("Best run: |cffffffff" .. s.bestRun .. "|r")
    self:ShowReview(e.log, title .. "\n|cffd1c7b0Your last answers this run|r", best, "Start New Run")
    if fresh and e.newBest and e.score > 0 then PlaySfx("IG_QUEST_LIST_COMPLETE") end
end

function T:SetFilter(key)
    local db = DB()
    if db.filter == key then return end
    db.filter = key
    self:UpdateBar()
    -- an unanswered question from another category is swapped out (no penalty)
    if self.mode == "endless" and self.view == "question" and not self.picked and self.q
        and key ~= "all" and self.q[2] ~= key then
        self:NextEndless()
    end
end

---------------------------------------------------------------------------
-- Modes
---------------------------------------------------------------------------
function T:SetMode(mode)
    self.statsPanel:Hide()
    self.mode = mode
    DB().mode = mode
    self.day = IFE.DayNumber()
    if mode == "daily" then self:LoadDaily() else self:LoadEndless() end
    self:UpdateBar()
end

---------------------------------------------------------------------------
-- Statistics panel
---------------------------------------------------------------------------
function T:BuildStats()
    local p = CreateFrame("Frame", nil, self.frame)
    p:SetSize(470, 430)
    p:SetPoint("CENTER", 0, 10)
    p:SetFrameLevel(self.frame:GetFrameLevel() + 30)
    p:EnableMouse(true)
    IFE.Skin(p, "window")
    local close = IFE.CloseButton(p, function() p:Hide() end)
    close:SetPoint("TOPRIGHT", -4, -4)
    local title = IFE.Label(p, "GameFontNormalLarge", "heading")
    title:SetPoint("TOP", 0, -22)
    title:SetText("Statistics")
    p.nums = {}
    local labels = { "Answered", "Correct %", "Best Run", "Daily\nStreak", "Max\nStreak" }
    for i, l in ipairs(labels) do
        local n = IFE.Label(p, "GameFontHighlightHuge")
        n:SetPoint("TOP", p, "TOPLEFT", 67 + (i - 1) * 84, -52)
        local lt = IFE.Label(p, "GameFontHighlightSmall", "muted")
        lt:SetPoint("TOP", n, "BOTTOM", 0, -4)
        lt:SetText(l)
        p.nums[i] = n
    end
    local ct = IFE.Label(p, "GameFontNormal", "heading")
    ct:SetPoint("TOP", 0, -140)
    ct:SetText("Correct by Category")
    local rule = IFE.Divider(p)
    rule:SetPoint("TOPLEFT", 30, -157); rule:SetPoint("TOPRIGHT", -30, -157)
    p.bars = {}
    for i, c in ipairs(IFE.TriviaCategories or {}) do
        local y = -168 - (i - 1) * 28
        local name = IFE.Label(p, "GameFontHighlightSmall")
        name:SetPoint("TOPRIGHT", p, "TOPLEFT", 150, y - 5)
        name:SetJustifyH("RIGHT")
        name:SetText(c.name)
        local bar = IFE.Bar(p, "#857560")
        bar:SetPoint("TOPLEFT", 158, y)
        bar:SetHeight(22)
        local v = IFE.Label(p, "GameFontHighlightSmall")
        v:SetPoint("LEFT", bar, "RIGHT", 6, 0)
        p.bars[i] = { key = c.key, bar = bar, value = v }
    end
    p.extra = IFE.Label(p, "GameFontHighlightSmall", "muted")
    p.extra:SetPoint("BOTTOM", 0, 26)
    p.extra:SetWidth(420)
    p:Hide()
    self.statsPanel = p
end

function T:ShowStats()
    local p, s = self.statsPanel, DB().stats
    p.nums[1]:SetText(tostring(s.answered))
    p.nums[2]:SetText(tostring(s.answered > 0 and math.floor(s.correct / s.answered * 100 + 0.5) or 0))
    p.nums[3]:SetText(tostring(s.bestRun))
    p.nums[4]:SetText(tostring(CurrentStreak(s)))
    p.nums[5]:SetText(tostring(s.maxStreak))
    for _, b in ipairs(p.bars) do
        local n, c = s.catAnswered[b.key] or 0, s.catCorrect[b.key] or 0
        local pct = n > 0 and c / n or 0
        b.bar:SetWidth(math.max(4, 220 * pct))
        IFE.TintBar(b.bar, pct >= 0.75 and C.correct or "#857560")
        b.value:SetText(n > 0 and string.format("%d%%  (%d/%d)", math.floor(pct * 100 + 0.5), c, n) or "-")
    end
    local seen, total = 0, #Bank()
    for _ in pairs(DB().seen) do seen = seen + 1 end
    p.extra:SetText(string.format("Daily Fives played: %d   Perfect days: %d   Endless runs: %d\nQuestions seen this cycle: %d of %d",
        s.dailyPlayed, s.perfect, s.runs, math.min(seen, total), total))
    p:Show()
end

---------------------------------------------------------------------------
function T:OnShow()
    if not self.mode then
        self:SetMode(DB().mode == "endless" and "endless" or "daily")
    elseif self.mode == "daily" and self.day ~= IFE.DayNumber() and not (self.view == "question" and self.picked) then
        self:SetMode("daily")
    end
    self:UpdateKeyboardCapture()
end

function T:OnHide()
    pcall(self.frame.EnableKeyboard, self.frame, false)
end

IFE.Trivia = { DailyIds = DailyIds, DailyOrder = DailyOrder, Rng = Rng,
    -- tests: forget cached bank lookups, as a /reload with a new data file would
    ResetCache = function() byId, catInfo, dailyCache = nil, nil, {}; Bank() end }

IFE:RegisterGame({
    key = "trivia",
    title = "Trivia of Azeroth",
    accent = "#7fb2e5",
    description = "Test your Warcraft knowledge: a Daily Five for everyone, or Endless until three strikes.",
    create = function(f)
        Bank()
        local self = setmetatable({ frame = f }, T)
        self:Build()
        f:HookScript("OnHide", function() self:OnHide() end)
        return self
    end,
    status = function()
        local db = DB()
        local d, s = db.daily, db.stats
        if type(d) == "table" and d.day == IFE.DayNumber() then
            local n = 0
            for _, ok in ipairs(d.results or {}) do if ok then n = n + 1 end end
            if d.done then
                local streak = CurrentStreak(s)
                return string.format("Daily Five: %d/%d today", n, DAILY_COUNT) .. (streak > 1 and ("  -  " .. streak .. "-day streak") or "")
            end
            if #(d.results or {}) > 0 then
                return string.format("Daily Five in progress (%d/%d)", #d.results, DAILY_COUNT)
            end
        end
        if s.bestRun > 0 then return "Today's Daily Five awaits  -  best run " .. s.bestRun end
        return "Today's Daily Five awaits"
    end,
    drawIcon = function(icon)
        if IFE.HasArt(ICON) then
            local t = icon:CreateTexture(nil, "ARTWORK")
            t:SetAllPoints()
            t:SetTexture(ICON)
            t:SetTexCoord(0.07, 0.93, 0.07, 0.93)
        else
            local bg = IFE.Rect(icon, "ARTWORK", "#2c4a6b")
            bg:SetAllPoints()
        end
        local qm = IFE.Text(icon, 40, "#ffd100", IFE.FONT, "THICKOUTLINE", "OVERLAY")
        qm:SetPoint("BOTTOMRIGHT", -4, 2)
        qm:SetText("?")
    end,
})
