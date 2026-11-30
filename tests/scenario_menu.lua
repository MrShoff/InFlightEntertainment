-- Main menu: five favourites + one random pick, More Games list, starring, limits.
local IFE = InFlightEntertainment
local function fire(event, ...) for _, f in ipairs(ALL) do f:Fire("OnEvent", event, ...) end end
local function find(root, pred) if pred(root) then return root end for _, c in ipairs(root.children) do local r = find(c, pred) if r then return r end end end

-- a few extra games so the random pick has a real choice
for i = 1, 4 do
    local key = "fake" .. i
    IFE:RegisterGame({ key = key, title = "Fake " .. i, accent = "#ffffff", description = "Test game " .. i,
        create = function(f) return { frame = f } end, status = function() return "status " .. i end })
end

-- keep the rare game (Gryphon Glide) out of the random draw here; scenario_glide.lua covers its odds
IFE.RARE_WEIGHT = 0
fire("ADDON_LOADED", "InFlightEntertainment"); fire("PLAYER_LOGIN")
local F = IFE.frame
SlashCmdList.INFLIGHTENTERTAINMENT("")
assert(F:IsShown(), "window open")

local function visibleCards()
    local out = {}
    for _, item in ipairs(IFE:MenuGames()) do
        local card = IFE.menu.byKey[item.def.key]
        assert(card and card:IsShown(), "card shown for " .. item.def.key)
        out[#out + 1] = card
    end
    local shown = 0
    for _, c in ipairs(IFE.menu.cards) do if c:IsShown() then shown = shown + 1 end end
    assert(shown == #out, "only the chosen cards are shown")
    return out
end

-------------------------------------------------- defaults
local cards = visibleCards()
assert(#cards == 6, "six cards on the menu, got " .. #cards)
local defaults = { "chess", "wordle", "connections", "sudoku", "crossword" }
for i, k in ipairs(defaults) do
    assert(cards[i].def.key == k, "favourite " .. i .. " is " .. k)
    assert(cards[i].star:IsShown() and not cards[i].pick:IsShown(), "favourites carry the star")
end
local pick = cards[6]
assert(not IFE:IsFavorite(pick.def.key) and pick.pick:IsShown() and not pick.star:IsShown(), "sixth card is a random pick")
assert(pick.def.key ~= "glide", "hidden games never come up at random")
assert(pick.status.text ~= nil, "status filled")
print("menu: default favourites + random pick OK (" .. pick.def.key .. ")")

-------------------------------------------------- random pick re-rolls per visit, stays put within a visit
local seen, prev = {}, pick.def.key
for _ = 1, 30 do
    F:Hide(); F:Show()
    local now = IFE:MenuGames()[6].def.key
    assert(now ~= prev, "a new random pick each visit (" .. now .. ")")
    assert(not IFE:IsFavorite(now) and now ~= "glide")
    seen[now] = true; prev = now
end
local kinds = 0; for _ in pairs(seen) do kinds = kinds + 1 end
assert(kinds >= 3, "random picks vary")
local before = IFE:MenuGames()[6].def.key
IFE.menu.byKey[before]:Click()                         -- play it...
assert(IFE.instances[before] and IFE.instances[before].frame:IsShown(), "card opens its game")
for _ = 1, 10 do -- Back to Menu is a new visit too
    find(F, function(o) return o.text and type(o.text) == "table" and o.text.text == "< Back to Menu" end):Click()
    local now = IFE:MenuGames()[6].def.key
    assert(IFE.menu:IsShown() and now ~= before, "a new random pick after Back to Menu")
    assert(not IFE:IsFavorite(now))
    IFE.menu.byKey[now]:Click(); before = now
end
find(F, function(o) return o.text and type(o.text) == "table" and o.text.text == "< Back to Menu" end):Click()
before = IFE:MenuGames()[6].def.key
IFE.menu.moreButton:Click()
find(F, function(o) return o.text and type(o.text) == "table" and o.text.text == "< Back to Menu" end):Click()
assert(IFE.menu:IsShown() and IFE:MenuGames()[6].def.key ~= before, "Back from More Games re-rolls too")
print("menu: random pick changes on every trip to the menu (" .. kinds .. " different over reopens)")

-------------------------------------------------- More Games list
IFE.menu.moreButton:Click()
local MG = IFE.moreGames
assert(MG:IsShown() and not IFE.menu:IsShown(), "More Games replaces the menu")
local function rows()
    local out = {}
    for _, r in ipairs(MG.rows) do if r:IsShown() then out[#out + 1] = r end end
    return out
end
local listed = 0; for _, d in ipairs(IFE.games) do if not d.hidden then listed = listed + 1 end end
assert(#rows() == listed, "every visible game listed: " .. #rows() .. " vs " .. listed)
assert(not MG.byKey.glide, "undiscovered Gryphon Glide isn't listed")
assert(MG.count.text == "Favourites: 5 / 5", MG.count.text)

-- scroll bar: the thumb can be dragged, and clicking the track pages
local box = MG.track.parent
box.h = 420; MG:Scroll(0)                      -- give the list box a real height (the mock has no layout)
local view = MG:ViewHeight()
local max = MG.listHeight - view
assert(max > 0 and MG.track:IsShown() and MG.thumb:IsShown(), "a long list shows the scroll bar")
local thumb = MG.thumb
local free = (view - 4) - thumb.h
CURSOR = { 0, 300 }; MOUSEDOWN = true
thumb:Fire("OnMouseDown", "LeftButton")
CURSOR = { 0, 300 - free / 2 }                 -- drag halfway down the track
thumb:GetScript("OnUpdate")(thumb, 0.02)
assert(math.abs(MG.scroll - max / 2) < 1, "dragging the thumb halfway scrolls halfway: " .. MG.scroll .. " / " .. max)
CURSOR = { 0, 300 - free * 3 }                 -- past the end: clamped
thumb:GetScript("OnUpdate")(thumb, 0.02)
assert(MG.scroll == max, "drag is clamped at the bottom")
MOUSEDOWN = false
thumb:GetScript("OnUpdate")(thumb, 0.02)       -- button released elsewhere: drag ends
CURSOR = { 0, 0 }
thumb:GetScript("OnUpdate")(thumb, 0.02)
assert(MG.scroll == max and not thumb.dragFrom, "drag stops when the button is released")
function thumb:GetTop() return 200 end
CURSOR = { 0, 380 }; MG.track:Click()          -- click above the thumb: page up
assert(MG.scroll < max, "clicking the track above the thumb pages up")
local s = MG.scroll
CURSOR = { 0, 10 }; MG.track:Click()           -- below: page down
assert(MG.scroll > s, "clicking below pages down")
MG:Scroll(0); box.h = 0
print("menu: More Games scroll bar drag + paging OK")

-- full: starring a sixth is refused with a message
MG.byKey.fake1.star:Click()
assert(not IFE:IsFavorite("fake1") and MG.toast:IsShown(), "sixth favourite refused")
assert(MG.toast.text.text:find("up to 5"), MG.toast.text.text)
-- unstar chess, star fake1
MG.byKey.chess.star:Click()
assert(not IFE:IsFavorite("chess") and MG.count.text == "Favourites: 4 / 5")
MG.byKey.fake1.star:Click()
assert(IFE:IsFavorite("fake1") and MG.byKey.fake1.star.on and MG.count.text == "Favourites: 5 / 5")
-- Play from the list
MG.byKey.fake3.play:Click()
assert(IFE.instances.fake3.frame:IsShown() and not MG:IsShown(), "Play opens the game")
find(F, function(o) return o.text and type(o.text) == "table" and o.text.text == "< Back to Menu" end):Click()
cards = visibleCards()
assert(#cards == 6 and cards[5].def.key == "fake1" and cards[5].star:IsShown(), "new favourite on the menu, in starred order")
for i = 1, 5 do assert(cards[i].def.key ~= "chess") end
assert(not IFE:IsFavorite(cards[6].def.key), "random pick isn't a favourite")
print("menu: More Games list, star limit, Play OK")

-------------------------------------------------- fewer favourites -> more random cards, no duplicates
IFE.menu.moreButton:Click()
MG.byKey.wordle.star:Click(); MG.byKey.sudoku.star:Click()
assert(MG.count.text == "Favourites: 3 / 5")
F:Hide(); F:Show()
assert(not MG:IsShown() and IFE.menu:IsShown(), "reopening returns to the menu")
cards = visibleCards()
local keys = {}
for _, c in ipairs(cards) do assert(not keys[c.def.key], "duplicate card " .. c.def.key); keys[c.def.key] = true end
assert(#cards == 6, "still six cards")
local favs, randoms = 0, 0
for _, item in ipairs(IFE:MenuGames()) do if item.favorite then favs = favs + 1 else randoms = randoms + 1 end end
assert(favs == 3 and randoms == 3, "three favourites + three random picks")
print("menu: 3 favourites + 3 random picks OK")

-------------------------------------------------- discovered Gryphon Glide can be listed and starred
IFE.db.glide.found = true
IFE.menu.moreButton:Click()
assert(MG.byKey.glide and MG.byKey.glide:IsShown(), "found Gryphon Glide is listed")
MG.byKey.glide.star:Click()
assert(IFE:IsFavorite("glide"))
F:Hide(); F:Show()
local hasGlide = false
for _, item in ipairs(IFE:MenuGames()) do if item.def.key == "glide" then hasGlide = item.favorite end end
assert(hasGlide and IFE.menu.byKey.glide:IsShown(), "starred Gryphon Glide gets a menu card")
print("menu: discovered Gryphon Glide can be a favourite")

-------------------------------------------------- saved + tidy
local saved = InFlightEntertainmentDB.menu.favorites
assert(#saved == 4 and saved[1] == "connections" and saved[2] == "crossword" and saved[3] == "fake1" and saved[4] == "glide",
    "favourites saved in starred order: " .. table.concat(saved, ","))
table.insert(saved, 1, "uninstalled_game")
assert(#IFE:MenuGames() == 6, "unknown saved keys are ignored")
IFE:SetFavorite("fake2", true)
for _, k in ipairs(saved) do assert(k ~= "uninstalled_game", "uninstalled games tidied away") end
F:Hide()
print("MENU PASSED")
