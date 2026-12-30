#pragma once

#include "TC5MenuAim.h"

namespace TC5LocalGame
{
    constexpr wchar_t MessageName[] = L"TimeCrisis5.LocalCoop.Input.v1";
    constexpr wchar_t ReadyProperty[] = L"TimeCrisis5.LocalCoop.Ready.v1";
    constexpr wchar_t InputProperty[] = L"TimeCrisis5.LocalCoop.Event.v1";
    constexpr WPARAM Attach = 1, Aim = 2, Press = 0x100, Release = 0x200;
    constexpr UINT Actions[] = { VK_LBUTTON, 'T', 'Y', 'O', 'B', 'H', 'Q', 'V', 'J' };

    inline HWND viewport;
    inline SIZE fillSize{};
    inline RECT displayRect{};
    // D3D may reset on the render thread. Publish both dimensions together.
    inline std::atomic<DWORD> displayFrame{0};

    inline void ReadDisplayRect()
    {
        wchar_t value[80]{};
        const DWORD length = GetEnvironmentVariableW(L"TC5_DISPLAY_RECT", value, ARRAYSIZE(value));
        long x, y, width, height;
        if (length && length < ARRAYSIZE(value) &&
            swscanf_s(value, L"%ld,%ld,%ld,%ld", &x, &y, &width, &height) == 4 &&
            x >= -32768 && x <= 32767 && y >= -32768 && y <= 32767 &&
            width > 0 && width <= 32767 && height > 0 && height <= 32767)
            displayRect = {x, y, x + width, y + height};
    }

    // UE3 can restore a caption and recenter both windows during a device reset.
    // Keep the assigned client area in place before Windows paints that frame.
    inline void KeepDisplayBounds(HWND window, UINT message, WPARAM wParam, LPARAM lParam)
    {
        if (window != viewport || displayRect.right <= displayRect.left) return;
        if (message == WM_STYLECHANGING && static_cast<int>(wParam) == GWL_STYLE)
            reinterpret_cast<STYLESTRUCT*>(lParam)->styleNew &= ~WS_OVERLAPPEDWINDOW;
        if (message != WM_WINDOWPOSCHANGING || IsIconic(window)) return;
        auto& pos = *reinterpret_cast<WINDOWPOS*>(lParam);
        if (!(pos.flags & SWP_NOMOVE)) {
            pos.x = displayRect.left;
            pos.y = displayRect.top;
        }
        if (!(pos.flags & SWP_NOSIZE)) {
            pos.cx = displayRect.right - displayRect.left;
            pos.cy = displayRect.bottom - displayRect.top;
        }
    }
    inline UINT inputMessage;
    inline bool traceEvents;
    inline unsigned int aimX = 32768, aimY = 32768;
    inline bool keys[256] = {};
    inline decltype(&DispatchMessageW) dispatch;
    inline decltype(&GetActiveWindow) active;
    inline decltype(&GetForegroundWindow) foreground;
    inline decltype(&GetFocus) focus;
    inline decltype(&GetKeyState) keyState;
    inline decltype(&GetCursorPos) cursor;
    inline decltype(&SetCursorPos) setCursor;
    inline decltype(&SetCapture) capture;
    inline decltype(&ClipCursor) clipCursor;
    inline decltype(&bind) originalBind;
    inline std::int64_t* gameAxes;

    inline bool WriteCode(void* target, const void* source, size_t length)
    {
        DWORD previous;
        if (!VirtualProtect(target, length, PAGE_EXECUTE_READWRITE, &previous)) return false;
        std::memcpy(target, source, length);
        FlushInstructionCache(GetCurrentProcess(), target, length);
        DWORD unused;
        VirtualProtect(target, length, previous, &unused);
        return true;
    }

    inline bool InstallAimOverride(unsigned char* image, DWORD imageSize)
    {
        constexpr std::uintptr_t clampReturn = 0x6B063;
        constexpr std::uintptr_t trampoline = 0xABA41;
        const unsigned char expectedReturn[] = { 0x89, 0x07, 0x48, 0x83, 0xC4, 0x20 };
        if (imageSize < trampoline + 14 || std::memcmp(image + clampReturn, expectedReturn, sizeof(expectedReturn))) return false;
        for (size_t index = 0; index < 14; ++index) if (image[trampoline + index] != 0xCC) return false;

        auto* stub = static_cast<unsigned char*>(VirtualAlloc(nullptr, 4096, MEM_RESERVE | MEM_COMMIT, PAGE_EXECUTE_READWRITE));
        if (!stub) return false;

        // The shipping game clamps its arcade axes separately. The standalone input
        // helper uses this same return site to supply client pixels for those two axes.
        const unsigned char code[] = {
            0x50,                               // Save result
            0x8B, 0x44, 0x24, 0x60,              // Read the clamp upper bound
            0x3B, 0x05, 0x45, 0, 0, 0,           // Compare with viewport width
            0x74, 0x0B,
            0x3B, 0x05, 0x45, 0, 0, 0,           // Compare with viewport height
            0x74, 0x0D,
            0x58, 0xEB, 0x12,                    // Keep the original result for other clamps
            0x58, 0x48, 0x8B, 0x05, 0x20, 0, 0, 0, 0xEB, 0x08,
            0x58, 0x48, 0x8B, 0x05, 0x1E, 0, 0, 0,
            0x89, 0x07, 0x48, 0x83, 0xC4, 0x20   // Restore the original return instructions
        };
        unsigned char absoluteJump[14] = { 0xFF, 0x25 };
        auto* continuation = image + clampReturn + sizeof(expectedReturn);
        std::memcpy(absoluteJump + 6, &continuation, sizeof(continuation));
        std::memcpy(stub, code, sizeof(code));
        std::memcpy(stub + sizeof(code), absoluteJump, sizeof(absoluteJump));
        FlushInstructionCache(GetCurrentProcess(), stub, sizeof(code) + sizeof(absoluteJump));

        std::memcpy(absoluteJump + 6, &stub, sizeof(stub));
        if (!WriteCode(image + trampoline, absoluteJump, sizeof(absoluteJump))) return false;
        unsigned char relativeJump[] = { 0xE9, 0, 0, 0, 0, 0x90 };
        const auto displacement = static_cast<std::int32_t>(trampoline - clampReturn - 5);
        std::memcpy(relativeJump + 1, &displacement, sizeof(displacement));
        gameAxes = reinterpret_cast<std::int64_t*>(stub + 0x40);
        return WriteCode(image + clampReturn, relativeJump, sizeof(relativeJump));
    }

    inline int WSAAPI BindSocket(SOCKET socket, const sockaddr* address, int size)
    {
        if (address && size == sizeof(sockaddr_in) && address->sa_family == AF_INET) {
            sockaddr_in local = *reinterpret_cast<const sockaddr_in*>(address);
            if (local.sin_port == htons(3742) && local.sin_addr.s_addr == htonl(INADDR_ANY)) {
                local.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
                return originalBind(socket, reinterpret_cast<const sockaddr*>(&local), size);
            }
        }
        return originalBind(socket, address, size);
    }

    inline bool crtAim;
    inline unsigned aimReports;

    inline POINT MapAim(SIZE size)
    {
        return {MulDiv(aimX, size.cx - 1, 65535), MulDiv(aimY, size.cy - 1, 65535)};
    }

    inline POINT AimInViewport(POINT* menu = nullptr, bool report = false)
    {
        RECT client{};
        SIZE frame = fillSize;
        if (frame.cx || displayRect.right > displayRect.left) {
            const DWORD current = displayFrame.load(std::memory_order_relaxed);
            if (current) frame = {LOWORD(current), HIWORD(current)};
        }
        if (crtAim || !frame.cx) GetClientRect(viewport, &client);
        if (!frame.cx) frame = {client.right, client.bottom};
        if (frame.cx <= 0 || frame.cy <= 0) return {};

        // Scaleform uses the rendered movie. Windows messages and GetCursorPos
        // use the stretched client, even when a cabinet is on the right.
        const POINT movie = MapAim(frame);
        if (menu) *menu = movie;
        SIZE axes = frame;
        if (crtAim && TC5MenuAim::gameImage) {
            // DemulShooter v17.10 Game_Es3Tc5 GUN_MAX_X/Y. The clamp compares
            // these live bounds, which can differ from the D3D surface.
            constexpr size_t gunLimits = 0x01697E78;
            static_assert(gunLimits + sizeof(SIZE) <= TC5MenuAim::EngineAddress);
            const SIZE limits = TC5MenuAim::Field<SIZE>(TC5MenuAim::gameImage, gunLimits);
            if (limits.cx >= 320 && limits.cy >= 180 && limits.cx <= 32767 &&
                limits.cy <= 32767 && limits.cx != limits.cy) axes = limits;
        }
        const POINT shot = axes.cx == frame.cx && axes.cy == frame.cy ? movie : MapAim(axes);
        if (gameAxes) {
            gameAxes[0] = shot.x;
            gameAxes[1] = shot.y;
            gameAxes[2] = axes.cx;
            gameAxes[3] = axes.cy;
        }
        if (crtAim && report && aimReports < 4) {
            ++aimReports;
            char line[192]{};
            sprintf_s(line, "CRT client=%ldx%ld frame=%ldx%ld axes=%ldx%ld aim=%u,%u shot=%ld,%ld\r\n",
                client.right, client.bottom, frame.cx, frame.cy, axes.cx, axes.cy, aimX, aimY, shot.x, shot.y);
            TC5HardMode::Log(line);
        }
        if (crtAim && client.right > 0 && client.bottom > 0)
            return MapAim({client.right, client.bottom});
        return movie;
    }

    inline BOOL WINAPI CursorPosition(LPPOINT point)
    {
        if (!viewport) return cursor(point);
        *point = AimInViewport();
        return ClientToScreen(viewport, point);
    }

    inline HWND WINAPI ActiveWindow() { return viewport ? viewport : active(); }
    inline HWND WINAPI ForegroundWindow() { return viewport ? viewport : foreground(); }
    inline HWND WINAPI FocusWindow() { return viewport ? viewport : focus(); }
    inline BOOL WINAPI SetCursorPosition(int, int) { return TRUE; }
    inline HWND WINAPI CaptureWindow(HWND) { return nullptr; }
    inline BOOL WINAPI ClipPointer(const RECT*) { return TRUE; }

    inline SHORT WINAPI KeyState(int key)
    {
        if (!viewport || key < 0 || key >= ARRAYSIZE(keys)) return keyState(key);
        return keys[key] ? static_cast<SHORT>(0x8000) : 0;
    }

    inline LPARAM AimMessagePosition(bool report = false)
    {
        POINT movie{};
        const POINT point = AimInViewport(&movie, report);
        TC5MenuAim::Move(movie);
        return MAKELPARAM(point.x, point.y);
    }

    // DispatchMessage filters queued clicks. A synchronous legacy click can
    // also reach the focused display directly. Accept only the router's click.
    inline UINT routedClick;
    inline bool IgnoreDisplayClick(HWND window, UINT message)
    {
        if (!viewport || window != viewport) return false;
        if (message != WM_LBUTTONDOWN && message != WM_LBUTTONUP && message != WM_LBUTTONDBLCLK)
            return false;
        if (message != routedClick) return true;
        routedClick = 0;
        return false;
    }

    inline LRESULT ApplyInput(const MSG& message)
    {
        MSG translated = message;
        if (message.wParam == Aim) {
            aimX = LOWORD(message.lParam);
            aimY = HIWORD(message.lParam);
            translated.message = WM_MOUSEMOVE;
            translated.wParam = keys[VK_LBUTTON] ? MK_LBUTTON : 0;
            translated.lParam = AimMessagePosition();
            return dispatch(&translated);
        }

        const UINT action = LOBYTE(message.wParam);
        const WPARAM phase = message.wParam & ~0xFFull;
        if (action >= ARRAYSIZE(Actions) || (phase != Press && phase != Release)) return 0;
        const UINT key = Actions[action];
        const bool down = phase == Press;
        if (keys[key] == down) return 0;
        keys[key] = down;
        if (traceEvents) SetPropW(viewport, InputProperty, reinterpret_cast<HANDLE>(message.wParam));
        if (key == VK_LBUTTON) {
            translated.message = down ? WM_LBUTTONDOWN : WM_LBUTTONUP;
            translated.wParam = down ? MK_LBUTTON : 0;
            translated.lParam = AimMessagePosition(down);
            routedClick = translated.message;
            const auto result = dispatch(&translated);
            routedClick = 0;
            return result;
        } else {
            translated.message = down ? WM_KEYDOWN : WM_KEYUP;
            translated.wParam = key;
            const UINT scanCode = MapVirtualKeyW(key, MAPVK_VK_TO_VSC);
            translated.lParam = 1 | (scanCode << 16) | (down ? 0u : (3u << 30));
        }
        return dispatch(&translated);
    }

    inline LRESULT WINAPI Dispatch(const MSG* message)
    {
        if (inputMessage && message->message == inputMessage) {
            if (!viewport && message->wParam == Attach && message->hwnd) {
                viewport = message->hwnd;
                wchar_t mode[2]{};
                if (GetEnvironmentVariableW(L"TC5_LOCAL_COOP", mode, 2) == 1 && mode[0] == L'1')
                    ReadDisplayRect();
                wchar_t fill[2]{};
                if (GetEnvironmentVariableW(L"TC5_SPLIT_FILL", fill, 2) == 1 && fill[0] == L'1') {
                    // Attach can arrive while the framed startup window is still visible.
                    wchar_t value[32]{};
                    const DWORD length = GetEnvironmentVariableW(L"TC5_FILL_VIEWPORT", value, ARRAYSIZE(value));
                    long width = 0, height = 0;
                    if (length && length < ARRAYSIZE(value) &&
                        swscanf_s(value, L"%ldx%ld", &width, &height) == 2 &&
                        width > 0 && width <= 32767 && height > 0 && height <= 32767) {
                        fillSize = {width, height};
                    } else {
                        // Compatibility with launchers predating TC5_FILL_VIEWPORT.
                        RECT client{};
                        if (GetClientRect(viewport, &client) && client.right > 0 && client.bottom > 0)
                            fillSize = {client.right, client.bottom};
                    }
                }
                AimInViewport();
                SetPropW(viewport, ReadyProperty, reinterpret_cast<HANDLE>(1));
                MSG activate = *message;
                activate.message = WM_ACTIVATE;
                activate.wParam = WA_ACTIVE;
                activate.lParam = 0;
                return dispatch(&activate);
            }
            return message->hwnd == viewport ? ApplyInput(*message) : 0;
        }

        if (viewport && message->hwnd == viewport) {
            const UINT type = message->message;
            if ((type >= WM_KEYFIRST && type <= WM_KEYLAST) ||
                (type >= WM_MOUSEFIRST && type <= WM_MOUSELAST)) return 0;
            if (type == WM_KILLFOCUS || (type == WM_ACTIVATE && LOWORD(message->wParam) == WA_INACTIVE)) return 0;
        }
        return dispatch(message);
    }

    template <typename Replace>
    void InstallUser32(const char* name, IMAGE_THUNK_DATA64* address, Replace replace)
    {
        if (std::strcmp(name, "DispatchMessageW") == 0) replace(address, &Dispatch, dispatch);
        else if (std::strcmp(name, "GetActiveWindow") == 0) replace(address, &ActiveWindow, active);
        else if (std::strcmp(name, "GetForegroundWindow") == 0) replace(address, &ForegroundWindow, foreground);
        else if (std::strcmp(name, "GetFocus") == 0) replace(address, &FocusWindow, focus);
        else if (std::strcmp(name, "GetCursorPos") == 0) replace(address, &CursorPosition, cursor);
        else if (std::strcmp(name, "SetCursorPos") == 0) replace(address, &SetCursorPosition, setCursor);
        else if (std::strcmp(name, "SetCapture") == 0) replace(address, &CaptureWindow, capture);
        else if (std::strcmp(name, "ClipCursor") == 0) replace(address, &ClipPointer, clipCursor);
        else if (std::strcmp(name, "GetKeyState") == 0) replace(address, &KeyState, keyState);
    }
}
