--[[
Mod Hub: one in-game settings menu for every mod that supports it (Graphics Settings Suite, Gameplay Tweaks,
Randomizer, ...), for the Dragon Quest Monsters: The Withered World demo.

  F4       open / close the menu (changeable on the "Mod Hub settings" page); Escape closes it too
           (Escape while typing in a field only leaves the field)
  R1 + L3  (controller: hold R1, click the left stick) open / close the menu (can be switched off)
           In the menu (D-pad only): up / down through the mod list, A opens a mod's settings, up / down / left /
           right / A there, B back to the list, B in the list closes; LB / RB switch the tab. Needs the hub's pad
           reader dlls/main.dll (without it: the game's own focus navigation and the Close button)

Online guard (mh/online.lua): while an online screen of the game is open (Online Hub, co-op, friend / ranked match,
online opponents / shop) every mod gets "inactive" (the game's own values), ~10 s after the last one they run again.
Mods that only change visuals (schema `onlineSafe = true`) pause too unless "Pause visual mods too" is off. Both are
switchable on the hub's settings page.

The mods stay separate UE4SS mods. They register their options with the hub through UE4SS shared variables
(Scripts/modhub/client.lua, protocol in Scripts/mh/sv.lua) and get their values back; the hub draws the menu and
stores every setting in settings/<ModId>.lua (its own in settings/ModHub.lua).
]]

local VERSION = "1.3.2"

-- UE4SS puts the absolute Scripts path into package.path, but Lua can't open the game folder's full-width "４":
-- relative paths (the working directory is Binaries/Win64) avoid that.
for _, dir in ipairs({ "ue4ss/Mods/ModHub/Scripts/", "Mods/ModHub/Scripts/" }) do
    package.path = dir .. "?.lua;" .. package.path
end

local model = require("mh.model")
local store = require("mh.store")
local registry = require("mh.registry")
local menu = require("mh.menu")
local battle = require("mh.battle")
local pad = require("mh.pad")
local online = require("mh.online")
local savewatch = require("mh.savewatch")
local valid = require("mh.ui").valid

local function log(f, ...) print(string.format("[ModHub] " .. f .. "\n", ...)) end

local modDir = nil
for _, d in ipairs({ "ue4ss/Mods/ModHub/", "Mods/ModHub/" }) do
    local f = io.open(d .. "Scripts/main.lua", "r")
    if f then
        f:close()
        modDir = d
        break
    end
end
modDir = modDir or "ue4ss/Mods/ModHub/"
registry.dir = modDir

-- ---------------------------------------------------------------- the hub's own settings (a page like a mod's)

local KEYS = { "F1", "F2", "F3", "F4", "F5", "F6", "F7", "F8", "F9", "F10", "F11", "INS", "HOME", "END", "PAGE_UP",
    "PAGE_DOWN", "PAUSE", "NUM_ZERO", "NUM_ONE", "NUM_TWO", "NUM_THREE", "NUM_FOUR", "NUM_FIVE", "NUM_SIX",
    "NUM_SEVEN", "NUM_EIGHT", "NUM_NINE" }
local KEY_NAMES = { INS = "Insert", HOME = "Home", END = "End", PAGE_UP = "Page Up", PAGE_DOWN = "Page Down",
    PAUSE = "Pause", NUM_ZERO = "Numpad 0", NUM_ONE = "Numpad 1", NUM_TWO = "Numpad 2", NUM_THREE = "Numpad 3",
    NUM_FOUR = "Numpad 4", NUM_FIVE = "Numpad 5", NUM_SIX = "Numpad 6", NUM_SEVEN = "Numpad 7", NUM_EIGHT = "Numpad 8",
    NUM_NINE = "Numpad 9" }
-- only keys this UE4SS build knows (UE4SS can't unregister a keybind: every possible menu key is registered once
-- below and only the chosen one reacts)
local available = {}
for _, k in ipairs(KEYS) do
    if Key[k] ~= nil then available[#available + 1] = k end
end

local hubSchema = model.check({
    protocol = 1, id = "ModHub", name = "Mod Hub", version = VERSION, noActive = true, noPresets = true,
    description = "The settings menu for all supporting mods. Install the mods you want; each one shows up in the list.",
    tabs = { "Settings" },
    options = {
        { id = "menu.key", label = "Menu key", kind = "list", values = available, default = "F4", names = KEY_NAMES,
          help = "The key that opens and closes this menu (Escape closes it too). Works right away." },
        { id = "pad.combo", label = "Controller: R1 + L3", kind = "bool", default = true,
          help = "Hold R1 and click the left stick to open and close this menu. In the menu (D-pad): A opens a " ..
              "mod's settings, B goes back to the list and closes the menu from there, LB / RB switch the tab. " ..
              "Off: the controller can't open the menu." },
        { id = "online.guard", label = "Pause mods online", kind = "bool", default = true,
          help = "While an online screen is open (Online Hub, co-op, friend or ranked match, online opponents, online " ..
              "shop) the mods are paused and the game's own values are back; about 10 s after it closes they run " ..
              "again. Mods are made for offline play: leave this on." },
        { id = "online.visual", label = "Pause visual mods too", kind = "bool", default = true,
          disabledBy = "online.guard", disabledIf = false,
          help = "On: mods that only change the picture or show extra information (Graphics Settings Suite, Metal " ..
              "Detector) pause online too, so the game runs fully unmodded. Off: those keep running online; mods " ..
              "that change gameplay always pause." },
        { id = "menu.size", label = "Menu size", kind = "list", slider = true, default = 1.4, fmt = { "pct", scale = 100 },
          values = { 1.0, 1.1, 1.2, 1.3, 1.4, 1.5, 1.6, 1.7, 1.8, 1.9, 2.0 },
          help = "How big the menu is drawn (it never gets bigger than the screen). Applies the next time the menu opens." },
    },
})
local HUB_FILE = modDir .. "settings/ModHub.lua"
local HUB_HEADER = "-- Mod Hub's own settings, written by the in-game menu.\n" ..
    "-- [\"menu.key\"]: F1 ... F11, INS, HOME, END, PAGE_UP, PAGE_DOWN, PAUSE, NUM_ZERO ... NUM_NINE.\n" ..
    "-- [\"pad.combo\"]: true = R1 + L3 on a controller opens the menu.\n" ..
    "-- [\"online.guard\"]: true = mods pause while an online screen is open (recommended).\n" ..
    "-- [\"online.visual\"]: true = visual-only mods pause online too; false = they keep running online.\n"
local hubData = store.loadFile(HUB_FILE) or store.loadFile(modDir .. "ModHub.settings.lua")
local hub = { id = "ModHub", isHub = true, name = "Mod Hub", version = VERSION, description = hubSchema.description,
    model = model.new(hubSchema, hubData) }
hub.model.state.lastMod = hubData and type(hubData.lastMod) == "string" and hubData.lastMod or nil

local hubSaveAt = nil
local function saveHub()
    local data = hub.model:dump()
    data.lastMod = hub.model.state.lastMod
    if not store.saveFile(HUB_FILE, HUB_HEADER, data) then
        store.saveFile(modDir .. "ModHub.settings.lua", HUB_HEADER, data)
    end
end

menu.version = VERSION
menu.hub = hub
menu.keyName = function(k) return KEY_NAMES[k] or tostring(k) end
menu.onHubChanged = function(later)
    if later then
        hubSaveAt = hubSaveAt or 30
    else
        hubSaveAt = nil
        saveHub()
    end
end
if not hubData then saveHub() end

log("v%s loaded (%s). Press %s for the menu.", VERSION, modDir, menu.keyName(hub.model:get("menu.key")))

-- ---------------------------------------------------------------- wiring

registry.onSchema = function() menu.schemaChanged() end
registry.onNotice = function(_, text, seconds) menu.notice(text, seconds) end

menu.inBattle = function() return battle.check(menu.playerController, "menu key") end
menu.comboEnabled = function() return hub.model:get("pad.combo") ~= false end
battle.onBattleStart(function()
    if menu.isOpen() then
        menu.close()
        menu.notice("Mod Hub closed: a battle started.", 3)
    end
end)

for _, k in ipairs(available) do
    RegisterKeyBind(Key[k], function()
        ExecuteInGameThread(function()
            if k ~= hub.model:get("menu.key") then return end
            if menu.isEditing() then return end -- e.g. a numpad menu key typed into a field
            local ok, err = pcall(menu.toggle)
            if not ok then log("menu error: %s", tostring(err)) end
        end)
    end)
end
-- diagnostics: Ctrl+F9 while the menu is open logs what is under the mouse (research: tab buttons not clickable)
pcall(function()
    RegisterKeyBind(Key.F9, { ModifierKey.CONTROL }, function()
        ExecuteInGameThread(function()
            local ok, err = pcall(menu.debugHover)
            if not ok then log("hover dump error: %s", tostring(err)) end
        end)
    end)
end)
RegisterKeyBind(Key.ESCAPE, function()
    ExecuteInGameThread(function()
        if not menu.isOpen() then return end
        local ok, used = pcall(menu.cancelEdit)
        if ok and used then return end
        pcall(menu.close)
    end)
end)

local errors = 0
local function guarded(what, fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then
        errors = errors + 1
        if errors <= 20 or errors % 1000 == 0 then log("%s error #%d: %s", what, errors, tostring(err)) end
    end
end

-- controller: polled every frame; while the menu is closed the player controller is read too (cached, looked up
-- again every 120 frames)
local padPc, padPcAge = nil, 0
local function padPoll()
    local pc = nil
    if not menu.isOpen() and menu.comboEnabled() then
        padPcAge = padPcAge - 1
        if padPcAge <= 0 or not valid(padPc) then
            padPc, padPcAge = menu.playerController(), 120
        end
        pc = padPc
    end
    pad.poll(pc, pc ~= nil)
end

-- the online guard: widget classes checked every few frames; a switch republishes every mod's values
local function onlineTick()
    local changed = registry.setPauseAll(hub.model:get("online.visual") ~= false)
    if #changed > 0 then
        log("online: visual mods %s (%s)", registry.pauseAll and "paused too" or "run again", table.concat(changed, ", "))
    end
    if hub.model:get("online.guard") == false then
        if online.reset() then
            registry.setOnline(nil)
            log("online guard switched off: the mods run again")
        end
        return
    end
    if not online.tick() then return end
    if online.paused() then
        local names = registry.setOnline(online.reason())
        log("online screen open (%s): mods paused, the game's own values are back (%s)", tostring(online.reason()),
            #names > 0 and table.concat(names, ", ") or "no mod was switched on")
        if #names > 0 then menu.notice("Online screen: mods paused (" .. table.concat(names, ", ") .. ").", 4) end
    else
        local names = registry.setOnline(nil)
        log("no online screen for a while: the mods run again (%s)", #names > 0 and table.concat(names, ", ") or "none switched on")
        if #names > 0 then menu.notice("Mods active again: " .. table.concat(names, ", ") .. ".", 3) end
    end
end

-- after menu.tick (which closes on the combo while open), so one press doesn't close and open again
local function padOpen()
    if menu.isOpen() or not menu.comboEnabled() or not pad.comboPressed() then return end
    log("controller combo R1 + L3: opening the menu")
    menu.open(true)
end

-- "Delete My Data" breaks the game's mouse input until a restart (mh/savewatch.lua): close and block the menu
local DELETED_TEXT = "Mod Hub: the game data was deleted.\nPlease close the game and start it again to use Mod Hub again."
local function saveWatchTick()
    if not savewatch.tick(menu.timer) then return end
    log("save data deleted (%s): the menu is blocked until the game is restarted", tostring(savewatch.why))
    if menu.isOpen() then menu.close() end
    menu.blocked = DELETED_TEXT
    menu.notice(DELETED_TEXT, 20, true)
end

local function tick()
    guarded("registry", registry.tick)
    guarded("battle check", battle.tick, menu.playerController)
    guarded("online guard", onlineTick)
    guarded("controller", padPoll)
    guarded("menu", menu.tick)
    guarded("controller combo", padOpen)
    guarded("notice", menu.tickNotice)
    guarded("save watch", saveWatchTick)
    if hubSaveAt then
        hubSaveAt = hubSaveAt - 1
        if hubSaveAt <= 0 then
            hubSaveAt = nil
            saveHub()
        end
    end
end

pcall(savewatch.install)

if EngineTickAvailable then
    LoopInGameThreadAfterFrames(1, function() tick(); return false end)
else
    LoopInGameThreadWithDelay(10, function() tick(); return false end)
end
