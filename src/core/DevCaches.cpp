#include "DevCaches.hpp"

#include <dirent.h>
#include <sys/stat.h>

#include <algorithm>

#include "Util.hpp"

namespace broomservice {
namespace {

constexpr uint64_t kMinSize = 1000ULL * 1000;

struct Location {
    const char* tool;
    const char* label;
    const char* path;      // 홈 기준
    bool children;         // true면 안의 항목(프로젝트, 버전 등)을 하나씩 보여 준다
    bool regenerates;
    const char* note;
};

const char* const kRebuild = "다음 빌드 때 다시 만들어짐";
const char* const kRedownload = "필요할 때 다시 내려받음";
const char* const kCache = "필요할 때 다시 만들어짐";

const Location kLocations[] = {
    {"Xcode", "DerivedData", "Library/Developer/Xcode/DerivedData", true, true, kRebuild},
    {"Xcode", "iOS 기기 지원 파일", "Library/Developer/Xcode/iOS DeviceSupport", true, true,
     "기기를 연결하면 다시 만들어짐"},
    {"Xcode", "watchOS 기기 지원 파일", "Library/Developer/Xcode/watchOS DeviceSupport", true, true,
     "기기를 연결하면 다시 만들어짐"},
    {"Xcode", "보관함(Archives)", "Library/Developer/Xcode/Archives", true, false,
     "다시 만들어지지 않음 (배포 보관본)"},
    {"Xcode", "캐시", "Library/Caches/com.apple.dt.Xcode", false, true, kCache},
    {"iOS 시뮬레이터", "시뮬레이터 캐시", "Library/Developer/CoreSimulator/Caches", false, true, kCache},
    {"Homebrew", "다운로드 캐시", "Library/Caches/Homebrew", false, true, kRedownload},
    {"npm", "패키지 캐시", ".npm/_cacache", false, true, kRedownload},
    {"Yarn", "패키지 캐시", "Library/Caches/Yarn", false, true, kRedownload},
    {"pnpm", "패키지 저장소", "Library/pnpm/store", false, true, kRedownload},
    {"pip", "패키지 캐시", "Library/Caches/pip", false, true, kRedownload},
    {"uv", "패키지 캐시", ".cache/uv", false, true, kRedownload},
    {"Gradle", "캐시", ".gradle/caches", false, true, kRedownload},
    {"Maven", "로컬 저장소", ".m2/repository", false, true, kRedownload},
    {"CocoaPods", "캐시", "Library/Caches/CocoaPods", false, true, kRedownload},
    {"Cargo", "레지스트리", ".cargo/registry", false, true, kRedownload},
    {"Go", "빌드 캐시", "Library/Caches/go-build", false, true, kRebuild},
    {"JetBrains", "IDE 캐시", "Library/Caches/JetBrains", true, true, "IDE가 다시 색인함"},
    {"JetBrains", "IDE 로그", "Library/Logs/JetBrains", true, true, "로그 · 새로 기록됨"},
    {"Unity", "패키지 캐시", "Library/Unity/cache", false, true, kRedownload},
    {"Unity", "에셋 스토어 다운로드", "Library/Unity/Asset Store-5.x", false, true, "에셋 스토어에서 다시 내려받음"},
    {"VS Code", "캐시", "Library/Application Support/Code/Cache", false, true, kCache},
    {"VS Code", "코드 캐시", "Library/Application Support/Code/CachedData", false, true, kCache},
    {"VS Code", "확장 설치 파일", "Library/Application Support/Code/CachedExtensionVSIXs", false, true, kRedownload},
    {"Cursor", "캐시", "Library/Application Support/Cursor/Cache", false, true, kCache},
    {"Cursor", "코드 캐시", "Library/Application Support/Cursor/CachedData", false, true, kCache},
};

bool isRealDirectory(const std::string& path, int64_t* mtime) {
    struct stat st;
    if (lstat(path.c_str(), &st) != 0 || !S_ISDIR(st.st_mode)) return false;
    if (mtime) *mtime = st.st_mtimespec.tv_sec;
    return true;
}

}  // namespace

std::vector<DevCacheItem> scanDevCaches(const std::atomic<bool>* cancel) {
    const std::string home = homeDirectory();
    std::vector<DevCacheItem> items;
    for (const auto& loc : kLocations) {
        std::string root = home + "/" + loc.path;
        int64_t mtime = 0;
        if (isExcludedPath(root) || !isRealDirectory(root, &mtime)) continue;
        auto add = [&](const std::string& path, const std::string& label, int64_t modified) {
            DevCacheItem item;
            item.tool = loc.tool;
            item.label = label;
            item.path = path;
            item.note = loc.note;
            item.modified = modified;
            item.regenerates = loc.regenerates;
            items.push_back(std::move(item));
        };
        if (!loc.children) {
            add(root, loc.label, mtime);
            continue;
        }
        DIR* d = opendir(root.c_str());
        if (!d) continue;
        while (dirent* e = readdir(d)) {
            std::string name = e->d_name;
            if (name.empty() || name[0] == '.') continue;
            std::string path = root + "/" + name;
            struct stat st;
            if (lstat(path.c_str(), &st) != 0 || S_ISLNK(st.st_mode)) continue;
            add(path, std::string(loc.label) + " · " + name, st.st_mtimespec.tv_sec);
        }
        closedir(d);
    }

    parallelFor(items.size(), [&](size_t i) { items[i].size = allocatedSize(items[i].path, cancel); });
    if (cancel && cancel->load()) return {};
    std::erase_if(items, [](const DevCacheItem& i) { return i.size < kMinSize; });
    std::sort(items.begin(), items.end(), [](const DevCacheItem& a, const DevCacheItem& b) { return a.size > b.size; });
    return items;
}

}  // namespace broomservice
