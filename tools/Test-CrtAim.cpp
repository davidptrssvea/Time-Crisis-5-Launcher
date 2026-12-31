// From an x64 Visual Studio developer prompt in the repo root:
// cl /std:c++17 /EHsc /W4 tools\Test-CrtAim.cpp /Fo:dist31\aim.obj /Fe:dist31\aim.exe user32.lib
// dist31\aim.exe
#define WIN32_LEAN_AND_MEAN
#include <winsock2.h>
#include <Windows.h>
#include <atomic>
#include <cassert>
#include <cstdint>
#include <cstdio>
#include <cstring>

static RECT bounds;
static LONG origin;
static unsigned reports;
static BOOL FakeClient(HWND, RECT* r) { *r = bounds; return TRUE; }
static BOOL FakeScreen(HWND, POINT* p) { p->x += origin; return TRUE; }
namespace TC5HardMode { void Log(const char*) { ++reports; } }
#define GetClientRect FakeClient
#define ClientToScreen FakeScreen
#include "../Input/TC5LocalGame.h"
#undef ClientToScreen
#undef GetClientRect

using namespace TC5LocalGame;
static unsigned char image[TC5MenuAim::EngineAddress + sizeof(void*)]{};
static std::int64_t values[4];
static MSG received;
static LRESULT WINAPI Capture(const MSG* msg) { received = *msg; return 0; }

static void Limits(SIZE size) { std::memcpy(image + 0x01697E78, &size, sizeof(size)); }
static int Pixel(unsigned value, LONG length)
{
    return static_cast<int>((value / 65535.0) * (length - 1) + 0.5);
}

int main()
{
    viewport = reinterpret_cast<HWND>(1);
    gameAxes = values;
    dispatch = Capture;
    TC5MenuAim::gameImage = image;
    fillSize = {1280,720};
    bounds = {0,0,640,480};
    Limits({640,480});
    // A render-space midpoint used as a client position drifts down and right.
    // The old path also fails the weapon clamp comparison for these limits.
    assert(AimMessagePosition() == MAKELPARAM(640,360));
    assert(values[2] != 640 && values[3] != 480);
    crtAim = true;
    assert(AimMessagePosition() == MAKELPARAM(320,240));
    assert(values[0] == 320 && values[1] == 240 && values[2] == 640 && values[3] == 480);
    const SIZE clients[] = {{640,480},{320,480},{320,480},{800,480},{400,480},
        {2560,1440},{1920,1080},{3440,1440},{912,513},{3840,2160}};
    const unsigned samples[] = {0,16384,32768,49151,65535};
    unsigned tests = 0;
    for (size_t i = 0; i < ARRAYSIZE(clients); ++i) {
        const SIZE client = clients[i];
        origin = i == 5 ? 440 : i == 6 ? -1920 : i == 7 ? 1920 : i == 2 || i == 4 ? client.cx : 0;
        bounds = {0,0,client.cx,client.cy};
        const SIZE frames[] = {{1280,720},{960,540},{640,360},{2560,1440},{1920,1080}};
        for (SIZE frame : frames) {
            displayFrame = MAKELONG(frame.cx, frame.cy);
            const SIZE limits[] = {client,frame,{800,450},{0,0},{480,480},{-1,900}};
            for (SIZE limit : limits) {
                Limits(limit);
                const SIZE axes = limit.cx <= 0 || limit.cx == limit.cy ? frame : limit;
                for (auto x : samples) for (auto y : samples) {
                    MSG msg{};
                    msg.wParam = Aim;
                    msg.lParam = MAKELPARAM(x,y);
                    ApplyInput(msg);
                    const LPARAM local = MAKELPARAM(Pixel(x,client.cx),Pixel(y,client.cy));
                    assert(received.message == WM_MOUSEMOVE && received.lParam == local);
                    POINT movie{}, screen{};
                    AimInViewport(&movie);
                    assert(movie.x == Pixel(x,frame.cx) && movie.y == Pixel(y,frame.cy));
                    assert(CursorPosition(&screen) && screen.x == origin + LOWORD(local) && screen.y == HIWORD(local));
                    msg.wParam = Press;
                    ApplyInput(msg);
                    assert(received.message == WM_LBUTTONDOWN && received.lParam == local);
                    assert(values[0] == Pixel(x,axes.cx) && values[1] == Pixel(y,axes.cy));
                    assert(values[2] == axes.cx && values[3] == axes.cy);
                    msg.wParam = Release;
                    ApplyInput(msg);
                    assert(received.message == WM_LBUTTONUP && received.lParam == local);
                    ++tests;
                }
            }
        }
    }
    assert(reports == 4);
    TC5MenuAim::gameImage = nullptr;
    displayFrame = 0;
    AimInViewport();
    assert(values[2] == 1280 && values[3] == 720);
    bounds = {0,0,400,480};
    crtAim = false;
    displayFrame = MAKELONG(960,540);
    assert(AimMessagePosition() == MAKELPARAM(959,539));
    fillSize = {};
    assert(AimMessagePosition() == MAKELPARAM(399,479));
    printf("PASS %u CRT and scaled aim cases, startup fallback and legacy routing\n", tests);
}
