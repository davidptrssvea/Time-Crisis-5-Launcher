#pragma once

#include <xaudio2.h>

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
        gain.store(demo ? attract : game, std::memory_order_relaxed);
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
        if (gameLevel < 0 || attractLevel < 0 || (gameLevel == 100 && attractLevel == 100)) return;
        // Supported x64 build only. Validate the XAudio2 output class, its
        // buffer query and the location passed to CreateMasteringVoice.
        constexpr size_t table = 0x1436730;
        constexpr unsigned char master[] = {0x48, 0x8d, 0x57, 0x30};
        if (size < TC5MenuAim::WorldAddress + sizeof(void*) ||
            std::memcmp(base + 0xb9d13d, master, sizeof(master)) ||
            TC5MenuAim::Field<void*>(base, table + 8) != base + 0xb9d240 ||
            TC5MenuAim::Field<void*>(base, table + 0x38) != base + 0xb9d6c0 ||
            TC5MenuAim::Field<void*>(base, table + 0x40) != base + 0xb9d4c0) return;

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
