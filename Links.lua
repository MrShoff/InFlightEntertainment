-- In-Flight Entertainment: Twitch / X link icons in the header.
-- Addons can't open a browser, so clicking an icon shows a small popup with the URL in a
-- read-only, pre-highlighted edit box for the player to copy (Ctrl+C) into their browser.
local _, IFE = ...

local Links = {}
IFE.Links = Links

Links.list = {
    { key = "twitch", icon = "twitch", title = "Twitch", tip = "Twitch: twitch.tv/shoff", url = "https://www.twitch.tv/shoff" },
    { key = "x", icon = "x", title = "X", tip = "X: @shoffthehuman", url = "https://x.com/shoffthehuman" },
}

local ICON, GAP = 20, 6
local HINT = "Ctrl+C to copy, then open it in your browser."

local function BuildPopup(parent)
    local p = CreateFrame("Frame", nil, parent)
    p:SetSize(420, 128)
    p:SetPoint("TOP", parent, "TOP", 0, -IFE.HEADER - 60)
    p:SetFrameLevel(parent:GetFrameLevel() + 80)
    p:EnableMouse(true) -- don't click through to the game underneath
    p:Hide()
    IFE.Skin(p, "window")

    p.title = IFE.Label(p, "GameFontNormalLarge", "heading")
    p.title:SetPoint("TOPLEFT", 20, -18)

    p.close = IFE.CloseButton(p, function() p:Hide() end)
    p.close:SetPoint("TOPRIGHT", -4, -4)

    -- Blizzard's standard input box (gold-edged text field)
    local box = CreateFrame("EditBox", nil, p, "InputBoxTemplate")
    box:SetSize(372, 24)
    box:SetPoint("TOP", 4, -50)
    box:SetAutoFocus(false)
    box:SetFont(IFE.FONT_PLAIN, 14, "")
    box:SetTextColor(1, 1, 1)
    box:SetTextInsets(2, 2, 0, 0)
    p.box = box

    p.hint = IFE.Label(p, "GameFontHighlightSmall", "muted")
    p.hint:SetPoint("TOP", box, "BOTTOM", 0, -12)

    local function Select()
        box:SetFocus()
        box:HighlightText()
    end
    p.Select = Select
    -- read-only: any typing puts the URL straight back
    box:SetScript("OnTextChanged", function(self, userInput)
        if userInput and self:GetText() ~= p.url then
            self:SetText(p.url or "")
            self:HighlightText()
        end
    end)
    box:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
    box:SetScript("OnMouseUp", Select)
    box:SetScript("OnEscapePressed", function() p:Hide() end)
    box:SetScript("OnEnterPressed", function() p:Hide() end)
    box:SetScript("OnKeyDown", function(_, key)
        if key == "C" and IsControlKeyDown() then
            p.hint:SetText("|cff1eff00Copied!|r Now paste it into your browser.")
        end
    end)
    p:SetScript("OnHide", function(self)
        box:ClearFocus()
        self:Hide() -- also close it when the main window closes, so it isn't left open next time
    end)
    return p
end

function Links:Open(link)
    local p = self.popup
    p.url = link.url
    p.link = link
    p.title:SetText(link.title)
    p.hint:SetText(HINT)
    p.box:SetText(link.url)
    p:Show()
    p.Select()
end

function Links:Attach(window, header, backButton)
    self.header, self.backButton = header, backButton
    self.popup = BuildPopup(window)
    self.buttons = {}
    for i, link in ipairs(self.list) do
        local b = CreateFrame("Button", nil, header)
        b:SetSize(ICON, ICON)
        b.link = link
        local tex = b:CreateTexture(nil, "ARTWORK")
        tex:SetTexture(IFE.MEDIA .. link.icon)
        tex:SetAllPoints()
        b.tex = tex
        b:SetScript("OnEnter", function(self)
            self.tex:SetVertexColor(1, 1, 1)
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
            GameTooltip:SetText(link.tip, 1, 1, 1)
            GameTooltip:AddLine("Click for a link you can copy.", nil, nil, nil, true)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function(self)
            self.tex:SetVertexColor(0.85, 0.85, 0.85)
            GameTooltip:Hide()
        end)
        tex:SetVertexColor(0.85, 0.85, 0.85)
        b:SetScript("OnClick", function() Links:Open(link) end)
        self.buttons[i] = b
    end
    self:Place()
end

-- Icons sit at the left of the header, just right of the back button when it's showing.
function Links:Place()
    if not self.buttons then return end
    local first = self.buttons[1]
    first:ClearAllPoints()
    if self.backButton and self.backButton:IsShown() then
        first:SetPoint("LEFT", self.backButton, "RIGHT", 10, 0)
    else
        first:SetPoint("LEFT", self.header, "LEFT", 12, 0)
    end
    for i = 2, #self.buttons do
        self.buttons[i]:ClearAllPoints()
        self.buttons[i]:SetPoint("LEFT", self.buttons[i - 1], "RIGHT", GAP, 0)
    end
end
