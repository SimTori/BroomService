// BroomService 코어 엔진을 터미널에서 확인하기 위한 도구.
//   broomservice-cli apps | leftovers | updates | memory | disk <path> | clutter | devcaches | launch
#include <cstdio>
#include <ctime>
#include <string>

#include "../src/core/AppScanner.hpp"
#include "../src/core/ClutterScanner.hpp"
#include "../src/core/SystemItems.hpp"
#include "../src/core/DiskScanner.hpp"
#include "../src/core/LeftoverScanner.hpp"
#include "../src/core/MemoryMonitor.hpp"
#include "../src/core/UpdateChecker.hpp"
#include "../src/core/Util.hpp"

using namespace broomservice;

static InstalledIndex buildIndex(const std::vector<AppInfo>& apps) {
    InstalledIndex index;
    for (const auto& a : apps) index.add(a);
    for (const auto& a : scanApplications(systemAppRoots(), false)) index.add(a);
    for (const auto& id : spotlightBundleIds()) index.add(id);
    return index;
}

int main(int argc, char** argv) {
    std::string cmd = argc > 1 ? argv[1] : "apps";
    if (cmd == "apps") {
        auto apps = scanApplications(userAppRoots(), true);
        int64_t now = std::time(nullptr);
        for (const auto& a : apps) {
            long days = a.lastUsed ? static_cast<long>((now - a.lastUsed) / 86400) : -1;
            std::printf("%-40s %10s  last=%5ld일  %s%s\n", a.name.c_str(), formatBytes(a.sizeBytes).c_str(), days,
                        a.bundleId.c_str(), a.fromAppStore ? " [MAS]" : (a.sparkleFeed.empty() ? "" : " [Sparkle]"));
        }
        std::printf("%zu apps\n", apps.size());
    } else if (cmd == "leftovers") {
        auto apps = scanApplications(userAppRoots(), true);
        auto left = scanLeftovers(buildIndex(apps));
        uint64_t total = 0;
        for (const auto& l : left) {
            total += l.sizeBytes;
            std::printf("%-6s %-10s %10s  %s\n", l.confidence == Leftover::Confidence::High ? "HIGH" : "medium",
                        l.category.c_str(), formatBytes(l.sizeBytes).c_str(), l.path.c_str());
        }
        std::printf("%zu items, %s\n", left.size(), formatBytes(total).c_str());
    } else if (cmd == "updates") {
        auto apps = scanApplications(userAppRoots(), false);
        auto report = checkForUpdates(apps);
        for (const auto& u : report.updates)
            std::printf("%-35s %-14s -> %-14s (%s)\n", u.appName.c_str(), u.currentVersion.c_str(),
                        u.latestVersion.c_str(), sourceName(u.source));
        std::printf("checked %zu, %zu updates\n", report.checkedCount, report.updates.size());
    } else if (cmd == "memory") {
        auto s = readMemoryStats();
        std::printf("total %s  used %s  app %s  wired %s  compressed %s  cached %s  free %s  swap %s  pressure %s\n",
                    formatBytes(s.total).c_str(), formatBytes(s.used()).c_str(), formatBytes(s.app).c_str(),
                    formatBytes(s.wired).c_str(), formatBytes(s.compressed).c_str(), formatBytes(s.cached).c_str(),
                    formatBytes(s.free).c_str(), formatBytes(s.swapUsed).c_str(), pressureName(s.pressure));
        for (const auto& p : topProcesses(10))
            std::printf("  %6d %-40s %s\n", p.pid, p.name.c_str(), formatBytes(p.footprint).c_str());
    } else if (cmd == "disk" && argc > 2) {
        ScanProgress progress;
        auto root = scanDisk(argv[2], DiskScanOptions{}, progress);
        std::printf("%s: %s, %llu files, %llu errors\n", argv[2], formatBytes(root->size).c_str(),
                    static_cast<unsigned long long>(root->fileCount),
                    static_cast<unsigned long long>(progress.errors.load()));
        for (size_t i = 0; i < root->children.size() && i < 15; ++i)
            std::printf("  %10s  %s\n", formatBytes(root->children[i]->size).c_str(), root->children[i]->name.c_str());
    } else if (cmd == "clutter") {
        ClutterProgress progress;
        auto r = scanClutter(ClutterOptions{}, progress);
        uint64_t dup = 0, sim = 0, large = 0, dl = 0;
        for (const auto& g : r.duplicates) dup += g.reclaimable();
        for (const auto& g : r.similarImages) sim += g.reclaimable();
        for (const auto& l : r.largeFiles) large += l.file.size;
        for (const auto& d : r.downloads) dl += d.size;
        std::printf("scanned %llu files\n", static_cast<unsigned long long>(r.filesScanned));
        std::printf("duplicates: %zu groups, %s reclaimable\n", r.duplicates.size(), formatBytes(dup).c_str());
        for (size_t i = 0; i < r.duplicates.size() && i < 5; ++i)
            for (const auto& f : r.duplicates[i].files) std::printf("   [%zu] %s %s\n", i, formatBytes(f.size).c_str(), f.path.c_str());
        std::printf("similar images: %zu groups, %s\n", r.similarImages.size(), formatBytes(sim).c_str());
        for (size_t i = 0; i < r.similarImages.size() && i < 3; ++i)
            for (const auto& f : r.similarImages[i].files) std::printf("   [%zu] %s\n", i, f.path.c_str());
        std::printf("large files: %zu, %s\n", r.largeFiles.size(), formatBytes(large).c_str());
        std::printf("downloads: %zu, %s\n", r.downloads.size(), formatBytes(dl).c_str());
        for (size_t i = 0; i < r.downloads.size() && i < 5; ++i)
            std::printf("   %s  [%s] %s\n", formatBytes(r.downloads[i].size).c_str(), r.downloads[i].source.c_str(), r.downloads[i].name.c_str());
    } else if (cmd == "devcaches") {
        uint64_t total = 0;
        for (const auto& i : scanDevCaches()) {
            total += i.size;
            std::printf("  %10s  %-14s %s%s\n", formatBytes(i.size).c_str(), i.tool.c_str(), (i.child.empty() ? i.label : i.label + " · " + i.child).c_str(),
                        i.regenerates ? "" : "  (다시 만들어지지 않음)");
        }
        std::printf("total %s\n", formatBytes(total).c_str());
    } else if (cmd == "launch") {
        for (const auto& i : scanLaunchItems())
            std::printf("%-30s %-14s %-8s %-8s %s\n", i.displayName.c_str(), scopeName(i.scope), i.running ? "running" : "",
                        i.disabled ? "disabled" : "", i.label.c_str());
        std::printf("purgeable %s, snapshots %d, audio playing %d, mail indexes %zu\n", formatBytes(purgeableBytes()).c_str(),
                    localSnapshotCount(), isAudioPlaying(), mailEnvelopeIndexes().size());
    } else {
        std::fprintf(stderr, "usage: broomservice-cli apps|leftovers|updates|memory|disk <path>|clutter|devcaches|launch\n");
        return 1;
    }
    return 0;
}
