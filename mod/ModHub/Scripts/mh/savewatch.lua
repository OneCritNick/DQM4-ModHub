-- "Delete My Data" (title screen > options) leaves the game's mouse handling broken until the game is restarted:
-- afterwards no mouse event reaches any widget, so the hub's menu can't be clicked (research/modhub/README.md,
-- 2026-12-09; nothing a mod can call brings the mouse back). The hub notices the delete and blocks its menu.
--
-- Two signals:
--   * the save slot count (MH_SaveSlots from the hub's DLL: default_slot.sav files of the full game and the demo)
--     drops and stays down for 3 polls in a row (1.5 s: a save that rewrites the slot never counts);
--   * the engine's GameplayStatics:DeleteGameInSlot is called through Blueprint (hook, if the game uses it that way).
local M = { deleted = false, why = nil }

local POLL, NEED = 0.5, 3
local last, down, nextAt, hooked = nil, 0, 0, false

function M.reset()
    M.deleted, M.why, M.reported = false, nil, nil
    last, down, nextAt, hooked = nil, 0, 0, false
end

local function mark(why)
    if M.deleted then return end
    M.deleted, M.why = true, why
end

-- once at start: the hook (the callback only sets the flag; tick reports it)
function M.install()
    if hooked or type(RegisterHook) ~= "function" then return end
    hooked = pcall(RegisterHook, "/Script/Engine.GameplayStatics:DeleteGameInSlot", function()
        mark("DeleteGameInSlot was called")
    end)
end

-- every frame; true once, in the frame the delete is first seen
function M.tick(clock)
    if M.deleted then
        if not M.reported then
            M.reported = true
            return true
        end
        return false
    end
    if type(MH_SaveSlots) ~= "function" then return false end
    local t = clock()
    if t < nextAt then return false end
    nextAt = t + POLL
    local ok, n = pcall(MH_SaveSlots)
    if not ok or type(n) ~= "number" then return false end
    if last == nil or n >= last then
        last, down = n, 0
        return false
    end
    down = down + 1
    if down >= NEED then
        mark(string.format("save slots %d -> %d", last, n))
        M.reported = true
        return true
    end
    return false
end

return M
