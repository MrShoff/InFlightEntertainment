-- Sudoku end-to-end scenario: data sanity, then play through the UI objects.
local IFE = InFlightEntertainment
local function fire(event, ...) for _, f in ipairs(ALL) do f:Fire("OnEvent", event, ...) end end
local function find(root, pred) if pred(root) then return root end for _, c in ipairs(root.children) do local r = find(c, pred) if r then return r end end end

-- record colours / keyboard state on the mock objects (all mock objects share one metatable)
local Obj = getmetatable(UIParent)
local function hex(r, g, b) return string.format("#%02x%02x%02x", math.floor(r * 255 + .5), math.floor(g * 255 + .5), math.floor(b * 255 + .5)) end
local setTex, setTxt = Obj.SetColorTexture, Obj.SetTextColor
function Obj:SetColorTexture(r, g, b, a) setTex(self, r, g, b, a); self.color = hex(r, g, b) end
function Obj:SetTextColor(r, g, b) setTxt(self, r, g, b); self.color = hex(r, g, b) end
function Obj:SetPropagateKeyboardInput(v) self.propagate = v end
function Obj:EnableKeyboard(v) self.keyboard = v end
local CTRL, SHIFT = false, false
function IsControlKeyDown() return CTRL end
function IsShiftKeyDown() return SHIFT end

fire("ADDON_LOADED", "InFlightEntertainment"); fire("PLAYER_LOGIN")
SlashCmdList.INFLIGHTENTERTAINMENT("")
local F = IFE.frame
assert(F:IsShown())
local function card() return find(F, function(o) return o.def and o.def.key == "sudoku" end) end
local function startGame() card():Click(); return IFE.instances.sudoku end
local function back() find(F, function(o) return o.text and type(o.text) == "table" and o.text.text == "< Back to Menu" end):Click() end

-------------------------------------------------- puzzle bank
local P = InFlightEntertainment_SudokuPuzzles
local function solutions(p, limit)
    local g = {}
    for i = 1, 81 do g[i] = tonumber(p:sub(i, i)) end
    local function ok(i, d)
        local r, c = math.floor((i - 1) / 9), (i - 1) % 9
        local br, bc = r - r % 3, c - c % 3
        for k = 0, 8 do
            if g[r * 9 + k + 1] == d or g[k * 9 + c + 1] == d then return false end
            if g[(br + math.floor(k / 3)) * 9 + bc + k % 3 + 1] == d then return false end
        end
        return true
    end
    local n = 0
    local function rec()
        local best, bestc
        for i = 1, 81 do
            if g[i] == 0 then
                local c = {}
                for d = 1, 9 do if ok(i, d) then c[#c + 1] = d end end
                if not best or #c < #bestc then best, bestc = i, c end
                if #c == 0 then return end
            end
        end
        if not best then n = n + 1; return end
        for _, d in ipairs(bestc) do
            g[best] = d; rec(); g[best] = 0
            if n >= limit then return end
        end
    end
    rec()
    return n
end
local total = 0
for _, diff in ipairs({ "easy", "medium", "hard" }) do
    local list = P[diff]
    assert(type(list) == "table" and #list >= 100, diff .. " list too short")
    local seen = {}
    for n, e in ipairs(list) do
        assert(#e == 162 and e:match("^%d+$"), "bad entry " .. diff .. n)
        assert(not seen[e], "duplicate"); seen[e] = true
        for i = 1, 81 do
            local p, s = e:sub(i, i), e:sub(81 + i, 81 + i)
            assert(s ~= "0" and (p == "0" or p == s), "puzzle/solution mismatch " .. diff .. n)
        end
        if n % 15 == 1 then
            assert(solutions(e:sub(1, 81), 2) == 1, "not unique " .. diff .. n)
            assert(solutions(e:sub(82), 2) == 1, "bad solution grid")
        end
    end
    total = total + #list
end
print("sudoku: " .. total .. " puzzles, entries well-formed, sampled puzzles unique")

-------------------------------------------------- daily easy
assert(card().status.text == "Today's Easy, Medium and Hard puzzles await", card().status.text)
local S = startGame()
local g = S.g
local day = IFE.DayNumber()
assert(g.mode == "daily" and g.diff == "easy" and g.idx == day % #P.easy + 1, "today's daily easy")
assert(S.title.text:find("^Daily Easy"), S.title.text)
assert(S.frame.keyboard == true and S.frame.propagate == true, "keyboard captured while open")
local function key(k) S.frame:Fire("OnKeyDown", k) end

local empties, givens = {}, {}
for i = 1, 81 do if S.puz[i] == 0 then empties[#empties + 1] = i else givens[#givens + 1] = i end end

S.pad[1]:Click(); assert(S.toast.text.text == "Select a cell first")
key("5"); assert(S.frame.propagate == true, "digits pass through with no cell selected")
key("X"); assert(S.frame.propagate == true, "unhandled keys pass through")

-- givens are locked
S.cells[givens[1]]:Click(); assert(S.sel == givens[1])
local before = S.v[givens[1]]
key(tostring(before % 9 + 1)); assert(S.v[givens[1]] == before, "givens can't be changed")
assert(S.cells[givens[1]].digit.color == "#ffffff", "givens white")

-- peer / same-digit highlighting
local a = empties[1]
S.cells[a]:Click()
assert(S.cells[a].bg.color == "#1f6478", "selected cell")
local rowPeer = (math.floor((a - 1) / 9)) * 9 + ((a - 1) % 9 + 4) % 9 + 1
assert(S.cells[rowPeer].bg.color == "#2c2318" or S.cells[rowPeer].bg.color == "#4e3a16", "row peer highlighted")

-- a wrong digit: counts a mistake; red only with "Show mistakes" (unless it clashes)
local wrong
for d = 1, 9 do
    if d ~= S.sol[a] then
        local clash = false
        for j = 1, 81 do
            if j ~= a and S.v[j] == d and (math.floor((j - 1) / 9) == math.floor((a - 1) / 9) or (j - 1) % 9 == (a - 1) % 9
                or (math.floor((j - 1) / 27) == math.floor((a - 1) / 27) and math.floor(((j - 1) % 9) / 3) == math.floor(((a - 1) % 9) / 3))) then clash = true end
        end
        if not clash then wrong = d; break end
    end
end
assert(wrong, "need a non-clashing wrong digit")
key(tostring(wrong)); assert(S.frame.propagate == false, "digit swallowed")
assert(S.v[a] == wrong and g.mistakes == 1 and S.counts.text:find("Mistakes 1"))
assert(S.cells[a].digit.color == "#79c3ff", "entry blue while show mistakes is off")
assert(not IFE.db.sudoku.showMistakes)
S.mistakeBox:Click(); assert(IFE.db.sudoku.showMistakes and S.mistakeBox.checked)
assert(S.cells[a].digit.color == "#ff5a4a", "wrong entry red with show mistakes on")
S.mistakeBox:Click(); assert(not IFE.db.sudoku.showMistakes)
-- clash with a given in the same row: always red
local clashDigit
for c = 0, 8 do local j = math.floor((a - 1) / 9) * 9 + c + 1; if S.puz[j] ~= 0 then clashDigit = S.puz[j]; break end end
key(tostring(clashDigit)); assert(S:Conflicts()[a] and S.cells[a].digit.color == "#ff5a4a" and S.cells[a].bg.color == "#1f6478")
assert(g.mistakes == 2)
-- typing the same digit again clears; Backspace / Delete / 0 erase
key(tostring(clashDigit)); assert(S.v[a] == 0)
key(tostring(wrong)); key("BACKSPACE"); assert(S.v[a] == 0)
key(tostring(wrong)); key("DELETE"); assert(S.v[a] == 0)
key(tostring(wrong)); key("0"); assert(S.v[a] == 0)
key(tostring(wrong)); key("NUMPAD0"); assert(S.v[a] == 0)
S.pad[wrong]:Click(); assert(S.v[a] == wrong); S.eraseBtn:Click(); assert(S.v[a] == 0)
print("sudoku: entry, erase, mistakes and conflicts OK")

-- undo (button and Ctrl-Z)
local nUndo = #S.undo
S.pad[wrong]:Click(); assert(S.v[a] == wrong)
S.undoBtn:Click(); assert(S.v[a] == 0)
key(tostring(wrong)); CTRL = true; key("Z"); CTRL = false; assert(S.v[a] == 0 and S.frame.propagate == false)

-- notes: N toggles, digits pencil in, placing a digit clears it from peers, undo restores
local row = math.floor((a - 1) / 9)
local b
for c = 0, 8 do local j = row * 9 + c + 1; if j ~= a and S.puz[j] == 0 then b = j; break end end
key("N"); assert(S.mode == "corner" and S.modeBtn.text.text == "Mode: Corner")
assert(S.cells[S.sel].bg.color == "#7a5212", "gold selection in notes mode")
local o1, o2 = S.sol[a] % 9 + 1, (S.sol[a] + 1) % 9 + 1
S.cells[b]:Click(); key(tostring(S.sol[a])); key(tostring(o1)); S.pad[o2]:Click(); S.pad[o2]:Click()
assert(S:HasNote(b, o1) and not S:HasNote(b, o2), "notes toggle")
assert(S:HasNote(b, S.sol[a]) and S.v[b] == 0, "note added")
assert(S.cells[b].notes[S.sol[a]].text == tostring(S.sol[a]) and S.cells[b].digit.text == "")
S.cells[a]:Click(); key(tostring(S.sol[a])); assert(S:HasNote(a, S.sol[a]))
key("N"); assert(S.mode == "normal" and S.cells[S.sel].bg.color == "#1f6478", "blue selection again")
key(tostring(S.sol[a])) -- placing over a cell with notes clears its notes
assert(S.v[a] == S.sol[a] and not S.g.notes[a] and not S:HasNote(b, S.sol[a]), "placing clears peer notes")
S.undoBtn:Click(); assert(S.v[a] == 0 and S:HasNote(b, S.sol[a]) and S:HasNote(a, S.sol[a]), "undo restores notes")
key(tostring(S.sol[a])); assert(S.v[a] == S.sol[a])
print("sudoku: notes + undo OK")

-- centre notes (Ctrl+digit): a cell's exact candidates, e.g. a hidden pair turned naked pair
local c1 = empties[#empties - 1]
local p1, p2 = S.sol[c1], S.sol[c1] % 9 + 1
S.cells[c1]:Click(); key("N"); key(tostring(p1 % 9 + 1)); key(tostring((p1 + 4) % 9 + 1)); key("N") -- corner notes first
local corner = g.notes[c1]
CTRL = true; key(tostring(p1)); key("NUMPAD" .. p2); CTRL = false
assert(S.frame.propagate == false, "Ctrl+digit swallowed")
assert(S:HasCenter(c1, p1) and S:HasCenter(c1, p2) and S.v[c1] == 0, "centre notes added")
assert(g.notes[c1] == corner, "corner notes kept alongside")
for n = 1, 9 do assert(S.cells[c1].notes[n].text == "", "centre notes replace corner notes on screen") end
local ctext = S.cells[c1].center.text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
assert(ctext == table.concat({ math.min(p1, p2), math.max(p1, p2) }), "centre text " .. ctext)
CTRL = true; key(tostring(p2)); CTRL = false
assert(not S:HasCenter(c1, p2) and S:HasCenter(c1, p1), "Ctrl+digit toggles off")
S.undoBtn:Click(); assert(S:HasCenter(c1, p2), "undo restores a centre note")
CTRL = true; S.pad[(p1 + 2) % 9 + 1]:Click(); CTRL = false
assert(S:HasCenter(c1, (p1 + 2) % 9 + 1), "Ctrl+click on the pad adds a centre note")
-- five or more centre notes wrap onto two lines
CTRL = true; for d = 1, 9 do if not S:HasCenter(c1, d) then key(tostring(d)) end end; CTRL = false
assert(g.center[c1] == "123456789" and S.cells[c1].center.text:find("\n"), "nine centre notes on two lines")
-- placing a digit in a peer clears it from centre notes; placing in the cell clears them all
local peerCell
for _, j in ipairs(empties) do
    if j ~= c1 and S.v[j] == 0 and not S:Fixed(j) and math.floor((j - 1) / 9) == math.floor((c1 - 1) / 9) then peerCell = j; break end
end
assert(peerCell, "need an empty row peer")
local pd = S.sol[peerCell]
S.cells[peerCell]:Click(); key(tostring(pd))
assert(not S:HasCenter(c1, pd), "placing in a peer clears the centre note")
S.undoBtn:Click(); assert(S:HasCenter(c1, pd), "undo puts it back")
S.cells[c1]:Click(); key("DELETE"); assert(not g.center[c1] and not g.notes[c1], "erase clears both kinds of notes")
S.undoBtn:Click(); assert(g.center[c1] == "123456789" and g.notes[c1] == corner, "undo restores both")
key(tostring(S.sol[c1])); assert(not g.center[c1] and S.cells[c1].center.text == "", "a placed digit clears centre notes")
S.undoBtn:Click(); assert(g.center[c1])
print("sudoku: centre notes OK")

-------------------------------------------------- competitive controls
-- Space cycles Normal -> Corner -> Centre -> Colour; the selection colour follows the mode
local modeSel = { normal = "#1f6478", corner = "#7a5212", center = "#5b3a7a", color = "#2f6a3a" }
local free = {}
for _, j in ipairs(empties) do if S.v[j] == 0 and not S:Fixed(j) and not g.center[j] and not g.notes[j] then free[#free + 1] = j end end
assert(#free >= 4, "need empty cells")
local e1, e2, e3 = free[1], free[2], free[3]
S.cells[e1]:Click()
for _, m in ipairs({ "corner", "center", "color", "normal" }) do
    key("SPACE"); assert(S.mode == m and S.frame.propagate == false, "Space -> " .. m)
    assert(S.cells[e1].bg.color == modeSel[m], m .. " selection colour")
    assert(S.modeBtn.text.text:find("^Mode: "), S.modeBtn.text.text)
end
S.modeBtn:Click(); assert(S.mode == "corner"); S.modeBtn:Click(); S.modeBtn:Click(); S.modeBtn:Click(); assert(S.mode == "normal")

-- multi-select: Ctrl+click and Shift+click add, Ctrl+click again removes, plain click resets
CTRL = true; S.cells[e2]:Click(); CTRL = false
SHIFT = true; S.cells[e3]:Click(); SHIFT = false
assert(#S:Selected() == 3 and S.sel == e3, "three cells selected")
for _, j in ipairs({ e1, e2, e3 }) do assert(S.cells[j].bg.color == modeSel.normal, "every selected cell highlighted") end
CTRL = true; S.cells[e2]:Click(); CTRL = false
assert(#S:Selected() == 2 and not S.selSet[e2], "Ctrl+click a selected cell drops it")
S.cells[e1]:Click(); assert(#S:Selected() == 1 and S.sel == e1, "plain click selects one")
-- drag: press on one cell, move over others with the button held
MOUSEDOWN = true
S.cells[e1]:Fire("OnMouseDown", "LeftButton"); S.cells[e2]:Fire("OnEnter"); S.cells[e3]:Fire("OnEnter")
MOUSEDOWN = false; S.cells[e1]:Click()      -- mouse-up over the first cell: selection kept
assert(#S:Selected() == 3, "drag selects every cell passed over")
S.cells[free[4]]:Fire("OnEnter"); assert(#S:Selected() == 3, "no drag after the button is released")
-- Shift/Ctrl+arrows extend; plain arrows and WASD move a single cursor
S.cells[e1]:Click(); SHIFT = true; key("RIGHT"); SHIFT = false; CTRL = true; key("DOWN"); CTRL = false
assert(#S:Selected() == 3, "Shift/Ctrl+arrows extend the selection")
key("D"); assert(#S:Selected() == 1 and S.frame.propagate == false, "WASD moves the cursor")
local at = S.sel; key("A"); key("S"); key("W"); assert(S.sel == at - 1, "A left, S down, W up")

-- batch entry: corner notes toggle on every selected cell together
S.cells[e1]:Click(); CTRL = true; S.cells[e2]:Click(); S.cells[e3]:Click(); CTRL = false
SHIFT = true; key("7"); SHIFT = false
for _, j in ipairs({ e1, e2, e3 }) do assert(S:HasNote(j, 7), "corner 7 in every selected cell") end
S:SetNote(e2, 7, false); S:Refresh()
SHIFT = true; key("7"); SHIFT = false        -- not all had it: add to all
for _, j in ipairs({ e1, e2, e3 }) do assert(S:HasNote(j, 7)) end
SHIFT = true; key("7"); SHIFT = false        -- all had it: remove from all
for _, j in ipairs({ e1, e2, e3 }) do assert(not S:HasNote(j, 7)) end
CTRL = true; key("4"); CTRL = false
for _, j in ipairs({ e1, e2, e3 }) do assert(S:HasCenter(j, 4), "centre 4 in every selected cell") end
S.undoBtn:Click(); for _, j in ipairs({ e1, e2, e3 }) do assert(not S:HasCenter(j, 4), "one undo takes back the batch") end

-- redo: Ctrl+Y and Ctrl+Shift+Z put it back; a new move ends the redo chain
CTRL = true; key("Y"); CTRL = false
for _, j in ipairs({ e1, e2, e3 }) do assert(S:HasCenter(j, 4), "Ctrl+Y redoes") end
CTRL = true; key("Z"); SHIFT = true; key("Z"); SHIFT = false; CTRL = false
assert(S:HasCenter(e1, 4), "Ctrl+Shift+Z redoes")
S.redoBtn:Click(); assert(S.toast.text.text == "Nothing to redo")
S.cells[e1]:Click(); CTRL = true; key("Z"); CTRL = false; key(tostring(S.sol[e1]))
assert(#S.redo == 0, "a new move clears redo"); S.undoBtn:Click()

-- colour: Ctrl+Shift+digit or Colour mode tints any cell, givens too; erase clears it
local gv = givens[1]
S.cells[e1]:Click(); CTRL = true; S.cells[gv]:Click(); CTRL = false
CTRL, SHIFT = true, true; key("2"); CTRL, SHIFT = false, false
assert(g.color[e1] == 2 and g.color[gv] == 2 and S.cells[gv].tint:IsShown() and S.cells[gv].tint.color == "#d9534f", "colour 2 on both")
assert(S.v[e1] == 0 and S.v[gv] == S.puz[gv], "colouring leaves digits alone")
key("SPACE"); key("SPACE"); key("SPACE"); assert(S.mode == "color")
assert(S.pad[5].swatch:IsShown() and S.pad[5].count.text == "", "pad shows colour swatches")
key("5"); assert(g.color[e1] == 5 and g.color[gv] == 5, "Colour mode recolours")
key("5"); assert(not g.color[e1] and not S.cells[e1].tint:IsShown(), "same colour again clears it")
key("6"); key("DELETE"); assert(not g.color[e1] and not g.color[gv], "erase in Colour mode clears colours")
key("6"); key("SPACE"); assert(S.mode == "normal" and not S.pad[5].swatch:IsShown())
S.cells[e1]:Click(); key("BACKSPACE"); assert(not g.color[e1] and g.color[gv] == 6, "Normal-mode erase clears colour last")
S.undoBtn:Click(); assert(g.color[e1] == 6)

-- normal entry into several cells at once; same digit again clears them
S.cells[e1]:Click(); CTRL = true; S.cells[e2]:Click(); CTRL = false
local m0 = g.mistakes
key("8"); assert(S.v[e1] == 8 and S.v[e2] == 8, "digit placed in every selected cell")
assert(g.mistakes == m0 + (S.sol[e1] ~= 8 and 1 or 0) + (S.sol[e2] ~= 8 and 1 or 0), "mistakes per cell")
key("8"); assert(S.v[e1] == 0 and S.v[e2] == 0, "same digit again clears them")
S.cells[e1]:Click()
print("sudoku: competitive controls (modes, multi-select, batch entry, colours, redo, WASD) OK")

-- arrows (wrap around)
S.cells[9]:Click(); key("RIGHT"); assert(S.sel == 1)
key("UP"); assert(S.sel == 73); key("DOWN"); assert(S.sel == 1); key("LEFT"); assert(S.sel == 9)
assert(S.frame.propagate == false)

-- hint fills the selected cell and locks it
local h = empties[#empties]
S.cells[h]:Click(); S.hintBtn:Click()
assert(S.v[h] == S.sol[h] and g.locked[h] and g.hints == 1 and S.cells[h].digit.color == "#ffd100")
key("0"); assert(S.v[h] == S.sol[h], "hinted cell is locked")

-- timer runs while visible, pauses while hidden
local t0 = g.time
RunUpdates(40)
assert(g.time > t0 + 1.9 and g.time < t0 + 2.1, "timer runs")
local t1 = g.time
F:Hide(); RunUpdates(100); assert(g.time == t1, "timer paused while hidden"); assert(S.frame.keyboard == false)
F:Show(); assert(S.frame.keyboard == true)
RunUpdates(10); assert(g.time > t1)
print("sudoku: arrows, hint, timer OK")

-------------------------------------------------- /reload: progress restored from SavedVariables
local function copy(t) if type(t) ~= "table" then return t end local r = {} for k, v in pairs(t) do r[copy(k)] = copy(v) end return r end
key("N"); S.cells[empties[2] == b and empties[3] or empties[2]]:Click(); key("3"); key("N")
local snap = { cells = g.cells, time = g.time, mistakes = g.mistakes, hints = g.hints, notes = copy(g.notes), center = copy(g.center) }
assert(next(g.center), "centre notes in the saved record")
back()
assert(card().status.text == "Today's dailies: 0/3 solved, 1 in progress", card().status.text)
S.frame:Hide(); IFE.instances.sudoku = nil
IFE.db.sudoku = copy(IFE.db.sudoku)
local S2 = startGame()
assert(S2 ~= S); S = S2; g = S.g
assert(g.cells == snap.cells and g.time == snap.time and g.mistakes == snap.mistakes and g.hints == snap.hints)
for i = 1, 81 do
    assert((g.notes[i] or "") == (snap.notes[i] or ""), "notes restored")
    assert((g.center[i] or "") == (snap.center[i] or ""), "centre notes restored")
end
assert(S.v[h] == S.sol[h] and g.locked[h] and S:Fixed(h))
assert(S.timer.text == string.format("%d:%02d", math.floor(g.time / 60), math.floor(g.time) % 60))
print("sudoku: progress restored after reload (" .. S.timer.text .. ", " .. g.mistakes .. " mistakes, " .. g.hints .. " hint)")

-------------------------------------------------- finish the daily (mouse)
for i = 1, 81 do
    if S.v[i] ~= S.sol[i] then S.cells[i]:Click(); S.pad[S.sol[i]]:Click() end
end
assert(g.done and S:IsSolved(), "daily solved")
local st = IFE.db.sudoku.stats.easy
assert(st.solved == 1 and st.daily == 1 and st.best == nil, "hinted solve doesn't set best")
assert(S.summary:IsShown() and S.summary.rows[3].text == "1" and S.toast.text.text == "Solved!")
assert(S.summary.note.text:find("Hinted"))
for d = 1, 9 do assert(S.pad[d].count.text == "") end
key("5"); assert(S.frame.propagate == true, "no capture once solved")
print("sudoku: daily solved, summary: " .. S.summary.rows[1].text .. ", toast: " .. S.toast.text.text)
S.summary.ok:Click(); back()
assert(card().status.text == "Today's dailies: 1/3 solved", card().status.text)

-------------------------------------------------- practice, keyboard only, sets a best time
S = startGame(); g = S.g
assert(g.done, "solved daily stays solved")
S.newBtn:Click(); g = S.g
assert(g.mode == "practice" and g.diff == "easy" and not g.done and IFE.db.sudoku.mode == "practice")
assert(S.title.text:find("^Practice Easy"))
key("UP") -- selects the centre cell
assert(S.sel == 41)
RunUpdates(20)
for i = 1, 81 do
    if S.v[i] ~= S.sol[i] then
        -- walk there with the arrow keys
        while S.sel ~= i do
            local r, c = math.floor((S.sel - 1) / 9), (S.sel - 1) % 9
            local tr, tc = math.floor((i - 1) / 9), (i - 1) % 9
            if r ~= tr then key(r < tr and "DOWN" or "UP") else key(c < tc and "RIGHT" or "LEFT") end
        end
        key("NUMPAD" .. S.sol[i])
    end
end
assert(g.done and g.hints == 0 and g.mistakes == 0)
assert(st.solved == 2 and st.daily == 1 and st.best == g.time and S.toast.text.text == "Solved! A new best time")
print("sudoku: practice solved by keyboard in " .. S.summary.rows[1].text .. ", best " .. S.summary.rows[4].text)
S.summary.new:Click(); assert(S.g ~= g and S.g.mode == "practice" and not S.g.done and not S.summary:IsShown())

-------------------------------------------------- difficulties, daily button, new day
S.diffBtns.medium:Click(); assert(S.g.diff == "medium" and S.g.mode == "practice" and S.title.text:find("^Practice Medium"))
S.dailyBtn:Click(); assert(S.g.diff == "medium" and S.g.mode == "daily" and S.g.idx == (day + 37) % #P.medium + 1)
S.diffBtns.hard:Click(); assert(S.g.diff == "hard" and S.g.mode == "daily" and S.recTitle.text == "Hard Record")
assert(P.hard[S.g.idx]:sub(1, 81) == table.concat(S.puz))
S.cells[empties[1]]:Click(); -- untouched daily: a new day moves on
local realDay = IFE.DayNumber
IFE.DayNumber = function() return realDay() + 1 end
F:Hide(); F:Show()
assert(S.g.day == day + 1 and S.g.idx == (day + 1 + 71) % #P.hard + 1, "new day, new daily")
IFE.DayNumber = realDay
back(); print("menu: " .. card().status.text)

-------------------------------------------------- stale saves are discarded safely
IFE.db.sudoku.games.daily_easy.cells = "junk"
S = startGame(); S.diffBtns.easy:Click()
assert(S.g.mode == "daily" and #S.g.cells == 81 and not S.g.done, "invalid save replaced")

-------------------------------------------------- combat: REGEN_DISABLED fires before lockdown starts
-- (mock InCombatLockdown() stays false), keys must still be ignored and the keyboard released
g = S.g
local e1
for i = 1, 81 do if S.puz[i] == 0 and S.v[i] == 0 then e1 = i; break end end
S.cells[e1]:Click(); assert(S.sel == e1)
fire("PLAYER_REGEN_DISABLED")
assert(S.frame.keyboard == false, "keyboard released as combat starts")
local cellsBefore = g.cells
key(tostring(S.sol[e1])); key("NUMPAD" .. S.sol[e1]); key("RIGHT")
assert(S.v[e1] == 0 and g.cells == cellsBefore and S.sel == e1, "no digits or moves from keys in combat")
fire("PLAYER_REGEN_ENABLED")
assert(S.frame.keyboard == true and S.frame.propagate == true, "keyboard back after combat")
key(tostring(S.sol[e1])); assert(S.v[e1] == S.sol[e1], "keys work again after combat")
print("sudoku: no key actions during combat OK")

-------------------------------------------------- replaced daily solved again: daily stat counted once
assert(st.daily == 1 and st.lastDailyDay == day)
local solvedBefore = st.solved
for i = 1, 81 do
    if S.v[i] ~= S.sol[i] then S.cells[i]:Click(); S.pad[S.sol[i]]:Click() end
end
assert(S.g.done and st.solved == solvedBefore + 1 and st.daily == 1, "today's daily counted once")
S.summary.ok:Click()
-- older saves with no stamp count the next daily as usual
st.lastDailyDay = nil
IFE.db.sudoku.games.daily_easy = nil
S.diffBtns.easy:Click()
for i = 1, 81 do
    if S.v[i] ~= S.sol[i] then S.cells[i]:Click(); S.pad[S.sol[i]]:Click() end
end
assert(st.daily == 2 and st.lastDailyDay == day, "missing stamp = never counted")
S.summary.ok:Click()
print("sudoku: daily stat counted once per day OK")

-------------------------------------------------- puzzles appended: today's daily record is kept
local kept = IFE.db.sudoku.games.daily_easy
assert(kept.done and kept.day == day)
P.easy[#P.easy + 1] = P.easy[1]
assert(((day + 0) % #P.easy + 1) ~= kept.idx, "appending moved today's index")
S.diffBtns.medium:Click(); S.diffBtns.easy:Click()
assert(IFE.db.sudoku.games.daily_easy == kept and S.g == kept and kept.done, "today's record kept after the bank grew")
P.easy[#P.easy] = nil
back()
F:Hide()
print("SUDOKU PASSED")
