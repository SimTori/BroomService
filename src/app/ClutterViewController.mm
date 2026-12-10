#import "ClutterViewController.h"

#include <algorithm>
#include <ctime>
#include <map>
#include <memory>
#include <set>

#include "ClutterScanner.hpp"
#import "Permissions.h"
#import "ReviewPanel.h"
#import "ScanCompare.h"
#import "UIHelpers.h"

namespace {
enum Category : NSInteger { kDuplicates = 0, kSimilar = 1, kLarge = 2, kDownloads = 3, kDevTools = 4 };

NSString* tildePath(NSString* p) {
    NSString* home = NSHomeDirectory();
    return [p hasPrefix:home] ? [@"~" stringByAppendingString:[p substringFromIndex:home.length]] : p;
}

NSString* number(uint64_t n) {
    return [NSNumberFormatter localizedStringFromNumber:@(n) numberStyle:NSNumberFormatterDecimalStyle];
}
}  // namespace

// 정리함: 중복 파일, 비슷한 이미지, 크고 오래된 파일, 다운로드, 개발 도구.
// 무엇을 지울지는 전부 사용자가 고른다. 앱은 정보만 보여 주고 아무것도 미리 선택하지 않는다.
@implementation ClutterViewController {
    std::shared_ptr<broomservice::ClutterReport> _report;
    std::shared_ptr<broomservice::ClutterProgress> _progress;
    NSArray<NSMutableSet<NSString*>*>* _checked;  // 분류별 체크된 경로 (필터를 바꿔도 유지)
    NSArray<ReviewCategory*>* _categories;
    NSDictionary<NSString*, NSString*>* _comparisons;  // 탭 identifier → 지난 스캔과 비교한 문장
    ReviewPanel* _panel;
    NSTimer* _timer;
    NSDate* _started;
}

- (void)loadView {
    _checked = @[ [NSMutableSet set], [NSMutableSet set], [NSMutableSet set], [NSMutableSet set], [NSMutableSet set] ];
    _panel = [[ReviewPanel alloc] initWithTitle:L(@"정리함")
                                           hint:L(@"중복 파일, 비슷한 이미지, 크고 오래된 파일, 다운로드 폴더, 개발 도구 캐시를 찾아 보여 줍니다.")
                                       idleText:L(@"스캔 버튼을 눌러 데스크탑·문서·다운로드·사진·동영상·음악 폴더를 확인하세요.")];
    _panel.ignoreScope = @"정리함";
    __weak ClutterViewController* weakSelf = self;
    _panel.onScan = ^{
      ClutterViewController* s = weakSelf;
      if (!s) return;
      CURequestPermissions(s.view.window, @[ @(CUPermissionDesktop), @(CUPermissionDocuments), @(CUPermissionDownloads) ], ^(BOOL proceed) {
        if (proceed) [weakSelf startScan];
      });
    };
    _panel.onStop = ^{
      ClutterViewController* s = weakSelf;
      if (s && s->_progress) s->_progress->cancel = true;
    };
    _panel.onAction = ^(ReviewCategory* c, NSArray<ReviewItem*>* items, BOOL secondary) {
      [weakSelf trashItems:items category:c];
    };
    _panel.onFilterChanged = ^(ReviewCategory* c) {
      [weakSelf rebuildCategory:c];
    };
    self.view = _panel;
    [self rebuildAll];
}

// ------------------------------------------------------------------ 스캔

- (BOOL)isScanning {
    return _progress != nullptr;
}

- (void)startScanFromMenu {
    if (!_progress && _panel.onScan) _panel.onScan();
}

- (void)startScan {
    if (_progress) return;
    auto progress = std::make_shared<broomservice::ClutterProgress>();
    _progress = progress;
    _started = [NSDate date];
    _panel.scanning = YES;
    _panel.status = L(@"파일을 찾는 중…");
    _timer = [NSTimer scheduledTimerWithTimeInterval:0.3 target:self selector:@selector(tick:) userInfo:nil repeats:YES];

    __weak ClutterViewController* weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
      auto report = std::make_shared<broomservice::ClutterReport>(broomservice::scanClutter(broomservice::ClutterOptions{}, *progress));
      dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf scanFinished:report cancelled:progress->cancel.load()];
      });
    });
}

- (void)tick:(NSTimer*)t {
    if (!_progress) return;
    if (_progress->cancel.load()) return;
    static NSString* const stages[] = {L(@"파일을 찾는 중"), L(@"중복 파일을 비교하는 중"), L(@"비슷한 이미지를 찾는 중"),
                                       L(@"다운로드 폴더를 분석하는 중"), L(@"개발 도구 캐시를 확인하는 중")};
    int stage = std::clamp(_progress->stage.load(), 0, 4);
    _panel.status = [NSString stringWithFormat:L(@"%@… 파일 %@개 확인 (%d/5단계)"), stages[stage],
                                               number(_progress->filesSeen.load()), stage + 1];
}

- (void)scanFinished:(std::shared_ptr<broomservice::ClutterReport>)report cancelled:(BOOL)cancelled {
    [_timer invalidate];
    _timer = nil;
    _progress.reset();
    for (NSMutableSet* s in _checked) [s removeAllObjects];
    double secs = -[_started timeIntervalSinceNow];

    if (cancelled) {
        // 중지하면 이전 결과(있다면)를 그대로 두고, 아무것도 바꾸지 않는다
        _panel.scanning = NO;
        _panel.status = L(@"스캔을 중지했습니다.");
        [self rebuildAll];
        return;
    }
    _report = report;
    _panel.hasScanned = YES;
    _panel.scanning = NO;
    [self rebuildAll];
    // 탭별 합계를 지난 스캔과 비교하고 이번 합계를 저장한다 (필터와 무관하게 스캔 전체 기준)
    NSMutableDictionary* cmp = [NSMutableDictionary dictionary];
    auto record = [&](NSString* identifier, NSUInteger count, uint64_t bytes) {
        if (NSString* t = CUCompareTotals([@"정리함 › " stringByAppendingString:identifier], count, bytes)) cmp[identifier] = t;
    };
    record(@"중복 파일", report->duplicateGroupsTotal, report->duplicateBytesTotal);
    uint64_t simBytes = 0, largeBytes = 0, dlBytes = 0, devBytes = 0;
    for (const auto& g : report->similarImages) simBytes += g.reclaimable();
    for (const auto& f : report->largeFiles) largeBytes += f.file.size;
    for (const auto& d : report->downloads) dlBytes += d.size;
    for (const auto& d : report->devCaches) devBytes += d.size;
    record(@"비슷한 이미지", report->similarImages.size(), simBytes);
    record(@"크고 오래된 파일", report->largeFiles.size(), largeBytes);
    record(@"다운로드", report->downloads.size(), dlBytes);
    record(@"개발 도구", report->devCaches.size(), devBytes);
    _comparisons = cmp;
    [self rebuildAll];
    _panel.status = [NSString stringWithFormat:L(@"완료: 파일 %@개 확인 — %.0f초"), number(report->filesScanned), secs];
}

// ------------------------------------------------------------------ 목록

- (void)syncChecks {
    for (ReviewCategory* c in _categories) {
        NSMutableSet* set = _checked[(NSUInteger)c.tag];
        for (ReviewItem* i in c.items) {
            if (!i.checkable || !i.path) continue;
            if (i.checked)
                [set addObject:i.path];
            else
                [set removeObject:i.path];
        }
    }
}

- (ReviewItem*)fileItem:(const broomservice::FileRecord&)f category:(NSInteger)cat {
    ReviewItem* item = [ReviewItem new];
    NSString* path = CUStr(f.path);
    item.path = path;
    item.title = path.lastPathComponent;
    item.subtitle = tildePath(path.stringByDeletingLastPathComponent);
    item.column1 = CUBytes(f.size);
    item.bytes = f.size;
    item.checkable = YES;
    item.checked = [_checked[(NSUInteger)cat] containsObject:path];
    return item;
}

- (void)buildGroups:(const std::vector<broomservice::FileGroup>&)groups category:(ReviewCategory*)c images:(BOOL)images {
    NSMutableArray<ReviewItem*>* items = [NSMutableArray array];
    for (size_t gi = 0; gi < groups.size(); ++gi) {
        const auto& g = groups[gi];
        ReviewItem* header = [ReviewItem new];
        header.header = YES;
        if (g.folders)
            header.title = [NSString stringWithFormat:L(@"내용이 같은 폴더 · 같은 파일 %@개 · 각 %@"), number(g.folderFileCount), CUBytes(g.files[0].size)];
        else if (images)
            header.title = [NSString stringWithFormat:L(@"비슷한 이미지 %zu장"), g.files.size()];
        else
            header.title = [NSString stringWithFormat:L(@"같은 파일 %zu개 · 각 %@"), g.files.size(), CUBytes(g.files[0].size)];
        [items addObject:header];
        for (size_t i = 0; i < g.files.size(); ++i) {
            ReviewItem* item = [self fileItem:g.files[i] category:c.tag];
            item.tag = (NSInteger)gi;
            item.wantsThumbnail = images;
            // 판단에 필요한 사실만 보여 준다 (어느 것을 남길지는 사용자가 정한다)
            item.column2 = [NSString stringWithFormat:L(@"수정: %@"), CURelativeDate(g.files[i].mtime)];
            if (g.folders) {
                item.subtitle = [item.subtitle stringByAppendingString:L(@" · 폴더")];
                bool hasUnique = g.uniqueInRemovable > 0 && i != g.keep;
                if (hasUnique) {
                    item.column2 = [NSString stringWithFormat:L(@"이 폴더에만 있는 파일 %@개"), number(g.uniqueInRemovable)];
                    item.column2Color = NSColor.systemOrangeColor;
                }
            }
            [items addObject:item];
        }
    }
    c.items = items;
}

- (void)rebuildCategory:(ReviewCategory*)c {
    [self syncChecks];
    if (!_report) return;
    const auto& r = *_report;
    const int64_t now = static_cast<int64_t>(std::time(nullptr));
    NSMutableArray<ReviewItem*>* items = [NSMutableArray array];
    if (c.tag == kLarge) {
        static const int days[] = {0, 30, 90, 365};
        int limit = days[std::clamp<NSInteger>(c.filterIndex, 0, 3)];
        for (const auto& lf : r.largeFiles) {
            if (limit && lf.lastOpened > now - static_cast<int64_t>(limit) * 86400) continue;
            ReviewItem* item = [self fileItem:lf.file category:kLarge];
            item.column2 = [NSString stringWithFormat:L(@"사용: %@"), CURelativeDate(lf.lastOpened)];
            [items addObject:item];
        }
        c.items = items;
    } else if (c.tag == kDownloads) {
        NSInteger fi = c.filterIndex;
        NSArray* sources = c.filterTitles.count ? [c.filterTitles subarrayWithRange:NSMakeRange(1, c.filterTitles.count - 1)] : @[];
        for (const auto& d : r.downloads) {
            NSString* src = d.source.empty() ? L(@"출처 알 수 없음") : CUStr(d.source);
            if (fi > 0 && fi - 1 < (NSInteger)sources.count && ![sources[(NSUInteger)fi - 1] hasPrefix:[src stringByAppendingString:@" ("]])
                continue;
            ReviewItem* item = [ReviewItem new];
            item.path = CUStr(d.path);
            item.title = CUStr(d.name);
            item.subtitle = d.url.empty() ? (d.isDirectory ? L(@"폴더") : @"") : CUStr(d.url);
            item.column1 = CUBytes(d.size);
            item.column2 = [NSString stringWithFormat:@"%@ · %@", d.source.empty() ? @"—" : src, CURelativeDate(d.added)];
            item.bytes = d.size;
            item.checkable = YES;
            item.checked = [_checked[kDownloads] containsObject:item.path];
            [items addObject:item];
        }
        c.items = items;
    } else if (c.tag == kDevTools) {
        // 도구별로 묶어 보여 준다 (도구 합계가 큰 순)
        std::map<std::string, uint64_t> byTool;
        for (const auto& d : r.devCaches) byTool[d.tool] += d.size;
        std::vector<std::pair<uint64_t, std::string>> tools;
        for (const auto& [t, b] : byTool) tools.push_back({b, t});
        std::sort(tools.rbegin(), tools.rend());
        NSInteger fi = c.filterIndex;
        NSInteger group = 0;
        for (const auto& [toolBytes, tool] : tools) {
            ++group;
            if (fi > 0 && fi != group) continue;
            NSMutableArray<ReviewItem*>* rows = [NSMutableArray array];
            for (const auto& d : r.devCaches) {
                if (d.tool != tool) continue;
                ReviewItem* item = [ReviewItem new];
                item.path = CUStr(d.path);
                item.title = d.child.empty() ? CULStr(d.label) : [NSString stringWithFormat:@"%@ · %@", CULStr(d.label), CUStr(d.child)];
                item.subtitle = tildePath(item.path);
                item.icon = [NSWorkspace.sharedWorkspace iconForFile:item.path];
                item.column1 = CUBytes(d.size);
                item.column2 = CULStr(d.note);
                if (!d.regenerates) item.column2Color = NSColor.systemOrangeColor;
                item.bytes = d.size;
                item.checkable = YES;
                item.tag = group;
                item.checked = [_checked[kDevTools] containsObject:item.path];
                [rows addObject:item];
            }
            ReviewItem* header = [ReviewItem new];
            header.header = YES;
            header.tag = group;
            header.title = [NSString stringWithFormat:L(@"%@ · %@ · %lu개"), CULStr(tool), CUBytes(toolBytes), (unsigned long)rows.count];
            [items addObject:header];
            [items addObjectsFromArray:rows];
        }
        c.items = items;
    }
}

- (void)rebuildAll {
    [self syncChecks];

    ReviewCategory* dup = [ReviewCategory new];
    dup.tag = kDuplicates;
    dup.identifier = @"중복 파일";
    dup.name = L(dup.identifier);
    dup.nameColumnTitle = L(@"파일");
    dup.column1Title = L(@"크기");
    dup.column2Title = L(@"정보");
    dup.primaryAction = L(@"휴지통으로 이동");
    dup.emptyText = L(@"중복 파일이 없습니다. ✨");

    ReviewCategory* sim = [ReviewCategory new];
    sim.tag = kSimilar;
    sim.identifier = @"비슷한 이미지";
    sim.name = L(sim.identifier);
    sim.nameColumnTitle = L(@"이미지");
    sim.column1Title = L(@"크기");
    sim.column2Title = L(@"정보");
    sim.info = L(@"모양이 비슷한 사진입니다 (연사, 보정본, 크기만 다른 사본 등). 사진 앱 보관함 안의 사진은 제외했습니다.");
    sim.primaryAction = L(@"휴지통으로 이동");
    sim.emptyText = L(@"비슷한 이미지가 없습니다.");

    ReviewCategory* large = [ReviewCategory new];
    large.tag = kLarge;
    large.identifier = @"크고 오래된 파일";
    large.name = L(large.identifier);
    large.nameColumnTitle = L(@"파일");
    large.column1Title = L(@"크기");
    large.column2Title = L(@"마지막 사용");
    large.info = L(@"50 MB 이상인 파일을 크기 순으로 보여 줍니다.");
    large.primaryAction = L(@"휴지통으로 이동");
    large.filterTitles = @[ L(@"전체"), L(@"30일 이상 사용 안 함"), L(@"90일 이상 사용 안 함"), L(@"1년 이상 사용 안 함") ];
    large.emptyText = L(@"조건에 맞는 파일이 없습니다.");

    ReviewCategory* dl = [ReviewCategory new];
    dl.tag = kDownloads;
    dl.identifier = @"다운로드";
    dl.name = L(dl.identifier);
    dl.nameColumnTitle = L(@"항목");
    dl.column1Title = L(@"크기");
    dl.column2Title = L(@"내려받은 앱 · 날짜");
    dl.info = L(@"다운로드 폴더의 항목을 내려받은 앱(브라우저, 메신저 등)별로 볼 수 있습니다.");
    dl.primaryAction = L(@"휴지통으로 이동");
    dl.emptyText = L(@"다운로드 폴더가 비어 있습니다.");

    ReviewCategory* dev = [ReviewCategory new];
    dev.tag = kDevTools;
    dev.identifier = @"개발 도구";
    dev.name = L(dev.identifier);
    dev.nameColumnTitle = L(@"항목 · 위치");
    dev.column1Title = L(@"크기");
    dev.column2Title = L(@"지우면");
    dev.info = L(@"개발 도구가 만든 캐시입니다. 대부분 다시 만들어지지만 첫 빌드가 느려질 수 있습니다. 도구를 끄고 지우세요.");
    dev.primaryAction = L(@"휴지통으로 이동");
    dev.emptyText = L(@"개발 도구 캐시가 없습니다.");

    for (ReviewCategory* c in @[ dup, sim, large, dl, dev ]) c.ignorable = YES;

    // 이전 필터 선택 유지
    for (ReviewCategory* old in _categories) {
        if (old.tag == kLarge) large.filterIndex = old.filterIndex;
        if (old.tag == kDownloads) dl.filterIndex = old.filterIndex;
        if (old.tag == kDevTools) dev.filterIndex = old.filterIndex;
    }

    if (_report) {
        const auto& r = *_report;
        dup.info = r.duplicateGroupsTotal > r.duplicates.size()
                       ? [NSString stringWithFormat:L(@"내용이 완전히 같은 파일입니다. 큰 것부터 %zu개 묶음을 보여 줍니다 (전체 %zu개)."),
                                                    r.duplicates.size(), r.duplicateGroupsTotal]
                       : L(@"내용이 완전히 같은 파일입니다. 남길 것과 지울 것을 직접 고르세요.");
        [self buildGroups:r.duplicates category:dup images:NO];
        [self buildGroups:r.similarImages category:sim images:YES];

        std::map<std::string, uint64_t> bySource;
        for (const auto& d : r.downloads) bySource[d.source] += d.size;
        std::vector<std::pair<uint64_t, std::string>> sources;
        for (const auto& [s, b] : bySource) sources.push_back({b, s});
        std::sort(sources.rbegin(), sources.rend());
        NSMutableArray* titles = [NSMutableArray arrayWithObject:L(@"모든 앱")];
        for (const auto& [b, s] : sources)
            [titles addObject:[NSString stringWithFormat:@"%@ (%@)", s.empty() ? L(@"출처 알 수 없음") : CUStr(s), CUBytes(b)]];
        dl.filterTitles = titles;
        if (dl.filterIndex >= (NSInteger)titles.count) dl.filterIndex = 0;

        std::map<std::string, uint64_t> byTool;
        for (const auto& d : r.devCaches) byTool[d.tool] += d.size;
        std::vector<std::pair<uint64_t, std::string>> tools;
        for (const auto& [t, b] : byTool) tools.push_back({b, t});
        std::sort(tools.rbegin(), tools.rend());
        NSMutableArray* toolTitles = [NSMutableArray arrayWithObject:L(@"모든 도구")];
        for (const auto& [b, t] : tools) [toolTitles addObject:[NSString stringWithFormat:@"%@ (%@)", CULStr(t), CUBytes(b)]];
        dev.filterTitles = toolTitles;
        if (dev.filterIndex >= (NSInteger)toolTitles.count) dev.filterIndex = 0;
    }
    _categories = @[ dup, sim, large, dl, dev ];
    [self rebuildCategory:large];
    [self rebuildCategory:dl];
    [self rebuildCategory:dev];
    for (ReviewCategory* c in _categories) c.comparison = _comparisons[c.identifier];
    _panel.categories = _categories;
}

// ------------------------------------------------------------------ 삭제

- (void)trashItems:(NSArray<ReviewItem*>*)items category:(ReviewCategory*)c {
    if (!items.count) return;

    // 묶음 전체를 고른 경우: 막지 않고, 사본이 하나도 남지 않는다는 사실만 알려 준다
    NSString* extraWarning = @"";
    if (c.tag == kDuplicates || c.tag == kSimilar) {
        std::map<NSInteger, std::pair<int, int>> perGroup;  // tag → (전체, 체크)
        for (ReviewItem* i in c.items) {
            if (i.header) continue;
            auto& p = perGroup[i.tag];
            ++p.first;
            if (i.checked) ++p.second;
        }
        int whole = 0;
        for (const auto& [tag, counts] : perGroup)
            if (counts.second > 0 && counts.second >= counts.first) ++whole;
        if (whole > 0)
            extraWarning = [NSString stringWithFormat:L(@"\n\n주의: %d개 묶음은 모든 파일을 선택해서, 그 묶음에는 남는 사본이 없습니다."), whole];
    }

    uint64_t total = 0;
    NSMutableString* details = [NSMutableString string];
    NSMutableArray<NSURL*>* urls = [NSMutableArray array];
    NSMutableDictionary<NSString*, NSNumber*>* sizes = [NSMutableDictionary dictionary];
    for (ReviewItem* i in items) {
        total += i.bytes;
        sizes[i.path] = @(i.bytes);
        [urls addObject:[NSURL fileURLWithPath:i.path]];
        if (details.length < 200000) [details appendFormat:@"%@  %@\n", CUBytes(i.bytes), tildePath(i.path)];
    }
    NSString* msg = [NSString stringWithFormat:L(@"%lu개 항목(%@)을 휴지통으로 옮깁니다. 휴지통을 비우기 전까지는 \"정리 기록\"에서 되돌릴 수 있습니다.%@"),
                                               (unsigned long)items.count, CUBytes(total), extraWarning];
    if (!CUConfirm(self.view.window, L(@"선택한 항목을 휴지통으로 옮길까요?"), msg, L(@"휴지통으로 이동"), details)) return;

    [_panel setBusy:YES message:L(@"휴지통으로 옮기는 중…")];
    __weak ClutterViewController* weakSelf = self;
    CURecycle(urls, @"정리함", sizes, ^(NSArray<NSURL*>* trashed, NSError* error) {
      ClutterViewController* s = weakSelf;
      if (!s) return;
      std::set<std::string> gone;
      for (NSURL* u in trashed) gone.insert(CUStd(u.path));
      [s removePaths:gone];
      [s->_panel setBusy:NO message:[NSString stringWithFormat:L(@"%lu개 항목을 휴지통으로 옮겼습니다."), (unsigned long)trashed.count]];
      if (error && trashed.count < urls.count)
          CUInfo(s.view.window, L(@"일부 항목을 옮기지 못했습니다"), error.localizedDescription);
    });
}

- (void)removePaths:(const std::set<std::string>&)gone {
    auto pruneGroups = [&](std::vector<broomservice::FileGroup>& groups) {
        std::vector<broomservice::FileGroup> kept;
        for (auto& g : groups) {
            std::vector<broomservice::FileRecord> files;
            for (auto& f : g.files)
                if (!gone.count(f.path)) files.push_back(f);
            if (files.size() < 2) continue;
            g.files = std::move(files);
            g.keep = 0;
            kept.push_back(std::move(g));
        }
        groups = std::move(kept);
    };
    pruneGroups(_report->duplicates);
    pruneGroups(_report->similarImages);
    std::erase_if(_report->largeFiles, [&](const auto& l) { return gone.count(l.file.path) > 0; });
    std::erase_if(_report->downloads, [&](const auto& d) { return gone.count(d.path) > 0; });
    std::erase_if(_report->devCaches, [&](const auto& d) { return gone.count(d.path) > 0; });
    for (ReviewCategory* c in _categories)
        for (ReviewItem* i in c.items)
            if (i.path && gone.count(CUStd(i.path))) i.checked = NO;
    for (const auto& p : gone)
        for (NSMutableSet* s in _checked) [s removeObject:CUStr(p)];

    NSInteger selected = _panel.selectedIndex;
    [self rebuildAll];
    _panel.selectedIndex = selected;
}

@end
