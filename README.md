# Mod Hub 1.1.0

One in-game settings menu for every supporting mod of **DRAGON QUEST MONSTERS: The Withered World (demo, PC)**:
Graphics Settings Suite, Gameplay Tweaks, Randomizer, and whatever comes next. One key, one window, a searchable list
of the installed mods. The mods need it: install Mod Hub plus the mods you want.

Requires **UE4SS v4.0.0**. Please play offline while using mods.

## For players

| Key | Action |
|---|---|
| F4 | Open / close the menu (changeable: **Mod Hub settings** at the bottom of the mod list) |
| Escape | Leave a text field (first press), close the menu |
| R1 + L3 | Controller: hold R1 (right bumper) and click the left stick: open / close the menu (can be switched off) |
| D-pad up / down | Controller: move through the mod list, or through the open mod's settings (the analog stick does nothing) |
| A | Controller: in the list, open the mod's settings (cursor on **Mod active**); in the settings, tick / press |
| D-pad left / right | Controller: change the value, pick a button (Save as), switch the tab |
| B | Controller: from the settings back to the mod list; in the list, close the menu |
| LB / RB | Controller: previous / next tab of the mod |

* Left: the installed mods (type in the search box to filter by name or description). Click one to see its options.
* Right: the mod's page. **Mod active** switches the whole mod off (your settings are kept), **Preset** steps through
  ready-made setups, **Save as** Custom 1 / 2 / 3 keeps your own. Then the mod's tabs and options: sliders, `<` / `>`
  (held: repeats), value fields you can type into, checkboxes. Changes apply right away and are saved automatically.
* **Reset to game values** (bottom left) asks first: **Reset** or **Cancel** (Escape / B = Cancel). Custom slots stay.
* Point at an option: the panel at the bottom explains it. An option that has no effect right now shows why.
* The menu can't be opened during a battle (the battle owns the input) and closes when a battle starts.
* **Menu size** (Mod Hub settings): how big the window is drawn; it never gets bigger than the screen.
* **Controller** (also the Steam Deck): a cursor (yellow row, blue button) shows where you are, its help shows at the
  bottom. The settings go top to bottom: Mod active, Preset, Save as, the tab row, the tab's options, Reset to game
  values. Held D-pad repeats (left / right on a value speeds up). Text fields (search, typed values, seed) aren't
  reached: left / right change the same values, the seed has **New seed**. The controller part comes from the small
  `dlls/main.dll` (XInput: Xbox pads, Steam Input, Steam Deck). Without it (or with a PlayStation pad without Steam
  Input) only R1 + L3 opens the menu, the menu then falls back to the game's own focus navigation (stick / D-pad, A)
  and the **Close** button.
* Settings are stored in `ue4ss/Mods/ModHub/settings/<Mod>.lua` (one file per mod; keep the folder when updating).

Install: copy the `ModHub` folder (with `Scripts/` and `dlls/`) into `ue4ss/Mods/` and add `ModHub : 1` to
`ue4ss/Mods/mods.txt`.

## For mod authors

Each mod stays its own UE4SS mod (own Lua state, own C++ part if any). It declares its options once; Mod Hub draws
the menu, stores the settings and sends the values back. Minimal mod:

```lua
for _, dir in ipairs({ "ue4ss/Mods/MyMod/Scripts/", "Mods/MyMod/Scripts/",
    "ue4ss/Mods/ModHub/Scripts/", "Mods/ModHub/Scripts/" }) do   -- relative paths: see MODDING_GUIDE.md section 5
    package.path = dir .. "?.lua;" .. package.path
end
local ok, hub = pcall(require, "modhub.client")
if not ok then print("[MyMod] Mod Hub is not installed: this mod needs it\n") return end

hub.register{
    protocol = 1, id = "MyMod", name = "My Mod", version = "1.0.0", description = "One line for the list.",
    tabs = { "Main" },
    options = {
        { id = "gold", tab = "Main", label = "Gold", kind = "range", min = 0.01, max = 10, step = 0.01, default = 1,
          fmt = { "mult", game = 1 }, help = "Shown at the bottom when the player points at it." },
        { id = "hard", tab = "Main", label = "Hard mode", kind = "bool", default = false },
    },
    presets = { { name = "Vanilla", values = {} }, { name = "Rich", values = { gold = 3 } } },
}
hub.onApply(function(values, active, changed, first) --[[ apply values.gold, values.hard ]] end)
LoopInGameThreadAfterFrames(1, function() hub.tick(); return false end)
```

| Client function | |
|---|---|
| `register(schema)` | the options (sent on the first tick) |
| `onApply(fn(values, active, changed, first))` | every change from the menu, and the first values (a few frames after start) |
| `get(id)`, `isActive()`, `connected()` | current values; `isActive()` is false until the hub sent values and while the player switched the mod off |
| `status(text, level)` | a line under the mod's title (`"ok"` / `"info"` / `"warn"`), e.g. the state of a C++ part |
| `notice(text, seconds)` | a short message on screen |
| `onAction(fn(id))` | an `action` option's button was pressed |
| `tick()` | once per frame, from the game-thread loop (all shared-variable access happens here) |
| `playerController()` | the local player controller (helper) |

Option kinds: `bool`, `list` (`values`, `slider = true` for a snapping slider), `range` (`min`, `max`, `step`; linear
slider plus a typed field), `seed` (typed whole number + random button; `max`), `action` (`button`). Every option: `id`,
`tab`, `label`, `help`, `default`; formats `fmt = { "mult" | "pct" | "signed" | "deg" | "num", game = <value>,
zero = "off", scale = 100 }`, `names = { value = "text" }`. Optional: `global = true` (not part of presets),
`disabledBy = <id>` + `disabledIf` + `disabledText` (shown in place of the controls while that option has that value),
`startupOnly = true` (the menu shows "Restart the game to apply!" after a change). Lua functions in the schema are
left out when it is sent (a mod may keep its own helpers there). Details: `Scripts/mh/model.lua`.

## How it works

Protocol v1 over UE4SS shared variables (`ModRef:SetSharedVariable` / `GetSharedVariable`; tables travel as Lua text,
loaded in an empty environment). Only from the game thread; one type per name. Research:
`research/modhub/README.md` (round trip 1 frame, 20 KB strings fine).

| Variable | Writer | Content |
|---|---|---|
| `MH.protocol` | hub | 1 = hub running |
| `MH.registry` | mods | `id;id;...` |
| `MH.<id>.schema` / `schemaRev` | mod | the schema |
| `MH.<id>.values` / `valuesRev` | hub | `{ active, values, schemaRev }`; a mod ignores values for an older schema (reload) |
| `MH.<id>.status` / `statusRev` | mod | status line |
| `MH.<id>.notice` / `noticeSeq` | mod | toast request |
| `MH.<id>.action` / `actionSeq` | hub | action button pressed |
| `MH.<id>.beat` | mod | heartbeat every 30 frames ("no response" after 600 frames without) |

## Development (J:\DragonQuestWitheredWorld\hub)

| Path | |
|---|---|
| `mod/ModHub/Scripts/main.lua` | load, hub settings page (menu key, menu size), keybinds, tick |
| `mod/ModHub/Scripts/mh/` | `model` (values, presets, validation), `format`, `store` (files, serialize), `sv` (protocol), `registry` (hub side), `ui` (UMG helpers), `menu` (the window, controller focus), `pad` (controller input), `battle` |
| `cpp/ModHub/` | the pad reader `dlls/main.dll`: `MH_Pad()` = XInput buttons + left stick bits, only while the game window is in front (build: `gameplay/cpp/README.md`, target ModHub; research: `research/controller/README.md`) |
| `mod/ModHub/Scripts/modhub/client.lua` | the client library the mods load |
| `tools/simharness.py` | shared simulator harness: separate Lua runtimes over one fake shared-variable store, fake UMG / game |
| `tools/sim_modhub.py` | hub simulator (test mods with every option kind; optionally the real mods) |
| `deploy.sh` | `bash hub/deploy.sh [demo|full|local]`: luacheck + simulator (with all three mods) + DLL import check + install + mods.txt (the DLL only while the game is closed) |
| `RELEASE_README.md`, `RELEASE_README_MODONLY.md` | install notes for the mod page (not in the zips; `tools/scripts/build_release.py`: Mod Hub is the only package with UE4SS) |
| `probe/` | the research probes (`bash hub/probe/install.sh [remove]`) |
