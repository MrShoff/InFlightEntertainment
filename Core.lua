-- In-Flight Entertainment: core window, menu, auto-show-in-flight toggle, shared UI helpers.
local addonName, IFE = ...
_G.InFlightEntertainment = IFE

IFE.MEDIA = "Interface\\AddOns\\" .. addonName .. "\\Media\\"
IFE.FONT = "Fonts\\FRIZQT__.TTF"
IFE.FONT_PLAIN = "Fonts\\ARIALN.TTF"

IFE.WIDTH, IFE.HEIGHT = 700, 610
IFE.HEADER = 40

local DEFAULTS = {
    autoShow = true,
    autoHide = true,
    chess = { rating = 1000, played = 0, solved = 0, streak = 0, bestStreak = 0, seen = {} },
    wordle = { hardMode = false, stats = { played = 0, wins = 0, streak = 0, maxStreak = 0, dist = { 0, 0, 0, 0, 0, 0 } } },
    connections = { progress = {}, stats = { played = 0, wins = 0, perfect = 0, streak = 0, maxStreak = 0 } },
    sudoku = {},     -- owned by Sudoku.lua
    crossword = {},  -- owned by Crossword.lua
    glide = {},      -- owned by Glide.lua
    flights = {}, -- only the in-progress flight (for /reload), see Flight.lua
}

local function ApplyDefaults(dst, src)
    for k, v in pairs(src) do
        if type(v) == "table" then
            if type(dst[k]) ~= "table" then dst[k] = {} end
            ApplyDefaults(dst[k], v)
        elseif dst[k] == nil then
            dst[k] = v
        end
    end
end

---------------------------------------------------------------------------
-- Small UI helpers shared by the games
---------------------------------------------------------------------------
function IFE.Hex(hex)
    hex = hex:gsub("#", "")
    return tonumber(hex:sub(1, 2), 16) / 255, tonumber(hex:sub(3, 4), 16) / 255, tonumber(hex:sub(5, 6), 16) / 255
end

function IFE.Rect(parent, layer, hex, alpha, sublevel)
    local t = parent:CreateTexture(nil, layer or "BACKGROUND", nil, sublevel or 0)
    local r, g, b = IFE.Hex(hex or "#000000")
    t:SetColorTexture(r, g, b, alpha or 1)
    return t
end

function IFE.SetColor(tex, hex, alpha)
    local r, g, b = IFE.Hex(hex)
    tex:SetColorTexture(r, g, b, alpha or 1)
end

function IFE.Text(parent, size, hex, font, flags, layer)
    local fs = parent:CreateFontString(nil, layer or "OVERLAY")
    fs:SetFont(font or IFE.FONT, size or 12, flags or "")
    if hex then fs:SetTextColor(IFE.Hex(hex)) end
    fs:SetWordWrap(true)
    return fs
end

-- 1px border made from four textures; returns a table with :SetColor(hex, a)
function IFE.Border(frame, hex, size, layer)
    size = size or 1
    local edges = {}
    for i = 1, 4 do edges[i] = IFE.Rect(frame, layer or "BORDER", hex) end
    edges[1]:SetPoint("TOPLEFT"); edges[1]:SetPoint("TOPRIGHT"); edges[1]:SetHeight(size)
    edges[2]:SetPoint("BOTTOMLEFT"); edges[2]:SetPoint("BOTTOMRIGHT"); edges[2]:SetHeight(size)
    edges[3]:SetPoint("TOPLEFT"); edges[3]:SetPoint("BOTTOMLEFT"); edges[3]:SetWidth(size)
    edges[4]:SetPoint("TOPRIGHT"); edges[4]:SetPoint("BOTTOMRIGHT"); edges[4]:SetWidth(size)
    local border = { edges = edges }
    function border:SetColor(h, a) for _, e in ipairs(self.edges) do IFE.SetColor(e, h, a) end end
    function border:SetShown(s) for _, e in ipairs(self.edges) do e:SetShown(s) end end
    return border
end

---------------------------------------------------------------------------
-- WoW Classic look: Blizzard dialog/tooltip art, red panel buttons, checkboxes and
-- the game's own fonts. Every piece of Blizzard art is checked with HasArt() and
-- falls back to plain tinted textures if a client doesn't ship it.
---------------------------------------------------------------------------
IFE.THEME = {
    window = { .245, .228, .207 }, sidebar = { .268, .237, .199 }, panel = { .184, .174, .166 },
    button = { .34, .29, .24 }, edge = { .82, .66, .43 }, heading = { 1, .82, 0 },
    selected = { .52, .32, .08 }, muted = { .92, .86, .72 }, row = { .45, .36, .22, .3 },
    header = { .19, .125, .075 }, white = { 1, 1, 1 }, disabled = { .5, .5, .5 },
}
local T = IFE.THEME
local WHITE = "Interface\\Buttons\\WHITE8X8"
local ART = {
    dialogBg = "Interface\\DialogFrame\\UI-DialogBox-Background",
    dialogEdge = "Interface\\DialogFrame\\UI-DialogBox-Border",
    tipBg = "Interface\\Tooltips\\UI-Tooltip-Background",
    tipEdge = "Interface\\Tooltips\\UI-Tooltip-Border",
    btnUp = "Interface\\Buttons\\UI-Panel-Button-Up",
    btnDown = "Interface\\Buttons\\UI-Panel-Button-Down",
    btnDisabled = "Interface\\Buttons\\UI-Panel-Button-Disabled",
    btnHighlight = "Interface\\Buttons\\UI-Panel-Button-Highlight",
    checkUp = "Interface\\Buttons\\UI-CheckBox-Up",
    checkDown = "Interface\\Buttons\\UI-CheckBox-Down",
    checkHighlight = "Interface\\Buttons\\UI-CheckBox-Highlight",
    check = "Interface\\Buttons\\UI-CheckBox-Check",
    closeUp = "Interface\\Buttons\\UI-Panel-MinimizeButton-Up",
    closeDown = "Interface\\Buttons\\UI-Panel-MinimizeButton-Down",
    closeHighlight = "Interface\\Buttons\\UI-Panel-MinimizeButton-Highlight",
    rowHighlight = "Interface\\QuestFrame\\UI-QuestTitleHighlight",
    statusBar = "Interface\\TargetingFrame\\UI-StatusBar",
}
IFE.ART = ART

-- Does this client ship the file? (no lookup API -> assume yes)
local artCache = {}
IFE.artCache = artCache
function IFE.HasArt(path)
    if artCache[path] == nil then
        local ok = true
        if GetFileIDFromPath then ok = GetFileIDFromPath(path) ~= nil end
        artCache[path] = ok
    end
    return artCache[path]
end

local function RGB(c) if type(c) == "string" then return IFE.Hex(c) end return c[1], c[2], c[3] end
IFE.RGB = RGB

-- Give any frame the backdrop API (Midnight frames need BackdropTemplateMixin).
function IFE.Backdropify(f)
    if f.SetBackdrop then return true end
    if BackdropTemplateMixin and Mixin then
        Mixin(f, BackdropTemplateMixin)
        f:HookScript("OnSizeChanged", f.OnBackdropSizeChanged)
        return true
    end
    return false
end

-- Warm, softly vignetted surface (texture shared with AHSteals), tinted to a palette color.
function IFE.Surface(tex, rgb, alpha)
    local r, g, b = RGB(rgb)
    -- addon files have no game file ID, so this is loaded directly (no HasArt check)
    tex:SetTexture(IFE.MEDIA .. "ClassicSurface")
    tex:SetVertexColor(r, g, b, alpha or 1)
    return tex
end

-- Paint a frame as a Classic panel: a warm solid surface under Blizzard's dialog (or
-- tooltip) background, framed by the gold-tan border. role = window | panel | sidebar | button.
function IFE.Skin(f, role, opts)
    opts = opts or {}
    local base = T[role or "panel"] or T.panel
    local inset = opts.inset or 4
    local surface = f:CreateTexture(nil, "BACKGROUND", nil, -8)
    surface:SetPoint("TOPLEFT", inset, -inset); surface:SetPoint("BOTTOMRIGHT", -inset, inset)
    IFE.Surface(surface, base, opts.alpha)
    f.surface = surface
    local tip = opts.tooltip
    local bg, edge = tip and ART.tipBg or ART.dialogBg, tip and ART.tipEdge or ART.dialogEdge
    if IFE.HasArt(edge) and IFE.Backdropify(f) then
        local size = opts.edgeSize or (tip and 16 or 20)
        local ins = math.floor(size / 4)
        f:SetBackdrop({ bgFile = IFE.HasArt(bg) and bg or WHITE, edgeFile = edge, edgeSize = size,
            tile = true, tileSize = tip and 16 or 32, insets = { left = ins, right = ins, top = ins, bottom = ins } })
        f:SetBackdropColor(1, .95, .86, opts.bgAlpha or .12)
        f:SetBackdropBorderColor(RGB(opts.edge or T.edge))
    else
        f.fallbackBorder = IFE.Border(f, "#d1a86e", 1)
    end
    return f
end

-- Classic tooltip-style edge around a tile or slot. Same API as IFE.Border
-- (:SetColor(hex or {r,g,b}, a), :SetShown(bool)).
function IFE.Edge(f, color, size)
    if IFE.HasArt(ART.tipEdge) and IFE.Backdropify(f) then
        f:SetBackdrop({ edgeFile = ART.tipEdge, edgeSize = size or 12 })
        local e = { frame = f, color = color or T.edge }
        function e:SetColor(c, a)
            self.color, self.alpha = c, a
            local r, g, b = RGB(c)
            self.frame:SetBackdropBorderColor(r, g, b, a or 1)
        end
        function e:SetShown(s)
            if s then local r, g, b = RGB(self.color); self.frame:SetBackdropBorderColor(r, g, b, self.alpha or 1)
            else self.frame:SetBackdropBorderColor(0, 0, 0, 0) end
        end
        e:SetColor(e.color)
        return e
    end
    local b = IFE.Border(f, "#d1a86e", 1)
    function b:SetColor(c, a)
        local r, g, bl = RGB(c)
        for _, x in ipairs(self.edges) do x:SetColorTexture(r, g, bl, a or 1) end
    end
    b:SetColor(color or T.edge)
    return b
end

-- FontString from a Blizzard font object (GameFontNormal = gold, GameFontHighlight = white).
-- color: optional theme role name ("heading", "muted"...), hex string or {r,g,b}.
function IFE.Label(parent, fontObject, color, layer)
    fontObject = fontObject or "GameFontNormal"
    if not _G[fontObject] and _G.GameFontNormal then fontObject = "GameFontNormal" end -- unknown font object
    local fs = parent:CreateFontString(nil, layer or "OVERLAY", fontObject)
    if color then fs:SetTextColor(RGB(T[color] or color)) end
    fs:SetWordWrap(true)
    return fs
end

-- Thin gold divider line, like the rules in Blizzard's own panels.
function IFE.Divider(parent, layer)
    local t = parent:CreateTexture(nil, layer or "ARTWORK")
    t:SetColorTexture(T.heading[1], T.heading[2], T.heading[3], .42)
    t:SetHeight(1)
    return t
end

-- Blizzard status-bar texture tinted with a colour (bar charts).
function IFE.Bar(parent, hex, layer)
    local t = parent:CreateTexture(nil, layer or "ARTWORK")
    if IFE.HasArt(ART.statusBar) then
        t:SetTexture(ART.statusBar)
        t.tinted = true
    end
    IFE.TintBar(t, hex)
    return t
end
function IFE.TintBar(t, hex)
    if t.tinted then local r, g, b = IFE.Hex(hex); t:SetVertexColor(r, g, b, 1) else IFE.SetColor(t, hex) end
end

local function FontFor(size)
    if size >= 15 then return "GameFontNormalLarge" end
    if size >= 13 then return "GameFontNormal" end
    return "GameFontNormalSmall"
end

-- Three-slice Blizzard red panel button art (the UIPanelButtonTemplate look).
local function PanelArt(b, h)
    local cap = math.floor(12 * h / 22 + 0.5)
    local l, m, r = b:CreateTexture(nil, "BACKGROUND"), b:CreateTexture(nil, "BACKGROUND"), b:CreateTexture(nil, "BACKGROUND")
    l:SetPoint("TOPLEFT"); l:SetPoint("BOTTOMLEFT"); l:SetWidth(cap)
    r:SetPoint("TOPRIGHT"); r:SetPoint("BOTTOMRIGHT"); r:SetWidth(cap)
    m:SetPoint("TOPLEFT", l, "TOPRIGHT"); m:SetPoint("BOTTOMRIGHT", r, "BOTTOMLEFT")
    b.art = { l, m, r }
    function b:SetArt(path)
        for _, t in ipairs(self.art) do t:SetTexture(path) end
        l:SetTexCoord(0, 0.09375, 0, 0.6875); m:SetTexCoord(0.09375, 0.53125, 0, 0.6875); r:SetTexCoord(0.53125, 0.625, 0, 0.6875)
    end
    b:SetArt(ART.btnUp)
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetTexture(ART.btnHighlight)
    hl:SetTexCoord(0, 0.625, 0, 0.6875)
    hl:SetBlendMode("ADD")
    b.hl = hl
end

-- Button. Default: Blizzard red panel button with gold GameFont text (white on hover).
-- style.kind = "key": a coloured key (b.bg keeps its game colour) inside a Classic edge.
-- style = { kind, size, bg, fg, font }
function IFE.Button(parent, w, h, label, style, onClick)
    style = style or {}
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(w, h)
    b.style = style
    local size = style.size or 13
    local panel = style.kind ~= "key" and IFE.HasArt(ART.btnUp)
    b.panel = panel
    if panel then
        PanelArt(b, h)
        b.text = IFE.Label(b, FontFor(size))
        b.fg = T.heading
    else
        b.bg = IFE.Rect(b, "BACKGROUND", style.bg or "#5a4a3a")
        b.bg:SetPoint("TOPLEFT", 3, -3); b.bg:SetPoint("BOTTOMRIGHT", -3, 3)
        b.border = IFE.Edge(b, T.edge, 12)
        b.hl = IFE.Rect(b, "HIGHLIGHT", "#ffffff", 0.14)
        b.hl:SetAllPoints(b.bg)
        b.text = IFE.Text(b, size, nil, style.font or IFE.FONT, "OUTLINE")
        b.fg = { IFE.Hex(style.fg or "#ffffff") }
    end
    local dy = panel and 1 or 0
    b.text:SetPoint("CENTER", 0, dy)
    b.text:SetWordWrap(false)
    b.text:SetText(label or "")
    b.text:SetTextColor(RGB(b.fg))
    b:SetScript("OnClick", function(self, ...) if onClick then onClick(self, ...) end end)
    b:SetScript("OnMouseDown", function(self)
        if not self:IsEnabled() then return end
        if self.SetArt then self:SetArt(ART.btnDown) end
        self.text:SetPoint("CENTER", 1, dy - 2)
    end)
    b:SetScript("OnMouseUp", function(self)
        if self.SetArt then self:SetArt(self:IsEnabled() and ART.btnUp or ART.btnDisabled) end
        self.text:SetPoint("CENTER", 0, dy)
    end)
    b:SetScript("OnEnter", function(self) if self:IsEnabled() and self.panel then self.text:SetTextColor(1, 1, 1) end end)
    b:SetScript("OnLeave", function(self) if self:IsEnabled() then self.text:SetTextColor(RGB(self.fg)) end end)
    function b:SetLabel(t) self.text:SetText(t) end
    function b:SetStyleColors(bgHex, fgHex)
        if bgHex and self.bg then IFE.SetColor(self.bg, bgHex) end
        if fgHex then self.fg = { IFE.Hex(fgHex) }; self.text:SetTextColor(RGB(self.fg)) end
    end
    hooksecurefunc(b, "SetEnabled", function(self, enabled)
        if self.SetArt then self:SetArt(enabled and ART.btnUp or ART.btnDisabled) end
        self.text:SetTextColor(RGB(enabled and self.fg or T.disabled))
        if self.bg then self.bg:SetAlpha(enabled and 1 or 0.5) end
    end)
    return b
end

-- Blizzard checkbox with a label. On = gold check + gold label; off = empty box + grey label.
-- get() returns the current state; onClick(box) flips it, then the box re-reads get().
function IFE.Check(parent, label, get, onClick, labelOnLeft)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(26, 26)
    b.box = b:CreateTexture(nil, "ARTWORK")
    b.box:SetAllPoints()
    b.mark = b:CreateTexture(nil, "OVERLAY")
    b.mark:SetAllPoints()
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    local art = IFE.HasArt(ART.checkUp) and IFE.HasArt(ART.check)
    if art then
        b.box:SetTexture(ART.checkUp)
        b.mark:SetTexture(ART.check)
        hl:SetTexture(ART.checkHighlight); hl:SetBlendMode("ADD")
    else
        b.box:SetColorTexture(0, 0, 0, .6); IFE.Border(b, "#d1a86e", 1)
        b.mark:SetTexture(IFE.MEDIA .. "circle"); b.mark:SetVertexColor(RGB(T.heading))
        b.mark:ClearAllPoints(); b.mark:SetPoint("TOPLEFT", 7, -7); b.mark:SetPoint("BOTTOMRIGHT", -7, 7)
        hl:SetColorTexture(1, 1, 1, .12)
    end
    b.text = IFE.Label(b, "GameFontNormalSmall")
    if labelOnLeft then b.text:SetPoint("RIGHT", b, "LEFT", 0, 1) else b.text:SetPoint("LEFT", b, "RIGHT", 0, 1) end
    b.text:SetText(label)
    local lw = b.text:GetStringWidth() + 4
    b:SetHitRectInsets(labelOnLeft and -lw or 0, labelOnLeft and 0 or -lw, 0, 0) -- the label is clickable too
    function b:Refresh()
        local on = get() and true or false
        self.checked = on
        self.mark:SetShown(on)
        self.text:SetTextColor(RGB(on and T.heading or T.disabled))
    end
    b:SetScript("OnMouseDown", function(self) if art then self.box:SetTexture(ART.checkDown) end end)
    b:SetScript("OnMouseUp", function(self) if art then self.box:SetTexture(ART.checkUp) end end)
    b:SetScript("OnClick", function(self)
        if onClick then onClick(self) end
        self:Refresh()
    end)
    b:Refresh()
    return b
end

-- Classic red "X" close button for a dialog corner.
function IFE.CloseButton(parent, onClick)
    local b
    if IFE.HasArt(ART.closeUp) then
        b = CreateFrame("Button", nil, parent)
        b:SetSize(32, 32)
        b:SetNormalTexture(ART.closeUp)
        b:SetPushedTexture(ART.closeDown)
        b:SetHighlightTexture(ART.closeHighlight, "ADD")
    else
        b = CreateFrame("Button", nil, parent, "UIPanelCloseButton")
    end
    b:SetScript("OnClick", function(self) if onClick then onClick(self) end end)
    return b
end

function IFE.Tooltip(frame, title, body)
    frame:HookScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText(type(title) == "function" and title() or title, T.heading[1], T.heading[2], T.heading[3])
        if body then GameTooltip:AddLine(type(body) == "function" and body() or body, T.muted[1], T.muted[2], T.muted[3], true) end
        GameTooltip:Show()
    end)
    frame:HookScript("OnLeave", function() GameTooltip:Hide() end)
end

-- Message toast in a Blizzard tooltip box that fades out.
function IFE.Toast(parent)
    local f = CreateFrame("Frame", nil, parent)
    f:SetFrameLevel(parent:GetFrameLevel() + 50)
    f:SetSize(10, 38)
    IFE.Skin(f, "header", { tooltip = true, bgAlpha = .9, inset = 3 })
    f.text = IFE.Label(f, "GameFontHighlight")
    f.text:SetPoint("CENTER", 0, 0)
    f:Hide()
    local anim = f:CreateAnimationGroup()
    local fade = anim:CreateAnimation("Alpha")
    fade:SetFromAlpha(1); fade:SetToAlpha(0); fade:SetDuration(0.3)
    anim:SetScript("OnFinished", function() f:Hide(); f:SetAlpha(1) end)
    f.anim, f.fade = anim, fade
    function f:Show_(msg, duration)
        self.anim:Stop(); self:SetAlpha(1)
        self.text:SetText(msg)
        self:SetWidth(self.text:GetStringWidth() + 36)
        self:Show()
        self.token = (self.token or 0) + 1
        local token = self.token
        if duration and duration > 0 then
            C_Timer.After(duration, function()
                if self.token == token and self:IsShown() then self.anim:Play() end
            end)
        end
    end
    return f
end

function IFE.Shuffle(t)
    for i = #t, 2, -1 do
        local j = math.random(i)
        t[i], t[j] = t[j], t[i]
    end
    return t
end

-- Local calendar day number (days since 1970-01-01), used for daily puzzles.
function IFE.DayNumber()
    local d = date("*t")
    return math.floor(time({ year = d.year, month = d.month, day = d.day, hour = 12 }) / 86400)
end

function IFE.SecondsUntilMidnight()
    local d = date("*t")
    return (23 - d.hour) * 3600 + (59 - d.min) * 60 + (60 - d.sec)
end

function IFE.Print(msg)
    print("|cffffd100In-Flight Entertainment:|r " .. msg)
end

---------------------------------------------------------------------------
-- Game registry
---------------------------------------------------------------------------
IFE.games = {}
function IFE:RegisterGame(def)
    self.games[#self.games + 1] = def
end

---------------------------------------------------------------------------
-- Main window
---------------------------------------------------------------------------
local frame, content, menu, titleText, backButton, toggle
local activeGame
IFE.instances = {}

local function UpdateToggle()
    if toggle then toggle:Refresh() end
end

local function ShowMenu()
    if activeGame then
        local inst = IFE.instances[activeGame.key]
        if inst then
            if inst.OnHide then inst:OnHide() end
            inst.frame:Hide()
        end
    end
    activeGame = nil
    backButton:Hide()
    if IFE.Links then IFE.Links:Place() end
    titleText:SetText("In-Flight Entertainment")
    menu:Show()
    for _, card in ipairs(menu.cards) do
        local def = card.def
        card.status:SetText(def.status and def.status(IFE.instances[def.key]) or "")
    end
end

local function StartGame(def)
    menu:Hide()
    local inst = IFE.instances[def.key]
    if not inst then
        local f = CreateFrame("Frame", nil, content)
        f:SetAllPoints()
        inst = def.create(f)
        inst.frame = f
        IFE.instances[def.key] = inst
    end
    activeGame = def
    titleText:SetText(def.title)
    backButton:Show()
    if IFE.Links then IFE.Links:Place() end
    inst.frame:Show()
    if inst.OnShow then inst:OnShow() end
end

local function BuildMenu()
    menu = CreateFrame("Frame", nil, content)
    menu:SetAllPoints()
    menu.cards = {}

    local heading = IFE.Label(menu, "GameFontNormalHuge", "heading")
    heading:SetPoint("TOP", 0, -22)
    heading:SetText("Pick a game for the trip")
    local sub = IFE.Label(menu, "GameFontHighlight", "muted")
    sub:SetPoint("TOP", heading, "BOTTOM", 0, -8)
    sub:SetText("Your progress is kept until you land, and long after.")

    -- two columns of cards (six games)
    local cardW, cardH, gapX, gapY = 322, 138, 12, 12
    for i, def in ipairs(IFE.games) do
        local card = CreateFrame("Button", nil, menu)
        card.def = def
        card:SetSize(cardW, cardH)
        local col, row = (i - 1) % 2, math.floor((i - 1) / 2)
        -- anchored on the menu's centre line so the grid is centred at any content width
        card:SetPoint("TOP", (col - 0.5) * (cardW + gapX), -84 - row * (cardH + gapY))
        IFE.Skin(card, "panel")
        local hl = card:CreateTexture(nil, "HIGHLIGHT")
        hl:SetPoint("TOPLEFT", 6, -6); hl:SetPoint("BOTTOMRIGHT", -6, 6)
        if IFE.HasArt(IFE.ART.rowHighlight) then
            hl:SetTexture(IFE.ART.rowHighlight); hl:SetBlendMode("ADD"); hl:SetAlpha(0.45)
        else
            hl:SetColorTexture(1, 1, 1, 0.06)
        end

        -- icon in a dark slot with a Classic edge (games draw their icon in an 84x84 box)
        local slot = CreateFrame("Frame", nil, card)
        slot:SetSize(72, 72)
        slot:SetPoint("TOPLEFT", 14, -16)
        local slotBg = slot:CreateTexture(nil, "BACKGROUND")
        slotBg:SetPoint("TOPLEFT", 3, -3); slotBg:SetPoint("BOTTOMRIGHT", -3, 3)
        slotBg:SetColorTexture(0, 0, 0, 0.45)
        IFE.Edge(slot, IFE.THEME.edge, 14)
        local icon = CreateFrame("Frame", nil, slot)
        icon:SetSize(84, 84)
        icon:SetScale(60 / 84)
        icon:SetPoint("CENTER")
        if def.drawIcon then def.drawIcon(icon) end

        local title = IFE.Label(card, "GameFontNormalLarge", "heading")
        title:SetPoint("TOPLEFT", slot, "TOPRIGHT", 14, -2)
        title:SetText(def.title)
        local rule = IFE.Divider(card)
        rule:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -5)
        rule:SetWidth(cardW - 118)
        local desc = IFE.Label(card, "GameFontHighlightSmall", "muted")
        desc:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -11)
        desc:SetWidth(cardW - 118)
        desc:SetJustifyH("LEFT")
        desc:SetText(def.description)
        card.status = IFE.Label(card, "GameFontNormalSmall", def.accent)
        card.status:SetPoint("BOTTOMLEFT", 14, 14)
        card.status:SetPoint("RIGHT", -14, 0)
        card.status:SetJustifyH("LEFT")
        card.status:SetWordWrap(false)

        card:SetScript("OnClick", function() StartGame(def) end)
        menu.cards[#menu.cards + 1] = card
    end
end

local function BuildFrame()
    frame = CreateFrame("Frame", "InFlightEntertainmentFrame", UIParent)
    frame:SetSize(IFE.WIDTH, IFE.HEIGHT)
    -- same layer as the bags and character panes, so other windows can sit on top of it;
    -- clicking it brings it forward like any Blizzard window
    frame:SetFrameStrata("MEDIUM")
    frame:SetToplevel(true)
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:Hide()
    local p = IFE.db.point
    if p then
        frame:SetPoint(p[1], UIParent, p[3], p[4], p[5])
    else
        frame:SetPoint("CENTER", 0, 40)
    end
    table.insert(UISpecialFrames, frame:GetName()) -- Escape closes it

    IFE.Skin(frame, "window")

    -- header (drag to move): a darker band across the top of the dialog, gold title
    local header = CreateFrame("Frame", nil, frame)
    header:SetPoint("TOPLEFT"); header:SetPoint("TOPRIGHT")
    header:SetHeight(IFE.HEADER)
    header:EnableMouse(true)
    header:RegisterForDrag("LeftButton")
    header:SetScript("OnDragStart", function() frame:StartMoving() end)
    header:SetScript("OnDragStop", function()
        frame:StopMovingOrSizing()
        local a, _, rp, x, y = frame:GetPoint()
        IFE.db.point = { a, "UIParent", rp, x, y }
    end)
    local band = header:CreateTexture(nil, "BACKGROUND", nil, -1)
    band:SetPoint("TOPLEFT", 6, -5); band:SetPoint("BOTTOMRIGHT", -6, 2)
    IFE.Surface(band, IFE.THEME.header)
    local line = IFE.Divider(header, "BORDER")
    line:SetPoint("BOTTOMLEFT", 6, 2); line:SetPoint("BOTTOMRIGHT", -6, 2)

    titleText = IFE.Label(header, "GameFontHighlightLarge", "heading")
    titleText:SetPoint("CENTER", 0, 0)
    titleText:SetText("In-Flight Entertainment")
    if IFE.Flight then IFE.Flight:Attach(header, titleText) end -- landing countdown under the title

    backButton = IFE.Button(header, 120, 22, "< Back to Menu", { size = 12 }, ShowMenu)
    backButton:SetPoint("LEFT", 12, -1)
    backButton:Hide()

    local close = IFE.CloseButton(header, function() frame:Hide() end)
    close:SetPoint("RIGHT", -3, -1)

    -- Auto-show checkbox (top right)
    toggle = IFE.Check(header, "Auto-show in flight", function() return IFE.db.autoShow end, function()
        IFE.db.autoShow = not IFE.db.autoShow
    end, true)
    toggle:SetPoint("RIGHT", close, "LEFT", -2, 0)
    IFE.Tooltip(toggle, "Auto-show in flight", function()
        return "When checked, this window opens automatically when you take a flight path and closes when you land.\nType /ife to open it any time."
    end)
    UpdateToggle()
    IFE.autoToggle = toggle

    if IFE.Links then IFE.Links:Attach(frame, header, backButton) end -- Twitch / X icons (left side)

    content = CreateFrame("Frame", nil, frame)
    content:SetPoint("TOPLEFT", 12, -IFE.HEADER - 10)
    content:SetPoint("BOTTOMRIGHT", -12, 12)
    IFE.content = content

    BuildMenu()
    ShowMenu()

    frame:SetScript("OnShow", function()
        if activeGame then
            local inst = IFE.instances[activeGame.key]
            if inst and inst.OnShow then inst:OnShow() end
        else
            ShowMenu()
        end
    end)
    frame:SetScript("OnHide", function()
        IFE.autoShown = false
        if activeGame then
            local inst = IFE.instances[activeGame.key]
            if inst and inst.OnHide then inst:OnHide() end
        end
    end)
    IFE.frame = frame
end

function IFE:Toggle()
    if frame:IsShown() then frame:Hide() else IFE.autoShown = false; frame:Show() end
end

---------------------------------------------------------------------------
-- Flight detection
---------------------------------------------------------------------------
local onTaxi = false
local function CheckTaxi()
    if not frame then return end -- the window is built at PLAYER_LOGIN
    local taxi = UnitOnTaxi("player") and true or false
    local F = IFE.Flight
    if F and not taxi then F.landedBySpeed = false end
    -- backup: UnitOnTaxi can stay on after landing; Flight.lua then reports landing by speed
    local now = taxi and not (F and F.landedBySpeed)
    if now == onTaxi then return end
    onTaxi = now
    if now then
        if IFE.Flight then IFE.Flight:TaxiStarted() end
        if IFE.db.autoShow and not frame:IsShown() then
            frame:Show()
            IFE.autoShown = true
        end
    else
        if IFE.Flight then IFE.Flight:TaxiEnded() end
        if IFE.autoShown and IFE.db.autoHide and frame:IsShown() then
            frame:Hide()
            IFE.Print("Welcome to your destination! Type |cffffffff/ife|r to keep playing.")
        end
        IFE.autoShown = false
    end
end
IFE.CheckTaxi = CheckTaxi

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function(self, event, arg1)
    if event == "ADDON_LOADED" and arg1 == addonName then
        InFlightEntertainmentDB = InFlightEntertainmentDB or {}
        ApplyDefaults(InFlightEntertainmentDB, DEFAULTS)
        IFE.db = InFlightEntertainmentDB
        IFE.db.flights.routes = nil -- learned route times from pre-release test builds; no longer used
    elseif event == "PLAYER_LOGIN" then
        IFE.loginTime = GetTime()
        BuildFrame()
        self:RegisterEvent("PLAYER_CONTROL_LOST")
        self:RegisterEvent("PLAYER_CONTROL_GAINED")
        self:RegisterEvent("PLAYER_ENTERING_WORLD")
        self:RegisterEvent("TAXIMAP_CLOSED")
        C_Timer.NewTicker(1, CheckTaxi) -- cheap safety net; events below make it instant
    elseif event ~= "ADDON_LOADED" then -- other addons' ADDON_LOADED can arrive before PLAYER_LOGIN
        -- UnitOnTaxi can lag the event slightly, so check now and shortly after.
        CheckTaxi()
        C_Timer.After(0.5, CheckTaxi)
        C_Timer.After(1.5, CheckTaxi)
    end
end)

SLASH_INFLIGHTENTERTAINMENT1 = "/ife"
SlashCmdList.INFLIGHTENTERTAINMENT = function(msg)
    msg = (msg or ""):lower():match("^%s*(.-)%s*$")
    if not frame then return end
    if msg == "auto" then
        IFE.db.autoShow = not IFE.db.autoShow
        UpdateToggle()
        IFE.Print("Auto-show in flight is now " .. (IFE.db.autoShow and "|cff6aaa64ON|r" or "|cffff5555OFF|r") .. ".")
    elseif msg == "reset" then
        frame:ClearAllPoints(); frame:SetPoint("CENTER", 0, 40); IFE.db.point = nil
        frame:Show()
    else
        IFE:Toggle()
    end
end
