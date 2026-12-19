#pragma once

// Only change the matching UE3 functions in the decompressed session.
// Function offsets and script sizes are for the supported package build.
namespace TC5HardMode { inline void Log(const char*); }
namespace TC5Practice {
    inline bool Matches(const unsigned char* object, unsigned vm, unsigned stored, const char* entry, size_t count) {
        unsigned sizes[] = {vm, stored};
        return std::memcmp(object + 40, sizes, sizeof(sizes)) == 0 &&
            std::memcmp(object + 48, entry, count) == 0 &&
            std::memcmp(object + 48 + stored - 3, "\x04\x0b\x53", 3) == 0;
    }

    inline void Apply(unsigned char* block) {
        static const bool ammo = GetEnvironmentVariableW(L"TC5_PRACTICE_AMMO", nullptr, 0) > 0;
        static const bool life = GetEnvironmentVariableW(L"TC5_PRACTICE_LIFE", nullptr, 0) > 0;
        static const bool full = GetEnvironmentVariableW(L"TC5_PRACTICE_FULL", nullptr, 0) > 0;
        if (full) {
            // Use each weapon's own magazine capacity when it spawns.
            auto fill = [](unsigned char* obj, unsigned vm, unsigned stored, int field) {
                if (Matches(obj, vm, stored, "\x1c", 1) &&
                    !std::memcmp(obj + field, "\xce\x56\x00\x00\x00\x01\xce\x56\x00\x00", 10)) {
                    obj[field] = obj[field + 6] = 0xcb;
                    TC5HardMode::Log("Practice: full starting magazine.\r\n");
                }
            };
            fill(block + 0x593, 467, 291, 189);
            fill(block + 0x7c7f, 514, 318, 301);
        }
        // The base enemy gun uses this same time for trajectory and hit timing.
        wchar_t speed[4]{};
        auto* wait = block + 0x10138 + 217;
        constexpr unsigned tag[] = {0x3560,0,0x18d1,0,4,0,0x3ecccccd};
        if (!std::memcmp(wait, tag, sizeof(tag)) && GetEnvironmentVariableW(L"TC5_RED_SPEED", speed, 4) == 2 &&
            (!wcscmp(speed,L"50") || !wcscmp(speed,L"75"))) {
            const float seconds = 0.4f / (speed[0] == L'5' ? 0.5f : 0.75f);
            std::memcpy(wait + 24, &seconds, sizeof(seconds));
            TC5HardMode::Log("Practice: adjusted red shot timing.\r\n");
        }
        auto* consume = block + 0x518b;
        if (ammo && Matches(consume,147,91,"\x07\x90\x00\x81\x2d\x35",6)) {
            // TCWeap_PGun.ConsumeAmmo already branches to Return when unlimited.
            consume[48] = 0x06;
            TC5HardMode::Log("Practice: player ammo enabled.\r\n");
        }
        auto* damage = block + 0x168b9;
        if (life && Matches(damage,1124,784,"\x0b\x0b\x07\x1b\x00\x72",6)) {
            // Replace the two leading no-ops in TCPlayerPawn.TakeDamage with Return Nothing.
            damage[48] = 0x04;
            TC5HardMode::Log("Practice: player protection enabled.\r\n");
        }
    }
}
