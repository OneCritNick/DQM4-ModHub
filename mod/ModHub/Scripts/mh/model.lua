-- ModHub: the settings of one mod, built from the schema the mod registered. Values, presets, Custom 1-3, Mod active,
-- validation, steps and slider positions, "not used" reasons and the "restart the game" note.
--
-- Option kinds (schema `options`, in menu order; `tab` = one of the schema's `tabs`):
--   bool    checkbox                                           default true/false
--   list    [<] value [>], `slider = true` adds a slider       values = { ... }, default = one of them
--   range   [<] slider [>] typed value field (linear)          min, max, step, default
--   seed    typed whole number + a random button              max (default 999999999), button (default "New seed")
--   action  a button; pressing it sends an action to the mod  button = "text"
-- Every option: id, label, help, tab, fmt / names (mh/format.lua). Optional: global = true (not part of presets,
-- never "(modified)"), disabledBy = <id> + disabledIf (default true) + disabledText, or disabledBy = a list of
-- conditions (1.3.0; the first one that holds greys the option out and gives its text):
--   { by = <id>, is = <value> (default true), text = "..." }
--   { all = { { by = <id>, is = <value> }, ... }, text = "..." }   (holds when every part holds)
-- (an older hub ignores the list form: the option is never greyed out there), startupOnly = true (the game reads
-- it at startup: the menu shows "Restart the game to apply!" after a change), input = { decimals = bool } (range).
-- Conventions (from the first three mods): presets plus Custom 1-3 (always listed, the defaults until saved);
-- changing an option after picking a preset shows "(modified)"; Reset puts every non-global option back to its
-- default.
local format = require("mh.format")

local M = {}
M.CUSTOM = { "Custom 1", "Custom 2", "Custom 3" }
M.PROTOCOL = 1

local EPS = 1e-6
local KINDS = { bool = true, list = true, range = true, seed = true, action = true }

local function same(a, b)
    if type(a) == "number" and type(b) == "number" then return math.abs(a - b) < EPS end
    return a == b
end
M.same = same

local function indexOf(list, v)
    for i, x in ipairs(list) do
        if same(x, v) then return i end
    end
    return nil
end

-- ---------------------------------------------------------------- schema check

-- Checks a schema from a mod and fills in defaults. Returns the schema or nil + a short reason (shown in the menu).
function M.check(s)
    if type(s) ~= "table" then return nil, "no schema" end
    if type(s.id) ~= "string" or s.id == "" then return nil, "schema without id" end
    if type(s.protocol) ~= "number" then return nil, "schema without protocol" end
    if s.protocol > M.PROTOCOL then return nil, "needs a newer Mod Hub" end
    s.name = type(s.name) == "string" and s.name or s.id
    s.version = s.version ~= nil and tostring(s.version) or ""
    s.description = type(s.description) == "string" and s.description or ""
    s.onlineSafe = s.onlineSafe == true -- keeps running while an online screen is open (visual-only mods; mh/online.lua)
    if type(s.tabs) ~= "table" or #s.tabs == 0 then s.tabs = { "Options" } end
    if type(s.options) ~= "table" then return nil, "schema without options" end
    local tabs, ids = {}, {}
    for _, t in ipairs(s.tabs) do tabs[t] = true end
    for i, d in ipairs(s.options) do
        if type(d) ~= "table" or type(d.id) ~= "string" then return nil, "option " .. i .. " has no id" end
        if ids[d.id] then return nil, "option " .. d.id .. " twice" end
        ids[d.id] = true
        if not KINDS[d.kind] then return nil, "option " .. d.id .. ": unknown kind " .. tostring(d.kind) end
        if not tabs[d.tab] then d.tab = s.tabs[1] end
        d.label = type(d.label) == "string" and d.label or d.id
        d.help = type(d.help) == "string" and d.help or ""
        if d.kind == "bool" then
            d.default = d.default == true
        elseif d.kind == "list" then
            if type(d.values) ~= "table" or #d.values == 0 then return nil, "option " .. d.id .. " has no values" end
            if d.default == nil or not indexOf(d.values, d.default) then d.default = d.values[1] end
        elseif d.kind == "range" then
            if type(d.min) ~= "number" or type(d.max) ~= "number" or d.max <= d.min then
                return nil, "option " .. d.id .. ": bad min / max"
            end
            if type(d.step) ~= "number" or d.step <= 0 then d.step = (d.max - d.min) / 100 end
            if type(d.default) ~= "number" then d.default = d.min end
            d.input = type(d.input) == "table" and d.input or {}
            if d.input.decimals == nil then d.input.decimals = d.step < 1 end
        elseif d.kind == "seed" then
            d.max = math.tointeger(d.max) or 999999999
            d.button = d.button or "New seed"
            d.global = d.global ~= false -- a seed is never part of presets unless the mod says so
        elseif d.kind == "action" then
            d.button = d.button or d.label
            d.global = true
        end
    end
    -- grey-out conditions -> d.disabledWhen = { { parts = { { by, is }, ... }, text }, ... } (unknown ids dropped)
    local function part(by, is)
        if type(by) ~= "string" or not ids[by] then return nil end
        if is == nil then is = true end
        return { by = by, is = is }
    end
    for _, d in ipairs(s.options) do
        local conds = {}
        if type(d.disabledBy) == "string" then
            local p = part(d.disabledBy, d.disabledIf)
            if p and p.by ~= d.id then conds[1] = { parts = { p }, text = d.disabledText } end
        elseif type(d.disabledBy) == "table" then
            for _, c in ipairs(d.disabledBy) do
                if type(c) == "table" then
                    local parts, bad = {}, false
                    for _, x in ipairs(type(c.all) == "table" and c.all or { c }) do
                        local p = type(x) == "table" and part(x.by, x.is)
                        if p and p.by ~= d.id then parts[#parts + 1] = p else bad = true end
                    end
                    if #parts > 0 and not bad then
                        conds[#conds + 1] = { parts = parts, text = type(c.text) == "string" and c.text or nil }
                    end
                end
            end
        end
        d.disabledWhen = #conds > 0 and conds or nil
    end
    if type(s.presets) ~= "table" or #s.presets == 0 then s.presets = { { name = "Default", values = {} } } end
    local presets = {}
    for _, p in ipairs(s.presets) do
        if type(p) == "table" and type(p.name) == "string" and not indexOf(M.CUSTOM, p.name) then
            presets[#presets + 1] = { name = p.name, values = type(p.values) == "table" and p.values or {} }
        end
    end
    s.presets = presets
    return s
end

-- ---------------------------------------------------------------- the model

local Model = {}
Model.__index = Model

-- schema: checked schema; data: what dump() returned last time (the file), may be nil
function M.new(schema, data)
    local m = setmetatable({ schema = schema, id = schema.id, defs = schema.options, byId = {}, startup = nil }, Model)
    for _, d in ipairs(m.defs) do m.byId[d.id] = d end
    m.state = { active = true, values = {}, custom = {}, preset = schema.presets[1].name, tab = schema.tabs[1] }
    m:load(data)
    return m
end

function Model:valid(d, v)
    if d.kind == "bool" then return type(v) == "boolean" end
    if d.kind == "list" then return indexOf(d.values, v) ~= nil end
    if d.kind == "range" then return type(v) == "number" and v >= d.min - EPS and v <= d.max + EPS end
    if d.kind == "seed" then
        local n = math.tointeger(v)
        return n ~= nil and n >= 1 and n <= d.max
    end
    return false
end

-- round to the option's step and clamp to its range (also removes float noise)
function Model:snap(d, v)
    if v < d.min then v = d.min end
    if v > d.max then v = d.max end
    local n = d.min + math.floor((v - d.min) / d.step + 0.5) * d.step
    if n > d.max + EPS then n = n - d.step end
    n = tonumber(string.format("%.6f", n))
    if math.abs(n - math.floor(n)) < EPS and d.step >= 1 - EPS then n = math.tointeger(math.floor(n + 0.5)) end
    return n
end

local function clean(self, d, v)
    if d.kind == "range" then return self:snap(d, v) end
    if d.kind == "seed" then return math.tointeger(v) end
    if d.kind == "list" then return d.values[indexOf(d.values, v)] end
    return v
end

function Model:newSeed(id)
    local d = self.byId[id]
    local s = math.random(1, d.max)
    if s == self.state.values[id] then s = s % d.max + 1 end
    self.state.values[id] = s
    return s
end

function Model:load(data)
    data = type(data) == "table" and data or {}
    local st = self.state
    st.active = data.active ~= false
    if type(data.custom) == "table" then
        for _, c in ipairs(M.CUSTOM) do
            if type(data.custom[c]) == "table" then st.custom[c] = data.custom[c] end
        end
    end
    for _, t in ipairs(self.schema.tabs) do
        if data.tab == t then st.tab = t end
    end
    st.preset = self.schema.presets[1].name
    if type(data.preset) == "string" and indexOf(self:presetNames(), data.preset) then st.preset = data.preset end
    local values = type(data.values) == "table" and data.values or {}
    for _, d in ipairs(self.defs) do
        if d.kind ~= "action" then
            local v = values[d.id]
            if v ~= nil and self:valid(d, v) then
                st.values[d.id] = clean(self, d, v)
            elseif d.kind == "seed" and d.default == nil then
                self:newSeed(d.id)
            else
                st.values[d.id] = d.default
            end
        end
    end
end

function Model:dump()
    local st = self.state
    return { active = st.active, preset = st.preset, tab = st.tab, values = st.values, custom = st.custom }
end

function Model:get(id)
    local v = self.state.values[id]
    if v == nil then
        local d = self.byId[id]
        return d and d.default
    end
    return v
end

-- the value the mod acts on: the default while the mod is switched off
function Model:effective(id)
    if not self.state.active then return self.byId[id].default end
    return self:get(id)
end

-- true when the value changed
function Model:set(id, v)
    local d = self.byId[id]
    if not d or d.kind == "action" then return false end
    if d.kind == "range" and type(v) == "number" then v = self:snap(d, v) end
    if not self:valid(d, v) then return false end
    v = clean(self, d, v)
    if same(self:get(id), v) then return false end
    self.state.values[id] = v
    return true
end

function Model:setActive(on)
    if self.state.active == on then return false end
    self.state.active = on
    return true
end

-- ---------------------------------------------------------------- steps and sliders

-- position in a list; a number that isn't listed snaps to the nearest entry, anything else to the default
function Model:listIndex(d, v)
    local i = indexOf(d.values, v)
    if i then return i end
    if type(v) == "number" then
        local best, dist = nil, math.huge
        for j, x in ipairs(d.values) do
            if type(x) == "number" and math.abs(x - v) < dist then best, dist = j, math.abs(x - v) end
        end
        if best then return best end
    end
    return indexOf(d.values, d.default) or 1
end

function Model:stepped(id, delta)
    local d, v = self.byId[id], self:get(id)
    if d.kind == "bool" then return not v end
    if d.kind == "range" then return self:snap(d, v + delta * d.step) end
    if d.kind == "list" then
        local i = self:listIndex(d, v)
        return d.values[math.max(1, math.min(#d.values, i + delta))]
    end
    return v
end

function Model:canStep(id, delta)
    local d = self.byId[id]
    if not d or not (d.kind == "range" or d.kind == "list") then return false end
    return not same(self:stepped(id, delta), self:get(id))
end

function Model:step(id, delta)
    return self:set(id, self:stepped(id, delta))
end

function Model:hasSlider(id)
    local d = self.byId[id]
    return d.kind == "range" or (d.kind == "list" and d.slider == true and #d.values > 1)
end

-- slider position 0 .. 1
function Model:toSlider(id)
    local d, v = self.byId[id], self:get(id)
    if d.kind == "range" then return (v - d.min) / (d.max - d.min) end
    return (self:listIndex(d, v) - 1) / math.max(#d.values - 1, 1)
end

function Model:fromSlider(id, pos)
    local d = self.byId[id]
    pos = math.max(0, math.min(1, pos))
    if d.kind == "range" then return self:snap(d, d.min + pos * (d.max - d.min)) end
    return d.values[math.floor(pos * (#d.values - 1) + 0.5) + 1]
end

-- slider steps (for SetStepSize): the list's entries; ranges move freely (snapped by fromSlider)
function Model:sliderStep(id)
    local d = self.byId[id]
    if d.kind == "list" then return 1 / math.max(#d.values - 1, 1) end
    return 0
end

-- ---------------------------------------------------------------- typed values (range fields, seed field)

-- keeps what may be typed: digits, one decimal point for options with decimals (a comma counts as one), a leading
-- minus for options that go below 0
function Model:sanitize(id, text)
    local d = self.byId[id]
    if d.kind == "seed" then
        local t = tostring(text):gsub("%D", "")
        local maxLen = #tostring(d.max)
        if #t > maxLen then t = t:sub(1, maxLen) end
        return t
    end
    local out, dot = {}, false
    for ch in tostring(text):gmatch(".") do
        if ch:match("%d") then
            out[#out + 1] = ch
        elseif ch == "-" and d.min < 0 and #out == 0 then
            out[#out + 1] = "-"
        elseif (ch == "." or ch == ",") and d.input.decimals and not dot then
            out[#out + 1] = "."
            dot = true
        end
    end
    local t = table.concat(out)
    if #t > 7 then t = t:sub(1, 7) end
    return t
end

-- typed text -> value, or nil when nothing usable was typed (the old value stays)
function Model:parseTyped(id, text)
    local d = self.byId[id]
    local n = tonumber(self:sanitize(id, text))
    if not n then return nil end
    if d.kind == "seed" then
        n = math.tointeger(math.floor(n))
        if not n or n < 1 then return nil end
        return math.min(n, d.max)
    end
    return self:snap(d, n)
end

-- the plain number shown while typing, e.g. "1.3"
function Model:plain(id)
    return format.num(self:get(id))
end

function Model:display(id, v)
    local d = self.byId[id]
    if v == nil then v = self:get(id) end
    if d.kind == "seed" then return tostring(v) end
    if d.kind == "action" then return "" end
    return format.text(d, v)
end

-- ---------------------------------------------------------------- dependencies and notes

-- true + reason while the option is overridden by one of its disabledBy conditions ("not used: ... is on")
function Model:isDisabled(id)
    local d = self.byId[id]
    for _, c in ipairs(d and d.disabledWhen or {}) do
        local holds = true
        for _, p in ipairs(c.parts) do holds = holds and same(self:get(p.by), p.is) end
        if holds then
            if c.text then return true, c.text end
            local t = {}
            for i, p in ipairs(c.parts) do t[i] = string.format("%s is %s", self.byId[p.by].label, self:display(p.by, p.is)) end
            return true, "not used: " .. table.concat(t, " and ")
        end
    end
    return false
end

-- remembers what the mod got first (at game start): startupOnly options show the note after a change
function Model:markStartup()
    if self.startup then return end
    self.startup = {}
    for _, d in ipairs(self.defs) do
        if d.startupOnly then self.startup[d.id] = self:effective(d.id) end
    end
end

function Model:pendingRestart(id)
    local d = self.byId[id]
    if not (d and d.startupOnly and self.startup) then return false end
    return not same(self:effective(id), self.startup[id])
end

-- ---------------------------------------------------------------- presets

function Model:presetNames()
    local t = {}
    for _, p in ipairs(self.schema.presets) do t[#t + 1] = p.name end
    for _, c in ipairs(M.CUSTOM) do t[#t + 1] = c end
    return t
end

-- the values a preset sets for every non-global option (missing = the option's default)
function Model:presetValues(name)
    local src
    for _, p in ipairs(self.schema.presets) do
        if p.name == name then src = p.values end
    end
    if indexOf(M.CUSTOM, name) then src = self.state.custom[name] or {} end
    if not src then return nil end
    local t = {}
    for _, d in ipairs(self.defs) do
        if not d.global then
            local v = src[d.id]
            if d.kind == "range" and type(v) == "number" then v = self:snap(d, v) end
            if v ~= nil and self:valid(d, v) then
                t[d.id] = clean(self, d, v) -- (not "and/or": a preset value may be false)
            else
                t[d.id] = d.default
            end
        end
    end
    return t
end

function Model:isModified()
    local pv = self:presetValues(self.state.preset)
    if not pv then return true end
    for id, v in pairs(pv) do
        if not same(self:get(id), v) then return true end
    end
    return false
end

function Model:applyPreset(name)
    local pv = self:presetValues(name)
    if not pv then return false end
    self.state.preset = name
    for id, v in pairs(pv) do self.state.values[id] = v end
    return true
end

function Model:canStepPreset(delta)
    local names = self:presetNames()
    local i = indexOf(names, self.state.preset) or 1
    return i + delta >= 1 and i + delta <= #names
end

function Model:stepPreset(delta)
    if not self:canStepPreset(delta) then return false end
    local names = self:presetNames()
    local i = indexOf(names, self.state.preset) or 1
    return self:applyPreset(names[i + delta])
end

function Model:saveCustom(slot)
    if not indexOf(M.CUSTOM, slot) then return false end
    local t = {}
    for _, d in ipairs(self.defs) do
        if not d.global and d.kind ~= "action" then t[d.id] = self:get(d.id) end
    end
    self.state.custom[slot] = t
    self.state.preset = slot
    return true
end

-- every non-global option back to its default; the preset becomes the first built-in one that holds only defaults
function Model:resetToGame()
    for _, d in ipairs(self.defs) do
        if not d.global and d.kind ~= "action" then self.state.values[d.id] = d.default end
    end
    for _, p in ipairs(self.schema.presets) do
        local pv = self:presetValues(p.name)
        local plain = true
        for _, d in ipairs(self.defs) do
            if pv[d.id] ~= nil and not same(pv[d.id], d.default) then plain = false end
        end
        if plain then
            self.state.preset = p.name
            return true
        end
    end
    return true
end

-- ---------------------------------------------------------------- what the mod gets

function Model:payload()
    local values = {}
    for _, d in ipairs(self.defs) do
        if d.kind ~= "action" then values[d.id] = self:get(d.id) end
    end
    return { active = self.state.active, values = values }
end

return M
