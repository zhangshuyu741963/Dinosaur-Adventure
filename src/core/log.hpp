#pragma once

#include <cstdio>
#include <cstdarg>
#include <cstring>
#ifdef _WIN32
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#endif

namespace dino {

// Lightweight zero-heap diagnostic logger writing to dino_log.txt (and stderr in CLI tools).
// Called only on lifecycle/error events (Init, LoadLevel, Save/Load, Shutdown) — never in 60Hz tick!
struct Logger {
    static inline char logPath_[520] = "dino_log.txt";
    static inline bool fileEnabled_  = false;

    static FILE* OpenLogFile(const char* path, bool append) noexcept {
        if (!path || !path[0]) return nullptr;
#ifdef _WIN32
        wchar_t wPath[520] = {};
        int n = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, -1, wPath, 520);
        if (n <= 0) n = MultiByteToWideChar(CP_ACP, 0, path, -1, wPath, 520);
        if (n > 0) return _wfopen(wPath, append ? L"ab" : L"wb");
        return nullptr;
#else
        return std::fopen(path, append ? "ab" : "wb");
#endif
    }

    static void SetLogFilePath(const char* path) noexcept {
        if (path && path[0]) {
            std::snprintf(logPath_, sizeof(logPath_), "%s", path);
            fileEnabled_ = true;
        }
    }

    static bool ResetSessionLog() noexcept {
        if (!fileEnabled_) return false;
        FILE* f = OpenLogFile(logPath_, false);
        if (f) {
            std::fputs("=== Dino Adventure Diagnostic Log ===\n", f);
            std::fclose(f);
            return true;
        }
        return false;
    }

    static void Write(const char* level, const char* fmt, ...) noexcept {
        char buf[384];
        va_list args;
        va_start(args, fmt);
        std::vsnprintf(buf, sizeof(buf), fmt, args);
        va_end(args);

        if (fileEnabled_) {
            FILE* f = OpenLogFile(logPath_, true);
            if (f) {
                std::fprintf(f, "[%s] %s\n", level, buf);
                std::fclose(f);
            }
        }
    }
};

inline void LogInfo(const char* fmt, ...) noexcept {
    char buf[384];
    va_list args;
    va_start(args, fmt);
    std::vsnprintf(buf, sizeof(buf), fmt, args);
    va_end(args);
    Logger::Write("INFO", "%s", buf);
}

inline void LogWarn(const char* fmt, ...) noexcept {
    char buf[384];
    va_list args;
    va_start(args, fmt);
    std::vsnprintf(buf, sizeof(buf), fmt, args);
    va_end(args);
    Logger::Write("WARN", "%s", buf);
}

inline void LogErr(const char* fmt, ...) noexcept {
    char buf[384];
    va_list args;
    va_start(args, fmt);
    std::vsnprintf(buf, sizeof(buf), fmt, args);
    va_end(args);
    Logger::Write("ERROR", "%s", buf);
}

} // namespace dino
