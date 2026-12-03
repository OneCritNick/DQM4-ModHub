-- ModHub: Lua-table text (the settings files and everything sent between the hub and the mods) and file access.
-- serialize() writes sorted keys, so files and messages are stable; decode() loads text in an empty environment
-- (data only: no function of the game or of UE4SS can be reached from it).
local M = {}

M.MAX_TEXT = 512 * 1024 -- larger messages / files are refused

local function key(k)
    if type(k) == "string" and k:match("^[%a_][%w_]*$") then return k end
    if math.type(k) == "integer" then return "[" .. k .. "]" end
    return string.format("[%q]", tostring(k))
end

local function value(v, indent)
    local t = type(v)
    if t == "string" then return string.format("%q", v) end
    if t == "boolean" then return tostring(v) end
    if t == "number" then
        if math.type(v) == "integer" then return tostring(v) end
        if v ~= v or v == math.huge or v == -math.huge then return "0.0" end
        local s = string.format("%.15g", v) -- 0.1 stays "0.1" (not 0.10000000000000001)
        if tonumber(s) ~= v then s = string.format("%.17g", v) end
        if not s:find("[%.eE]") then s = s .. ".0" end -- stays a float when read back
        return s
    end
    if t ~= "table" then return "nil" end
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b)
        if type(a) == type(b) and (type(a) == "number" or type(a) == "string") then return a < b end
        return type(a) < type(b)
    end)
    if #keys == 0 then return "{}" end
    local inner = indent .. "    "
    local out = { "{\n" }
    for _, k in ipairs(keys) do
        out[#out + 1] = inner .. key(k) .. " = " .. value(v[k], inner) .. ",\n"
    end
    out[#out + 1] = indent .. "}"
    return table.concat(out)
end

function M.serialize(v) return value(v, "") end

-- text -> table, or nil + reason
function M.decode(text, name)
    if type(text) ~= "string" then return nil, "no text" end
    if #text > M.MAX_TEXT then return nil, "too large (" .. #text .. " bytes)" end
    if not text:match("^%s*return") and not text:match("^%-%-") then text = "return " .. text end
    local chunk, err = load(text, "=" .. (name or "data"), "t", {})
    if not chunk then return nil, err end
    local ok, res = pcall(chunk)
    if not ok then return nil, res end
    if type(res) ~= "table" then return nil, "not a table" end
    return res
end

function M.readFile(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local s = f:read("a")
    f:close()
    return s
end

function M.writeFile(path, text)
    local f, err = io.open(path, "w")
    if not f then return false, err end
    f:write(text)
    f:close()
    return true
end

function M.loadFile(path)
    local s = M.readFile(path)
    if not s then return nil, "missing" end
    return M.decode(s, path:match("[^/\\]+$"))
end

function M.saveFile(path, header, t)
    return M.writeFile(path, (header or "") .. "return " .. M.serialize(t) .. "\n")
end

return M
