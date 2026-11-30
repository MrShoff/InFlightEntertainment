-- Trivia of Azeroth: question data, Daily Five, Endless, keys, save/restore across a reload, status.
local IFE = InFlightEntertainment
local function fire(event, ...) for _, f in ipairs(ALL) do f:Fire("OnEvent", event, ...) end end

-- mock additions: keyboard state, texcoords, sounds, combat flag
local Obj = getmetatable(UIParent)
function Obj:SetTexCoord(...) self.tc = { ... } end
function Obj:EnableKeyboard(e) self.keyboard = e end
function Obj:SetPropagateKeyboardInput(p) self.propagate = p end
SOUNDKIT = { LOOT_WINDOW_COIN_SOUND = 120, IG_QUEST_LOG_ABANDON_QUEST = 846, IG_QUEST_LIST_COMPLETE = 878 }
local played = {}
function PlaySound(id) played[id] = (played[id] or 0) + 1 end
local COMBAT = false
function InCombatLockdown() return COMBAT end

-------------------------------------------------- question data
local Q, CATS = IFE.TriviaQuestions, IFE.TriviaCategories
assert(type(Q) == "table" and type(CATS) == "table", "data loaded")
local validCat, ids, perCat, perDiff = {}, {}, {}, { e = 0, m = 0, h = 0 }
for _, c in ipairs(CATS) do
    assert(c.key and c.name and c.short, "category fields"); validCat[c.key] = true; perCat[c.key] = 0
end
local function norm(s) return (s:lower():gsub("^%s+", ""):gsub("%s+$", "")) end
for i, q in ipairs(Q) do
    local tag = "question #" .. i .. " (id " .. tostring(q[1]) .. ")"
    assert(type(q[1]) == "number" and q[1] == math.floor(q[1]), tag .. ": numeric id")
    assert(not ids[q[1]], tag .. ": duplicate id"); ids[q[1]] = true
    assert(validCat[q[2]], tag .. ": bad category " .. tostring(q[2]))
    assert(perDiff[q[3]], tag .. ": bad difficulty " .. tostring(q[3]))
    for k = 4, 9 do assert(type(q[k]) == "string" and #q[k] > 0, tag .. ": field " .. k .. " missing") end
    assert(q[10] == nil, tag .. ": too many fields")
    assert(q[4]:sub(-1) == "?", tag .. ": question should end with '?'")
    local seenA = {}
    for k = 5, 8 do
        local a = norm(q[k]); assert(not seenA[a], tag .. ": duplicate answer '" .. q[k] .. "'"); seenA[a] = true
        assert(#q[k] <= 60, tag .. ": answer too long for the button")
    end
    assert(#q[4] <= 160, tag .. ": question too long for the panel")
    assert(#q[9] <= 140, tag .. ": fact too long")
    -- the fact shouldn't give a wrong answer as the truth: no wrong answer in the question text
    perCat[q[2]] = perCat[q[2]] + 1; perDiff[q[3]] = perDiff[q[3]] + 1
end
assert(#Q >= 300, "at least 300 questions, have " .. #Q)
local parts = {}
for _, c in ipairs(CATS) do
    assert(perCat[c.key] >= 30, "category " .. c.key .. " is thin"); parts[#parts + 1] = c.key .. " " .. perCat[c.key]
end
print(string.format("trivia: %d questions (%s; easy %d, medium %d, hard %d)", #Q, table.concat(parts, ", "), perDiff.e, perDiff.m, perDiff.h))

-------------------------------------------------- daily selection is deterministic and well-mixed
local TR = IFE.Trivia
local byId = {}
for _, q in ipairs(Q) do byId[q[1]] = q end
local distinctSets = {}
for day = 20000, 20400 do
    local a, b = TR.DailyIds(day), TR.DailyIds(day)
    assert(#a == 5, "five daily questions")
    local cats, uniq = {}, {}
    for slot, id in ipairs(a) do
        assert(id == b[slot], "same ids for the same day")
        local q = byId[id]
        assert(q, "daily id exists")
        assert(q[3] == ({ "e", "e", "m", "m", "h" })[slot], "difficulty plan easy, easy, medium, medium, hard")
        assert(not cats[q[2]], "different categories"); cats[q[2]] = true
        assert(not uniq[id], "distinct questions"); uniq[id] = true
        local o, o2 = TR.DailyOrder(day, slot, id), TR.DailyOrder(day, slot, id)
        local seen = {}
        for k = 1, 4 do assert(o[k] == o2[k], "same answer order"); assert(not seen[o[k]] and o[k] >= 1 and o[k] <= 4); seen[o[k]] = true end
    end
    distinctSets[table.concat(a, ",")] = true
end
local nsets = 0; for _ in pairs(distinctSets) do nsets = nsets + 1 end
assert(nsets > 380, "daily sets vary from day to day (" .. nsets .. ")")
print("trivia: daily picks deterministic, " .. nsets .. " distinct sets over 401 days")

-------------------------------------------------- open the game
fire("ADDON_LOADED", "InFlightEntertainment"); fire("PLAYER_LOGIN")
local F = IFE.frame
SlashCmdList.INFLIGHTENTERTAINMENT("")
assert(IFE:StartGame("trivia"), "trivia registered")
local G = IFE.instances.trivia
assert(G and G.frame:IsShown(), "trivia opens")
assert(G.mode == "daily" and G.view == "question", "starts on the Daily Five")
assert(G.frame.keyboard == true and G.frame.propagate == true, "keyboard captured with propagation")
assert(G.modeLabel.text:match("^Daily Five"), "mode label")
assert(not G.filterRow:IsShown(), "no category filter in daily")

local function correctSlot() for s = 1, 4 do if G.order[s] == 1 then return s end end end
local function wrongSlot() for s = 1, 4 do if G.order[s] ~= 1 then return s end end end
local function key(k) G.frame:Fire("OnKeyDown", k) end

-- every button shows one of the question's four answers, exactly once
local shown = {}
for s = 1, 4 do shown[G.answers[s].text.text] = true end
for k = 5, 8 do assert(shown[G.q[k]], "answer shown: " .. G.q[k]) end
assert(G.qText.text == G.q[4], "question text shown")

-------------------------------------------------- Daily Five: keys + clicks
local db = IFE.db.trivia
local today = IFE.DayNumber()
key("ESCAPE"); assert(G.frame.propagate == true and not G.picked, "Escape passes through")
key("W"); assert(G.frame.propagate == true, "movement keys pass through")
key("ENTER"); assert(G.frame.propagate == true, "Enter passes through before answering")
-- Q1: correct by key
local s1 = correctSlot()
key(tostring(s1))
assert(G.frame.propagate == false and G.picked == s1, "number key answers")
assert(db.daily.results[1] == true and db.stats.answered == 1 and db.stats.correct == 1, "recorded correct")
assert(G.result.text:match("Correct"), "correct feedback")
assert(G.fact.text == G.q[9], "fun fact shown")
assert(G.nextBtn:IsShown(), "next button shown")
key(tostring(wrongSlot())); assert(G.picked == s1 and db.stats.answered == 1, "can't answer twice")
key("SPACE"); assert(G.frame.propagate == false and db.daily.idx == 2 and not G.picked, "Space -> next question")
-- Q2: wrong by click
local q2 = G.q
G.answers[wrongSlot()]:Click()
assert(db.daily.results[2] == false and db.stats.answered == 2 and db.stats.correct == 1, "recorded wrong")
assert(G.result.text:find(q2[5], 1, true), "wrong feedback names the right answer")
assert(played[846] == 1 and played[120] == 1, "right/wrong sounds")
G.nextBtn:Click()
-- Q3: numpad
key("NUMPAD" .. correctSlot()); assert(db.daily.results[3] == true, "numpad keys work")
key("ENTER")

-------------------------------------------------- simulated /reload mid-daily (question 4 unanswered)
local function reload()
    local blob = db
    G.frame:Hide()
    IFE.instances.trivia = nil
    IFE:StartGame("trivia")
    G = IFE.instances.trivia
    db = IFE.db.trivia
    assert(db == blob)
end
local q4 = G.q[1]
reload()
assert(G.mode == "daily" and G.q[1] == q4 and not G.picked and db.daily.idx == 4, "reload restores daily question 4")
-- a bank update mid-day (questions reordered) must not change today's five
local savedIds = { unpack(db.daily.ids) }
assert(#savedIds == 5 and savedIds[4] == q4, "daily ids saved in the record")
local origQ = {}
for i, q in ipairs(IFE.TriviaQuestions) do origQ[i] = q end
local n = #IFE.TriviaQuestions
for i = 1, n do IFE.TriviaQuestions[i] = origQ[n + 1 - i] end
IFE.Trivia.ResetCache()
local recomputed = IFE.Trivia.DailyIds(today)
local differs = false
for i = 1, 5 do if recomputed[i] ~= savedIds[i] then differs = true end end
assert(differs, "reordering the bank changes the formula's picks (test precondition)")
reload()
assert(G.q[1] == q4 and db.daily.idx == 4, "same daily question after a bank reorder")
for i = 1, 5 do assert(db.daily.ids[i] == savedIds[i], "daily ids kept after a bank reorder") end
for i = 1, n do IFE.TriviaQuestions[i] = origQ[i] end
IFE.Trivia.ResetCache()
-- a record saved before ids were stored recomputes them from the bank, as before
db.daily.ids = nil
reload()
assert(G.q[1] == q4 and db.daily.ids and db.daily.ids[4] == q4, "legacy daily record recomputed + pinned")
print("trivia: daily questions pinned across bank changes OK")
G.answers[correctSlot()]:Click()
local pickedSlot = G.picked
reload()
assert(G.q[1] == q4 and G.picked == pickedSlot and G.nextBtn:IsShown(), "reload keeps the answered state + feedback")
assert(db.stats.answered == 4, "no double counting after reload")
G.nextBtn:Click()
-- Q5 (hard): answer wrong; the daily completes
G.answers[wrongSlot()]:Click()
assert(db.daily.done and G.nextBtn.text.text == "See Results", "daily done after five")
assert(db.stats.streak == 1 and db.stats.dailyPlayed == 1 and db.stats.lastDay == today and db.stats.dailyCorrect == 3, "daily stats")
G.nextBtn:Click()
assert(G.view == "summary" and G.qText.text:match("3/5"), "daily summary 3/5")
local rows = 0
for _, r in ipairs(G.review) do if r:IsShown() then rows = rows + 1 end end
assert(rows == 5, "five review rows")
for _, b in ipairs(G.answers) do assert(not b:IsShown(), "answers hidden in summary") end
assert(G.result.text:match("Next Daily Five in"), "countdown shown")
key("1"); assert(G.frame.propagate == true, "number keys pass through on the summary")
local status = IFE.games[#IFE.games] -- not necessarily trivia; find it
for _, def in ipairs(IFE.games) do if def.key == "trivia" then status = def.status end end
assert(status(G) == "Daily Five: 3/5 today", "status after daily: " .. status(G))
reload()
assert(G.view == "summary", "finished daily stays finished after reload")
print("trivia: daily five played, keys + reload OK")

-------------------------------------------------- next days: streak
local realDay = IFE.DayNumber
IFE.DayNumber = function() return today + 1 end
G:SetMode("daily")
assert(G.view == "question" and db.daily.day == today + 1 and db.daily.idx == 1, "new day, new daily")
assert(status(G) == "Today's Daily Five awaits", "status before playing")
for i = 1, 5 do G.answers[correctSlot()]:Click(); if i == 2 then assert(status(G) == "Daily Five in progress (2/5)", status(G)) end; G.nextBtn:Click() end
assert(db.stats.streak == 2 and db.stats.maxStreak == 2 and db.stats.perfect == 1, "streak continues, perfect day")
assert(status(G):match("2%-day streak"), "status shows streak")
assert(played[878] == 1, "perfect day fanfare")
IFE.DayNumber = function() return today + 4 end
G:ShowStats()
assert(G.statsPanel:IsShown() and G.statsPanel.nums[4].text == "0" and G.statsPanel.nums[5].text == "2", "missed days break the streak")
key("1"); assert(G.frame.propagate == true, "keys pass through while stats are open")
G.statsPanel:Hide()
IFE.DayNumber = realDay
print("trivia: streaks OK")

-------------------------------------------------- Endless
G:SetMode("endless")
assert(G.mode == "endless" and G.filterRow:IsShown() and G.view == "question", "endless")
assert(db.mode == "endless", "mode saved")
local e = db.endless
assert(e.score == 0 and e.strikes == 0, "fresh run")
-- the first questions of a run are easy
assert(G.q[3] == "e", "runs start easy")
for _ = 1, 4 do G.answers[correctSlot()]:Click(); G.nextBtn:Click() end
assert(e.score == 4 and G.pips[1].shown, "score counts")
-- reload mid-run, question unanswered
local qid, order = G.q[1], { unpack(G.order) }
reload()
assert(G.mode == "endless" and G.q[1] == qid and G.order[1] == order[1] and G.order[4] == order[4], "endless question + order restored")
assert(db.endless.score == 4, "run score restored")
e = db.endless
G.answers[wrongSlot()]:Click(); assert(e.strikes == 1, "strike 1")
G.nextBtn:Click()
G.answers[wrongSlot()]:Click(); G.nextBtn:Click()
G.answers[correctSlot()]:Click(); G.nextBtn:Click()
G.answers[wrongSlot()]:Click()
assert(e.over and e.score == 5 and db.stats.bestRun == 5 and db.stats.runs == 1, "three strikes end the run")
assert(G.nextBtn.text.text == "See Results", "see results")
reload() -- after the final answer but before the summary
assert(G.picked and G.nextBtn.text.text == "See Results", "final answer restored")
key("ENTER")
assert(G.view == "summary" and G.qText.text:match("Final score: 5"), "run summary")
assert(G.result.text:match("New best"), "new best shown")
reload()
assert(G.view == "summary", "summary survives reload")
assert(status(G):match("best run 5") or status(G):match("Daily Five"), "status mentions the run")
G.nextBtn:Click()
assert(G.view == "question" and db.endless.score == 0 and db.endless.strikes == 0, "new run")
-- a worse run doesn't replace the best
e = db.endless
for _ = 1, 3 do G.answers[wrongSlot()]:Click(); G.nextBtn:Click() end
assert(e.over and db.stats.bestRun == 5 and db.stats.runs == 2 and G.result.text:match("Best run"), "best kept")
G.nextBtn:Click()
print("trivia: endless runs, strikes, best + reload OK")

-------------------------------------------------- category filter + no repeats until exhausted
local filterBtn
for _, b in ipairs(G.filterBtns) do if b.key == "creatures" then filterBtn = b end end
for k in pairs(db.seen) do db.seen[k] = nil end -- start a clean cycle
local before = G.q[2]
filterBtn:Click()
assert(db.filter == "creatures", "filter saved")
if before ~= "creatures" then assert(G.q[2] == "creatures", "unanswered off-filter question swapped") end
local asked = {}
local creatureCount = perCat.creatures
for i = 1, creatureCount do
    assert(G.q[2] == "creatures", "filter respected")
    assert(not asked[G.q[1]], "no repeats before the pool is exhausted")
    asked[G.q[1]] = true
    G.answers[correctSlot()]:Click(); G.nextBtn:Click() -- correct answers keep the run alive
end
assert(G.toast.shown and G.toast.text.text:match("reshuffling"), "reshuffle notice when the pool runs out")
assert(G.q[2] == "creatures", "still creatures after reshuffle")
for _, b in ipairs(G.filterBtns) do if b.key == "all" then b:Click() end end
assert(db.filter == "all", "filter back to all")
print("trivia: category filter + no-repeat cycle OK (" .. creatureCount .. " creature questions)")

-------------------------------------------------- combat drops keyboard capture
COMBAT = true; fire("PLAYER_REGEN_DISABLED")
assert(G.frame.keyboard == false, "no keyboard capture in combat")
COMBAT = false; fire("PLAYER_REGEN_ENABLED")
assert(G.frame.keyboard == true, "capture back after combat")
-- REGEN_DISABLED fires before lockdown starts: InCombatLockdown() is still false in its handler
assert(G.view == "question" and not G.picked, "on an unanswered question")
local answeredBefore = db.stats.answered
fire("PLAYER_REGEN_DISABLED")
assert(G.frame.keyboard == false, "keyboard released as combat starts")
key("1")
assert(not G.picked and db.stats.answered == answeredBefore, "number keys don't answer in combat")
assert(G.frame.propagate == true, "keys still reach the client in combat")
COMBAT = true; G.frame.propagate = "untouched"
key("2"); assert(G.frame.propagate == "untouched" and not G.picked, "no propagate change during lockdown")
COMBAT = false; G.frame.propagate = true
fire("PLAYER_REGEN_ENABLED")
assert(G.frame.keyboard == true, "capture restored after combat")
key(tostring(correctSlot())); assert(G.picked, "keys work again after combat")
print("trivia: no key actions during combat OK")

-------------------------------------------------- icon + art fallback
local icon = CreateFrame("Frame", nil, UIParent)
for _, def in ipairs(IFE.games) do if def.key == "trivia" then def.drawIcon(icon) end end
ART_MISSING = true
for k in pairs(IFE.artCache) do IFE.artCache[k] = nil end
local icon2 = CreateFrame("Frame", nil, UIParent)
for _, def in ipairs(IFE.games) do if def.key == "trivia" then def.drawIcon(icon2) end end
ART_MISSING = false
for k in pairs(IFE.artCache) do IFE.artCache[k] = nil end

-------------------------------------------------- back to menu: status + saved variables
local function find(root, pred) if pred(root) then return root end for _, c in ipairs(root.children) do local r = find(c, pred) if r then return r end end end
local back = find(F, function(o) return o.text and type(o.text) == "table" and o.text.text == "< Back to Menu" end)
back:Click()
assert(not G.frame:IsShown() and G.frame.keyboard == false, "keyboard released on leaving")
assert(InFlightEntertainmentDB.trivia.stats.bestRun == 5, "saved variables")
print("trivia: status '" .. status(G) .. "', answered " .. db.stats.answered .. ", best run " .. db.stats.bestRun)
F:Hide()
print("TRIVIA PASSED")
