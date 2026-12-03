-- ModHub: UE4SS shared variables (ModRef:SetSharedVariable / GetSharedVariable), the channel between the hub and the
-- mods (each UE4SS Lua mod has its own Lua state). Rules (research/modhub/README.md):
--   * only call these from the game thread (the frame loop or ExecuteInGameThread): UE4SS keeps the variables in a
--     plain map without a lock;
--   * one type per variable name (UE4SS frees the old value with the type of the new one).
-- Protocol v1 (names): MH.protocol (hub, int), MH.registry (mods, "id;id"), and per mod MH.<id>.<name>:
--   schema/schemaRev (mod), values/valuesRev (hub), status/statusRev (mod), notice/noticeSeq (mod),
--   action/actionSeq (hub), beat (mod, int every 30 frames).
local store = require("mh.store")

local M = {}

function M.get(name)
    local ok, v = pcall(function() return ModRef:GetSharedVariable(name) end)
    if ok then return v end
    return nil
end

function M.set(name, v)
    local ok, err = pcall(function() ModRef:SetSharedVariable(name, v) end)
    return ok, err
end

function M.int(name)
    local v = M.get(name)
    return math.type(v) == "integer" and v or nil
end

function M.key(id, name) return "MH." .. id .. "." .. name end

-- a table as text + a counter one higher than the one already there (so a reloaded sender keeps counting up)
function M.sendTable(id, name, counter, t)
    local key = M.key(id, counter)
    local n = (M.int(key) or 0) + 1
    M.set(M.key(id, name), "return " .. store.serialize(t))
    M.set(key, n) -- last: the receiver reads the text once the counter changed
    return n
end

function M.readTable(id, name)
    return store.decode(M.get(M.key(id, name)), id .. "." .. name)
end

function M.registry()
    local r = M.get("MH.registry")
    local ids = {}
    if type(r) == "string" then
        for id in r:gmatch("[^;]+") do ids[#ids + 1] = id end
    end
    return ids
end

function M.addToRegistry(id)
    for _, x in ipairs(M.registry()) do
        if x == id then return end
    end
    local r = M.get("MH.registry")
    M.set("MH.registry", (type(r) == "string" and r ~= "") and (r .. ";" .. id) or id)
end

return M
