#include "platform/platform.hpp"
#include "core/log.hpp"
#include <atomic>
#include <cerrno>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <thread>

#ifndef _WIN32

#include <sys/stat.h>
#include <unistd.h>
#if defined(__APPLE__)
#include <mach-o/dyld.h>
#endif

// NOTE: This file provides a non-Windows HEADLESS platform stub for compiling/running CLI
// verification suites (unit_tests, level_check, boss_sim) and portable file/save utilities.
// Interactive desktop windowing, rendering, input, and audio currently target Windows (Win32).

namespace dino {

namespace {

bool IsRegularFilePosix(const char* p) noexcept {
    struct stat st = {};
    return p && p[0] && (::stat(p, &st) == 0) && S_ISREG(st.st_mode);
}

class PosixHeadlessPlatform final : public IPlatform {
public:
    bool Init(const char*, DisplayMode mode) noexcept override {
        mode_ = mode;
        LogWarn("PosixHeadlessPlatform::Init: non-Windows build is headless-only (no interactive GUI/audio backend); main loop will exit immediately.");
        return true;
    }
    void Shutdown() noexcept override {}
    void SetWindowTitleUtf8(const char*) noexcept override {}
    void ApplyDisplayMode(DisplayMode mode) noexcept override { mode_ = mode; }
    DisplayMode GetDisplayMode() const noexcept override { return mode_; }

    PresenterKind GetPresenterKind() const noexcept override { return PRESENTER_GDI_SW; }
    const char*   GetPresenterName() const noexcept override { return "POSIX-Headless"; }
    bool          HasHardwareVsync() const noexcept override { return false; }

    bool     PollEvents() noexcept override { return false; }
    uint16_t SampleActionHeld(const KeyBindings&) const noexcept override { return 0; }
    bool     ConsumeDebugToggle() noexcept override { return false; }
    bool     ConsumeMuteToggle() noexcept override { return false; }
    bool     ConsumeLangToggle() noexcept override { return false; }
    bool     ConsumeFullscreenToggle() noexcept override { return false; }
    bool     ConsumeGuideShortcut() noexcept override { return false; }
    bool     ConsumeConfirm() noexcept override { return false; }
    bool     ConsumeCancel() noexcept override { return false; }
    int8_t   ConsumeDirectRolePick() noexcept override { return -1; }
    int      ConsumeLastKeyDown() noexcept override { return 0; }

    void   Present(const uint32_t*, const UiOverlay*, int, int) noexcept override {}
    double NowSeconds() const noexcept override {
        using clock = std::chrono::steady_clock;
        return std::chrono::duration<double>(clock::now().time_since_epoch()).count();
    }
    void PaceFrame60Hz(double frameStartSec) const noexcept override {
        double rem = FIXED_DT_D - (NowSeconds() - frameStartSec);
        if (rem > 0.001) std::this_thread::sleep_for(std::chrono::duration<double>(rem));
    }
    void SleepMs(uint32_t ms) const noexcept override {
        std::this_thread::sleep_for(std::chrono::milliseconds(ms));
    }

private:
    DisplayMode mode_ = DISP_1080P_WINDOW;
};

PosixHeadlessPlatform g_posixPlatform;

} // namespace

IPlatform& GetDefaultPlatform() noexcept { return g_posixPlatform; }

namespace PlatformFS {

bool ResolveAssetPath(const char* relPath, char* outPath, size_t outCap) noexcept {
    if (!relPath || !relPath[0] || !outPath || outCap < 16) return false;
    if (relPath[0] == '/') {
        if (!IsRegularFilePosix(relPath)) return false;
        int w = std::snprintf(outPath, outCap, "%s", relPath);
        return w > 0 && static_cast<size_t>(w) < outCap;
    }
    char exePath[1024] = {};
    bool haveExePath = false;
#if defined(__APPLE__)
    uint32_t exeCap = sizeof(exePath);
    if (_NSGetExecutablePath(exePath, &exeCap) == 0) {
        char resolvedExe[1024] = {};
        if (::realpath(exePath, resolvedExe) != nullptr) {
            std::snprintf(exePath, sizeof(exePath), "%s", resolvedExe);
        }
        haveExePath = true;
    }
#else
    ssize_t n = ::readlink("/proc/self/exe", exePath, sizeof(exePath) - 1);
    if (n > 0) {
        exePath[n] = '\0';
        haveExePath = true;
    }
#endif
    if (haveExePath) {
        char* slash = std::strrchr(exePath, '/');
        if (slash) *slash = '\0';
        const char* prefixes[4] = {"", "/..", "/../..", "/../../.."};
        for (int i = 0; i < 4; ++i) {
            int w = std::snprintf(outPath, outCap, "%s%s/%s", exePath, prefixes[i], relPath);
            if (w > 0 && static_cast<size_t>(w) < outCap && IsRegularFilePosix(outPath)) return true;
        }
    }
    if (IsRegularFilePosix(relPath)) {
        int w = std::snprintf(outPath, outCap, "%s", relPath);
        return w > 0 && static_cast<size_t>(w) < outCap;
    }
    return false;
}

void InitSessionLogger() noexcept {
    Logger::SetLogFilePath("dino_log.txt");
    Logger::ResetSessionLog();
}

bool WriteSaveDataAt(const char* path, const SaveData& save) noexcept {
    if (!path || !path[0]) return false;
    static std::atomic<uint32_t> s_tmpSeq{0u};
    const uint32_t seq = s_tmpSeq.fetch_add(1u, std::memory_order_relaxed);
    char tmp[1088] = {};
    int tn = std::snprintf(tmp, sizeof(tmp), "%s.%lu.%u.tmp",
                           path, static_cast<unsigned long>(::getpid()), static_cast<unsigned>(seq));
    if (tn <= 0 || static_cast<size_t>(tn) >= sizeof(tmp)) return false;
    FILE* f = std::fopen(tmp, "wb");
    if (!f) return false;
    size_t w = std::fwrite(&save, 1, sizeof(SaveData), f);
    bool flushOk = (std::fflush(f) == 0);
    bool syncOk  = flushOk && (::fsync(::fileno(f)) == 0);
    bool closeOk = (std::fclose(f) == 0);
    if (w != sizeof(SaveData) || !flushOk || !syncOk || !closeOk || std::rename(tmp, path) != 0) {
        std::remove(tmp);
        return false;
    }
    return true;
}

static bool BackupCorruptSaveFilePosix(const char* path) noexcept {
    if (!path || !path[0]) return false;
    char bak[1088] = {};
    int bn = std::snprintf(bak, sizeof(bak), "%s.bak", path);
    if (bn <= 0 || static_cast<size_t>(bn) >= sizeof(bak)) return false;
    FILE* src = std::fopen(path, "rb");
    if (!src) return false;
    FILE* dst = std::fopen(bak, "wb");
    if (!dst) { std::fclose(src); return false; }
    uint8_t buf[512];
    size_t n = 0;
    bool ok = true;
    while ((n = std::fread(buf, 1, sizeof(buf), src)) > 0) {
        if (std::fwrite(buf, 1, n, dst) != n) { ok = false; break; }
    }
    if (std::ferror(src) != 0 || std::ferror(dst) != 0) ok = false;
    if (std::fflush(dst) != 0) ok = false;
    if (ok && ::fsync(::fileno(dst)) != 0) ok = false;
    if (std::fclose(dst) != 0) ok = false;
    std::fclose(src);
    if (!ok) std::remove(bak);
    return ok;
}

bool LoadSaveDataAt(const char* path, SaveData& outSave, SaveLoadStatus* outStatus, uint32_t* outFromVersion) noexcept {
    outSave.SetDefaults();
    if (outStatus) *outStatus = SAVE_LOAD_NOT_FOUND;
    if (outFromVersion) *outFromVersion = 0u;
    FILE* f = path ? std::fopen(path, "rb") : nullptr;
    if (!f) {
        if (path && path[0] && errno != ENOENT) {
            if (outStatus) *outStatus = SAVE_LOAD_IO_ERROR;
        }
        return false;
    }
    uint8_t raw[512] = {};
    size_t n = std::fread(raw, 1, sizeof(raw), f);
    bool readErr = (std::ferror(f) != 0);
    std::fclose(f);
    if (readErr) {
        if (outStatus) *outStatus = SAVE_LOAD_IO_ERROR;
        return false;
    }
    if (n < sizeof(SaveHeader)) {
        BackupCorruptSaveFilePosix(path);
        if (outStatus) *outStatus = SAVE_LOAD_RESET_CORRUPT;
        return false;
    }
    SaveHeader hdr = {};
    std::memcpy(&hdr, raw, sizeof(SaveHeader));
    if (outFromVersion) *outFromVersion = hdr.version;
    if (hdr.magic == SaveData::MAGIC && hdr.version == SaveData::CURRENT_VERSION && n == sizeof(SaveData)) {
        std::memcpy(&outSave, raw, sizeof(SaveData));
        outSave.Sanitize();
        if (outStatus) *outStatus = SAVE_LOAD_OK;
        return true;
    }
    if (hdr.magic == SaveData::MAGIC && hdr.version == 2u && n == sizeof(SaveDataV2)) {
        SaveDataV2 oldV2 = {};
        std::memcpy(&oldV2, raw, sizeof(SaveDataV2));
        MigrateSaveV2ToV3(oldV2, outSave);
        WriteSaveDataAt(path, outSave);
        if (outStatus) *outStatus = SAVE_LOAD_MIGRATED;
        return true;
    }
    if (hdr.magic == SaveData::MAGIC && hdr.version == 1u && n == sizeof(SaveDataV1)) {
        SaveDataV1 oldV1 = {};
        std::memcpy(&oldV1, raw, sizeof(SaveDataV1));
        MigrateSaveV1ToV3(oldV1, outSave);
        WriteSaveDataAt(path, outSave);
        if (outStatus) *outStatus = SAVE_LOAD_MIGRATED;
        return true;
    }
    BackupCorruptSaveFilePosix(path);
    if (outStatus) *outStatus = SAVE_LOAD_RESET_CORRUPT;
    return false;
}

bool LoadSaveData(SaveData& outSave, SaveLoadStatus* outStatus, uint32_t* outFromVersion) noexcept {
    return LoadSaveDataAt("dino_save.dat", outSave, outStatus, outFromVersion);
}

bool WriteSaveData(const SaveData& save) noexcept {
    return WriteSaveDataAt("dino_save.dat", save);
}

const char* VkToShortName(uint16_t vk) noexcept {
    static constexpr char kLetters[26][2] = {
        "A","B","C","D","E","F","G","H","I","J","K","L","M",
        "N","O","P","Q","R","S","T","U","V","W","X","Y","Z"
    };
    static constexpr char kDigits[10][2] = {
        "0","1","2","3","4","5","6","7","8","9"
    };
    if (vk >= 'A' && vk <= 'Z') return kLetters[vk - 'A'];
    if (vk >= '0' && vk <= '9') return kDigits[vk - '0'];
    switch (vk) {
        case 0x20: return "SPACE";
        case 0x10:
        case 0xA0:
        case 0xA1: return "SHIFT";
        case 0x11: return "CTRL";
        case 0x1B: return "ESC";
        case 0x0D: return "ENTER";
        case 0x25: return "LEFT";
        case 0x27: return "RIGHT";
        case 0x26: return "UP";
        case 0x28: return "DOWN";
        case 0x09: return "TAB";
        default:   return "KEY";
    }
}

void ShowErrorBox(const char* title, const char* msg) noexcept {
    std::fprintf(stderr, "[ERROR] %s: %s\n", title ? title : "Error", msg ? msg : "");
}

bool RenderSnapshot1080pBmp(const char*, const uint32_t*, const UiOverlay*) noexcept { return false; }

} // namespace PlatformFS

} // namespace dino

#endif // !_WIN32
