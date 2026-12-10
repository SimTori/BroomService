#import "ReviewPanel.h"

#import <QuickLookThumbnailing/QuickLookThumbnailing.h>

#import "IgnoreList.h"
#import "UIHelpers.h"

@implementation ReviewItem
@end

@implementation ReviewCategory
- (NSArray<ReviewItem*>*)checkedItems {
    NSMutableArray* out = [NSMutableArray array];
    for (ReviewItem* i in self.items)
        if (i.checkable && i.checked) [out addObject:i];
    return out;
}
@end

// 아이콘 + 두 줄 텍스트
@interface ReviewNameCell : NSTableCellView
@property (nonatomic, strong) NSTextField* detailField;
@end

@implementation ReviewNameCell
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        NSImageView* icon = [NSImageView new];
        icon.translatesAutoresizingMaskIntoConstraints = NO;
        icon.imageScaling = NSImageScaleProportionallyUpOrDown;
        NSTextField* title = CULabel(@"", 13, NSFontWeightMedium, nil);
        title.lineBreakMode = NSLineBreakByTruncatingMiddle;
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

@interface ReviewPanel () <NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate>
@end

@implementation ReviewPanel {
    NSString* _idleText;
    NSTextField* _hint;
    NSString* _defaultHint;
    NSButton* _scanButton;
    NSSegmentedControl* _segment;
    NSPopUpButton* _filter;
    NSProgressIndicator* _spinner;
    NSTextField* _statusLabel;
    NSTextField* _compareLabel;
    NSTableView* _table;
    NSView* _emptyView;
    NSTextField* _emptyLabel;
    NSTextField* _summary;
    NSButton* _selectAll;
    NSButton* _reveal;
    NSButton* _ignore;
    NSButton* _secondary;
    NSButton* _primary;
    NSCache<NSString*, NSImage*>* _thumbs;
    NSMutableSet<NSString*>* _pendingThumbs;
    BOOL _busy;
    NSString* _title;
    // 무시한 항목을 뺀 현재 탭의 목록 (탭·목록·무시 목록이 바뀌면 다시 만든다)
    NSArray<ReviewItem*>* _visibleCache;
    __weak ReviewCategory* _cacheCategory;
    __weak NSArray* _cacheSource;
    NSUInteger _cacheGeneration;
    NSUInteger _ignoreGeneration;
}

- (instancetype)initWithTitle:(NSString*)title hint:(NSString*)hint idleText:(NSString*)idleText {
    if ((self = [super initWithFrame:NSZeroRect])) {
        _idleText = [idleText copy];
        _title = [title copy];
        _ignoreGeneration = 1;
        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(ignoreListChanged:)
                                                   name:CUIgnoreListDidChangeNotification
                                                 object:nil];
        _defaultHint = [hint copy];
        _thumbs = [NSCache new];
        _thumbs.countLimit = 2000;
        _pendingThumbs = [NSMutableSet set];
        [self buildWithTitle:title];
        [self reloadData];
    }
    return self;
}

- (void)buildWithTitle:(NSString*)titleText {
    NSTextField* title = CULabel(titleText, 24, NSFontWeightBold, nil);
    _hint = CULabel(_defaultHint, 12, NSFontWeightRegular, NSColor.secondaryLabelColor);
    _hint.lineBreakMode = NSLineBreakByTruncatingTail;
    [_hint setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                    forOrientation:NSLayoutConstraintOrientationHorizontal];

    _scanButton = CUPrimaryButton(L(@"스캔"), self, @selector(scanOrStop:));
    _scanButton.image = CUSymbol(@"magnifyingglass", 12);
    _scanButton.imagePosition = NSImageLeading;
    _scanButton.controlSize = NSControlSizeLarge;

    _segment = [NSSegmentedControl segmentedControlWithLabels:@[ @"" ]
                                                 trackingMode:NSSegmentSwitchTrackingSelectOne
                                                       target:self
                                                       action:@selector(segmentChanged:)];
    _segment.translatesAutoresizingMaskIntoConstraints = NO;

    _filter = [NSPopUpButton new];
    _filter.translatesAutoresizingMaskIntoConstraints = NO;
    _filter.target = self;
    _filter.action = @selector(filterChanged:);

    _spinner = [NSProgressIndicator new];
    _spinner.style = NSProgressIndicatorStyleSpinning;
    _spinner.controlSize = NSControlSizeSmall;
    _spinner.displayedWhenStopped = NO;
    _spinner.translatesAutoresizingMaskIntoConstraints = NO;
    _statusLabel = CULabel(@"", 12, NSFontWeightRegular, NSColor.secondaryLabelColor);
    _statusLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_statusLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                           forOrientation:NSLayoutConstraintOrientationHorizontal];

    NSStackView* header = CUHStack(@[ CUVStack(@[ title, _hint ], 4), CUSpacer(), _scanButton ], 12);
    _compareLabel = CULabel(@"", 12, NSFontWeightRegular, NSColor.secondaryLabelColor);
    _compareLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_compareLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow + 1
                                            forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSStackView* toolbar = CUHStack(@[ _segment, _filter, _compareLabel, CUSpacer(), _spinner, _statusLabel ], 10);

    _table = [NSTableView new];
    _table.style = NSTableViewStyleInset;
    _table.rowHeight = 44;
    _table.allowsMultipleSelection = YES;
    _table.dataSource = self;
    _table.delegate = self;
    _table.target = self;
    _table.doubleAction = @selector(revealClicked:);
    _table.columnAutoresizingStyle = NSTableViewFirstColumnOnlyAutoresizingStyle;
    NSMenu* menu = [NSMenu new];
    menu.delegate = self;
    _table.menu = menu;
    NSTableColumn* check = [[NSTableColumn alloc] initWithIdentifier:@"check"];
    check.title = @"";
    check.width = 28;
    check.minWidth = 28;
    check.maxWidth = 28;
    [_table addTableColumn:check];
    for (NSArray* c in @[ @[ @"name", @360 ], @[ @"c1", @110 ], @[ @"c2", @170 ] ]) {
        NSTableColumn* col = [[NSTableColumn alloc] initWithIdentifier:c[0]];
        col.width = [c[1] doubleValue];
        col.minWidth = 60;
        [_table addTableColumn:col];
    }
    NSScrollView* scroll = [NSScrollView new];
    scroll.documentView = _table;
    scroll.hasVerticalScroller = YES;
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.borderType = NSNoBorder;

    _emptyView = [NSView new];
    _emptyView.translatesAutoresizingMaskIntoConstraints = NO;
    NSImageView* emptyIcon = [NSImageView imageViewWithImage:CUSymbol(@"sparkles", 44)];
    emptyIcon.contentTintColor = NSColor.tertiaryLabelColor;
    emptyIcon.translatesAutoresizingMaskIntoConstraints = NO;
    _emptyLabel = CULabel(@"", 14, NSFontWeightMedium, NSColor.secondaryLabelColor);
    _emptyLabel.alignment = NSTextAlignmentCenter;
    NSStackView* emptyStack = CUVStack(@[ emptyIcon, _emptyLabel ], 12);
    emptyStack.alignment = NSLayoutAttributeCenterX;
    [_emptyView addSubview:emptyStack];
    [NSLayoutConstraint activateConstraints:@[
        [emptyStack.centerXAnchor constraintEqualToAnchor:_emptyView.centerXAnchor],
        [emptyStack.centerYAnchor constraintEqualToAnchor:_emptyView.centerYAnchor],
    ]];

    _summary = CULabel(@"", 12, NSFontWeightMedium, nil);
    _selectAll = CUButton(L(@"모두 선택"), self, @selector(toggleAll:));
    _reveal = CUButton(L(@"Finder에서 보기"), self, @selector(revealSelected:));
    _ignore = CUButton(L(@"무시하기"), self, @selector(ignoreChecked:));
    _ignore.toolTip = L(@"고른 항목을 이 목록에서 숨깁니다. 파일은 그대로 두며, 앱 메뉴 › 무시 목록…에서 다시 보이게 할 수 있습니다.");
    _secondary = CUButton(@"", self, @selector(secondaryAction:));
    _primary = CUPrimaryButton(@"", self, @selector(primaryAction:));
    NSStackView* footer = CUHStack(@[ _summary, CUSpacer(), _selectAll, _reveal, _ignore, _secondary, _primary ], 10);

    for (NSView* v in @[ header, toolbar, scroll, _emptyView, footer ]) [self addSubview:v];
    const CGFloat m = 24;
    [NSLayoutConstraint activateConstraints:@[
        [header.topAnchor constraintEqualToAnchor:self.topAnchor constant:8],
        [header.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:m],
        [header.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-m],
        [toolbar.topAnchor constraintEqualToAnchor:header.bottomAnchor constant:18],
        [toolbar.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:m],
        [toolbar.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-m],
        [scroll.topAnchor constraintEqualToAnchor:toolbar.bottomAnchor constant:12],
        [scroll.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:m - 10],
        [scroll.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-(m - 10)],
        [scroll.bottomAnchor constraintEqualToAnchor:footer.topAnchor constant:-12],
        [_emptyView.topAnchor constraintEqualToAnchor:scroll.topAnchor],
        [_emptyView.bottomAnchor constraintEqualToAnchor:scroll.bottomAnchor],
        [_emptyView.leadingAnchor constraintEqualToAnchor:scroll.leadingAnchor],
        [_emptyView.trailingAnchor constraintEqualToAnchor:scroll.trailingAnchor],
        [footer.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:m],
        [footer.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-m],
        [footer.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-16],
    ]];
}

// ------------------------------------------------------------------ 상태

- (ReviewCategory*)current {
    if (_selectedIndex < 0 || _selectedIndex >= (NSInteger)_categories.count) return nil;
    return _categories[(NSUInteger)_selectedIndex];
}

- (void)setCategories:(NSArray<ReviewCategory*>*)categories {
    _categories = categories;
    if (_selectedIndex >= (NSInteger)categories.count) _selectedIndex = 0;
    [self reloadData];
}

- (void)setSelectedIndex:(NSInteger)selectedIndex {
    _selectedIndex = selectedIndex;
    [self reloadData];
    if (_table.numberOfRows) [_table scrollRowToVisible:0];
}

- (void)setScanning:(BOOL)scanning {
    _scanning = scanning;
    _scanButton.title = scanning ? L(@"중지") : (_hasScanned ? L(@"다시 스캔") : L(@"스캔"));
    _scanButton.image = CUSymbol(scanning ? @"stop.fill" : @"magnifyingglass", 12);
    if (scanning)
        [_spinner startAnimation:nil];
    else if (!_busy)
        [_spinner stopAnimation:nil];
    [self reloadData];
}

- (void)setHidesScanButton:(BOOL)hides {
    _hidesScanButton = hides;
    _scanButton.hidden = hides;
}

- (void)setHasScanned:(BOOL)hasScanned {
    _hasScanned = hasScanned;
    if (!_scanning) _scanButton.title = hasScanned ? L(@"다시 스캔") : L(@"스캔");
}

- (void)setStatus:(NSString*)status {
    _status = [status copy];
    _statusLabel.stringValue = status ?: @"";
}

- (void)setBusy:(BOOL)busy message:(NSString*)message {
    _busy = busy;
    if (busy)
        [_spinner startAnimation:nil];
    else if (!_scanning)
        [_spinner stopAnimation:nil];
    if (message) self.status = message;
    [self updateFooter];
}

- (NSString*)placeFor:(ReviewCategory*)c {
    return [NSString stringWithFormat:@"%@ › %@", _ignoreScope ?: _title, c.identifier ?: c.name];
}

- (BOOL)isIgnored:(ReviewItem*)item in:(ReviewCategory*)c {
    return c.ignorable && !item.header && [CUIgnoreList.shared containsPath:item.path place:[self placeFor:c]];
}

// 무시한 항목을 빼고, 남은 항목이 없는 묶음 제목 줄도 뺀다
- (NSArray<ReviewItem*>*)filteredItems:(ReviewCategory*)c {
    if (!c.ignorable) return c.items ?: @[];
    NSMutableArray<ReviewItem*>* out = [NSMutableArray array];
    ReviewItem* pendingHeader = nil;
    for (ReviewItem* i in c.items) {
        if (i.header) {
            pendingHeader = i;
            continue;
        }
        if ([self isIgnored:i in:c]) continue;
        if (pendingHeader) {
            [out addObject:pendingHeader];
            pendingHeader = nil;
        }
        [out addObject:i];
    }
    return out;
}

- (NSArray<ReviewItem*>*)visibleItems {
    if (!(_hasScanned && !_scanning)) return @[];
    ReviewCategory* c = [self current];
    if (_visibleCache && _cacheCategory == c && _cacheSource == c.items && _cacheGeneration == _ignoreGeneration)
        return _visibleCache;
    _visibleCache = [self filteredItems:c];
    _cacheCategory = c;
    _cacheSource = c.items;
    _cacheGeneration = _ignoreGeneration;
    return _visibleCache;
}

- (NSArray<ReviewItem*>*)visibleCheckedItems {
    NSMutableArray* out = [NSMutableArray array];
    for (ReviewItem* i in [self visibleItems])
        if (i.checkable && i.checked) [out addObject:i];
    return out;
}

- (void)ignoreListChanged:(NSNotification*)n {
    ++_ignoreGeneration;
    [self reloadData];
}

- (void)reloadData {
    ReviewCategory* c = [self current];

    // 탭: 이름 + 항목 수
    _segment.segmentCount = (NSInteger)MAX(_categories.count, 1);
    for (NSUInteger i = 0; i < _categories.count; ++i) {
        ReviewCategory* cat = _categories[i];
        NSUInteger n = 0;
        for (ReviewItem* item in cat.items) n += !item.header && ![self isIgnored:item in:cat];
        NSString* label = !(_hasScanned && !_scanning) ? cat.name
                          : cat.loading            ? [NSString stringWithFormat:@"%@ …", cat.name]
                                                   : [NSString stringWithFormat:@"%@ %lu", cat.name, (unsigned long)n];
        [_segment setLabel:label forSegment:(NSInteger)i];
        [_segment setWidth:0 forSegment:(NSInteger)i];
    }
    _segment.hidden = _categories.count == 0;
    if (_categories.count) _segment.selectedSegment = _selectedIndex;

    _hint.stringValue = (_hasScanned && c.info.length) ? c.info : (_defaultHint ?: @"");
    _compareLabel.stringValue = (_hasScanned && !_scanning && c.comparison.length) ? c.comparison : @"";

    [_filter removeAllItems];
    _filter.hidden = c.filterTitles.count == 0 || !_hasScanned;
    if (c.filterTitles.count) {
        [_filter addItemsWithTitles:c.filterTitles];
        [_filter selectItemAtIndex:c.filterIndex];
    }

    NSArray<NSTableColumn*>* cols = _table.tableColumns;
    cols[1].title = c.nameColumnTitle ?: L(@"항목");
    cols[2].title = c.column1Title ?: @"";
    cols[3].title = c.column2Title ?: @"";
    [_table.headerView setNeedsDisplay:YES];

    [_table reloadData];
    _emptyView.hidden = [self visibleItems].count > 0;
    _emptyLabel.stringValue = _scanning ? L(@"스캔하는 중입니다… 오른쪽 위 \"중지\"로 언제든 멈출 수 있습니다.")
                              : !_hasScanned ? (_idleText ?: @"")
                                             : (c.emptyText ?: L(@"항목이 없습니다."));
    [self updateFooter];
}

- (void)updateFooter {
    ReviewCategory* c = [self current];
    NSUInteger count = 0;
    uint64_t bytes = 0;
    BOOL anyCheckable = NO, anyPath = NO;
    for (ReviewItem* i in [self visibleItems]) {
        anyCheckable |= i.checkable;
        anyPath |= i.path.length > 0;
        if (i.checkable && i.checked) {
            ++count;
            bytes += i.bytes;
        }
    }
    _summary.stringValue = !anyCheckable ? @""
                           : bytes      ? [NSString stringWithFormat:L(@"%lu개 선택 · %@"), (unsigned long)count, CUBytes(bytes)]
                                        : [NSString stringWithFormat:L(@"%lu개 선택"), (unsigned long)count];
    BOOL idle = !_busy && !_scanning;
    _selectAll.hidden = !anyCheckable;
    _selectAll.enabled = idle;
    _reveal.hidden = !anyPath;
    _ignore.hidden = !c.ignorable || !_hasScanned || _scanning;
    _ignore.enabled = idle && count > 0;
    BOOL showActions = _hasScanned && !_scanning;
    _primary.title = c.primaryAction ?: @"";
    _primary.hidden = c.primaryAction.length == 0 || !showActions;
    _primary.enabled = idle && count > 0;
    _secondary.title = c.secondaryAction ?: @"";
    _secondary.hidden = c.secondaryAction.length == 0 || !showActions;
    _secondary.enabled = idle && (!c.secondaryNeedsSelection || count > 0);
    _scanButton.enabled = !_busy;
}

// ------------------------------------------------------------------ 표

- (NSInteger)numberOfRowsInTableView:(NSTableView*)tv {
    return (NSInteger)[self visibleItems].count;
}

- (BOOL)tableView:(NSTableView*)tv isGroupRow:(NSInteger)row {
    return [self visibleItems][(NSUInteger)row].header;
}

- (CGFloat)tableView:(NSTableView*)tv heightOfRow:(NSInteger)row {
    return [self visibleItems][(NSUInteger)row].header ? 28 : 44;
}

- (NSTableCellView*)textCell:(NSTableView*)tv identifier:(NSString*)ident {
    NSTableCellView* cell = [tv makeViewWithIdentifier:ident owner:self];
    if (!cell) {
        cell = [NSTableCellView new];
        cell.identifier = ident;
        NSTextField* f = CULabel(@"", 12, NSFontWeightRegular, nil);
        f.lineBreakMode = NSLineBreakByTruncatingTail;
        [cell addSubview:f];
        cell.textField = f;
        [NSLayoutConstraint activateConstraints:@[
            [f.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:4],
            [f.trailingAnchor constraintLessThanOrEqualToAnchor:cell.trailingAnchor constant:-4],
            [f.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
        ]];
    }
    return cell;
}

- (NSView*)tableView:(NSTableView*)tv viewForTableColumn:(NSTableColumn*)column row:(NSInteger)row {
    ReviewItem* item = [self visibleItems][(NSUInteger)row];
    if (item.header) {
        NSTableCellView* cell = [self textCell:tv identifier:@"Header"];
        cell.textField.font = [NSFont systemFontOfSize:12 weight:NSFontWeightSemibold];
        cell.textField.textColor = NSColor.secondaryLabelColor;
        cell.textField.stringValue = item.title ?: @"";
        return cell;
    }
    NSString* ident = column.identifier;
    if ([ident isEqualToString:@"check"]) {
        NSButton* box = [tv makeViewWithIdentifier:@"CheckBox" owner:self];
        if (!box) {
            box = [NSButton checkboxWithTitle:@"" target:self action:@selector(checkToggled:)];
            box.identifier = @"CheckBox";
        }
        box.tag = row;
        box.hidden = !item.checkable;
        box.state = item.checked ? NSControlStateValueOn : NSControlStateValueOff;
        return box;
    }
    if ([ident isEqualToString:@"name"]) {
        ReviewNameCell* cell = [tv makeViewWithIdentifier:@"Name" owner:self];
        if (!cell) {
            cell = [ReviewNameCell new];
            cell.identifier = @"Name";
        }
        cell.textField.stringValue = item.title ?: @"";
        cell.detailField.stringValue = item.subtitle ?: @"";
        cell.imageView.image = [self imageForItem:item];
        return cell;
    }
    NSTableCellView* cell = [self textCell:tv identifier:@"Text"];
    cell.textField.font = [NSFont systemFontOfSize:12];
    if ([ident isEqualToString:@"c1"]) {
        cell.textField.stringValue = item.column1 ?: @"";
        cell.textField.textColor = NSColor.labelColor;
    } else {
        cell.textField.stringValue = item.column2 ?: @"";
        cell.textField.textColor = item.column2Color ?: NSColor.secondaryLabelColor;
    }
    return cell;
}

- (NSImage*)imageForItem:(ReviewItem*)item {
    if (!item.wantsThumbnail || !item.path)
        return item.icon ?: (item.path ? [NSWorkspace.sharedWorkspace iconForFile:item.path] : nil);
    NSImage* cached = [_thumbs objectForKey:item.path];
    if (cached) return cached;
    if (![_pendingThumbs containsObject:item.path]) {
        [_pendingThumbs addObject:item.path];
        NSString* path = item.path;
        CGFloat scale = self.window.backingScaleFactor ?: 2;
        QLThumbnailGenerationRequest* req =
            [[QLThumbnailGenerationRequest alloc] initWithFileAtURL:[NSURL fileURLWithPath:path]
                                                               size:CGSizeMake(60, 60)
                                                              scale:scale
                                                representationTypes:QLThumbnailGenerationRequestRepresentationTypeThumbnail];
        __weak ReviewPanel* weakSelf = self;
        [QLThumbnailGenerator.sharedGenerator
            generateBestRepresentationForRequest:req
                               completionHandler:^(QLThumbnailRepresentation* rep, NSError* error) {
                                 NSImage* img = rep.NSImage;
                                 dispatch_async(dispatch_get_main_queue(), ^{
                                   ReviewPanel* s = weakSelf;
                                   if (!s) return;
                                   [s->_pendingThumbs removeObject:path];
                                   if (!img) return;
                                   [s->_thumbs setObject:img forKey:path];
                                   NSArray<ReviewItem*>* items = [s visibleItems];
                                   NSInteger nameCol = [s->_table columnWithIdentifier:@"name"];
                                   [s->_table enumerateAvailableRowViewsUsingBlock:^(NSTableRowView* rowView, NSInteger r) {
                                     if (r < (NSInteger)items.count && [items[(NSUInteger)r].path isEqualToString:path])
                                         [s->_table reloadDataForRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)r]
                                                              columnIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)nameCol]];
                                   }];
                                 });
                               }];
    }
    return [NSWorkspace.sharedWorkspace iconForFile:item.path];
}

// ------------------------------------------------------------------ 동작

- (void)scanOrStop:(id)sender {
    if (_scanning) {
        _scanButton.enabled = NO;
        self.status = L(@"중지하는 중…");
        if (self.onStop) self.onStop();
    } else if (self.onScan) {
        self.onScan();
    }
}

- (void)segmentChanged:(id)sender {
    self.selectedIndex = _segment.selectedSegment;
}

- (void)checkToggled:(NSButton*)sender {
    NSArray<ReviewItem*>* items = [self visibleItems];
    if (sender.tag < 0 || sender.tag >= (NSInteger)items.count) return;
    ReviewItem* item = items[(NSUInteger)sender.tag];
    item.checked = sender.state == NSControlStateValueOn;
    // 여러 줄을 선택한 상태에서 체크하면 선택된 줄 전체에 적용
    NSIndexSet* sel = _table.selectedRowIndexes;
    if ([sel containsIndex:(NSUInteger)sender.tag] && sel.count > 1) {
        [sel enumerateIndexesUsingBlock:^(NSUInteger r, BOOL* stop) {
          if (items[r].checkable) items[r].checked = item.checked;
        }];
        [_table reloadData];
    }
    [self updateFooter];
}

- (void)toggleAll:(id)sender {
    NSArray<ReviewItem*>* items = [self visibleItems];
    BOOL all = YES;
    for (ReviewItem* i in items)
        if (i.checkable && !i.checked) all = NO;
    for (ReviewItem* i in items)
        if (i.checkable) i.checked = !all;
    [_table reloadData];
    [self updateFooter];
}

- (void)filterChanged:(id)sender {
    ReviewCategory* c = [self current];
    c.filterIndex = _filter.indexOfSelectedItem;
    if (self.onFilterChanged) self.onFilterChanged(c);
    [self reloadData];
}

- (void)primaryAction:(id)sender {
    ReviewCategory* c = [self current];
    if (self.onAction) self.onAction(c, [self visibleCheckedItems], NO);
}

- (void)secondaryAction:(id)sender {
    ReviewCategory* c = [self current];
    if (self.onAction) self.onAction(c, [self visibleCheckedItems], YES);
}

- (void)ignoreItems:(NSArray<ReviewItem*>*)items {
    ReviewCategory* c = [self current];
    if (!c.ignorable) return;
    NSMutableArray* paths = [NSMutableArray array];
    for (ReviewItem* i in items) {
        if (i.header || !i.path) continue;
        i.checked = NO;
        [paths addObject:i.path];
    }
    if (!paths.count) return;
    [CUIgnoreList.shared addPaths:paths place:[self placeFor:c]];
    self.status = [NSString stringWithFormat:L(@"%lu개 항목을 무시합니다. 앱 메뉴 › 무시 목록…에서 다시 보이게 할 수 있습니다."),
                                             (unsigned long)paths.count];
}

- (void)ignoreChecked:(id)sender {
    [self ignoreItems:[self visibleCheckedItems]];
}

- (void)ignoreClicked:(id)sender {
    NSArray<ReviewItem*>* items = [self visibleItems];
    NSInteger row = _table.clickedRow;
    if (row < 0 || row >= (NSInteger)items.count) return;
    // 여러 줄을 선택한 채로 그중 하나를 오른쪽 클릭하면 선택된 줄 전체
    NSIndexSet* sel = _table.selectedRowIndexes;
    NSMutableArray* chosen = [NSMutableArray array];
    if ([sel containsIndex:(NSUInteger)row] && sel.count > 1)
        [sel enumerateIndexesUsingBlock:^(NSUInteger r, BOOL* stop) {
          if (r < items.count) [chosen addObject:items[r]];
        }];
    else
        [chosen addObject:items[(NSUInteger)row]];
    [self ignoreItems:chosen];
}

- (NSArray<NSString*>*)pathsForRows:(NSIndexSet*)rows {
    NSMutableArray* paths = [NSMutableArray array];
    NSArray<ReviewItem*>* items = [self visibleItems];
    [rows enumerateIndexesUsingBlock:^(NSUInteger r, BOOL* stop) {
      if (r < items.count && items[r].path) [paths addObject:items[r].path];
    }];
    return paths;
}

- (void)revealClicked:(id)sender {
    if (_table.clickedRow >= 0) CURevealInFinder([self pathsForRows:[NSIndexSet indexSetWithIndex:(NSUInteger)_table.clickedRow]]);
}

- (void)revealSelected:(id)sender {
    NSMutableArray* paths = [NSMutableArray array];
    for (ReviewItem* i in [self visibleCheckedItems])
        if (i.path) [paths addObject:i.path];
    if (!paths.count) [paths addObjectsFromArray:[self pathsForRows:_table.selectedRowIndexes]];
    if (paths.count) CURevealInFinder(paths);
}

- (void)openClicked:(id)sender {
    for (NSString* p in [self pathsForRows:[NSIndexSet indexSetWithIndex:(NSUInteger)_table.clickedRow]])
        [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:p]];
}

- (void)menuNeedsUpdate:(NSMenu*)menu {
    [menu removeAllItems];
    if (_table.clickedRow < 0 || ![self pathsForRows:[NSIndexSet indexSetWithIndex:(NSUInteger)_table.clickedRow]].count) return;
    [menu addItemWithTitle:L(@"열기") action:@selector(openClicked:) keyEquivalent:@""].target = self;
    [menu addItemWithTitle:L(@"Finder에서 보기") action:@selector(revealClicked:) keyEquivalent:@""].target = self;
    if ([self current].ignorable && !_busy) {
        [menu addItem:NSMenuItem.separatorItem];
        [menu addItemWithTitle:L(@"무시하기") action:@selector(ignoreClicked:) keyEquivalent:@""].target = self;
    }
}

@end
