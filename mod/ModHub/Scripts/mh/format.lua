-- ModHub: how option values are shown. Mods describe the format in their schema (no Lua functions cross between
-- mods), the hub turns it into text:
--   fmt = { "mult" }           x1.3             fmt = { "pct" }           130%   (scale = 100: 0.9 -> 90%)
--   fmt = { "signed" }         +5               fmt = { "deg" }           +5 deg
--   fmt = { "num" }            1.25 (default)
--   fmt.game = <value>         that value shows "game" (the game's own behaviour)
--   fmt.zero = "none" / "off"  0 shows that text
--   names = { key = "text" }   list values shown by name (also inside fmt)
-- The string value "game" always shows "game"; bool options show onText / offText ("on" / "off").
local M = {}

local EPS = 1e-6

-- 1 -> "1", 1.5 -> "1.5", 1.25 -> "1.25", 0.333 -> "0.33"
function M.num(v)
    if math.type(v) == "integer" or v == math.floor(v) then return string.format("%d", math.floor(v)) end
    return (string.format("%.2f", v):gsub("0+$", ""):gsub("%.$", ""))
end

local function same(a, b)
    if type(a) == "number" and type(b) == "number" then return math.abs(a - b) < EPS end
    return a == b
end

function M.text(def, v)
    if v == "game" then return "game" end
    if def.kind == "bool" then
        if v then return def.onText or "on" end
        return def.offText or "off"
    end
    local fmt = def.fmt or {}
    local names = fmt.names or def.names
    if names and names[v] ~= nil then return names[v] end
    if fmt.game ~= nil and same(v, fmt.game) then return "game" end
    if type(v) ~= "number" then return tostring(v) end
    if fmt.zero and math.abs(v) < EPS then return fmt.zero end
    local kind = fmt[1] or "num"
    if kind == "mult" then return "x" .. M.num(v) end
    if kind == "pct" then return M.num(v * (fmt.scale or 1)) .. "%" end
    if kind == "signed" then return (v > 0 and "+" or "") .. M.num(v) end
    if kind == "deg" then return (v > 0 and "+" or "") .. M.num(v) .. " deg" end
    return M.num(v)
end

return M
