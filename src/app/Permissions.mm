#import "Permissions.h"

#import <CoreServices/CoreServices.h>

#include <dirent.h>
#include <errno.h>
#include <sys/stat.h>

#include <array>
#include <string>
#include <vector>

#include "Util.hpp"

#import "UIHelpers.h"

namespace {

NSString* const kSystemEventsId = @"com.apple.systemevents";

struct PermissionInfo {
    NSString* key;
    NSString* name;
    NSString* symbol;
    NSString* question;  // 묻는 창 제목
    NSString* reason;    // 왜 필요한지 (창 본문, 권한 확인 창 설명)
};

const PermissionInfo kInfo[CUPermissionCount] = {
    {@"desktop", @"데스크탑 폴더", @"menubar.dock.rectangle", @"데스크탑 폴더를 스캔할까요?",
     @"데스크탑 폴더 안의 파일을 확인합니다."},
    {@"documents", @"문서 폴더", @"doc.fill", @"문서 폴더를 스캔할까요?", @"문서 폴더 안의 파일을 확인합니다."},
    {@"downloads", @"다운로드 폴더", @"arrow.down.circle.fill", @"다운로드 폴더를 스캔할까요?",
     @"다운로드 폴더 안의 파일을 확인합니다."},
    {@"icloud", @"iCloud Drive", @"icloud.fill", @"iCloud Drive를 스캔할까요?",
     @"iCloud Drive 폴더의 크기를 계산합니다. 클라우드에만 있는 파일은 내려받지 않습니다."},
    {@"appdata", @"다른 앱의 데이터", @"square.stack.3d.up.fill", @"다른 앱의 데이터를 스캔할까요?",
     @"다른 앱이 ~/Library/Containers에 저장한 데이터의 크기를 계산합니다. 삭제된 앱의 찌꺼기 크기를 볼 때 필요합니다."},
    {@"automation", @"System Events 제어", @"gearshape.2.fill", @"System Events 제어를 허용할까요?",
     @"성능 › 로그인 항목을 읽고 제거할 때 System Events를 사용합니다."},
};

NSString* defaultsKey(CUPermission p) { return [@"permission." stringByAppendingString:kInfo[p].key]; }

NSMutableSet<NSNumber*>* sessionSkipped() {  // macOS에서 꺼져 있어 이번 실행에서만 건너뛰기로 한 것
    static NSMutableSet* set = [NSMutableSet set];
    return set;
}

// ------------------------------------------------------------------ macOS 쪽 확인

// 폴더를 실제로 열어 본다. macOS가 아직 묻지 않았다면 이때 허용 창이 뜬다. (사용자가 "허용"을 고른 뒤에만 부른다)
BOOL folderAccessible(NSString* path) {
    struct stat st;
    if (lstat(path.fileSystemRepresentation, &st) != 0) return YES;  // 폴더가 없으면 막힐 것도 없다
    DIR* d = opendir(path.fileSystemRepresentation);
    if (!d) return errno != EPERM && errno != EACCES;
    readdir(d);
    closedir(d);
    return YES;
}

BOOL appDataAccessible(void) {
    NSString* containers = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Containers"];
    NSString* mine = NSBundle.mainBundle.bundleIdentifier ?: @"";
    int tried = 0;
    for (NSString* name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:containers error:nil]) {
        if ([name isEqualToString:mine] || [name hasPrefix:@"."]) continue;
        NSString* data = [[containers stringByAppendingPathComponent:name] stringByAppendingPathComponent:@"Data"];
        DIR* d = opendir(data.fileSystemRepresentation);
        if (d) {
            closedir(d);
            return YES;
        }
        if (errno == EPERM || errno == EACCES) return NO;
        if (++tried >= 5) break;
    }
    return YES;
}

BOOL ensureSystemEventsRunning(void) {
    if ([NSRunningApplication runningApplicationsWithBundleIdentifier:kSystemEventsId].count) return YES;
    NSTask* task = [NSTask new];  // 화면에 나타나지 않는 백그라운드 앱이다. 띄우기만 하고 명령은 보내지 않는다.
    task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/open"];
    task.arguments = @[ @"-g", @"-j", @"-b", kSystemEventsId ];
    if (![task launchAndReturnError:nil]) return NO;
    [task waitUntilExit];
    for (int i = 0; i < 30; ++i) {
        if ([NSRunningApplication runningApplicationsWithBundleIdentifier:kSystemEventsId].count) return YES;
        [NSThread sleepForTimeInterval:0.1];
    }
    return NO;
}

OSStatus automationPermission(BOOL askUser) {
    if (!ensureSystemEventsRunning()) return procNotFound;
    NSAppleEventDescriptor* target = [NSAppleEventDescriptor descriptorWithBundleIdentifier:kSystemEventsId];
    return AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, askUser);
}

// 허용을 고른 권한이 macOS에서도 쓸 수 있는지. 메인 스레드에서 부르지 않는다 (허용 창이 뜨면 답할 때까지 기다린다).
BOOL accessible(CUPermission p) {
    if (p == CUPermissionAutomation) return automationPermission(YES) == noErr;
    if (p == CUPermissionAppData) return appDataAccessible();
    for (NSString* path in CUPermissionPaths(p))
        if (!folderAccessible(path)) return NO;
    return YES;
}

void applyExclusions(void) {
    std::vector<std::string> paths;
    for (NSInteger p = 0; p < CUPermissionCount; ++p) {
        if (CUPermissionGetChoice((CUPermission)p) != CUPermissionExclude && ![sessionSkipped() containsObject:@(p)]) continue;
        for (NSString* path in CUPermissionPaths((CUPermission)p)) paths.emplace_back(path.fileSystemRepresentation);
    }
    broomservice::setExcludedPaths(std::move(paths));
}

NSModalResponse runAlert(NSString* title, NSString* message, NSString* symbol, NSArray<NSString*>* buttons) {
    NSAlert* alert = [NSAlert new];
    alert.alertStyle = NSAlertStyleInformational;
    alert.messageText = title;
    alert.informativeText = message;
    alert.icon = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil];
    for (NSString* b in buttons) [alert addButtonWithTitle:b];
    return [alert runModal];
}

NSString* settingsPath(CUPermission p) {
    return p == CUPermissionAutomation ? L(@"시스템 설정 › 개인정보 보호 및 보안 › 자동화에서 BroomService 아래의 \"System Events\"")
                                       : [NSString stringWithFormat:L(@"시스템 설정 › 개인정보 보호 및 보안 › 파일 및 폴더에서 BroomService 아래의 \"%@\""), L(kInfo[p].name)];
}

}  // namespace

NSString* CUPermissionName(CUPermission permission) { return L(kInfo[permission].name); }

CUPermissionChoice CUPermissionGetChoice(CUPermission permission) {
    return (CUPermissionChoice)[NSUserDefaults.standardUserDefaults integerForKey:defaultsKey(permission)];
}

void CUPermissionSetChoice(CUPermission permission, CUPermissionChoice choice) {
    [NSUserDefaults.standardUserDefaults setInteger:choice forKey:defaultsKey(permission)];
    [sessionSkipped() removeObject:@(permission)];
    applyExclusions();
}

NSArray<NSString*>* CUPermissionPaths(CUPermission permission) {
    NSString* home = NSHomeDirectory();
    switch (permission) {
        case CUPermissionDesktop: return @[ [home stringByAppendingPathComponent:@"Desktop"] ];
        case CUPermissionDocuments: return @[ [home stringByAppendingPathComponent:@"Documents"] ];
        case CUPermissionDownloads: return @[ [home stringByAppendingPathComponent:@"Downloads"] ];
        case CUPermissionICloudDrive: return @[ [home stringByAppendingPathComponent:@"Library/Mobile Documents"] ];
        case CUPermissionAppData:
            return @[ [home stringByAppendingPathComponent:@"Library/Containers"],
                      [home stringByAppendingPathComponent:@"Library/Group Containers"] ];
        default: return @[];
    }
}

void CUOpenPermissionSettings(CUPermission permission) {
    NSString* url = permission == CUPermissionAutomation
                        ? @"x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"
                        : @"x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders";
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:url]];
}

BOOL CUAutomationUsable(void) {
    return CUPermissionGetChoice(CUPermissionAutomation) == CUPermissionAllow && automationPermission(NO) == noErr;
}

// ------------------------------------------------------------------ 스캔 전에 하나씩 묻기

static void askNext(NSArray<NSNumber*>* list, NSUInteger index, void (^completion)(BOOL));

static void checkAllowed(NSArray<NSNumber*>* list, NSUInteger index, void (^completion)(BOOL)) {
    CUPermission p = (CUPermission)list[index].integerValue;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
      BOOL ok = accessible(p);
      dispatch_async(dispatch_get_main_queue(), ^{
        if (ok) {
            askNext(list, index + 1, completion);
            return;
        }
        NSModalResponse r = runAlert(
            [NSString stringWithFormat:L(@"%@ 권한이 macOS에서 꺼져 있습니다"), L(kInfo[p].name)],
            [NSString stringWithFormat:L(@"BroomService에서는 허용으로 정했지만 macOS가 접근을 막고 있습니다.\n\n%@ 항목을 켜면 다음 스캔부터 적용됩니다."),
                                       settingsPath(p)],
            kInfo[p].symbol, @[ L(@"시스템 설정 열기"), L(@"이번에는 빼고 계속"), L(@"취소") ]);
        if (r == NSAlertFirstButtonReturn) {
            CUOpenPermissionSettings(p);
            completion(NO);
        } else if (r == NSAlertSecondButtonReturn) {
            [sessionSkipped() addObject:@(p)];
            askNext(list, index + 1, completion);
        } else {
            completion(NO);
        }
      });
    });
}

static void askNext(NSArray<NSNumber*>* list, NSUInteger index, void (^completion)(BOOL)) {
    if (index >= list.count) {
        applyExclusions();
        completion(YES);
        return;
    }
    CUPermission p = (CUPermission)list[index].integerValue;
    if ([sessionSkipped() containsObject:@(p)]) {
        askNext(list, index + 1, completion);
        return;
    }
    switch (CUPermissionGetChoice(p)) {
        case CUPermissionExclude:
            askNext(list, index + 1, completion);
            return;
        case CUPermissionAllow:
            checkAllowed(list, index, completion);
            return;
        case CUPermissionUndecided: break;
    }
    NSString* exclude = p == CUPermissionAutomation ? L(@"사용하지 않으면 로그인 항목 목록만 빠집니다.") : L(@"제외하면 이 위치는 스캔하지 않습니다.");
    NSModalResponse r = runAlert(
        L(kInfo[p].question),
        [NSString stringWithFormat:L(@"%@\n\n허용하면 macOS가 확인 창을 한 번 띄울 수 있습니다. %@\n앱 메뉴 › 권한 확인…에서 언제든 바꿀 수 있습니다."),
                                   L(kInfo[p].reason), exclude],
        kInfo[p].symbol, @[ L(@"허용"), p == CUPermissionAutomation ? L(@"사용 안 함") : L(@"제외"), L(@"취소") ]);
    if (r == NSAlertFirstButtonReturn) {
        CUPermissionSetChoice(p, CUPermissionAllow);
        checkAllowed(list, index, completion);
    } else if (r == NSAlertSecondButtonReturn) {
        CUPermissionSetChoice(p, CUPermissionExclude);
        askNext(list, index + 1, completion);
    } else {
        completion(NO);
    }
}

void CURequestPermissions(NSWindow* window, NSArray<NSNumber*>* permissions, void (^completion)(BOOL proceed)) {
    askNext(permissions, 0, completion);
}

// ------------------------------------------------------------------ 권한 확인 창

@implementation PermissionsWindowController {
    NSMutableArray<NSTextField*>* _statusLabels;
    NSMutableArray<NSSegmentedControl*>* _choices;
    NSMutableArray<NSButton*>* _settingsButtons;
    NSInteger _generation;
}

+ (instancetype)shared {
    static PermissionsWindowController* shared;
    if (!shared) shared = [PermissionsWindowController new];
    return shared;
}

- (instancetype)init {
    NSWindow* w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 620, 470)
                                              styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                backing:NSBackingStoreBuffered
                                                  defer:NO];
    w.title = L(@"권한 확인");
    w.releasedWhenClosed = NO;
    if ((self = [super initWithWindow:w])) {
        [self build];
        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(refresh)
                                                   name:NSApplicationDidBecomeActiveNotification
                                                 object:nil];
    }
    return self;
}

- (void)build {
    _statusLabels = [NSMutableArray array];
    _choices = [NSMutableArray array];
    _settingsButtons = [NSMutableArray array];
    NSMutableArray<NSView*>* views = [NSMutableArray array];

    NSTextField* intro = CULabel(L(@"권한마다 허용할지, 스캔에서 제외할지 직접 정하세요. 정하지 않은 권한은 스캔할 때 하나씩 묻습니다. "
                                 @"사진 보관함은 언제나 스캔하지 않습니다."),
                                 12, NSFontWeightRegular, NSColor.secondaryLabelColor);
    intro.maximumNumberOfLines = 3;
    intro.lineBreakMode = NSLineBreakByWordWrapping;
    [intro.widthAnchor constraintEqualToConstant:572].active = YES;
    [views addObject:intro];

    for (NSInteger i = 0; i < CUPermissionCount; ++i) {
        CUPermission p = (CUPermission)i;
        NSImageView* icon = [NSImageView imageViewWithImage:CUSymbol(kInfo[p].symbol, 18)];
        icon.translatesAutoresizingMaskIntoConstraints = NO;
        [icon.widthAnchor constraintEqualToConstant:26].active = YES;
        NSTextField* name = CULabel(L(kInfo[p].name), 13, NSFontWeightSemibold, nil);
        NSTextField* status = CULabel(@"", 11, NSFontWeightMedium, NSColor.secondaryLabelColor);
        NSTextField* desc = CULabel(L(kInfo[p].reason), 11, NSFontWeightRegular, NSColor.secondaryLabelColor);
        desc.maximumNumberOfLines = 2;
        desc.lineBreakMode = NSLineBreakByWordWrapping;
        [desc.widthAnchor constraintEqualToConstant:300].active = YES;

        NSButton* settings = CUButton(L(@"설정 열기"), self, @selector(openSettings:));
        settings.controlSize = NSControlSizeSmall;
        settings.font = [NSFont systemFontOfSize:11];
        settings.tag = p;
        NSSegmentedControl* choice =
            [NSSegmentedControl segmentedControlWithLabels:@[ L(@"허용"), p == CUPermissionAutomation ? L(@"사용 안 함") : L(@"제외") ]
                                              trackingMode:NSSegmentSwitchTrackingSelectOne
                                                    target:self
                                                    action:@selector(choiceChanged:)];
        choice.tag = p;
        [choice setWidth:64 forSegment:0];
        [choice setWidth:72 forSegment:1];

        NSStackView* text = CUVStack(@[ CUHStack(@[ name, status ], 8), desc ], 3);
        NSStackView* line = CUHStack(@[ icon, text, CUSpacer(), settings, choice ], 10);
        [views addObject:line];
        [_statusLabels addObject:status];
        [_choices addObject:choice];
        [_settingsButtons addObject:settings];
    }

    NSStackView* stack = CUVStack(views, 16);
    stack.alignment = NSLayoutAttributeLeading;
    NSView* content = self.window.contentView;
    [content addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:content.topAnchor constant:20],
        [stack.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:24],
        [stack.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-24],
        [stack.bottomAnchor constraintLessThanOrEqualToAnchor:content.bottomAnchor constant:-22],
    ]];
    for (NSView* v in views)
        if (v != intro) [v.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
}

- (void)showWindow:(id)sender {
    if (!self.window.visible) [self.window center];
    [super showWindow:sender];
    [self refresh];
}

- (void)refresh {
    if (!self.window.visible) return;
    NSInteger generation = ++_generation;
    std::array<BOOL, CUPermissionCount> allowed{};
    for (NSInteger i = 0; i < CUPermissionCount; ++i) {
        CUPermissionChoice c = CUPermissionGetChoice((CUPermission)i);
        allowed[i] = c == CUPermissionAllow;
        _choices[i].selectedSegment = c == CUPermissionAllow ? 0 : c == CUPermissionExclude ? 1 : -1;
        _settingsButtons[i].hidden = YES;
        _statusLabels[i].textColor = NSColor.secondaryLabelColor;
        _statusLabels[i].stringValue = c == CUPermissionAllow     ? L(@"확인 중…")
                                       : c == CUPermissionExclude ? (i == CUPermissionAutomation ? L(@"사용 안 함") : L(@"스캔에서 제외"))
                                                                  : L(@"아직 정하지 않음");
    }
    __weak PermissionsWindowController* weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
      for (NSInteger i = 0; i < CUPermissionCount; ++i) {
          if (!allowed[i]) continue;
          BOOL ok = accessible((CUPermission)i);  // 허용으로 정한 것만 확인한다
          dispatch_async(dispatch_get_main_queue(), ^{
            PermissionsWindowController* s = weakSelf;
            if (!s || s->_generation != generation) return;
            s->_statusLabels[i].stringValue = ok ? L(@"허용됨") : L(@"macOS에서 꺼짐");
            s->_statusLabels[i].textColor = ok ? NSColor.systemGreenColor : NSColor.systemOrangeColor;
            s->_settingsButtons[i].hidden = ok;
          });
      }
    });
}

- (void)choiceChanged:(NSSegmentedControl*)sender {
    CUPermissionSetChoice((CUPermission)sender.tag, sender.selectedSegment == 0 ? CUPermissionAllow : CUPermissionExclude);
    [self refresh];
}

- (void)openSettings:(NSButton*)sender {
    CUOpenPermissionSettings((CUPermission)sender.tag);
}

@end
