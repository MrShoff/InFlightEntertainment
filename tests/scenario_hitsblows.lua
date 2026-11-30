-- Hits and Blows: scoring (incl. repeats on Hard), daily codes, keyboard, win/loss,
-- streaks + stats, results panel, save/restore across a simulated /reload, menu status.
local IFE = InFlightEntertainment
local function fire(event, ...) for _, f in ipairs(ALL) do f:Fire("OnEvent", event, ...) end end

-- mock additions: keyboard state, alpha, combat / modifier flags, sounds
local Obj = getmetatable(UIParent)
function Obj:EnableKeyboard(e) self.keyboard = e end
function Obj:SetPropagateKeyboardInput(p) self.propagate = p end
function Obj:SetAlpha(a) self.alpha = a end
local COMBAT, CTRL = false, false
function InCombatLockdown() return COMBAT end
function IsControlKeyDown() return CTRL end
SOUNDKIT = { IG_QUEST_LIST_COMPLETE = 878 }
local played = {}
function PlaySound(id) played[id] = (played[id] or 0) + 1 end
math.randomseed(4242)

fire("ADDON_LOADED", "InFlightEntertainment"); fire("PLAYER_LOGIN")
local DAY = 20422
IFE.DayNumber = function() return DAY end
local HB = IFE.HitsBlows
assert(HB, "rules exposed")
local Score, DailyCode = HB.Score, HB.DailyCode

local function same(a, b) for i = 1, 4 do if a[i] ~= b[i] then return false end end return true end
local function str(c) return table.concat(c, "") end

-------------------------------------------------- scoring
local cases = {
    -- code, guess, hits, blows
    { { 1, 2, 3, 4 }, { 1, 2, 3, 4 }, 4, 0 },
    { { 1, 2, 3, 4 }, { 4, 3, 2, 1 }, 0, 4 },
    { { 1, 2, 3, 4 }, { 1, 3, 5, 6 }, 1, 1 },
    { { 1, 2, 3, 4 }, { 5, 6, 5, 6 }, 0, 0 },
    { { 1, 2, 3, 4 }, { 2, 1, 3, 4 }, 2, 2 },
    -- repeats (Hard)
    { { 1, 1, 2, 3 }, { 1, 1, 1, 1 }, 2, 0 },
    { { 1, 1, 2, 3 }, { 2, 1, 1, 4 }, 1, 2 },
    { { 1, 1, 2, 3 }, { 3, 3, 3, 3 }, 1, 0 },
    { { 4, 4, 4, 4 }, { 4, 1, 1, 1 }, 1, 0 },
    { { 1, 2, 1, 2 }, { 2, 1, 2, 1 }, 0, 4 },
    { { 1, 2, 2, 3 }, { 2, 2, 1, 1 }, 1, 2 },
    { { 1, 2, 3, 4 }, { 1, 1, 1, 1 }, 1, 0 },
    { { 7, 7, 1, 2 }, { 1, 7, 7, 7 }, 1, 2 },
    { { 5, 5, 5, 6 }, { 6, 5, 5, 5 }, 2, 2 },
}
for n, c in ipairs(cases) do
    local h, b = Score(c[1], c[2])
    assert(h == c[3] and b == c[4], string.format("case %d: %s vs %s -> %d/%d, want %d/%d", n, str(c[1]), str(c[2]), h, b, c[3], c[4]))
end
-- against an independent pairing implementation, on random codes with repeats
local function naive(code, guess)
    local cu, gu, h, b = {}, {}, 0, 0
    for i = 1, 4 do if code[i] == guess[i] then h = h + 1; cu[i] = true; gu[i] = true end end
    for i = 1, 4 do
        if not gu[i] then
            for j = 1, 4 do
                if not cu[j] and code[j] == guess[i] then cu[j] = true; b = b + 1; break end
            end
        end
    end
    return h, b
end
for _ = 1, 3000 do
    local a, g = {}, {}
    for i = 1, 4 do a[i] = math.random(7); g[i] = math.random(7) end
    local h1, b1 = Score(a, g)
    local h2, b2 = naive(a, g)
    assert(h1 == h2 and b1 == b2, "score mismatch " .. str(a) .. " " .. str(g))
    assert(h1 + b1 <= 4)
end
print("hitsblows: scoring OK (" .. #cases .. " cases + 3000 random)")

-------------------------------------------------- daily codes
local seenN, seenH, repeatsH, diffDays = {}, {}, 0, 0
local nN, nH = 0, 0
for day = DAY, DAY + 364 do
    local n, h = DailyCode("normal", day), DailyCode("hard", day)
    assert(same(n, DailyCode("normal", day)) and same(h, DailyCode("hard", day)), "daily codes are deterministic")
    local u = {}
    for i = 1, 4 do
        assert(n[i] >= 1 and n[i] <= 6 and not u[n[i]], "normal code: 4 different gems of 6")
        u[n[i]] = true
        assert(h[i] >= 1 and h[i] <= 7, "hard code uses 7 gems")
    end
    local hu, rep = {}, false
    for i = 1, 4 do if hu[h[i]] then rep = true end hu[h[i]] = true end
    if rep then repeatsH = repeatsH + 1 end
    if not seenN[str(n)] then seenN[str(n)] = true; nN = nN + 1 end
    if not seenH[str(h)] then seenH[str(h)] = true; nH = nH + 1 end
    if not same(DailyCode("normal", day), DailyCode("normal", day + 1)) then diffDays = diffDays + 1 end
end
assert(nN >= 200 and nH >= 300, "daily codes vary: " .. nN .. " normal, " .. nH .. " hard distinct in a year")
assert(repeatsH >= 100 and repeatsH <= 250, "hard codes repeat gems sometimes (" .. repeatsH .. "/365)")
assert(diffDays >= 350, "consecutive days differ")
local gem7 = false
for day = DAY, DAY + 60 do for i = 1, 4 do if DailyCode("hard", day)[i] == 7 then gem7 = true end end end
assert(gem7, "the 7th gem shows up in hard codes")
print(string.format("hitsblows: daily codes deterministic; %d/%d distinct per year, %d hard codes with repeats", nN, nH, repeatsH))

-------------------------------------------------- solver used to play (first code consistent with all feedback)
local function candidates(diff)
    local n, rep, list = HB.DIFF[diff].colors, HB.DIFF[diff].repeats, {}
    for a = 1, n do for b = 1, n do for c = 1, n do for d = 1, n do
        local code = { a, b, c, d }
        local ok = true
        if not rep then ok = a ~= b and a ~= c and a ~= d and b ~= c and b ~= d and c ~= d end
        if ok then list[#list + 1] = code end
    end end end end
    return list
end
local CAND = { normal = candidates("normal"), hard = candidates("hard") }
assert(#CAND.normal == 360 and #CAND.hard == 2401)
local function nextGuess(g)
    for _, c in ipairs(CAND[g.diff]) do
        local ok = true
        for _, prev in ipairs(g.guesses) do
            local h1, b1 = Score(g.code, prev)
            local h2, b2 = Score(c, prev)
            if h1 ~= h2 or b1 ~= b2 then ok = false; break end
        end
        if ok then return c end
    end
end

-------------------------------------------------- open the game
local F = IFE.frame
SlashCmdList.INFLIGHTENTERTAINMENT("")
assert(F:IsShown())
local def
for _, d in ipairs(IFE.games) do if d.key == "hitsblows" then def = d end end
assert(def and def.title == "Hits and Blows" and def.drawIcon and def.description, "registered")
assert(def.status() == "Today's Normal and Hard codes await", "status before playing: " .. def.status())
assert(IFE:StartGame("hitsblows"))
local G = IFE.instances.hitsblows
assert(G and G.frame:IsShown(), "game opens")
assert(G.help:IsShown() and IFE.db.hitsblows.seenHelp, "How to Play shows on the first visit")
assert(G.frame.keyboard == true and G.frame.propagate == true, "keyboard captured with propagation")
G.frame:Fire("OnKeyDown", "1"); assert(G.frame.propagate == true and G.g.current[1] == 0, "keys ignored while help is open")
G.help.ok:Click(); assert(not G.help:IsShown())
local g = G.g
assert(g.mode == "daily" and g.diff == "normal" and g.day == DAY and same(g.code, DailyCode("normal", DAY)), "today's daily Normal code")
assert(G.palette[7]:IsShown() == false and G.palette[6]:IsShown(), "6 gems on Normal")
assert(not G.secret[1].gem:IsShown() and G.secret[1].q:IsShown(), "code hidden")
assert(G.rows[1].hl:IsShown() and not G.rows[2].hl:IsShown(), "row 1 active")
print("hitsblows: opens on today's daily Normal; help first time")

-------------------------------------------------- keyboard + palette input
local K = function(k) G.frame:Fire("OnKeyDown", k) end
K("ESCAPE"); assert(G.frame.propagate == true, "Escape passes through")
K("W"); assert(G.frame.propagate == true, "movement keys pass through")
K("7"); assert(G.frame.propagate == true and g.current[1] == 0, "7 is not a gem on Normal")
K("2"); assert(G.frame.propagate == false and g.current[1] == 2, "2 adds a Sapphire")
K("2"); assert(g.current[2] == 0, "no repeated gems in Normal guesses")
assert(G.palette[2].icon.alpha == 0.35, "used gem dimmed in the palette")
K("NUMPAD5"); assert(g.current[2] == 5, "numpad works")
G.palette[1]:Click(); assert(g.current[3] == 1, "palette click")
K("BACKSPACE"); assert(g.current[3] == 0 and G.frame.propagate == false, "Backspace removes the last gem")
K("ENTER"); assert(#g.guesses == 0, "incomplete guess not submitted")
assert(not G.submitBtn:IsEnabled(), "Submit disabled until 4 gems")
K("3"); K("4"); assert(str(g.current) == "2534")
G.rows[1].slots[2]:Click(); assert(str(g.current) == "2034", "click a slot to take that gem out")
K("6"); assert(str(g.current) == "2634", "next gem fills the hole")
G.rows[2].slots[1]:Click(); assert(str(g.current) == "2634", "other rows aren't editable")
K("1"); assert(str(g.current) == "2634", "full guess stays put")
CTRL = true; K("BACKSPACE"); assert(G.frame.propagate == true and str(g.current) == "2634", "Ctrl combos pass through"); CTRL = false
COMBAT = true; fire("PLAYER_REGEN_DISABLED"); assert(G.frame.keyboard == false, "keyboard released in combat")
COMBAT = false; fire("PLAYER_REGEN_ENABLED"); assert(G.frame.keyboard == true, "keyboard back after combat")
-- REGEN_DISABLED fires before lockdown starts: InCombatLockdown() is still false in its handler
fire("PLAYER_REGEN_DISABLED")
assert(G.frame.keyboard == false, "keyboard released as combat starts")
K("BACKSPACE"); K("ENTER"); K("1")
assert(str(g.current) == "2634" and #g.guesses == 0, "no key actions in combat")
assert(G.frame.propagate == true, "keys reach the client in combat")
fire("PLAYER_REGEN_ENABLED"); assert(G.frame.keyboard == true, "keyboard back after combat")
assert(G.submitBtn:IsEnabled())
print("hitsblows: keyboard + palette input OK")

-------------------------------------------------- play the daily to a win
local function enter(code) for i = 1, 4 do K(tostring(code[i])) end K("ENTER") end
local function clear() for _ = 1, 4 do G:RemoveLast() end end
clear()
local n = 0
while not g.done do
    local c = nextGuess(g)
    enter(c); n = n + 1
    local h, b = Score(g.code, c)
    local row = G.rows[#g.guesses]
    local hits, blows = 0, 0
    for k = 1, 4 do if row.pegs[k].kind == "hit" then hits = hits + 1 elseif row.pegs[k].kind == "blow" then blows = blows + 1 end end
    assert(hits == h and blows == b, "pegs show the score")
    assert(row.score.text:find(h .. "|r hit") and row.score.text:find(b .. "|r blow"), "numbers show the score")
end
assert(g.won and #g.guesses == n and n <= 10, "daily cracked in " .. n)
assert(G.secret[1].gem:IsShown() and not G.secret[1].q:IsShown(), "code revealed")
assert(not G.submitBtn:IsEnabled() and not G.palette[1]:IsEnabled(), "input locked after the game")
K("1"); assert(G.frame.propagate == true, "keys pass through after the game")
local s = IFE.db.hitsblows.stats.normal
assert(s.played == 1 and s.won == 1 and s.streak == 1 and s.maxStreak == 1 and s.dist[n] == 1, "stats recorded")
assert((played[878] or 0) == 1, "win sound")
assert(not G.results:IsShown()); RunTimers(2)
assert(G.results:IsShown() and G.results.title.text == "Code Cracked!", "results panel after a win")
assert(G.results.nums[1].text == "1" and G.results.nums[2].text == "100" and G.results.nums[3].text == "1", "results numbers")
assert(G.results.grid[n][1]:IsShown() and not (G.results.grid[n + 1] and G.results.grid[n + 1][1]:IsShown()), "game grid has one row per guess")
assert(G.results.grid[n][1].kind == "hit" and G.results.grid[n][4].kind == "hit", "last grid row all hits")
assert(G.results.bars[n].value.text == "1", "distribution bar")
assert(def.status() == "Today: Normal cracked in " .. n .. "/10, Hard waiting", "status: " .. def.status())
G.results:Hide()
-- re-opening the daily doesn't count it twice
G:LoadDaily("normal"); assert(G.g == g and g.done)
G:RecordResult(g); assert(s.played == 1, "no double counting")
print("hitsblows: daily Normal cracked in " .. n .. "; stats + results OK")

-------------------------------------------------- Hard: repeats in guesses + scoring on the board
G.diffBtns.hard:Click()
g = G.g
assert(g.diff == "hard" and g.mode == "daily" and same(g.code, DailyCode("hard", DAY)), "today's Hard code")
assert(G.palette[7]:IsShown(), "7 gems on Hard")
K("7"); K("7"); K("7"); K("7")
assert(str(g.current) == "7777", "repeats allowed on Hard")
clear()
-- force a known code to check repeat scoring on the board
local saveCode = g.code
g.code = { 1, 1, 2, 3 }
enter({ 1, 1, 1, 1 })
assert(G.rows[1].pegs[1].kind == "hit" and G.rows[1].pegs[2].kind == "hit" and G.rows[1].pegs[3].kind == nil, "1111 vs 1123 = 2 hits, 0 blows")
enter({ 2, 1, 1, 4 })
local r2 = G.rows[2].pegs
assert(r2[1].kind == "hit" and r2[2].kind == "blow" and r2[3].kind == "blow" and r2[4].kind == nil, "2114 vs 1123 = 1 hit, 2 blows")
g.code = saveCode
g.guesses = {} -- back to the real code (test-only reset)
G:Refresh()
-- leave the Hard daily mid-game: 2 guesses + a partial guess, for the reload test
enter(nextGuess(g)); enter(nextGuess(g))
K("3"); K("3")
assert(#g.guesses == 2 and str(g.current) == "3300")
assert(def.status():find("Hard 2/10 so far"), "status: " .. def.status())
print("hitsblows: Hard repeats + scoring on the board OK")

-------------------------------------------------- save / restore across a simulated /reload
local function deepcopy(v, seen)
    local t = type(v)
    assert(t ~= "function" and t ~= "userdata" and t ~= "thread", "saved data holds a " .. t)
    if t ~= "table" then return v end
    seen = seen or {}
    assert(not seen[v], "saved data has a cycle")
    seen[v] = true
    assert(getmetatable(v) == nil, "saved table has a metatable")
    local c = {}
    for k, x in pairs(v) do
        assert(type(k) == "string" or type(k) == "number", "saved key type")
        c[k] = deepcopy(x, seen)
    end
    seen[v] = nil
    return c
end
local saved = deepcopy(InFlightEntertainmentDB)
-- stats saved as strings (older/edited saves) are converted, not reset
local sn = saved.hitsblows.stats.normal
local want = { played = sn.played, won = sn.won, streak = sn.streak, maxStreak = sn.maxStreak, dist = {} }
for k, v in pairs(want) do if k ~= "dist" then sn[k] = tostring(v) end end
for i = 1, 10 do want.dist[i] = sn.dist[i]; sn.dist[i] = tostring(sn.dist[i]) end
sn.practiceWon = "junk"
G.frame:Hide()
IFE.instances.hitsblows = nil
InFlightEntertainmentDB = saved
IFE.db = saved
assert(IFE:StartGame("hitsblows"))
local G2 = IFE.instances.hitsblows
assert(G2 ~= G, "a fresh instance")
G = G2; g = G.g
assert(not G.help:IsShown(), "help only on the very first visit")
assert(g.mode == "daily" and g.diff == "hard" and #g.guesses == 2 and str(g.current) == "3300", "game in progress restored")
assert(G.rows[1].slots[1].value == g.guesses[1][1] and G.rows[3].slots[1].value == 3 and G.rows[3].hl:IsShown(), "board redrawn")
assert(IFE.db.hitsblows.stats.normal.played == 1, "stats survive the reload")
sn = IFE.db.hitsblows.stats.normal
for k, v in pairs(want) do if k ~= "dist" then assert(sn[k] == v, "string stat " .. k .. " converted") end end
for i = 1, 10 do assert(sn.dist[i] == want.dist[i], "string dist converted") end
assert(sn.practiceWon == 0, "an unreadable stat falls back to its default")
K("1"); K("2"); K("ENTER")
assert(#g.guesses == 3, "keep playing after the reload")
-- the Normal daily (already won) is still won after switching back
G.diffBtns.normal:Click(); assert(G.g.done and G.g.won and G.g.diff == "normal", "won Normal daily kept")
G.diffBtns.hard:Click(); assert(G.g == g, "back to the Hard game")
print("hitsblows: save/restore across reload OK")

-------------------------------------------------- corrupt / stale saves are replaced
IFE.db.hitsblows.games.daily_normal.code = { 1, 1, 1, 1 }
G:LoadDaily("normal")
assert(same(G.g.code, DailyCode("normal", DAY)) and #G.g.guesses == 0, "a tampered daily is rebuilt")
-- (that also wipes today's Normal result from the board, but stats keep the win)
assert(IFE.db.hitsblows.stats.normal.played == 1)
IFE.db.hitsblows.games.practice_hard = { mode = "practice", diff = "hard", code = { 9, 9, 9, 9 }, guesses = {} }
G:LoadPractice("hard")
assert(G.g.code[1] <= 7 and G.g.mode == "practice", "bad practice save replaced")

-------------------------------------------------- practice: loss, then a new code
G:LoadPractice("normal", true)
g = G.g
assert(g.mode == "practice" and g.diff == "normal" and IFE.db.hitsblows.mode == "practice")
assert(G.modeBtn.text.text == "Daily" and G.title.text == "Practice Normal")
-- ten guesses that can't be right
local wrong = {}
for _, c in ipairs(CAND.normal) do if not same(c, g.code) then wrong[#wrong + 1] = c end if #wrong == 10 then break end end
for i = 1, 10 do
    assert(not g.done, "still playing before guess " .. i)
    enter(wrong[i])
end
assert(g.done and not g.won, "ten misses lose")
RunTimers(2)
assert(G.results:IsShown() and G.results.title.text == "Out of Guesses", "results after a loss")
local sp = IFE.db.hitsblows.stats.normal
assert(sp.practicePlayed == 1 and sp.practiceWon == 0 and sp.played == 1, "practice counted apart from daily")
assert(G.results.practice.text == "Practice Normal: 1 played, 0 cracked")
local old = g.code
G.results.play:Click()
assert(G.g ~= g and G.g.mode == "practice" and #G.g.guesses == 0 and not same(G.g.code, old), "New Practice Code")
-- solve some practice codes on both difficulties with the solver
for _, diff in ipairs({ "normal", "hard" }) do
    for _ = 1, 6 do
        G:LoadPractice(diff, true)
        g = G.g
        while not g.done do enter(nextGuess(g)) end
        assert(g.won, diff .. " practice code cracked within 10 (" .. #g.guesses .. ")")
    end
end
assert(IFE.db.hitsblows.stats.hard.practiceWon == 6 and IFE.db.hitsblows.stats.normal.practiceWon == 6)
assert(IFE.db.hitsblows.stats.hard.played == 0, "practice doesn't touch daily stats")
-- an abandoned practice code counts as played
G:LoadPractice("normal", true); enter(nextGuess(G.g))
local pp = sp.practicePlayed
G:PracticeButton()
assert(sp.practicePlayed == pp + 1 and #G.g.guesses == 0, "abandoning a started practice code counts it")
print("hitsblows: practice loss/win, results panel OK")

-------------------------------------------------- streaks over several days
G:ToggleMode(); assert(G.g.mode == "daily")
s = IFE.db.hitsblows.stats.normal -- the table loaded after the reload
local function playDaily(diff, win)
    G:LoadDaily(diff)
    local gg = G.g
    if win then
        while not gg.done do enter(nextGuess(gg)) end
    else
        local w = {}
        for _, c in ipairs(CAND[diff]) do if not same(c, gg.code) then w[#w + 1] = c end if #w == 10 then break end end
        for i = 1, 10 do enter(w[i]) end
    end
    assert(gg.done and gg.won == win)
    return gg
end
DAY = DAY + 1; playDaily("normal", true)
assert(s.streak == 2 and s.maxStreak == 2 and s.played == 2 and s.won == 2, "streak 2")
DAY = DAY + 1; playDaily("normal", true)
assert(s.streak == 3 and s.maxStreak == 3, "streak 3")
DAY = DAY + 1; playDaily("normal", false)
assert(s.streak == 0 and s.maxStreak == 3 and s.played == 4 and s.won == 3, "a loss breaks the streak")
DAY = DAY + 1; playDaily("normal", true)
assert(s.streak == 1, "streak restarts")
DAY = DAY + 3
G:ShowResults()
assert(G.results.nums[3].text == "0" and G.results.nums[4].text == "3", "missed days show a broken streak")
assert(G.results.nums[2].text == "80", "win % = 4/5")
G.results:Hide()
-- OnShow on a new day moves a finished daily on to today's code
F:Hide(); F:Show()
assert(G.g.day == DAY and not G.g.done, "new day, new code")
-- a daily still in progress at midnight is kept until finished
enter(nextGuess(G.g))
local inprog = G.g
DAY = DAY + 1
F:Hide(); F:Show()
assert(G.g == inprog, "yesterday's daily in progress is kept")
while not inprog.done do enter(nextGuess(inprog)) end
assert(s.streak == 1 and s.lastWinDay == DAY - 1, "late finish counts for its own day")
playDaily("normal", true)
assert(s.streak == 2, "and today's win continues it")
print("hitsblows: streaks + day rollover OK")

-------------------------------------------------- daily codes are all winnable within 10 by the solver
local worst = 0
for _, diff in ipairs({ "normal", "hard" }) do
    for day = DAY, DAY + 40 do
        local gg = { diff = diff, code = DailyCode(diff, day), guesses = {} }
        repeat
            local c = nextGuess(gg); gg.guesses[#gg.guesses + 1] = c
        until same(c, gg.code)
        worst = math.max(worst, #gg.guesses)
    end
end
assert(worst <= 10, "worst solver game " .. worst)
print("hitsblows: simple solver cracks 82 daily codes in <= " .. worst)

-------------------------------------------------- menu status + icon
local back
local function findBtn(root) if root.text and type(root.text) == "table" and root.text.text == "< Back to Menu" then return root end for _, c in ipairs(root.children) do local r = findBtn(c) if r then return r end end end
back = findBtn(F); back:Click()
assert(not G.frame:IsShown() and G.frame.keyboard == false, "back to the menu releases the keyboard")
local st = def.status()
assert(st:find("^Today: Normal cracked in %d+/10, Hard waiting$"), "status: " .. st)
local icon = CreateFrame("Frame", nil, UIParent); def.drawIcon(icon)
assert(#icon.children >= 12, "icon drawn")
F:Hide()
print("HITSBLOWS PASSED")
