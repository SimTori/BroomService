#import "StatusMenu.h"

#include "MemoryMonitor.hpp"
#import "MainWindowController.h"
#import "UIHelpers.h"

namespace {
NSString* const kVisibleKey = @"statusItem.visible";
NSString* const kDisplayKey = @"statusItem.display";

struct DiskSpace {
    uint64_t total = 0, available = 0;
};

DiskSpace startupDiskSpace() {
    NSURL* root = [NSURL fileURLWithPath:@"/"];
    NSDictionary* v = [root resourceValuesForKeys:@[ NSURLVolumeTotalCapacityKey, NSURLVolumeAvailableCapacityForImportantUsageKey ]
                                            error:nil];
    return {[v[NSURLVolumeTotalCapacityKey] unsignedLongLongValue],
            [v[NSURLVolumeAvailableCapacityForImportantUsageKey] unsignedLongLongValue]};
}
}  // namespace

@interface CUStatusMenu () <NSMenuDelegate>
@end

@implementation CUStatusMenu {
    __weak MainWindowController* _windowController;
    NSStatusItem* _item;
    NSTimer* _timer;
}

- (instancetype)initWithWindowController:(MainWindowController*)windowController {
    if ((self = [super init])) {
        _windowController = windowController;
        [NSUserDefaults.standardUserDefaults registerDefaults:@{kVisibleKey : @YES, kDisplayKey : @(CUStatusDisplayIcon)}];
        if ([NSUserDefaults.standardUserDefaults boolForKey:kVisibleKey]) [self install];
    }
    return self;
}

- (BOOL)visible {
    return _item != nil;
}

- (void)setVisible:(BOOL)visible {
    [NSUserDefaults.standardUserDefaults setBool:visible forKey:kVisibleKey];
    if (visible && !_item)
        [self install];
    else if (!visible && _item)
        [self uninstall];
}

- (CUStatusDisplay)display {
    return (CUStatusDisplay)[NSUserDefaults.standardUserDefaults integerForKey:kDisplayKey];
}

- (void)install {
    _item = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    NSImage* icon = CUSymbol(@"sparkles", 14);
    [icon setTemplate:YES];  // template은 C++ 예약어라 속성 문법을 쓸 수 없다
    _item.button.image = icon;
    _item.button.imagePosition = NSImageLeading;
    _item.button.toolTip = @"BroomService";
    NSMenu* menu = [NSMenu new];
    menu.delegate = self;
    menu.autoenablesItems = NO;
    _item.menu = menu;
    [self updateTitle];
    // 메뉴 막대 숫자는 30초마다 갱신 (아이콘만 보일 때는 갱신할 것이 없다)
    _timer = [NSTimer scheduledTimerWithTimeInterval:30 target:self selector:@selector(updateTitle) userInfo:nil repeats:YES];
    _timer.tolerance = 5;
}

- (void)uninstall {
    [_timer invalidate];
    _timer = nil;
    [NSStatusBar.systemStatusBar removeStatusItem:_item];
    _item = nil;
}

- (void)updateTitle {
    NSString* title = @"";
    switch ([self display]) {
        case CUStatusDisplayDiskFree:
            title = CUBytes(startupDiskSpace().available);
            break;
        case CUStatusDisplayMemoryUsed:
            title = CUMemory(broomservice::readMemoryStats().used());
            break;
        default:
            break;
    }
    _item.button.title = title.length ? [@" " stringByAppendingString:title] : @"";
    _item.button.font = [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular];
}

// ------------------------------------------------------------------ 메뉴

- (NSMenuItem*)addItem:(NSMenu*)menu title:(NSString*)title action:(SEL)action tag:(NSInteger)tag {
    NSMenuItem* mi = [menu addItemWithTitle:title action:action keyEquivalent:@""];
    mi.target = self;
    mi.tag = tag;
    return mi;
}

- (NSMenuItem*)infoItem:(NSString*)title detail:(NSString*)detail symbol:(NSString*)symbol {
    NSMenuItem* mi = [NSMenuItem new];
    NSMutableAttributedString* s = [[NSMutableAttributedString alloc]
        initWithString:title
            attributes:@{NSFontAttributeName : [NSFont menuFontOfSize:0], NSForegroundColorAttributeName : NSColor.labelColor}];
    [s appendAttributedString:[[NSAttributedString alloc]
                                  initWithString:[@"\n" stringByAppendingString:detail]
                                      attributes:@{
                                          NSFontAttributeName : [NSFont menuFontOfSize:11],
                                          NSForegroundColorAttributeName : NSColor.secondaryLabelColor
                                      }]];
    mi.attributedTitle = s;
    mi.image = CUSymbol(symbol, 14);
    mi.enabled = NO;
    return mi;
}

- (void)menuNeedsUpdate:(NSMenu*)menu {
    [menu removeAllItems];
    [self updateTitle];

    DiskSpace disk = startupDiskSpace();
    broomservice::MemoryStats mem = broomservice::readMemoryStats();
    [menu addItem:[self infoItem:[NSString stringWithFormat:L(@"디스크 여유 공간 %@"), CUBytes(disk.available)]
                          detail:[NSString stringWithFormat:L(@"시작 디스크 %@ 중 %@ 사용 중"), CUBytes(disk.total),
                                                            CUBytes(disk.total > disk.available ? disk.total - disk.available : 0)]
                          symbol:@"internaldrive"]];
    [menu addItem:[self infoItem:[NSString stringWithFormat:L(@"메모리 %@ 사용 중"), CUMemory(mem.used())]
                          detail:[NSString stringWithFormat:L(@"전체 %@ · 메모리 압박 %@"), CUMemory(mem.total),
                                                            CULStr(broomservice::pressureName(mem.pressure))]
                          symbol:@"memorychip"]];
    [menu addItem:NSMenuItem.separatorItem];

    NSArray* scans = @[ @[ @(CUPageApps), L(@"앱 정리 스캔") ], @[ @(CUPageClutter), L(@"정리함 스캔") ],
                        @[ @(CUPageDisk), L(@"디스크 용량 스캔") ], @[ @(CUPagePerformance), L(@"성능 스캔") ] ];
    for (NSArray* s in scans) {
        CUPage page = (CUPage)[s[0] integerValue];
        BOOL scanning = [_windowController isScanningPage:page];
        NSString* title = scanning ? [NSString stringWithFormat:L(@"%@ (스캔 중)"), s[1]] : s[1];
        [self addItem:menu title:title action:@selector(scan:) tag:page];
    }
    [menu addItem:NSMenuItem.separatorItem];
    [self addItem:menu title:L(@"메모리 화면 보기") action:@selector(showPage:) tag:CUPageMemory];
    [self addItem:menu title:L(@"정리 기록 보기") action:@selector(showPage:) tag:CUPageHistory];
    [menu addItem:NSMenuItem.separatorItem];

    NSMenuItem* displayItem = [menu addItemWithTitle:L(@"메뉴 막대에 표시") action:nil keyEquivalent:@""];
    NSMenu* displayMenu = [NSMenu new];
    displayMenu.autoenablesItems = NO;
    NSArray* displays = @[ L(@"아이콘만"), L(@"디스크 여유 공간"), L(@"메모리 사용량") ];
    for (NSUInteger i = 0; i < displays.count; ++i) {
        NSMenuItem* mi = [self addItem:displayMenu title:displays[i] action:@selector(chooseDisplay:) tag:(NSInteger)i];
        mi.state = (NSInteger)i == [self display] ? NSControlStateValueOn : NSControlStateValueOff;
    }
    displayItem.submenu = displayMenu;
    [self addItem:menu title:L(@"메뉴 막대 아이콘 숨기기") action:@selector(hide:) tag:0];
    [menu addItem:NSMenuItem.separatorItem];
    [self addItem:menu title:L(@"BroomService 열기") action:@selector(open:) tag:0];
    NSMenuItem* quit = [menu addItemWithTitle:L(@"BroomService 종료") action:@selector(terminate:) keyEquivalent:@""];
    quit.target = NSApp;
}

- (void)scan:(NSMenuItem*)sender {
    [_windowController scanPage:(CUPage)sender.tag];
}

- (void)showPage:(NSMenuItem*)sender {
    [_windowController showPage:(CUPage)sender.tag];
}

- (void)open:(id)sender {
    [_windowController showWindow:nil];
    [_windowController.window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
}

- (void)chooseDisplay:(NSMenuItem*)sender {
    [NSUserDefaults.standardUserDefaults setInteger:sender.tag forKey:kDisplayKey];
    [self updateTitle];
}

- (void)hide:(id)sender {
    [self setVisible:NO];
}

@end
