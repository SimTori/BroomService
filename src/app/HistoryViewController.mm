#import "HistoryViewController.h"

#import "CleanupHistory.h"
#import "ReviewPanel.h"
#import "UIHelpers.h"

namespace {
enum Category : NSInteger { kRestorable = 0, kPast = 1 };

NSString* tildePath(NSString* p) {
    NSString* home = NSHomeDirectory();
    return [p hasPrefix:home] ? [@"~" stringByAppendingString:[p substringFromIndex:home.length]] : p;
}

// 기록에 저장되는 출처 이름 (언어와 무관). 화면에는 번역해서 보여 준다.
NSArray<NSString*>* sourceFilters() { return @[ @"전체", @"앱 정리", @"정리함", @"디스크 용량" ]; }

NSArray<NSString*>* sourceFilterTitles() {
    NSMutableArray* out = [NSMutableArray array];
    for (NSString* s in sourceFilters()) [out addObject:L(s)];
    return out;
}
}  // namespace

@implementation HistoryViewController {
    ReviewPanel* _panel;
    NSDateFormatter* _dateFormatter;
}

- (void)loadView {
    _panel = [[ReviewPanel alloc] initWithTitle:L(@"정리 기록")
                                           hint:L(@"BroomService로 휴지통에 옮긴 항목입니다. 휴지통을 비우기 전까지는 Finder의 \"되돌려 놓기\"로 원래 위치에 돌려놓을 수 있습니다.")
                                       idleText:@""];
    _panel.hidesScanButton = YES;
    _panel.hasScanned = YES;
    _dateFormatter = CUDateFormatter(@"yMMMdjmm");

    __weak HistoryViewController* weakSelf = self;
    _panel.onAction = ^(ReviewCategory* c, NSArray<ReviewItem*>* items, BOOL secondary) {
      [weakSelf performAction:c items:items secondary:secondary];
    };
    _panel.onFilterChanged = ^(ReviewCategory* c) {
      [weakSelf rebuild];
    };
    self.view = _panel;

    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(rebuild)
                                               name:CUHistoryDidChangeNotification
                                             object:nil];
    // 휴지통을 비우거나 Finder에서 되돌려 놓았을 수 있으니 앱으로 돌아올 때마다 상태를 다시 본다
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(rebuild)
                                               name:NSApplicationDidBecomeActiveNotification
                                             object:nil];
    [self rebuild];
}

- (void)viewWillAppear {
    [super viewWillAppear];
    [self rebuild];
}

// ------------------------------------------------------------------ 목록

- (NSString*)stateText:(CUHistoryItemState)state color:(NSColor**)color {
    switch (state) {
        case CUHistoryItemInTrash:
            *color = NSColor.secondaryLabelColor;
            return L(@"휴지통에 있음");
        case CUHistoryItemBackInPlace:
            *color = NSColor.systemGreenColor;
            return L(@"원래 위치에 있음");
        case CUHistoryItemGone:
            *color = NSColor.tertiaryLabelColor;
            return L(@"휴지통에서 비워짐");
    }
}

- (void)rebuild {
    if (!_panel) return;
    NSMutableSet* checked = [NSMutableSet set];  // 다시 그려도 선택은 유지
    NSInteger filters[2] = {0, 0};
    for (ReviewCategory* c in _panel.categories) {
        if (c.tag >= 0 && c.tag < 2) filters[c.tag] = c.filterIndex;
        for (ReviewItem* i in c.items)
            if (i.checked && i.payload) [checked addObject:i.payload];
    }

    ReviewCategory* restorable = [ReviewCategory new];
    restorable.tag = kRestorable;
    restorable.name = L(@"되돌릴 수 있음");
    restorable.info = L(@"휴지통에 아직 있는 항목입니다. \"휴지통에서 보기\"를 누르면 Finder 휴지통에서 고른 항목이 선택됩니다. Finder에서 파일 › 되돌려 놓기(⌘⌫)로 원래 위치에 돌려놓으세요.");
    restorable.nameColumnTitle = L(@"항목 · 원래 위치");
    restorable.column1Title = L(@"크기");
    restorable.column2Title = L(@"상태");
    restorable.primaryAction = L(@"휴지통에서 보기");
    restorable.secondaryAction = L(@"기록에서 지우기");
    restorable.secondaryNeedsSelection = YES;
    restorable.filterTitles = sourceFilterTitles();
    restorable.filterIndex = filters[kRestorable];
    restorable.emptyText = L(@"되돌릴 수 있는 항목이 없습니다.");

    ReviewCategory* past = [ReviewCategory new];
    past.tag = kPast;
    past.name = L(@"지난 기록");
    past.info = L(@"원래 위치로 돌아왔거나 휴지통에서 비워진 항목입니다. 기록에서 지워도 파일에는 아무 영향이 없습니다.");
    past.nameColumnTitle = L(@"항목 · 원래 위치");
    past.column1Title = L(@"크기");
    past.column2Title = L(@"상태");
    past.primaryAction = L(@"기록에서 지우기");
    past.filterTitles = sourceFilterTitles();
    past.filterIndex = filters[kPast];
    past.emptyText = L(@"지난 기록이 없습니다.");

    NSMutableArray<ReviewItem*>* lists[2] = {[NSMutableArray array], [NSMutableArray array]};
    NSInteger group = 0;
    for (CUHistoryEntry* entry in CUHistory.shared.entries) {
        ++group;
        NSMutableArray<ReviewItem*>* rows[2] = {[NSMutableArray array], [NSMutableArray array]};
        uint64_t bytes[2] = {0, 0};
        for (CUHistoryItem* hi in entry.items) {
            CUHistoryItemState state = [CUHistory stateOfItem:hi];
            NSInteger cat = state == CUHistoryItemInTrash ? kRestorable : kPast;
            NSInteger filter = cat == kRestorable ? restorable.filterIndex : past.filterIndex;
            if (filter > 0 && ![entry.source isEqualToString:sourceFilters()[(NSUInteger)filter]]) continue;

            ReviewItem* item = [ReviewItem new];
            item.title = hi.originalPath.lastPathComponent;
            item.subtitle = tildePath(hi.originalPath);
            NSString* existing = state == CUHistoryItemInTrash ? hi.trashedPath : hi.originalPath;
            item.path = state == CUHistoryItemGone ? nil : existing;
            item.icon = state == CUHistoryItemGone ? CUSymbol(@"doc", 20) : [NSWorkspace.sharedWorkspace iconForFile:existing];
            item.column1 = hi.bytes ? CUBytes(hi.bytes) : @"—";
            NSColor* color = nil;
            item.column2 = [self stateText:state color:&color];
            item.column2Color = color;
            item.bytes = hi.bytes;
            item.checkable = YES;
            item.payload = hi;
            item.tag = group;
            item.checked = [checked containsObject:hi];
            [rows[cat] addObject:item];
            bytes[cat] += hi.bytes;
        }
        for (NSInteger cat = 0; cat < 2; ++cat) {
            if (rows[cat].count == 0) continue;
            ReviewItem* header = [ReviewItem new];
            header.header = YES;
            header.tag = group;
            header.title = [NSString stringWithFormat:@"%@ · %@", [_dateFormatter stringFromDate:entry.date], L(entry.source)];
            header.column1 = bytes[cat] ? CUBytes(bytes[cat]) : @"";
            header.column2 = [NSString stringWithFormat:L(@"%lu개"), (unsigned long)rows[cat].count];
            [lists[cat] addObject:header];
            [lists[cat] addObjectsFromArray:rows[cat]];
        }
    }
    restorable.items = lists[kRestorable];
    past.items = lists[kPast];
    _panel.categories = @[ restorable, past ];
}

// ------------------------------------------------------------------ 실행

- (void)performAction:(ReviewCategory*)c items:(NSArray<ReviewItem*>*)items secondary:(BOOL)secondary {
    NSMutableArray<CUHistoryItem*>* chosen = [NSMutableArray array];
    for (ReviewItem* i in items)
        if ([i.payload isKindOfClass:CUHistoryItem.class]) [chosen addObject:i.payload];
    if (chosen.count == 0) return;

    if (c.tag == kRestorable && !secondary)
        [self revealInTrash:chosen];
    else
        [self forget:chosen restorable:c.tag == kRestorable];
}

// macOS는 전체 디스크 접근 권한 없는 앱이 휴지통에서 파일을 꺼내는 것을 막는다 (Finder를 통해 요청해도 마찬가지).
// 그래서 Finder 휴지통에서 항목을 선택해 보여 주고, 되돌려 놓기는 사용자가 Finder에서 직접 한다.
- (void)revealInTrash:(NSArray<CUHistoryItem*>*)items {
    NSMutableArray<NSURL*>* urls = [NSMutableArray array];
    for (CUHistoryItem* i in items)
        if ([CUHistory stateOfItem:i] == CUHistoryItemInTrash) [urls addObject:[NSURL fileURLWithPath:i.trashedPath]];
    if (urls.count == 0) {
        [self rebuild];
        _panel.status = L(@"고른 항목이 더 이상 휴지통에 없습니다.");
        return;
    }
    [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:urls];
    _panel.status = [NSString stringWithFormat:L(@"Finder 휴지통에서 %lu개 항목을 선택했습니다. 파일 › 되돌려 놓기(⌘⌫)로 원래 위치에 돌려놓을 수 있습니다."),
                                               (unsigned long)urls.count];
}

- (void)forget:(NSArray<CUHistoryItem*>*)items restorable:(BOOL)restorable {
    NSString* msg = restorable
                        ? [NSString stringWithFormat:L(@"%lu개 항목을 기록에서 지웁니다. 파일은 휴지통에 그대로 남지만, 이 화면에서는 더 이상 되돌릴 수 없습니다."),
                                                     (unsigned long)items.count]
                        : [NSString stringWithFormat:L(@"%lu개 항목을 기록에서 지웁니다. 파일에는 아무 영향이 없습니다."), (unsigned long)items.count];
    if (!CUConfirm(self.view.window, L(@"기록에서 지울까요?"), msg, L(@"기록에서 지우기"), nil)) return;
    [CUHistory.shared forgetItems:items];
    _panel.status = [NSString stringWithFormat:L(@"%lu개 항목을 기록에서 지웠습니다."), (unsigned long)items.count];
}

@end
