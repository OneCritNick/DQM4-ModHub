-- ModHub (from GameplayTweaks gt/battle.lua): is a battle running? The menu can't be used in battles (the battle UI owns the input), so it is
-- closed when a battle starts and refuses to open during one.
--
-- v0.4 looked for a BattleMapLevel: the game never had one (0 in every check, battles included).
-- Signal (confirmed in game 2026-11-28): the battle HUD widget W_BattleTop_C is in the viewport and visible during a
-- battle (1/1 shown) and hidden afterwards (0/1; the game keeps the widget). W_BattleStatus_C and
-- BP_BattlePostProcess_C were tested too and don't follow the battles.
-- In case a battle widget stays visible after a battle, the player walking around overrides it (the character
-- never moves on the field while a battle runs). Checked every 30 frames and right before the menu opens.
-- Every change is logged.
local M = {}

local function log(f, ...) print(string.format("[ModHub] " .. f .. "\n", ...)) end

local function valid(o)
    if o == nil then return false end
    local ok, r = pcall(function() return o:IsValid() end)
    return ok and r == true
end

local st = { inBattle = false, frame = 0, checks = 0, lastPos = nil, movedChecks = 0, onStart = nil, lastSignals = nil }

local function instances(className)
    local ok, list = pcall(FindAllOf, className)
    if not ok or type(list) ~= "table" then return {} end
    local out = {}
    for _, o in ipairs(list) do
        if valid(o) then
            local okN, name = pcall(function() return o:GetFName():ToString() end)
            if not (okN and type(name) == "string" and name:find("^Default__")) then out[#out + 1] = o end
        end
    end
    return out
end

local function isTrue(f)
    local ok, v = pcall(f)
    return ok and v == true
end

-- counts: { n = instances, shown = visible (and in the viewport when `viewport`) }
local function widgetState(className, viewport)
    local list = instances(className)
    local shown = 0
    for _, w in ipairs(list) do
        local vis = isTrue(function() return w:IsVisible() end)
        local inVp = (not viewport) or isTrue(function() return w:IsInViewport() end)
        if vis and inVp then shown = shown + 1 end
    end
    return { n = #list, shown = shown }
end

local function pawnPos(pc)
    if not valid(pc) then return nil end
    local okP, pawn = pcall(function() return pc.Pawn end)
    if not (okP and valid(pawn)) then return nil end
    local okL, loc = pcall(function() return pawn:K2_GetActorLocation() end)
    if not okL or loc == nil then return nil end
    local okX, x, y = pcall(function() return loc.X, loc.Y end)
    if not okX then return nil end
    return x, y
end

-- sample: update the walking detection (periodic checks only; a check right before the menu opens reuses it,
-- otherwise "no movement since the last sample" would always read as standing)
local function evaluate(pc, why, sample)
    st.checks = st.checks + 1
    local t0 = os.clock()
    local top = widgetState("W_BattleTop_C", true)
    local ms = (os.clock() - t0) * 1000
    if st.checks <= 3 then log("battle check #%d took %.2f ms", st.checks, ms) end

    -- the player walking around = not in a battle
    local moving = st.movedChecks > 0
    if sample then
        local x, y = pawnPos(pc)
        moving = false
        if x and st.lastPos then
            local dx, dy = x - st.lastPos[1], y - st.lastPos[2]
            moving = (dx * dx + dy * dy) > 25 * 25 -- more than 25 cm since the last check
        end
        if x then st.lastPos = { x, y } end
        st.movedChecks = moving and (st.movedChecks + 1) or 0
    end

    local signals = string.format("battle HUD %d/%d shown", top.shown, top.n)
    if signals ~= st.lastSignals then
        st.lastSignals = signals
        log("battle signals: %s (player %s)", signals, moving and "moving" or "standing")
    end

    local battle = top.shown > 0 and st.movedChecks < 2
    if battle ~= st.inBattle then
        st.inBattle = battle
        log("%s (%s)", battle and "battle started" or "battle over", why)
        if battle and st.onStart then pcall(st.onStart) end
    end
end

function M.inBattle() return st.inBattle end

-- check now (e.g. right before the menu opens); pcFn returns the local player controller
function M.check(pcFn, why)
    evaluate(pcFn(), why or "check", false)
    return st.inBattle
end

-- called every frame by main.lua
function M.tick(pcFn)
    st.frame = st.frame + 1
    if st.frame % 30 ~= 0 then return end
    evaluate(pcFn(), "check", true)
end

-- fn() is called when a battle starts
function M.onBattleStart(fn) st.onStart = fn end

return M
