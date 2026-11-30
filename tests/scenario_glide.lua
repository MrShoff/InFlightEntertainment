-- Gryphon Glide: physics, scoring, collisions, saved bests, pausing and fixed-step determinism.
local IFE = InFlightEntertainment
local function fire(event, ...) for _, f in ipairs(ALL) do f:Fire("OnEvent", event, ...) end end
local function find(root, pred) if pred(root) then return root end for _, c in ipairs(root.children) do local r = find(c, pred) if r then return r end end end
local function near(a, b, eps, msg) assert(math.abs(a - b) <= (eps or 1e-9), (msg or "mismatch") .. ": " .. tostring(a) .. " vs " .. tostring(b)) end

-- mock additions: record texcoords / clipping / keyboard state, game sounds, combat flag
local Obj = getmetatable(UIParent)
function Obj:SetTexCoord(...) self.tc = { ... } end
function Obj:SetClipsChildren(c) self.clips = c end
function Obj:EnableKeyboard(e) self.keyboard = e end
function Obj:SetPropagateKeyboardInput(p) self.propagate = p end
SOUNDKIT = { LOOT_WINDOW_COIN_SOUND = 120, IG_QUEST_LOG_ABANDON_QUEST = 846, IG_QUEST_LIST_COMPLETE = 878 }
local played = {}
function PlaySound(id) played[id] = (played[id] or 0) + 1 end
local COMBAT = false
function InCombatLockdown() return COMBAT end

fire("ADDON_LOADED", "InFlightEntertainment"); fire("PLAYER_LOGIN")
local F = IFE.frame
SlashCmdList.INFLIGHTENTERTAINMENT("")
assert(F:IsShown(), "window open")
-- Rare game: never listed until found; turns up as the random pick at half the odds of
-- any other game, and playing it from that card unlocks it.
assert(not find(F, function(o) return o.def and o.def.key == "glide" and o:IsShown() end) or IFE:MenuGames()[6].def.key == "glide",
    "no Gryphon Glide card unless it's the random pick")
local function reopen() F:Hide(); F:Show() end
local counts, trials = {}, 6000
for _ = 1, trials do
    reopen()
    local k = IFE:MenuGames()[6].def.key
    counts[k] = (counts[k] or 0) + 1
end
local others, n = 0, 0
for k, c in pairs(counts) do if k ~= "glide" then others = others + c; n = n + 1 end end
local ratio = (counts.glide or 0) / (others / n)
assert(ratio > 0.3 and ratio < 0.75, "Gryphon Glide shows at about half the odds of other games: " .. ratio)
print(string.format("glide: random-pick odds vs an average game = %.2f (%d of %d)", ratio, counts.glide or 0, trials))
assert(not IFE.db.glide.found, "seeing it doesn't unlock it")
repeat reopen() until IFE:MenuGames()[6].def.key == "glide"
local card = IFE.menu.byKey.glide
assert(card:IsShown() and card.pick:IsShown() and card.pick.text:find("Rare find"), "the card is marked as a rare find")
card:Click()
local G = IFE.instances.glide
assert(G and G.play and G.frame:IsShown(), "playing the rare card opens Gryphon Glide")
assert(IFE.db.glide.found, "playing it unlocks it")
print("glide: rare random pick + unlock OK")

local STEP = 1 / 60
local function tick(dt, n) local upd = G.play:GetScript("OnUpdate"); for _ = 1, n or 1 do upd(G.play, dt) end end

-------------------------------------------------- start screen + chrome
assert(G.play.clips == true, "play area clips its children")
assert(G.state == "ready" and G.title:IsShown() and G.prompt.text == "Click or press Space to fly", "start screen")
assert(G.frame.keyboard == true and G.frame.propagate == true, "keyboard captured with propagation")
G:Reset(12345)
tick(STEP, 120)
assert(G.state == "ready" and #G.pairs == 0, "no towers before the first flap")
assert(math.abs(G.y - 270) <= 8.01 and G.dist > 0, "gryphon bobs while the scenery scrolls")
print("glide: start screen OK")

-------------------------------------------------- keys: only Space/W/Up are swallowed
G.frame:Fire("OnKeyDown", "ESCAPE"); assert(G.frame.propagate == true and G.state == "ready", "Escape passes through")
G.frame:Fire("OnKeyDown", "SPACE"); assert(G.frame.propagate == false and G.state == "playing", "Space starts the flight")
print("glide: key capture OK")

-------------------------------------------------- flap physics
G:Reset(12345)
G:Input()
assert(G.state == "playing" and G.vy == 430, "flap sets upward speed")
local y0, top = G.y, G.y
tick(STEP)
near(G.vy, 430 - 1500 * STEP, 1e-9, "gravity after one step")
local sawUp = G.poseCol <= 2
while G.vy > 0 do tick(STEP); top = math.max(top, G.y) end
local climb = top - y0
assert(climb > 55 and climb < 65, "a flap climbs ~62 px, got " .. climb)
while G.vy > -400 do tick(STEP) end
assert(sawUp and G.poseCol >= 6, "gryphon tilts nose-up after a flap, nose-down in a dive (col " .. G.poseCol .. ")")
local rows = {}
G:Flap(); for _ = 1, 20 do tick(STEP); rows[G.poseRow] = true end
assert(rows[1] and rows[2] and rows[3], "wing-beat cycles through three frames")
assert(G.bird.tc and #G.bird.tc == 4, "sprite frame chosen by texcoords")
print(string.format("glide: flap climbs %.1f px, wings + tilt OK", climb))

-------------------------------------------------- deterministic stepping (any frame rate -> same flight)
local function flight(dts, frames)
    G:Reset(777); G:Input()
    for i = 1, frames do tick(dts[(i - 1) % #dts + 1]) end
    return { y = G.y, vy = G.vy, dist = G.dist, steps = G.steps, gap = G.pairs[1] and G.pairs[1].gapY, state = G.state }
end
local runs = { flight({ 0.0155 }, 40), flight({ 0.00775 }, 80), flight({ 0.002, 0.029 }, 40), flight({ 0.005 }, 124) }
for i = 2, #runs do
    local a, b = runs[1], runs[i]
    assert(a.steps == 37 and b.steps == 37, "37 steps at every frame rate (" .. a.steps .. ", " .. b.steps .. ")")
    near(a.y, b.y, 1e-9, "y"); near(a.vy, b.vy, 1e-9, "vy"); near(a.dist, b.dist, 1e-9, "dist")
    assert(a.gap == b.gap and a.state == b.state, "same towers")
end
-- the same flight stepped directly
G:Reset(777); G:Input(); for _ = 1, 37 do G:Step(STEP) end
near(G.y, runs[1].y, 1e-9, "direct stepping")
-- a long hitch is clamped (no tunnelling through towers after alt-tab)
G:Reset(777); G:Input()
local d0 = G.dist; tick(5)
assert(G.steps <= 15 and G.dist - d0 <= 150 * 0.25 + 1e-6, "huge elapsed clamped to 0.25 s")
print("glide: fixed 60 Hz stepping is frame-rate independent; hitches clamped")

-------------------------------------------------- scoring + fairness: an autopilot flies through gaps
local function steer()
    local target
    for _, p in ipairs(G.pairs) do
        if p.x + 80 - G.dist > 170 - 17 then target = p break end
    end
    if target and G.y < target.gapY - target.gap / 2 + 36 and G.vy <= 0 then G:Input() end
end
local function autopilot(seed, goal)
    G:Reset(seed); G:Input()
    local frames, scoredAt = 0, {}
    while G.state == "playing" and G.score < goal and frames < 60 * 600 do
        steer()
        local before = G.score
        tick(STEP); frames = frames + 1
        if G.score > before then
            for _, p in ipairs(G.pairs) do
                if p.scored and not scoredAt[p.id] then
                    scoredAt[p.id] = true
                    assert(p.x + 40 <= G.dist + 170 and p.x + 40 > G.dist + 170 - 150 * STEP - 1e-6, "point awarded as the pair's middle is passed")
                end
            end
        end
    end
    return G.score, G.state
end
local coins0 = played[120] or 0
for _, seed in ipairs({ 1, 99, 4242, 31337 }) do
    local score, state = autopilot(seed, 40)
    assert(state == "playing" and score == 40, "seed " .. seed .. ": autopilot should clear 40 pairs, got " .. score .. " (" .. state .. ")")
end
assert((played[120] or 0) - coins0 == 160, "coin clink per point")
local gaps = {}
for i = 2, #G.pairs do
    assert(math.abs(G.pairs[i].gapY - G.pairs[i - 1].gapY) <= 130, "gap shift bounded")
    assert(G.pairs[i].gap >= 138, "gap size bounded")
end
assert(G.scoreText.text == "40", "HUD shows the score")
print("glide: autopilot cleared 40 pairs on 4 seeds; scoring + fairness OK")

-------------------------------------------------- pause on hide / combat / landing
local y1, d1 = G.y, G.dist
F:Hide()
assert(G.state == "paused" and G.frame.keyboard == false, "closing the window pauses the run")
F:Show()
tick(STEP, 30)
assert(G.state == "paused" and G.y == y1 and G.dist == d1, "stays frozen until the player is ready")
assert(G.title.text == "Paused", "pause message")
G:Input(); assert(G.state == "playing" and G.vy == 430, "click resumes with a wing beat")
COMBAT = true; fire("PLAYER_REGEN_DISABLED")
assert(G.state == "paused" and G.frame.keyboard == false, "combat pauses and releases the keyboard")
G.frame:Fire("OnKeyDown", "SPACE"); assert(G.state == "paused", "no key capture in combat")
COMBAT = false; fire("PLAYER_REGEN_ENABLED"); assert(G.frame.keyboard == true, "keyboard back after combat")
G.frame:Fire("OnKeyDown", "W"); assert(G.state == "playing", "W resumes")
-- REGEN_DISABLED fires before lockdown starts: InCombatLockdown() is still false in its handler
fire("PLAYER_REGEN_DISABLED")
assert(G.state == "paused" and G.frame.keyboard == false, "combat start pauses and releases the keyboard")
G.frame:Fire("OnKeyDown", "SPACE"); G.frame:Fire("OnKeyDown", "W")
assert(G.state == "paused" and G.frame.propagate == true, "no flaps from keys in combat")
fire("PLAYER_REGEN_ENABLED"); assert(G.frame.keyboard == true, "keyboard back after combat")
G.frame:Fire("OnKeyDown", "SPACE"); assert(G.state == "playing", "Space resumes after combat")
local usedT = G.used
assert(type(usedT) == "table", "render scratch table exists")
tick(STEP, 3); assert(G.used == usedT, "render reuses one scratch table")
-- landing: the flight ends and Core auto-hides the window
IFE.db.autoShow = true; TAXI = true; F:Hide(); fire("PLAYER_CONTROL_LOST"); RunTimers(2)
assert(F:IsShown(), "auto-shown on taxi")
G:Input(); assert(G.state == "playing")
TAXI = false; fire("PLAYER_CONTROL_GAINED"); RunTimers(2)
assert(not F:IsShown() and G.state == "paused", "landing closes the window and pauses")
SlashCmdList.INFLIGHTENTERTAINMENT(""); assert(G.state == "paused", "still paused when reopened")
print("glide: pauses on hide, combat and landing OK")

-------------------------------------------------- collision ends the run; best saved
local best0, played0 = IFE.db.glide.best, IFE.db.glide.played
local scoreNow = G.score
G:Input(); G.vy = 0 -- resume without the wing beat; the autopilot takes over
-- steer into the next crag
local p
for _, q in ipairs(G.pairs) do if q.x - G.dist > 170 + 17 then p = q break end end
assert(p, "a pair ahead")
while G.state == "playing" and p.x + 6 - G.dist > 170 + 17 + 3 do steer(); tick(STEP) end
assert(G.state == "playing", "autopilot reached the pair")
G.y = p.gapY + p.gap / 2 + 30; G.prevY = G.y; G.vy = 0
for _ = 1, 3 do if G.state ~= "playing" then break end tick(STEP) end
assert(G.state == "dying", "hitting a crag ends the run")
assert(IFE.db.glide.played == played0 + 1 and IFE.db.glide.best == math.max(best0, scoreNow), "stats recorded at the crash")
local thud = played[846] or 0
for _ = 1, 600 do if G.state ~= "dying" then break end tick(STEP) end
assert(G.state == "over" and G.over:IsShown(), "falls to the ground, game over board")
near(G.y, 48 + 12, 1e-9, "rests on the road")
assert(G.over.score.text == tostring(scoreNow) and G.over.best.text == tostring(IFE.db.glide.best), "board shows score + best")
assert(G.over.tier.text == "Truesilver Wings", "40 earns Truesilver Wings: " .. tostring(G.over.tier.text))
assert(G.over.newBest:IsShown(), "new best flagged")
assert(thud >= 1, "crash thud")
-- Space too soon after the crash is ignored, then flies again
G.frame:Fire("OnKeyDown", "SPACE"); assert(G.state == "over", "no instant restart")
tick(STEP, 30)
G.frame:Fire("OnKeyDown", "SPACE"); assert(G.state == "ready" and not G.over:IsShown(), "Space -> fly again")

-- a worse run: straight into the ground; best is kept
G:Reset(5); G:Input()
for _ = 1, 600 do if G.state == "over" then break end tick(STEP) end
assert(G.state == "over" and G.score == 0, "ground crash")
assert(IFE.db.glide.best == 40 and IFE.db.glide.played == played0 + 2, "best kept, games counted")
assert(not G.over.newBest:IsShown() and G.over.tier.text == "Wings at 5", "no medal at 0")
-- ceiling is solid too
G:Reset(6); G:Input()
for _ = 1, 200 do if G.state ~= "playing" then break end G:Flap(); tick(STEP) end
assert(G.state ~= "playing" and G.y + 12 >= 486 - 8, "flying into the sky ceiling ends the run")
for _ = 1, 600 do if G.state == "over" then break end tick(STEP) end
G.over.again:Click(); assert(G.state == "ready", "Fly again button")

-------------------------------------------------- menu status + saved data
local btnBack = find(F, function(o) return o.text and type(o.text) == "table" and o.text.text == "< Back to Menu" end)
btnBack:Click()
assert(not G.frame:IsShown(), "back to the menu")
assert(InFlightEntertainmentDB.glide.best == 40 and InFlightEntertainmentDB.glide.played == played0 + 3, "saved variables")
print("glide: best " .. IFE.db.glide.best .. ", flights " .. IFE.db.glide.played)
F:Hide()
print("GLIDE PASSED")
