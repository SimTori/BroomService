#import "PerformanceViewController.h"

#include <atomic>
#include <memory>
#include <vector>

#include "SystemItems.hpp"
#include "Util.hpp"
#import "Permissions.h"
#import "ReviewPanel.h"
#import "UIHelpers.h"

namespace {
enum Category : NSInteger { kMaintenance = 0, kLoginItems = 1, kBackground = 2 };

struct ShellResult {
    int status = -1;
    NSString* output = @"";
};

NSString* appleScriptString(NSString* s) {
    s = [s stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"];
    return [s stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""];
}

// /bin/sh 로 실행하거나, admin 이면 macOS 표준 인증 창을 거쳐 root 로 실행한다. 백그라운드 스레드에서 호출할 것.
ShellResult runShell(NSString* script, BOOL admin) {
    NSTask* task = [NSTask new];
    if (admin) {
        task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/osascript"];
        task.arguments = @[ @"-e", [NSString stringWithFormat:@"do shell script \"%@\" with administrator privileges",
                                                              appleScriptString(script)] ];
    } else {
        task.executableURL = [NSURL fileURLWithPath:@"/bin/sh"];
        task.arguments = @[ @"-c", script ];
    }
    NSPipe* pipe = [NSPipe pipe];
    task.standardOutput = pipe;
    task.standardError = pipe;
    ShellResult r;
    NSError* error = nil;
    if (![task launchAndReturnError:&error]) {
        r.output = error.localizedDescription ?: @"";
        return r;
    }
    NSData* data = [pipe.fileHandleForReading readDataToEndOfFile];
    [task waitUntilExit];
    r.status = task.terminationStatus;
    r.output = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
    return r;
}

NSString* shq(NSString* s) {
    return CUStr(broomservice::shellQuote(CUStd(s)));
}

BOOL appRunning(NSString* bundleId) {
    return [NSRunningApplication runningApplicationsWithBundleIdentifier:bundleId].count > 0;
}
}  // namespace

// 유지보수 작업 하나
@interface MaintenanceTask : NSObject
@property (nonatomic, copy) NSString* key;
@property (nonatomic, copy) NSString* title;
@property (nonatomic, copy) NSString* detail;
@property (nonatomic, copy) NSString* symbol;
@property (nonatomic, strong) NSColor* color;
@property (nonatomic, copy) NSString* script;
@property (nonatomic) BOOL admin;
@property (nonatomic, copy) NSString* note;  // 현재 상태 (사실 정보)
@end

@implementation MaintenanceTask
@end

// System Events 로그인 항목
@interface LoginItem : NSObject
@property (nonatomic, copy) NSString* name;
@property (nonatomic, copy) NSString* path;
@property (nonatomic) BOOL hidden;
@end

@implementation LoginItem
@end

// 성능: 유지보수 작업, 로그인 항목, 백그라운드 항목.
// 무엇을 실행하거나 끌지는 전부 사용자가 고른다. 아무것도 미리 선택하지 않는다.
@implementation PerformanceViewController {
    ReviewPanel* _panel;
    BOOL _scanned;
    std::shared_ptr<std::atomic<bool>> _cancel;  // 진행 중인 스캔의 중지 플래그
    NSTask* _loginTask;
    NSArray<MaintenanceTask*>* _tasks;
    NSArray<LoginItem*>* _loginItems;
    NSString* _loginError;
    BOOL _loginLoading;
    std::vector<broomservice::LaunchItem> _launchItems;
}

- (void)loadView {
    _panel = [[ReviewPanel alloc] initWithTitle:L(@"성능")
                                           hint:L(@"유지보수 작업, 로그인할 때 열리는 앱, 백그라운드에서 도는 항목을 확인하고 관리합니다.")
                                       idleText:L(@"스캔 버튼을 눌러 유지보수 작업과 시작 항목을 확인하세요.")];
    __weak PerformanceViewController* weakSelf = self;
    _panel.onScan = ^{
      PerformanceViewController* s = weakSelf;
      if (!s) return;
      CURequestPermissions(s.view.window, @[ @(CUPermissionAutomation) ], ^(BOOL proceed) {
        if (proceed) [weakSelf startScan];
      });
    };
    _panel.onStop = ^{
      [weakSelf stopScan];
    };
    _panel.onAction = ^(ReviewCategory* c, NSArray<ReviewItem*>* items, BOOL secondary) {
      [weakSelf performAction:c items:items secondary:secondary];
    };
    self.view = _panel;
    [self rebuild];
}

// ------------------------------------------------------------------ 스캔

- (NSArray<MaintenanceTask*>*)buildTasks {
    NSMutableArray<MaintenanceTask*>* tasks = [NSMutableArray array];
    auto add = [&](NSString* key, NSString* title, NSString* detail, NSString* symbol, NSColor* color, NSString* script,
                   BOOL admin) {
        MaintenanceTask* t = [MaintenanceTask new];
        t.key = key;
        t.title = title;
        t.detail = detail;
        t.symbol = symbol;
        t.color = color;
        t.script = script;
        t.admin = admin;
        t.note = admin ? L(@"관리자 암호 필요") : @"";
        [tasks addObject:t];
        return t;
    };

    uint64_t purgeable = broomservice::purgeableBytes();
    int snapshots = broomservice::localSnapshotCount();
    MaintenanceTask* space = add(@"purgeable", L(@"정리 가능한 공간 비우기"),
                                 L(@"로컬 Time Machine 스냅숏 등 시스템이 붙잡고 있는 \"정리 가능한\" 공간을 지금 비웁니다."),
                                 @"internaldrive.fill", NSColor.systemGrayColor,
                                 @"/usr/bin/tmutil thinlocalsnapshots / 999999999999 4", YES);
    NSMutableArray* parts = [NSMutableArray array];
    if (purgeable) [parts addObject:[NSString stringWithFormat:L(@"현재 %@"), CUBytes(purgeable)]];
    if (snapshots > 0) [parts addObject:[NSString stringWithFormat:L(@"스냅숏 %d개"), snapshots]];
    if (parts.count) space.note = [parts componentsJoinedByString:@" · "];

    add(@"dns", L(@"DNS 캐시 비우기"), L(@"웹사이트가 열리지 않거나 예전 주소로 연결될 때 도움이 됩니다."), @"network",
        NSColor.systemBlueColor, @"/usr/bin/dscacheutil -flushcache; /usr/bin/killall -HUP mDNSResponder", YES);

    auto mail = broomservice::mailEnvelopeIndexes();
    if (!mail.empty()) {
        NSMutableArray* cmds = [NSMutableArray array];
        for (const auto& p : mail) [cmds addObject:[NSString stringWithFormat:@"/usr/bin/sqlite3 %@ vacuum", shq(CUStr(p))]];
        uint64_t size = 0;
        for (const auto& p : mail) size += broomservice::allocatedSize(p, nullptr);
        add(@"mail", L(@"Mail 앱 반응성 향상"),
            L(@"Mail 메시지 색인 데이터베이스를 압축·재정리해 검색과 목록 표시를 빠르게 합니다. Mail 앱이 닫혀 있어야 합니다."),
            @"envelope.fill", NSColor.systemCyanColor, [cmds componentsJoinedByString:@" && "], NO)
            .note = [NSString stringWithFormat:L(@"색인 %@"), CUBytes(size)];
    }

    add(@"spotlight", L(@"Spotlight 색인 재구성"),
        L(@"검색 결과가 이상하거나 빠질 때 사용합니다. 재구성하는 동안(수십 분) CPU 사용량이 늘어납니다."), @"magnifyingglass",
        NSColor.systemPurpleColor, @"/usr/bin/mdutil -E /", YES);

    add(@"launchservices", L(@"Launch Services 재구축"),
        L(@"\"다음으로 열기\" 메뉴에 같은 앱이 여러 번 나오거나 파일이 엉뚱한 앱으로 열릴 때 바로잡습니다."),
        @"square.stack.3d.up.fill", NSColor.systemIndigoColor,
        @"/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister "
        @"-kill -r -domain local -domain system -domain user",
        NO);

    add(@"fonts", L(@"글꼴 캐시 정리"), L(@"글꼴이 깨지거나 잘못 표시될 때 사용자 글꼴 캐시를 지웁니다. 로그아웃 후 다시 만들어집니다."),
        @"textformat", NSColor.systemPinkColor, @"/usr/bin/atsutil databases -removeUser", NO);

    MaintenanceTask* purge = add(@"memory", L(@"메모리 캐시 비우기 (purge)"),
                                 L(@"디스크 캐시를 모두 비웁니다. 실행되는 몇 초 동안 시스템이 멈칫하거나 재생 중인 소리가 튈 수 있습니다."),
                                 @"memorychip", NSColor.systemGreenColor, @"/usr/sbin/purge", YES);
    if (broomservice::isAudioPlaying()) {
        purge.note = L(@"지금 오디오 재생 중");
    }
    return tasks;
}

+ (NSTask*)loginItemsTask {
    // 이름 / 경로 / 숨김 을 탭으로 구분해 한 줄씩 받는다
    NSString* script =
        @"set out to \"\"\n"
        @"tell application \"System Events\"\n"
        @"  repeat with li in login items\n"
        @"    set out to out & (name of li) & tab & (path of li) & tab & (hidden of li) & linefeed\n"
        @"  end repeat\n"
        @"end tell\n"
        @"return out";
    NSTask* task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/osascript"];
    task.arguments = @[ @"-e", script ];
    task.standardOutput = [NSPipe pipe];
    task.standardError = [NSPipe pipe];
    return task;
}

+ (NSArray<LoginItem*>*)runLoginItemsTask:(NSTask*)task error:(NSString**)error {
    if (![task launchAndReturnError:nil]) return @[];
    NSData* data = [[task.standardOutput fileHandleForReading] readDataToEndOfFile];
    NSData* errData = [[task.standardError fileHandleForReading] readDataToEndOfFile];
    [task waitUntilExit];
    if (task.terminationStatus != 0) {
        if (error) *error = [[NSString alloc] initWithData:errData encoding:NSUTF8StringEncoding] ?: @"";
        return @[];
    }
    NSMutableArray<LoginItem*>* items = [NSMutableArray array];
    NSString* text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    for (NSString* line in [text componentsSeparatedByString:@"\n"]) {
        NSArray* parts = [line componentsSeparatedByString:@"\t"];
        if (parts.count < 2 || [parts[0] length] == 0) continue;
        LoginItem* li = [LoginItem new];
        li.name = parts[0];
        li.path = parts[1];
        li.hidden = parts.count > 2 && [parts[2] isEqualToString:@"true"];
        [items addObject:li];
    }
    return items;
}

- (BOOL)isScanning {
    return _cancel != nullptr;
}

- (void)startScanFromMenu {
    if (!_cancel && _panel.onScan) _panel.onScan();
}

- (void)startScan {
    if (_cancel) return;
    auto cancel = std::make_shared<std::atomic<bool>>(false);
    _cancel = cancel;
    _panel.scanning = YES;
    _panel.status = L(@"시스템 상태와 시작 항목을 확인하는 중…");
    __weak PerformanceViewController* weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
      auto launch = std::make_shared<std::vector<broomservice::LaunchItem>>(broomservice::scanLaunchItems());
      dispatch_async(dispatch_get_main_queue(), ^{
        PerformanceViewController* s = weakSelf;
        if (!s || cancel->load() || s->_cancel != cancel) return;
        s->_tasks = [s buildTasks];
        s->_launchItems = std::move(*launch);
        s->_cancel.reset();
        s->_scanned = YES;
        s->_panel.hasScanned = YES;
        s->_panel.scanning = NO;
        [s rebuild];
        s->_panel.status = [NSString stringWithFormat:L(@"유지보수 작업 %lu개 · 백그라운드 항목 %zu개"), (unsigned long)s->_tasks.count,
                                                      s->_launchItems.size()];
      });
    });
    [self refreshLoginItems];
}

- (void)stopScan {
    if (_cancel) *_cancel = true;
    _cancel.reset();
    [_loginTask terminate];
    _panel.scanning = NO;
    _panel.status = L(@"스캔을 중지했습니다.");
    [self rebuild];
}

// System Events 는 처음에 사용자 허용 창을 띄우므로 따로 기다린다 (나머지 결과는 먼저 보여 준다)
- (void)refreshLoginItems {
    if (_loginLoading) return;
    _loginLoading = YES;
    NSTask* task = [PerformanceViewController loginItemsTask];
    _loginTask = task;
    __weak PerformanceViewController* weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
      NSString* loginError = nil;
      NSArray<LoginItem*>* login = @[];
      if (CUAutomationUsable())
          login = [PerformanceViewController runLoginItemsTask:task error:&loginError];
      else
          loginError = CUPermissionGetChoice(CUPermissionAutomation) == CUPermissionExclude ? L(@"사용 안 함") : L(@"권한 없음");
      dispatch_async(dispatch_get_main_queue(), ^{
        PerformanceViewController* s = weakSelf;
        if (!s) return;
        s->_loginLoading = NO;
        if (s->_loginTask == task) s->_loginTask = nil;
        if (task.terminationReason == NSTaskTerminationReasonUncaughtSignal) return;  // 중지됨
        s->_loginItems = login;
        s->_loginError = loginError;
        if (s->_scanned) [s rebuild];
      });
    });
}

- (void)askLoginPermission {
    [PermissionsWindowController.shared showWindow:nil];
}

// ------------------------------------------------------------------ 목록

- (void)rebuild {
    NSMutableSet<NSString*>* previouslyChecked = [NSMutableSet set];
    for (ReviewCategory* c in _panel.categories)
        for (ReviewItem* i in c.checkedItems)
            [previouslyChecked addObject:[NSString stringWithFormat:@"%ld:%@", (long)c.tag, i.path ?: i.title]];

    // 유지보수
    ReviewCategory* maint = [ReviewCategory new];
    maint.tag = kMaintenance;
    maint.name = L(@"유지보수 작업");
    maint.nameColumnTitle = L(@"작업");
    maint.column1Title = @"";
    maint.column2Title = L(@"현재 상태");
    maint.info = L(@"실행할 작업을 직접 고르세요. 관리자 권한이 필요한 작업은 한 번의 암호 입력으로 함께 실행됩니다.");
    maint.primaryAction = L(@"선택한 작업 실행");
    NSMutableArray<ReviewItem*>* items = [NSMutableArray array];
    for (MaintenanceTask* t in _tasks) {
        ReviewItem* i = [ReviewItem new];
        i.title = t.title;
        i.subtitle = t.detail;
        i.icon = CUBadgeIcon(t.symbol, t.color, 30);
        i.column2 = t.note;
        i.column2Color = [t.key isEqualToString:@"memory"] && [t.note isEqualToString:L(@"지금 오디오 재생 중")] ? NSColor.systemOrangeColor : nil;
        i.checkable = t.script.length > 0;
        i.payload = t;
        i.checked = [previouslyChecked containsObject:[@"0:" stringByAppendingString:t.title]];
        [items addObject:i];
    }
    maint.items = items;

    // 로그인 항목
    ReviewCategory* login = [ReviewCategory new];
    login.tag = kLoginItems;
    login.name = L(@"로그인 항목");
    login.nameColumnTitle = L(@"앱");
    login.column1Title = @"";
    login.column2Title = @"";
    login.info = _loginLoading ? L(@"로그인 항목을 읽는 중입니다. 처음이라면 \"System Events 제어\" 허용 창에서 허용을 눌러 주세요.")
                 : [_loginError isEqualToString:L(@"사용 안 함")]
                     ? L(@"System Events 제어를 \"사용 안 함\"으로 정해 로그인 항목을 읽지 않았습니다. 아래 \"권한 설정\"에서 바꿀 수 있습니다.")
                 : _loginError
                     ? L(@"System Events 제어 권한이 없어 로그인 항목을 읽지 못했습니다. 아래 \"권한 설정\"에서 확인할 수 있습니다.")
                     : L(@"로그인할 때 자동으로 열리는 앱입니다. 제거해도 앱은 지워지지 않습니다. 앱이 직접 등록한 항목은 시스템 설정에서 관리합니다.");
    login.loading = _loginLoading;
    login.primaryAction = L(@"로그인 항목에서 제거");
    login.secondaryAction = _loginError ? L(@"권한 설정") : L(@"시스템 설정 열기");
    login.emptyText = _loginLoading ? L(@"확인 중…") : _loginError ? L(@"로그인 항목을 읽지 않았습니다.") : L(@"로그인 항목이 없습니다.");
    items = [NSMutableArray array];
    for (LoginItem* li in _loginItems) {
        ReviewItem* i = [ReviewItem new];
        i.title = li.name;
        i.path = li.path;
        i.subtitle = li.path;
        i.icon = [NSWorkspace.sharedWorkspace iconForFile:li.path];
        i.column2 = li.hidden ? L(@"숨김으로 열기") : @"";
        i.checkable = YES;
        i.payload = li;
        i.checked = [previouslyChecked containsObject:[@"1:" stringByAppendingString:li.path]];
        [items addObject:i];
    }
    login.items = items;

    // 백그라운드 항목
    ReviewCategory* bg = [ReviewCategory new];
    bg.tag = kBackground;
    bg.name = L(@"백그라운드 항목");
    bg.nameColumnTitle = L(@"항목");
    bg.column1Title = L(@"종류");
    bg.column2Title = L(@"상태");
    bg.info = L(@"앱이 설치한 에이전트·데몬입니다. 끄면 다음 로그인부터 실행되지 않고, 언제든 다시 켤 수 있습니다. "
              @"체크 상자가 없는 항목은 앱 안에 들어 있어 시스템 설정에서만 바꿀 수 있습니다.");
    bg.primaryAction = L(@"끄기");
    bg.secondaryAction = L(@"다시 켜기");
    bg.secondaryNeedsSelection = YES;
    bg.emptyText = L(@"타사 백그라운드 항목이 없습니다.");
    items = [NSMutableArray array];
    for (size_t idx = 0; idx < _launchItems.size(); ++idx) {
        const auto& li = _launchItems[idx];
        ReviewItem* i = [ReviewItem new];
        i.title = li.displayName.empty() ? CUStr(li.label) : CUStr(li.displayName);
        i.subtitle = CUStr(li.label);
        i.path = CUStr(li.plistPath);
        i.icon = li.appPath.empty() ? CUBadgeIcon(@"gearshape.2.fill", NSColor.systemGrayColor, 30)
                                    : [NSWorkspace.sharedWorkspace iconForFile:CUStr(li.appPath)];
        i.column1 = CULStr(broomservice::scopeName(li.scope));
        if (li.disabled) {
            i.column2 = L(@"꺼짐");
            i.column2Color = NSColor.tertiaryLabelColor;
        } else if (li.running) {
            i.column2 = [NSString stringWithFormat:L(@"실행 중 (PID %d)"), li.pid];
            i.column2Color = NSColor.systemGreenColor;
        } else {
            i.column2 = L(@"켜짐");
        }
        i.checkable = li.scope != broomservice::LaunchItem::Scope::Embedded;
        i.tag = static_cast<NSInteger>(idx);
        i.checked = [previouslyChecked containsObject:[@"2:" stringByAppendingString:i.path]];
        [items addObject:i];
    }
    bg.items = items;

    _panel.categories = @[ maint, login, bg ];
}

// ------------------------------------------------------------------ 실행

- (void)performAction:(ReviewCategory*)c items:(NSArray<ReviewItem*>*)items secondary:(BOOL)secondary {
    switch (c.tag) {
        case kMaintenance: [self runTasks:items]; break;
        case kLoginItems:
            if (secondary && _loginError)
                [self askLoginPermission];
            else if (secondary)
                [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.LoginItems-Settings.extension"]];
            else
                [self removeLoginItems:items];
            break;
        case kBackground: [self toggleLaunchItems:items enable:secondary]; break;
    }
}

- (void)runTasks:(NSArray<ReviewItem*>*)items {
    NSMutableArray<MaintenanceTask*>* tasks = [NSMutableArray array];
    for (ReviewItem* i in items) [tasks addObject:i.payload];
    if (!tasks.count) return;
    BOOL hasMail = NO, hasPurge = NO;
    for (MaintenanceTask* t in tasks) {
        hasMail |= [t.key isEqualToString:@"mail"];
        hasPurge |= [t.key isEqualToString:@"memory"];
    }
    if (hasMail && appRunning(@"com.apple.mail")) {
        CUInfo(self.view.window, L(@"Mail 앱을 먼저 종료하세요"), L(@"Mail이 실행 중이면 색인 데이터베이스를 정리할 수 없습니다."));
        return;
    }
    NSString* audioNote = hasPurge && broomservice::isAudioPlaying()
                              ? L(@"\n\n지금 소리가 재생 중입니다. purge가 실행되는 몇 초 동안 오디오가 끊기거나 \"지직\" 하는 소리가 날 수 있습니다 (스피커에는 해가 없습니다).")
                              : @"";
    NSString* list = [[tasks valueForKey:@"title"] componentsJoinedByString:@"\n"];
    if (!CUConfirm(self.view.window, L(@"선택한 작업을 실행할까요?"),
                   [NSString stringWithFormat:L(@"%lu개 작업을 실행합니다.%@"), (unsigned long)tasks.count, audioNote], L(@"실행"), list))
        return;

    // 관리자 작업은 하나의 스크립트로 묶어 암호를 한 번만 묻는다. 작업별 성공 여부는 표시 줄로 구분한다.
    NSMutableArray* adminParts = [NSMutableArray array];
    NSMutableArray<MaintenanceTask*>* userTasks = [NSMutableArray array];
    for (MaintenanceTask* t in tasks) {
        if (t.admin)
            [adminParts addObject:[NSString stringWithFormat:@"( %@ ) >/dev/null 2>&1 && echo OK:%@ || echo FAIL:%@", t.script, t.key, t.key]];
        else
            [userTasks addObject:t];
    }

    [_panel setBusy:YES message:L(@"작업을 실행하는 중…")];
    __weak PerformanceViewController* weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
      NSMutableArray<NSString*>* ok = [NSMutableArray array];
      NSMutableArray<NSString*>* failed = [NSMutableArray array];
      BOOL cancelled = NO;
      NSDictionary<NSString*, MaintenanceTask*>* byKey = [NSDictionary dictionaryWithObjects:tasks
                                                                                     forKeys:[tasks valueForKey:@"key"]];
      if (adminParts.count) {
          ShellResult r = runShell([adminParts componentsJoinedByString:@"; "], YES);
          if (r.status != 0 && ![r.output containsString:@"OK:"] && ![r.output containsString:@"FAIL:"]) {
              cancelled = YES;  // 인증 취소
          } else {
              for (NSString* line in [r.output componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
                  if ([line hasPrefix:@"OK:"]) [ok addObject:byKey[[line substringFromIndex:3]].title ?: line];
                  if ([line hasPrefix:@"FAIL:"]) [failed addObject:byKey[[line substringFromIndex:5]].title ?: line];
              }
          }
      }
      for (MaintenanceTask* t in userTasks) {
          ShellResult r = runShell(t.script, NO);
          [(r.status == 0 ? ok : failed) addObject:t.title];
      }
      dispatch_async(dispatch_get_main_queue(), ^{
        PerformanceViewController* s = weakSelf;
        if (!s) return;
        if (ok.count) {
            // 실행이 끝난 작업은 체크를 풀고 상태(정리 가능한 공간 등)를 새로 읽는다
            for (ReviewCategory* c in s->_panel.categories)
                if (c.tag == kMaintenance)
                    for (ReviewItem* i in c.items) i.checked = NO;
            s->_tasks = [s buildTasks];
            [s rebuild];
        }
        NSString* msg = ok.count ? [NSString stringWithFormat:L(@"완료: %@"), [ok componentsJoinedByString:@", "]]
                                 : (cancelled ? L(@"관리자 인증이 취소되었습니다.") : L(@"실행된 작업이 없습니다."));
        [s->_panel setBusy:NO message:msg];
        if (failed.count)
            CUInfo(s.view.window, L(@"일부 작업이 실패했습니다"),
                   [NSString stringWithFormat:L(@"%@\n\nMail 정리가 실패했다면 Mail 앱을 닫은 뒤 다시 시도하세요."),
                                              [failed componentsJoinedByString:@"\n"]]);
      });
    });
}

- (void)removeLoginItems:(NSArray<ReviewItem*>*)items {
    NSMutableArray* names = [NSMutableArray array];
    for (ReviewItem* i in items) [names addObject:((LoginItem*)i.payload).name];
    if (!names.count) return;
    if (!CUConfirm(self.view.window, L(@"로그인 항목에서 제거할까요?"),
                   L(@"다음 로그인부터 자동으로 열리지 않습니다. 앱 자체는 지워지지 않습니다."), L(@"제거"),
                   [names componentsJoinedByString:@"\n"]))
        return;
    NSMutableString* script = [NSMutableString stringWithString:@"tell application \"System Events\"\n"];
    for (NSString* n in names) [script appendFormat:@"  delete login item \"%@\"\n", appleScriptString(n)];
    [script appendString:@"end tell"];
    [_panel setBusy:YES message:L(@"제거하는 중…")];
    __weak PerformanceViewController* weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
      NSTask* task = [NSTask new];
      task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/osascript"];
      task.arguments = @[ @"-e", script ];
      [task launchAndReturnError:nil];
      [task waitUntilExit];
      NSArray<LoginItem*>* login = [PerformanceViewController runLoginItemsTask:[PerformanceViewController loginItemsTask] error:nil];
      dispatch_async(dispatch_get_main_queue(), ^{
        PerformanceViewController* s = weakSelf;
        if (!s) return;
        s->_loginItems = login;
        [s rebuild];
        [s->_panel setBusy:NO message:[NSString stringWithFormat:L(@"로그인 항목 %lu개를 제거했습니다."), (unsigned long)names.count]];
      });
    });
}

- (void)toggleLaunchItems:(NSArray<ReviewItem*>*)items enable:(BOOL)enable {
    NSMutableArray* adminCmds = [NSMutableArray array];
    NSMutableArray* userCmds = [NSMutableArray array];
    NSMutableArray* names = [NSMutableArray array];
    for (ReviewItem* i in items) {
        if (i.tag < 0 || i.tag >= (NSInteger)_launchItems.size()) continue;
        const auto& li = _launchItems[(size_t)i.tag];
        bool admin = false;
        std::string cmd = enable ? broomservice::launchctlEnableCommand(li, admin) : broomservice::launchctlDisableCommand(li, admin);
        if (cmd.empty()) continue;
        [(admin ? adminCmds : userCmds) addObject:CUStr(cmd)];
        [names addObject:i.title];
    }
    if (!names.count) return;
    NSString* message = enable ? L(@"선택한 항목을 다시 켭니다. 다음 로그인부터(일부는 바로) 실행됩니다.")
                               : L(@"지금 실행 중이면 종료되고, 다음 로그인부터 실행되지 않습니다. 앱의 자동 업데이트나 동기화 기능이 멈출 수 있으며, 언제든 \"다시 켜기\"로 되돌릴 수 있습니다.");
    if (!CUConfirm(self.view.window, enable ? L(@"선택한 항목을 다시 켤까요?") : L(@"선택한 백그라운드 항목을 끌까요?"), message,
                   enable ? L(@"다시 켜기") : L(@"끄기"), [names componentsJoinedByString:@"\n"]))
        return;

    [_panel setBusy:YES message:enable ? L(@"다시 켜는 중…") : L(@"끄는 중…")];
    __weak PerformanceViewController* weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
      if (userCmds.count) runShell([userCmds componentsJoinedByString:@"; "], NO);
      if (adminCmds.count) runShell([adminCmds componentsJoinedByString:@"; "], YES);
      auto launch = std::make_shared<std::vector<broomservice::LaunchItem>>(broomservice::scanLaunchItems());
      dispatch_async(dispatch_get_main_queue(), ^{
        PerformanceViewController* s = weakSelf;
        if (!s) return;
        s->_launchItems = std::move(*launch);
        // 처리한 항목은 체크를 푼다 (같은 항목을 실수로 두 번 처리하지 않도록)
        for (ReviewCategory* c in s->_panel.categories)
            if (c.tag == kBackground)
                for (ReviewItem* i in c.items) i.checked = NO;
        [s rebuild];
        [s->_panel setBusy:NO message:[NSString stringWithFormat:L(@"%lu개 항목을 %@."), (unsigned long)names.count, enable ? L(@"다시 켰습니다") : L(@"껐습니다")]];
      });
    });
}

@end
