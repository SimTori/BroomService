#import "AppsViewController.h"

#include <algorithm>
#include <atomic>
#include <ctime>
#include <memory>
#include <unordered_set>
#include <vector>

#include "AppScanner.hpp"
#include "LeftoverScanner.hpp"
#include "UpdateChecker.hpp"
#include "Util.hpp"
#import "IgnoreList.h"
#import "Permissions.h"
#import "ScanCompare.h"
#import "UIHelpers.h"

typedef NS_ENUM(NSInteger, AppsMode) {
    AppsModeApps = 0,
    AppsModeUpdates = 1,
    AppsModeLeftovers = 2,
};

namespace {
struct ScanResult {
    std::vector<broomservice::AppInfo> apps;
    std::vector<broomservice::Leftover> leftovers;
};

bool isRemovable(const broomservice::AppInfo& app) { return !app.isApple || app.fromAppStore; }

int64_t effectiveLastUse(const broomservice::AppInfo& a) { return a.lastUsed ? a.lastUsed : a.dateAdded; }
}  // namespace

// 아이콘 + 두 줄 텍스트 셀
@interface CUTwoLineCell : NSTableCellView
@property (nonatomic, strong) NSTextField* detailField;
@end

@implementation CUTwoLineCell
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        NSImageView* icon = [NSImageView new];
        icon.translatesAutoresizingMaskIntoConstraints = NO;
        NSTextField* title = CULabel(@"", 13, NSFontWeightMedium, nil);
        _detailField = CULabel(@"", 11, NSFontWeightRegular, NSColor.secondaryLabelColor);
        _detailField.lineBreakMode = NSLineBreakByTruncatingMiddle;
        [self addSubview:icon];
        [self addSubview:title];
        [self addSubview:_detailField];
        self.imageView = icon;
        self.textField = title;
        [NSLayoutConstraint activateConstraints:@[
            [icon.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:2],
            [icon.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [icon.widthAnchor constraintEqualToConstant:30],
            [icon.heightAnchor constraintEqualToConstant:30],
            [title.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:8],
            [title.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor],
            [title.bottomAnchor constraintEqualToAnchor:self.centerYAnchor constant:1],
            [_detailField.leadingAnchor constraintEqualToAnchor:title.leadingAnchor],
            [_detailField.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor],
            [_detailField.topAnchor constraintEqualToAnchor:self.centerYAnchor constant:2],
        ]];
    }
    return self;
}
@end

@interface AppsViewController () <NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate>
@end

@implementation AppsViewController {
    std::vector<broomservice::AppInfo> _apps;
    std::vector<broomservice::UpdateInfo> _updates;
    std::vector<broomservice::Leftover> _leftovers;
    std::vector<bool> _appChecked, _updateChecked, _leftoverChecked;
    std::vector<size_t> _rows;  // 현재 모드에서 표시 중인 항목의 인덱스

    AppsMode _mode;
    BOOL _scanning, _checkingUpdates, _hasScanned;
    int _unusedDays;
    NSString* _sortKey;
    BOOL _sortAscending;

    NSTableView* _table;
    NSSegmentedControl* _segment;
    NSPopUpButton* _filterPopup;
    NSButton* _scanButton;
    std::shared_ptr<std::atomic<bool>> _cancel;  // 진행 중인 스캔/업데이트 확인의 중지 플래그
    NSProgressIndicator* _spinner;
    NSTextField* _status;
    NSTextField* _compareLabel;
    NSString* _comparisons[3];  // 탭별 지난 스캔과 비교한 문장
    NSTextField* _summary;
    NSTextField* _hint;
    NSButton* _selectAllButton;
    NSButton* _actionButton;
    NSButton* _ignoreButton;
    NSView* _emptyView;
    NSTextField* _emptyLabel;
    NSCache<NSString*, NSImage*>* _icons;
}

// ------------------------------------------------------------------ 화면 구성

- (void)loadView {
    _icons = [NSCache new];
    _sortKey = @"size";
    _sortAscending = NO;

    NSView* root = [NSView new];

    NSTextField* title = CULabel(L(@"앱 정리"), 24, NSFontWeightBold, nil);
    _hint = CULabel(L(@"오래 사용하지 않은 앱과 업데이트, 삭제된 앱이 남긴 파일을 찾아 정리합니다."), 12,
                    NSFontWeightRegular, NSColor.secondaryLabelColor);

    _scanButton = CUPrimaryButton(L(@"스캔"), self, @selector(scanOrStop:));
    _scanButton.image = CUSymbol(@"magnifyingglass", 12);
    _scanButton.imagePosition = NSImageLeading;
    _scanButton.controlSize = NSControlSizeLarge;

    _segment = [NSSegmentedControl segmentedControlWithLabels:@[ L(@"앱"), L(@"업데이트"), L(@"찌꺼기 파일") ]
                                                 trackingMode:NSSegmentSwitchTrackingSelectOne
                                                       target:self
                                                       action:@selector(modeChanged:)];
    _segment.selectedSegment = 0;
    _segment.segmentStyle = NSSegmentStyleAutomatic;
    _segment.translatesAutoresizingMaskIntoConstraints = NO;
    for (NSInteger i = 0; i < 3; ++i) [_segment setWidth:130 forSegment:i];

    _filterPopup = [NSPopUpButton new];
    _filterPopup.translatesAutoresizingMaskIntoConstraints = NO;
    [_filterPopup addItemsWithTitles:@[ L(@"모든 앱"), L(@"30일 이상 미사용"), L(@"90일 이상 미사용"), L(@"180일 이상 미사용"),
                                        L(@"1년 이상 미사용") ]];
    _filterPopup.target = self;
    _filterPopup.action = @selector(filterChanged:);

    _spinner = [NSProgressIndicator new];
    _spinner.style = NSProgressIndicatorStyleSpinning;
    _spinner.controlSize = NSControlSizeSmall;
    _spinner.displayedWhenStopped = NO;
    _spinner.translatesAutoresizingMaskIntoConstraints = NO;
    _status = CULabel(@"", 12, NSFontWeightRegular, NSColor.secondaryLabelColor);
    _status.lineBreakMode = NSLineBreakByTruncatingTail;
    [_status setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                      forOrientation:NSLayoutConstraintOrientationHorizontal];

    NSStackView* header = CUHStack(@[ CUVStack(@[ title, _hint ], 4), CUSpacer(), _scanButton ], 12);
    _compareLabel = CULabel(@"", 12, NSFontWeightRegular, NSColor.secondaryLabelColor);
    _compareLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_compareLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow + 1
                                            forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSStackView* toolbar = CUHStack(@[ _segment, _filterPopup, _compareLabel, CUSpacer(), _spinner, _status ], 10);

    // 테이블
    _table = [NSTableView new];
    _table.style = NSTableViewStyleInset;
    _table.rowHeight = 44;
    _table.usesAlternatingRowBackgroundColors = NO;
    _table.allowsMultipleSelection = YES;
    _table.dataSource = self;
    _table.delegate = self;
    _table.doubleAction = @selector(revealClicked:);
    _table.target = self;
    _table.columnAutoresizingStyle = NSTableViewFirstColumnOnlyAutoresizingStyle;
    NSMenu* menu = [NSMenu new];
    menu.delegate = self;
    _table.menu = menu;

    NSScrollView* scroll = [NSScrollView new];
    scroll.documentView = _table;
    scroll.hasVerticalScroller = YES;
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.borderType = NSNoBorder;

    // 빈 화면 안내
    _emptyView = [NSView new];
    _emptyView.translatesAutoresizingMaskIntoConstraints = NO;
    NSImageView* emptyIcon = [NSImageView imageViewWithImage:CUSymbol(@"sparkles", 44)];
    emptyIcon.contentTintColor = NSColor.tertiaryLabelColor;
    emptyIcon.translatesAutoresizingMaskIntoConstraints = NO;
    _emptyLabel = CULabel(L(@"스캔 버튼을 눌러 설치된 앱을 확인하세요."), 14, NSFontWeightMedium,
                          NSColor.secondaryLabelColor);
    _emptyLabel.alignment = NSTextAlignmentCenter;
    NSStackView* emptyStack = CUVStack(@[ emptyIcon, _emptyLabel ], 12);
    emptyStack.alignment = NSLayoutAttributeCenterX;
    [_emptyView addSubview:emptyStack];
    [NSLayoutConstraint activateConstraints:@[
        [emptyStack.centerXAnchor constraintEqualToAnchor:_emptyView.centerXAnchor],
        [emptyStack.centerYAnchor constraintEqualToAnchor:_emptyView.centerYAnchor],
    ]];

    // 하단 바
    _summary = CULabel(@"", 12, NSFontWeightMedium, nil);
    _selectAllButton = CUButton(L(@"모두 선택"), self, @selector(toggleSelectAll:));
    NSButton* reveal = CUButton(L(@"Finder에서 보기"), self, @selector(revealSelected:));
    _actionButton = CUPrimaryButton(L(@"선택한 앱 제거"), self, @selector(performAction:));
    _ignoreButton = CUButton(L(@"무시하기"), self, @selector(ignoreChecked:));
    _ignoreButton.toolTip = L(@"고른 항목을 이 목록에서 숨깁니다. 파일은 그대로 두며, 앱 메뉴 › 무시 목록…에서 다시 보이게 할 수 있습니다.");
    NSStackView* footer = CUHStack(@[ _summary, CUSpacer(), _selectAllButton, reveal, _ignoreButton, _actionButton ], 10);

    for (NSView* v in @[ header, toolbar, scroll, _emptyView, footer ]) [root addSubview:v];
    const CGFloat m = 24;
    [NSLayoutConstraint activateConstraints:@[
        [header.topAnchor constraintEqualToAnchor:root.topAnchor constant:8],
        [header.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:m],
        [header.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-m],
        [toolbar.topAnchor constraintEqualToAnchor:header.bottomAnchor constant:18],
        [toolbar.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:m],
        [toolbar.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-m],
        [scroll.topAnchor constraintEqualToAnchor:toolbar.bottomAnchor constant:12],
        [scroll.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:m - 10],
        [scroll.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-(m - 10)],
        [scroll.bottomAnchor constraintEqualToAnchor:footer.topAnchor constant:-12],
        [_emptyView.topAnchor constraintEqualToAnchor:scroll.topAnchor],
        [_emptyView.bottomAnchor constraintEqualToAnchor:scroll.bottomAnchor],
        [_emptyView.leadingAnchor constraintEqualToAnchor:scroll.leadingAnchor],
        [_emptyView.trailingAnchor constraintEqualToAnchor:scroll.trailingAnchor],
        [footer.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:m],
        [footer.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-m],
        [footer.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-16],
    ]];
    self.view = root;

    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(refresh)
                                               name:CUIgnoreListDidChangeNotification
                                             object:nil];
    [self rebuildColumns];
    [self refresh];
}

// ------------------------------------------------------------------ 무시 목록

- (NSString*)placeForMode:(AppsMode)mode {
    return mode == AppsModeApps ? @"앱 정리 › 앱" : mode == AppsModeUpdates ? @"앱 정리 › 업데이트" : @"앱 정리 › 찌꺼기 파일";
}

- (NSString*)pathAt:(size_t)idx mode:(AppsMode)mode {
    const std::string& p = mode == AppsModeApps      ? _apps[idx].path
                           : mode == AppsModeUpdates ? _updates[idx].appPath
                                                     : _leftovers[idx].path;
    return p.empty() ? nil : CUStr(p);
}

- (BOOL)isIgnored:(size_t)idx mode:(AppsMode)mode {
    return [CUIgnoreList.shared containsPath:[self pathAt:idx mode:mode] place:[self placeForMode:mode]];
}

- (size_t)visibleCount:(AppsMode)mode {
    size_t n = mode == AppsModeApps ? _apps.size() : mode == AppsModeUpdates ? _updates.size() : _leftovers.size();
    size_t count = 0;
    for (size_t i = 0; i < n; ++i) count += ![self isIgnored:i mode:mode];
    return count;
}

- (void)ignorePaths:(NSArray<NSString*>*)paths {
    if (!paths.count) return;
    [CUIgnoreList.shared addPaths:paths place:[self placeForMode:_mode]];
    [self setBusy:NO
           status:[NSString stringWithFormat:L(@"%lu개 항목을 무시합니다. 앱 메뉴 › 무시 목록…에서 다시 보이게 할 수 있습니다."),
                                             (unsigned long)paths.count]];
}

- (void)ignoreChecked:(id)sender {
    auto& checked = [self checkedVector];
    NSMutableArray* paths = [NSMutableArray array];
    for (size_t i = 0; i < checked.size(); ++i) {
        if (!checked[i]) continue;
        checked[i] = false;
        NSString* p = [self pathAt:i mode:_mode];
        if (p) [paths addObject:p];
    }
    [self ignorePaths:paths];
}

- (void)ignoreClicked:(id)sender {
    NSInteger row = _table.clickedRow;
    if (row < 0) return;
    NSIndexSet* sel = _table.selectedRowIndexes;
    NSIndexSet* rows = [sel containsIndex:(NSUInteger)row] && sel.count > 1 ? sel : [NSIndexSet indexSetWithIndex:(NSUInteger)row];
    auto& checked = [self checkedVector];
    [rows enumerateIndexesUsingBlock:^(NSUInteger r, BOOL* stop) {
      if (r < self->_rows.size() && self->_rows[r] < checked.size()) checked[self->_rows[r]] = false;
    }];
    [self ignorePaths:[self pathsForRows:rows]];
}

- (NSTableColumn*)column:(NSString*)ident title:(NSString*)title width:(CGFloat)width sortKey:(NSString*)sortKey {
    NSTableColumn* c = [[NSTableColumn alloc] initWithIdentifier:ident];
    c.title = title;
    c.width = width;
    c.minWidth = MIN(width, 60);
    if (sortKey) c.sortDescriptorPrototype = [NSSortDescriptor sortDescriptorWithKey:sortKey ascending:YES];
    return c;
}

- (void)rebuildColumns {
    while (_table.tableColumns.count) [_table removeTableColumn:_table.tableColumns.lastObject];
    NSTableColumn* check = [self column:@"check" title:@"" width:28 sortKey:nil];
    check.minWidth = 28;
    check.maxWidth = 28;
    [_table addTableColumn:check];
    switch (_mode) {
        case AppsModeApps:
            [_table addTableColumn:[self column:@"name" title:L(@"앱") width:330 sortKey:@"name"]];
            [_table addTableColumn:[self column:@"lastUsed" title:L(@"마지막 사용") width:130 sortKey:@"lastUsed"]];
            [_table addTableColumn:[self column:@"size" title:L(@"크기") width:100 sortKey:@"size"]];
            [_table addTableColumn:[self column:@"status" title:L(@"상태") width:220 sortKey:nil]];
            break;
        case AppsModeUpdates:
            [_table addTableColumn:[self column:@"name" title:L(@"앱") width:330 sortKey:@"name"]];
            [_table addTableColumn:[self column:@"current" title:L(@"현재 버전") width:130 sortKey:nil]];
            [_table addTableColumn:[self column:@"latest" title:L(@"최신 버전") width:150 sortKey:nil]];
            [_table addTableColumn:[self column:@"source" title:L(@"업데이트 방법") width:140 sortKey:@"source"]];
            break;
        case AppsModeLeftovers:
            [_table addTableColumn:[self column:@"name" title:L(@"항목") width:380 sortKey:@"name"]];
            [_table addTableColumn:[self column:@"category" title:L(@"종류") width:120 sortKey:@"category"]];
            [_table addTableColumn:[self column:@"size" title:L(@"크기") width:100 sortKey:@"size"]];
            [_table addTableColumn:[self column:@"confidence" title:L(@"판단") width:140 sortKey:@"confidence"]];
            break;
    }
    [_table sizeLastColumnToFit];
}

// ------------------------------------------------------------------ 데이터 → 화면

- (void)rebuildRows {
    _rows.clear();
    switch (_mode) {
        case AppsModeApps: {
            const int64_t cutoff = static_cast<int64_t>(std::time(nullptr)) - static_cast<int64_t>(_unusedDays) * 86400;
            for (size_t i = 0; i < _apps.size(); ++i) {
                if ([self isIgnored:i mode:AppsModeApps]) continue;
                if (_unusedDays > 0) {
                    const auto& a = _apps[i];
                    int64_t last = effectiveLastUse(a);
                    if (!isRemovable(a) || (last != 0 && last > cutoff)) continue;
                }
                _rows.push_back(i);
            }
            NSString* key = _sortKey;
            BOOL asc = _sortAscending;
            const auto& apps = _apps;
            std::stable_sort(_rows.begin(), _rows.end(), [&](size_t x, size_t y) {
                const auto &a = apps[x], &b = apps[y];
                if ([key isEqualToString:@"name"]) {
                    NSComparisonResult r = [CUStr(a.name) localizedStandardCompare:CUStr(b.name)];
                    return asc ? r == NSOrderedAscending : r == NSOrderedDescending;
                }
                if ([key isEqualToString:@"lastUsed"]) {
                    // 기록 없음(0)은 가장 오래된 것으로 취급
                    int64_t la = a.lastUsed, lb = b.lastUsed;
                    return asc ? la < lb : la > lb;
                }
                return asc ? a.sizeBytes < b.sizeBytes : a.sizeBytes > b.sizeBytes;
            });
            break;
        }
        case AppsModeUpdates:
            for (size_t i = 0; i < _updates.size(); ++i)
                if (![self isIgnored:i mode:AppsModeUpdates]) _rows.push_back(i);
            break;
        case AppsModeLeftovers: {
            for (size_t i = 0; i < _leftovers.size(); ++i)
                if (![self isIgnored:i mode:AppsModeLeftovers]) _rows.push_back(i);
            NSString* key = _sortKey;
            BOOL asc = _sortAscending;
            const auto& items = _leftovers;
            std::stable_sort(_rows.begin(), _rows.end(), [&](size_t x, size_t y) {
                const auto &a = items[x], &b = items[y];
                if ([key isEqualToString:@"name"]) return asc ? a.name < b.name : a.name > b.name;
                if ([key isEqualToString:@"category"]) return asc ? a.category < b.category : a.category > b.category;
                if ([key isEqualToString:@"confidence"])
                    return asc ? a.confidence < b.confidence : a.confidence > b.confidence;
                return asc ? a.sizeBytes < b.sizeBytes : a.sizeBytes > b.sizeBytes;
            });
            break;
        }
    }
}

- (void)refresh {
    [self rebuildRows];
    [_table reloadData];

    // 세그먼트 제목에 개수 표시
    if (_hasScanned) {
        [_segment setLabel:[NSString stringWithFormat:L(@"앱 %zu"), [self visibleCount:AppsModeApps]] forSegment:0];
        [_segment setLabel:_checkingUpdates ? L(@"업데이트 …")
                                            : [NSString stringWithFormat:L(@"업데이트 %zu"), [self visibleCount:AppsModeUpdates]]
                forSegment:1];
        [_segment setLabel:[NSString stringWithFormat:L(@"찌꺼기 파일 %zu"), [self visibleCount:AppsModeLeftovers]] forSegment:2];
    }

    _filterPopup.hidden = _mode != AppsModeApps;
    _compareLabel.stringValue = (_hasScanned && !_scanning && _comparisons[_mode]) ? _comparisons[_mode] : @"";
    _emptyView.hidden = !_rows.empty();
    if (!_hasScanned) {
        _emptyLabel.stringValue = L(@"스캔 버튼을 눌러 설치된 앱을 확인하세요.");
    } else if (_mode == AppsModeUpdates && _checkingUpdates) {
        _emptyLabel.stringValue = L(@"업데이트를 확인하는 중입니다…");
    } else {
        _emptyLabel.stringValue = _mode == AppsModeApps        ? L(@"조건에 맞는 앱이 없습니다.")
                                  : _mode == AppsModeUpdates ? L(@"모든 앱이 최신 버전입니다. 🎉")
                                                             : L(@"남아 있는 찌꺼기 파일이 없습니다. ✨");
    }
    [self updateFooter];
}

- (std::vector<bool>&)checkedVector {
    switch (_mode) {
        case AppsModeApps: return _appChecked;
        case AppsModeUpdates: return _updateChecked;
        default: return _leftoverChecked;
    }
}

- (void)updateFooter {
    auto& checked = [self checkedVector];
    size_t count = 0;
    uint64_t bytes = 0;
    for (size_t i = 0; i < checked.size(); ++i) {
        if (!checked[i]) continue;
        ++count;
        if (_mode == AppsModeApps) bytes += _apps[i].sizeBytes;
        if (_mode == AppsModeLeftovers) bytes += _leftovers[i].sizeBytes;
    }
    switch (_mode) {
        case AppsModeApps:
            _actionButton.title = L(@"선택한 앱 제거");
            _summary.stringValue = count ? [NSString stringWithFormat:L(@"%zu개 선택 · %@ (관련 파일 별도)"), count, CUBytes(bytes)]
                                         : L(@"제거할 앱을 선택하세요. 관련 설정·캐시 파일도 함께 정리됩니다.");
            break;
        case AppsModeUpdates:
            _actionButton.title = L(@"선택한 앱 업데이트");
            _summary.stringValue = count ? [NSString stringWithFormat:L(@"%zu개 선택"), count]
                                         : L(@"업데이트할 앱을 선택하세요.");
            break;
        case AppsModeLeftovers:
            _actionButton.title = L(@"휴지통으로 이동");
            _summary.stringValue = count ? [NSString stringWithFormat:L(@"%zu개 선택 · %@ 확보 가능"), count, CUBytes(bytes)]
                                         : L(@"정리할 항목을 선택하세요.");
            break;
    }
    _actionButton.enabled = count > 0 && !_scanning;
    _ignoreButton.hidden = !_hasScanned;
    _ignoreButton.enabled = count > 0 && !_scanning;
    _selectAllButton.enabled = !_rows.empty();
    BOOL busy = _scanning || _checkingUpdates;
    _scanButton.title = busy ? L(@"중지") : (_hasScanned ? L(@"다시 스캔") : L(@"스캔"));
    _scanButton.image = CUSymbol(busy ? @"stop.fill" : @"magnifyingglass", 12);
}

// ------------------------------------------------------------------ NSTableView

- (NSInteger)numberOfRowsInTableView:(NSTableView*)tableView {
    return (NSInteger)_rows.size();
}

- (NSTableCellView*)textCell:(NSTableView*)tv text:(NSString*)text color:(NSColor*)color {
    NSTableCellView* cell = [tv makeViewWithIdentifier:@"TextCell" owner:self];
    if (!cell) {
        cell = [NSTableCellView new];
        cell.identifier = @"TextCell";
        NSTextField* f = CULabel(@"", 12.5, NSFontWeightRegular, nil);
        [cell addSubview:f];
        cell.textField = f;
        [NSLayoutConstraint activateConstraints:@[
            [f.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:2],
            [f.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-2],
            [f.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
        ]];
    }
    cell.textField.stringValue = text ?: @"";
    cell.textField.textColor = color ?: NSColor.labelColor;
    return cell;
}

- (NSView*)checkCell:(NSTableView*)tv row:(NSInteger)row checked:(BOOL)checked enabled:(BOOL)enabled {
    NSTableCellView* cell = [tv makeViewWithIdentifier:@"CheckCell" owner:self];
    NSButton* box;
    if (!cell) {
        cell = [NSTableCellView new];
        cell.identifier = @"CheckCell";
        box = [NSButton checkboxWithTitle:@"" target:self action:@selector(checkToggled:)];
        box.translatesAutoresizingMaskIntoConstraints = NO;
        box.identifier = @"box";
        [cell addSubview:box];
        [NSLayoutConstraint activateConstraints:@[
            [box.centerXAnchor constraintEqualToAnchor:cell.centerXAnchor],
            [box.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
        ]];
    } else {
        for (NSView* v in cell.subviews)
            if ([v.identifier isEqualToString:@"box"]) box = (NSButton*)v;
    }
    box.tag = row;
    box.state = checked ? NSControlStateValueOn : NSControlStateValueOff;
    box.enabled = enabled;
    return cell;
}

- (CUTwoLineCell*)twoLineCell:(NSTableView*)tv {
    CUTwoLineCell* cell = [tv makeViewWithIdentifier:@"TwoLine" owner:self];
    if (!cell) {
        cell = [CUTwoLineCell new];
        cell.identifier = @"TwoLine";
    }
    return cell;
}

- (NSImage*)iconForPath:(NSString*)path {
    if (!path.length) return CUSymbol(@"shippingbox", 22);
    NSImage* img = [_icons objectForKey:path];
    if (!img) {
        img = [NSWorkspace.sharedWorkspace iconForFile:path];
        [_icons setObject:img forKey:path];
    }
    return img;
}

- (NSView*)tableView:(NSTableView*)tv viewForTableColumn:(NSTableColumn*)column row:(NSInteger)row {
    NSString* ident = column.identifier;
    const size_t idx = _rows[(size_t)row];

    if ([ident isEqualToString:@"check"]) {
        BOOL enabled = _mode != AppsModeApps || isRemovable(_apps[idx]);
        return [self checkCell:tv row:row checked:[self checkedVector][idx] enabled:enabled];
    }

    if (_mode == AppsModeApps) {
        const auto& a = _apps[idx];
        if ([ident isEqualToString:@"name"]) {
            CUTwoLineCell* cell = [self twoLineCell:tv];
            cell.textField.stringValue = CUStr(a.name);
            cell.imageView.image = [self iconForPath:CUStr(a.path)];
            NSString* version = a.version.empty() ? @"" : [NSString stringWithFormat:@"v%@ · ", CUStr(a.version)];
            cell.detailField.stringValue = [version stringByAppendingString:CUStr(a.bundleId.empty() ? a.path : a.bundleId)];
            return cell;
        }
        if ([ident isEqualToString:@"lastUsed"]) {
            int64_t days = a.lastUsed ? (static_cast<int64_t>(std::time(nullptr)) - a.lastUsed) / 86400 : -1;
            NSColor* color = (days < 0 || days >= 90) ? NSColor.systemOrangeColor : nil;
            return [self textCell:tv text:CURelativeDate(a.lastUsed) color:color];
        }
        if ([ident isEqualToString:@"size"]) return [self textCell:tv text:CUBytes(a.sizeBytes) color:nil];
        if ([ident isEqualToString:@"status"]) {
            for (const auto& u : _updates)
                if (u.appPath == a.path)
                    return [self textCell:tv
                                     text:[NSString stringWithFormat:L(@"↑ %@ 업데이트"), CUStr(u.latestVersion)]
                                    color:NSColor.systemBlueColor];
            NSString* s = !isRemovable(a) ? L(@"시스템 앱") : a.fromAppStore ? @"App Store" : @"";
            return [self textCell:tv text:s color:NSColor.secondaryLabelColor];
        }
    } else if (_mode == AppsModeUpdates) {
        const auto& u = _updates[idx];
        if ([ident isEqualToString:@"name"]) {
            CUTwoLineCell* cell = [self twoLineCell:tv];
            cell.textField.stringValue = CUStr(u.appName);
            cell.imageView.image = u.appPath.empty() ? CUSymbol(@"shippingbox", 22) : [self iconForPath:CUStr(u.appPath)];
            cell.detailField.stringValue = u.caskToken.empty() ? CUStr(u.appPath)
                                                               : [NSString stringWithFormat:@"brew cask: %@", CUStr(u.caskToken)];
            return cell;
        }
        if ([ident isEqualToString:@"current"]) return [self textCell:tv text:CUStr(u.currentVersion) color:NSColor.secondaryLabelColor];
        if ([ident isEqualToString:@"latest"]) return [self textCell:tv text:CUStr(u.latestVersion) color:NSColor.systemBlueColor];
        if ([ident isEqualToString:@"source"]) return [self textCell:tv text:CULStr(broomservice::sourceName(u.source)) color:nil];
    } else {
        const auto& l = _leftovers[idx];
        if ([ident isEqualToString:@"name"]) {
            CUTwoLineCell* cell = [self twoLineCell:tv];
            cell.textField.stringValue = CUStr(l.name);
            cell.imageView.image = [self iconForPath:CUStr(l.path)];
            NSString* home = NSHomeDirectory();
            NSString* p = CUStr(l.path);
            if ([p hasPrefix:home]) p = [@"~" stringByAppendingString:[p substringFromIndex:home.length]];
            cell.detailField.stringValue = p;
            return cell;
        }
        if ([ident isEqualToString:@"category"]) return [self textCell:tv text:CULStr(l.category) color:nil];
        if ([ident isEqualToString:@"size"]) return [self textCell:tv text:CUBytes(l.sizeBytes) color:nil];
        if ([ident isEqualToString:@"confidence"]) {
            BOOL high = l.confidence == broomservice::Leftover::Confidence::High;
            return [self textCell:tv
                             text:high ? L(@"삭제된 앱") : L(@"같은 개발사 앱 있음")
                            color:high ? NSColor.systemGreenColor : NSColor.systemOrangeColor];
        }
    }
    return nil;
}

- (void)tableView:(NSTableView*)tableView sortDescriptorsDidChange:(NSArray<NSSortDescriptor*>*)oldDescriptors {
    NSSortDescriptor* sd = tableView.sortDescriptors.firstObject;
    if (!sd) return;
    _sortKey = sd.key;
    _sortAscending = sd.ascending;
    [self refresh];
}

// ------------------------------------------------------------------ 동작

- (void)modeChanged:(id)sender {
    _mode = (AppsMode)_segment.selectedSegment;
    _sortKey = @"size";
    _sortAscending = NO;
    _table.sortDescriptors = @[];
    [self rebuildColumns];
    [self refresh];
}

- (void)filterChanged:(id)sender {
    static const int days[] = {0, 30, 90, 180, 365};
    _unusedDays = days[MAX(0, _filterPopup.indexOfSelectedItem)];
    if (_unusedDays > 0) {
        _sortKey = @"lastUsed";
        _sortAscending = YES;
    }
    [self refresh];
}

- (void)checkToggled:(NSButton*)sender {
    NSInteger row = sender.tag;
    if (row < 0 || (size_t)row >= _rows.size()) return;
    [self checkedVector][_rows[(size_t)row]] = sender.state == NSControlStateValueOn;
    [self updateFooter];
}

- (void)toggleSelectAll:(id)sender {
    auto& checked = [self checkedVector];
    bool allOn = true;
    for (size_t idx : _rows) allOn = allOn && checked[idx];
    for (size_t idx : _rows) {
        bool enabled = _mode != AppsModeApps || isRemovable(_apps[idx]);
        checked[idx] = !allOn && enabled;
    }
    [_table reloadData];
    [self updateFooter];
}

- (NSArray<NSString*>*)pathsForRows:(NSIndexSet*)rows {
    NSMutableArray* paths = [NSMutableArray array];
    [rows enumerateIndexesUsingBlock:^(NSUInteger row, BOOL* stop) {
      if (row >= self->_rows.size()) return;
      size_t idx = self->_rows[row];
      std::string p = self->_mode == AppsModeApps      ? self->_apps[idx].path
                      : self->_mode == AppsModeUpdates ? self->_updates[idx].appPath
                                                        : self->_leftovers[idx].path;
      if (!p.empty()) [paths addObject:CUStr(p)];
    }];
    return paths;
}

- (void)revealClicked:(id)sender {
    if (_table.clickedRow >= 0) CURevealInFinder([self pathsForRows:[NSIndexSet indexSetWithIndex:(NSUInteger)_table.clickedRow]]);
}

- (void)revealSelected:(id)sender {
    CURevealInFinder([self pathsForRows:_table.selectedRowIndexes]);
}

- (void)menuNeedsUpdate:(NSMenu*)menu {
    [menu removeAllItems];
    if (_table.clickedRow < 0) return;
    [menu addItemWithTitle:L(@"Finder에서 보기") action:@selector(revealClicked:) keyEquivalent:@""].target = self;
    if (!_scanning) {
        [menu addItem:NSMenuItem.separatorItem];
        [menu addItemWithTitle:L(@"무시하기") action:@selector(ignoreClicked:) keyEquivalent:@""].target = self;
    }
}

- (void)setBusy:(BOOL)busy status:(NSString*)status {
    if (busy)
        [_spinner startAnimation:nil];
    else if (!_scanning && !_checkingUpdates)
        [_spinner stopAnimation:nil];
    _status.stringValue = status ?: @"";
}

// ------------------------------------------------------------------ 스캔

- (void)scanOrStop:(id)sender {
    if (_scanning || _checkingUpdates)
        [self stopScan];
    else
        CURequestPermissions(self.view.window, @[ @(CUPermissionAppData) ], ^(BOOL proceed) {
                             if (proceed) [self startScan:sender];
                           });
}

- (BOOL)isScanning {
    return _scanning;
}

- (void)startScanFromMenu {
    if (_scanning) return;
    CURequestPermissions(self.view.window, @[ @(CUPermissionAppData) ], ^(BOOL proceed) {
      if (proceed) [self startScan:nil];
    });
}

- (void)stopScan {
    if (_cancel) *_cancel = true;
    _cancel.reset();
    BOOL wasScanning = _scanning;
    _scanning = NO;
    _checkingUpdates = NO;
    [self setBusy:NO status:wasScanning ? L(@"스캔을 중지했습니다.") : L(@"업데이트 확인을 중지했습니다.")];
    [self refresh];
}

- (void)startScan:(id)sender {
    if (_scanning) return;
    if (_cancel) *_cancel = true;  // 진행 중인 업데이트 확인이 있으면 멈춘다
    auto cancel = std::make_shared<std::atomic<bool>>(false);
    _cancel = cancel;
    _checkingUpdates = NO;
    _scanning = YES;
    [self setBusy:YES status:L(@"앱을 찾는 중…")];
    [self updateFooter];

    std::vector<std::string> running;
    for (NSRunningApplication* app in NSWorkspace.sharedWorkspace.runningApplications)
        if (app.bundleIdentifier) running.push_back(CUStd(app.bundleIdentifier));

    __weak AppsViewController* weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
      auto result = std::make_shared<ScanResult>();
      result->apps = broomservice::scanApplications(broomservice::userAppRoots(), true, [weakSelf, cancel](size_t done, size_t total) {
          dispatch_async(dispatch_get_main_queue(), ^{
            AppsViewController* s = weakSelf;
            if (s && !cancel->load()) s->_status.stringValue = [NSString stringWithFormat:L(@"앱 분석 중… %zu / %zu"), done, total];
          });
      }, cancel.get());
      if (cancel->load()) return;
      std::sort(result->apps.begin(), result->apps.end(),
                [](const auto& a, const auto& b) { return a.sizeBytes > b.sizeBytes; });

      dispatch_async(dispatch_get_main_queue(), ^{
        AppsViewController* s = weakSelf;
        if (s && !cancel->load()) s->_status.stringValue = L(@"찌꺼기 파일을 찾는 중…");
      });
      broomservice::InstalledIndex index;
      for (const auto& a : result->apps) index.add(a);
      for (const auto& a : broomservice::scanApplications(broomservice::systemAppRoots(), false, {}, cancel.get())) index.add(a);
      if (cancel->load()) return;
      for (const auto& id : broomservice::spotlightBundleIds()) index.add(id);
      for (const auto& id : running) index.add(id);
      result->leftovers = broomservice::scanLeftovers(index, cancel.get());

      dispatch_async(dispatch_get_main_queue(), ^{
        AppsViewController* s = weakSelf;
        if (!s || cancel->load()) return;
        s->_apps = result->apps;
        s->_leftovers = result->leftovers;
        s->_appChecked.assign(s->_apps.size(), false);
        s->_leftoverChecked.assign(s->_leftovers.size(), false);
        s->_updates.clear();
        s->_updateChecked.clear();
        s->_scanning = NO;
        s->_hasScanned = YES;
        // 지난 스캔과 비교하고 이번 합계를 저장한다 (업데이트는 확인이 끝난 뒤)
        uint64_t appBytes = 0, leftBytes = 0;
        for (const auto& a : s->_apps) appBytes += a.sizeBytes;
        for (const auto& l : s->_leftovers) leftBytes += l.sizeBytes;
        s->_comparisons[AppsModeApps] = CUCompareTotals(@"앱 정리 › 앱", s->_apps.size(), appBytes);
        s->_comparisons[AppsModeLeftovers] = CUCompareTotals(@"앱 정리 › 찌꺼기 파일", s->_leftovers.size(), leftBytes);
        s->_comparisons[AppsModeUpdates] = nil;
        [s refresh];
        if (!s->_rows.empty()) [s->_table scrollRowToVisible:0];
        [s startUpdateCheck:cancel];
      });
    });
}

- (void)startUpdateCheck:(std::shared_ptr<std::atomic<bool>>)cancel {
    _checkingUpdates = YES;
    [self setBusy:YES status:L(@"업데이트 확인 중…")];
    [self refresh];
    auto apps = std::make_shared<std::vector<broomservice::AppInfo>>(_apps);
    __weak AppsViewController* weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
      auto report = std::make_shared<broomservice::UpdateReport>(broomservice::checkForUpdates(*apps, cancel.get()));
      dispatch_async(dispatch_get_main_queue(), ^{
        AppsViewController* s = weakSelf;
        if (!s || cancel->load()) return;
        s->_cancel.reset();
        s->_updates = report->updates;
        s->_updateChecked.assign(s->_updates.size(), false);
        s->_checkingUpdates = NO;
        s->_comparisons[AppsModeUpdates] = CUCompareTotals(@"앱 정리 › 업데이트", s->_updates.size(), 0);
        uint64_t leftoverBytes = 0;
        for (const auto& l : s->_leftovers) leftoverBytes += l.sizeBytes;
        [s setBusy:NO
            status:[NSString stringWithFormat:L(@"앱 %zu개 · 업데이트 %zu개 · 찌꺼기 %@"), s->_apps.size(),
                                              s->_updates.size(), CUBytes(leftoverBytes)]];
        [s refresh];
      });
    });
}

// ------------------------------------------------------------------ 실행

- (void)performAction:(id)sender {
    switch (_mode) {
        case AppsModeApps: [self uninstallSelected]; break;
        case AppsModeUpdates: [self updateSelected]; break;
        case AppsModeLeftovers: [self trashSelectedLeftovers]; break;
    }
}

- (void)uninstallSelected {
    std::vector<broomservice::AppInfo> selected;
    NSMutableArray<NSString*>* running = [NSMutableArray array];
    for (size_t i = 0; i < _apps.size(); ++i) {
        if (!_appChecked[i]) continue;
        const auto& a = _apps[i];
        if (!a.bundleId.empty() &&
            [NSRunningApplication runningApplicationsWithBundleIdentifier:CUStr(a.bundleId)].count > 0) {
            [running addObject:CUStr(a.name)];
            continue;
        }
        selected.push_back(a);
    }
    if (running.count) {
        CUInfo(self.view.window, L(@"실행 중인 앱은 제거할 수 없습니다"),
               [NSString stringWithFormat:L(@"먼저 다음 앱을 종료하세요:\n%@"), [running componentsJoinedByString:@", "]]);
        return;
    }
    if (selected.empty()) return;

    [self setBusy:YES status:L(@"관련 파일을 찾는 중…")];
    auto apps = std::make_shared<std::vector<broomservice::AppInfo>>(std::move(selected));
    __weak AppsViewController* weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
      auto related = std::make_shared<std::vector<broomservice::Leftover>>();
      for (const auto& a : *apps) {
          auto files = broomservice::findRelatedFiles(a);
          related->insert(related->end(), files.begin(), files.end());
      }
      dispatch_async(dispatch_get_main_queue(), ^{
        AppsViewController* s = weakSelf;
        if (s) [s confirmUninstall:*apps related:*related];
      });
    });
}

- (void)confirmUninstall:(const std::vector<broomservice::AppInfo>&)apps related:(const std::vector<broomservice::Leftover>&)related {
    [self setBusy:NO status:@""];
    uint64_t total = 0;
    NSMutableString* details = [NSMutableString string];
    NSMutableArray<NSURL*>* urls = [NSMutableArray array];
    NSMutableDictionary<NSString*, NSNumber*>* sizes = [NSMutableDictionary dictionary];
    for (const auto& a : apps) {
        total += a.sizeBytes;
        sizes[CUStr(a.path)] = @(a.sizeBytes);
        [details appendFormat:@"%@  %@\n", CUBytes(a.sizeBytes), CUStr(a.path)];
        [urls addObject:[NSURL fileURLWithPath:CUStr(a.path)]];
    }
    for (const auto& r : related) {
        total += r.sizeBytes;
        sizes[CUStr(r.path)] = @(r.sizeBytes);
        [details appendFormat:@"%@  %@\n", CUBytes(r.sizeBytes), CUStr(r.path)];
        [urls addObject:[NSURL fileURLWithPath:CUStr(r.path)]];
    }
    NSString* message = [NSString stringWithFormat:L(@"앱 %zu개와 관련 파일 %zu개(총 %@)를 휴지통으로 옮깁니다.\n"
                                                    @"휴지통을 비우기 전까지는 \"정리 기록\"에서 되돌릴 수 있습니다."),
                                                   apps.size(), related.size(), CUBytes(total)];
    if (!CUConfirm(self.view.window, L(@"선택한 앱을 제거할까요?"), message, L(@"휴지통으로 이동"), details)) return;
    [self recycle:urls sizes:sizes];
}

- (void)trashSelectedLeftovers {
    NSMutableArray<NSURL*>* urls = [NSMutableArray array];
    NSMutableDictionary<NSString*, NSNumber*>* sizes = [NSMutableDictionary dictionary];
    NSMutableString* details = [NSMutableString string];
    uint64_t total = 0;
    for (size_t i = 0; i < _leftovers.size(); ++i) {
        if (!_leftoverChecked[i]) continue;
        const auto& l = _leftovers[i];
        total += l.sizeBytes;
        sizes[CUStr(l.path)] = @(l.sizeBytes);
        [urls addObject:[NSURL fileURLWithPath:CUStr(l.path)]];
        [details appendFormat:@"%@  %@\n", CUBytes(l.sizeBytes), CUStr(l.path)];
    }
    NSString* message = [NSString stringWithFormat:L(@"%lu개 항목(%@)을 휴지통으로 옮깁니다."), (unsigned long)urls.count,
                                                   CUBytes(total)];
    if (!CUConfirm(self.view.window, L(@"찌꺼기 파일을 정리할까요?"), message, L(@"휴지통으로 이동"), details)) return;
    [self recycle:urls sizes:sizes];
}

- (void)recycle:(NSArray<NSURL*>*)urls sizes:(NSDictionary<NSString*, NSNumber*>*)sizes {
    [self setBusy:YES status:L(@"휴지통으로 옮기는 중…")];
    __weak AppsViewController* weakSelf = self;
    CURecycle(urls, @"앱 정리", sizes, ^(NSArray<NSURL*>* trashed, NSError* error) {
      AppsViewController* s = weakSelf;
      if (!s) return;
      std::unordered_set<std::string> gone;
      for (NSURL* u in trashed) gone.insert(CUStd(u.path));
      [s removeItemsWithPaths:gone];
      [s setBusy:NO
          status:[NSString stringWithFormat:L(@"%lu개 항목을 휴지통으로 옮겼습니다."), (unsigned long)trashed.count]];
      if (error && trashed.count < urls.count) {
          CUInfo(s.view.window, L(@"일부 항목을 옮기지 못했습니다"),
                 [NSString stringWithFormat:L(@"%@\n\n권한이 필요한 항목은 Finder에서 직접 삭제하세요. "
                                            @"(앱 메뉴 › 권한 확인…에서 BroomService이 쓰는 권한을 볼 수 있습니다.)"),
                                            error.localizedDescription]);
      }
    });
}

- (void)removeItemsWithPaths:(const std::unordered_set<std::string>&)gone {
    auto prune = [&](auto& items, std::vector<bool>& checked, auto pathOf) {
        std::vector<std::remove_reference_t<decltype(items[0])>> keptItems;
        std::vector<bool> keptChecked;
        for (size_t i = 0; i < items.size(); ++i) {
            if (gone.count(pathOf(items[i]))) continue;
            keptItems.push_back(items[i]);
            keptChecked.push_back(checked[i]);
        }
        items = std::move(keptItems);
        checked = std::move(keptChecked);
    };
    prune(_apps, _appChecked, [](const broomservice::AppInfo& a) { return a.path; });
    prune(_leftovers, _leftoverChecked, [](const broomservice::Leftover& l) { return l.path; });
    prune(_updates, _updateChecked, [](const broomservice::UpdateInfo& u) { return u.appPath; });
    [self refresh];
}

- (void)updateSelected {
    NSMutableArray<NSString*>* casks = [NSMutableArray array];
    NSMutableArray<NSString*>* opened = [NSMutableArray array];
    for (size_t i = 0; i < _updates.size(); ++i) {
        if (!_updateChecked[i]) continue;
        const auto& u = _updates[i];
        switch (u.source) {
            case broomservice::UpdateInfo::Source::Homebrew:
                [casks addObject:CUStr(u.caskToken)];
                break;
            case broomservice::UpdateInfo::Source::AppStore: {
                NSString* link = [CUStr(u.link) stringByReplacingOccurrencesOfString:@"https://"
                                                                          withString:@"macappstore://"];
                if (NSURL* url = [NSURL URLWithString:link]) [NSWorkspace.sharedWorkspace openURL:url];
                [opened addObject:CUStr(u.appName)];
                break;
            }
            case broomservice::UpdateInfo::Source::Sparkle: {
                // Sparkle 앱은 실행하면 스스로 업데이트를 확인한다.
                NSURL* url = [NSURL fileURLWithPath:CUStr(u.appPath)];
                [NSWorkspace.sharedWorkspace openApplicationAtURL:url
                                                    configuration:[NSWorkspaceOpenConfiguration configuration]
                                                completionHandler:nil];
                [opened addObject:CUStr(u.appName)];
                break;
            }
        }
    }

    if (casks.count) {
        std::string brew = broomservice::findBrew();
        NSString* script = [NSString
            stringWithFormat:L(@"#!/bin/zsh\necho 'BroomService: Homebrew 앱 업데이트'\n'%@' upgrade --cask %@\necho\necho "
                             @"'완료되었습니다. 이 창은 닫아도 됩니다.'\n"),
                             CUStr(brew), [casks componentsJoinedByString:@" "]];
        NSString* path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"broomservice-brew-upgrade.command"];
        [script writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
        [NSFileManager.defaultManager setAttributes:@{NSFilePosixPermissions : @0755} ofItemAtPath:path error:nil];
        [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:path]];
    }

    NSMutableArray<NSString*>* parts = [NSMutableArray array];
    if (casks.count) [parts addObject:[NSString stringWithFormat:L(@"Homebrew %lu개는 터미널에서 업데이트 중"), (unsigned long)casks.count]];
    if (opened.count) [parts addObject:[NSString stringWithFormat:L(@"%lu개 앱/스토어 페이지를 열었습니다"), (unsigned long)opened.count]];
    [self setBusy:NO status:[parts componentsJoinedByString:@" · "]];
    if (opened.count) {
        CUInfo(self.view.window, L(@"업데이트를 시작했습니다"),
               L(@"App Store 앱은 열린 스토어 페이지에서 '업데이트'를 누르세요.\n"
               @"그 밖의 앱은 실행된 앱의 메뉴에서 '업데이트 확인…'을 선택하세요.\n"
               @"업데이트 후 다시 스캔하면 목록이 갱신됩니다."));
    }
}

@end
