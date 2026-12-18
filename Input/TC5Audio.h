#pragma once

#include <xaudio2.h>
#include <initializer_list>

namespace TC5Audio
{
    inline const unsigned char* image;
    inline float game, attract;
    inline std::atomic<float> gain{1.0f};
    using NeedsData = int (*)(void*, unsigned*);
    inline NeedsData originalNeedsData;

    inline int Level(const wchar_t* name)
    {
        wchar_t value[4];
        const DWORD length = GetEnvironmentVariableW(name, value, ARRAYSIZE(value));
        if (!length || length >= ARRAYSIZE(value)) return -1;
        int level = 0;
        for (DWORD i = 0; i < length; ++i) {
            if (value[i] < L'0' || value[i] > L'9') return -1;
            level = level * 10 + value[i] - L'0';
        }
        return level <= 100 ? level : -1;
    }

    // The title and the interactive selection menus share TC5_Attract.
    // Only the demo has an active TCGFx_AttractHUD. Keep demo volume during boot.
    inline bool SelectionMenu(const void* const* names, int nameCount)
    {
        using TC5MenuAim::Field;
        const auto engine = Field<const void*>(image, TC5MenuAim::EngineAddress);
        if (!engine) return false;
        bool menu = false;
        for (auto offset : {0x1c, 0xe4}) {
            const auto list = Field<const void* const*>(engine, offset);
            const int count = Field<int>(engine, offset + sizeof(void*));
            if (!list || count > 256) continue;
            for (int i = 0; i < count; ++i) {
                const auto movie = list[i];
                if (!movie || !Field<int>(movie, 0x68)) continue;
                const auto player = Field<const void*>(movie, 0x70);
                if (!player) continue;
                const int id = Field<int>(player, 0x48);
                if (id <= 0 || id >= nameCount || !names[id]) continue;
                const auto entry = static_cast<const unsigned char*>(names[id]);
                if (Field<unsigned>(entry, 8) & 1) {
                    const auto name = reinterpret_cast<const wchar_t*>(entry + 0x14);
                    if (!_wcsicmp(name, L"TCGFx_AttractHUD")) return false;
                    if (!_wcsicmp(name, L"TCGFxMoviePlayerBase")) menu = true;
                } else {
                    const auto name = reinterpret_cast<const char*>(entry + 0x14);
                    if (!_stricmp(name, "TCGFx_AttractHUD")) return false;
                    if (!_stricmp(name, "TCGFxMoviePlayerBase")) menu = true;
                }
            }
        }
        return menu;
    }

    // XAudio 2.7 uses an index for CreateMasteringVoice. Resolve the saved ID
    // on the game's own engine so a Windows device reorder cannot swap players.
    inline wchar_t endpoint[256]{};
    inline HRESULT CreateOutput(void* engine, void** voice, unsigned, unsigned rate)
    {
        const auto table = *static_cast<void***>(engine);
        using Count = HRESULT (*)(void*, UINT*);
        using Details = HRESULT (*)(void*, UINT, void*);
        using Create = HRESULT (*)(void*, void**, UINT, UINT, UINT, UINT, void*);
        auto create = reinterpret_cast<Create>(table[10]);
        UINT count = 0;
        if (SUCCEEDED(reinterpret_cast<Count>(table[3])(engine, &count))) {
            for (UINT i = 1; i < count; ++i) {
                alignas(8) wchar_t details[1024]{};
                if (SUCCEEDED(reinterpret_cast<Details>(table[4])(engine, i, details)) &&
                    !_wcsicmp(details, endpoint)) {
                    if (SUCCEEDED(create(engine, voice, 0, rate, 0, i, nullptr))) return S_OK;
                    break;
                }
            }
        }
        return create(engine, voice, 0, rate, 0, 0, nullptr);
    }

    inline void SelectOutput(unsigned char* base)
    {
        const DWORD length = GetEnvironmentVariableW(L"TC5_AUDIO_DEVICE", endpoint, ARRAYSIZE(endpoint));
        if (!length || length >= ARRAYSIZE(endpoint)) return;
        // Supported x64 build: keep engine, voice destination and sample rate
        // in the original argument registers. The wrapper supplies defaults.
        constexpr unsigned char stock[] = {
            0x48,0x89,0x5c,0x24,0x30, 0x45,0x33,0xc0, 0x89,0x5c,0x24,0x28,
            0x89,0x5c,0x24,0x20, 0xff,0x50,0x50
        };
        auto site = base + 0xb9d141;
        if (std::memcmp(site, stock, sizeof(stock))) return;
        unsigned char call[sizeof(stock)];
        std::memset(call, 0x90, sizeof(call));
        call[0] = 0x48;
        call[1] = 0xb8;
        const auto target = &CreateOutput;
        std::memcpy(call + 2, &target, sizeof(target));
        call[10] = 0xff;
        call[11] = 0xd0;
        TC5LocalGame::WriteCode(site, call, sizeof(call));
    }

    // Read UE3 objects only on the game thread. Keep the last mix through
    // transitions where there is no world or package yet.
    inline void UpdateMap()
    {
        if (!image || game == attract) return;
        using TC5MenuAim::Field;
        const auto world = Field<const void*>(image, TC5MenuAim::WorldAddress);
        const auto package = world ? Field<const void*>(world, 0x40) : nullptr;
        if (!package) return;
        constexpr size_t namesRva = 0x17bce70;
        const auto names = Field<const void* const*>(image, namesRva);
        const int index = Field<int>(package, 0x48);
        if (!names || index <= 0 || index >= Field<int>(image, namesRva + 8)) return;
        const auto entry = static_cast<const unsigned char*>(names[index]);
        if (!entry) return;
        const bool demo = (Field<unsigned>(entry, 8) & 1)
            ? !_wcsicmp(reinterpret_cast<const wchar_t*>(entry + 0x14), L"TC5_Attract")
            : !_stricmp(reinterpret_cast<const char*>(entry + 0x14), "TC5_Attract");
        gain.store(demo && !SelectionMenu(names, Field<int>(image, namesRva + 8)) ? attract : game, std::memory_order_relaxed);
    }

    // Use this instance's mastering voice on its audio thread. No system
    // mixer changes, retained voice pointers or shared state between players.
    inline int CheckAudio(void* sink, unsigned* buffers)
    {
        auto voice = TC5MenuAim::Field<IXAudio2MasteringVoice*>(sink, 0x30);
        if (voice) {
            const float target = gain.load(std::memory_order_relaxed);
            float current;
            voice->GetVolume(&current);
            if (current != target) voice->SetVolume(target);
        }
        return originalNeedsData(sink, buffers);
    }

    inline void Install(unsigned char* base, size_t size)
    {
        const int gameLevel = Level(L"TC5_GAME_VOLUME");
        const int attractLevel = Level(L"TC5_ATTRACT_VOLUME");

        // Supported x64 build only. Validate the XAudio2 output class, its
        // buffer query and the location passed to CreateMasteringVoice.
        constexpr size_t table = 0x1436730;
        constexpr unsigned char master[] = {0x48, 0x8d, 0x57, 0x30};
        if (size < TC5MenuAim::WorldAddress + sizeof(void*) ||
            std::memcmp(base + 0xb9d13d, master, sizeof(master)) ||
            TC5MenuAim::Field<void*>(base, table + 8) != base + 0xb9d240 ||
            TC5MenuAim::Field<void*>(base, table + 0x38) != base + 0xb9d6c0 ||
            TC5MenuAim::Field<void*>(base, table + 0x40) != base + 0xb9d4c0) return;

        SelectOutput(base);
        if (gameLevel < 0 || attractLevel < 0 || (gameLevel == 100 && attractLevel == 100)) return;
        auto slot = reinterpret_cast<void**>(base + table + 0x38);
        DWORD protection;
        if (!VirtualProtect(slot, sizeof(*slot), PAGE_READWRITE, &protection)) return;
        image = base;
        game = gameLevel / 100.0f;
        attract = attractLevel / 100.0f;
        gain.store(attract, std::memory_order_relaxed);
        originalNeedsData = reinterpret_cast<NeedsData>(*slot);
        InterlockedExchangePointer(slot, reinterpret_cast<void*>(&CheckAudio));
        DWORD ignored;
        VirtualProtect(slot, sizeof(*slot), protection, &ignored);
    }
}
