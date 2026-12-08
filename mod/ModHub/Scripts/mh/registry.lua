-- ModHub: the hub side of the protocol (mh/sv.lua). Finds the mods in MH.registry, reads their schemas, keeps one
-- model per mod (mh/model.lua) with its settings file (Mods/ModHub/settings/<id>.lua), sends the values to the mod
-- on every change, and collects status lines, notices and heartbeats.
local sv = require("mh.sv")
local store = require("mh.store")
local model = require("mh.model")

local M = {
    dir = "ue4ss/Mods/ModHub/", -- set by main.lua
    entries = {},               -- id -> entry
    frame = 0,
    onNotice = nil,             -- function(entry, text, seconds)
    onSchema = nil,             -- function(entry): a mod registered or changed its schema (the menu rebuilds its page)
    log = function(f, ...) print(string.format("[ModHub] " .. f .. "\n", ...)) end,
}

M.online = nil -- the online guard's reason (a widget class) while an online screen is open (mh/online.lua)

M.STALE_FRAMES = 600 -- no heartbeat for this long: "not responding"

local HEADER = "-- Mod Hub settings of one mod, written by the in-game menu.\n" ..
    "-- You can edit it while the game is closed; unknown or invalid values fall back to the defaults.\n"

local function fileOf(id)
    return M.dir .. "settings/" .. id .. ".lua"
end

function M.loadData(id)
    local data = store.loadFile(fileOf(id))
    if data then return data end
    return store.loadFile(M.dir .. id .. ".settings.lua") -- fallback location (settings folder missing)
end

function M.save(e)
    if not e.model then return end
    local ok, err = store.saveFile(fileOf(e.id), HEADER, e.model:dump())
    if not ok then
        ok = store.saveFile(M.dir .. e.id .. ".settings.lua", HEADER, e.model:dump())
        if not ok and not e.saveWarned then
            e.saveWarned = true
            M.log("could not save the settings of %s: %s", e.id, tostring(err))
        end
    end
end

M.pauseAll = true -- hub option online.visual: the guard pauses onlineSafe (visual only) mods too

-- does the online guard pause this mod? (onlineSafe mods only while online.visual is off)
local function guarded(e)
    return e.schema ~= nil and (M.pauseAll or e.schema.onlineSafe ~= true)
end

-- paused by the online guard? (the mod's own Mod active switch is kept as the player set it)
function M.pausedOnline(e)
    return M.online ~= nil and guarded(e)
end

-- sends the values to the mod
function M.publish(e)
    if not e.model then return end
    e.model:markStartup()
    local payload = e.model:payload()
    if M.pausedOnline(e) then payload.active = false end
    payload.online = M.online ~= nil
    payload.schemaRev = e.schemaRev -- the client ignores values meant for an older schema (a reloaded mod)
    e.valuesRev = sv.sendTable(e.id, "values", "valuesRev", payload)
end

-- a setting of e changed in the menu: send it and save the file now, or (later = slider drags, held [<] [>]) send it
-- at most every 6 frames and save once it rests for 30 frames
function M.changed(e, later)
    if later then
        e.publishAt = e.publishAt or (M.frame + 6)
        e.saveAt = M.frame + 30
    else
        e.publishAt, e.saveAt = nil, nil
        M.publish(e)
        M.save(e)
    end
end

function M.sendAction(e, actionId)
    sv.sendTable(e.id, "action", "actionSeq", { id = actionId })
end

local function readSchema(e, rev)
    e.schemaRev = rev
    local raw, err = sv.readTable(e.id, "schema")
    local s, why = nil, err
    if raw then s, why = model.check(raw) end
    if not s then
        e.error = why or "schema could not be read"
        M.log("%s: %s", e.id, e.error)
        e.name = (raw and type(raw.name) == "string") and raw.name or e.id
        e.description = (raw and type(raw.description) == "string") and raw.description or ""
        e.version = raw and raw.version and tostring(raw.version) or ""
        e.model = nil
        if M.onSchema then M.onSchema(e) end
        return
    end
    e.error = nil
    e.schema = s
    e.name, e.version, e.description = s.name, s.version, s.description
    local data = e.model and e.model:dump() or M.loadData(e.id)
    local startup = e.model and e.model.startup
    e.model = model.new(s, data)
    e.model.startup = startup -- a re-registration (hot reload) keeps what the game started with
    M.log("%s %s registered (%d options, schema %d)", s.name, s.version, #s.options, rev)
    M.publish(e)
    M.save(e) -- writes the file on the first start (a new seed, cleaned values)
    if M.onSchema then M.onSchema(e) end
end

local function entry(id)
    local e = M.entries[id]
    if not e then
        e = { id = id, name = id, version = "", description = "", beat = nil, beatFrame = M.frame,
            statusRev = nil, noticeSeq = sv.int(sv.key(id, "noticeSeq")), status = nil }
        M.entries[id] = e
    end
    return e
end

local function tickEntry(e, full)
    local rev = sv.int(sv.key(e.id, "schemaRev"))
    if rev and rev ~= e.schemaRev then readSchema(e, rev) end

    local srev = sv.int(sv.key(e.id, "statusRev"))
    if srev and srev ~= e.statusRev then
        e.statusRev = srev
        local t = sv.readTable(e.id, "status")
        if t then e.status = { text = tostring(t.text or ""), level = tostring(t.level or "info") } end
    end

    local nseq = sv.int(sv.key(e.id, "noticeSeq"))
    if nseq and nseq ~= e.noticeSeq then
        e.noticeSeq = nseq
        local t = sv.readTable(e.id, "notice")
        if t and M.onNotice then M.onNotice(e, tostring(t.text or ""), tonumber(t.seconds) or 3) end
    end

    if full then
        local b = sv.int(sv.key(e.id, "beat"))
        if b ~= e.beat then
            e.beat, e.beatFrame = b, M.frame
            if e.stale then M.log("%s responds again", e.name) end
            e.stale = false
        elseif not e.stale and M.frame - e.beatFrame > M.STALE_FRAMES then
            e.stale = true
            M.log("%s does not respond (no heartbeat for %d frames): see its errors in UE4SS.log", e.name, M.STALE_FRAMES)
        end
    end

    if e.publishAt and M.frame >= e.publishAt then
        e.publishAt = nil
        M.publish(e)
    end
    if e.saveAt and M.frame >= e.saveAt then
        e.saveAt = nil
        M.save(e)
    end
end

-- the online guard switched (reason = the widget class, nil = no online screen): every mod gets its values again.
-- Returns the names of the mods it pauses / resumes (those that are switched on).
function M.setOnline(reason)
    if (reason ~= nil) == (M.online ~= nil) then
        M.online = reason or M.online
        return {}
    end
    M.online = reason
    local names = {}
    for _, e in pairs(M.entries) do
        if e.model then
            if guarded(e) and e.model.state.active then names[#names + 1] = e.name end
            M.publish(e)
        end
    end
    table.sort(names)
    return names
end

-- the hub option "Pause visual mods too" changed: while online, the onlineSafe mods pause / run at once.
-- Returns the names of the switched-on onlineSafe mods that changed (empty when offline or unchanged).
function M.setPauseAll(on)
    on = on ~= false
    if on == M.pauseAll then return {} end
    M.pauseAll = on
    local names = {}
    if M.online == nil then return names end
    for _, e in pairs(M.entries) do
        if e.model and e.schema.onlineSafe == true then
            if e.model.state.active then names[#names + 1] = e.name end
            M.publish(e)
        end
    end
    table.sort(names)
    return names
end

-- every frame (game thread)
function M.tick()
    M.frame = M.frame + 1
    if M.frame == 1 then sv.set("MH.protocol", model.PROTOCOL) end
    local full = M.frame <= 60 or M.frame % 30 == 0
    if full then
        for _, id in ipairs(sv.registry()) do
            if id ~= "ModHub" then entry(id) end -- the hub's own page
        end
    end
    for _, e in pairs(M.entries) do tickEntry(e, full) end
end

-- the registered mods, sorted by name (mods whose schema failed included: they show their error)
function M.list()
    local t = {}
    for _, e in pairs(M.entries) do
        if e.model or e.error then t[#t + 1] = e end
    end
    table.sort(t, function(a, b) return a.name:lower() < b.name:lower() end)
    return t
end

-- a state word for the mod list
function M.stateOf(e)
    if e.error then return e.error == "needs a newer Mod Hub" and "update hub" or "error", "warn" end
    if e.stale then return "no response", "warn" end
    if not e.model then return "", "hint" end
    if e.model.state.active and M.pausedOnline(e) then return "paused", "hint" end
    if e.model.state.active then return "on", "ok" end
    return "off", "hint"
end

-- flush pending saves (menu closed)
function M.flush()
    for _, e in pairs(M.entries) do
        if e.publishAt then
            e.publishAt = nil
            M.publish(e)
        end
        if e.saveAt then
            e.saveAt = nil
            M.save(e)
        end
    end
end

return M
