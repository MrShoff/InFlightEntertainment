local IFE = InFlightEntertainment
local E = IFE.ChessEngine
local function fire(event, ...) for _, f in ipairs(ALL) do f:Fire("OnEvent", event, ...) end end
local function find(root, pred) if pred(root) then return root end for _, c in ipairs(root.children) do local r = find(c, pred) if r then return r end end end
local function btn(label) return find(IFE.frame, function(o) return o.text and type(o.text) == "table" and o.text.text == label end) end

-- /reload mid-flight: other addons finish loading (before PLAYER_LOGIN) while still on the taxi
TAXI = true
fire("ADDON_LOADED", "InFlightEntertainment"); fire("ADDON_LOADED", "SomeOtherAddon"); RunTimers(2)
fire("PLAYER_LOGIN"); fire("PLAYER_ENTERING_WORLD"); RunTimers(2)
local F = IFE.frame
assert(F:IsShown(), "should auto-show after a reload mid-flight"); print("reload mid-flight OK")
F:Hide(); TAXI = false; fire("PLAYER_CONTROL_GAINED"); RunTimers(2)
F.shown = false
TAXI = true; fire("PLAYER_CONTROL_LOST"); RunTimers(2)
assert(F:IsShown(), "should auto-show on taxi"); print("auto-show on taxi OK")
TAXI = false; fire("PLAYER_CONTROL_GAINED"); RunTimers(2)
assert(not F:IsShown(), "should hide on landing"); print("auto-hide on landing OK")
IFE.db.autoShow = false; TAXI = true; fire("PLAYER_CONTROL_LOST"); RunTimers(2)
assert(not F:IsShown(), "toggle off should not show"); print("toggle off respected")
TAXI = false; RunTimers(2); IFE.db.autoShow = true
SlashCmdList.INFLIGHTENTERTAINMENT(""); assert(F:IsShown()); print("/ife opens")
-- Classic theme: dialog backdrop + gold-tan border on the window, checkbox mirrors the setting
assert(F.backdrop and F.backdrop.edgeFile == "Interface\\DialogFrame\\UI-DialogBox-Border" and F.surface, "window skinned")
local AT = IFE.autoToggle
assert(AT.checked == true, "auto-show checkbox on by default")
AT:Click(); assert(IFE.db.autoShow == false and AT.checked == false, "checkbox turns auto-show off")
SlashCmdList.INFLIGHTENTERTAINMENT("auto"); assert(IFE.db.autoShow == true and AT.checked == true, "/ife auto updates the checkbox")
local bb = btn("< Back to Menu"); assert(bb.art and bb.art[1].texture == "Interface\\Buttons\\UI-Panel-Button-Up", "red panel button art")
bb:Fire("OnMouseDown"); assert(bb.art[1].texture == "Interface\\Buttons\\UI-Panel-Button-Down"); bb:Fire("OnMouseUp")
bb:SetEnabled(false); assert(bb.art[2].texture == "Interface\\Buttons\\UI-Panel-Button-Disabled"); bb:SetEnabled(true)
-- missing Blizzard art falls back to plain textures without erroring
ART_MISSING = true; wipe(IFE.artCache)
local fb = CreateFrame("Frame", nil, UIParent); fb:SetSize(100, 100)
IFE.Skin(fb, "panel"); assert(fb.fallbackBorder and not fb.backdrop, "skin fallback")
local fbb = IFE.Button(fb, 80, 22, "Fallback"); assert(fbb.bg and not fbb.art, "button fallback"); fbb:SetEnabled(false); fbb:SetEnabled(true)
local fbc = IFE.Check(fb, "Fallback", function() return true end); assert(fbc.checked)
IFE.Edge(fb, "#ff0000"):SetColor({ 1, 0, 0 }); IFE.Bar(fb, "#00ff00"); IFE.CloseButton(fb); IFE.Toast(fb):Show_("x", 1)
ART_MISSING = false; wipe(IFE.artCache)
print("classic theme chrome OK")

local function startGame(key) find(F, function(o) return o.def and o.def.key == key end):Click(); return IFE.instances[key] end
local function back() btn("< Back to Menu"):Click() end

-------------------------------------------------- chess
local C = startGame("chess")
local SQ = 60
local function clickSq(sq, drag)
  local f, r = sq % 8, math.floor(sq / 8)
  if C.flipped then f, r = 7 - f, 7 - r end
  CURSOR = { f * SQ + 30, r * SQ + 30 }
end
local function userMove(uci, drag)
  local from, to = E.ParseSquare(uci:sub(1,2)), E.ParseSquare(uci:sub(3,4))
  clickSq(from); MOUSEDOWN = true; C.board:Fire("OnMouseDown", "LeftButton")
  if drag then RunUpdates(2); clickSq(to); MOUSEDOWN = false; C.board:Fire("OnMouseUp", "LeftButton")
  else MOUSEDOWN = false; C.board:Fire("OnMouseUp", "LeftButton"); clickSq(to); C.board:Fire("OnMouseDown", "LeftButton"); C.board:Fire("OnMouseUp", "LeftButton") end
  if #uci == 5 then
    assert(C.promo:IsShown(), "promo picker"); for _, b in ipairs(C.promo.buttons) do if b.kind == uci:sub(5,5) then b:Click() end end
  end
  RunUpdates(10)
end
local solvedN, start = 0, IFE.db.chess.rating
for n = 1, 40 do
  RunTimers(1.5); RunUpdates(10)
  assert(C.state == "player", "expected player state, got " .. tostring(C.state))
  while C.state ~= "done" do
    userMove(C.moves[C.ply + 1], n % 2 == 0)
    RunTimers(1.5); RunUpdates(10); RunTimers(1)
    assert(C.state == "player" or C.state == "done", "state " .. tostring(C.state) .. " puzzle " .. C.entry[1])
  end
  assert(C.success and not C.failed); solvedN = solvedN + 1
  C:Next()
end
print("chess: solved 40 puzzles by mouse (click + drag); rating", start, "->", IFE.db.chess.rating)
-- wrong move path
RunTimers(1.5); RunUpdates(10)
local legal = E.LegalMoves(C.pos); local wrong
for _, m in ipairs(legal) do local u = E.ToUCI(m); if u ~= C.moves[C.ply+1] and not E.IsCheckmate(E.MakeMove(C.pos, m)) then wrong = u break end end
local r0 = IFE.db.chess.rating
userMove(wrong); RunTimers(1)
assert(C.state == "wrong" and IFE.db.chess.rating < r0); print("wrong move -> Incorrect, rating", r0, "->", IFE.db.chess.rating)
local rb = btn("Retry"); print("retry btn", rb, rb and rb.scripts.OnClick); rb:Click(); print("state after retry", C.state); assert(C.state == "player")
btn("Solution"):Click(); for i = 1, 400 do RunUpdates(1); RunTimers(0) end
assert(C.state == "done"); print("solution playback ok:", C.statusTitle.text)
C:Next(); RunTimers(1.5); RunUpdates(10)
C:Hint(); assert(C.hintSq); print("hint ok")
local sb = C.soundBtn; local p = sb.points[1]
assert(p[1] == "TOPRIGHT" and p[2] == C.panel and p[3] == "BOTTOMRIGHT", "sound toggle sits under the side panel")
local was = sb.checked; assert(was == (IFE.db.chess.sound ~= false))
sb:Click(); assert(sb.checked ~= was and sb.checked == (IFE.db.chess.sound ~= false)); sb:Click(); assert(sb.checked == was)
print("sound checkbox ok:", was and "on" or "off")
back()

-------------------------------------------------- wordle
local W = startGame("wordle")
local function typeWord(w) for c in w:gmatch(".") do W.frame:Fire("OnKeyDown", c) end W.frame:Fire("OnKeyDown", "ENTER") RunTimers(3) end
typeWord("XQZZY"); assert(W.toast.text.text == "Not in word list"); print("wordle: invalid word rejected")
W.frame:Fire("OnKeyDown", "BACKSPACE"); for i = 1, 5 do W.frame:Fire("OnKeyDown", "BACKSPACE") end
assert(W.current == "")
local probe = W.answer == "CRANE" and "SLATE" or "CRANE"
typeWord(probe); assert(#W.guesses == 1)
typeWord(W.answer); RunTimers(5)
assert(W.status == "won" and W.statsPanel:IsShown()); print("wordle: won in", #W.guesses, "toast:", W.toast.text.text, "stats played", IFE.db.wordle.stats.played)
-- hard mode practice
W.statsPanel.play:Click(); assert(W.mode == "practice")
W:ToggleHard(); assert(IFE.db.wordle.hardMode and W.hardBtn.checked, "hard mode checkbox follows the setting")
typeWord(probe); local res = W.guesses[1]
local nextWord = "FUZZY" ; typeWord(nextWord); print("hard mode guess result:", #W.guesses, W.toast.text.text)
-- dup letter scoring sanity
W.answer = "ABBEY"
back()
-- reopen keeps daily state
local W2 = startGame("wordle"); assert(#W2.guesses >= 1); back()

-------------------------------------------------- connections
local CN = startGame("connections")
local P = CN.puzzle
local function selectWords(list) CN:DeselectAll(); for _, w in ipairs(list) do for _, t in ipairs(CN.tiles) do if t.word == w and t:IsShown() then t:Click() end end end end
selectWords(P[1].words); assert(CN.selectedCount == 4); btn("Submit"):Click(); RunTimers(2)
assert(#CN:State().solved == 1); print("connections: group 1 solved")
local oneAway = { P[2].words[1], P[2].words[2], P[2].words[3], P[3].words[1] }
selectWords(oneAway); btn("Submit"):Click(); print("toast:", CN.toast.text.text); RunTimers(2)
selectWords(oneAway); btn("Submit"):Click(); print("toast:", CN.toast.text.text); RunTimers(2)
assert(CN:State().mistakes == 1)
for i = 1, 3 do
  selectWords({ P[2].words[i], P[3].words[i], P[4].words[i], P[2].words[4] }); btn("Submit"):Click(); RunTimers(2)
end
RunTimers(10)
local st = CN:State()
assert(st.done and not st.won and #st.solved == 4 and CN.results:IsShown()); print("connections: loss reveals all groups, results shown:", CN.results.title.text)
CN:LoadRandomUnplayed(); local P2 = CN.puzzle
for g = 4, 1, -1 do selectWords(P2[g].words); btn("Submit"):Click(); RunTimers(2) end
RunTimers(4); assert(CN:State().won and CN.results:IsShown()); print("connections: win ->", CN.results.title.text)
back()
for _, c in ipairs(find(F, function(o) return o.def end).parent.children) do if c.status then print("menu:", c.status.text) end end
local s = {} for k, v in pairs(SOUNDS) do s[#s+1] = k .. "=" .. v end table.sort(s) print("sound counts:", table.concat(s, " "))

-------------------------------------------------- landing countdown
local FL = IFE.Flight
local function label() RunUpdates(5); return FL.label:IsShown() and FL.label.text.text or nil end
local function takeoff(slot) if slot then TakeTaxiNode(slot) end TAXI = true; fire("PLAYER_CONTROL_LOST"); RunTimers(0.1) end
local function land() SPEED = 0; TAXI = false; fire("PLAYER_CONTROL_GAINED"); RunTimers(2) end
local function flySecs(s) RunUpdates(math.floor(s / 0.05)) end
-- data table sanity
local paths = 0
for from, row in pairs(InFlightEntertainment_FlightPaths) do for to, v in pairs(row) do
  local y = type(v) == "table" and v[1] or v
  assert(type(from) == "number" and type(to) == "number" and type(y) == "number" and y > 0, "bad flight path entry")
  paths = paths + 1
end end
assert(paths > 200 and FL.PathLength(2, 5) == 3380 and FL.PathLength(5, 12) == 1812); print("flight paths in table:", paths)
land() -- the mock ticker never runs, so settle "landed"
assert(label() == nil, "no countdown on the ground")
-- multi-hop Stormwind > Lakeshire > Darkshire = 3380 + 1812 yards, never flown before
takeoff(4)
assert(FL.active.yards == 5192 and FL.active.dest == "Darkshire" and FL.active.via[1] == "Lakeshire", "route computed from legs")
local a = label(); assert(a:find("^Landing in 2:4%d  %-  Darkshire"), a); print("at takeoff (nominal speed):", a)
SPEED = 40; flySecs(60)
local b = label(); assert(b:find("^Landing in 1:1%d  %-  Darkshire"), b); print("after 60 s at 40 yd/s:", b)
flySecs(80); assert(label():find("^Landing any moment now"), label())
-- backup landing: UnitOnTaxi stays on but the player has stopped
SPEED = 0; flySecs(2); assert(FL.active == nil and label() == nil, "landed by speed"); print("landed by speed while UnitOnTaxi still on: OK")
fire("PLAYER_CONTROL_LOST"); RunTimers(1); assert(FL.active == nil, "stays landed while UnitOnTaxi is stuck")
land(); assert(IFE.db.flights.current == nil and FL.landedBySpeed == false)
-- normal landing via UnitOnTaxi
takeoff(2); assert(label():find("^Landing in 1:1%d  %-  Sentinel Hill"), label()); SPEED = 40; flySecs(10); land(); assert(label() == nil)
-- a leg missing from the data: no guess
takeoff(5); a = label(); assert(a:find("^In flight for 0:0"), a); assert(FL:TooltipText():find("isn't in IFE's flight path data")); print("unknown leg:", a); land()
-- a flight we never saw booked
takeoff(nil); a = label(); assert(a:find("^In flight for"), a); print("unbooked flight:", a); land()
-- resume after /reload mid-flight: time flown only
IFE.db.flights.current = { dest = "Lakeshire", epoch = time() - 20 }
IFE.loginTime = NOW; takeoff(nil)
assert(FL.active.resumed and math.abs((NOW - FL.active.start) - 20) <= 1.5, "resumed flight"); print("resumed:", label()); land()
IFE.loginTime = -100
-- old learned-route data is dropped on load
IFE.db.flights.routes = { x = { time = 1 } }; fire("ADDON_LOADED", "InFlightEntertainment"); assert(IFE.db.flights.routes == nil)
print("landing countdown OK")

-------------------------------------------------- link icons
local L = IFE.Links
assert(#L.buttons == 2 and not L.popup:IsShown())
assert(L.buttons[1].points[1][2] == L.header, "icons at header left on menu")
startGame("connections"); assert(L.buttons[1].points[1][2] == L.backButton, "icons after back button in a game"); back()
L.buttons[1]:Click(); assert(L.popup:IsShown() and L.popup.box.text == "https://www.twitch.tv/shoff" and L.popup.title.text == "Twitch")
L.popup.box.text = "junk"; L.popup.box:Fire("OnTextChanged", true); assert(L.popup.box.text == "https://www.twitch.tv/shoff", "read-only")
L.popup.box:Fire("OnEscapePressed"); assert(not L.popup:IsShown(), "escape closes popup")
L.buttons[2]:Click(); assert(L.popup.box.text == "https://x.com/shoffthehuman" and L.popup.title.text == "X")
F:Hide(); assert(not L.popup.shown, "popup closes with the window"); F:Show()
print("link icons OK")
F:Hide(); print("ALL SCENARIOS PASSED")
