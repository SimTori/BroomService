#import "AppDelegate.h"

#import "MainWindowController.h"
#import "AppUpdate.h"
#import "CheckupReminder.h"

#import <UserNotifications/UserNotifications.h>
#import "IgnoreList.h"
#import "Permissions.h"
#import "StatusMenu.h"
#import "UIHelpers.h"

@interface AppDelegate () <UNUserNotificationCenterDelegate>
@end

@implementation AppDelegate {
    MainWindowController* _windowController;
    CUStatusMenu* _statusMenu;
}

- (void)applicationWillFinishLaunching:(NSNotification*)notification {
    // 알림을 눌러 앱이 열릴 때도 받을 수 있게 미리 지정한다
    UNUserNotificationCenter.currentNotificationCenter.delegate = self;
}

- (void)applicationDidFinishLaunching:(NSNotification*)notification {
    [self buildMenu];
    _windowController = [MainWindowController new];
    [_windowController showWindow:nil];
    _statusMenu = [[CUStatusMenu alloc] initWithWindowController:_windowController];
    [NSApp activateIgnoringOtherApps:YES];
    CUCheckForUpdateAtLaunch();
    CUReminderRefresh();
}

// 앱이 앞에 있어도 알림을 보여 준다
- (void)userNotificationCenter:(UNUserNotificationCenter*)center
       willPresentNotification:(UNNotification*)notification
         withCompletionHandler:(void (^)(UNNotificationPresentationOptions))completionHandler {
    completionHandler(UNNotificationPresentationOptionBanner | UNNotificationPresentationOptionSound);
}

// 알림을 누르면 창만 연다 (스캔은 사용자가 시작한다)
- (void)userNotificationCenter:(UNUserNotificationCenter*)center
    didReceiveNotificationResponse:(UNNotificationResponse*)response
             withCompletionHandler:(void (^)(void))completionHandler {
    [_windowController showWindow:nil];
    [_windowController.window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    completionHandler();
}

- (void)chooseReminder:(NSMenuItem*)sender {
    CUSetReminder((CUReminderInterval)sender.tag, _windowController.window);
}

// 메뉴 막대 아이콘이 있으면 창을 닫아도 앱은 남는다 (아이콘에서 다시 열 수 있음)
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication*)sender {
    return !_statusMenu.visible;
}

- (BOOL)applicationShouldHandleReopen:(NSApplication*)sender hasVisibleWindows:(BOOL)flag {
    if (!flag) [_windowController showWindow:nil];
    return YES;
}

- (void)toggleStatusItem:(id)sender {
    [_statusMenu setVisible:!_statusMenu.visible];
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

- (void)checkForUpdate:(id)sender {
    CUCheckForUpdateNow();
}

- (void)toggleAutoUpdateCheck:(id)sender {
    CUSetUpdateAutoCheckEnabled(!CUUpdateAutoCheckEnabled());
}

- (void)chooseLanguage:(NSMenuItem*)sender {
    NSString* lang = sender.representedObject;  // nil = 시스템 설정 따르기
    NSString* current = CUAppLanguage();
    if ((lang == nil && current == nil) || [lang isEqualToString:current]) return;
    CUSetAppLanguage(lang);
    NSAlert* alert = [NSAlert new];
    alert.messageText = L(@"언어를 바꾸려면 BroomService를 다시 열어야 합니다");
    alert.informativeText = L(@"지금 다시 열까요? 진행 중인 스캔 결과는 사라집니다.");
    [alert addButtonWithTitle:L(@"다시 열기")];
    [alert addButtonWithTitle:L(@"나중에")];
    if ([alert runModal] != NSAlertFirstButtonReturn) return;
    NSTask* task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:@"/bin/sh"];
    task.arguments = @[ @"-c", @"sleep 1; /usr/bin/open \"$0\"", NSBundle.mainBundle.bundlePath ];
    [task launchAndReturnError:nil];
    [NSApp terminate:nil];
}

- (BOOL)validateMenuItem:(NSMenuItem*)item {
    if (item.action == @selector(chooseLanguage:)) {
        NSString* lang = item.representedObject;
        NSString* current = CUAppLanguage();
        item.state = (lang == nil ? current == nil : [lang isEqualToString:current]) ? NSControlStateValueOn : NSControlStateValueOff;
    }
    if (item.action == @selector(chooseReminder:))
        item.state = item.tag == CUReminderCurrent() ? NSControlStateValueOn : NSControlStateValueOff;
    if (item.action == nil && item.tag == 900) {
        NSDate* next = CUReminderNextDate();
        item.hidden = next == nil;
        if (next) item.title = [NSString stringWithFormat:L(@"다음 알림: %@"), [CUDateFormatter(@"yMMMdEEEjmm") stringFromDate:next]];
        return NO;
    }
    if (item.action == @selector(toggleStatusItem:))
        item.state = _statusMenu.visible ? NSControlStateValueOn : NSControlStateValueOff;
    if (item.action == @selector(toggleAutoUpdateCheck:))
        item.state = CUUpdateAutoCheckEnabled() ? NSControlStateValueOn : NSControlStateValueOff;
    return YES;
}

- (void)buildMenu {
    NSMenu* main = [NSMenu new];

    NSMenuItem* appItem = [NSMenuItem new];
    NSMenu* appMenu = [[NSMenu alloc] initWithTitle:@"BroomService"];
    [appMenu addItemWithTitle:L(@"BroomService에 관하여") action:@selector(orderFrontStandardAboutPanel:) keyEquivalent:@""];
    [appMenu addItemWithTitle:L(@"업데이트 확인…") action:@selector(checkForUpdate:) keyEquivalent:@""].target = self;
    [appMenu addItemWithTitle:L(@"시작할 때 업데이트 확인") action:@selector(toggleAutoUpdateCheck:) keyEquivalent:@""].target = self;
    [appMenu addItem:NSMenuItem.separatorItem];
    NSMenuItem* perms = [appMenu addItemWithTitle:L(@"권한 확인…")
                                         action:@selector(openPermissions:)
                                  keyEquivalent:@""];
    perms.target = self;
    NSMenuItem* ignore = [appMenu addItemWithTitle:L(@"무시 목록…") action:@selector(openIgnoreList:) keyEquivalent:@""];
    ignore.target = self;
    [appMenu addItemWithTitle:L(@"메뉴 막대 아이콘 보기") action:@selector(toggleStatusItem:) keyEquivalent:@""].target = self;
    NSMenuItem* remindItem = [appMenu addItemWithTitle:L(@"정기 점검 알림") action:nil keyEquivalent:@""];
    NSMenu* remindMenu = [[NSMenu alloc] initWithTitle:L(@"정기 점검 알림")];
    for (NSArray* r in @[ @[ L(@"알림 끄기"), @(CUReminderOff) ], @[ L(@"매주 월요일 오전 10시"), @(CUReminderWeekly) ],
                          @[ L(@"매월 1일 오전 10시"), @(CUReminderMonthly) ] ]) {
        NSMenuItem* mi = [remindMenu addItemWithTitle:r[0] action:@selector(chooseReminder:) keyEquivalent:@""];
        mi.target = self;
        mi.tag = [r[1] integerValue];
    }
    [remindMenu addItem:NSMenuItem.separatorItem];
    [remindMenu addItemWithTitle:@"" action:nil keyEquivalent:@""].tag = 900;
    remindItem.submenu = remindMenu;
    NSMenuItem* langItem = [appMenu addItemWithTitle:L(@"언어") action:nil keyEquivalent:@""];
    NSMenu* langMenu = [[NSMenu alloc] initWithTitle:L(@"언어")];
    for (NSArray* l in @[ @[ L(@"시스템 설정 따르기"), NSNull.null ], @[ @"한국어", @"ko" ], @[ @"English", @"en" ] ]) {
        NSMenuItem* mi = [langMenu addItemWithTitle:l[0] action:@selector(chooseLanguage:) keyEquivalent:@""];
        mi.target = self;
        mi.representedObject = l[1] == NSNull.null ? nil : l[1];
    }
    langItem.submenu = langMenu;
    [appMenu addItem:NSMenuItem.separatorItem];
    [appMenu addItemWithTitle:L(@"BroomService 가리기") action:@selector(hide:) keyEquivalent:@"h"];
    [appMenu addItemWithTitle:L(@"BroomService 종료") action:@selector(terminate:) keyEquivalent:@"q"];
    appItem.submenu = appMenu;
    [main addItem:appItem];

    NSMenuItem* editItem = [NSMenuItem new];
    NSMenu* editMenu = [[NSMenu alloc] initWithTitle:L(@"편집")];
    [editMenu addItemWithTitle:L(@"복사") action:@selector(copy:) keyEquivalent:@"c"];
    [editMenu addItemWithTitle:L(@"전체 선택") action:@selector(selectAll:) keyEquivalent:@"a"];
    editItem.submenu = editMenu;
    [main addItem:editItem];

    NSMenuItem* windowItem = [NSMenuItem new];
    NSMenu* windowMenu = [[NSMenu alloc] initWithTitle:L(@"윈도우")];
    [windowMenu addItemWithTitle:L(@"최소화") action:@selector(performMiniaturize:) keyEquivalent:@"m"];
    [windowMenu addItemWithTitle:L(@"닫기") action:@selector(performClose:) keyEquivalent:@"w"];
    windowItem.submenu = windowMenu;
    [main addItem:windowItem];
    NSApp.windowsMenu = windowMenu;

    NSApp.mainMenu = main;
}

@end
