-- Gryphon Glide: a one-button flier. Tap to beat your gryphon's wings and thread the gaps
-- between stone watchtowers and hanging Horde towers. Fixed 60 Hz physics (same game at any frame
-- rate), parallax scenery clipped to the play area, Classic WoW chrome around it.
local _, IFE = ...

---------------------------------------------------------------------------
-- Tuning (pixels, seconds). y grows upward from the bottom of the play area.
---------------------------------------------------------------------------
local STEP = 1 / 60          -- physics step
local MAX_FRAME = 0.25       -- longest frame we simulate (alt-tab, loading hitch)
local PLAY_W, PLAY_H = 652, 486
local GROUND = 48            -- top of the road strip
local GRAVITY = 1500
local FLAP_V = 430           -- upward speed after a wing beat (~58 px climb)
local MAX_FALL = 620
local SPEED = 150            -- scroll speed
local SPACING = 236          -- tower-to-tower distance
local TOWER_W = 80
local TEX_H = 1024 * TOWER_W / 128   -- tower / crag art is 128x1024
local GAP_START, GAP_MIN, GAP_SHRINK = 156, 138, 0.5  -- gap narrows 0.5 px per point, never below 138
local GAP_SHIFT = 130        -- max change of the gap centre from one pair to the next
local GAP_MARGIN = 40        -- at least this much tower/crag above and below a gap
local BIRD_X, BIRD_SIZE = 170, 60
local READY_Y = 270
local HIT_W, HIT_H = 17, 12  -- half extents of the gryphon's body box (sprite is 60x60)
local INSET_X, INSET_TOWER, INSET_CRAG = 6, 4, 4  -- forgiving edges of the obstacle art (top = Horde battlements)
local CREST_Y, CREST_SIZE = 78, 20 -- Horde crest on the hanging tower's banner (px above the battlements)

-- The game's own Horde crest, from the first art this client has.
local function SetHordeCrest(t)
    for _, atlas in ipairs({ "MountJournalIcons-Horde", "poi-horde" }) do
        if C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(atlas) and t.SetAtlas then
            t:SetAtlas(atlas); return true
        end
    end
    local files = {
        { "Interface\\FriendsFrame\\PlusManz-Horde", 0, 1, 0, 1 },
        { "Interface\\TargetingFrame\\UI-PVP-Horde", 0, 0.625, 0, 0.625 },
    }
    for _, f in ipairs(files) do
        if IFE.HasArt(f[1]) then t:SetTexture(f[1]); t:SetTexCoord(f[2], f[3], f[4], f[5]); return true end
    end
    return false -- plain red banner
end
local RESTART_DELAY = 0.45   -- ignore flaps this long after a crash
local ANGLES = { 25, 10, 0, -15, -30, -45, -60, -80 } -- sprite sheet columns (degrees, nose up +)
local WING_SEQ = { 1, 2, 3, 2 }
local WING_RATE = 0.075
local FLAP_KEYS = { SPACE = true, UP = true, W = true }

local TIERS = { -- score needed, name, medal tint
    { 50, "Arcanite Wings", "#ff70d8" },
    { 35, "Truesilver Wings", "#a8dcff" },
    { 20, "Gold Wings", "#ffd100" },
    { 10, "Silver Wings", "#d4d8de" },
    { 5, "Copper Wings", "#d07a3c" },
}

local function Tier(score)
    for _, t in ipairs(TIERS) do
        if score >= t[1] then return t end
    end
end

local function DB()
    local d = IFE.db.glide
    d.best = d.best or 0
    d.played = d.played or 0
    if d.sound == nil then d.sound = true end
    return d
end

local function Sound(name)
    if not DB().sound then return end
    local id = SOUNDKIT and SOUNDKIT[name]
    if id and PlaySound then pcall(PlaySound, id, "SFX") end
end

local function Clamp(v, lo, hi) if v < lo then return lo elseif v > hi then return hi end return v end

local G = {}
G.__index = G

---------------------------------------------------------------------------
-- Construction
---------------------------------------------------------------------------
-- A horizontally repeating scenery strip (copies placed side by side, scrolled each frame).
function G:Layer(file, tileW, tileH, y, factor, drawLayer, sublevel)
    local layer = { tileW = tileW, y = y, factor = factor, tex = {} }
    for i = 1, math.ceil(PLAY_W / tileW) + 1 do
        local t = self.play:CreateTexture(nil, drawLayer, nil, sublevel)
        t:SetTexture(IFE.MEDIA .. file)
        t:SetSize(tileW, tileH)
        layer.tex[i] = t
    end
    self.layers[#self.layers + 1] = layer
    return layer
end

function G:Build()
    local f = self.frame

    -- top bar: best / flights on the left, sound toggle on the right
    self.bestLabel = IFE.Label(f, "GameFontNormalLarge", "heading")
    self.bestLabel:SetPoint("TOPLEFT", 6, -7)
    self.playedLabel = IFE.Label(f, "GameFontHighlightSmall", "muted")
    self.playedLabel:SetPoint("LEFT", self.bestLabel, "RIGHT", 18, -1)
    self.soundBtn = IFE.Check(f, "Sound", function() return DB().sound end, function()
        DB().sound = not DB().sound
        if DB().sound then Sound("LOOT_WINDOW_COIN_SOUND") end
    end, true)
    self.soundBtn:SetPoint("TOPRIGHT", -2, -1)
    IFE.Tooltip(self.soundBtn, "Sound", "Play a coin clink for each tower passed and a thud when you crash.")
    local sep = IFE.Divider(f, "BORDER")
    sep:SetPoint("TOPLEFT", 0, -30); sep:SetPoint("TOPRIGHT", 0, -30)

    -- the play area, clipped, inside a Classic edge
    local panel = CreateFrame("Frame", nil, f)
    panel:SetSize(PLAY_W + 8, PLAY_H + 8)
    panel:SetPoint("TOP", 0, -38)
    self.panel = panel
    local play = CreateFrame("Frame", nil, panel)
    play:SetSize(PLAY_W, PLAY_H)
    play:SetPoint("CENTER")
    play:SetClipsChildren(true)
    play:EnableMouse(true)
    self.play = play
    local rim = CreateFrame("Frame", nil, panel)
    rim:SetPoint("TOPLEFT", -3, 3); rim:SetPoint("BOTTOMRIGHT", 3, -3)
    rim:SetFrameLevel(play:GetFrameLevel() + 6)
    IFE.Edge(rim, IFE.THEME.edge, 16)

    -- scenery, back to front
    self.layers = {}
    local sky = play:CreateTexture(nil, "BACKGROUND", nil, -8)
    sky:SetTexture(IFE.MEDIA .. "glide_sky")
    sky:SetAllPoints()
    self:Layer("glide_clouds", 512, 256, PLAY_H - 256, 0.08, "BACKGROUND", -7)
    self:Layer("glide_far", 512, 256, GROUND, 0.2, "BACKGROUND", -6)
    self:Layer("glide_hills", 512, 256, GROUND - 4, 0.45, "BACKGROUND", -5)
    self:Layer("glide_ground", 96, 48, 0, 1, "ARTWORK", 2) -- the road sits above the tower bases

    -- obstacle visuals (pool, reused as pairs scroll past)
    self.pool = {}
    for i = 1, 6 do
        local low = play:CreateTexture(nil, "ARTWORK", nil, 0)
        low:SetTexture(IFE.MEDIA .. "glide_tower")
        local high = play:CreateTexture(nil, "ARTWORK", nil, 0)
        high:SetTexture(IFE.MEDIA .. "glide_tower_horde") -- the tower, flipped, flying the Horde banner
        local crest = play:CreateTexture(nil, "ARTWORK", nil, 1)
        crest:SetSize(CREST_SIZE, CREST_SIZE)
        crest:SetPoint("CENTER", high, "BOTTOM", 0, CREST_Y)
        if not SetHordeCrest(crest) then crest:SetAlpha(0) end
        low:Hide(); high:Hide(); crest:Hide()
        self.pool[i] = { low = low, high = high, crest = crest }
    end

    local bird = play:CreateTexture(nil, "ARTWORK", nil, 4)
    bird:SetTexture(IFE.MEDIA .. "glide_gryphon")
    bird:SetSize(BIRD_SIZE, BIRD_SIZE)
    self.bird = bird

    -- HUD (score + messages), above the scenery; no mouse so clicks reach the play area
    local hud = CreateFrame("Frame", nil, play)
    hud:SetAllPoints()
    hud:SetFrameLevel(play:GetFrameLevel() + 3)
    self.scoreText = IFE.Text(hud, 40, "#ffffff", IFE.FONT, "THICKOUTLINE")
    self.scoreText:SetPoint("TOP", 0, -18)
    self.title = IFE.Label(hud, "GameFontNormalHuge", "heading")
    self.title:SetPoint("CENTER", 0, 92)
    self.prompt = IFE.Label(hud, "GameFontHighlightLarge")
    self.prompt:SetPoint("TOP", self.title, "BOTTOM", 0, -10)
    self.hint = IFE.Label(hud, "GameFontHighlightSmall", "muted")
    self.hint:SetPoint("TOP", self.prompt, "BOTTOM", 0, -8)
    self.hint:SetText("Space, W or Up beats your wings. Fly through the gaps; mind the ground.")

    self:BuildOver()

    -- input
    play:SetScript("OnMouseDown", function(_, button) if button == "LeftButton" then self:Input() end end)
    play:SetScript("OnUpdate", function(_, elapsed) self:Advance(elapsed) end)
    f:SetScript("OnKeyDown", function(_, key) self:OnKey(key) end)
    local ev = CreateFrame("Frame", nil, f)
    ev:RegisterEvent("PLAYER_REGEN_DISABLED")
    ev:RegisterEvent("PLAYER_REGEN_ENABLED")
    ev:SetScript("OnEvent", function(_, event)
        IFE.NoteCombatEvent(event)
        if event == "PLAYER_REGEN_DISABLED" then self:Pause() end
        if event == "PLAYER_REGEN_DISABLED" or event == "PLAYER_REGEN_ENABLED" then self:UpdateKeyboardCapture() end
    end)
end

-- Game-over board: a small Classic dialog over the play area.
function G:BuildOver()
    local p = CreateFrame("Frame", nil, self.panel)
    p:SetSize(300, 252)
    p:SetPoint("CENTER", self.play, "CENTER", 0, 12)
    p:SetFrameLevel(self.play:GetFrameLevel() + 20)
    p:EnableMouse(true)
    IFE.Skin(p, "window")
    local title = IFE.Label(p, "GameFontNormalHuge", "heading")
    title:SetPoint("TOP", 0, -20)
    title:SetText("Grounded!")
    local rule = IFE.Divider(p)
    rule:SetPoint("TOPLEFT", 28, -50); rule:SetPoint("TOPRIGHT", -28, -50)

    p.medal = p:CreateTexture(nil, "ARTWORK")
    p.medal:SetTexture(IFE.MEDIA .. "glide_medal")
    p.medal:SetSize(76, 76)
    p.medal:SetPoint("TOPLEFT", 22, -60)
    p.tier = IFE.Label(p, "GameFontNormalSmall")
    p.tier:SetPoint("TOP", p.medal, "BOTTOM", 0, 0)
    p.tier:SetWidth(110)

    local function Row(label, y)
        local l = IFE.Label(p, "GameFontNormal", "heading")
        l:SetPoint("TOPLEFT", 136, y)
        l:SetText(label)
        local v = IFE.Label(p, "GameFontHighlightHuge")
        v:SetPoint("TOPRIGHT", -30, y + 4)
        v:SetJustifyH("RIGHT")
        return v
    end
    p.score = Row("Score", -70)
    p.best = Row("Best", -108)
    p.newBest = IFE.Label(p, "GameFontNormalSmall", "#ff8000")
    p.newBest:SetPoint("TOPRIGHT", -30, -138)
    p.newBest:SetText("New best!")

    p.again = IFE.Button(p, 140, 26, "Fly again", { size = 13 }, function() self:Reset() end)
    p.again:SetPoint("BOTTOM", 0, 36)
    local or_ = IFE.Label(p, "GameFontDisableSmall", "muted")
    or_:SetPoint("TOP", p.again, "BOTTOM", 0, -4)
    or_:SetText("or press Space")
    p:Hide()
    self.over = p
end

---------------------------------------------------------------------------
-- Deterministic random numbers (Park-Miller; products stay exact in doubles)
---------------------------------------------------------------------------
function G:Random()
    self.seed = (self.seed * 16807) % 2147483647
    return self.seed / 2147483647
end

---------------------------------------------------------------------------
-- Game flow
---------------------------------------------------------------------------
-- Back to the start screen. seed is optional (tests pass one).
function G:Reset(seed)
    self.seed = seed or ((math.floor((time and time() or 0) + (GetTime and GetTime() or 0) * 1000) % 2147483646) + 1)
    self.state = "ready"
    self.score, self.t, self.acc, self.steps = 0, 0, 0, 0
    self.dist, self.prevDist = 0, 0
    self.y, self.prevY, self.vy = READY_Y, READY_Y, 0
    self.wingT, self.overT = 0, 0
    self.pairs, self.nextId, self.lastGap = {}, 0, nil
    self.newBest = false
    self.over:Hide()
    self:ShowMessage("Gryphon Glide", "Click or press Space to fly", true)
    self:UpdateScore()
    self:UpdateBar()
    self:Render(1)
end

function G:ShowMessage(title, prompt, hint)
    self.title:SetText(title or "")
    self.prompt:SetText(prompt or "")
    self.title:SetShown(title ~= nil)
    self.prompt:SetShown(prompt ~= nil)
    self.hint:SetShown(hint and true or false)
end

function G:UpdateScore()
    self.scoreText:SetText(tostring(self.score))
    self.scoreText:SetShown(self.state ~= "ready")
end

function G:UpdateBar()
    local d = DB()
    self.bestLabel:SetText("Best: " .. d.best)
    self.playedLabel:SetText("Flights: " .. d.played)
end

-- The one button: start, flap, resume, or (after a moment) fly again.
function G:Input()
    local st = self.state
    if st == "ready" then
        self.state = "playing"
        self:ShowMessage(nil, nil, false)
        self:UpdateScore()
        self:Flap()
    elseif st == "playing" then
        self:Flap()
    elseif st == "paused" then
        self.state = "playing"
        self.acc = 0
        self:ShowMessage(nil, nil, false)
        self:Flap()
    elseif st == "over" and self.overT >= RESTART_DELAY then
        self:Reset()
    end
end

function G:Flap()
    self.vy = FLAP_V
    self.wingT = 0
end

function G:Pause()
    if self.state ~= "playing" then return end
    self.state = "paused"
    self.acc = 0
    self:ShowMessage("Paused", "Click or press Space to keep flying", false)
end

function G:Gap()
    return math.max(GAP_MIN, GAP_START - self.score * GAP_SHRINK)
end

function G:SpawnPair(x)
    local gap = self:Gap()
    local lo, hi = GROUND + GAP_MARGIN + gap / 2, PLAY_H - GAP_MARGIN - gap / 2
    local c
    if self.lastGap then
        c = self.lastGap + (self:Random() * 2 - 1) * GAP_SHIFT
    else
        c = (lo + hi) / 2 + (self:Random() * 2 - 1) * 50
    end
    c = math.floor(Clamp(c, lo, hi) + 0.5)
    self.lastGap = c
    self.nextId = self.nextId + 1
    self.pairs[#self.pairs + 1] = { id = self.nextId, x = x, gapY = c, gap = gap }
end

-- Does the gryphon's body box overlap the ground, the sky ceiling or a pair?
function G:Collides()
    local by1, by2 = self.y - HIT_H, self.y + HIT_H
    if by1 <= GROUND or by2 >= PLAY_H then return true end
    local bx1, bx2 = self.dist + BIRD_X - HIT_W, self.dist + BIRD_X + HIT_W
    for _, p in ipairs(self.pairs) do
        if bx2 > p.x + INSET_X and bx1 < p.x + TOWER_W - INSET_X then
            if by1 < p.gapY - p.gap / 2 - INSET_TOWER or by2 > p.gapY + p.gap / 2 + INSET_CRAG then return true end
        end
    end
    return false
end

function G:Crash()
    self.state = "dying"
    if self.vy > 0 then self.vy = 0 end
    local d = DB()
    d.played = d.played + 1
    if self.score > d.best then
        d.best = self.score
        self.newBest = true
    end
    Sound("IG_QUEST_LOG_ABANDON_QUEST")
    self:UpdateBar()
end

function G:ShowOver()
    local p, d = self.over, DB()
    p.score:SetText(tostring(self.score))
    p.best:SetText(tostring(d.best))
    p.newBest:SetShown(self.newBest)
    local tier = Tier(self.score)
    if tier then
        p.medal:SetVertexColor(IFE.Hex(tier[3]))
        p.medal:SetDesaturated(false)
        p.medal:SetAlpha(1)
        p.tier:SetText(tier[2])
        p.tier:SetTextColor(IFE.Hex(tier[3]))
    else
        p.medal:SetVertexColor(0.5, 0.5, 0.5)
        p.medal:SetAlpha(0.45)
        p.tier:SetText("Wings at 5")
        p.tier:SetTextColor(0.6, 0.6, 0.6)
    end
    if self.newBest then Sound("IG_QUEST_LIST_COMPLETE") end
    p:Show()
end

-- One fixed physics step.
function G:Step(dt)
    self.steps = self.steps + 1
    self.t = self.t + dt
    self.prevY, self.prevDist = self.y, self.dist
    local st = self.state
    if st == "ready" then
        self.dist = self.dist + SPEED * dt
        self.y = READY_Y + math.sin(self.t * 4) * 8
        self.vy = 0
        self.wingT = self.wingT + dt
    elseif st == "playing" then
        self.dist = self.dist + SPEED * dt
        self.vy = math.max(self.vy - GRAVITY * dt, -MAX_FALL)
        self.y = self.y + self.vy * dt
        self.wingT = self.wingT + dt
        -- new pairs just off the right edge, old ones dropped off the left
        local edge = self.dist + PLAY_W + 20
        local last = self.pairs[#self.pairs]
        while not last or last.x + SPACING <= edge do
            self:SpawnPair(last and last.x + SPACING or edge)
            last = self.pairs[#self.pairs]
        end
        while self.pairs[1] and self.pairs[1].x + TOWER_W < self.dist - 10 do table.remove(self.pairs, 1) end
        -- a point for each pair whose middle the gryphon has passed
        for _, p in ipairs(self.pairs) do
            if not p.scored and p.x + TOWER_W / 2 <= self.dist + BIRD_X then
                p.scored = true
                self.score = self.score + 1
                self:UpdateScore()
                Sound("LOOT_WINDOW_COIN_SOUND")
            end
        end
        if self:Collides() then self:Crash() end
    elseif st == "dying" then
        self.vy = math.max(self.vy - GRAVITY * dt, -MAX_FALL)
        self.y = self.y + self.vy * dt
        if self.y - HIT_H <= GROUND then
            self.y = GROUND + HIT_H
            self.state = "over"
            self.overT = 0
            self:ShowOver()
        end
    elseif st == "over" then
        self.overT = self.overT + dt
    end
end

-- Frame driver: accumulate real time, step at a fixed rate, draw in between steps.
function G:Advance(elapsed)
    if not self.play:IsVisible() then return end
    if elapsed > MAX_FRAME then elapsed = MAX_FRAME end
    if elapsed < 0 then elapsed = 0 end
    if self.state == "paused" then self:Render(1) return end
    self.acc = self.acc + elapsed
    while self.acc >= STEP - 1e-9 do
        self:Step(STEP)
        self.acc = self.acc - STEP
    end
    self:Render(Clamp(self.acc / STEP, 0, 1))
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------
function G:Pose()
    local st, vy = self.state, self.vy
    local angle, row
    if st == "ready" then
        angle = 0
    elseif st == "over" then
        angle = -15
    else
        angle = Clamp(vy * 0.11, -80, 25)
    end
    if st == "dying" or st == "over" then
        row = 4
    elseif st == "playing" and vy < -350 then
        row = 2 -- wings spread in a dive
    else
        row = WING_SEQ[math.floor(self.wingT / WING_RATE) % #WING_SEQ + 1]
    end
    local col, bestD = 1, math.huge
    for i, a in ipairs(ANGLES) do
        local dd = math.abs(a - angle)
        if dd < bestD then col, bestD = i, dd end
    end
    return col, row
end

function G:Render(alpha)
    local play = self.play
    local dist = self.prevDist + (self.dist - self.prevDist) * alpha
    local y = self.prevY + (self.y - self.prevY) * alpha
    for _, L in ipairs(self.layers) do
        local off = (dist * L.factor) % L.tileW
        for i, t in ipairs(L.tex) do
            t:SetPoint("BOTTOMLEFT", play, "BOTTOMLEFT", (i - 1) * L.tileW - off, L.y)
        end
    end
    local used = self.used -- reused every frame (no per-frame garbage)
    if not used then used = {}; self.used = used end
    wipe(used)
    for _, p in ipairs(self.pairs) do
        local v = self.pool[(p.id - 1) % #self.pool + 1]
        used[v] = true
        local x = p.x - dist
        local lowH = p.gapY - p.gap / 2 - GROUND
        local highY = p.gapY + p.gap / 2
        local highH = PLAY_H - highY
        v.low:SetSize(TOWER_W, lowH)
        v.low:SetPoint("BOTTOMLEFT", play, "BOTTOMLEFT", x, GROUND)
        v.low:SetTexCoord(0, 1, 0, lowH / TEX_H)
        v.low:Show()
        v.high:SetSize(TOWER_W, highH)
        v.high:SetPoint("BOTTOMLEFT", play, "BOTTOMLEFT", x, highY)
        v.high:SetTexCoord(0, 1, 1 - highH / TEX_H, 1)
        v.high:Show(); v.crest:Show()
    end
    for _, v in ipairs(self.pool) do
        if not used[v] then v.low:Hide(); v.high:Hide(); v.crest:Hide() end
    end
    local col, row = self:Pose()
    self.bird:SetTexCoord((col - 1) / 8, col / 8, (row - 1) / 4, row / 4)
    self.bird:SetPoint("CENTER", play, "BOTTOMLEFT", BIRD_X, y)
    self.poseCol, self.poseRow = col, row
end

---------------------------------------------------------------------------
-- Keyboard: Space / W / Up flap while the game is open (never in combat).
-- Every other key still reaches the game client.
---------------------------------------------------------------------------
function G:UpdateKeyboardCapture()
    local want = self.frame:IsVisible() and not IFE.InCombat()
    pcall(self.frame.EnableKeyboard, self.frame, want and true or false)
    if want then pcall(self.frame.SetPropagateKeyboardInput, self.frame, true) end
end

function G:OnKey(key)
    local handled = FLAP_KEYS[key] and not (IsControlKeyDown() or IsAltKeyDown()) and not IFE.InCombat()
    if not InCombatLockdown() then pcall(self.frame.SetPropagateKeyboardInput, self.frame, not handled) end
    if handled then self:Input() end
end

function G:OnShow()
    if not self.state then self:Reset() end
    self:UpdateBar()
    self:UpdateKeyboardCapture()
end

-- Window closed, back to the menu, or landed: freeze the run.
function G:OnHide()
    self:Pause()
    pcall(self.frame.EnableKeyboard, self.frame, false)
end

---------------------------------------------------------------------------
IFE:RegisterGame({
    key = "glide",
    title = "Gryphon Glide",
    hidden = true, -- not listed in More Games until found...
    rare = true,   -- ...which happens by playing it when it turns up (at half odds) as the random pick
    accent = "#e07b39",
    description = "Tap to beat your gryphon's wings and weave between the towers. How far can you fly?",
    create = function(f)
        local self = setmetatable({ frame = f }, G)
        self:Build()
        f:HookScript("OnHide", function() self:OnHide() end)
        self:Reset()
        return self
    end,
    status = function()
        local d = IFE.db.glide
        if (d.best or 0) > 0 then
            return "Best flight: " .. d.best .. (d.best == 1 and " tower" or " towers")
        end
        return "Ready for take-off"
    end,
    drawIcon = function(icon)
        local sky = icon:CreateTexture(nil, "BACKGROUND")
        sky:SetTexture(IFE.MEDIA .. "glide_sky")
        sky:SetAllPoints()
        local hills = icon:CreateTexture(nil, "BORDER")
        hills:SetTexture(IFE.MEDIA .. "glide_hills")
        hills:SetTexCoord(0, 0.25, 0.5, 1)
        hills:SetPoint("BOTTOMLEFT"); hills:SetPoint("BOTTOMRIGHT"); hills:SetHeight(42)
        local tower = icon:CreateTexture(nil, "ARTWORK")
        tower:SetTexture(IFE.MEDIA .. "glide_tower")
        tower:SetTexCoord(0, 1, 0, 0.09)
        tower:SetSize(22, 46)
        tower:SetPoint("BOTTOMRIGHT", -4, 0)
        local crag = icon:CreateTexture(nil, "ARTWORK")
        crag:SetTexture(IFE.MEDIA .. "glide_tower_horde")
        crag:SetTexCoord(0, 1, 0.97, 1)
        crag:SetSize(22, 18)
        crag:SetPoint("TOPRIGHT", -4, 0)
        local bird = icon:CreateTexture(nil, "OVERLAY")
        bird:SetTexture(IFE.MEDIA .. "glide_gryphon")
        bird:SetTexCoord(1 / 8, 2 / 8, 0, 1 / 4) -- wings up, nose slightly raised
        bird:SetSize(58, 58)
        bird:SetPoint("CENTER", -8, 2)
    end,
})
