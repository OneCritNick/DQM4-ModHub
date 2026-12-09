-- ModHub: the menu. One big mouse window for every registered mod, built at runtime from plain UMG widgets (a
-- UserWidget with our own CanvasPanel; see mh/ui.lua). While it is open the cursor is shown and the input mode is
-- "UI only", so the game ignores mouse and keyboard.
--
-- Layout (base size 1100 x 700, scaled by the Menu size option and clamped to the screen):
--   title                                                          key hint
--   [search mods...]        | mod name + version, description, status line of the mod
--   mod list (ScrollBox):   | Mod active [x]
--     name          state   | Preset [<] name [>] (modified)      Save as [Custom 1] [Custom 2] [Custom 3]
--   ...                     | [tab] [tab] [tab]
--   [Mod Hub settings]      | rows of the open tab (the whole page scrolls)
--   help panel (hovered row / hovered mod's description)
--   [Reset to game values]                                                              [Close]
-- Reset asks first: a question box over the dimmed window ([Reset] [Cancel]; B / Escape = Cancel).
--
-- Rows by kind (mh/model.lua): bool = label [checkbox] on/off; list = label [<] value [>] (or [<] slider [>] value);
-- range = label [<] slider [>] typed value (held [<] [>] repeat, faster the longer they are held); seed = label typed
-- number [New seed]; action = label [button]. An option that is not used right now shows why in place of its
-- controls; a startupOnly option gets the flashing "Restart the game to apply!" line after a change.
-- Typed fields: clicking empties the field (the current value becomes the grey hint), only allowed characters stay,
-- Enter or clicking elsewhere applies, an empty field or Escape keeps the old value.
-- Input: opening flushes the pressed keys, stops the character and ignores move input until the menu closes.
-- Controller (research/controller/README.md), with the hub's pad reader DLL (mh/pad.lua): our own D-pad cursor (the
-- analog stick does nothing). Two places: the mod list (up / down, A opens the mod's page, B closes the menu) and the
-- page (up / down through its rows from "Mod active" to "Reset to game values"; left / right change a value, pick a
-- button of a button row or switch the tab; A ticks / presses; B goes back to the list). LB / RB switch the tab,
-- R1 + L3 closes. Buttons, checkboxes and sliders are non-focusable then, so Slate's own navigation can't move or
-- press anything; a typed field it still reaches is left again (typing needs a keyboard).
-- Without the DLL: Slate's own focus navigation (stick, D-pad, A) with the focus drawn by us; the Close button closes.
local U = require("mh.ui")
local registry = require("mh.registry")
local pad = require("mh.pad")
local C = U.C
local log = U.log
local valid, isTrue = U.valid, U.isTrue

local M = {
    version = "",
    clock = os.clock,                              -- replaced by the simulator
    timer = os.clock,                              -- notice times (seconds; the simulator ties it to frames)
    inBattle = function() return false end,        -- set by main.lua
    hub = nil,                                     -- the hub's own entry (settings page), set by main.lua
    onHubChanged = function() end,                 -- set by main.lua: save + apply the hub settings
    keyName = function(k) return tostring(k) end,  -- set by main.lua
}

local WIN_W, WIN_H, PAD = 1100, 700, 16
local LIST_W, GAP = 300, 12
local TITLE_H, HELP_H, BOTTOM_H = 34, 4 * 19 + 14, 32 -- help: room for four lines at size 14 (three clipped)
local BODY_H = WIN_H - 2 * PAD - TITLE_H - 8 - (HELP_H + 10) - (BOTTOM_H + 10)
local RIGHT_W = WIN_W - 2 * PAD - LIST_W - GAP
local PAGE_W = RIGHT_W - 24 -- room for the scroll bar
-- LABEL_W: "Remove object draw limits" / "Mesh detail (lower = more)" need ~250 px at size 16 (clipped at 250)
local LABEL_W, BTN_W, SLIDER_W, VALUE_W, STEP_VALUE_W, SEED_W = 290, 32, 180, 110, 180, 150
local NOTICE_X, NOTICE_Y = 260, 40
local REPEAT_DELAY, REPEAT_INTERVAL = 0.40, 0.05 -- seconds
local function repeatSteps(n) return n > 60 and 25 or (n > 20 and 5 or 1) end
local RESET_HELP = "Puts every option of this mod back to the game's own values (asks first). Custom slots are kept."
local DEFAULT_HELP = "Point at an option (or move to it with the controller) to see what it does. Pick a mod on the left."
local RESTART_NOTE = "Restart the game to apply!"
local FLASH_FRAMES = 20
local WIDGET_Z, NOTICE_Z = 1200, 1300

local ui = nil
local st = { open = false, pc = nil, frame = 0, ignoringMove = false, selected = nil, flashOn = true,
    listSig = nil, built = nil, focus = nil, focusFrame = -1, hoverHelp = nil, hoverFrame = -1 }

local function entryOf(id)
    if M.hub and id == M.hub.id then return M.hub end
    return registry.entries[id]
end

-- a setting changed in the menu (later = slider drags / held buttons)
local function changedEntry(e, later)
    if e.isHub then
        M.onHubChanged(later)
    else
        registry.changed(e, later)
    end
end

-- ---------------------------------------------------------------- pages

local function addStepper(p, r, valueW, onMinus, onPlus)
    local minus, minusBox = U.button(p.group, "<", BTN_W, 32, onMinus)
    U.add(r, minusBox)
    local value = U.text("", 17, "value", true)
    local vbox = U.sized(U.shrinkToFit(value.w), valueW, nil) -- long values (preset names) shrink to fit
    U.add(r, vbox)
    local plus, plusBox = U.button(p.group, ">", BTN_W, 32, onPlus)
    U.add(r, plusBox)
    return minus, value, plus, { minusBox, vbox, plusBox }
end

local function optionRow(p, d)
    local e, m = p.entry, p.entry.model
    p.group.tab = d.tab
    local r = U.row(p.group, p.tabPages[d.tab], d.help, d.startupOnly, LABEL_W)
    local o = { id = d.id, def = d, tab = d.tab, row = r }
    o.label = U.label(r, d.label, LABEL_W)
    if d.kind == "bool" then
        o.box = U.construct("CheckBox")
        U.noFocus(o.box)
        U.focusable(p.group, o.box)
        o.boxSlot = U.add(r, o.box)
        o.state = U.text("", 15, "hint")
        U.add(r, o.state.w, 10)
        o.controls = { o.box, o.state.w }
    elseif d.kind == "list" and not m:hasSlider(d.id) then
        o.minus, o.value, o.plus, o.controls = addStepper(p, r, STEP_VALUE_W,
            function() if m:step(d.id, -1) then changedEntry(e) end end,
            function() if m:step(d.id, 1) then changedEntry(e) end end)
    elseif d.kind == "list" or d.kind == "range" then
        local minus, minusBox = U.button(p.group, "<", BTN_W, 32, function() if m:step(d.id, -1) then changedEntry(e) end end)
        local plus, plusBox
        o.minus = minus
        U.add(r, minusBox)
        o.slider = U.slider(m:sliderStep(d.id))
        U.focusable(p.group, o.slider, { slider = true })
        local sbox = U.sized(o.slider, SLIDER_W, 28)
        U.pad(U.add(r, sbox), 6, 0, 6, 0)
        plus, plusBox = U.button(p.group, ">", BTN_W, 32, function() if m:step(d.id, 1) then changedEntry(e) end end)
        o.plus = plus
        U.add(r, plusBox)
        local vbox
        if d.kind == "range" then
            -- held [<] [>] repeat (handled in tickButtons); the value is a typed field
            minus.repeatOpt, minus.repeatDelta = o, -1
            plus.repeatOpt, plus.repeatDelta = o, 1
            minus.onClick, plus.onClick = nil, nil
            o.value = U.field(p.group, 17, true)
            o.value.opt = o
            vbox = U.sized(o.value.w, VALUE_W, 30)
        else
            o.value = U.text("", 17, "value", true)
            vbox = U.sized(o.value.w, VALUE_W, nil)
        end
        U.add(r, vbox, 4)
        o.controls = { minusBox, sbox, plusBox, vbox }
    elseif d.kind == "seed" then
        o.value = U.field(p.group, 17, true)
        o.value.opt = o
        local vbox = U.sized(o.value.w, SEED_W, 30)
        U.add(r, vbox)
        local b, box = U.button(p.group, d.button, 120, 32, function()
            m:newSeed(d.id)
            changedEntry(e)
        end)
        o.btn = b
        U.add(r, box, 10)
        o.controls = { vbox, box }
    elseif d.kind == "action" then
        local b, box = U.button(p.group, d.button, 200, 32, function()
            if e.isHub then return end
            registry.sendAction(e, d.id)
            log("%s: action %s", e.name, d.id)
        end)
        o.btn = b
        U.add(r, box)
        o.controls = { box }
    end
    o.reason = U.text("", 14, "hint")
    U.add(r, o.reason.w, 4)
    o.reason.__shown = true
    U.setVisible(o.reason, false)
    p.opts[#p.opts + 1] = o
end

local function buildPage(e)
    local p = { entry = e, group = U.newGroup(), opts = {}, tabs = {}, tabPages = {}, model = e.model, tabOrder = {} }
    p.box = U.construct("VerticalBox")
    U.pad(ui.pageStack:AddChild(p.box), 0, 0, 0, 8)
    local title = U.text(e.name .. ((e.version ~= "") and (" " .. e.version) or ""), 21, "title")
    p.box:AddChildToVerticalBox(title.w)
    if e.description ~= "" then
        local dsc = U.text(e.description, 13, "hint")
        pcall(function() dsc.w:SetAutoWrapText(true) end)
        U.pad(p.box:AddChildToVerticalBox(U.sized(dsc.w, PAGE_W, nil)), 0, 2, 0, 0)
    end
    p.status = U.text("", 13, "hint")
    pcall(function() p.status.w:SetAutoWrapText(true) end)
    U.pad(p.box:AddChildToVerticalBox(U.sized(p.status.w, PAGE_W, nil)), 0, 2, 0, 6)
    p.status.__shown = true
    U.setVisible(p.status, false)

    if not e.model then
        p.error = U.text("", 15, "warn")
        pcall(function() p.error.w:SetAutoWrapText(true) end)
        p.box:AddChildToVerticalBox(U.sized(p.error.w, PAGE_W, nil))
        return p
    end
    local s, m = e.model.schema, e.model

    if not s.noActive then
        local ra = U.row(p.group, p.box, "Off puts everything of this mod back to the game's own behaviour (your settings are kept).")
        p.activeRow = ra
        U.label(ra, "Mod active", LABEL_W)
        p.active = U.construct("CheckBox")
        U.noFocus(p.active)
        U.focusable(p.group, p.active)
        U.add(ra, p.active)
        p.activeText = U.text("", 15, "hint")
        U.add(ra, p.activeText.w, 10)
    end
    if not s.noPresets then
        local rp = U.row(p.group, p.box, "Pick a ready-made setup, or one of your Custom slots. Changing an option afterwards " ..
            "shows \"(modified)\"; save it to a Custom slot to keep it.")
        p.presetRow = rp
        p.presetLabel = U.label(rp, "Preset", LABEL_W)
        p.presetMinus, p.presetValue, p.presetPlus = addStepper(p, rp, STEP_VALUE_W,
            function() if m:stepPreset(-1) then changedEntry(e) end end,
            function() if m:stepPreset(1) then changedEntry(e) end end)
        p.presetNote = U.text("", 13, "hint")
        U.add(rp, p.presetNote.w, 10)
        local rs = U.row(p.group, p.box, "Stores the current options in this Custom slot (overwrites it). Unsaved slots " ..
            "hold the defaults.")
        p.saveRow = rs
        p.saveLabel = U.label(rs, "Save as", LABEL_W)
        p.saves = {}
        for i, slot in ipairs(require("mh.model").CUSTOM) do
            local b, box = U.button(p.group, slot, 100, 32, function()
                m:saveCustom(slot)
                log("%s: saved as %s", e.name, slot)
                changedEntry(e)
            end)
            U.add(rs, box, i > 1 and 6 or 0)
            p.saves[i] = b
        end
    end

    p.group.row = nil
    if #s.tabs > 1 then
        local bar = U.construct("HorizontalBox")
        U.pad(p.box:AddChildToVerticalBox(bar), 0, 10, 0, 4)
        for i, name in ipairs(s.tabs) do
            local b, box = U.button(p.group, name, 110, 32, function()
                m.state.tab = name
                changedEntry(e)
            end)
            U.pad(bar:AddChildToHorizontalBox(box), i > 1 and 6 or 0, 0, 0, 0)
            p.tabs[name] = b
            p.tabOrder[#p.tabOrder + 1] = { name = name, btn = b }
        end
    end
    local pageBorder = U.border("pageBackground", 6.0)
    U.pad(p.box:AddChildToVerticalBox(pageBorder), 0, 4, 0, 0)
    -- a WidgetSwitcher, not collapsed boxes: Slate (global invalidation) kept collapsed rows in its hit test, so
    -- they took the clicks on parts of the buttons over them (research/modhub/README.md, Result 6)
    local stack = U.construct("WidgetSwitcher")
    pageBorder:SetContent(stack)
    p.tabStack = stack
    for _, name in ipairs(s.tabs) do
        local tp = U.construct("VerticalBox")
        stack:AddChild(tp)
        p.tabPages[name] = tp
    end
    for _, d in ipairs(s.options) do optionRow(p, d) end
    p.group.row, p.group.tab = nil, nil

    if e.isHub then
        p.installed = U.text("", 14, "text")
        pcall(function() p.installed.w:SetAutoWrapText(true) end)
        U.pad(p.box:AddChildToVerticalBox(U.sized(p.installed.w, PAGE_W, nil)), 0, 12, 0, 0)
    end
    return p
end

-- "Not used: ... is on" while the mod is active and the option is overridden, else nil
local function reasonOf(m, id, active)
    local off, why = m:isDisabled(id)
    if not (active and off) then return nil end
    return (why:gsub("^%l", string.upper))
end

local function showReason(o, why)
    local off = why ~= nil
    if o.__reasonOff ~= off then
        o.__reasonOff = off
        for _, w in ipairs(o.controls) do
            pcall(function() w:SetVisibility(off and U.COLLAPSED or U.VISIBLE) end)
        end
    end
    U.setVisible(o.reason, off)
    if off then U.setText(o.reason, why) end
end

local function setNote(o, m, active)
    local r = o.row
    if not r.note then return end
    local pending = active and m:pendingRestart(o.id)
    U.setVisible(r.note, pending)
    if pending then
        U.setText(r.note, RESTART_NOTE)
        U.setColor(r.note, st.flashOn and "alarm" or "alarmDim")
    end
end

local function installedText()
    local lines = { "Installed mods:" }
    local list = registry.list()
    if #list == 0 then lines[#lines + 1] = "  none yet (mods register a few frames after the game starts)" end
    for _, e in ipairs(list) do
        local state = registry.stateOf(e)
        lines[#lines + 1] = string.format("  %s %s  -  %s%s", e.name, e.version, state,
            e.error and (": " .. e.error) or "")
    end
    return table.concat(lines, "\n")
end

local function refreshPage(p)
    local e, m = p.entry, p.entry.model
    if m and m.state.active and registry.pausedOnline(e) then
        U.setVisible(p.status, true)
        U.setText(p.status, "Paused: an online screen is open (" .. tostring(registry.online) ..
            "). The game's own values are back until about 10 s after it closes.")
        U.setColor(p.status, "warn")
    elseif e.status and e.status.text ~= "" then
        U.setVisible(p.status, true)
        U.setText(p.status, e.status.text)
        U.setColor(p.status, e.status.level == "ok" and "ok" or (e.status.level == "warn" and "warn" or "hint"))
    else
        U.setVisible(p.status, false)
    end
    if not m then
        U.setText(p.error, "This mod could not be added to the menu: " .. tostring(e.error) ..
            (e.error == "needs a newer Mod Hub" and ". Update Mod Hub." or ". See UE4SS.log."))
        return
    end
    local s = m.schema
    local active = m.state.active
    if p.active then
        if p.activeCheck ~= active then
            p.activeCheck = active
            pcall(function() p.active:SetIsChecked(active) end)
        end
        U.setText(p.activeText, active and "on" or "off - the game's own behaviour")
        U.setColor(p.activeText, active and "ok" or "off")
    end
    if p.presetValue then
        U.setText(p.presetValue, m.state.preset)
        U.setText(p.presetNote, m:isModified() and "(modified)" or "")
        U.setEnabled(p.presetMinus, active and m:canStepPreset(-1))
        U.setEnabled(p.presetPlus, active and m:canStepPreset(1))
        U.setColor(p.presetValue, active and "value" or "disabled")
        U.setColor(p.presetLabel, active and "text" or "disabled")
        for _, b in ipairs(p.saves) do U.setEnabled(b, active) end
        U.setColor(p.saveLabel, active and "text" or "disabled")
    end
    for _, name in ipairs(s.tabs) do
        local open = m.state.tab == name
        if p.tabs[name] then U.setButtonColor(p.tabs[name], open and "tabActive" or "tabNormal") end
        if open and p.__tab ~= name then
            p.__tab = name
            pcall(function() p.tabStack:SetActiveWidget(p.tabPages[name]) end)
        end
    end
    for _, o in ipairs(p.opts) do
        local d = o.def
        local on = active and not m:isDisabled(o.id)
        U.setColor(o.label, on and "text" or "disabled")
        if d.kind == "bool" then
            local v = m:get(o.id) == true
            if o.checked ~= v then
                o.checked = v
                pcall(function() o.box:SetIsChecked(v) end)
            end
            if o.boxOn ~= on then
                o.boxOn = on
                pcall(function() o.box:SetIsEnabled(on) end)
            end
            U.setText(o.state, active and m:display(o.id) or "(mod off)")
            U.setColor(o.state, active and (v and "ok" or "hint") or "disabled")
        elseif d.kind == "action" then
            U.setEnabled(o.btn, on)
        else
            if not (o.value.editing) then U.setText(o.value, m:display(o.id)) end
            U.setColor(o.value, on and "value" or "disabled")
            if o.value.opt then U.setEnabled(o.value, on) end
            if o.minus then
                U.setEnabled(o.minus, on and m:canStep(o.id, -1))
                U.setEnabled(o.plus, on and m:canStep(o.id, 1))
            end
            if o.btn then U.setEnabled(o.btn, on) end
            if o.slider then
                local pos = m:toSlider(o.id)
                if o.pos == nil or math.abs(o.pos - pos) > 1e-6 then
                    o.pos = pos
                    pcall(function() o.slider:SetValue(pos) end)
                end
                if o.sliderOn ~= on then
                    o.sliderOn = on
                    pcall(function() o.slider:SetIsEnabled(on) end)
                end
            end
        end
        showReason(o, reasonOf(m, o.id, active))
        setNote(o, m, active)
    end
    if p.installed then U.setText(p.installed, installedText()) end
end

-- ---------------------------------------------------------------- mod list

local function listItem(e)
    local b = U.construct("Button")
    U.noFocus(b)
    local hb = U.construct("HorizontalBox")
    local cs = b:SetContent(hb)
    -- a button centres its content: fill it, so the name sits left and the state right (they touched in the middle)
    pcall(function() cs:SetHorizontalAlignment(0) end) -- HAlign_Fill
    local name = U.text(e.name, 15, "buttonText")
    -- a name longer than its space would draw over the state: clip it and end it with "..."
    pcall(function() name.w:SetClipping(1) end) -- EWidgetClipping::ClipToBounds
    pcall(function() name.w:SetTextOverflowPolicy(1) end) -- ETextOverflowPolicy::Ellipsis
    U.pad(U.fill(U.vcenter(hb:AddChildToHorizontalBox(name.w))), 4, 0, 0, 0)
    local state = U.text("", 13, "buttonText")
    U.pad(U.vcenter(hb:AddChildToHorizontalBox(state.w)), 10, 0, 4, 0)
    local item = { w = b, name = name, state = state, id = e.id, pressed = false, enabled = true }
    item.onClick = function() M.select(e.id) end
    item.box = U.sized(b, LIST_W - 26, 32)
    ui.root.buttons[#ui.root.buttons + 1] = item
    U.focusable(ui.root, b, { btn = item, item = e.id })
    return item
end

local function matches(e, q)
    if q == "" then return true end
    return e.name:lower():find(q, 1, true) ~= nil or (e.description or ""):lower():find(q, 1, true) ~= nil
end

-- rebuilds the list when mods were added (sorted by name), filters it by the search text
local function refreshList()
    local list = registry.list()
    local ids = {}
    for _, e in ipairs(list) do ids[#ids + 1] = e.id end
    local sig = table.concat(ids, ";")
    if sig ~= st.listSig then
        st.listSig = sig
        pcall(function() ui.listScroll:ClearChildren() end)
        for _, e in ipairs(list) do
            local item = ui.items[e.id]
            if not item then
                item = listItem(e)
                ui.items[e.id] = item
            end
            U.pad(ui.listScroll:AddChild(item.box), 0, 2, 0, 2)
        end
        ui.empty.__shown = nil
    end
    U.setVisible(ui.empty, #list == 0)
    local q = (ui.searchText or ""):lower()
    local shown = 0
    for _, e in ipairs(list) do
        local item = ui.items[e.id]
        local on = matches(e, q)
        if on then shown = shown + 1 end
        U.show(item, "__vis", item.box, on)
        U.setText(item.name, e.name)
        U.setText(item.state, (registry.stateOf(e)))
        U.setButtonColor(item, st.selected == e.id and "modSelected" or "modNormal")
    end
    U.setText(ui.empty, #list == 0 and "No mods registered yet." or "")
    U.setText(ui.noMatch, (#list > 0 and shown == 0) and "No mod matches the search." or "")
    U.setVisible(ui.noMatch, #list > 0 and shown == 0)
    U.setButtonColor(ui.hubButton, st.selected == M.hub.id and "modSelected" or "modNormal")
end

-- ---------------------------------------------------------------- build

local function build(pc, scale, k)
    local wbl = U.obj("/Script/UMG.Default__WidgetBlueprintLibrary")
    local uwc = U.obj("/Script/UMG.UserWidget")
    if not (wbl and uwc) then error("WidgetBlueprintLibrary / UserWidget not found") end
    local w = wbl:Create(pc, uwc, pc)
    if not valid(w) then error("UserWidget could not be created") end
    local tree = w.WidgetTree
    if not valid(tree) then
        tree = StaticConstructObject(U.obj("/Script/UMG.WidgetTree"), w)
        w.WidgetTree = tree
    end
    U.tree = tree
    U.screenScale = scale * k
    -- with the pad reader DLL the menu's own D-pad cursor drives the controller (controls not focusable)
    U.padCursor = pad.hasDll()
    st.padCursor = U.padCursor
    ui = { widget = w, tree = tree, root = U.newGroup(), items = {}, pages = {}, scale = scale, k = k }
    st.listSig = nil

    local canvas = U.construct("CanvasPanel")
    tree.RootWidget = canvas
    local border = U.border("background", PAD, PAD - 4, PAD, PAD - 4)
    -- Overlay: the window, and above it the question layer (collapsed until a question is asked)
    local layers = U.construct("Overlay")
    layers:AddChildToOverlay(border)
    local frame = U.sized(layers, WIN_W, WIN_H)
    local placed = frame
    local okS = pcall(function()
        local sb = U.construct("ScaleBox")
        sb:SetStretch(7) -- EStretch::UserSpecified
        sb:SetUserSpecifiedScale(k)
        sb:SetContent(frame)
        placed = sb
    end)
    local slot = canvas:AddChildToCanvas(placed)
    slot:SetAutoSize(true)
    slot:SetPosition({ X = math.floor((M.lw - WIN_W * k) / 2), Y = math.floor((M.lh - WIN_H * k) / 2) })
    -- for the mouse check in keepAlive: the window on screen (viewport, logical px)
    ui.canvas = canvas
    ui.rect = { x = math.floor((M.lw - WIN_W * k) / 2), y = math.floor((M.lh - WIN_H * k) / 2), w = WIN_W * k, h = WIN_H * k }
    if not okS then
        -- no ScaleBox: scale the window as a render transform (layout unscaled, drawn and hit-tested scaled)
        pcall(function() frame:SetRenderTransformPivot({ X = 0.0, Y = 0.0 }) end)
        pcall(function() frame:SetRenderScale({ X = k, Y = k }) end)
    end
    if not st.loggedScale then
        st.loggedScale = true
        log("menu: UI scale %.3f, menu size x%.2f via %s, screen %.0f x %.0f logical px", scale, k,
            okS and "ScaleBox" or "render scale", M.lw, M.lh)
    end

    local vbox = U.construct("VerticalBox")
    border:SetContent(vbox)

    -- title
    local top = U.construct("HorizontalBox")
    U.pad(vbox:AddChildToVerticalBox(U.sized(top, nil, TITLE_H)), 0, 0, 0, 8)
    U.vcenter(top:AddChildToHorizontalBox(U.text("Mod Hub " .. M.version, 22, "title").w))
    U.spacer(top)
    ui.hint = U.text("", 13, "hint")
    U.vcenter(top:AddChildToHorizontalBox(ui.hint.w))

    -- body: list | page
    local body = U.construct("HorizontalBox")
    vbox:AddChildToVerticalBox(U.sized(body, nil, BODY_H))
    local left = U.construct("VerticalBox")
    local leftBorder = U.border("column", 6.0)
    leftBorder:SetContent(left)
    body:AddChildToHorizontalBox(U.sized(leftBorder, LIST_W, BODY_H))
    ui.search = U.field(ui.root, 16, false, "search mods...")
    left:AddChildToVerticalBox(U.sized(ui.search.w, nil, 32))
    ui.listScroll = U.construct("ScrollBox")
    U.fill(U.pad(left:AddChildToVerticalBox(ui.listScroll), 0, 6, 0, 4))
    ui.empty = U.text("", 13, "hint")
    left:AddChildToVerticalBox(ui.empty.w)
    ui.noMatch = U.text("", 13, "hint")
    left:AddChildToVerticalBox(ui.noMatch.w)
    ui.noMatch.__shown = true
    U.setVisible(ui.noMatch, false)
    local hubItem, hubBox = U.button(ui.root, "Mod Hub settings", LIST_W - 12, 32, function() M.select(M.hub.id) end)
    ui.hubButton = hubItem
    U.pad(left:AddChildToVerticalBox(hubBox), 0, 6, 0, 0)

    ui.pageScroll = U.construct("ScrollBox")
    U.fill(U.pad(body:AddChildToHorizontalBox(ui.pageScroll), GAP, 0, 0, 0))
    ui.pageStack = U.construct("WidgetSwitcher") -- only the shown page is in Slate's hit test (see buildPage)
    ui.pageScroll:AddChild(U.sized(ui.pageStack, PAGE_W, nil))

    -- help panel
    local hb = U.border("helpBackground", 10.0, 6.0, 10.0, 6.0)
    U.pad(vbox:AddChildToVerticalBox(hb), 0, 10, 0, 0)
    ui.help = U.text(DEFAULT_HELP, 14, "help")
    pcall(function() ui.help.w:SetAutoWrapText(true) end)
    hb:SetContent(U.sized(ui.help.w, WIN_W - 2 * PAD - 20, HELP_H - 12))

    -- bottom buttons
    local bottom = U.construct("HorizontalBox")
    U.pad(vbox:AddChildToVerticalBox(bottom), 0, 10, 0, 0)
    local resetBox
    ui.reset, resetBox = U.button(ui.root, "Reset to game values", 220, BOTTOM_H, function()
        local e = entryOf(st.selected)
        if not (e and e.model) then return end
        M.ask("Reset to game values?",
            "Put every option of " .. e.name .. " back to the game's own values (vanilla)? Your Custom slots stay saved.",
            "Reset", function()
                e.model:resetToGame()
                log("%s: reset to the game's values", e.name)
                changedEntry(e)
            end)
    end)
    -- a row-like frame, so the controller cursor shows clearly on it
    local resetFrame = U.border("rowNormal", 4.0, 2.0, 4.0, 2.0)
    resetFrame:SetContent(resetBox)
    bottom:AddChildToHorizontalBox(resetFrame)
    ui.resetRow = { border = resetFrame, help = RESET_HELP }
    U.spacer(bottom)
    local _, closeBox = U.button(ui.root, "Close", 110, BOTTOM_H, function() M.close() end)
    bottom:AddChildToHorizontalBox(closeBox)

    -- the question layer: dims the window (and takes its mouse clicks), a box in the middle
    local dim = U.border("dim", 0.0)
    layers:AddChildToOverlay(dim)
    pcall(function() dim:SetHorizontalAlignment(2) end) -- the box centred (HAlign / VAlign_Center)
    pcall(function() dim:SetVerticalAlignment(2) end)
    local box = U.border("dialog", 26.0, 20.0, 26.0, 20.0)
    dim:SetContent(box)
    local dv = U.construct("VerticalBox")
    box:SetContent(dv)
    local d = { w = dim, open = false, group = U.newGroup(), col = 2, key = nil }
    d.title = U.text("", 21, "title")
    dv:AddChildToVerticalBox(d.title.w)
    d.text = U.text("", 15, "text")
    pcall(function() d.text.w:SetAutoWrapText(true) end)
    U.pad(dv:AddChildToVerticalBox(U.sized(d.text.w, 560, nil)), 0, 10, 0, 18)
    local row = U.construct("HorizontalBox")
    dv:AddChildToVerticalBox(row)
    U.spacer(row)
    local yesBox, noBox
    d.yes, yesBox = U.button(d.group, "", 170, 36, function() M.answer(true) end)
    d.no, noBox = U.button(d.group, "Cancel", 170, 36, function() M.answer(false) end)
    row:AddChildToHorizontalBox(yesBox)
    U.pad(row:AddChildToHorizontalBox(noBox), 12, 0, 0, 0)
    d.buttons = { d.yes, d.no }
    pcall(function() dim:SetVisibility(U.COLLAPSED) end)
    ui.dialog = d

    w:AddToViewport(WIDGET_Z)
    return ui
end

-- the page of the selected mod (built on first use, rebuilt when the mod sent a new schema)
local function currentPage()
    local e = entryOf(st.selected)
    if not e then return nil end
    local p = ui.pages[e.id]
    if p and p.model ~= e.model then
        pcall(function() p.box:RemoveFromParent() end)
        ui.pages[e.id] = nil
        p = nil
    end
    if not p then
        U.tree = ui.tree
        local ok, res = pcall(buildPage, e)
        if not ok then
            log("page of %s could not be built: %s", e.name, tostring(res))
            return nil
        end
        p = res
        ui.pages[e.id] = p
    end
    return p
end

function M.refresh()
    if not ui then return end
    U.setText(ui.hint, M.keyName(M.hub.model:get("menu.key")) .. (pad.dllPresent and ", Escape or B" or " or Escape") ..
        " closes the menu.")
    refreshList()
    local cur = currentPage()
    U.show(ui, "__pagesShown", ui.pageStack, cur ~= nil)
    if cur and ui.__page ~= cur then
        ui.__page = cur
        pcall(function() ui.pageStack:SetActiveWidget(cur.box) end)
    end
    if cur then refreshPage(cur) end
    local e = entryOf(st.selected)
    U.setEnabled(ui.reset, e ~= nil and e.model ~= nil and not e.isHub and e.model.state.active)
end

function M.select(id)
    if st.selected == id then return end
    st.selected = id
    M.hub.model.state.lastMod = id
    M.onHubChanged(true)
    if ui then pcall(function() ui.pageScroll:SetScrollOffset(0.0) end) end
    M.refresh()
end

-- a mod registered or sent a new schema: its page is rebuilt when shown
function M.schemaChanged()
    if st.open then M.refresh() end
end

-- ---------------------------------------------------------------- notice (a small text at the top of the screen)

local toast = nil

local function buildToast(pc)
    local wbl = U.obj("/Script/UMG.Default__WidgetBlueprintLibrary")
    local w = wbl:Create(pc, U.obj("/Script/UMG.UserWidget"), pc)
    if not valid(w) then error("notice widget could not be created") end
    local saveTree = U.tree
    local tree = w.WidgetTree
    if not valid(tree) then
        tree = StaticConstructObject(U.obj("/Script/UMG.WidgetTree"), w)
        w.WidgetTree = tree
    end
    U.tree = tree
    local canvas = U.construct("CanvasPanel")
    tree.RootWidget = canvas
    local border = U.border("background", 16.0, 8.0, 16.0, 8.0)
    local slot = canvas:AddChildToCanvas(border)
    slot:SetPosition({ X = NOTICE_X, Y = NOTICE_Y }) -- right of the battle's round counter (top left)
    slot:SetAutoSize(true)
    local t = U.text("", 16, "value")
    border:SetContent(t.w)
    U.tree = saveTree
    w:AddToViewport(NOTICE_Z)
    pcall(function() w:SetVisibility(U.HIT_TEST_INVISIBLE) end) -- never takes the mouse
    return { widget = w, text = t, hideAt = nil }
end

-- big = the warning look (larger text, warning colour), for messages the player must not miss
function M.notice(msg, seconds, big)
    local pc = M.playerController()
    log("notice: %s", msg)
    if not pc then return end
    if not (toast and valid(toast.widget)) then
        local ok, res = pcall(buildToast, pc)
        if not ok then
            log("notice could not be built: %s", tostring(res))
            return
        end
        toast = res
    end
    U.setText(toast.text, msg)
    if (big == true) ~= (toast.big == true) then
        toast.big = big == true
        U.setColor(toast.text, toast.big and "warn" or "value")
        pcall(function()
            local f = toast.text.w.Font
            f.Size = toast.big and 26 or 16
            toast.text.w:SetFont(f)
        end)
    end
    pcall(function() toast.widget:SetVisibility(U.HIT_TEST_INVISIBLE) end)
    toast.hideAt = M.timer() + (seconds or 3) -- seconds, not frames (the game may run at 140 fps)
end

function M.tickNotice()
    if not toast or not toast.hideAt or M.timer() < toast.hideAt then return end
    toast.hideAt = nil
    if valid(toast.widget) then pcall(function() toast.widget:SetVisibility(U.COLLAPSED) end) end
end

-- ---------------------------------------------------------------- open / close / input

function M.playerController()
    local ok, pcs = pcall(FindAllOf, "PlayerController")
    if not ok or type(pcs) ~= "table" then return nil end
    for _, pc in ipairs(pcs) do
        local okL, isLocal = pcall(function() return pc:IsLocalController() end)
        if valid(pc) and okL and isLocal then return pc end
    end
    return nil
end

local function stopCharacter(pc)
    local okP, pawn = pcall(function() return pc.Pawn end)
    if not (okP and valid(pawn)) then return end
    local okM, mc = pcall(function() return pawn:GetMovementComponent() end)
    if okM and valid(mc) then pcall(function() mc:StopMovementImmediately() end) end
end

local function inputUI(pc)
    local wbl = U.obj("/Script/UMG.Default__WidgetBlueprintLibrary")
    pcall(function() pc.bShowMouseCursor = true end)
    -- bFlushInput = true: releases every key the game thinks is held (e.g. D while walking)
    pcall(function() wbl:SetInputMode_UIOnlyEx(pc, ui.widget, 0, true) end)
    pcall(function() ui.widget:SetKeyboardFocus() end)
    if not st.ignoringMove then
        st.ignoringMove = pcall(function() pc:SetIgnoreMoveInput(true) end)
    end
    stopCharacter(pc)
end

local function inputGame(pc)
    local wbl = U.obj("/Script/UMG.Default__WidgetBlueprintLibrary")
    if st.ignoringMove then
        pcall(function() pc:SetIgnoreMoveInput(false) end) -- balanced with the call in inputUI
        st.ignoringMove = false
    end
    pcall(function() wbl:SetInputMode_GameOnly(pc, true) end)
    pcall(function() pc.bShowMouseCursor = false end)
end

function M.isOpen() return st.open end
M.comboEnabled = function() return true end -- set by main.lua (the hub's "Controller combo" option)

-- the UI scale and the screen in logical px
local function viewport(pc)
    local wll = U.obj("/Script/UMG.Default__WidgetLayoutLibrary")
    local scale, vw, vh = 1.0, 1920, 1080
    if wll then
        local okS, s = pcall(function() return wll:GetViewportScale(pc) end)
        if okS and type(s) == "number" and s > 0.1 and s < 10 then scale = s end
        local okV, v = pcall(function() return wll:GetViewportSize(pc) end)
        if okV and v then
            pcall(function()
                if type(v.X) == "number" and v.X > 100 then vw, vh = v.X, v.Y end
            end)
        end
    end
    return scale, vw / scale, vh / scale
end

-- the Menu size option, limited so the window fits on the screen
local function menuSize(lw, lh)
    local k = tonumber(M.hub.model:get("menu.size")) or 1.4
    local kMax = math.min((lw - 40) / WIN_W, (lh - 40) / WIN_H)
    return math.max(0.5, math.min(k, kMax))
end

-- byPad: opened with the controller combo (the first control gets the focus)
-- set by main.lua after "Delete My Data": the menu doesn't open, the text is shown instead
M.blocked = nil

function M.open(byPad)
    if M.blocked then
        M.notice(M.blocked, 12, true)
        return
    end
    if M.inBattle() then
        M.notice("Mod Hub: the menu can't be opened during a battle.", 3)
        return
    end
    local pc = M.playerController()
    if not pc then
        log("menu: no player controller yet")
        return
    end
    local scale, lw, lh = viewport(pc)
    M.lw, M.lh = lw, lh
    local k = menuSize(lw, lh)
    if ui and valid(ui.widget) and (math.abs(scale - ui.scale) > 1e-3 or math.abs(k - ui.k) > 1e-3) then
        -- resolution or menu size changed: build the window again
        pcall(function() ui.widget:RemoveFromParent() end)
        ui = nil
    end
    if not st.selected then
        local last = M.hub.model.state.lastMod
        st.selected = (last and entryOf(last)) and last or nil
        if not st.selected then
            local list = registry.list()
            st.selected = list[1] and list[1].id or M.hub.id
        end
    end
    if not (ui and valid(ui.widget)) then
        local ok, res = pcall(build, pc, scale, k)
        if not ok then
            log("menu could not be built: %s", tostring(res))
            ui = nil
            return
        end
    else
        pcall(function() ui.widget:AddToViewport(WIDGET_Z) end)
    end
    pcall(function() ui.widget:SetVisibility(U.VISIBLE) end)
    st.open, st.pc, st.lostChecks = true, pc, 0
    M.refresh()
    for _, g in ipairs({ ui.root, (ui.pages[st.selected] or {}).group }) do
        for _, b in ipairs(g.buttons or {}) do b.pressed = false end
    end
    inputUI(pc)
    -- a few frames later: the window has to be laid out before its controls can take the focus
    st.pendingFocus = (byPad and not st.padCursor) and { frames = 3 } or nil
    M.cursorOpen(byPad)
    if st.focus then U.focusLook(st.focus, false) end
    st.focus = nil
end

-- ---------------------------------------------------------------- typed fields

local function finishEdit(p, f)
    f.editing = false
    f.__text = nil -- show the formatted value again
    local o, m = f.opt, p.entry.model
    local v = (not f.cancel) and m:parseTyped(o.id, f.typed) or nil
    f.cancel, f.typed = false, ""
    pcall(function() f.w:SetHintText(FText("")) end)
    if v ~= nil and m:set(o.id, v) then
        changedEntry(p.entry)
    end
    M.refresh()
end

local function tickFields(p)
    local m = p.entry.model
    local active = m.state.active
    for _, f in ipairs(p.group.fields) do
        local o = f.opt
        local focused = U.focused(f)
        if focused and not f.editing then
            if active and not m:isDisabled(o.id) then
                f.editing, f.cancel, f.typed = true, false, ""
                pcall(function() f.w:SetHintText(FText(o.def.kind == "seed" and m:display(o.id) or m:plain(o.id))) end)
                pcall(function() f.w:SetText(FText("")) end)
            end
        elseif f.editing and focused then
            local t = U.fieldText(f)
            if t ~= nil and t ~= f.typed then
                local clean = m:sanitize(o.id, t)
                if clean ~= t then pcall(function() f.w:SetText(FText(clean)) end) end
                f.typed = clean
            end
        elseif f.editing and not focused then
            finishEdit(p, f)
        end
    end
end

local function tickSearch()
    local t = U.fieldText(ui.search)
    if t ~= nil and t ~= ui.searchText then
        ui.searchText = t
        refreshList()
    end
end

function M.isEditing()
    if not (st.open and ui) then return false end
    if U.focused(ui.search) then return true end
    local p = ui.pages[st.selected or ""]
    if p then
        for _, f in ipairs(p.group.fields) do
            if f.editing then return true end
        end
    end
    return false
end

-- Escape while typing: clear the search / drop the typed value. True when Escape was used up.
function M.cancelEdit()
    if not (st.open and ui) then return false end
    if ui.dialog and ui.dialog.open then
        M.answer(false)
        return true
    end
    if U.focused(ui.search) then
        if (ui.searchText or "") ~= "" then
            pcall(function() ui.search.w:SetText(FText("")) end)
        end
        pcall(function() ui.widget:SetKeyboardFocus() end)
        return true
    end
    local p = ui.pages[st.selected or ""]
    if p then
        for _, f in ipairs(p.group.fields) do
            if f.editing then
                f.cancel = true
                pcall(function() ui.widget:SetKeyboardFocus() end)
                return true
            end
        end
    end
    return false
end

function M.close()
    if not st.open then return end
    local p = ui and ui.pages[st.selected or ""]
    if p then
        for _, f in ipairs(p.group.fields) do
            if f.editing then
                f.cancel = true
                finishEdit(p, f)
            end
        end
    end
    if ui and ui.dialog and ui.dialog.open then M.answer(false) end
    registry.flush()
    M.onHubChanged(false)
    st.open = false
    st.pendingFocus = nil
    M.cursorClose()
    if ui and valid(ui.widget) then pcall(function() ui.widget:SetVisibility(U.COLLAPSED) end) end
    if valid(st.pc) then
        inputGame(st.pc)
    else
        st.ignoringMove = false -- the controller is gone (map change): nothing to undo
    end
end

function M.toggle()
    if st.open then M.close() else M.open() end
end

-- true while the mouse is over the window but nothing of the menu is hovered: the game took the input away after
-- the menu opened (seen 2026-12-09 at the title screen after deleting the save data: the game's collapsed
-- W_Dialog_01_C kept the hover, every click went nowhere). Slate marks the whole hit path as hovered, so the root
-- canvas is hovered whenever the mouse is over any part of the window.
local function mouseLost()
    if not (ui and ui.rect and valid(ui.canvas) and valid(st.pc)) then return false end
    local wll = U.obj("/Script/UMG.Default__WidgetLayoutLibrary")
    local ok, x, y = pcall(function()
        local v = wll:GetMousePositionOnViewport(st.pc)
        return v.X, v.Y
    end)
    if not (ok and type(x) == "number" and type(y) == "number") then return false end
    local r = ui.rect
    if x < r.x + 4 or y < r.y + 4 or x > r.x + r.w - 4 or y > r.y + r.h - 4 then return false end
    return not U.isTrue(function() return ui.canvas:IsHovered() end)
end

-- the mouse check, every 30 frames while open: logs once per episode when the mouse stops reaching the menu
-- (nothing a mod can call brings it back: research/modhub/README.md; after "Delete My Data" the hub blocks the menu)
local function checkMouse()
    if not mouseLost() then
        st.lostChecks = 0
        return
    end
    st.lostChecks = (st.lostChecks or 0) + 1
    if st.lostChecks == 2 then
        log("menu: the mouse doesn't reach the menu (the game took the mouse input; a restart fixes it, the controller works)")
    end
end

-- while open, every 30 frames: after a map change the widget may be off the viewport or gone, and the player
-- controller may be new (its input mode is "game" again)
local function keepAlive()
    if not (ui and valid(ui.widget)) then
        ui, st.open, st.ignoringMove = nil, false, false
        M.open()
        return
    end
    local okV, inVp = pcall(function() return ui.widget:IsInViewport() end)
    if okV and inVp == false then pcall(function() ui.widget:AddToViewport(WIDGET_Z) end) end
    local pc = M.playerController()
    if pc and not (valid(st.pc) and st.pc:GetAddress() == pc:GetAddress()) then
        st.pc, st.ignoringMove = pc, false
        inputUI(pc)
    elseif valid(st.pc) then
        local okC, shown = pcall(function() return st.pc.bShowMouseCursor end)
        if okC and shown == false then pcall(function() st.pc.bShowMouseCursor = true end) end
        checkMouse()
    end
end

-- ---------------------------------------------------------------- tick

-- one press / repeat of a range option's [<] [>]: n fine steps, sent like a slider drag
local function stepHeld(p, b, n)
    local m, moved = p.entry.model, false
    for _ = 1, n do
        if not m:step(b.repeatOpt.id, b.repeatDelta) then break end
        moved = true
    end
    if moved then
        changedEntry(p.entry, true)
        refreshPage(p)
    end
end

local function tickButtons(group, p)
    for _, b in ipairs(group.buttons) do
        local pressed = isTrue(function() return b.w:IsPressed() end)
        local hovered = isTrue(function() return b.w:IsHovered() end)
        -- a press that didn't start under the mouse came from the controller (A) or the keyboard: the button has
        -- the focus instead of the mouse
        if pressed and not b.pressed then b.byFocus = not hovered end
        local over = hovered or (b.byFocus and isTrue(function() return b.w:HasKeyboardFocus() end))
        if b.repeatOpt then
            if pressed and not b.pressed and b.enabled then
                b.nextRepeat, b.repeats = M.clock() + REPEAT_DELAY, 0
                stepHeld(p, b, 1)
            elseif pressed and b.pressed and b.enabled and over then
                local t = M.clock()
                local guard = 0
                while t >= b.nextRepeat and guard < 3 and b.enabled do
                    guard = guard + 1
                    b.repeats = b.repeats + 1
                    b.nextRepeat = b.nextRepeat + REPEAT_INTERVAL
                    stepHeld(p, b, repeatSteps(b.repeats))
                end
                if t >= b.nextRepeat then b.nextRepeat = t + REPEAT_INTERVAL end -- a long frame: don't pile up
            end
        elseif b.pressed and not pressed and b.enabled and b.onClick and over then
            b.pressed = false
            local ok, err = pcall(b.onClick)
            if not ok then log("menu action failed: %s", tostring(err)) end
            M.refresh()
            if not st.open then return false end
        end
        b.pressed = pressed
    end
    return true
end

local function tickPage(p)
    local e, m = p.entry, p.entry.model
    if not m then return end
    local active = m.state.active

    -- sliders of the open tab: the user moved one when its value differs from what we last set
    for _, o in ipairs(p.opts) do
        if o.slider and o.tab == m.state.tab and active and not m:isDisabled(o.id) then
            local okV, pos = pcall(function() return o.slider:GetValue() end)
            if okV and type(pos) == "number" and o.pos and math.abs(pos - o.pos) > 1e-4 then
                o.pos = pos -- keep the handle where the user has it (no snapping while dragging)
                if m:set(o.id, m:fromSlider(o.id, pos)) then
                    changedEntry(e, true)
                    refreshPage(p)
                end
            end
        end
    end
    tickFields(p)

    -- checkboxes
    if p.active then
        local c = isTrue(function() return p.active:IsChecked() end)
        if c ~= p.activeCheck then
            p.activeCheck = c
            m:setActive(c)
            log("%s %s", e.name, c and "active" or "switched off")
            changedEntry(e)
            M.refresh()
        end
    end
    for _, o in ipairs(p.opts) do
        if o.box then
            local v = isTrue(function() return o.box:IsChecked() end)
            if v ~= o.checked then
                o.checked = v
                if active and not m:isDisabled(o.id) and m:set(o.id, v) then changedEntry(e) end
                refreshPage(p) -- also puts the box back while it can't be changed
            end
        end
    end

    -- the "restart the game" notes flash
    if st.frame % FLASH_FRAMES == 0 then
        st.flashOn = not st.flashOn
        for _, o in ipairs(p.opts) do
            if o.row.note and o.tab == m.state.tab then setNote(o, m, active) end
        end
    end
end

-- hover: highlight rows and show their help; a hovered mod in the list shows its description
local HUB_HELP = "Mod Hub's own settings: the menu key, the controller combo and the menu size, and the list of " ..
    "installed mods."

-- the help of a focus entry (controller)
local function focusHelp(f)
    if not f then return nil end
    if f.row then return f.row.help end
    if f.item then
        local e = entryOf(f.item)
        if e then return e.name .. ": " .. ((e.description ~= "") and e.description or "no description") end
    end
    if ui and f.btn == ui.hubButton then return HUB_HELP end
    return nil
end

local function tickHover(p)
    local help = nil
    if p then
        for _, r in ipairs(p.group.rows) do
            local h = isTrue(function() return r.border:IsHovered() end)
            if h ~= r.hovered then
                r.hovered = h
                U.rowLook(r)
            end
            if h then help = r.help end
        end
    end
    for id, item in pairs(ui.items) do
        if isTrue(function() return item.w:IsHovered() end) then
            local e = entryOf(id)
            if e then help = e.name .. ": " .. ((e.description ~= "") and e.description or "no description") end
        end
    end
    if isTrue(function() return ui.hubButton.w:IsHovered() end) then help = HUB_HELP end
    -- the mouse or the controller, whichever moved last
    if help ~= st.hoverHelp then st.hoverHelp, st.hoverFrame = help, st.frame end
    local fh = st.padCursor and M.cursorHelp() or focusHelp(st.focus)
    if fh and (help == nil or st.focusFrame > st.hoverFrame) then help = fh end
    U.setText(ui.help, help or DEFAULT_HELP)
end

-- ---------------------------------------------------------------- controller focus

local function hasFocus(f) return isTrue(function() return f.w:HasKeyboardFocus() end) end

local function focusOn(f)
    pcall(function() f.w:SetKeyboardFocus() end)
    if valid(st.pc) then pcall(function() f.w:SetUserFocus(st.pc) end) end
    return hasFocus(f)
end

-- the selected mod in the list (unless tabOnly), else the first control of the page (open tab), else the hub button
local function focusFirst(p, tabOnly)
    if not tabOnly then
        for _, f in ipairs(ui.root.focus) do
            if f.item and f.item == st.selected and focusOn(f) then return true end
        end
    end
    if p then
        local tab = p.model and p.model.state.tab
        for _, f in ipairs(p.group.focus) do
            if not f.field and (f.tab == nil or f.tab == tab) and (not tabOnly or f.tab == tab)
                and focusOn(f) then return true end
        end
    end
    for _, f in ipairs(ui.root.focus) do
        if f.btn == ui.hubButton then return focusOn(f) end
    end
    return false
end

local function scrollTo(f)
    if f.item then
        local item = ui.items[f.item]
        if item then pcall(function() ui.listScroll:ScrollWidgetIntoView(item.box, true, 0, 4.0) end) end
    elseif f.page then
        local target = f.row and f.row.border or f.w
        pcall(function() ui.pageScroll:ScrollWidgetIntoView(target, true, 0, 8.0) end) -- 0 = just into view
    end
end

-- which of our controls has the focus: draw it, scroll to it; skip typed fields with the controller
local function tickFocus(p)
    if st.pendingFocus then
        st.pendingFocus.frames = st.pendingFocus.frames - 1
        if st.pendingFocus.frames <= 0 then
            local tabOnly = st.pendingFocus.tabOnly
            st.pendingFocus = nil
            focusFirst(p, tabOnly)
        end
    end
    local cur = st.focus
    if cur and not hasFocus(cur) then cur = nil end
    local recent = pad.navFrames < 3
    if not cur and (recent or st.frame % (pad.dllPresent and 10 or 3) == 0) then
        if p then
            for _, f in ipairs(p.group.focus) do
                f.page = true
                if hasFocus(f) then
                    cur = f
                    break
                end
            end
        end
        if not cur then
            for _, f in ipairs(ui.root.focus) do
                if hasFocus(f) then
                    cur = f
                    break
                end
            end
        end
    end
    if cur ~= st.focus then
        local prev = st.focus
        if prev then U.focusLook(prev, false) end
        if cur and cur.field and pad.navFrames < 10 and not cur.field.editing then
            -- the controller moved onto a typed field (typing needs a keyboard): back to where it came from
            if prev and focusOn(prev) then cur = prev else cur = nil end
        end
        st.focus = cur
        if cur then
            U.focusLook(cur, true)
            st.focusFrame = st.frame
            scrollTo(cur)
        end
    end
    -- the controller is used but none of our controls has the focus (e.g. after a mouse click on the background)
    if not st.focus and pad.navFrames == 0 and pad.dllPresent and not st.pendingFocus then
        st.pendingFocus = { frames = 1 }
    end
end

-- the next / previous tab of the page (LB / RB, the cursor on the tab row)
local function switchTab(p, dir)
    local m = p.model
    if not (m and #m.schema.tabs > 1) then return false end
    local tabs, i = m.schema.tabs, 1
    for k, name in ipairs(tabs) do
        if name == m.state.tab then i = k end
    end
    m.state.tab = tabs[(i - 1 + dir) % #tabs + 1]
    changedEntry(p.entry)
    M.refresh()
    return true
end

-- ---------------------------------------------------------------- controller cursor (with the pad reader DLL)

local NAV_DELAY, NAV_INTERVAL = 0.35, 0.11 -- held D-pad: first repeat, then every ... seconds
local TAB_HELP = "Left / right (or LB / RB): switch the tab."
local cur = { shown = false, zone = "list", list = 1, page = 1, col = 1, pageId = nil, key = nil, drawn = nil,
    rep = {}, help = nil }

local function clamp(i, n) return math.max(1, math.min(i, math.max(n, 1))) end

-- the list as shown: the mods matching the search, then "Mod Hub settings"
local function listNav()
    local q = (ui.searchText or ""):lower()
    local out = {}
    for _, e in ipairs(registry.list()) do
        local item = ui.items[e.id]
        if item and matches(e, q) then out[#out + 1] = { id = e.id, btn = item } end
    end
    out[#out + 1] = { id = M.hub.id, btn = ui.hubButton, hub = true }
    return out
end

local function listIndexOf(id)
    for i, n in ipairs(listNav()) do
        if n.id == id then return i end
    end
    return 1
end

-- the rows of the page, top to bottom (only the open tab)
local function pageNav(p)
    local out = {}
    local e, m = p.entry, p.entry.model
    if not m then return out end
    if p.active then out[#out + 1] = { kind = "check", row = p.activeRow, isActive = true } end
    if p.presetValue then
        out[#out + 1] = { kind = "step", row = p.presetRow, minus = p.presetMinus, plus = p.presetPlus }
        out[#out + 1] = { kind = "buttons", row = p.saveRow, buttons = p.saves }
    end
    if #p.tabOrder > 1 then out[#out + 1] = { kind = "tabs", tabs = p.tabOrder } end
    for _, o in ipairs(p.opts) do
        if o.tab == m.state.tab then
            if o.def.kind == "bool" then
                out[#out + 1] = { kind = "check", row = o.row, o = o }
            elseif o.minus then
                out[#out + 1] = { kind = "step", row = o.row, minus = o.minus, plus = o.plus }
            elseif o.btn then
                out[#out + 1] = { kind = "button", row = o.row, button = o.btn }
            end
        end
    end
    if not e.isHub then out[#out + 1] = { kind = "button", row = ui.resetRow, button = ui.reset } end
    return out
end

-- the row the cursor is on (and the zone's list)
local function cursorNode(p)
    if cur.zone == "page" then
        local nav = (p and cur.pageId == st.selected) and pageNav(p) or {}
        if #nav > 0 then
            cur.page = clamp(cur.page, #nav)
            return nav[cur.page], nav
        end
        cur.zone = "list"
        cur.list = listIndexOf(st.selected)
    end
    local l = listNav()
    cur.list = clamp(cur.list, #l)
    return l[cur.list], l
end

local function undraw()
    if not cur.drawn then return end
    if cur.drawn.row then
        cur.drawn.row.focused = false
        U.rowLook(cur.drawn.row)
    end
    if cur.drawn.btn then U.focusLook({ btn = cur.drawn.btn }, false) end
    cur.drawn = nil
end

-- draw the cursor (row tint + blue button), scroll it into view, note its help; only when it moved
local function render(p)
    if not (st.padCursor and cur.shown) then
        undraw()
        cur.key, cur.help = nil, nil
        return
    end
    local n = cursorNode(p)
    if not n then return end
    local tab = (p and p.entry.model) and p.entry.model.state.tab or ""
    local btn = nil
    if cur.zone == "list" then
        btn = n.btn
    elseif n.kind == "button" then
        btn = n.button
    elseif n.kind == "buttons" then
        cur.col = clamp(cur.col, #n.buttons)
        btn = n.buttons[cur.col]
    elseif n.kind == "tabs" then
        for _, t in ipairs(n.tabs) do
            if t.name == tab then btn = t.btn end
        end
    end
    local key = table.concat({ cur.zone, cur.zone == "list" and cur.list or cur.page, cur.col, tab,
        tostring(st.selected), tostring(n.row), tostring(btn) }, "|")
    if key == cur.key then return end
    cur.key = key
    undraw()
    cur.drawn = { row = n.row, btn = btn }
    if n.row then
        n.row.focused = true
        U.rowLook(n.row)
    end
    if btn then U.focusLook({ btn = btn }, true) end
    if cur.zone == "list" then
        if n.hub then
            cur.help = HUB_HELP
        else
            local e = entryOf(n.id)
            cur.help = e and (e.name .. ": " .. ((e.description ~= "") and e.description or "no description") ..
                "  (A: its options)") or nil
            local item = ui.items[n.id]
            if item then pcall(function() ui.listScroll:ScrollWidgetIntoView(item.box, true, 0, 4.0) end) end
        end
    else
        cur.help = n.help or (n.kind == "tabs" and TAB_HELP) or (n.row and n.row.help) or nil
        local target = n.row and n.row.border or (btn and btn.w)
        if target and n.button ~= ui.reset then -- Reset sits below the page, nothing to scroll
            pcall(function() ui.pageScroll:ScrollWidgetIntoView(target, true, 0, 8.0) end)
        end
    end
    st.focusFrame = st.frame
end

function M.cursorHelp() return cur.shown and cur.help or nil end

function M.cursorOpen(byPad)
    undraw()
    cur.key, cur.help = nil, nil
    cur.shown = byPad == true and st.padCursor == true
    cur.zone, cur.list, cur.page, cur.col, cur.rep = "list", listIndexOf(st.selected), 1, 1, {}
end

function M.cursorClose()
    undraw()
    cur.key, cur.shown, cur.help = nil, false, nil
end

-- a D-pad direction this frame: nil, or 0 for the press and 1, 2, ... for the repeats while held
local function held(name, delay, interval)
    local t = M.clock()
    if pad.pressed(name) then
        cur.rep[name] = { next = t + delay, n = 0 }
        return 0
    end
    local r = cur.rep[name]
    if not (r and pad.down(name)) then
        cur.rep[name] = nil
        return nil
    end
    if t < r.next then return nil end
    r.n = r.n + 1
    r.next = t + interval
    return r.n
end

local function pressButton(b)
    if not (b and b.enabled and b.onClick) then return end
    local ok, err = pcall(b.onClick)
    if not ok then log("menu action failed: %s", tostring(err)) end
    M.refresh()
end

-- left / right on a row of the page
local function cursorSide(p, n, dir, count)
    if n.kind == "step" then
        local b = dir < 0 and n.minus or n.plus
        if not (b and b.enabled) then return end
        if b.repeatOpt then
            stepHeld(p, b, count == 0 and 1 or repeatSteps(count))
        else
            pressButton(b)
        end
    elseif n.kind == "buttons" then
        cur.col = clamp(cur.col + dir, #n.buttons)
    elseif n.kind == "tabs" then
        switchTab(p, dir)
    end
end

-- A on a row of the page
local function cursorAccept(p, n)
    if n.kind == "check" then
        -- tick the box: tickPage sees the change and applies it (or puts the box back while it can't change)
        if n.isActive then
            local v = p.activeCheck == true
            pcall(function() p.active:SetIsChecked(not v) end)
        elseif n.o.boxOn ~= false then
            pcall(function() n.o.box:SetIsChecked(not n.o.checked) end)
        end
    elseif n.kind == "button" then
        pressButton(n.button)
    elseif n.kind == "buttons" then
        pressButton(n.buttons[clamp(cur.col, #n.buttons)])
    end
end

-- the D-pad and A (B / LB / RB / R1 + L3: tickPad)
local function tickCursor(p)
    local up, down = held("dup", NAV_DELAY, NAV_INTERVAL), held("ddown", NAV_DELAY, NAV_INTERVAL)
    local n0 = cur.shown and cursorNode(p) or nil
    local fast = cur.zone == "page" and n0 and n0.kind == "step" and n0.minus and n0.minus.repeatOpt
    local delay, interval = fast and REPEAT_DELAY or NAV_DELAY, fast and REPEAT_INTERVAL or NAV_INTERVAL
    local left, right = held("dleft", delay, interval), held("dright", delay, interval)
    local accept = pad.pressed("a")
    if not cur.shown then
        -- opened with the keyboard: the first D-pad / A press shows the cursor on the selected mod
        if up or down or left or right or accept then
            cur.shown = true
            cur.zone, cur.list = "list", listIndexOf(st.selected)
        end
        return
    end
    local n, nav = cursorNode(p)
    if not n then return end
    if up or down then
        local d = up and -1 or 1
        if cur.zone == "list" then
            cur.list = clamp(cur.list + d, #nav)
        else
            cur.page = clamp(cur.page + d, #nav)
            cur.col = 1
        end
        return
    end
    if cur.zone == "list" then
        if accept then
            -- open the mod's page, the cursor on its first row ("Mod active")
            if n.id ~= st.selected then M.select(n.id) end
            local pg = ui.pages[st.selected or ""]
            if pg and #pageNav(pg) > 0 then
                cur.zone, cur.page, cur.col, cur.pageId = "page", 1, 1, st.selected
                pcall(function() ui.pageScroll:SetScrollOffset(0.0) end)
            end
        end
        return
    end
    if left or right then
        cursorSide(p, n, left and -1 or 1, left or right)
    elseif accept then
        cursorAccept(p, n)
    end
end

-- B: leaves a typed field, else goes from a page back to the mod list, else closes. R1 + L3 closes, LB / RB switch
-- the tab. False when the menu closed.
local function tickPad(p)
    if pad.released("b") then
        pad.consume()
        if M.cancelEdit() then return true end
        if st.padCursor and cur.shown and cur.zone == "page" then
            cur.zone, cur.list = "list", listIndexOf(st.selected)
            return true
        end
        M.close()
        return st.open
    end
    if M.comboEnabled() and pad.comboPressed() then
        M.close()
        pad.consume()
        return false
    end
    local dir = pad.pressed("rb") and 1 or (pad.pressed("lb") and -1 or 0)
    if dir ~= 0 and p and switchTab(p, dir) then
        if not st.padCursor then
            st.pendingFocus = { frames = 2, tabOnly = true }
        elseif cur.zone == "page" then
            -- the cursor was maybe on a row of the old tab: put it on the tab row
            for i, n in ipairs(pageNav(p)) do
                if n.kind == "tabs" and cur.page > i then cur.page = i end
            end
        end
    end
    return true
end

-- ---------------------------------------------------------------- question box (M.ask)

local function drawDialog()
    local d = ui.dialog
    local key = (st.padCursor and cur.shown) and d.col or 0
    if key == d.key then return end
    d.key = key
    for i, b in ipairs(d.buttons) do U.focusLook({ btn = b }, i == key) end
end

-- ask a yes / cancel question over the window; onYes runs on yes. The cursor starts on Cancel.
function M.ask(title, text, yesLabel, onYes)
    local d = ui and ui.dialog
    if not d then return end
    U.setText(d.title, title)
    U.setText(d.text, text)
    U.setText(d.yes.label, yesLabel)
    d.onYes, d.open, d.col, d.key = onYes, true, 2, nil
    for _, b in ipairs(d.buttons) do b.pressed = false end
    pcall(function() d.w:SetVisibility(U.VISIBLE) end)
    if not st.padCursor then pcall(function() d.no.w:SetKeyboardFocus() end) end -- Slate focus path
    drawDialog()
    log("question: %s", title)
end

function M.answer(yes)
    local d = ui and ui.dialog
    if not (d and d.open) then return end
    d.open = false
    for _, b in ipairs(d.buttons) do U.focusLook({ btn = b }, false) end
    pcall(function() d.w:SetVisibility(U.COLLAPSED) end)
    local f = d.onYes
    d.onYes = nil
    if yes and f then
        local ok, err = pcall(f)
        if not ok then log("menu action failed: %s", tostring(err)) end
    end
    if not st.padCursor and ui.reset then pcall(function() ui.reset.w:SetKeyboardFocus() end) end
    M.refresh()
end

-- while the question is open: left / right pick, A presses, B (or Escape) = Cancel, R1 + L3 closes the menu
local function tickDialog()
    local d = ui.dialog
    if pad.released("b") then
        pad.consume()
        M.answer(false)
        return
    end
    if M.comboEnabled() and pad.comboPressed() then
        M.close()
        pad.consume()
        return
    end
    if st.padCursor then
        local l, r, a = pad.pressed("dleft"), pad.pressed("dright"), pad.pressed("a")
        if (l or r or a) and not cur.shown then
            cur.shown = true -- the first press only shows the cursor
        elseif l or r then
            d.col = l and 1 or 2
        elseif a then
            local b = d.buttons[d.col]
            if b and b.onClick then b.onClick() end
            return
        end
    end
    if not tickButtons(d.group, nil) then return end
    if d.open then drawDialog() end
end

-- with the cursor: a typed field that Slate's navigation (D-pad / stick) moved the focus into is left again
local function leaveFields(p)
    if pad.navFrames >= 10 then return end
    local fields = { ui.search }
    if p then
        for _, f in ipairs(p.group.fields) do fields[#fields + 1] = f end
    end
    for _, f in ipairs(fields) do
        if not f.editing and U.focused(f) then
            pcall(function() ui.widget:SetKeyboardFocus() end)
            return
        end
    end
end

-- every frame (main.lua)
function M.tick()
    if not st.open then return end
    if not (ui and valid(ui.widget)) then
        keepAlive()
        return
    end
    st.frame = st.frame + 1
    local p = ui.pages[st.selected or ""]
    if ui.dialog.open then
        tickDialog()
        return
    end
    if not tickPad(p) then return end
    p = ui.pages[st.selected or ""]
    if st.padCursor then
        tickCursor(p)
        p = ui.pages[st.selected or ""] -- A in the list may have selected another mod
        leaveFields(p)
    else
        tickFocus(p)
    end
    if not tickButtons(ui.root, p) then return end
    p = ui.pages[st.selected or ""] -- a click may have selected another mod
    if p then
        if not tickButtons(p.group, p) then return end
        tickPage(p)
    end
    tickSearch()
    if not st.open then return end
    render(p)
    tickHover(p)
    if st.frame % 30 == 0 then
        refreshList()
        if p then refreshPage(p) end -- status lines, mod states
        keepAlive()
    end
end

-- ---------------------------------------------------------------- diagnostics (Ctrl+F9 while the menu is open)

-- Research (tab buttons sometimes not clickable, or only their lower half, 2026-12-09): logs what is under the mouse.
-- Slate marks every widget on the hit path as hovered, so the deepest hovered widget of the menu is what takes the
-- click; any other hovered widget of the game (a HUD widget above the menu) is listed too.
local VIS_NAMES = { [0] = "Visible", [1] = "Collapsed", [2] = "Hidden", [3] = "HitTestInvisible", [4] = "SelfHitTestInvisible" }
local function addrOf(w)
    local ok, a = pcall(function() return w:GetAddress() end)
    return ok and a or nil
end
local function classOf(w)
    local ok, c = pcall(function() return w:GetClass():GetFName():ToString() end)
    return ok and c or "?"
end
local function visOf(w)
    local ok, v = pcall(function() return w:GetVisibility() end)
    return ok and (VIS_NAMES[v] or tostring(v)) or "?"
end

function M.debugHover()
    if not (st.open and ui and valid(ui.widget)) then
        log("hover dump: open the menu first, point at the spot, then press Ctrl+F9")
        return
    end
    local known = {}
    local function name(w, text) local a = addrOf(w); if a then known[a] = text end end
    for id, p in pairs(ui.pages) do
        for tab, b in pairs(p.tabs or {}) do
            name(b.w, string.format("%s: tab button '%s'", id, tab))
            if b.box then name(b.box, string.format("%s: tab button '%s' (SizeBox)", id, tab)) end
        end
        for i, r in ipairs((p.group and p.group.rows) or {}) do
            name(r.border, string.format("%s: row %d%s", id, i, r.help and (" [" .. r.help:sub(1, 30) .. "]") or ""))
        end
        if p.box then name(p.box, id .. ": page") end
        if p.status then name(p.status.w, id .. ": status line") end
        if p.presetNote then name(p.presetNote.w, id .. ": preset note") end
    end
    if ui.pageScroll then name(ui.pageScroll, "page ScrollBox") end
    if ui.listScroll then name(ui.listScroll, "mod list ScrollBox") end

    local pc = st.pc
    local okM, mp = pcall(function()
        local lib = StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary")
        local v = lib:GetMousePositionOnViewport(pc)
        return string.format("%.0f, %.0f", v.X, v.Y)
    end)
    local okS, so = pcall(function() return ui.pageScroll:GetScrollOffset() end)
    log("hover dump: mouse %s (viewport, logical px), menu Z %d, page scrolled %s, selected %s, tab %s",
        okM and mp or "?", WIDGET_Z, (okS and type(so) == "number") and string.format("%.0f", so) or "?", tostring(st.selected),
        tostring((entryOf(st.selected) and entryOf(st.selected).model and entryOf(st.selected).model.state.tab) or "-"))

    -- the menu's own tree: every hovered widget, outermost first (the last line takes the click)
    local count, hovered = 0, 0
    local function walk(w, depth, path)
        if depth > 60 or not valid(w) then return end
        count = count + 1
        if isTrue(function() return w:IsHovered() end) then
            hovered = hovered + 1
            local k = known[addrOf(w)]
            log("  menu %s %s (%s)%s", path, classOf(w), visOf(w), k and (" = " .. k) or "")
        end
        local okN, n = pcall(function() return w:GetChildrenCount() end)
        if okN and type(n) == "number" then
            for i = 0, n - 1 do
                local okC, c = pcall(function() return w:GetChildAt(i) end)
                if okC and c then walk(c, depth + 1, path .. "/" .. i) end
            end
        end
    end
    local okR, root = pcall(function() return ui.tree.RootWidget end)
    if okR and root then walk(root, 0, "r") end
    log("  menu: %d widgets walked, %d hovered%s", count, hovered,
        hovered == 0 and " (nothing of the menu is under the mouse: something else takes it)" or "")
    log("  mouse lost (over the window, menu not hovered): %s, menu focus: %s / descendants %s, cursor shown %s",
        tostring(mouseLost()), tostring(isTrue(function() return ui.widget:HasKeyboardFocus() end)),
        tostring(isTrue(function() return ui.widget:HasFocusedDescendants() end)),
        tostring(isTrue(function() return st.pc.bShowMouseCursor end)))

    -- inside a hovered game widget: every descendant that is hovered, holds the mouse capture or has the keyboard focus
    -- (with a mouse capture Slate keeps only the captor's path hovered: the captor is the deepest hovered widget)
    local function nameOf(w)
        local ok, n = pcall(function() return w:GetFName():ToString() end)
        return ok and n or "?"
    end
    local function inside(top)
        local seen = 0
        local function walkIn(w, depth, path)
            if depth > 40 or seen > 400 or not valid(w) then return end
            seen = seen + 1
            local hov = isTrue(function() return w:IsHovered() end)
            local cap = isTrue(function() return w:HasMouseCapture() end)
            local foc = isTrue(function() return w:HasKeyboardFocus() end)
            if depth > 0 and (hov or cap or foc) then
                log("    %s %s %s (%s, enabled %s)%s%s%s", path, classOf(w), nameOf(w), visOf(w),
                    tostring(isTrue(function() return w:GetIsEnabled() end)), hov and " hovered" or "",
                    cap and " MOUSE CAPTURE" or "", foc and " keyboard focus" or "")
            end
            local okT, tree = pcall(function() return w.WidgetTree end)
            if okT and valid(tree) then
                local okR, r = pcall(function() return tree.RootWidget end)
                if okR and valid(r) then walkIn(r, depth + 1, path .. "/t") end
            end
            local okN, n = pcall(function() return w:GetChildrenCount() end)
            if okN and type(n) == "number" then
                for i = 0, n - 1 do
                    local okC, c = pcall(function() return w:GetChildAt(i) end)
                    if okC and c then walkIn(c, depth + 1, path .. "/" .. i) end
                end
            end
        end
        walkIn(top, 0, "d")
        log("    (%d widgets inside walked)", seen)
    end

    -- every other user widget under the mouse (the game's HUD, other mods)
    local mine = addrOf(ui.widget)
    local okA, all = pcall(FindAllOf, "UserWidget")
    local others = 0
    if okA and type(all) == "table" then
        for _, w in ipairs(all) do
            if valid(w) and addrOf(w) ~= mine and isTrue(function() return w:IsHovered() end) then
                others = others + 1
                local okF, full = pcall(function() return w:GetFullName() end)
                log("  other: %s (%s, in viewport %s, mouse capture %s)", okF and tostring(full):sub(1, 160) or classOf(w),
                    visOf(w), tostring(isTrue(function() return w:IsInViewport() end)),
                    tostring(isTrue(function() return w:HasMouseCapture() end)))
                inside(w)
            end
        end
    end
    log("  other widgets hovered: %d (of %d user widgets)", others, okA and type(all) == "table" and #all or -1)
    -- any user widget (not the menu) holding the mouse capture or the keyboard focus itself
    local holders = 0
    if okA and type(all) == "table" then
        for _, w in ipairs(all) do
            if holders < 10 and valid(w) and addrOf(w) ~= mine then
                local cap = isTrue(function() return w:HasMouseCapture() end)
                local foc = isTrue(function() return w:HasKeyboardFocus() end)
                if cap or foc then
                    holders = holders + 1
                    local okF, full = pcall(function() return w:GetFullName() end)
                    log("  holder: %s (%s)%s%s", okF and tostring(full):sub(1, 160) or classOf(w), visOf(w),
                        cap and " MOUSE CAPTURE" or "", foc and " keyboard focus" or "")
                end
            end
        end
    end
    log("  user widgets with the mouse capture or keyboard focus: %d", holders)
end

return M
