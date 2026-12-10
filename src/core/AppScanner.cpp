#include "AppScanner.hpp"

#include <CoreServices/CoreServices.h>
#include <dirent.h>
#include <fts.h>
#include <sys/stat.h>

#include <algorithm>
#include <mutex>
#include <set>

#include "CFUtil.hpp"
#include "Spotlight.hpp"
#include "Util.hpp"

namespace broomservice {
namespace {

void collectApps(const std::string& dir, int depth, std::vector<std::string>& out) {
    DIR* d = opendir(dir.c_str());
    if (!d) return;
    while (dirent* e = readdir(d)) {
        std::string name = e->d_name;
        if (name.empty() || name[0] == '.') continue;
        std::string path = dir + "/" + name;
        if (endsWith(name, ".app")) {
            out.push_back(path);
            continue;
        }
        if (depth > 0) {
            struct stat st;
            if (lstat(path.c_str(), &st) == 0 && S_ISDIR(st.st_mode)) collectApps(path, depth - 1, out);
        }
    }
    closedir(d);
}

bool isNestedBundle(std::string_view name) {
    return endsWith(name, ".app") || endsWith(name, ".appex") || endsWith(name, ".xpc") ||
           endsWith(name, ".systemextension") || endsWith(name, ".plugin");
}

// 번들 전체를 훑으며 크기를 계산하고 내부 번들 ID를 모은다.
void deepInspect(AppInfo& app, const std::atomic<bool>* cancel) {
    char* paths[] = {const_cast<char*>(app.path.c_str()), nullptr};
    FTS* fts = fts_open(paths, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nullptr);
    if (!fts) return;
    std::set<std::string> nested;
    uint64_t total = 0;
    while (FTSENT* e = fts_read(fts)) {
        if (cancel && cancel->load(std::memory_order_relaxed)) break;
        switch (e->fts_info) {
            case FTS_D:
                if (e->fts_level > 0 && isNestedBundle(std::string_view(e->fts_name, e->fts_namelen))) {
                    std::string base(e->fts_path);
                    auto info = cf::readPlist(base + "/Contents/Info.plist");
                    if (!info) info = cf::readPlist(base + "/Info.plist");
                    std::string id = cf::dictString(info.get(), "CFBundleIdentifier");
                    if (!id.empty() && id != app.bundleId) nested.insert(id);
                }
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
    app.sizeBytes = total;
    app.nestedBundleIds.assign(nested.begin(), nested.end());
}

}  // namespace

std::vector<std::string> userAppRoots() {
    return {"/Applications", homeDirectory() + "/Applications"};
}

std::vector<std::string> systemAppRoots() {
    return {"/System/Applications", "/System/Library/CoreServices", "/System/Volumes/Preboot/Cryptexes/App/System/Applications"};
}

std::vector<AppInfo> scanApplications(const std::vector<std::string>& roots, bool deepScan, const ProgressFn& progress,
                                      const std::atomic<bool>* cancel) {
    std::vector<std::string> paths;
    for (const auto& root : roots) collectApps(root, 2, paths);
    std::sort(paths.begin(), paths.end());
    paths.erase(std::unique(paths.begin(), paths.end()), paths.end());

    std::vector<AppInfo> apps(paths.size());
    std::atomic<size_t> done{0};
    std::mutex progressMutex;

    parallelFor(paths.size(), [&](size_t i) {
        if (cancel && cancel->load()) return;
        AppInfo& app = apps[i];
        app.path = paths[i];
        app.name = basename(app.path);
        if (endsWith(app.name, ".app")) app.name.resize(app.name.size() - 4);

        auto info = cf::readPlist(app.path + "/Contents/Info.plist");
        app.bundleId = cf::dictString(info.get(), "CFBundleIdentifier");
        app.version = cf::dictString(info.get(), "CFBundleShortVersionString");
        app.build = cf::dictString(info.get(), "CFBundleVersion");
        app.sparkleFeed = cf::dictString(info.get(), "SUFeedURL");
        app.isApple = startsWith(app.bundleId, "com.apple.");
        app.fromAppStore = pathExists(app.path + "/Contents/_MASReceipt/receipt");

        if (deepScan) {
            app.lastUsed = spotlight::date(app.path, kMDItemLastUsedDate);
            app.dateAdded = spotlight::date(app.path, kMDItemDateAdded);
            deepInspect(app, cancel);
        }
        size_t n = done.fetch_add(1) + 1;
        if (progress) {
            std::lock_guard<std::mutex> lock(progressMutex);
            progress(n, paths.size());
        }
    });

    apps.erase(std::remove_if(apps.begin(), apps.end(), [](const AppInfo& a) { return a.path.empty(); }), apps.end());
    return apps;
}

std::vector<std::string> spotlightBundleIds() {
    std::vector<std::string> ids;
    cf::Ref<MDQueryRef> query(MDQueryCreate(kCFAllocatorDefault,
                                            CFSTR("kMDItemContentType == 'com.apple.application-bundle'"), nullptr,
                                            nullptr));
    if (!query) return ids;
    if (!MDQueryExecute(query.get(), kMDQuerySynchronous)) return ids;
    CFIndex count = MDQueryGetResultCount(query.get());
    for (CFIndex i = 0; i < count; ++i) {
        auto item = static_cast<MDItemRef>(const_cast<void*>(MDQueryGetResultAtIndex(query.get(), i)));
        if (!item) continue;
        cf::Ref<CFTypeRef> value(MDItemCopyAttribute(item, kMDItemCFBundleIdentifier));
        if (value && CFGetTypeID(value.get()) == CFStringGetTypeID())
            ids.push_back(cf::toStd(static_cast<CFStringRef>(value.get())));
    }
    return ids;
}

}  // namespace broomservice
