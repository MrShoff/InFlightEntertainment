-- Memory Match: classic concentration. Turn two cards; a matching pair stays face up,
-- a mismatch turns back after a moment (or straight away when you click on). Small 4x4,
-- Medium 6x5 and Large 6x6 boards of WoW item and spell icons. One daily board per size
-- (the same icons and layout for everyone, seeded from the day) plus unlimited random
-- boards. The board in progress for every slot (daily/random x size) lives in
-- IFE.db.memory and survives /reload; a half-turned pair comes back face down.
local _, IFE = ...
local T = IFE.THEME

local SIZE_KEYS = { "small", "medium", "large" }
local SIZE_NAME = { small = "Small", medium = "Medium", large = "Large" }
-- card = card side in px, gap between cards; each board fits under the 80px header strip
local SIZES = {
    small = { rows = 4, cols = 4, card = 98, gap = 10 },
    medium = { rows = 5, cols = 6, card = 76, gap = 10 },
    large = { rows = 6, cols = 6, card = 64, gap = 8 },
}
for _, s in pairs(SIZES) do s.n = s.rows * s.cols; s.pairs = s.n / 2 end
local DAILY_SALT = { small = 13, medium = 29, large = 41 }
local PAD = 12          -- board edge to first card
local BOARD_TOP = -80
local FLIP = 0.18       -- seconds for a full turn (squash to nothing, swap, grow back)
local GLOW = 0.7        -- match glow fade
local MISMATCH = 1.0    -- a mismatched pair stays up this long
local ICON_INSET = 0.12 -- icon inset inside the card face, as a fraction of the card

local TEX = { back = IFE.MEDIA .. "memory_back", face = IFE.MEDIA .. "memory_face", glow = IFE.MEDIA .. "memory_glow" }
local C = { led = "#0f0b08", moves = "#ffd100", timer = "#ffd100", cursor = "#ffd100" }

-- Card faces: game icons across themes. Only those this client ships are used (HasArt);
-- the order here is fixed, so a daily board is the same for everyone on the same client.
local ICONS = {}
for _, name in ipairs({
    -- potions
    "INV_Potion_51", "INV_Potion_54", "INV_Potion_24", "INV_Potion_41", "INV_Potion_93",
    -- weapons
    "INV_Sword_04", "INV_Sword_39", "INV_Axe_09", "INV_Mace_01", "INV_Weapon_Bow_07", "INV_Staff_13",
    "INV_Weapon_ShortBlade_05", "INV_Wand_07", "INV_Shield_06", "INV_Spear_04", "INV_Hammer_16", "INV_Weapon_Rifle_01",
    -- armour
    "INV_Helmet_03", "INV_Chest_Plate06", "INV_Gauntlets_04", "INV_Boots_05", "INV_Shoulder_02", "INV_Belt_13", "INV_Bracer_07",
    -- gems and jewellery
    "INV_Misc_Gem_Ruby_02", "INV_Misc_Gem_Sapphire_02", "INV_Misc_Gem_Emerald_02", "INV_Misc_Gem_Diamond_02",
    "INV_Misc_Gem_Amethyst_02", "INV_Misc_Gem_Topaz_02", "INV_Jewelry_Ring_03", "INV_Jewelry_Necklace_07",
    -- food and drink
    "INV_Misc_Food_15", "INV_Misc_Fish_02", "INV_Mushroom_11", "INV_Drink_05", "INV_Misc_Food_08", "INV_Misc_Food_19",
    -- mounts
    "Ability_Mount_RidingHorse", "Ability_Mount_Raptor", "Ability_Mount_WhiteTiger", "Ability_Mount_Kodo_03",
    "Ability_Mount_Gryphon_01", "Ability_Mount_Wyvern_01", "Ability_Mount_MountainRam", "Ability_Mount_Undeadhorse",
    "Ability_Mount_JungleTiger", "Ability_Mount_Drake_Proto",
    -- class spells
    "Spell_Fire_FireBolt02", "Spell_Frost_FrostBolt02", "Spell_Holy_HolyBolt", "Spell_Nature_Lightning",
    "Spell_Shadow_ShadowBolt", "Ability_Warrior_Charge", "Ability_Rogue_Eviscerate", "Spell_Nature_HealingTouch",
    "Spell_Holy_PowerWordShield", "Spell_Nature_Polymorph", "Spell_Shadow_DeathCoil", "Spell_Arcane_Blink",
    "Spell_Nature_StarFall", "Spell_Frost_FrostNova", "Spell_Holy_SealOfMight", "Spell_Nature_Regeneration",
    -- odds and ends
    "INV_Misc_Bag_08", "INV_Misc_Key_03", "INV_Misc_Coin_01", "INV_Misc_Book_09", "INV_Misc_Head_Dragon_01",
    "INV_Misc_Rune_01", "INV_Misc_Bone_HumanSkull_01", "INV_Misc_Map_01", "INV_Misc_Lantern_01",
    "INV_Misc_Spyglass_03", "INV_Fishingpole_02",
}) do ICONS[#ICONS + 1] = "Interface\\Icons\\" .. name end

local pool
local function Pool()
    if not pool then
        pool = {}
        for _, p in ipairs(ICONS) do if IFE.HasArt(p) then pool[#pool + 1] = p end end
        if #pool < SIZES.large.pairs then pool = ICONS end -- no art lookup worth trusting: use the list
    end
    return pool
end

local function Clock(s)
    s = math.floor(s or 0)
    if s >= 3600 then return string.format("%d:%02d:%02d", math.floor(s / 3600), math.floor(s / 60) % 60, s % 60) end
    return string.format("%d:%02d", math.floor(s / 60), s % 60)
end

local function DayLabel(day)
    local t = day * 86400 + 43200
    return date("%b ", t) .. tonumber(date("%d", t))
end

-- Park-Miller generator: the same seed gives the same board on every client
local function RNG(seed)
    local s = math.floor(seed) % 2147483646 + 1
    return function(n)
        s = (s * 48271) % 2147483647
        return s % n + 1
    end
end

-- icons = the board's distinct icon paths; layout[i] = which of them sits at card i
local function Deal(sizeKey, seed)
    local size = SIZES[sizeKey]
    local rand = RNG(seed)
    local src = Pool()
    local idx = {}
    for i = 1, #src do idx[i] = i end
    local icons = {}
    for k = 1, size.pairs do
        local j = k - 1 + rand(#idx - k + 1)
        idx[k], idx[j] = idx[j], idx[k]
        icons[k] = src[idx[k]]
    end
    local layout = {}
    for k = 1, size.pairs do layout[2 * k - 1] = k; layout[2 * k] = k end
    for i = size.n, 2, -1 do
        local j = rand(i)
        layout[i], layout[j] = layout[j], layout[i]
    end
    return icons, layout
end
IFE.MemoryDeal = Deal

local function DailySeed(sizeKey, day) return day * 7919 + DAILY_SALT[sizeKey] * 104729 end

local function DB()
    local d = IFE.db.memory
    if type(d.games) ~= "table" then d.games = {} end
    if type(d.stats) ~= "table" then d.stats = {} end
    for _, k in ipairs(SIZE_KEYS) do
        if type(d.stats[k]) ~= "table" then d.stats[k] = {} end
        local st = d.stats[k]
        st.played, st.won, st.daily = tonumber(st.played) or 0, tonumber(st.won) or 0, tonumber(st.daily) or 0
        st.best, st.fewest = tonumber(st.best), tonumber(st.fewest)
    end
    if not SIZE_NAME[d.size or ""] then d.size = "small" end
    if d.mode ~= "daily" and d.mode ~= "random" then d.mode = "daily" end
    return d
end
IFE.MemoryDB = DB

local function NewRecord(mode, sizeKey, seed, day)
    local icons, layout = Deal(sizeKey, seed)
    return { mode = mode, size = sizeKey, seed = seed, day = day, icons = icons, layout = layout,
        matched = string.rep("0", SIZES[sizeKey].n), moves = 0, time = 0, started = false, done = false }
end

-- a saved record is well formed for its size: every icon exactly twice, matched pairs whole
local function Valid(rec, sizeKey)
    if type(rec) ~= "table" or rec.size ~= sizeKey or type(rec.seed) ~= "number" then return false end
    local size = SIZES[sizeKey]
    if type(rec.icons) ~= "table" or #rec.icons ~= size.pairs then return false end
    if type(rec.layout) ~= "table" or #rec.layout ~= size.n then return false end
    if type(rec.matched) ~= "string" or #rec.matched ~= size.n or not rec.matched:match("^[01]+$") then return false end
    -- a finished board is a record of a win: keep it even if this client lacks an icon's art
    local checkArt = rec.done ~= true and Pool() ~= ICONS
    for k = 1, size.pairs do
        if type(rec.icons[k]) ~= "string" or (checkArt and not IFE.HasArt(rec.icons[k])) then return false end
    end
    local count, seen = {}, {}
    for i = 1, size.n do
        local k = rec.layout[i]
        if type(k) ~= "number" or k < 1 or k > size.pairs or k % 1 ~= 0 then return false end
        count[k] = (count[k] or 0) + 1
        local m = rec.matched:byte(i) == 49
        if seen[k] ~= nil and seen[k] ~= m then return false end
        seen[k] = m
    end
    for k = 1, size.pairs do if count[k] ~= 2 then return false end end
    rec.moves = tonumber(rec.moves) or 0
    rec.time = tonumber(rec.time) or 0
    return true
end
IFE.MemoryValid = Valid

local M = {}
M.__index = M

---------------------------------------------------------------------------
-- Construction
---------------------------------------------------------------------------
function M:Build()
    local f = self.frame

    -- top bar: size tabs | board title | daily / new game
    self.sizeBtns = {}
    for n, k in ipairs(SIZE_KEYS) do
        local s = SIZES[k]
        local b = IFE.Button(f, 74, 22, SIZE_NAME[k], { size = 12 }, function() self:SetSize_(k) end)
        b:SetPoint("TOPLEFT", (n - 1) * 78, -3)
        IFE.Tooltip(b, SIZE_NAME[k], s.cols .. " x " .. s.rows .. " cards, " .. s.pairs .. " pairs.")
        self.sizeBtns[k] = b
    end
    self.newBtn = IFE.Button(f, 100, 22, "New Game", { size = 12 }, function() self:LoadRandom(DB().size, true) end)
    self.newBtn:SetPoint("TOPRIGHT", -2, -3)
    IFE.Tooltip(self.newBtn, "New Game", "Deal a random board at this size.")
    self.dailyBtn = IFE.Button(f, 100, 22, "Daily Board", { size = 12 }, function() self:LoadDaily(DB().size) end)
    self.dailyBtn:SetPoint("RIGHT", self.newBtn, "LEFT", -4, 0)
    IFE.Tooltip(self.dailyBtn, "Daily Board", "Today's board at this size: the same cards in the same places for everyone. A new one every day.")
    self.title = IFE.Label(f, "GameFontNormalLarge", "heading")
    self.title:SetPoint("TOP", 18, -6)
    local sep = IFE.Divider(f, "BORDER")
    sep:SetPoint("TOPLEFT", 0, -30); sep:SetPoint("TOPRIGHT", 0, -30)

    -- status strip: moves | pairs found | record | timer
    local function led(w, name, hex)
        local box = CreateFrame("Frame", nil, f)
        box:SetSize(w, 34)
        IFE.Edge(box, T.edge, 12)
        local bg = IFE.Rect(box, "BACKGROUND", C.led)
        bg:SetPoint("TOPLEFT", 3, -3); bg:SetPoint("BOTTOMRIGHT", -3, 3)
        box.name = IFE.Label(box, "GameFontNormalSmall", "heading")
        box.name:SetPoint("LEFT", 10, 0)
        box.name:SetText(name)
        box.value = IFE.Text(box, 20, hex, IFE.FONT, "OUTLINE")
        box.value:SetPoint("RIGHT", -10, 0)
        box.value:SetJustifyH("RIGHT")
        return box
    end
    self.movesBox = led(112, "Moves", C.moves)
    self.movesBox:SetPoint("TOPLEFT", 0, -38)
    IFE.Tooltip(self.movesBox, "Moves", "Each pair of cards you turn over counts as one move.")
    self.pairsText = IFE.Label(f, "GameFontHighlight")
    self.pairsText:SetPoint("LEFT", self.movesBox, "RIGHT", 12, 0)
    self.clock = led(112, "Time", C.timer)
    self.clock:SetPoint("TOPRIGHT", 0, -38)
    self.clock.value:SetText("0:00")
    IFE.Tooltip(self.clock, "Time", "Starts with your first card and pauses while the window is hidden.")
    self.record = IFE.Label(f, "GameFontHighlightSmall", "muted")
    self.record:SetPoint("RIGHT", self.clock, "LEFT", -12, 0)
    self.record:SetJustifyH("RIGHT")

    -- board: a Classic panel holding the cards
    local board = CreateFrame("Frame", nil, f)
    board:SetPoint("TOP", 0, BOARD_TOP)
    IFE.Skin(board, "panel")
    self.board = board
    self.cards = {}

    -- keyboard cursor outline (one frame, moved between cards)
    local cur = CreateFrame("Frame", nil, board)
    cur:SetFrameLevel(board:GetFrameLevel() + 10)
    self.cursorBorder = IFE.Border(cur, C.cursor, 2, "OVERLAY")
    cur:Hide()
    self.cursorFrame = cur

    self.info = IFE.Label(f, "GameFontHighlightSmall", "muted")
    self.info:SetPoint("BOTTOM", 0, 2)

    self.toast = IFE.Toast(f)
    self.toast:SetPoint("TOP", board, "TOP", 0, -8)

    self:BuildSummary()

    -- one driver for the timer and every card animation. OnUpdate only runs while the
    -- window is shown, so play time pauses when it's hidden.
    self.active = {} -- cards with a flip or glow running
    self.tickAcc = 0
    local driver = CreateFrame("Frame", nil, f)
    driver:SetScript("OnUpdate", function(_, e) self:Tick(e) end)
    self.driver = driver

    f:SetScript("OnKeyDown", function(_, key) self:OnKey(key) end)
    local ev = CreateFrame("Frame", nil, f)
    ev:RegisterEvent("PLAYER_REGEN_DISABLED")
    ev:RegisterEvent("PLAYER_REGEN_ENABLED")
    ev:SetScript("OnEvent", function(_, event)
        IFE.NoteCombatEvent(event)
        self:UpdateKeyboardCapture()
    end)
end

-- Cards are pooled: created the first time a board needs that many (36 at most), reused after.
function M:Card(i)
    local card = self.cards[i]
    if card then return card end
    card = CreateFrame("Button", nil, self.board)
    card:RegisterForClicks("LeftButtonUp")
    -- body squashes horizontally during a flip; the button keeps its full hit area
    local body = CreateFrame("Frame", nil, card)
    body:SetPoint("CENTER")
    card.body = body
    -- textures are created on the card (in the button's layers) and anchored to the body
    card.back = card:CreateTexture(nil, "ARTWORK", nil, 0)
    card.back:SetTexture(TEX.back)
    card.back:SetAllPoints(body)
    card.face = card:CreateTexture(nil, "ARTWORK", nil, 0)
    card.face:SetTexture(TEX.face)
    card.face:SetAllPoints(body)
    card.icon = card:CreateTexture(nil, "ARTWORK", nil, 1)
    card.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93) -- trim the icon's own border
    card.glow = card:CreateTexture(nil, "OVERLAY")
    card.glow:SetTexture(TEX.glow)
    card.glow:SetBlendMode("ADD")
    card.glow:SetPoint("CENTER")
    card.glow:Hide()
    local hl = card:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints(body)
    hl:SetColorTexture(1, 1, 1, 0.10)
    card.hl = hl
    card.idx = i
    card:SetScript("OnClick", function(b) self:Click(b.idx, true) end)
    self.cards[i] = card
    return card
end

function M:Layout(sizeKey)
    if self.layoutSize == sizeKey then return end
    self.layoutSize = sizeKey
    local size = SIZES[sizeKey]
    local cs, p = size.card, size.card + size.gap
    self.board:SetSize(size.cols * p - size.gap + PAD * 2, size.rows * p - size.gap + PAD * 2)
    for i = 1, size.n do
        local card = self:Card(i)
        local r, c = math.floor((i - 1) / size.cols), (i - 1) % size.cols
        card:SetSize(cs, cs)
        card:ClearAllPoints()
        card:SetPoint("TOPLEFT", PAD + c * p, -(PAD + r * p))
        card.cs = cs
        card.glow:SetSize(cs * 1.32, cs * 1.32)
        self:SetSquash(card, 1)
        card:Show()
    end
    for i = size.n + 1, #self.cards do self.cards[i]:Hide() end
end

-- horizontal scale of a card's body (1 = flat on the table, 0 = edge-on)
function M:SetSquash(card, s)
    local cs = card.cs
    card.body:SetSize(math.max(cs * s, 0.5), cs)
    local ins = cs * ICON_INSET
    card.icon:ClearAllPoints()
    card.icon:SetPoint("TOPLEFT", card.body, "TOPLEFT", ins * s, -ins)
    card.icon:SetPoint("BOTTOMRIGHT", card.body, "BOTTOMRIGHT", -ins * s, ins)
end

function M:BuildSummary()
    local p = CreateFrame("Frame", nil, self.frame)
    p:SetSize(340, 280)
    p:SetPoint("TOP", self.frame, "TOP", 0, -130)
    p:SetFrameLevel(self.frame:GetFrameLevel() + 30)
    p:EnableMouse(true)
    IFE.Skin(p, "window")
    local close = IFE.CloseButton(p, function() p:Hide() end)
    close:SetPoint("TOPRIGHT", -4, -4)
    p.title = IFE.Label(p, "GameFontNormalHuge", "heading")
    p.title:SetPoint("TOP", 0, -24)
    p.sub = IFE.Label(p, "GameFontHighlight", "muted")
    p.sub:SetPoint("TOP", p.title, "BOTTOM", 0, -6)
    local rule = IFE.Divider(p)
    rule:SetPoint("TOPLEFT", 30, -78); rule:SetPoint("TOPRIGHT", -30, -78)
    p.rows = {}
    for n, name in ipairs({ "Time", "Moves", "Best time", "Fewest moves", "Games won" }) do
        local y = -90 - (n - 1) * 22
        local l = IFE.Label(p, "GameFontNormal", "heading")
        l:SetPoint("TOPLEFT", 60, y)
        l:SetText(name)
        local v = IFE.Label(p, "GameFontHighlight")
        v:SetPoint("TOPRIGHT", -60, y)
        p.rows[n] = v
    end
    p.note = IFE.Label(p, "GameFontNormalSmall", "muted")
    p.note:SetPoint("TOP", 0, -206)
    p.new = IFE.Button(p, 130, 26, "New Game", { size = 13 }, function()
        p:Hide(); self:LoadRandom(DB().size, true)
    end)
    p.new:SetPoint("BOTTOMLEFT", 30, 20)
    p.ok = IFE.Button(p, 130, 26, "Close", { size = 13 }, function() p:Hide() end)
    p.ok:SetPoint("BOTTOMRIGHT", -30, 20)
    p:Hide()
    self.summary = p
end

---------------------------------------------------------------------------
-- Keyboard: arrows move a cursor, Space/Enter turn the card under it. Everything else
-- (Escape, chat, movement) still reaches the client. Off in combat.
---------------------------------------------------------------------------
function M:UpdateKeyboardCapture()
    local want = self.frame:IsVisible() and not IFE.InCombat()
    pcall(self.frame.EnableKeyboard, self.frame, want and true or false)
    if want then pcall(self.frame.SetPropagateKeyboardInput, self.frame, true) end
end

local MOVES = { UP = { -1, 0 }, DOWN = { 1, 0 }, LEFT = { 0, -1 }, RIGHT = { 0, 1 } }

function M:OnKey(key)
    local action
    local g = self.g
    if g and not g.done and not self.summary:IsShown() and not IsAltKeyDown() and not IsControlKeyDown() then
        if MOVES[key] then
            action = function() self:MoveCursor(MOVES[key][1], MOVES[key][2]) end
        elseif self.cursor and (key == "SPACE" or key == "ENTER") then
            action = function() self:Click(self.cursor) end
        end
    end
    if IFE.InCombat() then action = nil end -- combat: keys belong to the player, not the game
    if not InCombatLockdown() then pcall(self.frame.SetPropagateKeyboardInput, self.frame, action == nil) end
    if action then action() end
end

function M:MoveCursor(dr, dc)
    local size = self.size
    if not self.cursor then
        self.cursor = 1
    else
        local r = (math.floor((self.cursor - 1) / size.cols) + dr) % size.rows
        local c = ((self.cursor - 1) % size.cols + dc) % size.cols
        self.cursor = r * size.cols + c + 1
    end
    self:PlaceCursor()
end

function M:PlaceCursor()
    local cur = self.cursorFrame
    if self.cursor and self.g and not self.g.done then
        cur:ClearAllPoints()
        cur:SetPoint("TOPLEFT", self.cards[self.cursor], "TOPLEFT", -3, 3)
        cur:SetPoint("BOTTOMRIGHT", self.cards[self.cursor], "BOTTOMRIGHT", 3, -3)
        cur:Show()
    else
        cur:Hide()
    end
end

---------------------------------------------------------------------------
-- Game state
---------------------------------------------------------------------------
function M:Load(rec)
    self.g = rec
    self.size = SIZES[rec.size]
    self.n = self.size.n
    self.matched = {}
    for i = 1, self.n do self.matched[i] = rec.matched:byte(i) == 49 end
    self.up = {}               -- face-up cards not yet matched (0, 1 or 2)
    self.wait = (self.wait or 0) + 1 -- cancels a pending flip-back
    self.cursor = nil
    self.summary:Hide()
    self.toast:Hide()
    self:Layout(rec.size)
    for i = 1, self.n do
        local card = self.cards[i]
        card.want = self.matched[i]
        self:Snap(card)
    end
    self:Refresh()
end

function M:Save()
    local m = {}
    for i = 1, self.n do m[i] = self.matched[i] and 1 or 0 end
    self.g.matched = table.concat(m)
end

function M:LoadDaily(sizeKey)
    local d = DB()
    local day = IFE.DayNumber()
    local key = "daily_" .. sizeKey
    local rec = d.games[key]
    if not Valid(rec, sizeKey) or rec.mode ~= "daily" or rec.day ~= day or rec.seed ~= DailySeed(sizeKey, day) then
        rec = NewRecord("daily", sizeKey, DailySeed(sizeKey, day), day)
        d.games[key] = rec
    end
    d.mode, d.size = "daily", sizeKey
    self:Load(rec)
end

function M:LoadRandom(sizeKey, fresh)
    local d = DB()
    local key = "random_" .. sizeKey
    local rec = d.games[key]
    if fresh or not Valid(rec, sizeKey) or rec.mode ~= "random" or rec.done then
        rec = NewRecord("random", sizeKey, math.random(1, 2147483000))
        d.games[key] = rec
    end
    d.mode, d.size = "random", sizeKey
    self:Load(rec)
end

-- (SetSize is a frame method name, so the size tab handler gets its own)
function M:SetSize_(sizeKey)
    if DB().mode == "random" then self:LoadRandom(sizeKey) else self:LoadDaily(sizeKey) end
end

function M:PairsFound()
    local k = 0
    for i = 1, self.n do if self.matched[i] then k = k + 1 end end
    return k / 2
end

-- Turn the mismatched (or lone) face-up cards back down.
function M:FlipBack()
    for _, i in ipairs(self.up) do self:Turn(i, false) end
    self.up = {}
    self.wait = self.wait + 1
end

function M:Click(i, fromMouse)
    local g = self.g
    if not g or not i or i < 1 or i > self.n then return end
    if g.done then
        if fromMouse then self:ShowSummary() end -- clicking a finished board brings the result back
        return
    end
    if fromMouse and self.cursor then self.cursor = nil; self:PlaceCursor() end
    if #self.up == 2 then self:FlipBack() end -- clicking during the pause turns the pair straight back
    if self.matched[i] or self.up[1] == i then self:Refresh() return end
    if not g.started then
        g.started = true
        local st = DB().stats[g.size]
        st.played = st.played + 1
    end
    self.up[#self.up + 1] = i
    self:Turn(i, true)
    if #self.up == 2 then
        local a, b = self.up[1], self.up[2]
        g.moves = g.moves + 1
        if g.layout[a] == g.layout[b] then
            self.matched[a], self.matched[b] = true, true
            self.up = {}
            self:Glow(a); self:Glow(b)
            self:Save()
            if PlaySound and SOUNDKIT and SOUNDKIT.LOOT_WINDOW_COIN_SOUND then pcall(PlaySound, SOUNDKIT.LOOT_WINDOW_COIN_SOUND, "SFX") end
            if self:PairsFound() == self.size.pairs then self:Win() return end
        else
            self.wait = self.wait + 1
            local token = self.wait
            C_Timer.After(MISMATCH, function()
                if self.wait == token and #self.up == 2 then self:FlipBack(); self:Refresh() end
            end)
        end
    end
    self:Refresh()
end

function M:Win()
    local g = self.g
    g.done, g.won = true, true
    g.time = math.floor(g.time)
    self.cursor = nil
    local st = DB().stats[g.size]
    st.won = st.won + 1
    if g.mode == "daily" then
        -- one daily per size per day, even if today's record was replaced and won again
        local day = tonumber(g.day) or IFE.DayNumber()
        if tonumber(st.lastDailyDay) ~= day then
            st.daily = st.daily + 1
            st.lastDailyDay = day
        end
    end
    g.newBest = not st.best or g.time < st.best
    if g.newBest then st.best = g.time end
    g.newFewest = not st.fewest or g.moves < st.fewest
    if g.newFewest then st.fewest = g.moves end
    if PlaySound and SOUNDKIT and SOUNDKIT.IG_QUEST_LIST_COMPLETE then pcall(PlaySound, SOUNDKIT.IG_QUEST_LIST_COMPLETE, "SFX") end
    self.toast:Show_((g.newBest or g.newFewest) and "All pairs found! A new record" or "All pairs found!", 2.5)
    self:Refresh()
    self:ShowSummary()
end

function M:ShowSummary()
    local g, p = self.g, self.summary
    local st = DB().stats[g.size]
    p.title:SetText("All Pairs Found!")
    p.sub:SetText(self:TitleText())
    p.rows[1]:SetText(Clock(g.time))
    p.rows[2]:SetText(tostring(g.moves) .. "  (perfect: " .. self.size.pairs .. ")")
    p.rows[3]:SetText(st.best and Clock(st.best) or "-")
    p.rows[4]:SetText(st.fewest and tostring(st.fewest) or "-")
    p.rows[5]:SetText(st.won .. " of " .. st.played)
    local name = SIZE_NAME[g.size]
    if g.newBest and g.newFewest then p.note:SetText("New best time and fewest moves for " .. name .. "!")
    elseif g.newBest then p.note:SetText("New best time for " .. name .. "!")
    elseif g.newFewest then p.note:SetText("Fewest moves yet for " .. name .. "!")
    else p.note:SetText(name .. " boards cleared: " .. st.won) end
    p:Show()
end

---------------------------------------------------------------------------
-- Animation: a flip squashes the card to nothing, swaps back/face, then grows it back.
---------------------------------------------------------------------------
function M:Paint(card)
    local i = card.idx
    if card.showing then
        card.back:Hide()
        card.face:Show()
        card.icon:SetTexture(self.g.icons[self.g.layout[i]])
        card.icon:Show()
        -- matched cards get a warmer frame so they read as "done"
        if self.matched[i] then card.face:SetVertexColor(1, .86, .5) else card.face:SetVertexColor(1, 1, 1) end
    else
        card.back:Show()
        card.face:Hide()
        card.icon:Hide()
    end
end

-- finish any animation at once (new board, window reopened)
function M:Snap(card)
    card.flipT, card.swapped, card.glowT = nil, nil, nil
    card.showing = card.want and true or false
    card.glow:Hide()
    self.active[card] = nil
    self:SetSquash(card, 1)
    self:Paint(card)
end

function M:Turn(i, faceUp)
    local card = self.cards[i]
    card.want = faceUp and true or false
    if card.flipT then return end -- a flip in progress picks up the new target
    if card.showing ~= card.want then
        card.flipT, card.swapped = 0, false
        self.active[card] = true
    else
        self:Paint(card)
    end
end

function M:Glow(i)
    local card = self.cards[i]
    card.glowT = 0
    card.glow:SetAlpha(1)
    card.glow:Show()
    if card.showing then self:Paint(card) end -- the first card of the pair is already up: warm its frame
    self.active[card] = true
end

function M:Animate(e)
    for card in pairs(self.active) do
        if card.flipT then
            card.flipT = card.flipT + e
            local p = card.flipT / FLIP
            if p >= 0.5 and not card.swapped then
                card.swapped = true
                card.showing = card.want
                self:Paint(card)
            end
            if p >= 1 then
                card.flipT, card.swapped = nil, nil
                self:SetSquash(card, 1)
                if card.showing ~= card.want then card.flipT, card.swapped = 0, false end -- target changed late
            else
                self:SetSquash(card, math.abs(math.cos(p * math.pi)))
            end
        end
        if card.glowT then
            card.glowT = card.glowT + e
            if card.glowT >= GLOW then
                card.glowT = nil
                card.glow:Hide()
            else
                card.glow:SetAlpha(1 - card.glowT / GLOW)
            end
        end
        if not card.flipT and not card.glowT then self.active[card] = nil end
    end
end

function M:Tick(e)
    if next(self.active) then self:Animate(e) end
    local g = self.g
    if not g or g.done or not g.started or not self.frame:IsVisible() then return end
    if e > 1 then e = 1 end -- a long hitch (loading screen) isn't play time
    g.time = g.time + e
    self.tickAcc = self.tickAcc + e
    if self.tickAcc >= 0.2 then
        self.tickAcc = 0
        self.clock.value:SetText(Clock(g.time))
    end
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------
function M:TitleText()
    local g = self.g
    if g.mode == "daily" then return "Daily " .. SIZE_NAME[g.size] .. "  -  " .. DayLabel(g.day) end
    return "Random " .. SIZE_NAME[g.size]
end

function M:Refresh()
    local g = self.g
    if not g then return end
    self:PlaceCursor()
    for _, k in ipairs(SIZE_KEYS) do
        local b = self.sizeBtns[k]
        if k == g.size then b:LockHighlight(); b:SetStyleColors(nil, "#ffffff")
        else b:UnlockHighlight(); b.fg = T.heading; b.text:SetTextColor(T.heading[1], T.heading[2], T.heading[3]) end
    end
    self.title:SetText(self:TitleText())
    self.movesBox.value:SetText(tostring(g.moves))
    self.pairsText:SetText(string.format("Pairs  %d / %d", self:PairsFound(), self.size.pairs))
    self.clock.value:SetText(Clock(g.time))
    local st = DB().stats[g.size]
    self.record:SetText(string.format("Best %s  /  %s moves     Won %d",
        st.best and Clock(st.best) or "-", st.fewest and tostring(st.fewest) or "-", st.won))
    if g.done then
        self.info:SetText("Cleared in " .. Clock(g.time) .. " and " .. g.moves .. " moves.  New Game deals a fresh board.")
    elseif not g.started then
        self.info:SetText("Click a card, then another.  Find every pair in as few moves as you can.  Arrow keys + Space work too.")
    else
        self.info:SetText("Matching pairs stay face up.  A miss turns back after a moment, or straight away when you click on.")
    end
end

function M:OnShow()
    local d = DB()
    local g = self.g
    if not g then
        if d.mode == "random" then self:LoadRandom(d.size) else self:LoadDaily(d.size) end
    elseif g.mode == "daily" and g.day ~= IFE.DayNumber() and (g.done or not g.started) then
        self:LoadDaily(g.size) -- a new day: move on to today's board
    else
        for i = 1, self.n do self:Snap(self.cards[i]) end -- animations don't run while hidden
        self:Refresh()
    end
    self:UpdateKeyboardCapture()
end

function M:OnHide()
    pcall(self.frame.EnableKeyboard, self.frame, false)
end

---------------------------------------------------------------------------
IFE:RegisterGame({
    key = "memory",
    title = "Memory Match",
    accent = "#5b8fd8",
    description = "Turn over cards two at a time and find every matching pair of icons. Daily boards in three sizes, plus endless random ones.",
    create = function(f)
        local self = setmetatable({ frame = f }, M)
        self:Build()
        f:HookScript("OnHide", function() self:OnHide() end)
        return self
    end,
    status = function()
        local d = DB()
        local today = IFE.DayNumber()
        local cleared, going = {}, nil
        for _, k in ipairs(SIZE_KEYS) do
            local r = d.games["daily_" .. k]
            if type(r) == "table" and r.day == today then
                if r.won then cleared[#cleared + 1] = k
                elseif r.started and not r.done and not going then going = r end
            end
        end
        if #cleared == 3 then return "All three daily boards cleared today" end
        if going then
            local mv = tonumber(going.moves) or 0
            return "Daily " .. SIZE_NAME[going.size] .. " in progress, " .. mv .. (mv == 1 and " move" or " moves")
        end
        if #cleared > 0 then
            local r = d.games["daily_" .. cleared[#cleared]]
            return "Daily " .. SIZE_NAME[r.size] .. ": " .. r.moves .. " moves, " .. Clock(r.time) .. " (" .. #cleared .. "/3 cleared)"
        end
        return "Today's Small, Medium and Large boards await"
    end,
    drawIcon = function(icon)
        -- a 2x2 corner of the table: two cards face down, a matched pair face up
        local layout = { "back", "face", "face", "back" }
        local gem = "Interface\\Icons\\INV_Misc_Gem_Ruby_02"
        for k = 0, 3 do
            local x, y = 2 + (k % 2) * 41, -2 - math.floor(k / 2) * 41
            local t = icon:CreateTexture(nil, "ARTWORK", nil, 0)
            t:SetSize(39, 39); t:SetPoint("TOPLEFT", x, y)
            t:SetTexture(layout[k + 1] == "back" and TEX.back or TEX.face)
            if layout[k + 1] == "face" then
                t:SetVertexColor(1, .86, .5)
                local ic = icon:CreateTexture(nil, "ARTWORK", nil, 1)
                ic:SetPoint("TOPLEFT", x + 5, y - 5); ic:SetSize(29, 29)
                ic:SetTexture(IFE.HasArt(gem) and gem or TEX.glow)
                ic:SetTexCoord(0.07, 0.93, 0.07, 0.93)
            end
        end
    end,
})
