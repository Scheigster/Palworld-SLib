#pragma once

#include <windows.h>
#include <bcrypt.h>
#include <cstring>
#include <memory>
#include <new>

// Palworld 1.0.5 Steam Win64. Never resolve a game address on an unknown build.
inline bool matchesGameFile(const wchar_t* path) {
    HANDLE file = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_DELETE, nullptr,
                              OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (file == INVALID_HANDLE_VALUE) return false;
    LARGE_INTEGER length{};
    bool ok = GetFileSizeEx(file, &length) && length.QuadPart == 161802312;
    HANDLE mapping = ok ? CreateFileMappingW(file, nullptr, PAGE_READONLY, 0, 0, nullptr) : nullptr;
    CloseHandle(file);
    if (!mapping) return false;
    auto bytes = static_cast<PUCHAR>(MapViewOfFile(mapping, FILE_MAP_READ, 0, 0, 0));
    CloseHandle(mapping);
    if (!bytes) return false;
    constexpr unsigned char expected[] = {
        0xe5,0x90,0xb5,0xe7,0xbf,0xaa,0x3f,0xea,0x40,0xfa,0xb1,0xa0,0x2c,0xc7,0x2c,0x8f,
        0xc5,0xfd,0x6f,0x86,0x31,0xef,0x23,0x08,0xe9,0x5a,0xc5,0x6c,0x25,0x19,0x58,0x37
    };
    unsigned char hash[sizeof(expected)]{};
    ok = BCRYPT_SUCCESS(BCryptHash(BCRYPT_SHA256_ALG_HANDLE, nullptr, 0, bytes, length.LowPart,
                                   hash, sizeof(hash))) && !std::memcmp(hash, expected, sizeof(hash));
    UnmapViewOfFile(bytes);
    return ok;
}

inline bool supportedImage(const unsigned char* base) {
    if (!base) return false;
    const auto dos = reinterpret_cast<const IMAGE_DOS_HEADER*>(base);
    // The supported executable stores both headers in the first mapped page (NT offset 0x240).
    if (dos->e_magic != IMAGE_DOS_SIGNATURE || dos->e_lfanew < static_cast<LONG>(sizeof(*dos))
        || dos->e_lfanew > 4096 - static_cast<LONG>(sizeof(IMAGE_NT_HEADERS64))) return false;
    const auto nt = reinterpret_cast<const IMAGE_NT_HEADERS64*>(base + dos->e_lfanew);
    if (nt->Signature != IMAGE_NT_SIGNATURE || nt->FileHeader.Machine != IMAGE_FILE_MACHINE_AMD64
        || nt->OptionalHeader.Magic != IMAGE_NT_OPTIONAL_HDR64_MAGIC
        || nt->FileHeader.TimeDateStamp != 0x6aa377c1 || nt->OptionalHeader.SizeOfImage != 0xa011000)
        return false;
    constexpr DWORD capacity = 32768;
    std::unique_ptr<wchar_t[]> path(new (std::nothrow) wchar_t[capacity]);
    if (!path) return false;
    const auto size = GetModuleFileNameW(nullptr, path.get(), capacity);
    return size && size < capacity && matchesGameFile(path.get());
}
