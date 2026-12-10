#import "DiskViewController.h"

#include <memory>

#include "DiskScanner.hpp"
#import "MemoryViews.h"
#import "TreemapView.h"
#import "Permissions.h"
#import "ScanCompare.h"
#import "UIHelpers.h"

@interface DiskViewController () <NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate>
@end

@implementation DiskViewController {
    std::unique_ptr<broomservice::DiskNode> _root;
    broomservice::DiskNode* _current;
    std::shared_ptr<broomservice::ScanProgress> _progress;
    NSString* _rootPath;
    CUDiskSnapshot* _previous;  // 같은 위치의 지난 스캔 (비교용)
    BOOL _wholeDisk;

    NSPopUpButton* _targetPopup;
    NSButton* _scanButton;
    NSButton* _stopButton;
    NSButton* _upButton;
    NSTextField* _pathLabel;
    NSTextField* _sizeLabel;
    NSTextField* _status;
    NSTextField* _volumeLabel;
    SegmentBarView* _volumeBar;
    NSProgressIndicator* _spinner;
    TreemapView* _treemap;
    NSTableView* _table;
    NSTimer* _progressTimer;
    NSDate* _scanStart;
}

// ------------------------------------------------------------------ 화면 구성

- (void)loadView {
    NSView* root = [NSView new];

    NSTextField* title = CULabel(L(@"디스크 용량"), 24, NSFontWeightBold, nil);
    NSTextField* hint = CULabel(L(@"어떤 폴더가 공간을 차지하는지 한눈에 확인하세요. 칸을 누르면 그 폴더로 들어갑니다."), 12,
                                NSFontWeightRegular, NSColor.secondaryLabelColor);

    _targetPopup = [NSPopUpButton new];
    _targetPopup.translatesAutoresizingMaskIntoConstraints = NO;
    [_targetPopup addItemsWithTitles:@[ L(@"홈 폴더"), L(@"시작 디스크 전체"), L(@"폴더 선택…") ]];
    _scanButton = CUPrimaryButton(L(@"스캔"), self, @selector(askAndScan:));
    _scanButton.image = CUSymbol(@"magnifyingglass", 12);
    _scanButton.imagePosition = NSImageLeading;
    _scanButton.controlSize = NSControlSizeLarge;
    _stopButton = CUButton(L(@"중지"), self, @selector(stopScan:));
    _stopButton.hidden = YES;

    NSStackView* header = CUHStack(@[ CUVStack(@[ title, hint ], 4), CUSpacer(), _targetPopup, _stopButton, _scanButton ], 10);

    // 시작 디스크 사용량 막대
    _volumeLabel = CULabel(@"", 12, NSFontWeightMedium, nil);
    _volumeBar = [SegmentBarView new];
    _volumeBar.translatesAutoresizingMaskIntoConstraints = NO;
    NSButton* perms = CUButton(L(@"권한 확인…"), self, @selector(openPermissions:));
    perms.controlSize = NSControlSizeSmall;
    perms.font = [NSFont systemFontOfSize:11];
    NSStackView* volumeRow = CUHStack(@[ _volumeLabel, CUSpacer(), perms ], 8);

    // 경로 표시줄
    _upButton = CUButton(@"", self, @selector(goUp:));
    _upButton.image = CUSymbol(@"chevron.left", 12);
    _upButton.toolTip = L(@"상위 폴더");
    _upButton.enabled = NO;
    _pathLabel = CULabel(@"", 13, NSFontWeightSemibold, nil);
    _pathLabel.lineBreakMode = NSLineBreakByTruncatingHead;
    _sizeLabel = CULabel(@"", 13, NSFontWeightRegular, NSColor.secondaryLabelColor);
    [_sizeLabel setContentCompressionResistancePriority:NSLayoutPriorityRequired
                                         forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSStackView* pathRow = CUHStack(@[ _upButton, _pathLabel, CUSpacer(), _sizeLabel ], 8);

    // 트리맵 + 목록
    _treemap = [TreemapView new];
    _treemap.translatesAutoresizingMaskIntoConstraints = NO;
    _treemap.wantsLayer = YES;
    _treemap.layer.cornerRadius = 8;
    _treemap.layer.masksToBounds = YES;
    __weak DiskViewController* weakSelf = self;
    _treemap.onOpen = ^(broomservice::DiskNode* node) {
      [weakSelf showNode:node];
    };
    _treemap.onHover = ^(broomservice::DiskNode* node) {
      [weakSelf hoverNode:node];
    };
    _treemap.onSelect = ^(broomservice::DiskNode* node) {
      [weakSelf selectInList:node];
    };
    _treemap.menuForNode = ^NSMenu*(broomservice::DiskNode* node) {
      return [weakSelf menuForNode:node];
    };

    _table = [NSTableView new];
    _table.style = NSTableViewStyleInset;
    _table.rowHeight = 30;
    _table.headerView = nil;
    _table.dataSource = self;
    _table.delegate = self;
    _table.target = self;
    _table.doubleAction = @selector(tableDoubleClicked:);
    NSMenu* menu = [NSMenu new];
    menu.delegate = self;
    _table.menu = menu;
    NSTableColumn* col = [[NSTableColumn alloc] initWithIdentifier:@"item"];
    [_table addTableColumn:col];
    NSScrollView* tableScroll = [NSScrollView new];
    tableScroll.documentView = _table;
    tableScroll.hasVerticalScroller = YES;
    tableScroll.translatesAutoresizingMaskIntoConstraints = NO;
    tableScroll.drawsBackground = NO;

    _spinner = [NSProgressIndicator new];
    _spinner.style = NSProgressIndicatorStyleSpinning;
    _spinner.controlSize = NSControlSizeSmall;
    _spinner.displayedWhenStopped = NO;
    _spinner.translatesAutoresizingMaskIntoConstraints = NO;
    _status = CULabel(@"", 11.5, NSFontWeightRegular, NSColor.secondaryLabelColor);
    _status.lineBreakMode = NSLineBreakByTruncatingMiddle;
    NSStackView* statusRow = CUHStack(@[ _spinner, _status ], 6);

    for (NSView* v in @[ header, volumeRow, _volumeBar, pathRow, _treemap, tableScroll, statusRow ]) [root addSubview:v];
    const CGFloat m = 24;
    [NSLayoutConstraint activateConstraints:@[
        [header.topAnchor constraintEqualToAnchor:root.topAnchor constant:8],
        [header.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:m],
        [header.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-m],

        [volumeRow.topAnchor constraintEqualToAnchor:header.bottomAnchor constant:18],
        [volumeRow.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:m],
        [volumeRow.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-m],
        [_volumeBar.topAnchor constraintEqualToAnchor:volumeRow.bottomAnchor constant:6],
        [_volumeBar.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:m],
        [_volumeBar.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-m],
        [_volumeBar.heightAnchor constraintEqualToConstant:10],

        [pathRow.topAnchor constraintEqualToAnchor:_volumeBar.bottomAnchor constant:18],
        [pathRow.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:m],
        [pathRow.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-m],

        [_treemap.topAnchor constraintEqualToAnchor:pathRow.bottomAnchor constant:10],
        [_treemap.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:m],
        [_treemap.bottomAnchor constraintEqualToAnchor:statusRow.topAnchor constant:-10],
        [tableScroll.topAnchor constraintEqualToAnchor:_treemap.topAnchor],
        [tableScroll.bottomAnchor constraintEqualToAnchor:_treemap.bottomAnchor],
        [tableScroll.leadingAnchor constraintEqualToAnchor:_treemap.trailingAnchor constant:4],
        [tableScroll.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-(m - 12)],
        [tableScroll.widthAnchor constraintEqualToConstant:300],

        [statusRow.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:m],
        [statusRow.trailingAnchor constraintLessThanOrEqualToAnchor:root.trailingAnchor constant:-m],
        [statusRow.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-14],
    ]];
    self.view = root;
    [self updateVolumeInfo];
    [self updatePath];
}

- (void)updateVolumeInfo {
    NSURL* url = [NSURL fileURLWithPath:@"/"];
    NSDictionary* v = [url resourceValuesForKeys:@[
        NSURLVolumeTotalCapacityKey, NSURLVolumeAvailableCapacityForImportantUsageKey, NSURLVolumeLocalizedNameKey
    ]
                                           error:nil];
    uint64_t total = [v[NSURLVolumeTotalCapacityKey] unsignedLongLongValue];
    uint64_t avail = [v[NSURLVolumeAvailableCapacityForImportantUsageKey] unsignedLongLongValue];
    uint64_t used = total > avail ? total - avail : 0;
    _volumeLabel.stringValue = [NSString stringWithFormat:L(@"%@ — %@ 사용 중 / 전체 %@ (여유 %@)"),
                                                         v[NSURLVolumeLocalizedNameKey] ?: @"Macintosh HD", CUBytes(used),
                                                         CUBytes(total), CUBytes(avail)];
    [_volumeBar setSegments:@[ @(used), @(avail) ]
                     colors:@[ NSColor.controlAccentColor, NSColor.quaternaryLabelColor ]];
}

// ------------------------------------------------------------------ 스캔

- (void)openPermissions:(id)sender {
    [PermissionsWindowController.shared showWindow:nil];
}

- (BOOL)isScanning {
    return _progress != nullptr;
}

- (void)startScanFromMenu {
    if (!_progress) [self askAndScan:nil];
}

- (void)askAndScan:(id)sender {
    // 고른 위치와 겹치는 권한만 묻는다 (사용자 폴더는 디스크 전체·홈 폴더 스캔에 들어간다)
    NSString* root = _targetPopup.indexOfSelectedItem == 1 ? @"/" : NSHomeDirectory();
    NSMutableArray<NSNumber*>* needed = [NSMutableArray array];
    if (_targetPopup.indexOfSelectedItem != 2) {
        for (NSInteger p = 0; p < CUPermissionAutomation; ++p)
            for (NSString* path in CUPermissionPaths((CUPermission)p))
                if ([path hasPrefix:root]) {
                    [needed addObject:@(p)];
                    break;
                }
    }
    CURequestPermissions(self.view.window, needed, ^(BOOL proceed) {
      if (proceed) [self startScan:sender];
    });
}

- (void)startScan:(id)sender {
    if (_progress) return;
    NSString* path;
    _wholeDisk = NO;
    switch (_targetPopup.indexOfSelectedItem) {
        case 1:
            path = @"/";
            _wholeDisk = YES;
            break;
        case 2: {
            NSOpenPanel* panel = [NSOpenPanel openPanel];
            panel.canChooseDirectories = YES;
            panel.canChooseFiles = NO;
            panel.prompt = L(@"스캔");
            if ([panel runModal] != NSModalResponseOK) return;
            path = panel.URL.path;
            break;
        }
        default:
            path = NSHomeDirectory();
    }
    _rootPath = path;

    auto progress = std::make_shared<broomservice::ScanProgress>();
    _progress = progress;
    _scanStart = [NSDate date];
    _scanButton.enabled = NO;
    _stopButton.hidden = NO;
    _targetPopup.enabled = NO;
    [_spinner startAnimation:nil];
    _root.reset();
    _current = nullptr;
    _treemap.placeholder = L(@"스캔하는 중입니다…");
    _treemap.node = nullptr;
    [_table reloadData];
    [self updatePath];

    _progressTimer = [NSTimer scheduledTimerWithTimeInterval:0.25
                                                      target:self
                                                    selector:@selector(progressTick:)
                                                    userInfo:nil
                                                     repeats:YES];

    std::string root = CUStd(path);
    BOOL whole = _wholeDisk;
    __weak DiskViewController* weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
      broomservice::DiskScanOptions options = whole ? broomservice::wholeDiskOptions() : broomservice::DiskScanOptions{};
      auto holder = std::make_shared<std::unique_ptr<broomservice::DiskNode>>(broomservice::scanDisk(root, options, *progress));
      dispatch_async(dispatch_get_main_queue(), ^{
        DiskViewController* s = weakSelf;
        if (s) [s scanFinished:std::move(*holder) progress:progress];
      });
    });
}

- (void)stopScan:(id)sender {
    if (_progress) _progress->cancel = true;
    _status.stringValue = L(@"중지하는 중…");
}

- (void)progressTick:(NSTimer*)timer {
    if (!_progress) return;
    NSTimeInterval elapsed = -[_scanStart timeIntervalSinceNow];
    _status.stringValue = [NSString stringWithFormat:L(@"스캔 중… 파일 %@개 · %@ · %.0f초  %@"),
                                                    [NSNumberFormatter localizedStringFromNumber:@(_progress->files.load())
                                                                                     numberStyle:NSNumberFormatterDecimalStyle],
                                                    CUBytes(_progress->bytes.load()), elapsed,
                                                    CUStr(_progress->currentPath())];
}

- (void)scanFinished:(std::unique_ptr<broomservice::DiskNode>)root progress:(std::shared_ptr<broomservice::ScanProgress>)progress {
    [_progressTimer invalidate];
    _progressTimer = nil;
    BOOL cancelled = progress->cancel.load();
    _progress.reset();
    [_spinner stopAnimation:nil];
    _scanButton.enabled = YES;
    _stopButton.hidden = YES;
    _targetPopup.enabled = YES;

    _treemap.placeholder = nil;
    _root = std::move(root);
    if (_wholeDisk) _root->name = "/";
    // 끝까지 마친 스캔만 저장하고 비교한다 (중지한 스캔은 일부만 센 것이라 비교하면 틀린다)
    _previous = cancelled ? nil : CUDiskSnapshotSwap(_rootPath, _root.get());
    [self showNode:_root.get()];

    NSTimeInterval elapsed = -[_scanStart timeIntervalSinceNow];
    uint64_t errors = progress->errors.load();
    NSString* summary = [NSString stringWithFormat:L(@"%@ 파일 %@개, %@ — %.1f초"), cancelled ? L(@"(중지됨)") : L(@"완료:"),
                                                  [NSNumberFormatter localizedStringFromNumber:@(_root->fileCount)
                                                                                   numberStyle:NSNumberFormatterDecimalStyle],
                                                  CUBytes(_root->size), elapsed];
    if (errors > 0)
        summary = [summary stringByAppendingFormat:L(@" · 접근할 수 없는 폴더 %llu개 (권한이 없거나 제외한 폴더)"),
                                                   (unsigned long long)errors];
    if (_previous) {
        NSString* delta = CUDeltaText((int64_t)_root->size - (int64_t)_previous.total);
        NSString* date = [CUDateFormatter(@"MMMd") stringFromDate:_previous.date];
        summary = [summary stringByAppendingFormat:@" · %@",
                                                   delta ? [NSString stringWithFormat:L(@"지난 스캔(%@)보다 %@"), date, delta]
                                                         : [NSString stringWithFormat:L(@"지난 스캔(%@)과 비슷함"), date]];
    }
    _status.stringValue = summary;
    [self updateVolumeInfo];
}

// ------------------------------------------------------------------ 탐색

// 지난 스캔보다 늘거나 줄어든 크기 (지난 기록이 없거나 1 MB 미만 차이면 nil)
- (NSString*)deltaForNode:(const broomservice::DiskNode*)n {
    if (!_previous || n->isAggregate) return nil;
    NSString* p = CUStr(n->path());
    int64_t old = [_previous sizeForPath:p];
    if (old < 0) {
        // 지난번에 하위 항목까지 기록한 폴더에 없던 항목: 새로 생겼거나 1 MB보다 작았다
        if (!n->parent || ![_previous recordedChildrenOf:CUStr(n->parent->path())]) return nil;
        old = 0;
    }
    return CUDeltaText((int64_t)n->size - old);
}

- (void)showNode:(broomservice::DiskNode*)node {
    if (!node || !node->isDir) return;
    _current = node;
    _treemap.node = node;
    [_table reloadData];
    [self updatePath];
}

- (void)goUp:(id)sender {
    if (_current && _current->parent) [self showNode:_current->parent];
}

- (void)updatePath {
    if (!_current) {
        _pathLabel.stringValue = _progress ? CUStr(CUStd(_rootPath)) : L(@"스캔 결과 없음");
        _sizeLabel.stringValue = @"";
        _upButton.enabled = NO;
        return;
    }
    NSString* p = CUStr(_current->path());
    NSString* home = NSHomeDirectory();
    if ([p hasPrefix:home]) p = [@"~" stringByAppendingString:[p substringFromIndex:home.length]];
    _pathLabel.stringValue = p;
    _sizeLabel.stringValue = [NSString stringWithFormat:L(@"%@ · 파일 %@개"), CUBytes(_current->size),
                                                       [NSNumberFormatter localizedStringFromNumber:@(_current->fileCount)
                                                                                        numberStyle:NSNumberFormatterDecimalStyle]];
    if (NSString* d = [self deltaForNode:_current])
        _sizeLabel.stringValue = [_sizeLabel.stringValue stringByAppendingFormat:L(@" · 지난번보다 %@"), d];
    _upButton.enabled = _current->parent != nullptr;
}

- (void)hoverNode:(broomservice::DiskNode*)node {
    if (_progress) return;
    if (!node) {
        _status.stringValue = @"";
        return;
    }
    double pct = (_current && _current->size) ? 100.0 * (double)node->size / (double)_current->size : 0;
    NSString* kind = node->isAggregate ? L(@"작은 파일 묶음") : node->isDir ? L(@"폴더") : L(@"파일");
    _status.stringValue = [NSString stringWithFormat:@"%@ — %@ (%.1f%%) · %@", CUStr(node->path()), CUBytes(node->size), pct, kind];
    if (NSString* d = [self deltaForNode:node])
        _status.stringValue = [_status.stringValue stringByAppendingFormat:L(@" · 지난번보다 %@"), d];
}

- (void)selectInList:(broomservice::DiskNode*)node {
    if (!_current) return;
    for (size_t i = 0; i < _current->children.size(); ++i) {
        if (_current->children[i].get() == node || node->parent == _current->children[i].get()) {
            [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:i] byExtendingSelection:NO];
            [_table scrollRowToVisible:(NSInteger)i];
            break;
        }
    }
}

// ------------------------------------------------------------------ 목록

- (NSInteger)numberOfRowsInTableView:(NSTableView*)tableView {
    return _current ? (NSInteger)_current->children.size() : 0;
}

- (NSView*)tableView:(NSTableView*)tv viewForTableColumn:(NSTableColumn*)column row:(NSInteger)row {
    NSTableCellView* cell = [tv makeViewWithIdentifier:@"DiskRow" owner:self];
    if (!cell) {
        cell = [NSTableCellView new];
        cell.identifier = @"DiskRow";
        NSView* swatch = [NSView new];
        swatch.wantsLayer = YES;
        swatch.layer.cornerRadius = 3;
        swatch.translatesAutoresizingMaskIntoConstraints = NO;
        swatch.identifier = @"swatch";
        NSImageView* icon = [NSImageView new];
        icon.translatesAutoresizingMaskIntoConstraints = NO;
        NSTextField* name = CULabel(@"", 12.5, NSFontWeightRegular, nil);
        name.lineBreakMode = NSLineBreakByTruncatingMiddle;
        NSTextField* size = CULabel(@"", 12, NSFontWeightMedium, NSColor.secondaryLabelColor);
        size.alignment = NSTextAlignmentRight;
        size.identifier = @"size";
        NSTextField* delta = CULabel(@"", 11, NSFontWeightMedium, NSColor.secondaryLabelColor);
        delta.alignment = NSTextAlignmentRight;
        delta.identifier = @"delta";
        [delta setContentCompressionResistancePriority:NSLayoutPriorityRequired
                                        forOrientation:NSLayoutConstraintOrientationHorizontal];
        [size setContentCompressionResistancePriority:NSLayoutPriorityRequired
                                       forOrientation:NSLayoutConstraintOrientationHorizontal];
        for (NSView* v in @[ swatch, icon, name, delta, size ]) [cell addSubview:v];
        cell.imageView = icon;
        cell.textField = name;
        [NSLayoutConstraint activateConstraints:@[
            [swatch.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:2],
            [swatch.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
            [swatch.widthAnchor constraintEqualToConstant:4],
            [swatch.heightAnchor constraintEqualToConstant:20],
            [icon.leadingAnchor constraintEqualToAnchor:swatch.trailingAnchor constant:6],
            [icon.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
            [icon.widthAnchor constraintEqualToConstant:18],
            [icon.heightAnchor constraintEqualToConstant:18],
            [name.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:6],
            [name.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
            [delta.leadingAnchor constraintGreaterThanOrEqualToAnchor:name.trailingAnchor constant:6],
            [delta.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
            [size.leadingAnchor constraintEqualToAnchor:delta.trailingAnchor constant:8],
            [size.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-4],
            [size.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
        ]];
    }
    broomservice::DiskNode* n = _current->children[(size_t)row].get();
    cell.textField.stringValue = n->isAggregate ? [NSString stringWithFormat:L(@"작은 파일 %llu개"), (unsigned long long)n->fileCount]
                                               : CUStr(n->name);
    cell.imageView.image = n->isAggregate ? CUSymbol(@"doc.on.doc", 13)
                           : n->isDir     ? CUSymbol(@"folder.fill", 13)
                                          : CUSymbol(@"doc", 13);
    cell.imageView.contentTintColor = n->isDir ? NSColor.systemBlueColor : NSColor.secondaryLabelColor;
    for (NSView* v in cell.subviews) {
        if ([v.identifier isEqualToString:@"swatch"])
            v.layer.backgroundColor = [TreemapView colorForIndex:row node:n].CGColor;
        if ([v.identifier isEqualToString:@"size"]) ((NSTextField*)v).stringValue = CUBytes(n->size);
        if ([v.identifier isEqualToString:@"delta"]) {
            NSString* d = [self deltaForNode:n];
            ((NSTextField*)v).stringValue = d ?: @"";
            ((NSTextField*)v).textColor = [d hasPrefix:@"+"] ? NSColor.systemOrangeColor : NSColor.systemGreenColor;
        }
    }
    return cell;
}

- (void)tableViewSelectionDidChange:(NSNotification*)notification {
    NSInteger row = _table.selectedRow;
    _treemap.highlighted = (_current && row >= 0) ? _current->children[(size_t)row].get() : nullptr;
    if (_treemap.highlighted) [self hoverNode:_treemap.highlighted];
}

- (void)tableDoubleClicked:(id)sender {
    NSInteger row = _table.clickedRow;
    if (_current && row >= 0) [self showNode:_current->children[(size_t)row].get()];
}

- (void)menuNeedsUpdate:(NSMenu*)menu {
    [menu removeAllItems];
    NSInteger row = _table.clickedRow;
    if (!_current || row < 0) return;
    NSMenu* m = [self menuForNode:_current->children[(size_t)row].get()];
    for (NSMenuItem* item in m.itemArray.copy) {
        [m removeItem:item];
        [menu addItem:item];
    }
}

// ------------------------------------------------------------------ 항목 작업

- (NSMenu*)menuForNode:(broomservice::DiskNode*)node {
    if (!node || node->isAggregate || _progress) return nil;
    NSMenu* menu = [NSMenu new];
    NSValue* ref = [NSValue valueWithPointer:node];
    if (node->isDir) {
        NSMenuItem* open = [menu addItemWithTitle:L(@"열기") action:@selector(menuOpen:) keyEquivalent:@""];
        open.target = self;
        open.representedObject = ref;
    }
    NSMenuItem* reveal = [menu addItemWithTitle:L(@"Finder에서 보기") action:@selector(menuReveal:) keyEquivalent:@""];
    reveal.target = self;
    reveal.representedObject = ref;
    [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem* trash = [menu addItemWithTitle:L(@"휴지통으로 이동…") action:@selector(menuTrash:) keyEquivalent:@""];
    trash.target = self;
    trash.representedObject = ref;
    return menu;
}

- (void)menuOpen:(NSMenuItem*)item {
    [self showNode:(broomservice::DiskNode*)[item.representedObject pointerValue]];
}

- (void)menuReveal:(NSMenuItem*)item {
    auto* node = (broomservice::DiskNode*)[item.representedObject pointerValue];
    CURevealInFinder(@[ CUStr(node->path()) ]);
}

- (void)menuTrash:(NSMenuItem*)item {
    auto* node = (broomservice::DiskNode*)[item.representedObject pointerValue];
    if (!node->parent) return;
    NSString* path = CUStr(node->path());
    NSString* msg = [NSString stringWithFormat:L(@"%@\n\n%@를 휴지통으로 옮깁니다. 휴지통을 비우기 전까지는 \"정리 기록\"에서 되돌릴 수 있습니다."),
                                              path, CUBytes(node->size)];
    if (!CUConfirm(self.view.window, L(@"휴지통으로 옮길까요?"), msg, L(@"휴지통으로 이동"), nil)) return;

    __weak DiskViewController* weakSelf = self;
    CURecycle(@[ [NSURL fileURLWithPath:path] ], @"디스크 용량", @{path : @(node->size)}, ^(NSArray<NSURL*>* trashed, NSError* error) {
      DiskViewController* s = weakSelf;
      if (!s) return;
      if (trashed.count == 0) {
          CUInfo(s.view.window, L(@"휴지통으로 옮기지 못했습니다"), error.localizedDescription);
          return;
      }
      broomservice::DiskNode* parent = node->parent;
      // 현재 보고 있는 폴더가 삭제 대상 안에 있으면 부모로 이동
      for (broomservice::DiskNode* n = s->_current; n; n = n->parent)
          if (n == node) s->_current = parent;
      node->removeFromParent();
      [s showNode:s->_current];
      [s updateVolumeInfo];
      s->_status.stringValue = [NSString stringWithFormat:L(@"휴지통으로 옮김: %@"), path];
    });
}

@end
