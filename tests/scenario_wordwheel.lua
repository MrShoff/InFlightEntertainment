-- Word Wheel: data checks, then play through the UI (typed input, drag, bonus, hint,
-- level completion) and restore progress across a simulated /reload.
local IFE = InFlightEntertainment
local function fire(event, ...) for _, f in ipairs(ALL) do f:Fire("OnEvent", event, ...) end end
local function find(root, pred) if pred(root) then return root end for _, c in ipairs(root.children) do local r = find(c, pred) if r then return r end end end

local Obj = getmetatable(UIParent)
function Obj:SetPropagateKeyboardInput(v) self.propagate = v end
function Obj:EnableKeyboard(v) self.keyboard = v end

fire("ADDON_LOADED", "InFlightEntertainment"); fire("PLAYER_LOGIN"); RunTimers(1)
local F = IFE.frame
SlashCmdList.INFLIGHTENTERTAINMENT("")
assert(F:IsShown(), "window open")

-------------------------------------------------- data
local L = InFlightEntertainment_WordWheelLevels
local Parse, IsWord, Formable = IFE.WordWheelParse, IFE.WordWheelIsWord, IFE.WordWheelFormable
assert(#L >= 300, "300+ levels, got " .. #L)
local sigs, sizes = {}, {}
local prevLen = 0
for n = 1, #L do
  local P = Parse(n)
  assert(P.ok, "crossings agree in level " .. n)
  local nl = #P.letters
  assert(nl >= 4 and nl <= 7 and P.letters:match("^%u+$"), "wheel letters in level " .. n)
  assert(nl >= prevLen, "wheels never shrink (level " .. n .. ")"); prevLen = nl
  assert(not sigs[P.sig], "repeated wheel in level " .. n); sigs[P.sig] = true
  assert(#P.words >= 3 and #P.words <= 10, "word count in level " .. n)
  assert(P.rows <= 8 and P.cols <= 13, "grid fits the play area in level " .. n)
  sizes[nl] = (sizes[nl] or 0) + 1
  local seen, full = {}, false
  local occ = {}
  for _, e in ipairs(P.words) do
    assert(#e.word >= 3, "word length in level " .. n)
    assert(not seen[e.word], "duplicate word " .. e.word .. " in level " .. n); seen[e.word] = true
    assert(IsWord(e.word), e.word .. " not in dictionary (level " .. n .. ")")
    assert(Formable(e.word, P.letters), e.word .. " not formable from " .. P.letters)
    if #e.word == nl then full = true end
    for _, k in ipairs(e.cells) do occ[k] = true end
  end
  assert(full, "a word uses every wheel letter in level " .. n)
  -- every run of 2+ squares across/down is exactly one grid word
  local runs = {}
  for key in pairs(occ) do
    local r, c = key:match("(%d+):(%d+)"); r, c = tonumber(r), tonumber(c)
    for _, d in ipairs({ { "A", 0, 1 }, { "D", 1, 0 } }) do
      local dr, dc = d[2], d[3]
      if not occ[(r - dr) .. ":" .. (c - dc)] and occ[(r + dr) .. ":" .. (c + dc)] then
        local s, rr, cc = "", r, c
        while occ[rr .. ":" .. cc] do s = s .. P.cells[rr .. ":" .. cc].ch; rr, cc = rr + dr, cc + dc end
        runs[#runs + 1] = s
        local e = P.byWord[s]
        assert(e and e.r == r and e.c == c and e.dir == d[1], "stray run " .. s .. " in level " .. n)
      end
    end
  end
  assert(#runs == #P.words, "every word is its own run in level " .. n)
end
-- sizes grow: early levels small, late levels big
assert(#Parse(1).letters == 4 and #Parse(1).words <= 5, "early levels are small")
assert(#Parse(#L).letters == 7 and #Parse(#L).words >= 6, "late levels are big")
assert(not IsWord("XQZ") and IsWord("CATS") and not IsWord("HOES"), "dictionary sanity")
print(string.format("wordwheel data OK: %d levels (4:%d 5:%d 6:%d 7:%d)", #L, sizes[4] or 0, sizes[5] or 0, sizes[6] or 0, sizes[7] or 0))

-------------------------------------------------- open from the menu card
local card = find(F, function(o) return o.def and o.def.key == "wordwheel" end)
assert(card, "menu card")
assert(card.status.text == "Level 1 is waiting", tostring(card.status.text))
card:Click()
local G = IFE.instances.wordwheel
assert(G and G.P.n == 1, "level 1 loads")
assert(G.titleLabel.text == "Level 1")

-- keyboard capture: only handled keys are swallowed; Escape always passes
local function key(k) G.frame:Fire("OnKeyDown", k) end
key("ESCAPE"); assert(G.frame.propagate == true, "Escape passes through")
key("F1"); assert(G.frame.propagate == true, "other keys pass")
local function typeWord(w)
  for ch in w:gmatch(".") do key(ch); assert(G.frame.propagate == false, "letter swallowed") end
  key("ENTER")
end

-- typing builds the word on the wheel
local P = G.P
local w1 = P.words[1].word
key(w1:sub(1, 1)); key(w1:sub(2, 2))
assert(G:CurrentWord() == w1:sub(1, 2) and G.preview:IsShown(), "typed letters selected")
assert(G.lines[1].shown, "link line drawn")
key("BACKSPACE"); assert(G:CurrentWord() == w1:sub(1, 1), "backspace")
key("BACKSPACE"); assert(G:CurrentWord() == "" and not G.preview:IsShown())
-- a letter not on the wheel is ignored
local missing
for c in ("ABCDEFGHIJKLMNOPQRSTUVWXYZ"):gmatch(".") do if not P.letters:find(c) then missing = c; break end end
key(missing); assert(G:CurrentWord() == "", "missing letter ignored")

-- combat: REGEN_DISABLED fires before lockdown starts (InCombatLockdown() is still false)
assert(G.frame.keyboard == true, "keyboard captured while open")
fire("PLAYER_REGEN_DISABLED")
assert(G.frame.keyboard == false, "keyboard released as combat starts")
key(w1:sub(1, 1)); key(w1:sub(2, 2))
assert(G:CurrentWord() == "" and G.frame.propagate == true, "no letters from keys in combat")
fire("PLAYER_REGEN_ENABLED")
assert(G.frame.keyboard == true, "keyboard back after combat")
key(w1:sub(1, 1)); assert(G:CurrentWord() == w1:sub(1, 1), "keys work again"); key("BACKSPACE")
print("wordwheel: no key actions during combat OK")

-- not a word / too short
typeWord(P.letters:sub(1, 2)); assert(G.toast.text.text == "Too short")
local junk = P.letters:sub(1, 3)
if not IsWord(junk) then typeWord(junk); assert(G.toast.text.text == "Not a word", G.toast.text.text) end

-- a bonus word (real word from the wheel, not in the grid) if this level has one
local function bonusFor(Pl)
  for _, s in pairs(InFlightEntertainment_WordWheelDict) do
    for x in s:gmatch("%u+") do
      if #x <= #Pl.letters and not Pl.byWord[x] and Formable(x, Pl.letters) then return x end
    end
  end
end
local db = IFE.db.wordwheel
local hints0 = db.hints
assert(hints0 == 3, "start with 3 hints")

-- find the first grid word
typeWord(w1)
assert(G.found[w1] and G.toast.text.text == w1, "grid word found")
for _, k in ipairs(P.words[1].cells) do
  local i; for j, c in ipairs(P.cellList) do if c.key == k then i = j end end
  assert(G.cellPool[i].letter.text == P.cells[k].ch, "found word fills the grid")
end
typeWord(w1); assert(G.toast.text.text == "Already found")
assert(db.stats.words == 1)

-- hint reveals one letter of an unfound word
G.hintBtn:Click()
assert(db.hints == hints0 - 1 and #db.revealed == 1, "hint used")
local rk = db.revealed[1]
assert(G.revealed[rk], "revealed square tracked")

-- drag across the wheel to spell the second word
RunUpdates(10) -- let any shuffle settle
local w2 = P.words[2].word
local function drag(w)
  local used = {}
  local idx = {}
  for ch in w:gmatch(".") do
    for i = 1, #G.P.letters do
      if not used[i] and G.tiles[i].ch == ch then used[i] = true; idx[#idx + 1] = i; break end
    end
  end
  assert(#idx == #w, "drag path for " .. w)
  MOUSEDOWN = true
  local t = G.tiles[idx[1]]
  CURSOR = { t.x, t.y }
  t:Fire("OnMouseDown", "LeftButton")
  for k = 2, #idx do
    local tt = G.tiles[idx[k]]
    CURSOR = { (G.tiles[idx[k - 1]].x + tt.x) / 2 + 200, 900 } -- off the wheel: nothing added
    RunUpdates(1)
    CURSOR = { tt.x, tt.y }
    RunUpdates(1)
  end
  assert(G:CurrentWord() == w, "dragged " .. G:CurrentWord())
  assert(G.lines[7].shown, "rubber band follows the cursor")
  MOUSEDOWN = false
  t:Fire("OnMouseUp", "LeftButton")
end
-- back-tracking during a drag removes the last letter
do
  local a, b = G.tiles[1], G.tiles[2]
  MOUSEDOWN = true; CURSOR = { a.x, a.y }; a:Fire("OnMouseDown", "LeftButton")
  CURSOR = { b.x, b.y }; RunUpdates(1); assert(#G.sel == 2)
  CURSOR = { a.x, a.y }; RunUpdates(1); assert(#G.sel == 1, "drag back un-selects")
  MOUSEDOWN = false; RunUpdates(1); assert(not G.dragging and #G.sel == 0, "release with one letter just clears")
end
if not G.found[w2] then drag(w2) end
assert(G.found[w2], "dragged word found")

-- shuffle moves letters (animated) and keeps the same letters
local before = {}
for i = 1, #P.letters do before[i] = G.slot[i] end
G.shuffleBtn:Click()
local moved = false
for i = 1, #P.letters do if G.slot[i] ~= before[i] then moved = true end end
assert(moved and G.anim ~= nil, "shuffle animates to a new order")
RunUpdates(10); assert(G.anim == nil, "shuffle animation finishes")

-------------------------------------------------- save / restore across a reload
local savedFound = #db.found
local def; for _, g in ipairs(IFE.games) do if g.key == "wordwheel" then def = g end end
local holder = CreateFrame("Frame", nil, UIParent)
local Y = def.create(holder); Y.frame = holder; Y:OnShow()
assert(Y.P.n == G.P.n and Y.found[w1] and Y.found[w2], "found words restored")
assert(Y.revealed[rk], "hint letters restored")
holder:Hide()
find(F, function(o) return o.text and type(o.text) == "table" and o.text.text == "< Back to Menu" end):Click()
assert(card.status.text:find("^Level 1: %d+ of %d+ words"), card.status.text)
card:Click()
assert(#db.found == savedFound)

-------------------------------------------------- level info panel
G.wordsBtn:Click(); assert(G.infoPanel:IsShown(), "info panel")
assert(G.infoPanel.words.text:find(w1), "found word listed")
key("A"); assert(G.frame.propagate == true, "keys pass while the panel is open")
G.wordsBtn:Click(); assert(not G.infoPanel:IsShown())

-------------------------------------------------- finish level 1 by typing
for _, e in ipairs(P.words) do if not G.found[e.word] then typeWord(e.word) end end
assert(G.complete and db.stats.levels == 1, "level complete")
RunTimers(1)
assert(G.donePanel:IsShown() and G.donePanel.title.text == "Level 1 Complete!", "complete panel")
key("ENTER") -- Enter = Next Level
assert(G.P.n == 2 and db.level == 2 and not G.complete and #db.found == 0, "level 2")

-------------------------------------------------- bonus words and hint economy
-- play a few levels, hunting a bonus word in each, until 10 bonus words earn a hint
local played = 0
local bonusSeen = 0
for _ = 1, 40 do
  local Pl = G.P
  local bw
  for _, s in pairs(InFlightEntertainment_WordWheelDict) do
    for x in s:gmatch("%u+") do
      if #x <= #Pl.letters and not Pl.byWord[x] and not G.bonus[x] and Formable(x, Pl.letters) then bw = x; break end
    end
    if bw then break end
  end
  if bw then
    local h, prog = db.hints, db.bonusProgress
    typeWord(bw)
    assert(G.bonus[bw], "bonus word counted: " .. bw)
    bonusSeen = bonusSeen + 1
    if prog == 9 then
      assert(db.hints == h + 1 and db.bonusProgress == 0, "10 bonus words earn a hint")
      assert(G.toast.text.text:find("hint"))
    else
      assert(db.bonusProgress == prog + 1 and G.toast.text.text == "Bonus word!")
    end
    typeWord(bw); assert(G.toast.text.text == "Bonus word already found")
  end
  -- solve with hints only for the first word, typing the rest
  local hb = db.hints
  for _, e in ipairs(Pl.words) do if not G.found[e.word] then typeWord(e.word) end end
  assert(G.complete)
  RunTimers(1); assert(G.donePanel:IsShown())
  G.donePanel.next:Click()
  played = played + 1
  if bonusSeen >= 11 then break end
end
assert(bonusSeen >= 11, "found enough bonus words")
assert(db.stats.bonus == bonusSeen and db.stats.levels == played + 1)
print("wordwheel bonus words:", bonusSeen, "levels:", db.stats.levels, "hints:", db.hints)

-- a level solved entirely with hints completes too
local Pl = G.P
db.hints = 200
local guard = 0
while not G.complete and guard < 100 do G:Hint(); guard = guard + 1 end
assert(G.complete, "hints alone can finish a level")
local used = 0; for _ in pairs(G.revealed) do used = used + 1 end
assert(used == #Pl.cellList and db.hints == 200 - used + (G.earned and 1 or 0), "one hint per square")
RunTimers(1); G.donePanel.next:Click()

-- out of hints
db.hints = 0; G:UpdateBar()
assert(not G.hintBtn:IsEnabled() and G:Hint() == false)

-- complete-but-not-advanced survives a reload; the last level wraps to level 1
db.level = #L; db.key = nil
G:LoadLevel()
assert(G.P.n == #L)
for _, e in ipairs(G.P.words) do if not G.found[e.word] then typeWord(e.word) end end
local Z = def.create(holder); Z.frame = holder; holder:Show(); Z:OnShow()
assert(Z.complete and Z.donePanel:IsShown(), "finished level waits for Next after reload")
Z.donePanel.next:Click()
assert(db.level == 1 and Z.P.n == 1, "wraps to level 1")
holder:Hide()

-- the drawn icon and menu
assert(card.def.title == "Word Wheel")
-- the broader bonus dictionary: everyday words count, offensive ones never do
for _, w in ipairs({ "TARP", "TARPS", "RAPT", "TRAP", "PART", "STRAP", "WALKED", "RUNNING", "CHAIRS" }) do
    assert(IFE.WordWheelIsWord(w), w .. " should be a word")
end
for _, w in ipairs({ "FUCK", "SHIT", "CUNT", "NIGGER", "FAGGOT", "WHORE", "SLUT", "PORN", "XQZT", "TAR P", "tarp", "" }) do
    assert(not IFE.WordWheelIsWord(w), tostring(w) .. " must not be accepted")
end
print("wordwheel: bonus dictionary OK")
print("WORDWHEEL PASSED")
