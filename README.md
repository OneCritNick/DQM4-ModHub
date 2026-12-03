# Mod Hub 1.1.0

One in-game settings menu for every supporting mod of **DRAGON QUEST MONSTERS: The Withered World (PC)**:

Requires **UE4SS v4.0.0**. Please play offline while using mods.

## Installation:

1. Go to the [latest release](https://github.com/OneCritNick/DQM4-ModHub/releases/latest) and download either the normal version or the one without the UE4SS plugin loader.
2. Open your game directory, by right clicking the game in your Steam library and clicking "Manage" -> "Browse local files"
3. Simply drag and drop the folder from the .ZIP directly in your game directory, do not drag it into any of the folders themselves. 

<img width="698" height="177" alt="image" src="https://github.com/user-attachments/assets/3e71fedf-dd27-497b-863a-95a87c718b03" />

4. All done! If you choose the "mod-only" release package, continue to step 5 and 6.
5. Go and [download UE4SS_v4.0.0.zip](https://github.com/UE4SS-RE/RE-UE4SS/releases/tag/v4.0.0).
6. Drag the ue4ss folder from the ZIP in your game installtion folder "\DRAGON QUEST MONSTERS 4\DragonQuestMonsters4\Binaries\Win64" folder to fill the existing one. The ue4ss folder should already exist because of the Mod Hub, but it will be missing the actual UE4SS plugin loader that you are now installing.

## For players
Keyboard and mouse:
| Key | Action |
|---|---|
| F4 | Open / close the menu (changeable: **Mod Hub settings** at the bottom of the mod list) |
| Escape | Leave a text field (first press), close the menu |

Controller
| Key | Action |
|---|---|
| R1 + L3 | open / close the menu |
| D-pad up / down | move through the mod list, or through the open mod's settings |
| A | open mod's settings; confirms seletions |
| D-pad left / right | change values, switches tabs |
| B | return to modlist, close the menu |
| LB / RB | previous / next tab of the mod |



## For mod authors

Each mod stays its own UE4SS mod (own Lua state, own C++ part if any). It declares its options once; Mod Hub draws
the menu, stores the settings and sends the values back. Minimal mod:

```lua
for _, dir in ipairs({ "ue4ss/Mods/MyMod/Scripts/", "Mods/MyMod/Scripts/",
    "ue4ss/Mods/ModHub/Scripts/", "Mods/ModHub/Scripts/" }) do   -- relative paths: Lua cannot open the full-width "４" in the game folder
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
left out when it is sent (a mod may keep its own helpers there). Details: `mod/ModHub/Scripts/mh/model.lua`.

## How it works

Protocol v1 over UE4SS shared variables (`ModRef:SetSharedVariable` / `GetSharedVariable`; tables travel as Lua text,
loaded in an empty environment). Only from the game thread; one type per name. A round trip takes
1 frame; 20 KB strings are fine.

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

## Source

| Path | |
|---|---|
| `mod/ModHub/` | the mod as installed in `ue4ss/Mods/ModHub/`: `Scripts/main.lua`, `Scripts/mh/` (menu, settings, protocol), `Scripts/modhub/client.lua` (the client library mods load) |
| `cpp/ModHub/` | source of `dlls/main.dll`: a small UE4SS C++ mod that reads the controller through XInput (`MH_Pad()`), so B / LB / RB work while the menu has the input. Built against [RE-UE4SS](https://github.com/UE4SS-RE/RE-UE4SS) v4.0.0 like any UE4SS C++ mod |

Not affiliated with Square Enix.
The Mod Hub was coded using AI.
