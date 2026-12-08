-- ModHub: online guard. The mods are for offline play: while any online screen of the full game is up (Online Hub /
-- network menu, co-op matching and battle, friend match, ranked match, online opponents, online shop), the hub sends
-- every mod "inactive" (each mod puts the game's own values back, as with its Mod active switch off) and switches
-- them back once no online screen has been seen for QUIET seconds. Mods that only change visuals opt out with
-- `onlineSafe = true` in their schema. (Moved here from the Randomizer, rnd/online.lua, 2026-12-08.)
--
-- The classes come from the full game's asset listing (research/full_release/README.md, OnlineProbe). An instance
-- counts while it is visible AND in the viewport: the game builds most of these screens hidden at the start, and
-- sub-widgets (W_OnlineShop_ItemMenu_List_C) say IsVisible while they are not on screen. Test 2026-12-07: the Online
-- Hub's W_NetworkMenu_C is in the viewport the whole time it is open, ranked battle included; W_MasterRankMatch_C
-- while the ranked menu is up.
-- Checks: the Online Hub (GATE, the way into every online mode) every STEP frames, the other classes one per STEP
-- frames in turn; while paused the class that triggered it is checked every STEP frames too. Every switch is logged.
-- The quiet time is wall-clock seconds, not frames: test 2026-12-08 ran at ~140 fps, so 600 frames were only 4 s.
local M = {}

M.GATE = "W_NetworkMenu_C"
M.CLASSES = {
    "W_CoopMatching_C", "W_CoopMatching_NowHiring_C", "W_CoopMatching_BossDetail_C",
    "W_CoopBattle_StatusSelf_C", "W_CoopBattle_PlayerName_C", "W_CoopBattleResult_C", "W_Dialog_Matching_C",
    "W_FriendMatch_Lobby_Set_C", "W_FriendMatch_LobbyID_C", "W_FriendMatch_Rule_C", "W_FriendMatch_CustomRule_C",
    "W_MasterRankMatch_C", "W_MasterRankMatch_InfoSet_C", "W_OnlineForeignMaster_C", "W_OnlineForeignMaster_Menu_C",
    "W_OnlineShop_ItemMenu_List_C", "W_ResultDirection_BattleStart_OnlineID_C",
}
M.STEP, M.QUIET = 5, 10 -- the gate every 5 frames; resume after 10 s (wall clock) without any online screen
M.clock = os.clock      -- seconds (wall time with the MSVC runtime, as the menu's hold-repeat); the simulator replaces it

local st = { i = 0, paused = false, lastSeen = -1e9, seenClass = nil, frame = 0 }

local function isTrue(f)
    local ok, v = pcall(f)
    return ok and v == true
end

-- a shown instance of the class?
local function shown(cls)
    local ok, list = pcall(FindAllOf, cls)
    if not ok or type(list) ~= "table" then return false end
    for _, w in ipairs(list) do
        if isTrue(function() return w:IsValid() end) and isTrue(function() return w:IsVisible() end)
            and isTrue(function() return w:IsInViewport() end) then
            local okN, name = pcall(function() return w:GetFullName() end)
            if not (okN and type(name) == "string" and name:find("Default__", 1, true)) then return true end
        end
    end
    return false
end

function M.paused() return st.paused end
function M.reason() return st.seenClass end

-- the guard switched off in the hub settings: resume at once
function M.reset()
    local was = st.paused
    st.paused, st.seenClass, st.lastSeen = false, nil, -1e9
    return was
end

-- call every frame; returns true when the paused state changed
function M.tick()
    st.frame = st.frame + 1
    if st.frame % M.STEP ~= 0 then return false end
    st.i = st.i % #M.CLASSES + 1
    local seen = nil
    for _, cls in ipairs({ M.GATE, M.CLASSES[st.i], st.paused and st.seenClass or nil }) do
        if shown(cls) then
            seen = cls
            break
        end
    end
    if seen then
        st.lastSeen = M.clock()
        if not st.paused then
            st.paused, st.seenClass = true, seen
            return true
        end
    elseif st.paused and M.clock() - st.lastSeen >= M.QUIET then
        st.paused = false
        return true
    end
    return false
end

return M
