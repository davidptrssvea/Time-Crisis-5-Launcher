#pragma once

#include "TC5HardModeScript.h"
#include "TC5Practice.h"
#include "TC5FreePlay.h"
#include "TC5PedalStart.h"

namespace TC5HardMode
{
    using Uncompress = bool (*)(int, void*, int, const void*, int, int);
    inline Uncompress originalUncompress;
    inline bool hardMode;
    inline int selectedDifficulty;

    inline bool freePlay;

    inline void Log(const char* message)
    {
        wchar_t path[MAX_PATH];
        DWORD length = GetEnvironmentVariableW(L"TC5_HARD_MODE_LOG", path, ARRAYSIZE(path));
        if (!length || length >= ARRAYSIZE(path)) return;
        HANDLE file = CreateFileW(path, FILE_APPEND_DATA, FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr,
                                  OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
        if (file == INVALID_HANDLE_VALUE) return;
        DWORD written;
        WriteFile(file, message, static_cast<DWORD>(std::strlen(message)), &written, nullptr);
        CloseHandle(file);
    }

    inline void ApplyDifficulty(unsigned char* block)
    {
        using namespace TC5HardModeScript;
        static_assert(DifficultyObjectInBlock + DifficultyExpression + sizeof(ArcadeDifficultyExpression) <= 0x20000,
                      "Difficulty script must fit its compression block.");
        auto* object = block + DifficultyObjectInBlock;
        unsigned virtualSize;
        std::memcpy(&virtualSize, object + SizeField, sizeof(virtualSize));
        auto* expression = object + DifficultyExpression;
        if (virtualSize != StockDifficultyVirtualSize ||
            std::memcmp(expression, ArcadeDifficultyExpression, sizeof(ArcadeDifficultyExpression))) return;
        for (const auto& jump : DifficultyJumps) {
            if (std::memcmp(object + jump.offset, &jump.stock, sizeof(jump.stock))) return;
        }

        std::memcpy(object + SizeField, &SelectedDifficultyVirtualSize, sizeof(SelectedDifficultyVirtualSize));
        // EX_IntConstByte followed by enough EX_Nothing statements to keep
        // the serialized object size stable.
        std::memset(expression, 0x0b, sizeof(ArcadeDifficultyExpression));
        expression[0] = 0x2c;
        expression[1] = static_cast<unsigned char>(selectedDifficulty);
        for (const auto& jump : DifficultyJumps) {
            std::memcpy(object + jump.offset, &jump.selected, sizeof(jump.selected));
        }
        constexpr const char* messages[] = {
            "Arcade difficulty: Very Easy.\r\n", "Arcade difficulty: Easy.\r\n",
            "Arcade difficulty: Normal.\r\n", "Arcade difficulty: Hard.\r\n", "Arcade difficulty: Very Hard.\r\n"
        };
        Log(messages[selectedDifficulty]);
    }

    inline void ApplyCreditStart(unsigned char* block)
    {
        constexpr size_t scriptOffset = 0x1b7ab;
        constexpr unsigned char sizes[] = { 0x73, 0x01, 0, 0, 0x1b, 0x01, 0, 0 };
        constexpr unsigned char coinCondition[] = {
            0x84, 0x84, 0x82, 0x82, 0x9a, 0x1b, 0x09, 0x1c, 0, 0, 0, 0, 0, 0, 0x16,
            0x1b, 0x6e, 0x1a, 0, 0, 0, 0, 0, 0, 0x16, 0x16
        };
        auto* script = block + scriptOffset;
        auto* condition = script + 0x8b;
        if (std::memcmp(script + 0x28, sizes, sizeof(sizes)) ||
            std::memcmp(condition, coinCondition, sizeof(coinCondition))) return;

        // TCArcadeIO.UpdateUseCredit already checks bIsCanUseCredit and bAddCoin.
        // On a coin press, accept a balance at or above the price using EX_GreaterEqual_IntInt.
        condition[4] = 0x99;
        if (freePlay) {
            // The cabinet Start action is valid even when the game costs zero.
            constexpr unsigned char positiveCost[] = { 0x97, 0x1b, 0x6e, 0x1a, 0, 0, 0, 0, 0, 0, 0x16, 0x25, 0x16 };
            auto* cost = condition + sizeof(coinCondition) + 3;
            if (std::memcmp(cost, positiveCost, sizeof(positiveCost))) return;
            cost[0] = 0x99;
            Log("Free Play enabled for the cabinet session.\r\n");
        } else Log("Arcade credit start accepts a surplus balance.\r\n");
    }

    inline bool UncompressWithHardMode(int flags, void* output, int outputSize,
                                       const void* input, int inputSize, int padded)
    {
        bool succeeded = originalUncompress(flags, output, outputSize, input, inputSize, padded);
        if (!succeeded || (flags & 15) != 2 || outputSize != 0x20000) return succeeded;

        auto* block = static_cast<unsigned char*>(output);
        TC5Practice::Apply(block);
        if (freePlay) TC5FreePlay::Apply(block);
        ApplyCreditStart(block);
        TC5PedalStart::Apply(block);
        if (selectedDifficulty >= 0) ApplyDifficulty(block);
        if (!hardMode) return succeeded;

        using namespace TC5HardModeScript;
        static_assert(sizeof(OriginalTail) == sizeof(HardTail), "Replacement must fit its script region.");
        static_assert(ScriptObjectInBlock + PatchStart + sizeof(HardTail) <= 0x20000, "Script must fit its compression block.");
        auto* object = static_cast<unsigned char*>(output) + ScriptObjectInBlock;
        unsigned virtualSize;
        std::memcpy(&virtualSize, object + SizeField, sizeof(virtualSize));
        auto* tail = object + PatchStart;
        if (virtualSize != OriginalVirtualSize || std::memcmp(tail, OriginalTail, sizeof(OriginalTail))) return succeeded;
        std::memcpy(object + SizeField, &HardVirtualSize, sizeof(HardVirtualSize));
        std::memcpy(tail, HardTail, sizeof(HardTail));
        Log("Ultimate enabled in the enemy projectile script.\r\n");
        return succeeded;
    }

    inline void WriteJump(unsigned char* code, const void* target)
    {
        // AMD64 RIP-relative indirect jump to a pointer stored after the instruction.
        const unsigned char jump[] = { 0xff, 0x25, 0, 0, 0, 0 };
        std::memcpy(code, jump, sizeof(jump));
        std::memcpy(code + sizeof(jump), &target, sizeof(target));
    }

    inline void Install(bool enableHardMode, int difficulty, bool enableFreePlay)
    {
        constexpr std::uintptr_t uncompressRva = 0xABBF0;
        const unsigned char prologue[] = {
            0x40, 0x53, 0x48, 0x83, 0xec, 0x20, 0x83, 0xe1, 0x0f, 0x4d, 0x8b, 0xd1, 0x45, 0x8b, 0xd8
        };
        constexpr size_t jumpSize = 14;
        auto* image = reinterpret_cast<unsigned char*>(GetModuleHandleW(nullptr));
        if (!image) return;
        const auto* dos = reinterpret_cast<const IMAGE_DOS_HEADER*>(image);
        if (dos->e_magic != IMAGE_DOS_SIGNATURE) return;
        const auto* pe = reinterpret_cast<const IMAGE_NT_HEADERS64*>(image + dos->e_lfanew);
        if (pe->Signature != IMAGE_NT_SIGNATURE || pe->OptionalHeader.Magic != IMAGE_NT_OPTIONAL_HDR64_MAGIC ||
            pe->OptionalHeader.SizeOfImage < uncompressRva + sizeof(prologue)) return;
        auto* entry = image + uncompressRva;
        if (std::memcmp(entry, prologue, sizeof(prologue))) return;

        // Only position-independent whole instructions are copied from the entry.
        auto* trampoline = static_cast<unsigned char*>(VirtualAlloc(nullptr, sizeof(prologue) + jumpSize,
                                              MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE));
        if (!trampoline) return;
        std::memcpy(trampoline, prologue, sizeof(prologue));
        WriteJump(trampoline + sizeof(prologue), entry + sizeof(prologue));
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
        hardMode = enableHardMode;

        freePlay = enableFreePlay;
        selectedDifficulty = difficulty;
        originalUncompress = reinterpret_cast<Uncompress>(trampoline);
        WriteJump(entry, reinterpret_cast<const void*>(&UncompressWithHardMode));
        entry[jumpSize] = 0x90;
        FlushInstructionCache(GetCurrentProcess(), entry, sizeof(prologue));
        DWORD unused;
        VirtualProtect(entry, sizeof(prologue), protection, &unused);
    }
}

