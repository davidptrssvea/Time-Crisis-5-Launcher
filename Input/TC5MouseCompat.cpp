#define WIN32_LEAN_AND_MEAN
#include <winsock2.h>
#include <Windows.h>
#include <d3d9.h>
#include <shobjidl.h>
#pragma comment(lib, "ole32.lib")
#pragma comment(lib, "uuid.lib")
#pragma comment(lib, "gdi32.lib")
#include <Xinput.h>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <cwchar>
#include <intrin.h>
#include "TC5HardMode.h"
#include "TC5LocalGame.h"
#include "TC5Audio.h"

#pragma comment(lib, "Ws2_32.lib")

namespace
{
    constexpr std::uintptr_t CursorUpdateReturnRva = 0x55BA08;
    constexpr std::uintptr_t CursorRestoreReturnRva = 0xA20697;
    constexpr std::uintptr_t CursorSaveReturnRva = 0xA206F9;
    decltype(&SetCursorPos) originalSetCursorPos;
    decltype(&GetCursorPos) originalGetCursorPos;
    std::uintptr_t gameImage;
    double mouseGain = 1.0;

    // TC5 can composite subtitles over black when UE3 upscales the scene.
    // Keep UE3 at 100% and let D3D9 present the complete frame to the client.
    SIZE renderSize{}, outputSize{};
    HWND scaledWindow{};
    std::atomic<HWND> fitTarget{};
    std::atomic<unsigned> fitCountdown{};
    UINT fitFrameMessage{};

    void ReadFrameSizes()
    {
        wchar_t value[64]{};
        long w, h, x, y;
        const DWORD length = GetEnvironmentVariableW(L"TC5_PRESENT_SIZE", value, ARRAYSIZE(value));
        if (!length || length >= ARRAYSIZE(value) ||
            swscanf_s(value, L"%ldx%ld,%ldx%ld", &w, &h, &x, &y) != 4 ||
            w < 320 || h < 180 || x < w || y < h || x > 32767 || y > 32767) return;
        renderSize = {w, h};
        outputSize = {x, y};
        fitFrameMessage = RegisterWindowMessageW(L"TimeCrisis5.FitFrame.v1");
    }

    bool Enabled(const wchar_t* key);

    HWND fullscreenOwner{};
    UINT taskbarCreated{};

    // The centered client is narrower than its monitor. Tell Explorer which
    // window owns fullscreen so the shell still handles Alt+Tab normally.
    void MarkFullscreen(HWND window, BOOL active)
    {
        const HRESULT init = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
        if (FAILED(init) && init != RPC_E_CHANGED_MODE) return;
        ITaskbarList2* shell{};
        if (SUCCEEDED(CoCreateInstance(CLSID_TaskbarList, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&shell)))) {
            if (SUCCEEDED(shell->HrInit())) shell->MarkFullscreenWindow(window, active);
            shell->Release();
        }
        if (SUCCEEDED(init)) CoUninitialize();
    }

    // Owned, non-activating side bars follow the game in the window stack.
    // Keep them outside the client so cursor, light gun and Sinden coordinates
    // are measured against the actual 16:9 image.
    void FitSideBars(HWND window, const RECT& area)
    {
        // SS_BLACKRECT uses COLOR_WINDOWFRAME, which can be grey.
        static const ATOM barClass = [] {
            WNDCLASSW cls{};
            cls.lpfnWndProc = DefWindowProcW;
            cls.hInstance = GetModuleHandleW(nullptr);
            cls.hbrBackground = static_cast<HBRUSH>(GetStockObject(BLACK_BRUSH));
            cls.lpszClassName = L"TC5.Pillarbox.Black.v1";
            return RegisterClassW(&cls);
        }();
        if (!barClass) return;
        static HWND bars[2]{};
        RECT frame{};
        if (!GetWindowRect(window, &frame) || frame.left < area.left || frame.right > area.right) return;
        const int edges[] = { area.left, frame.left, frame.right, area.right };
        for (int i = 0; i < 2; ++i) {
            const int x = edges[2*i], width = edges[2*i+1] - x;
            if (width <= 0) {
                if (IsWindow(bars[i])) ShowWindow(bars[i], SW_HIDE);
                continue;
            }
            if (!IsWindow(bars[i]))
                bars[i] = CreateWindowExW(WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW, reinterpret_cast<LPCWSTR>(static_cast<ULONG_PTR>(barClass)), nullptr,
                    WS_POPUP, 0, 0, 0, 0, window, nullptr, GetModuleHandleW(nullptr), nullptr);
            if (bars[i]) SetWindowPos(bars[i], nullptr, x, area.top, width, area.bottom - area.top,
                SWP_NOZORDER | SWP_NOACTIVATE | SWP_SHOWWINDOW);
        }
    }

    void FitFrame(HWND window)
    {
        const bool pillarbox = Enabled(L"TC5_PILLARBOX");
        auto style = GetWindowLongW(window, GWL_STYLE);
        if (pillarbox && (style & WS_OVERLAPPEDWINDOW)) {
            style &= ~WS_OVERLAPPEDWINDOW;
            SetWindowLongW(window, GWL_STYLE, style);
        }
        RECT rect{0, 0, outputSize.cx, outputSize.cy};
        if (!AdjustWindowRectEx(&rect, style, FALSE, GetWindowLongW(window, GWL_EXSTYLE))) return;
        const int width = rect.right - rect.left, height = rect.bottom - rect.top;
        MONITORINFO info{sizeof(MONITORINFO)};
        if (!GetMonitorInfoW(MonitorFromWindow(window, MONITOR_DEFAULTTOPRIMARY), &info)) return;
        const auto& area = (style & WS_CAPTION) ? info.rcWork : info.rcMonitor;
        const int x = area.left + (area.right - area.left - width) / 2;
        const int y = area.top + (area.bottom - area.top - height) / 2;
        RECT client{};
        if (!pillarbox && window == scaledWindow && GetClientRect(window, &client) &&
            client.right == outputSize.cx && client.bottom == outputSize.cy) return;
        scaledWindow = window;
        SetWindowPos(window, nullptr, x, y, width, height, SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOCOPYBITS |
            (pillarbox ? SWP_FRAMECHANGED : 0));
        if (pillarbox) {
            FitSideBars(window, area);
            fullscreenOwner = window;
            if (!taskbarCreated) taskbarCreated = RegisterWindowMessageW(L"TaskbarCreated");
            MarkFullscreen(window, TRUE);
        }
    }

    HMODULE LoadSystemDirect3D()
    {
        static const HMODULE module = []() -> HMODULE {
            wchar_t path[MAX_PATH];
            const wchar_t suffix[] = L"\\d3d9.dll";
            const UINT length = GetSystemDirectoryW(path, ARRAYSIZE(path));
            if (!length || length + ARRAYSIZE(suffix) > ARRAYSIZE(path)) return nullptr;
            CopyMemory(path + length, suffix, sizeof(suffix));
            return LoadLibraryExW(path, nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
        }();
        return module;
    }

    template <typename Function>
    Function SystemDirect3D(const char* name)
    {
        const HMODULE d3d9 = LoadSystemDirect3D();
        return d3d9 ? reinterpret_cast<Function>(GetProcAddress(d3d9, name)) : nullptr;
    }

    BOOL WINAPI SetGameCursorPos(int x, int y)
    {
        // The arcade cursor update repeatedly moves the Windows pointer to the
        // viewport origin. Preserve the actual pointer for desktop mouse aiming.
        const auto returnAddress = reinterpret_cast<std::uintptr_t>(_ReturnAddress());
        if (returnAddress == gameImage + CursorUpdateReturnRva ||
            returnAddress == gameImage + CursorRestoreReturnRva) {
            HWND window = GetForegroundWindow();
            DWORD owner = 0;
            GetWindowThreadProcessId(window, &owner);
            if (owner == GetCurrentProcessId()) return TRUE;
        }
        return originalSetCursorPos(x, y);
    }

    int MapMouseAxis(int position, int length)
    {
        if (length <= 1 || position == 0 || position == length - 1) return position;

        // Match TC5CursorResponse in the input helper and vector crosshair.
        const double midpoint = (length - 1) / 2.0;
        const double offset = (position - midpoint) / midpoint;
        const double mapped = mouseGain * offset / (1.0 + (mouseGain - 1.0) * std::abs(offset));
        return static_cast<int>(std::lround(midpoint + midpoint * mapped));
    }

    BOOL WINAPI GetGameCursorPos(LPPOINT point)
    {
        if (!originalGetCursorPos(point)) return FALSE;
        // Keep the real Windows coordinate when the viewport saves the cursor for later restore.
        if (reinterpret_cast<std::uintptr_t>(_ReturnAddress()) == gameImage + CursorSaveReturnRva) return TRUE;

        const HWND window = GetForegroundWindow();
        DWORD owner = 0;
        GetWindowThreadProcessId(window, &owner);
        if (owner != GetCurrentProcessId()) return TRUE;

        POINT clientPoint = *point;
        RECT client = {};
        if (!ScreenToClient(window, &clientPoint) || !GetClientRect(window, &client) || !PtInRect(&client, clientPoint)) return TRUE;

        int x = MapMouseAxis(clientPoint.x, client.right);
        int y = MapMouseAxis(clientPoint.y, client.bottom);
        if (window == scaledWindow && client.right > 1 && client.bottom > 1) {
            x = MulDiv(x, renderSize.cx - 1, client.right - 1);
            y = MulDiv(y, renderSize.cy - 1, client.bottom - 1);
        }
        point->x += x - clientPoint.x;
        point->y += y - clientPoint.y;
        return TRUE;
    }

    double ReadMouseGain()
    {
        wchar_t value[4];
        const DWORD length = GetEnvironmentVariableW(L"TC5_MOUSE_SENSITIVITY", value, ARRAYSIZE(value));
        if (length == 0 || length >= ARRAYSIZE(value)) return 1.0;
        int sensitivity = 0;
        for (DWORD index = 0; index < length; ++index) {
            if (value[index] < L'0' || value[index] > L'9') return 1.0;
            sensitivity = sensitivity * 10 + (value[index] - L'0');
        }
        return sensitivity >= 50 && sensitivity <= 200 ? sensitivity / 100.0 : 1.0;
    }

    bool Enabled(const wchar_t* key)
    {
        wchar_t value[2];
        return GetEnvironmentVariableW(key, value, ARRAYSIZE(value)) == 1 && value[0] == L'1';
    }

    template <size_t Length>
    void PatchInstructionByte(unsigned char* image, DWORD imageSize, std::uintptr_t rva,
                              const unsigned char (&expected)[Length], size_t offset, unsigned char value)
    {
        if (imageSize < rva + Length || std::memcmp(image + rva, expected, Length)) return;

        auto* byte = image + rva + offset;
        DWORD protection;
        if (!VirtualProtect(byte, 1, PAGE_EXECUTE_READWRITE, &protection)) return;
        *byte = value;
        FlushInstructionCache(GetCurrentProcess(), byte, 1);
        DWORD unused;
        VirtualProtect(byte, 1, protection, &unused);
    }

    void ShowGameNormally(unsigned char* image, DWORD imageSize, unsigned char command)
    {
        // The arcade startup shows the newly created game window minimized.
        // Use SW_SHOWNORMAL for that call, even before Direct3D is ready to draw.
        constexpr std::uintptr_t startupShowRva = 0xEF410;
        const unsigned char startupShow[] = {
            0x8d, 0x57, 0x02, 0x48, 0x8b, 0xc8, 0xff, 0x15, 0xf4, 0x78, 0xf8, 0x00
        };
        PatchInstructionByte(image, imageSize, startupShowRva, startupShow, 2, command);
    }

    bool hideAim;
    WNDPROC originalGameWindowProc;
    void (*requestGameExit)(BOOL);
    const unsigned char* exitGameImage;
    constexpr std::uintptr_t WindowProcRva = 0xA27E30;
    ULONGLONG closeReadySince;
    bool closeQueuedDuringStartup;
    bool gameReadyForWindowEvents;

    bool CanCloseGame(HWND window)
    {
        if (gameReadyForWindowEvents) return true;
        const auto procedure = GetWindowLongPtrW(window, GWLP_WNDPROC);
        if (procedure != reinterpret_cast<LONG_PTR>(exitGameImage + WindowProcRva)) return false;
        const auto* world = TC5MenuAim::Field<const void*>(exitGameImage, TC5MenuAim::WorldAddress);
        const auto* level = world ? TC5MenuAim::Field<const void*>(world, 0x80) : nullptr;
        const auto* actors = level ? TC5MenuAim::Field<const void*>(level, 0x60) : nullptr;
        const auto* worldInfo = actors ? TC5MenuAim::Field<const void*>(actors, 0) : nullptr;
        const auto* game = worldInfo ? TC5MenuAim::Field<const void*>(worldInfo, 0x5d4) : nullptr;
        gameReadyForWindowEvents = game && TC5MenuAim::Field<const void*>(game, 0x5b8); // TimeCrisisGameInfo::ArcadeIO
        return gameReadyForWindowEvents;
    }

    bool HandleWindowExit(HWND window, UINT message, WPARAM wParam)
    {
        // A close during UE3 startup must let the first game world finish setting
        // up Direct3D before the engine runs its normal shutdown path.
        const auto closeTimer = reinterpret_cast<UINT_PTR>(&requestGameExit);
        if (message == WM_TIMER && wParam == closeTimer) {
            if (CanCloseGame(window)) {
                if (closeQueuedDuringStartup) {
                    const ULONGLONG now = GetTickCount64();
                    if (!closeReadySince) closeReadySince = now;
                    if (now - closeReadySince < 2500) return true;
                }
                TC5HardMode::Log("Closing the initialized game through the engine quit path.\r\n");
                KillTimer(window, closeTimer);
                requestGameExit(FALSE);
            }
            return true;
        }

        if (message == WM_CLOSE || (message == WM_SYSCOMMAND && (wParam & 0xFFF0) == SC_CLOSE)) {
            wchar_t title[48];
            constexpr wchar_t gameTitle[] = L"TimeCrisis Game";
            if (GetWindowTextW(window, title, ARRAYSIZE(title)) >= ARRAYSIZE(gameTitle) - 1 &&
                std::wmemcmp(title, gameTitle, ARRAYSIZE(gameTitle) - 1) == 0) {
                closeQueuedDuringStartup = !CanCloseGame(window);
                closeReadySince = 0;
                TC5HardMode::Log(closeQueuedDuringStartup ? "Window close queued during startup.\r\n" : "Window close requested.\r\n");
                if (SetTimer(window, closeTimer, 100, nullptr)) return true;
                if (CanCloseGame(window)) {
                    requestGameExit(FALSE);
                    return true;
                }
            }
        }
        return false;
    }

    UINT pauseMessage;
    unsigned pauseKeyboardKey;
    using GameTick = void (*)(void*, float);
    GameTick originalGameTick;
    std::atomic<bool> gameTickPaused;

    void TickGame(void* engine, float deltaSeconds)
    {
        // The shipping game pumps Windows messages in the engine loop, outside
        // UGameEngine::Tick. Holding this tick also holds the arcade clocks and
        // Scaleform while the owned pause overlay and DWM remain responsive.
        if (!gameTickPaused.load(std::memory_order_relaxed)) {
            originalGameTick(engine, deltaSeconds);
            TC5Audio::UpdateMap();
        }
    }

    void InstallGameTickPause(unsigned char* image, DWORD imageSize)
    {
        constexpr std::uintptr_t gameTickRva = 0x3F08C0;
        constexpr unsigned char prologue[] = {
            0x48, 0x8B, 0xC4, 0x55, 0x41, 0x54, 0x41, 0x55,
            0x41, 0x56, 0x41, 0x57, 0x48, 0x8D, 0x68, 0xA8
        };
        if (imageSize < gameTickRva + sizeof(prologue)) return;
        auto* entry = image + gameTickRva;
        if (std::memcmp(entry, prologue, sizeof(prologue))) return;

        constexpr size_t jumpSize = 14;
        auto* trampoline = static_cast<unsigned char*>(VirtualAlloc(nullptr, sizeof(prologue) + jumpSize,
            MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE));
        if (!trampoline) return;
        std::memcpy(trampoline, prologue, sizeof(prologue));
        TC5HardMode::WriteJump(trampoline + sizeof(prologue), entry + sizeof(prologue));
        DWORD protection;
        if (!VirtualProtect(trampoline, sizeof(prologue) + jumpSize, PAGE_EXECUTE_READ, &protection)) {
            VirtualFree(trampoline, 0, MEM_RELEASE);
            return;
        }
        FlushInstructionCache(GetCurrentProcess(), trampoline, sizeof(prologue) + jumpSize);

        if (!VirtualProtect(entry, sizeof(prologue), PAGE_EXECUTE_READWRITE, &protection)) {
            VirtualFree(trampoline, 0, MEM_RELEASE);
            return;
        }
        TC5Audio::Install(image, imageSize);
        originalGameTick = reinterpret_cast<GameTick>(trampoline);
        TC5HardMode::WriteJump(entry, reinterpret_cast<const void*>(&TickGame));
        std::memset(entry + jumpSize, 0x90, sizeof(prologue) - jumpSize);
        FlushInstructionCache(GetCurrentProcess(), entry, sizeof(prologue));
        DWORD ignored;
        VirtualProtect(entry, sizeof(prologue), protection, &ignored);
    }

    bool HandleGamePause(HWND window, UINT message, WPARAM wParam, LPARAM lParam)
    {
        if (!pauseMessage || message != pauseMessage || wParam > 3) return false;
        if (wParam == 2) {
            // The cabinet owns the foreground while a pad opens the launcher menu.
            if (GetForegroundWindow() == window && lParam > 0) {
                AllowSetForegroundWindow(static_cast<DWORD>(lParam));
            }
            return true;
        }
        if (wParam == 3) {
            if (IsIconic(window)) ShowWindow(window, SW_RESTORE);
            else if (!IsWindowVisible(window)) ShowWindow(window, SW_SHOW);
            if (GetForegroundWindow() != window) SetForegroundWindow(window);
            return true;
        }
        const bool pause = wParam != 0;
        if (originalGameTick && (!pause || CanCloseGame(window))) {
            const bool previous = gameTickPaused.exchange(pause, std::memory_order_relaxed);
            if (pause) SetPropW(window, L"TimeCrisis5.PauseRequested.v1", reinterpret_cast<HANDLE>(1));
            else RemovePropW(window, L"TimeCrisis5.PauseRequested.v1");
            if (pause != previous) {
                TC5HardMode::Log(pause ? "Game simulation paused.\r\n" : "Game simulation resumed.\r\n");
            }
        }
        return true;
    }

    LRESULT CALLBACK GameWindowProc(HWND window, UINT message, WPARAM wParam, LPARAM lParam)
    {
        if (HandleWindowExit(window, message, wParam) || HandleGamePause(window, message, wParam, lParam)) return 0;
        if (TC5LocalGame::IgnoreDisplayClick(window, message)) return 0;
        if (message >= WM_KEYFIRST && message <= WM_KEYLAST &&
            pauseKeyboardKey && wParam == pauseKeyboardKey) return 0;
        if (fitFrameMessage && message == fitFrameMessage && window == fitTarget.load()) {
            FitFrame(window);
            return 0;
        }
        if (window == fullscreenOwner && fullscreenOwner) {
            if (message == WM_DESTROY) {
                fullscreenOwner = nullptr;
                MarkFullscreen(window, FALSE);
            } else if ((message == WM_ACTIVATE && LOWORD(wParam) != WA_INACTIVE) ||
                       (taskbarCreated && message == taskbarCreated)) {
                MarkFullscreen(window, TRUE);
            }
        }
        if (window == scaledWindow && message == WM_SIZE && wParam == SIZE_RESTORED) return 0;
        // Only hide the pointer over the game client. Leave desktop and launcher cursors alone.
        if (hideAim && message == WM_SETCURSOR && LOWORD(lParam) == HTCLIENT) {
            SetCursor(nullptr);
            return TRUE;
        }
        // Fill resizes only the presentation surface. Let D3D9 stretch the
        // original 16:9 frame instead of letting UE3 rebuild a portrait view.
        if (message == WM_SIZE && wParam == SIZE_RESTORED && window == TC5LocalGame::viewport &&
            TC5LocalGame::fillSize.cx > 0) return 0;
        const LRESULT result = originalGameWindowProc(window, message, wParam, lParam);
        TC5LocalGame::KeepDisplayBounds(window, message, wParam, lParam);
        return result;
    }

    LRESULT CALLBACK StartupWindowProc(HWND window, UINT message, WPARAM wParam, LPARAM lParam)
    {
        if (HandleWindowExit(window, message, wParam) || HandleGamePause(window, message, wParam, lParam)) return 0;
        // The shipping bootstrap shows a framed 1920x1080 window before
        // UE3 initializes its viewport. Size it before the very first paint.
        // Leave the engine and the local co-op window manager in charge later.
        static HWND prepared = nullptr;
        if (message == WM_SHOWWINDOW && wParam && !lParam && prepared != window &&
            Enabled(L"TC5_BORDERLESS") && !Enabled(L"TC5_LOCAL_COOP")) {
            MONITORINFO monitor = {};
            monitor.cbSize = sizeof(monitor);
            const POINT origin = {};
            if (GetMonitorInfoW(MonitorFromPoint(origin, MONITOR_DEFAULTTOPRIMARY), &monitor)) {
                prepared = window;
                const RECT& r = monitor.rcMonitor;
                const LONG style = GetWindowLongW(window, GWL_STYLE);
                SetWindowLongW(window, GWL_STYLE, style & ~WS_OVERLAPPEDWINDOW);
                SetWindowPos(window, nullptr, r.left, r.top, r.right - r.left, r.bottom - r.top,
                    SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED | SWP_NOCOPYBITS);
            }
        }
        if (message == WM_ERASEBKGND && prepared == window && wParam) {
            RECT client = {};
            GetClientRect(window, &client);
            FillRect(reinterpret_cast<HDC>(wParam), &client, static_cast<HBRUSH>(GetStockObject(BLACK_BRUSH)));
            return 1;
        }
        if (message == WM_POWERBROADCAST && wParam <= 1) return BROADCAST_QUERY_DENY;
        TC5LocalGame::KeepDisplayBounds(window, message, wParam, lParam);
        return DefWindowProcW(window, message, wParam, lParam);
    }

    void UseNormalWindowExit(unsigned char* image, DWORD imageSize)
    {
        constexpr std::uintptr_t startupProcRva = 0xEC770;
        constexpr unsigned char startupProc[] = {
            0x81, 0xFA, 0x18, 0x02, 0x00, 0x00, 0x75, 0x0C, 0x49, 0x83, 0xF8, 0x01,
            0x77, 0x06, 0xB8, 0x44, 0x51, 0x4D, 0x42, 0xC3, 0x48, 0xFF, 0x25, 0x65, 0xA6, 0xF8, 0x00
        };
        constexpr std::uintptr_t requestExitRva = 0xEC040;
        constexpr unsigned char windowProc[] = {
            0x48, 0x89, 0x5C, 0x24, 0x10, 0x48, 0x89, 0x6C, 0x24, 0x18,
            0x56, 0x41, 0x54, 0x41, 0x55
        };
        constexpr unsigned char requestExit[] = { 0x48, 0x83, 0xEC, 0x28, 0x85, 0xC9, 0x74, 0x18 };
        auto* entry = image + WindowProcRva;
        if (imageSize < TC5MenuAim::WorldAddress + sizeof(void*) ||
            std::memcmp(entry, windowProc, sizeof(windowProc)) ||
            std::memcmp(image + startupProcRva, startupProc, sizeof(startupProc)) ||
            std::memcmp(image + requestExitRva, requestExit, sizeof(requestExit))) return;

        constexpr size_t jumpSize = 14;
        auto* trampoline = static_cast<unsigned char*>(VirtualAlloc(nullptr, sizeof(windowProc) + jumpSize,
                                                MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE));
        if (!trampoline) return;
        // The copied prologue contains only complete, position-independent instructions.
        std::memcpy(trampoline, windowProc, sizeof(windowProc));
        TC5HardMode::WriteJump(trampoline + sizeof(windowProc), entry + sizeof(windowProc));
        DWORD protection;
        if (!VirtualProtect(trampoline, sizeof(windowProc) + jumpSize, PAGE_EXECUTE_READ, &protection)) {
            VirtualFree(trampoline, 0, MEM_RELEASE);
            return;
        }
        FlushInstructionCache(GetCurrentProcess(), trampoline, sizeof(windowProc) + jumpSize);
        if (!VirtualProtect(entry, sizeof(windowProc), PAGE_EXECUTE_READWRITE, &protection)) {
            VirtualFree(trampoline, 0, MEM_RELEASE);
            return;
        }
        auto* startup = image + startupProcRva;
        DWORD startupProtection;
        if (!VirtualProtect(startup, jumpSize, PAGE_EXECUTE_READWRITE, &startupProtection)) {
            DWORD ignored;
            VirtualProtect(entry, sizeof(windowProc), protection, &ignored);
            VirtualFree(trampoline, 0, MEM_RELEASE);
            return;
        }
        exitGameImage = image;
        pauseMessage = RegisterWindowMessageW(L"TimeCrisis5.Pause.v1");
        wchar_t key[4] = {};
        const DWORD length = GetEnvironmentVariableW(L"TC5_PAUSE_KEY", key, ARRAYSIZE(key));
        if (length && length < ARRAYSIZE(key)) {
            const unsigned selected = std::wcstoul(key, nullptr, 10);
            if (selected == VK_ESCAPE || selected == VK_PAUSE || selected == VK_F9 ||
                selected == VK_F10 || selected == VK_F12) pauseKeyboardKey = selected;
        }
        originalGameWindowProc = reinterpret_cast<WNDPROC>(trampoline);
        requestGameExit = reinterpret_cast<decltype(requestGameExit)>(image + requestExitRva);
        TC5HardMode::WriteJump(startup, reinterpret_cast<const void*>(&StartupWindowProc));
        TC5HardMode::WriteJump(entry, reinterpret_cast<const void*>(&GameWindowProc));
        entry[jumpSize] = 0x90;
        FlushInstructionCache(GetCurrentProcess(), entry, sizeof(windowProc));
        DWORD ignored;
        VirtualProtect(entry, sizeof(windowProc), protection, &ignored);
        FlushInstructionCache(GetCurrentProcess(), startup, jumpSize);
        VirtualProtect(startup, jumpSize, startupProtection, &ignored);
    }

    void UseDisplayBounds(unsigned char* image, DWORD imageSize)
    {
        constexpr std::uintptr_t boundsCheckRva = 0xA23A91;
        const unsigned char boundsCheck[] = { 0x44, 0x39, 0x35, 0x1c, 0x50, 0xcf, 0x00, 0x74, 0x10 };
        // Keep the game's own viewport resize and use its full display bounds.
        PatchInstructionByte(image, imageSize, boundsCheckRva, boundsCheck, 7, 0xeb);
    }

    template <typename Function>
    void ReplaceGameImport(IMAGE_THUNK_DATA64* address, Function replacement, Function& original)
    {
        auto* slot = reinterpret_cast<void* volatile*>(&address->u1.Function);
        DWORD protection;
        if (!VirtualProtect(const_cast<void**>(slot), sizeof(*slot), PAGE_READWRITE, &protection)) return;
        original = reinterpret_cast<Function>(*slot);
        InterlockedExchangePointer(slot, reinterpret_cast<void*>(replacement));
        DWORD unused;
        VirtualProtect(const_cast<void**>(slot), sizeof(*slot), protection, &unused);
    }

    DWORD WINAPI RoutedXInputState(DWORD, XINPUT_STATE* state)
    {
        if (state) *state = {};
        return ERROR_DEVICE_NOT_CONNECTED;
    }

    DWORD WINAPI RoutedXInputVibration(DWORD, XINPUT_VIBRATION*)
    {
        return ERROR_DEVICE_NOT_CONNECTED;
    }

    using CreateDevice = HRESULT (STDMETHODCALLTYPE*)(IDirect3D9*, UINT, D3DDEVTYPE, HWND, DWORD,
        D3DPRESENT_PARAMETERS*, IDirect3DDevice9**);
    using ResetDevice = HRESULT (STDMETHODCALLTYPE*)(IDirect3DDevice9*, D3DPRESENT_PARAMETERS*);
    constexpr size_t CreateDeviceIndex = 16; // IDirect3D9
    constexpr size_t ResetDeviceIndex = 16;  // IDirect3DDevice9
    CreateDevice originalCreateDevice;
    ResetDevice originalResetDevice;

    template <typename Function>
    void HookD3DMethod(void* object, size_t index, Function hook, Function& original)
    {
        auto** methods = *reinterpret_cast<void***>(object);
        void** method = methods + index;
        if (*method == reinterpret_cast<void*>(hook) || (original && *method != reinterpret_cast<void*>(original))) return;
        DWORD protection;
        if (!VirtualProtect(method, sizeof(*method), PAGE_READWRITE, &protection)) return;
        original = reinterpret_cast<Function>(*method);
        InterlockedExchangePointer(method, reinterpret_cast<void*>(hook));
        DWORD ignored;
        VirtualProtect(method, sizeof(*method), protection, &ignored);
    }

    // Each cabinet presents independently. Draw on the final back buffer so
    // exclusive fullscreen, split layouts and mixed DPI use the same path.
    using PresentDevice = HRESULT (STDMETHODCALLTYPE*)(IDirect3DDevice9*, const RECT*, const RECT*, HWND, const RGNDATA*);
    PresentDevice originalPresent;
    int borderPercent;
    bool borderContrast;

    void PaintRing(IDirect3DDevice9* device, IDirect3DSurface9* target, RECT& box,
                   int dx, int dy, D3DCOLOR color)
    {
        const RECT inner = {box.left + dx, box.top + dy, box.right - dx, box.bottom - dy};
        const RECT edges[] = {
            {box.left, box.top, box.right, inner.top},
            {box.left, inner.bottom, box.right, box.bottom},
            {box.left, inner.top, inner.left, inner.bottom},
            {inner.right, inner.top, box.right, inner.bottom}
        };
        for (const RECT& edge : edges) device->ColorFill(target, &edge, color);
        box = inner;
    }

    HRESULT STDMETHODCALLTYPE PresentWithBorder(IDirect3DDevice9* device, const RECT* source,
        const RECT* destination, HWND window, const RGNDATA* dirty)
    {
        if (fitFrameMessage && fitCountdown.load(std::memory_order_relaxed)) {
            // UE3 sets the window size again after device initialization.
            // Wait for the first real frames, then resize on the UI thread.
            const auto left = --fitCountdown;
            if (left == 10 || left == 0) {
                if (auto hwnd = fitTarget.load()) PostMessageW(hwnd, fitFrameMessage, 0, 0);
            }
        }
        if (!borderPercent) return originalPresent(device, source, destination, window, dirty);
        IDirect3DSurface9* target = nullptr;
        if (SUCCEEDED(device->GetBackBuffer(0, 0, D3DBACKBUFFER_TYPE_MONO, &target))) {
            D3DSURFACE_DESC desc{};
            D3DDEVICE_CREATION_PARAMETERS params{};
            RECT client{};
            if (!window && SUCCEEDED(device->GetCreationParameters(&params))) window = params.hFocusWindow;
            if (destination) client = *destination;
            else if (window) GetClientRect(window, &client);
            if (SUCCEEDED(target->GetDesc(&desc))) {
                RECT box = {0, 0, LONG(desc.Width), LONG(desc.Height)};
                if (source) box = *source;
                const int w = box.right - box.left, h = box.bottom - box.top;
                int cw = client.right - client.left, ch = client.bottom - client.top;
                if (cw <= 0 || ch <= 0) { cw = w; ch = h; }
                if (w >= 32 && h >= 32) {
                    // In Fill, one back-buffer pixel can stretch differently on each axis.
                    const int pixels = max(1, MulDiv(min(cw, ch), borderPercent, 100));
                    const int x = max(1, MulDiv(pixels, w, cw));
                    const int y = max(1, MulDiv(pixels, h, ch));
                    const int bx = max(1, x / 3), by = max(1, y / 3);
                    if (borderContrast) PaintRing(device, target, box, bx, by, 0xff000000);
                    PaintRing(device, target, box, x, y, 0xffffffff);
                    if (borderContrast) PaintRing(device, target, box, bx, by, 0xff000000);
                }
            }
            target->Release();
        }
        return originalPresent(device, source, destination, window, dirty);
    }

    void UseWindowedPresentation(D3DPRESENT_PARAMETERS* presentation)
    {
        if (!presentation || presentation->Windowed || !Enabled(L"TC5_BORDERLESS")) return;
        presentation->Windowed = TRUE;
        presentation->FullScreen_RefreshRateInHz = 0;
        TC5HardMode::Log("Using windowed Direct3D presentation for the borderless viewport.\r\n");
    }

    void UpdateDisplayFrame(IDirect3DDevice9* device)
    {
        if (!fitFrameMessage && !Enabled(L"TC5_LOCAL_COOP") && !TC5LocalGame::crtAim) return;
        IDirect3DSurface9* buffer = nullptr;
        D3DSURFACE_DESC desc{};
        if (SUCCEEDED(device->GetBackBuffer(0, 0, D3DBACKBUFFER_TYPE_MONO, &buffer))) {
            if (FAILED(buffer->GetDesc(&desc))) desc = {};
            buffer->Release();
        }
        const DWORD frame = desc.Width && desc.Height && desc.Width <= 32767 && desc.Height <= 32767
            ? MAKELONG(desc.Width, desc.Height) : 0;
        TC5LocalGame::displayFrame.store(frame, std::memory_order_relaxed);
        if (fitFrameMessage && desc.Width == renderSize.cx && desc.Height == renderSize.cy) {
            D3DDEVICE_CREATION_PARAMETERS creation{};
            if (SUCCEEDED(device->GetCreationParameters(&creation)) && creation.hFocusWindow) {
                fitTarget = creation.hFocusWindow;
                fitCountdown = 12;
            }
        }
        char line[96]{};
        sprintf_s(line, "D3D9 render surface %u x %u\r\n", desc.Width, desc.Height);
        TC5HardMode::Log(line);
    }

    HRESULT STDMETHODCALLTYPE ResetBorderlessDevice(IDirect3DDevice9* device, D3DPRESENT_PARAMETERS* presentation)
    {
        UseWindowedPresentation(presentation);
        const HRESULT result = originalResetDevice(device, presentation);
        if (SUCCEEDED(result)) UpdateDisplayFrame(device);
        return result;
    }

    HRESULT STDMETHODCALLTYPE CreateBorderlessDevice(IDirect3D9* d3d, UINT adapter, D3DDEVTYPE deviceType,
        HWND focusWindow, DWORD flags, D3DPRESENT_PARAMETERS* presentation, IDirect3DDevice9** device)
    {
        UseWindowedPresentation(presentation);
        HRESULT result = originalCreateDevice(d3d, adapter, deviceType, focusWindow, flags, presentation, device);
        if (SUCCEEDED(result) && device && *device) {
            UpdateDisplayFrame(*device);
            if (borderPercent || fitFrameMessage)
                HookD3DMethod(*device, 17, &PresentWithBorder, originalPresent);
            HookD3DMethod(*device, ResetDeviceIndex, &ResetBorderlessDevice, originalResetDevice);
        }
        return result;
    }

    void EnableGameCompatibility()
    {
        const bool mouse = Enabled(L"TC5_MOUSE_COMPAT");
        const bool borderless = Enabled(L"TC5_BORDERLESS");
        ReadFrameSizes();
        const bool normalWindow = Enabled(L"TC5_SHOW_NORMAL");
        const bool localCoop = Enabled(L"TC5_LOCAL_COOP");
        const bool routedInput = localCoop || Enabled(L"TC5_GAMEPAD");
        if (!mouse && !borderless && !normalWindow && !routedInput) return;

        auto* image = reinterpret_cast<unsigned char*>(GetModuleHandleW(nullptr));
        if (!image) return;
        const auto* dos = reinterpret_cast<const IMAGE_DOS_HEADER*>(image);
        if (dos->e_magic != IMAGE_DOS_SIGNATURE) return;
        const auto* pe = reinterpret_cast<const IMAGE_NT_HEADERS64*>(image + dos->e_lfanew);
        if (pe->Signature != IMAGE_NT_SIGNATURE || pe->OptionalHeader.Magic != IMAGE_NT_OPTIONAL_HDR64_MAGIC) return;
        if (normalWindow || localCoop) {
            ShowGameNormally(image, pe->OptionalHeader.SizeOfImage, localCoop ? SW_SHOWNOACTIVATE : SW_SHOWNORMAL);
        }
        if (borderless) UseDisplayBounds(image, pe->OptionalHeader.SizeOfImage);
        if (!mouse && !routedInput) return;

        const unsigned char cursorCall[] = { 0xff, 0x90, 0xb8, 0x00, 0x00, 0x00 };
        const unsigned char restoreCall[] = { 0xff, 0x15, 0x51, 0x65, 0x65, 0x00 };
        if (pe->OptionalHeader.SizeOfImage <= CursorRestoreReturnRva ||
            std::memcmp(image + CursorRestoreReturnRva - sizeof(restoreCall), restoreCall, sizeof(restoreCall)) ||
            std::memcmp(image + CursorUpdateReturnRva - sizeof(cursorCall), cursorCall, sizeof(cursorCall))) return;
        const DWORD imports = pe->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_IMPORT].VirtualAddress;
        if (!imports) return;

        gameImage = reinterpret_cast<std::uintptr_t>(image);
        mouseGain = ReadMouseGain();
        if (routedInput) {
            if (!TC5LocalGame::InstallAimOverride(image, pe->OptionalHeader.SizeOfImage)) return;
            TC5LocalGame::crtAim = Enabled(L"TC5_CRT_AIM");
            TC5LocalGame::traceEvents = Enabled(L"TC5_LOCAL_DIAGNOSTICS");
            TC5MenuAim::Install(image, pe->OptionalHeader.SizeOfImage);
            TC5LocalGame::inputMessage = RegisterWindowMessageW(TC5LocalGame::MessageName);
        }
        for (auto* dll = reinterpret_cast<IMAGE_IMPORT_DESCRIPTOR*>(image + imports); dll->Name; ++dll) {
            if (!dll->OriginalFirstThunk) continue;
            const auto* nameOfDll = reinterpret_cast<const char*>(image + dll->Name);
            const bool user32 = _stricmp(nameOfDll, "USER32.dll") == 0;
            const bool networking = localCoop && (_stricmp(nameOfDll, "WSOCK32.dll") == 0 || _stricmp(nameOfDll, "WS2_32.dll") == 0);
            const bool xinput = routedInput && _stricmp(nameOfDll, "XINPUT1_3.dll") == 0;
            if (!user32 && !networking && !xinput) continue;
            auto* address = reinterpret_cast<IMAGE_THUNK_DATA64*>(image + dll->FirstThunk);
            const auto* name = reinterpret_cast<const IMAGE_THUNK_DATA64*>(image + dll->OriginalFirstThunk);
            for (; name->u1.AddressOfData; ++name, ++address) {
                if (IMAGE_SNAP_BY_ORDINAL64(name->u1.Ordinal)) {
                    if (networking && IMAGE_ORDINAL64(name->u1.Ordinal) == 2) {
                        ReplaceGameImport(address, &TC5LocalGame::BindSocket, TC5LocalGame::originalBind);
                    } else if (xinput) {
                        // The launcher routes the selected pad independently to each player.
                        auto getState = &RoutedXInputState;
                        auto setState = &RoutedXInputVibration;
                        const auto ordinal = IMAGE_ORDINAL64(name->u1.Ordinal);
                        if (ordinal == 2) ReplaceGameImport(address, &RoutedXInputState, getState);
                        else if (ordinal == 3) ReplaceGameImport(address, &RoutedXInputVibration, setState);
                    }
                    continue;
                }
                const auto* import = reinterpret_cast<const IMAGE_IMPORT_BY_NAME*>(image + name->u1.AddressOfData);
                if (networking) {
                    if (std::strcmp(import->Name, "bind") == 0) {
                        ReplaceGameImport(address, &TC5LocalGame::BindSocket, TC5LocalGame::originalBind);
                    }
                } else if (user32 && routedInput) {
                    TC5LocalGame::InstallUser32(import->Name, address, [](auto* slot, auto replacement, auto& original) {
                        ReplaceGameImport(slot, replacement, original);
                    });
                } else if (std::strcmp(import->Name, "SetCursorPos") == 0) {
                    ReplaceGameImport(address, &SetGameCursorPos, originalSetCursorPos);
                } else if ((mouseGain != 1.0 || fitFrameMessage) && std::strcmp(import->Name, "GetCursorPos") == 0) {
                    ReplaceGameImport(address, &GetGameCursorPos, originalGetCursorPos);
                }
            }
            if (!routedInput) return;
        }
    }
}

BOOL WINAPI DllMain(HINSTANCE, DWORD reason, LPVOID)
{
    if (reason == DLL_PROCESS_ATTACH) {
        wchar_t value[2];
        int difficulty = -1;
        if (GetEnvironmentVariableW(L"TC5_ARCADE_DIFFICULTY", value, ARRAYSIZE(value)) == 1 &&
            value[0] >= L'0' && value[0] <= L'4') {
            difficulty = value[0] - L'0';
        }
        hideAim = Enabled(L"TC5_HIDE_AIM");
        const bool hardMode = Enabled(L"TC5_HARD_MODE");
        const bool freePlay = Enabled(L"TC5_FREE_PLAY");
        TC5HardMode::Install(hardMode, difficulty, freePlay);
        auto* image = reinterpret_cast<unsigned char*>(GetModuleHandleW(nullptr));
        if (image) {
            const auto* dos = reinterpret_cast<const IMAGE_DOS_HEADER*>(image);
            if (dos->e_magic == IMAGE_DOS_SIGNATURE) {
                const auto* pe = reinterpret_cast<const IMAGE_NT_HEADERS64*>(image + dos->e_lfanew);
                if (pe->Signature == IMAGE_NT_SIGNATURE && pe->OptionalHeader.Magic == IMAGE_NT_OPTIONAL_HDR64_MAGIC) {
                    UseNormalWindowExit(image, pe->OptionalHeader.SizeOfImage);
                    InstallGameTickPause(image, pe->OptionalHeader.SizeOfImage);
                }
            }
        }
    }
    return TRUE;
}

extern "C" IDirect3D9* WINAPI CreateGameDirect3D9(UINT version)
{
    static const bool initialized = [] { EnableGameCompatibility(); return true; }();
    const auto create = SystemDirect3D<decltype(&Direct3DCreate9)>("Direct3DCreate9");
    auto* d3d = create ? create(version) : nullptr;
    borderPercent = TC5Audio::Level(L"TC5_SINDEN_WIDTH");
    if (borderPercent < 1 || borderPercent > 5) borderPercent = 0;
    borderContrast = Enabled(L"TC5_SINDEN_CONTRAST");
    if (d3d && (borderPercent || fitFrameMessage || Enabled(L"TC5_BORDERLESS") || Enabled(L"TC5_LOCAL_COOP") || TC5LocalGame::crtAim))
        HookD3DMethod(d3d, CreateDeviceIndex, &CreateBorderlessDevice, originalCreateDevice);
    return d3d;
}

extern "C" int WINAPI BeginD3D9Event(D3DCOLOR color, LPCWSTR name)
{
    const auto begin = SystemDirect3D<decltype(&D3DPERF_BeginEvent)>("D3DPERF_BeginEvent");
    return begin ? begin(color, name) : -1;
}

extern "C" int WINAPI EndD3D9Event()
{
    const auto end = SystemDirect3D<decltype(&D3DPERF_EndEvent)>("D3DPERF_EndEvent");
    return end ? end() : -1;
}

extern "C" void WINAPI SetD3D9PerfOptions(DWORD options)
{
    const auto set = SystemDirect3D<decltype(&D3DPERF_SetOptions)>("D3DPERF_SetOptions");
    if (set) set(options);
}
