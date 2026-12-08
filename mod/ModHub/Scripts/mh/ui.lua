-- ModHub: UMG widget helpers (the recipe of MODDING_GUIDE.md section 5, merged from the first three mods' menus).
-- Widgets are made with StaticConstructObject inside U.tree (the WidgetTree of the widget being built). Buttons, rows
-- and text fields are collected in a "group" ({ buttons = {}, rows = {}, fields = {} }): the menu polls the groups of
-- what is visible (clicks = pressed, then released while hovered or, for a controller / keyboard press, focused; no
-- delegates). Every control that can take the keyboard focus (controller navigation) is also listed in group.focus
-- as { w, btn = button entry, row = its row, tab = its tab, slider = true, field = f }: the menu draws the focus
-- highlight itself (UMG draws none). group.row / group.tab are the row and tab being built (set by U.row / the menu).
local U = {}

U.tree = nil

U.C = {
    title = { R = 1.0, G = 1.0, B = 1.0, A = 1.0 },
    text = { R = 0.92, G = 0.92, B = 0.92, A = 1.0 },
    value = { R = 1.0, G = 0.85, B = 0.2, A = 1.0 },
    hint = { R = 0.70, G = 0.70, B = 0.70, A = 1.0 },
    disabled = { R = 0.42, G = 0.42, B = 0.42, A = 1.0 },
    ok = { R = 0.55, G = 0.90, B = 0.55, A = 1.0 },
    off = { R = 1.0, G = 0.45, B = 0.35, A = 1.0 },
    warn = { R = 1.0, G = 0.45, B = 0.35, A = 1.0 },
    alarm = { R = 1.0, G = 0.22, B = 0.18, A = 1.0 },
    alarmDim = { R = 0.55, G = 0.10, B = 0.08, A = 1.0 },
    help = { R = 0.88, G = 0.96, B = 0.84, A = 1.0 },
    buttonText = { R = 0.06, G = 0.06, B = 0.06, A = 1.0 },
    background = { R = 0.02, G = 0.02, B = 0.04, A = 0.92 },
    helpBackground = { R = 0.10, G = 0.18, B = 0.12, A = 0.92 },
    column = { R = 1.0, G = 1.0, B = 1.0, A = 0.04 },
    rowHover = { R = 1.0, G = 1.0, B = 1.0, A = 0.07 },
    rowNormal = { R = 0.0, G = 0.0, B = 0.0, A = 0.0 },
    -- controller focus: the row behind the focused control and the focused button / slider handle
    rowFocus = { R = 1.0, G = 0.82, B = 0.30, A = 0.16 },
    focus = { R = 0.40, G = 0.78, B = 1.0, A = 1.0 },
    buttonNormal = { R = 1.0, G = 1.0, B = 1.0, A = 1.0 },
    tabActive = { R = 1.0, G = 0.82, B = 0.30, A = 1.0 },
    tabNormal = { R = 0.45, G = 0.45, B = 0.48, A = 1.0 },
    modSelected = { R = 1.0, G = 0.82, B = 0.30, A = 1.0 },
    modNormal = { R = 0.62, G = 0.62, B = 0.66, A = 1.0 },
    pageBackground = { R = 1.0, G = 1.0, B = 1.0, A = 0.03 },
    -- the question box (Reset to game values?) over the dimmed window
    dim = { R = 0.0, G = 0.0, B = 0.0, A = 0.62 },
    dialog = { R = 0.06, G = 0.07, B = 0.11, A = 1.0 },
    -- text fields (the game's default field style is faint grey text on a light field: research/modhub/README.md)
    fieldText = { R = 1.0, G = 0.85, B = 0.2, A = 1.0 },
    fieldFocusText = { R = 1.0, G = 1.0, B = 1.0, A = 1.0 },
    field = { R = 1.0, G = 1.0, B = 1.0, A = 0.08 },
    fieldHover = { R = 1.0, G = 1.0, B = 1.0, A = 0.14 },
    fieldFocus = { R = 0.15, G = 0.15, B = 0.18, A = 1.0 },
}
local C = U.C

U.VISIBLE, U.COLLAPSED, U.HIT_TEST_INVISIBLE = 0, 1, 3
local JUSTIFY_CENTER = 1

U.log = function(f, ...) print(string.format("[ModHub] " .. f .. "\n", ...)) end

function U.valid(o)
    if o == nil then return false end
    local ok, r = pcall(function() return o:IsValid() end)
    return ok and r == true
end

function U.isTrue(f)
    local ok, v = pcall(f)
    return ok and v == true
end

local cache = {}
function U.obj(path)
    if not U.valid(cache[path]) then
        local o = StaticFindObject(path)
        cache[path] = U.valid(o) and o or nil
    end
    return cache[path]
end

function U.construct(className)
    local c = U.obj("/Script/UMG." .. className)
    if not c then error("UMG class " .. className .. " not found") end
    local o = StaticConstructObject(c, U.tree)
    if not U.valid(o) then error("could not construct " .. className) end
    return o
end

function U.newGroup() return { buttons = {}, rows = {}, fields = {}, focus = {} } end

-- With the pad reader DLL the menu drives the controller itself (D-pad cursor, mh/menu.lua): buttons, checkboxes and
-- sliders are then made non-focusable, so Slate's own navigation (which also follows the analog stick) and its A
-- can't move or press anything. Set by the menu before it builds the window. Only before the widget is shown.
U.padCursor = false
local noFocusWarned = false
function U.noFocus(w)
    if not U.padCursor then return end
    if not pcall(function() w.IsFocusable = false end) and not noFocusWarned then
        noFocusWarned = true
        U.log("controller: could not make a control non-focusable (A may act twice)")
    end
end

-- a control that can take the focus (extra: fields merged into the entry)
function U.focusable(group, w, extra)
    local f = extra or {}
    f.w, f.row, f.tab = w, group.row, group.tab
    group.focus[#group.focus + 1] = f
    return f
end

-- ---------------------------------------------------------------- text

function U.setText(tb, s)
    if tb.editing then return end -- never overwrite what the player is typing
    if tb.__text == s then return end
    tb.__text = s
    pcall(function() tb.w:SetText(FText(s)) end)
end

function U.setColor(tb, col)
    if tb.__color == col then return end
    tb.__color = col
    pcall(function() tb.w:SetColorAndOpacity({ SpecifiedColor = C[col], ColorUseRule = 0 }) end)
end

function U.setVisible(entry, on)
    if entry.__shown == on then return end
    entry.__shown = on
    pcall(function() entry.w:SetVisibility(on and U.VISIBLE or U.COLLAPSED) end)
end

-- show / hide any widget (cached in the table `holder` under `key`)
function U.show(holder, key, w, on)
    if holder[key] == on then return end
    holder[key] = on
    pcall(function() w:SetVisibility(on and U.VISIBLE or U.COLLAPSED) end)
end

function U.text(s, size, col, center)
    local w = U.construct("TextBlock")
    local tb = { w = w }
    U.setText(tb, s)
    U.setColor(tb, col or "text")
    pcall(function()
        local f = w.Font
        f.Size = size or 16
        w:SetFont(f)
    end)
    if center then pcall(function() w:SetJustification(JUSTIFY_CENTER) end) end
    return tb
end

-- ---------------------------------------------------------------- layout

function U.sized(child, wd, h)
    local sb = U.construct("SizeBox")
    if wd then sb:SetWidthOverride(wd) end
    if h then sb:SetHeightOverride(h) end
    sb:SetContent(child)
    return sb
end

-- a box that scales its child down (never up) when it doesn't fit the space it gets: a long value in a fixed-width
-- field shrinks instead of running into the buttons beside it. Without a ScaleBox: the child itself.
function U.shrinkToFit(child)
    local ok, sb = pcall(U.construct, "ScaleBox")
    if not ok then return child end
    pcall(function() sb:SetStretch(2) end) -- EStretch::ScaleToFit
    pcall(function() sb:SetStretchDirection(1) end) -- EStretchDirection::DownOnly
    sb:SetContent(child)
    return sb
end

function U.pad(slot, l, t, r, b)
    pcall(function() slot:SetPadding({ Left = l, Top = t, Right = r, Bottom = b }) end)
    return slot
end

function U.vcenter(slot)
    pcall(function() slot:SetVerticalAlignment(2) end) -- VAlign_Center
    return slot
end

function U.fill(slot)
    pcall(function() slot:SetSize({ SizeRule = 1, Value = 1.0 }) end)
    return slot
end

function U.border(color, l, t, r, b)
    local bd = U.construct("Border")
    bd:SetBrushColor(C[color])
    bd:SetPadding({ Left = l or 0.0, Top = t or l or 0.0, Right = r or l or 0.0, Bottom = b or t or l or 0.0 })
    return bd
end

function U.spacer(hbox)
    U.fill(hbox:AddChildToHorizontalBox(U.construct("Spacer")))
end

-- ---------------------------------------------------------------- buttons

-- entry = { w, label, pressed, enabled, onClick, [repeatId, repeatDelta] }, box = its SizeBox
function U.button(group, label, wd, h, onClick, size)
    local b = U.construct("Button")
    U.noFocus(b)
    local t = U.text(label, size or 15, "buttonText", true)
    b:SetContent(t.w)
    local entry = { w = b, label = t, pressed = false, enabled = true, onClick = onClick }
    group.buttons[#group.buttons + 1] = entry
    U.focusable(group, b, { btn = entry })
    return entry, U.sized(b, wd, h or 32)
end

function U.setEnabled(entry, on)
    if entry.enabled == on then return end
    entry.enabled = on
    pcall(function() entry.w:SetIsEnabled(on) end)
end

function U.setButtonColor(entry, col)
    if entry.__color == col then return end
    entry.__color = col
    if entry.__focus then return end -- drawn again when the focus leaves
    pcall(function() entry.w:SetBackgroundColor(C[col]) end)
end

-- the focus highlight of one focus entry (U.focusable)
function U.focusLook(f, on)
    if f.btn then
        f.btn.__focus = on or nil
        pcall(function() f.btn.w:SetBackgroundColor(on and C.focus or C[f.btn.__color or "buttonNormal"]) end)
    elseif f.slider then
        pcall(function() f.w:SetSliderHandleColor(on and C.focus or C.buttonNormal) end)
    end
    if f.row then
        f.row.focused = on
        U.rowLook(f.row)
    end
end

-- a row's background: focused (controller) > hovered (mouse) > normal
function U.rowLook(r)
    local col = r.focused and "rowFocus" or (r.hovered and "rowHover" or "rowNormal")
    if r.__look == col then return end
    r.__look = col
    pcall(function() r.border:SetBrushColor(C[col]) end)
end

-- ---------------------------------------------------------------- rows

-- Border (hover highlight + help) > VerticalBox > [ SizeBox (min. button height, so a row keeps its height when its
-- controls are swapped for the "not used" text) > HorizontalBox, note line (collapsed while empty) ]
function U.row(group, parent, help, withNote, noteIndent)
    local border = U.border("rowNormal", 4.0, 2.0, 4.0, 2.0)
    U.pad(parent:AddChildToVerticalBox(border), 0, 2, 0, 2)
    local inner = U.construct("VerticalBox")
    border:SetContent(inner)
    local hbox = U.construct("HorizontalBox")
    local hsize = U.construct("SizeBox")
    pcall(function() hsize:SetMinDesiredHeight(32) end)
    hsize:SetContent(hbox)
    inner:AddChildToVerticalBox(hsize)
    local r = { border = border, hbox = hbox, help = help, hovered = false }
    if withNote then
        r.note = U.text("", 14, "alarm")
        U.pad(inner:AddChildToVerticalBox(r.note.w), noteIndent or 0, 2, 0, 2)
        r.note.__shown = true
        U.setVisible(r.note, false)
    end
    group.rows[#group.rows + 1] = r
    group.row = r
    return r
end

function U.add(r, w, l)
    local s = r.hbox:AddChildToHorizontalBox(w)
    U.vcenter(s)
    if l then U.pad(s, l, 0, 0, 0) end
    return s
end

function U.label(r, s, wd)
    local t = U.text(s, 16, "text")
    U.add(r, U.sized(t.w, wd, nil))
    return t
end

-- ---------------------------------------------------------------- sliders

-- Slider bar thickness in whole screen pixels at the current scale (otherwise rows at different heights get bars
-- 1 px thicker or thinner: research/modhub/README.md). Set U.screenScale before building.
U.screenScale = 1.0
U.SLIDER_BAR = 3.0
function U.barThickness()
    local px = math.max(2, math.floor(U.SLIDER_BAR * U.screenScale + 0.5))
    return px / U.screenScale
end

-- stepSize: 0 = free (ranges), else the list's step. The step is also what one controller left / right moves; a
-- free slider's mouse drag ignores it (MouseUsesStep off), so 0.05 there only sets the controller speed (tested:
-- research/controller/README.md). No controller lock: left / right move a focused slider without holding A.
U.PAD_STEP = 0.05
function U.slider(stepSize)
    local s = U.construct("Slider")
    U.noFocus(s)
    pcall(function() s:SetMinValue(0.0) end)
    pcall(function() s:SetMaxValue(1.0) end)
    pcall(function() s:SetStepSize(stepSize > 0 and stepSize or U.PAD_STEP) end)
    pcall(function() s.RequiresControllerLock = false end)
    pcall(function() s:SetRequiresControllerLock(false) end)
    -- before the widget is shown (Slate copies these then)
    if stepSize > 0 then pcall(function() s.MouseUsesStep = true end) end
    pcall(function() s.WidgetStyle.BarThickness = U.barThickness() end)
    return s
end

-- ---------------------------------------------------------------- text fields

local styleWarned = false
-- f = { w, editing, typed, cancel } (EditableTextBox, styled before it is shown: Slate copies the style then)
function U.field(group, size, center, hint)
    local w = U.construct("EditableTextBox")
    local failed = {}
    local function try(what, fn)
        if not pcall(fn) then failed[#failed + 1] = what end
    end
    local function slate(col) return { SpecifiedColor = C[col], ColorUseRule = 0 } end
    if center then try("justification", function() w:SetJustification(JUSTIFY_CENTER) end) end
    try("clear focus on commit", function() w.ClearKeyboardFocusOnCommit = true end)
    try("text colour", function() w.WidgetStyle.ForegroundColor = slate("fieldText") end)
    try("focused text colour", function() w.WidgetStyle.FocusedForegroundColor = slate("fieldFocusText") end)
    try("background colour", function() w.WidgetStyle.BackgroundColor = slate("title") end)
    try("normal background", function() w.WidgetStyle.BackgroundImageNormal.TintColor = slate("field") end)
    try("hover background", function() w.WidgetStyle.BackgroundImageHovered.TintColor = slate("fieldHover") end)
    try("focus background", function() w.WidgetStyle.BackgroundImageFocused.TintColor = slate("fieldFocus") end)
    try("font size", function()
        local ok = pcall(function() w.WidgetStyle.TextStyle.Font.Size = size or 17 end)
        if not ok then w.WidgetStyle.Font.Size = size or 17 end
    end)
    if hint then try("hint", function() w:SetHintText(FText(hint)) end) end
    if #failed > 0 and not styleWarned then
        styleWarned = true
        U.log("text field: could not set %s (the field still works)", table.concat(failed, ", "))
    end
    local f = { w = w, editing = false, typed = "", cancel = false }
    group.fields[#group.fields + 1] = f
    U.focusable(group, w, { field = f })
    return f
end

function U.fieldText(f)
    local ok, raw = pcall(function() return f.w:GetText() end)
    if not ok or raw == nil then return nil end
    if type(raw) == "string" then return raw end
    local okS, str = pcall(function() return raw:ToString() end)
    return okS and str or nil
end

function U.focused(f)
    return U.isTrue(function() return f.w:HasKeyboardFocus() end)
end

return U
