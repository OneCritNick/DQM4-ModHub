--[[
ModHub client: lets a UE4SS Lua mod put its options into the Mod Hub menu. The hub draws the menu and stores the
settings; the mod declares its options once and applies the values it gets.

In the mod's main.lua (the hub folder must be on package.path; relative paths, see MODDING_GUIDE.md section 5):
    for _, dir in ipairs({ "ue4ss/Mods/ModHub/Scripts/", "Mods/ModHub/Scripts/" }) do
        package.path = dir .. "?.lua;" .. package.path
    end
    local ok, hub = pcall(require, "modhub.client")
    if not ok then print("[MyMod] Mod Hub is not installed: this mod needs it\n") return end
    hub.register{ protocol = 1, id = "MyMod", name = "My Mod", version = "1.0.0", description = "...",
        tabs = { ... }, options = { ... }, presets = { ... } }       -- options: see mh/model.lua
    hub.onApply(function(values, active, changed, first) ... end)  -- every change from the menu (and the first values)
    ...and call hub.tick() once per frame from the mod's game-thread loop.

Until the hub has sent values the mod gets nothing: hub.get() returns the defaults and hub.isActive() is false, so a
mod without the hub stays vanilla. Everything that touches the shared variables happens in hub.tick() (game thread).
]]
local sv = require("mh.sv")

local M = {}

local st = {
    schema = nil, byId = {}, frame = 0, registered = false,
    values = {}, active = false, online = false, received = false, valuesRev = nil,
    actionSeq = nil, apply = {}, action = {},
    outStatus = nil, outNotices = {}, hubWarned = false,
}

local function log(f, ...)
    print(string.format("[" .. (st.schema and st.schema.id or "ModHub client") .. "] " .. f .. "\n", ...))
end

-- the mod's options (see mh/model.lua for the format). Sent on the first tick.
function M.register(schema)
    schema.protocol = schema.protocol or 1
    st.schema = schema
    st.byId = {}
    for _, d in ipairs(schema.options or {}) do st.byId[d.id] = d end
    st.registered = false
end

function M.onApply(fn) st.apply[#st.apply + 1] = fn end
function M.onAction(fn) st.action[#st.action + 1] = fn end

-- the current value (the option's default until the hub sent values)
function M.get(id)
    local v = st.values[id]
    if v == nil and st.byId[id] then return st.byId[id].default end
    return v
end

-- false until the hub sent values, while the player switched the mod off, and while an online screen is open (the
-- hub's online guard; schema `onlineSafe = true` keeps a visual-only mod running there)
function M.isActive() return st.received and st.active end
-- an online screen is open (the hub's online guard; informational: isActive() already says whether to run)
function M.online() return st.online end
function M.connected() return st.received end

-- the line under the mod's title in the menu (e.g. the C++ core's state). level: "ok" | "info" | "warn"
function M.status(text, level)
    local s = { text = tostring(text), level = level or "info" }
    if st.outStatus and st.outStatus.text == s.text and st.outStatus.level == s.level and not st.outStatus.dirty then return end
    st.outStatus = s
    s.dirty = true
end

-- a short message the hub shows on screen (menu open or not)
function M.notice(text, seconds)
    if #st.outNotices >= 5 then table.remove(st.outNotices, 1) end -- no hub: don't pile them up
    st.outNotices[#st.outNotices + 1] = { text = tostring(text), seconds = seconds or 3 }
end

local function receive(rev)
    st.valuesRev = rev
    local t, err = sv.readTable(st.schema.id, "values")
    if not t then
        log("could not read the values from Mod Hub: %s", tostring(err))
        return
    end
    if t.schemaRev ~= st.schemaRev then return end -- for the schema before a reload: the answer to ours follows
    local first = not st.received
    local values = type(t.values) == "table" and t.values or {}
    local active = t.active ~= false
    st.online = t.online == true
    local changed = {}
    for id, v in pairs(values) do
        if st.values[id] ~= v then changed[#changed + 1] = id end
    end
    table.sort(changed)
    local activeChanged = active ~= st.active
    st.values, st.active, st.received = values, active, true
    if #changed == 0 and not activeChanged and not first then return end
    for _, fn in ipairs(st.apply) do
        local ok, e = pcall(fn, values, active, changed, first)
        if not ok then log("applying the settings failed: %s", tostring(e)) end
    end
end

-- the schema without functions (a mod may keep its own helpers, e.g. what to send to its C++ core, in the options)
local function plainCopy(t)
    local out = {}
    for k, v in pairs(t) do
        if type(v) == "table" then
            out[k] = plainCopy(v)
        elseif type(v) ~= "function" and type(v) ~= "userdata" then
            out[k] = v
        end
    end
    return out
end

-- once per frame, from the mod's game-thread loop
function M.tick()
    if not st.schema then return end
    st.frame = st.frame + 1
    local id = st.schema.id
    if not st.registered then
        st.registered = true
        sv.addToRegistry(id)
        st.schemaRev = sv.sendTable(id, "schema", "schemaRev", plainCopy(st.schema))
        st.actionSeq = sv.int(sv.key(id, "actionSeq")) -- older actions (before a reload) are not replayed
    end

    local rev = sv.int(sv.key(id, "valuesRev"))
    if rev and rev ~= st.valuesRev then receive(rev) end

    local aseq = sv.int(sv.key(id, "actionSeq"))
    if aseq and aseq ~= st.actionSeq then
        st.actionSeq = aseq
        local t = sv.readTable(id, "action")
        if t and t.id then
            for _, fn in ipairs(st.action) do
                local ok, e = pcall(fn, t.id)
                if not ok then log("action %s failed: %s", tostring(t.id), tostring(e)) end
            end
        end
    end

    if st.outStatus and st.outStatus.dirty then
        st.outStatus.dirty = false
        sv.sendTable(id, "status", "statusRev", { text = st.outStatus.text, level = st.outStatus.level })
    end
    if #st.outNotices > 0 and sv.int("MH.protocol") then
        local n = table.remove(st.outNotices, 1) -- one per frame: the hub reads each sequence number
        sv.sendTable(id, "notice", "noticeSeq", n)
    end

    if st.frame % 30 == 0 then sv.set(sv.key(id, "beat"), st.frame) end
    if st.frame == 600 and not sv.int("MH.protocol") and not st.hubWarned then
        st.hubWarned = true
        log("Mod Hub is not running (is ModHub installed and enabled in mods.txt?): this mod stays off")
    end
end

-- ---------------------------------------------------------------- helpers for mods

local function valid(o)
    if o == nil then return false end
    local ok, r = pcall(function() return o:IsValid() end)
    return ok and r == true
end
M.valid = valid

-- the local player controller, or nil
function M.playerController()
    local ok, pcs = pcall(FindAllOf, "PlayerController")
    if not ok or type(pcs) ~= "table" then return nil end
    for _, pc in ipairs(pcs) do
        local okL, isLocal = pcall(function() return pc:IsLocalController() end)
        if valid(pc) and okL and isLocal then return pc end
    end
    return nil
end

return M
