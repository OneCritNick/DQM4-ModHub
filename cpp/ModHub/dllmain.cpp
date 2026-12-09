// Mod Hub pad reader v1: a tiny C++ part of Mod Hub (Mods/ModHub/dlls/main.dll). It only reads the controller through
// XInput, so the hub's Lua menu can see B / LB / RB / the open combo while the menu has the input ("UI only" input mode,
// in which the game's player controller sees no controller input: research/controller/README.md).
// Nothing in the game is read or written. The hub works without this DLL (no B then: the Close button still works).
//
// Lua API (globals in the ModHub Lua mod):
//   MH_Pad() -> buttons, connected, foreground
//     buttons    XInput wButtons of every connected pad OR'd together (0 while the game window is not in front)
//                (0x1000 A, 0x2000 B, 0x4000 X, 0x8000 Y, 0x0100 LB, 0x0200 RB, 0x0040 L3, 0x0080 R3,
//                 0x0010 Start/Menu, 0x0020 Back/View, 0x0001-0x0008 D-pad up/down/left/right; added by us:
//                 0x10000-0x80000 left stick pushed up/down/left/right, past half way)
//     connected  true if any XInput pad is connected (Steam Input / the Steam Deck show up as XInput pads)
//     foreground true if the game window is the foreground window
//   MH_SaveSlots() -> count
//     count      how many save slots (default_slot.sav) exist in %LOCALAPPDATA%\SquareEnix\DRAGON QUEST MONSTERS*\Steam\*//                (full game and demo). The title screen's "Delete My Data" removes the slot; afterwards the game's
//                mouse handling is broken until a restart, so the hub blocks its menu (research/modhub/README.md).
//                Read with the wide Windows API: Lua's io can't open the full-width digit in these paths.

#include <Mod/CppUserModBase.hpp>
#include <DynamicOutput/DynamicOutput.hpp>
#include <LuaMadeSimple/LuaMadeSimple.hpp>

#include <Windows.h>
#include <Xinput.h>
#include <string>

using namespace RC;

namespace
{
    using GetStateFn = DWORD(WINAPI*)(DWORD, XINPUT_STATE*);
    GetStateFn g_getState = nullptr;
    const wchar_t* g_dllName = L"";
    // a slot that wasn't connected is asked again only every 2 s (XInputGetState on an empty slot is slow)
    bool g_connected[XUSER_MAX_COUNT] = {};
    ULONGLONG g_retry[XUSER_MAX_COUNT] = {};

    auto log(const std::wstring& w) -> void
    {
        Output::send<LogLevel::Verbose>(STR("[ModHub] {}\n"), w);
    }

    void load_xinput()
    {
        // loaded at run time (no import entry): xinput1_4 (Windows 8+, Wine/Proton) first
        for (const wchar_t* name : {L"xinput1_4.dll", L"xinput1_3.dll", L"xinput9_1_0.dll"})
        {
            HMODULE h = LoadLibraryW(name);
            if (!h) continue;
            g_getState = reinterpret_cast<GetStateFn>(reinterpret_cast<void*>(GetProcAddress(h, "XInputGetState")));
            if (g_getState)
            {
                g_dllName = name;
                return;
            }
        }
    }

    bool game_in_front()
    {
        HWND w = GetForegroundWindow();
        if (!w) return false;
        DWORD pid = 0;
        GetWindowThreadProcessId(w, &pid);
        return pid == GetCurrentProcessId();
    }

    int lua_pad(const LuaMadeSimple::Lua& lua)
    {
        unsigned buttons = 0;
        bool any = false;
        if (g_getState)
        {
            ULONGLONG now = GetTickCount64();
            for (DWORD i = 0; i < XUSER_MAX_COUNT; i++)
            {
                if (!g_connected[i] && now < g_retry[i]) continue;
                XINPUT_STATE s{};
                if (g_getState(i, &s) == ERROR_SUCCESS)
                {
                    g_connected[i] = true;
                    any = true;
                    buttons |= s.Gamepad.wButtons;
                    constexpr SHORT Half = 16000;
                    if (s.Gamepad.sThumbLY > Half) buttons |= 0x10000;
                    if (s.Gamepad.sThumbLY < -Half) buttons |= 0x20000;
                    if (s.Gamepad.sThumbLX < -Half) buttons |= 0x40000;
                    if (s.Gamepad.sThumbLX > Half) buttons |= 0x80000;
                }
                else
                {
                    g_connected[i] = false;
                    g_retry[i] = now + 2000;
                }
            }
        }
        bool front = game_in_front();
        lua.set_integer(front ? buttons : 0);
        lua.set_bool(any);
        lua.set_bool(front);
        return 3;
    }

    // calls fn(full path, attributes) for each match of a wildcard pattern
    template <typename Fn>
    void each_match(const std::wstring& pattern, Fn fn)
    {
        WIN32_FIND_DATAW d{};
        HANDLE h = FindFirstFileW(pattern.c_str(), &d);
        if (h == INVALID_HANDLE_VALUE) return;
        std::wstring dir = pattern.substr(0, pattern.find_last_of(L'\\') + 1);
        do
        {
            if (wcscmp(d.cFileName, L".") == 0 || wcscmp(d.cFileName, L"..") == 0) continue;
            fn(dir + d.cFileName, d.dwFileAttributes);
        } while (FindNextFileW(h, &d));
        FindClose(h);
    }

    int lua_save_slots(const LuaMadeSimple::Lua& lua)
    {
        wchar_t base[MAX_PATH]{};
        DWORD n = GetEnvironmentVariableW(L"LOCALAPPDATA", base, MAX_PATH);
        long long count = 0;
        if (n > 0 && n < MAX_PATH)
        {
            each_match(std::wstring(base) + L"\\SquareEnix\\DRAGON QUEST MONSTERS*", [&](const std::wstring& game, DWORD a) {
                if (!(a & FILE_ATTRIBUTE_DIRECTORY)) return;
                each_match(game + L"\\Steam\\*", [&](const std::wstring& user, DWORD b) {
                    if (!(b & FILE_ATTRIBUTE_DIRECTORY)) return;
                    DWORD f = GetFileAttributesW((user + L"\\default_slot.sav").c_str());
                    if (f != INVALID_FILE_ATTRIBUTES && !(f & FILE_ATTRIBUTE_DIRECTORY)) count++;
                });
            });
        }
        lua.set_integer(count);
        return 1;
    }

    void register_all(const LuaMadeSimple::Lua& lua)
    {
        lua.register_function("MH_Pad", &lua_pad);
        lua.register_function("MH_SaveSlots", &lua_save_slots);
    }
}

class ModHubPad : public CppUserModBase
{
public:
    ModHubPad() : CppUserModBase()
    {
        ModName = STR("ModHub");
        ModVersion = STR("2");
        ModDescription = STR("Mod Hub: controller reader (XInput) for the hub's menu; the hub itself is the Lua script of this mod");
        ModAuthors = STR("");
        load_xinput();
        log(g_getState ? std::wstring(L"pad reader v2 loaded (") + g_dllName + L")" : std::wstring(L"pad reader: no XInput DLL found, B won't close the menu"));
    }

    auto on_lua_start(LuaMadeSimple::Lua& lua, LuaMadeSimple::Lua& main_lua, LuaMadeSimple::Lua& async_lua,
                      LuaMadeSimple::Lua* hook_lua) -> void override
    {
        register_all(lua);
        register_all(main_lua);
        register_all(async_lua);
        if (hook_lua) register_all(*hook_lua);
    }
};

#define MODHUB_API __declspec(dllexport)
extern "C"
{
    MODHUB_API CppUserModBase* start_mod() { return new ModHubPad(); }
    MODHUB_API void uninstall_mod(CppUserModBase* mod) { delete mod; }
}
