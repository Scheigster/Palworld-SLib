#pragma once

#include <windows.h>
#include <bcrypt.h>
#include <cstring>
#include <memory>
#include <new>

struct PalworldBuild {
    LONGLONG length;
    DWORD timestamp;
    DWORD imageSize;
    unsigned char sha256[32];
};

inline bool matchesGameFile(const wchar_t* path, const PalworldBuild& build) {
    HANDLE file = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_DELETE, nullptr,
                              OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (file == INVALID_HANDLE_VALUE) return false;
    LARGE_INTEGER length{};
    bool ok = GetFileSizeEx(file, &length) && length.QuadPart == build.length;
    HANDLE mapping = ok ? CreateFileMappingW(file, nullptr, PAGE_READONLY, 0, 0, nullptr) : nullptr;
    CloseHandle(file);
    if (!mapping) return false;
    auto bytes = static_cast<PUCHAR>(MapViewOfFile(mapping, FILE_MAP_READ, 0, 0, 0));
    CloseHandle(mapping);
    if (!bytes) return false;
    unsigned char hash[sizeof(build.sha256)]{};
    ok = BCRYPT_SUCCESS(BCryptHash(BCRYPT_SHA256_ALG_HANDLE, nullptr, 0, bytes, length.LowPart,
                                   hash, sizeof(hash))) && !std::memcmp(hash, build.sha256, sizeof(hash));
    UnmapViewOfFile(bytes);
    return ok;
}

inline bool supportedImage(const unsigned char* base, const PalworldBuild& build) {
    if (!base) return false;
    const auto dos = reinterpret_cast<const IMAGE_DOS_HEADER*>(base);
    // The supported executable stores both headers in the first mapped page.
    if (dos->e_magic != IMAGE_DOS_SIGNATURE || dos->e_lfanew < static_cast<LONG>(sizeof(*dos))
        || dos->e_lfanew > 4096 - static_cast<LONG>(sizeof(IMAGE_NT_HEADERS64))) return false;
    const auto nt = reinterpret_cast<const IMAGE_NT_HEADERS64*>(base + dos->e_lfanew);
    if (nt->Signature != IMAGE_NT_SIGNATURE || nt->FileHeader.Machine != IMAGE_FILE_MACHINE_AMD64
        || nt->OptionalHeader.Magic != IMAGE_NT_OPTIONAL_HDR64_MAGIC
        || nt->FileHeader.TimeDateStamp != build.timestamp || nt->OptionalHeader.SizeOfImage != build.imageSize)
        return false;
    constexpr DWORD capacity = 32768;
    std::unique_ptr<wchar_t[]> path(new (std::nothrow) wchar_t[capacity]);
    if (!path) return false;
    const auto size = GetModuleFileNameW(nullptr, path.get(), capacity);
    return size && size < capacity && matchesGameFile(path.get(), build);
}
