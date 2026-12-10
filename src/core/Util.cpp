#include "Util.hpp"

#include <fts.h>
#include <pwd.h>
#include <sys/stat.h>
#include <unistd.h>

#include <cctype>
#include <cstdio>
#include <cstdlib>
#include <memory>
#include <mutex>

namespace broomservice {

std::string formatBytes(uint64_t bytes) {
    static const char* units[] = {"B", "KB", "MB", "GB", "TB", "PB"};
    double value = static_cast<double>(bytes);
    int unit = 0;
    while (value >= 1000.0 && unit < 5) {
        value /= 1000.0;
        ++unit;
    }
    char buf[32];
    if (unit == 0) {
        std::snprintf(buf, sizeof buf, "%llu B", static_cast<unsigned long long>(bytes));
    } else if (value >= 100.0) {
        std::snprintf(buf, sizeof buf, "%.0f %s", value, units[unit]);
    } else {
        std::snprintf(buf, sizeof buf, "%.1f %s", value, units[unit]);
    }
    return buf;
}

std::string formatMemory(uint64_t bytes) {
    static const char* units[] = {"B", "KB", "MB", "GB", "TB"};
    double value = static_cast<double>(bytes);
    int unit = 0;
    while (value >= 1024.0 && unit < 4) {
        value /= 1024.0;
        ++unit;
    }
    char buf[32];
    std::snprintf(buf, sizeof buf, unit >= 3 ? "%.2f %s" : "%.0f %s", value, units[unit]);
    return buf;
}

std::string homeDirectory() {
    if (const char* h = std::getenv("HOME"); h && *h) return h;
    if (passwd* pw = getpwuid(getuid())) return pw->pw_dir;
    return "/";
}

std::string toLower(std::string_view s) {
    std::string out(s);
    for (auto& c : out) c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
    return out;
}

std::vector<std::string> split(std::string_view s, char sep) {
    std::vector<std::string> parts;
    size_t start = 0;
    while (true) {
        size_t pos = s.find(sep, start);
        parts.emplace_back(s.substr(start, pos == std::string_view::npos ? std::string_view::npos : pos - start));
        if (pos == std::string_view::npos) break;
        start = pos + 1;
    }
    return parts;
}

std::string basename(std::string_view path) {
    while (path.size() > 1 && path.back() == '/') path.remove_suffix(1);
    size_t pos = path.rfind('/');
    return std::string(pos == std::string_view::npos ? path : path.substr(pos + 1));
}

namespace {
std::mutex gExcludedMutex;
std::shared_ptr<const std::vector<std::string>> gExcluded = std::make_shared<std::vector<std::string>>();

bool isPhotosLibrary(std::string_view path) {
    for (const char* ext : {".photoslibrary", ".photolibrary"})
        if (endsWith(path, ext)) return true;
    return endsWith(path, "/Library/Photos");
}
}  // namespace

void setExcludedPaths(std::vector<std::string> paths) {
    auto list = std::make_shared<const std::vector<std::string>>(std::move(paths));
    std::lock_guard<std::mutex> lock(gExcludedMutex);
    gExcluded = std::move(list);
}

bool isExcludedPath(std::string_view path) {
    if (isPhotosLibrary(path)) return true;
    std::shared_ptr<const std::vector<std::string>> list;
    {
        std::lock_guard<std::mutex> lock(gExcludedMutex);
        list = gExcluded;
    }
    for (const auto& root : *list)
        if (path == root || (startsWith(path, root) && path.size() > root.size() && path[root.size()] == '/')) return true;
    return false;
}

uint64_t allocatedSize(const std::string& path, const std::atomic<bool>* cancel) {
    if (isExcludedPath(path)) return 0;
    char* paths[] = {const_cast<char*>(path.c_str()), nullptr};
    FTS* fts = fts_open(paths, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nullptr);
    if (!fts) return 0;
    uint64_t total = 0;
    while (FTSENT* e = fts_read(fts)) {
        if (cancel && cancel->load(std::memory_order_relaxed)) break;
        switch (e->fts_info) {
            case FTS_D:
                if (e->fts_level > 0 && isExcludedPath(e->fts_path)) fts_set(fts, e, FTS_SKIP);
                break;
            case FTS_F:
            case FTS_SL:
            case FTS_DEFAULT:
                total += static_cast<uint64_t>(e->fts_statp->st_blocks) * 512ULL;
                break;
            default:
                break;
        }
    }
    fts_close(fts);
    return total;
}

bool pathExists(const std::string& path) {
    struct stat st;
    return lstat(path.c_str(), &st) == 0;
}

std::string runCommand(const std::string& cmd) {
    std::string out;
    FILE* pipe = popen(cmd.c_str(), "r");
    if (!pipe) return out;
    char buf[8192];
    size_t n;
    while ((n = fread(buf, 1, sizeof buf, pipe)) > 0) out.append(buf, n);
    pclose(pipe);
    return out;
}

std::string shellQuote(const std::string& s) {
    std::string out = "'";
    for (char c : s) {
        if (c == '\'') out += "'\\''";
        else out += c;
    }
    return out + "'";
}

}  // namespace broomservice
