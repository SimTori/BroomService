#include "ClutterScanner.hpp"

#include <CommonCrypto/CommonDigest.h>
#include <CoreServices/CoreServices.h>
#include <ImageIO/ImageIO.h>
#include <dirent.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <sys/xattr.h>
#include <unistd.h>

#include <algorithm>
#include <array>
#include <cmath>
#include <map>
#include <mutex>
#include <numeric>
#include <set>
#include <unordered_map>

#include "CFUtil.hpp"
#include "Spotlight.hpp"
#include "Util.hpp"

namespace broomservice {
namespace {

using Digest = std::array<unsigned char, CC_SHA256_DIGEST_LENGTH>;

const char* kUserFolders[] = {"Desktop", "Documents", "Downloads", "Pictures", "Movies", "Music"};

bool isBundleDirectory(std::string_view name) {
    static const char* exts[] = {".app",          ".photoslibrary", ".photolibrary", ".musiclibrary", ".tvlibrary",
                                 ".imovielibrary", ".fcpbundle",     ".bundle",       ".framework",    ".xcodeproj",
                                 ".xcworkspace",  ".pkg",           ".logicx",       ".band",         ".plugin"};
    for (const char* e : exts)
        if (endsWith(name, e)) return true;
    return false;
}

bool isImage(std::string_view path) {
    static const char* exts[] = {".jpg", ".jpeg", ".png", ".heic", ".heif", ".tif", ".tiff", ".gif", ".bmp", ".webp"};
    std::string lower = toLower(path.substr(path.size() > 6 ? path.size() - 6 : 0));
    for (const char* e : exts)
        if (endsWith(lower, e)) return true;
    return false;
}

// 파일 일부(처음과 끝 64KB) 또는 전체의 SHA-256. 페이지 캐시를 오염시키지 않도록 F_NOCACHE.
bool hashFile(const std::string& path, uint64_t size, bool full, Digest& out, const std::atomic<bool>& cancel) {
    int fd = open(path.c_str(), O_RDONLY | O_CLOEXEC);
    if (fd < 0) return false;
    fcntl(fd, F_NOCACHE, 1);
    CC_SHA256_CTX ctx;
    CC_SHA256_Init(&ctx);
    static thread_local std::vector<char> buf(1 << 20);
    bool ok = true;
    auto readRange = [&](off_t offset, uint64_t length) {
        while (length > 0 && ok) {
            if (cancel.load(std::memory_order_relaxed)) {
                ok = false;
                break;
            }
            size_t chunk = static_cast<size_t>(std::min<uint64_t>(length, buf.size()));
            ssize_t n = pread(fd, buf.data(), chunk, offset);
            if (n <= 0) {
                ok = n == 0;
                break;
            }
            CC_SHA256_Update(&ctx, buf.data(), static_cast<CC_LONG>(n));
            offset += n;
            length -= static_cast<uint64_t>(n);
        }
    };
    const uint64_t sample = 64 * 1024;
    if (full || size <= 2 * sample) {
        readRange(0, size);
    } else {
        readRange(0, sample);
        readRange(static_cast<off_t>(size - sample), sample);
    }
    close(fd);
    CC_SHA256_Final(out.data(), &ctx);
    return ok;
}

// 같은 키로 묶은 뒤 2개 이상인 묶음만 남긴다.
template <typename Key, typename KeyFn>
std::vector<std::vector<size_t>> regroup(const std::vector<size_t>& members, KeyFn keyFn) {
    std::map<Key, std::vector<size_t>> byKey;
    for (size_t idx : members) {
        Key k;
        if (keyFn(idx, k)) byKey[k].push_back(idx);
    }
    std::vector<std::vector<size_t>> out;
    for (auto& [k, v] : byKey)
        if (v.size() > 1) out.push_back(std::move(v));
    return out;
}

// 남길 파일: 가장 오래된 것(원본일 가능성), 같으면 경로가 짧은 것
size_t pickOriginal(const std::vector<FileRecord>& files) {
    size_t best = 0;
    for (size_t i = 1; i < files.size(); ++i) {
        const auto &a = files[i], &b = files[best];
        if (a.mtime < b.mtime || (a.mtime == b.mtime && a.path.size() < b.path.size())) best = i;
    }
    return best;
}

std::string joinPath(const std::vector<std::string>& parts, size_t n) {
    std::string out;
    for (size_t i = 0; i < n; ++i) {
        if (i) out += '/';
        out += parts[i];
    }
    return out;
}

bool sameSmallFile(const std::string& a, const std::string& b, uint64_t size) {
    if (size > 4 * 1024 * 1024) return false;
    auto readAll = [](const std::string& p, std::string& out) {
        int fd = open(p.c_str(), O_RDONLY | O_CLOEXEC);
        if (fd < 0) return false;
        char buf[65536];
        ssize_t n;
        while ((n = read(fd, buf, sizeof buf)) > 0) out.append(buf, static_cast<size_t>(n));
        close(fd);
        return n == 0;
    };
    std::string x, y;
    return readAll(a, x) && readAll(b, y) && x == y;
}

struct FolderMatch {
    uint64_t matched = 0, bytes = 0, onlyA = 0, onlyB = 0;
};

// 두 폴더를 상대 경로 기준으로 비교한다. groupOf: 이미 중복으로 확인된 파일 → 그룹 번호
FolderMatch compareFolders(const std::string& a, const std::string& b,
                           const std::unordered_map<std::string, size_t>& groupOf, const std::atomic<bool>& cancel) {
    auto collect = [&cancel](const std::string& root, std::map<std::string, uint64_t>& out) {
        WalkOptions w;
        w.cancel = &cancel;
        for (auto& f : walkFiles({root}, w)) {
            if (endsWith(f.path, "/.DS_Store")) continue;
            out[f.path.substr(root.size())] = f.size;
        }
    };
    std::map<std::string, uint64_t> fa, fb;
    collect(a, fa);
    collect(b, fb);
    FolderMatch m;
    for (const auto& [rel, size] : fa) {
        auto it = fb.find(rel);
        bool same = false;
        if (it != fb.end() && it->second == size) {
            auto ga = groupOf.find(a + rel), gb = groupOf.find(b + rel);
            same = (ga != groupOf.end() && gb != groupOf.end()) ? ga->second == gb->second
                                                                : sameSmallFile(a + rel, b + rel, size);
        }
        if (same) {
            ++m.matched;
            m.bytes += size;
        } else {
            ++m.onlyA;
        }
    }
    m.onlyB = fb.size() - m.matched;
    return m;
}

// "Downloads/TableBank/x/y.json" 과 "Downloads/TableBank 3/x/y.json" 처럼 통째로 복사된 폴더를 찾아 하나의 항목으로 묶는다.
void collapseDuplicateFolders(std::vector<FileGroup>& groups, const std::vector<std::string>& userRoots,
                              const std::atomic<bool>& cancel) {
    std::unordered_map<std::string, size_t> groupOf;
    for (size_t i = 0; i < groups.size(); ++i)
        for (const auto& f : groups[i].files) groupOf[f.path] = i;

    std::map<std::pair<std::string, std::string>, size_t> pairCounts;
    for (const auto& g : groups) {
        if (g.files.size() != 2) continue;
        auto pa = split(g.files[0].path, '/'), pb = split(g.files[1].path, '/');
        size_t i = pa.size(), j = pb.size();
        while (i > 1 && j > 1 && pa[i - 1] == pb[j - 1]) --i, --j;
        if (i == pa.size()) continue;  // 파일 이름이 다르면 폴더 복사가 아니다
        std::string ra = joinPath(pa, i), rb = joinPath(pb, j);
        if (ra == rb || startsWith(ra, rb + "/") || startsWith(rb, ra + "/")) continue;
        bool tooHigh = false;
        for (const auto& root : userRoots)
            if (ra == root || rb == root || startsWith(root, ra + "/") || startsWith(root, rb + "/")) tooHigh = true;
        if (tooHigh) continue;
        ++pairCounts[std::minmax(ra, rb)];
    }

    std::vector<char> removed(groups.size(), 0);
    std::vector<FileGroup> folderGroups;
    for (const auto& [key, count] : pairCounts) {
        if (count < 10 || cancel.load()) continue;
        FolderMatch m = compareFolders(key.first, key.second, groupOf, cancel);
        if (cancel.load()) continue;
        uint64_t sizeA = m.matched + m.onlyA, sizeB = m.matched + m.onlyB;
        // 양쪽 모두 90% 이상 같은 폴더만 "복사된 폴더"로 본다
        if (m.matched < 10 || m.matched * 10 < sizeA * 9 || m.matched * 10 < sizeB * 9) continue;
        const std::string roots[2] = {key.first, key.second};
        for (size_t i = 0; i < groups.size(); ++i) {
            if (removed[i]) continue;
            bool inside = true;
            for (const auto& f : groups[i].files)
                if (!startsWith(f.path, roots[0] + "/") && !startsWith(f.path, roots[1] + "/")) inside = false;
            if (inside) removed[i] = 1;
        }
        FileGroup fg;
        fg.folders = true;
        fg.folderFileCount = m.matched;
        for (const std::string& root : roots) {
            FileRecord r;
            r.path = root;
            r.size = m.bytes;
            struct stat st;
            if (stat(root.c_str(), &st) == 0) r.mtime = st.st_birthtimespec.tv_sec;
            fg.files.push_back(r);
        }
        // 이름이 짧은 쪽(예: "TableBank" vs "TableBank 3")을 원본으로 남긴다
        fg.keep = fg.files[0].path.size() <= fg.files[1].path.size() ? 0 : 1;
        fg.uniqueInRemovable = fg.keep == 0 ? m.onlyB : m.onlyA;
        folderGroups.push_back(std::move(fg));
    }

    std::vector<FileGroup> kept;
    for (size_t i = 0; i < groups.size(); ++i)
        if (!removed[i]) kept.push_back(std::move(groups[i]));
    for (auto& fg : folderGroups) kept.push_back(std::move(fg));
    groups = std::move(kept);
}

std::vector<FileGroup> findDuplicates(const std::vector<FileRecord>& files, const ClutterOptions& opt,
                                      ClutterProgress& progress) {
    // 1) 크기로 묶기 (같은 inode = 하드 링크는 하나로)
    std::unordered_map<uint64_t, std::vector<size_t>> bySize;
    for (size_t i = 0; i < files.size(); ++i)
        if (files[i].size >= opt.minDuplicateSize) bySize[files[i].size].push_back(i);

    std::vector<std::vector<size_t>> candidates;
    for (auto& [size, v] : bySize) {
        std::set<uint64_t> inodes;
        std::vector<size_t> unique;
        for (size_t idx : v)
            if (inodes.insert(files[idx].fileId).second) unique.push_back(idx);
        if (unique.size() > 1) candidates.push_back(std::move(unique));
    }

    // 2) 앞뒤 64KB 해시 → 3) 전체 해시
    for (bool full : {false, true}) {
        std::vector<size_t> flat;
        for (auto& g : candidates) flat.insert(flat.end(), g.begin(), g.end());
        std::vector<Digest> digests(files.size());
        std::vector<char> valid(files.size(), 0);
        parallelFor(flat.size(), [&](size_t i) {
            size_t idx = flat[i];
            if (progress.cancel.load()) return;
            valid[idx] = hashFile(files[idx].path, files[idx].size, full, digests[idx], progress.cancel);
        });
        if (progress.cancel.load()) return {};
        std::vector<std::vector<size_t>> next;
        for (auto& g : candidates) {
            auto parts = regroup<std::pair<uint64_t, Digest>>(g, [&](size_t idx, std::pair<uint64_t, Digest>& k) {
                k = {files[idx].size, digests[idx]};
                return valid[idx] != 0;
            });
            for (auto& p : parts) next.push_back(std::move(p));
        }
        candidates = std::move(next);
    }

    std::vector<FileGroup> groups;
    for (auto& g : candidates) {
        FileGroup fg;
        for (size_t idx : g) fg.files.push_back(files[idx]);
        fg.keep = pickOriginal(fg.files);
        groups.push_back(std::move(fg));
    }
    std::sort(groups.begin(), groups.end(),
              [](const FileGroup& a, const FileGroup& b) { return a.reclaimable() > b.reclaimable(); });
    return groups;
}

std::vector<FileGroup> findSimilarImages(const std::vector<FileRecord>& files, const std::set<std::string>& duplicatePaths,
                                         const std::vector<std::string>& excludedFolders,
                                         const ClutterOptions& opt, ClutterProgress& progress) {
    std::vector<size_t> images;
    for (size_t i = 0; i < files.size(); ++i) {
        if (files[i].size < 20 * 1024 || !isImage(files[i].path) || duplicatePaths.count(files[i].path)) continue;
        bool excluded = false;
        for (const auto& dir : excludedFolders)
            if (startsWith(files[i].path, dir)) excluded = true;
        if (!excluded) images.push_back(i);
    }
    if (images.size() > 30000) images.resize(30000);

    std::vector<uint64_t> hashes(images.size());
    std::vector<double> aspects(images.size());
    std::vector<char> ok(images.size(), 0);
    parallelFor(images.size(), [&](size_t i) {
        if (progress.cancel.load()) return;
        ok[i] = imageDifferenceHash(files[images[i]].path, hashes[i], aspects[i]);
    });
    if (progress.cancel.load()) return {};

    // 리더 기반 묶기: 묶음의 첫 이미지와 비슷한 것만 같은 묶음에 넣는다 (연사 사진이 사슬처럼 끝없이 이어지는 것 방지)
    std::vector<size_t> order(images.size());
    std::iota(order.begin(), order.end(), 0);
    std::sort(order.begin(), order.end(), [&](size_t a, size_t b) { return files[images[a]].path < files[images[b]].path; });
    std::vector<size_t> leaders;
    std::unordered_map<size_t, std::vector<size_t>> byRoot;
    for (size_t i : order) {
        if (!ok[i]) continue;
        size_t found = SIZE_MAX;
        for (size_t l : leaders) {
            if (std::fabs(aspects[i] - aspects[l]) > 0.08 * std::max(aspects[i], aspects[l])) continue;
            if (__builtin_popcountll(hashes[i] ^ hashes[l]) <= opt.similarityDistance) {
                found = l;
                break;
            }
        }
        if (found == SIZE_MAX) {
            leaders.push_back(i);
            found = i;
        }
        byRoot[found].push_back(images[i]);
    }

    std::vector<FileGroup> groups;
    for (auto& [root, members] : byRoot) {
        if (members.size() < 2) continue;
        FileGroup g;
        for (size_t idx : members) g.files.push_back(files[idx]);
        // 해상도가 높을 가능성이 큰 가장 큰 파일을 남긴다
        g.keep = static_cast<size_t>(std::max_element(g.files.begin(), g.files.end(),
                                                      [](const auto& a, const auto& b) { return a.size < b.size; }) -
                                     g.files.begin());
        groups.push_back(std::move(g));
    }
    std::sort(groups.begin(), groups.end(),
              [](const FileGroup& a, const FileGroup& b) { return a.reclaimable() > b.reclaimable(); });
    return groups;
}

std::string quarantineAgent(const std::string& path) {
    char buf[1024];
    ssize_t n = getxattr(path.c_str(), "com.apple.quarantine", buf, sizeof buf - 1, 0, XATTR_NOFOLLOW);
    if (n <= 0) return {};
    buf[n] = 0;
    auto parts = split(buf, ';');  // flags;timestamp;agent;uuid
    return parts.size() >= 3 ? parts[2] : std::string();
}

std::vector<DownloadItem> scanDownloads(ClutterProgress& progress) {
    std::vector<DownloadItem> items;
    std::string dir = homeDirectory() + "/Downloads";
    if (isExcludedPath(dir)) return items;
    DIR* d = opendir(dir.c_str());
    if (!d) return items;
    while (dirent* e = readdir(d)) {
        std::string name = e->d_name;
        if (name.empty() || name[0] == '.' || name == "$RECYCLE.BIN") continue;
        DownloadItem item;
        item.name = name;
        item.path = dir + "/" + name;
        struct stat st;
        if (lstat(item.path.c_str(), &st) != 0) continue;
        item.isDirectory = S_ISDIR(st.st_mode);
        items.push_back(std::move(item));
    }
    closedir(d);

    parallelFor(items.size(), [&](size_t i) {
        if (progress.cancel.load()) return;
        auto& item = items[i];
        item.size = item.isDirectory ? allocatedSize(item.path, &progress.cancel) : [&] {
            struct stat st;
            return lstat(item.path.c_str(), &st) == 0 ? static_cast<uint64_t>(st.st_size) : 0ULL;
        }();
        item.source = quarantineAgent(item.path);
        auto froms = spotlight::strings(item.path, kMDItemWhereFroms);
        if (!froms.empty()) item.url = froms.front();
        item.added = spotlight::date(item.path, kMDItemDateAdded);
        if (!item.added) {
            struct stat st;
            if (lstat(item.path.c_str(), &st) == 0) item.added = st.st_mtimespec.tv_sec;
        }
    });
    std::sort(items.begin(), items.end(), [](const auto& a, const auto& b) { return a.size > b.size; });
    return items;
}

}  // namespace

uint64_t FileGroup::reclaimable() const {
    uint64_t total = 0;
    for (size_t i = 0; i < files.size(); ++i)
        if (i != keep) total += files[i].size;
    return total;
}

bool imageDifferenceHash(const std::string& path, uint64_t& hash, double& aspect) {
    auto cfPath = cf::fromStd(path);
    cf::Ref<CFURLRef> url(CFURLCreateWithFileSystemPath(kCFAllocatorDefault, cfPath.get(), kCFURLPOSIXPathStyle, false));
    if (!url) return false;
    cf::Ref<CGImageSourceRef> src(CGImageSourceCreateWithURL(url.get(), nullptr));
    if (!src) return false;

    int maxPixel = 64;
    cf::Ref<CFNumberRef> maxSize(CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &maxPixel));
    const void* keys[] = {kCGImageSourceCreateThumbnailFromImageIfAbsent, kCGImageSourceThumbnailMaxPixelSize,
                          kCGImageSourceCreateThumbnailWithTransform, kCGImageSourceShouldCache};
    const void* values[] = {kCFBooleanTrue, maxSize.get(), kCFBooleanTrue, kCFBooleanFalse};
    cf::Ref<CFDictionaryRef> opts(CFDictionaryCreate(kCFAllocatorDefault, keys, values, 4, &kCFTypeDictionaryKeyCallBacks,
                                                     &kCFTypeDictionaryValueCallBacks));
    cf::Ref<CGImageRef> thumb(CGImageSourceCreateThumbnailAtIndex(src.get(), 0, opts.get()));
    if (!thumb) return false;
    size_t w = CGImageGetWidth(thumb.get()), h = CGImageGetHeight(thumb.get());
    if (w == 0 || h == 0) return false;
    aspect = static_cast<double>(w) / static_cast<double>(h);

    // 9x8 흑백으로 줄인 뒤, 가로로 이웃한 픽셀의 밝기 비교 → 64비트
    uint8_t pixels[9 * 8] = {};
    cf::Ref<CGColorSpaceRef> gray(CGColorSpaceCreateDeviceGray());
    cf::Ref<CGContextRef> ctx(CGBitmapContextCreate(pixels, 9, 8, 8, 9, gray.get(), kCGImageAlphaNone));
    if (!ctx) return false;
    CGContextSetInterpolationQuality(ctx.get(), kCGInterpolationHigh);
    CGContextDrawImage(ctx.get(), CGRectMake(0, 0, 9, 8), thumb.get());
    hash = 0;
    for (int y = 0; y < 8; ++y)
        for (int x = 0; x < 8; ++x) hash = (hash << 1) | (pixels[y * 9 + x] < pixels[y * 9 + x + 1] ? 1 : 0);
    return true;
}

ClutterReport scanClutter(const ClutterOptions& opt, ClutterProgress& progress) {
    ClutterReport report;
    const std::string home = homeDirectory();
    std::vector<std::string> userRoots;
    for (const char* f : kUserFolders) userRoots.push_back(home + "/" + f);
    auto inUserFolder = [&](const std::string& p) {
        for (const auto& r : userRoots)
            if (startsWith(p, r + "/")) return true;
        return false;
    };

    // 홈 전체를 훑되 ~/Library, 숨김 폴더, 앱/사진 보관함 같은 번들은 건너뛴다.
    WalkOptions walk;
    walk.cancel = &progress.cancel;
    walk.filesSeen = &progress.filesSeen;
    walk.skipDirectory = [&](const std::string& parent, const std::string& name) {
        if (name[0] == '.' || name == "node_modules" || isBundleDirectory(name)) return true;
        return parent == home && (name == "Library" || name == "Applications");
    };
    walk.keep = [&](const FileRecord& f) {
        return f.size >= opt.largeFileThreshold || (f.size >= 4096 && inUserFolder(f.path));
    };
    progress.stage = 0;
    auto files = walkFiles({home}, walk);
    report.filesScanned = progress.filesSeen.load();
    if (progress.cancel.load()) return report;

    // 크고 오래된 파일
    for (const auto& f : files)
        if (f.size >= opt.largeFileThreshold) report.largeFiles.push_back({f, 0});
    parallelFor(report.largeFiles.size(), [&](size_t i) {
        auto& lf = report.largeFiles[i];
        lf.lastOpened = spotlight::date(lf.file.path, kMDItemLastUsedDate);
        if (!lf.lastOpened) lf.lastOpened = std::max(lf.file.atime, lf.file.mtime);
    });
    std::sort(report.largeFiles.begin(), report.largeFiles.end(),
              [](const LargeFile& a, const LargeFile& b) { return a.file.size > b.file.size; });

    std::vector<FileRecord> userFiles;
    for (auto& f : files)
        if (inUserFolder(f.path)) userFiles.push_back(std::move(f));
    files.clear();

    progress.stage = 1;
    report.duplicates = findDuplicates(userFiles, opt, progress);
    if (progress.cancel.load()) return report;
    collapseDuplicateFolders(report.duplicates, userRoots, progress.cancel);
    if (progress.cancel.load()) return report;
    std::sort(report.duplicates.begin(), report.duplicates.end(),
              [](const FileGroup& a, const FileGroup& b) { return a.reclaimable() > b.reclaimable(); });
    report.duplicateGroupsTotal = report.duplicates.size();
    for (const auto& g : report.duplicates) report.duplicateBytesTotal += g.reclaimable();
    if (report.duplicates.size() > 5000) report.duplicates.resize(5000);

    // 중복으로 이미 잡힌 파일과 통째로 복사된 폴더 안의 이미지는 유사 이미지 비교에서 뺀다
    std::set<std::string> dupPaths;
    std::vector<std::string> dupFolders;
    for (const auto& g : report.duplicates)
        for (const auto& f : g.files) {
            if (g.folders)
                dupFolders.push_back(f.path + "/");
            else
                dupPaths.insert(f.path);
        }
    progress.stage = 2;
    report.similarImages = findSimilarImages(userFiles, dupPaths, dupFolders, opt, progress);
    if (progress.cancel.load()) return report;

    progress.stage = 3;
    report.downloads = scanDownloads(progress);
    if (progress.cancel.load()) return report;

    progress.stage = 4;
    report.devCaches = scanDevCaches(&progress.cancel);
    return report;
}

}  // namespace broomservice
