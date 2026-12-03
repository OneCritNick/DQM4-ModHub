-- ModHub: controller input (research/controller/README.md).
-- Two sources, OR'd together:
--   * the player controller (pc:IsInputKeyDown): every controller the game supports, but only while the game has the
--     input (menu closed: in "UI only" mode the player controller sees nothing);
--   * MH_Pad() from the hub's own small DLL (Mods/ModHub/dlls/main.dll, XInput): works while the menu is open too.
--     Steam Input and the Steam Deck show up as XInput pads. With it the menu runs its own D-pad cursor; without
--     it the menu falls back to Slate's own focus navigation (stick, D-pad, A) and its Close button.
-- P.poll(pc) once per frame; then P.pressed(name) / P.released(name) / P.down(name) for that frame.
local P = {}

-- XInput wButtons bits (+ the DLL's stick bits)
local BIT = { dup = 0x0001, ddown = 0x0002, dleft = 0x0004, dright = 0x0008, start = 0x0010, back = 0x0020,
    l3 = 0x0040, r3 = 0x0080, lb = 0x0100, rb = 0x0200, a = 0x1000, b = 0x2000, x = 0x4000, y = 0x8000,
    sup = 0x10000, sdown = 0x20000, sleft = 0x40000, sright = 0x80000 }
-- the same buttons as UE key names (player controller source)
local KEYS = { lb = "Gamepad_LeftShoulder", rb = "Gamepad_RightShoulder", l3 = "Gamepad_LeftThumbstick",
    b = "Gamepad_FaceButton_Right", a = "Gamepad_FaceButton_Bottom" }
-- buttons that count as "the controller is being used" (navigation): D-pad, stick, A
local NAV = BIT.dup | BIT.ddown | BIT.dleft | BIT.dright | BIT.a | BIT.sup | BIT.sdown | BIT.sleft | BIT.sright

local keyStructs = {}
local function key(name)
    if not keyStructs[name] then keyStructs[name] = { KeyName = FName(name) } end
    return keyStructs[name]
end

local now, before = {}, {}
P.dllPresent = false
P.connected = false
P.navFrames = 0 -- frames since the stick / D-pad / A were last used (large = not recently)

local logged = false

local function hasDll()
    return type(MH_Pad) == "function"
end
P.hasDll = hasDll

-- read both sources; pc may be nil
function P.poll(pc, useController)
    before = now
    now = {}
    local bits = 0
    if hasDll() then
        local ok, b, connected = pcall(MH_Pad)
        if ok and type(b) == "number" then
            bits = math.floor(b)
            P.connected = connected == true
            P.dllPresent = true
        end
    end
    if not logged then
        logged = true
        print(string.format("[ModHub] controller: %s\n", hasDll() and
            "pad reader DLL found (B closes the menu, LB / RB switch tabs)" or
            "pad reader DLL not loaded (dlls/main.dll): menu navigation works, B / LB / RB don't"))
    end
    for name, bit in pairs(BIT) do
        if bits & bit ~= 0 then now[name] = true end
    end
    if pc and useController then
        for name, k in pairs(KEYS) do
            if not now[name] then
                local ok, v = pcall(function() return pc:IsInputKeyDown(key(k)) end)
                if ok and v == true then now[name] = true end
            end
        end
    end
    if bits & NAV ~= 0 then P.navFrames = 0 else P.navFrames = P.navFrames + 1 end
end

function P.down(name) return now[name] == true end
function P.pressed(name) return now[name] == true and not before[name] end
function P.released(name) return before[name] == true and not now[name] end

-- the open combo R1 + L3 (R2 starts the quick scout, L2 / R3 do things in the field)
function P.comboDown() return now.rb == true and now.l3 == true end
function P.comboPressed() return P.comboDown() and not (before.rb and before.l3) end

-- the buttons held now count as old: no press / release edges this frame (after the menu used one, so the
-- same press doesn't also open it again)
function P.consume()
    local copy = {}
    for k, v in pairs(now) do copy[k] = v end
    before = copy
end

return P
