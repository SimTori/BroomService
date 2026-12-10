#import "AppDelegate.h"

#import "MainWindowController.h"
#import "IgnoreList.h"
#import "Permissions.h"

@implementation AppDelegate {
    MainWindowController* _windowController;
}

- (void)applicationDidFinishLaunching:(NSNotification*)notification {
    [self buildMenu];
    _windowController = [MainWindowController new];
    [_windowController showWindow:nil];
    [NSApp activateIgnoringOtherApps:YES];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication*)sender {
    return YES;
}

- (BOOL)applicationSupportsSecureRestorableState:(NSApplication*)app {
    return YES;
}

- (void)openPermissions:(id)sender {
    [PermissionsWindowController.shared showWindow:nil];
}

- (void)openIgnoreList:(id)sender {
    [IgnoreListWindowController.shared showWindow:nil];
}

- (void)buildMenu {
    NSMenu* main = [NSMenu new];

    NSMenuItem* appItem = [NSMenuItem new];
    NSMenu* appMenu = [[NSMenu alloc] initWithTitle:@"BroomService"];
    [appMenu addItemWithTitle:@"BroomService에 관하여" action:@selector(orderFrontStandardAboutPanel:) keyEquivalent:@""];
    [appMenu addItem:NSMenuItem.separatorItem];
    NSMenuItem* perms = [appMenu addItemWithTitle:@"권한 확인…"
                                         action:@selector(openPermissions:)
                                  keyEquivalent:@""];
    perms.target = self;
    NSMenuItem* ignore = [appMenu addItemWithTitle:@"무시 목록…" action:@selector(openIgnoreList:) keyEquivalent:@""];
    ignore.target = self;
    [appMenu addItem:NSMenuItem.separatorItem];
    [appMenu addItemWithTitle:@"BroomService 가리기" action:@selector(hide:) keyEquivalent:@"h"];
    [appMenu addItemWithTitle:@"BroomService 종료" action:@selector(terminate:) keyEquivalent:@"q"];
    appItem.submenu = appMenu;
    [main addItem:appItem];

    NSMenuItem* editItem = [NSMenuItem new];
    NSMenu* editMenu = [[NSMenu alloc] initWithTitle:@"편집"];
    [editMenu addItemWithTitle:@"복사" action:@selector(copy:) keyEquivalent:@"c"];
    [editMenu addItemWithTitle:@"전체 선택" action:@selector(selectAll:) keyEquivalent:@"a"];
    editItem.submenu = editMenu;
    [main addItem:editItem];

    NSMenuItem* windowItem = [NSMenuItem new];
    NSMenu* windowMenu = [[NSMenu alloc] initWithTitle:@"윈도우"];
    [windowMenu addItemWithTitle:@"최소화" action:@selector(performMiniaturize:) keyEquivalent:@"m"];
    [windowMenu addItemWithTitle:@"닫기" action:@selector(performClose:) keyEquivalent:@"w"];
    windowItem.submenu = windowMenu;
    [main addItem:windowItem];
    NSApp.windowsMenu = windowMenu;

    NSApp.mainMenu = main;
}

@end
