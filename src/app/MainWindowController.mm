#import "MainWindowController.h"

#import "AppsViewController.h"
#import "ClutterViewController.h"
#import "DiskViewController.h"
#import "HistoryViewController.h"
#import "MemoryViewController.h"
#import "PerformanceViewController.h"
#import "UIHelpers.h"

// ---------------------------------------------------------------- 사이드바

@interface SidebarViewController : NSViewController <NSTableViewDataSource, NSTableViewDelegate>
@property (nonatomic, copy) void (^onSelect)(NSInteger index);
- (void)selectIndex:(NSInteger)index;
@end

@implementation SidebarViewController {
    NSTableView* _table;
    NSArray<NSArray<NSString*>*>* _items;
}

- (void)loadView {
    _items = @[
        @[ L(@"앱 정리"), @"square.grid.2x2", L(@"사용하지 않는 앱 · 업데이트 · 찌꺼기") ],
        @[ L(@"정리함"), @"tray.full", L(@"중복 · 비슷한 사진 · 큰 파일 · 다운로드") ],
        @[ L(@"디스크 용량"), @"chart.pie", L(@"폴더별 용량 시각화") ],
        @[ L(@"성능"), @"gauge.with.dots.needle.67percent", L(@"유지보수 · 로그인 · 백그라운드 항목") ],
        @[ L(@"메모리"), @"memorychip", L(@"RAM 사용량 · 최적화") ],
        @[ L(@"정리 기록"), @"clock.arrow.circlepath", L(@"휴지통으로 옮긴 항목 · 되돌리기") ],
    ];

    NSVisualEffectView* root = [NSVisualEffectView new];
    root.material = NSVisualEffectMaterialSidebar;
    root.blendingMode = NSVisualEffectBlendingModeBehindWindow;

    _table = [NSTableView new];
    _table.style = NSTableViewStyleSourceList;
    _table.headerView = nil;
    _table.rowHeight = 44;
    _table.backgroundColor = NSColor.clearColor;
    _table.dataSource = self;
    _table.delegate = self;
    NSTableColumn* col = [[NSTableColumn alloc] initWithIdentifier:@"main"];
    [_table addTableColumn:col];

    NSScrollView* scroll = [NSScrollView new];
    scroll.documentView = _table;
    scroll.drawsBackground = NO;
    scroll.hasVerticalScroller = NO;
    scroll.translatesAutoresizingMaskIntoConstraints = NO;

    NSTextField* brand = CULabel(@"BroomService", 20, NSFontWeightBold, nil);
    NSTextField* tagline = CULabel(L(@"Mac 정리 도구"), 11, NSFontWeightRegular, NSColor.secondaryLabelColor);

    [root addSubview:brand];
    [root addSubview:tagline];
    [root addSubview:scroll];
    [NSLayoutConstraint activateConstraints:@[
        [brand.topAnchor constraintEqualToAnchor:root.safeAreaLayoutGuide.topAnchor constant:10],
        [brand.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:20],
        [tagline.topAnchor constraintEqualToAnchor:brand.bottomAnchor constant:2],
        [tagline.leadingAnchor constraintEqualToAnchor:brand.leadingAnchor],
        [scroll.topAnchor constraintEqualToAnchor:tagline.bottomAnchor constant:16],
        [scroll.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:root.bottomAnchor],
    ]];
    self.view = root;
}

- (void)selectIndex:(NSInteger)index {
    (void)self.view;
    [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)index] byExtendingSelection:NO];
}

- (void)viewDidAppear {
    [super viewDidAppear];
    if (_table.selectedRow < 0) [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
}

- (NSInteger)numberOfRowsInTableView:(NSTableView*)tableView {
    return (NSInteger)_items.count;
}

- (NSView*)tableView:(NSTableView*)tableView viewForTableColumn:(NSTableColumn*)column row:(NSInteger)row {
    NSTableCellView* cell = [tableView makeViewWithIdentifier:@"SidebarCell" owner:self];
    if (!cell) {
        cell = [NSTableCellView new];
        cell.identifier = @"SidebarCell";
        NSImageView* icon = [NSImageView new];
        icon.translatesAutoresizingMaskIntoConstraints = NO;
        icon.contentTintColor = NSColor.controlAccentColor;
        NSTextField* title = CULabel(@"", 13, NSFontWeightMedium, nil);
        NSTextField* detail = CULabel(@"", 10.5, NSFontWeightRegular, NSColor.secondaryLabelColor);
        detail.tag = 7;
        [cell addSubview:icon];
        [cell addSubview:title];
        [cell addSubview:detail];
        cell.imageView = icon;
        cell.textField = title;
        [NSLayoutConstraint activateConstraints:@[
            [icon.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:6],
            [icon.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
            [icon.widthAnchor constraintEqualToConstant:22],
            [title.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:10],
            [title.trailingAnchor constraintLessThanOrEqualToAnchor:cell.trailingAnchor constant:-4],
            [title.bottomAnchor constraintEqualToAnchor:cell.centerYAnchor constant:1],
            [detail.leadingAnchor constraintEqualToAnchor:title.leadingAnchor],
            [detail.trailingAnchor constraintLessThanOrEqualToAnchor:cell.trailingAnchor constant:-4],
            [detail.topAnchor constraintEqualToAnchor:cell.centerYAnchor constant:2],
        ]];
    }
    NSArray<NSString*>* item = _items[(NSUInteger)row];
    cell.textField.stringValue = item[0];
    cell.imageView.image = CUSymbol(item[1], 17);
    ((NSTextField*)[cell viewWithTag:7]).stringValue = item[2];
    return cell;
}

- (void)tableViewSelectionDidChange:(NSNotification*)notification {
    if (_table.selectedRow >= 0 && self.onSelect) self.onSelect(_table.selectedRow);
}

@end

// ---------------------------------------------------------------- 콘텐츠 컨테이너

@interface ContentContainerController : NSViewController
- (void)showChild:(NSViewController*)child;
@end

@implementation ContentContainerController {
    NSViewController* _current;
}

- (void)loadView {
    NSView* v = [NSView new];
    v.wantsLayer = YES;
    self.view = v;
}

- (void)showChild:(NSViewController*)child {
    if (child == _current) return;
    if (_current) {
        [_current.view removeFromSuperview];
        [_current removeFromParentViewController];
    }
    _current = child;
    [self addChildViewController:child];
    NSView* v = child.view;
    v.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:v];
    [NSLayoutConstraint activateConstraints:@[
        [v.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [v.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [v.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [v.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
    ]];
}

@end

// ---------------------------------------------------------------- 메인 윈도우

@implementation MainWindowController {
    NSSplitViewController* _split;
    ContentContainerController* _content;
    NSArray<NSViewController*>* _pages;
    SidebarViewController* _sidebar;
}

- (instancetype)init {
    NSWindow* window = [[NSWindow alloc]
        initWithContentRect:NSMakeRect(0, 0, 1180, 760)
                  styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable |
                            NSWindowStyleMaskResizable | NSWindowStyleMaskFullSizeContentView
                    backing:NSBackingStoreBuffered
                      defer:NO];
    window.title = @"BroomService";
    window.releasedWhenClosed = NO;  // 메뉴 막대 아이콘에서 다시 열 수 있게 닫아도 남겨 둔다
    window.titleVisibility = NSWindowTitleHidden;
    window.titlebarAppearsTransparent = YES;
    window.minSize = NSMakeSize(980, 620);
    window.toolbar = [[NSToolbar alloc] initWithIdentifier:@"main"];
    window.toolbarStyle = NSWindowToolbarStyleUnified;

    if ((self = [super initWithWindow:window])) {
        _pages = @[ [AppsViewController new], [ClutterViewController new], [DiskViewController new],
                    [PerformanceViewController new], [MemoryViewController new],
                    [HistoryViewController new] ];

        SidebarViewController* sidebar = [SidebarViewController new];
        _sidebar = sidebar;
        _content = [ContentContainerController new];

        _split = [NSSplitViewController new];
        NSSplitViewItem* sideItem = [NSSplitViewItem sidebarWithViewController:sidebar];
        sideItem.minimumThickness = 210;
        sideItem.maximumThickness = 260;
        sideItem.canCollapse = NO;
        NSSplitViewItem* contentItem = [NSSplitViewItem splitViewItemWithViewController:_content];
        [_split addSplitViewItem:sideItem];
        [_split addSplitViewItem:contentItem];

        __weak MainWindowController* weakSelf = self;
        sidebar.onSelect = ^(NSInteger index) {
          MainWindowController* s = weakSelf;
          if (s && index >= 0 && index < (NSInteger)s->_pages.count) [s->_content showChild:s->_pages[(NSUInteger)index]];
        };

        window.contentViewController = _split;
        [window setContentSize:NSMakeSize(1180, 760)];
        [_content showChild:_pages[0]];
        [window center];
        window.frameAutosaveName = @"BroomServiceMainWindow";
    }
    return self;
}

- (void)showPage:(CUPage)page {
    if (page < 0 || page >= (NSInteger)_pages.count) return;
    [self showWindow:nil];
    [self.window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    [_sidebar selectIndex:page];
    [_content showChild:_pages[(NSUInteger)page]];
}

- (BOOL)isScanningPage:(CUPage)page {
    if (page < 0 || page >= (NSInteger)_pages.count) return NO;
    id p = _pages[(NSUInteger)page];
    return [p conformsToProtocol:@protocol(CUScanPage)] && [(id<CUScanPage>)p isScanning];
}

- (void)scanPage:(CUPage)page {
    [self showPage:page];
    id p = _pages[(NSUInteger)page];
    if ([p conformsToProtocol:@protocol(CUScanPage)] && ![(id<CUScanPage>)p isScanning]) [(id<CUScanPage>)p startScanFromMenu];
}

@end
