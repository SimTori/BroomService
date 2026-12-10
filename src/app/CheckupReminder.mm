#import "CheckupReminder.h"

#import <UserNotifications/UserNotifications.h>

#import "UIHelpers.h"

namespace {
NSString* const kIntervalKey = @"reminder.interval";
NSString* const kRequestId = @"app.broomservice.checkup";

NSDateComponents* triggerComponents(CUReminderInterval interval) {
    NSDateComponents* c = [NSDateComponents new];
    c.hour = 10;
    c.minute = 0;
    if (interval == CUReminderWeekly)
        c.weekday = 2;  // 월요일
    else
        c.day = 1;
    return c;
}

void schedule(CUReminderInterval interval) {
    UNUserNotificationCenter* center = UNUserNotificationCenter.currentNotificationCenter;
    [center removePendingNotificationRequestsWithIdentifiers:@[ kRequestId ]];
    if (interval == CUReminderOff) return;
    UNMutableNotificationContent* content = [UNMutableNotificationContent new];
    content.title = L(@"BroomService 정기 점검");
    content.body = L(@"앱, 정리함, 디스크 용량을 한번 확인해 볼 때입니다. 무엇을 지울지는 스캔 결과를 보고 직접 고릅니다.");
    UNCalendarNotificationTrigger* trigger =
        [UNCalendarNotificationTrigger triggerWithDateMatchingComponents:triggerComponents(interval) repeats:YES];
    [center addNotificationRequest:[UNNotificationRequest requestWithIdentifier:kRequestId content:content trigger:trigger]
             withCompletionHandler:nil];
}

void showDenied(NSWindow* window) {
    NSAlert* alert = [NSAlert new];
    alert.messageText = L(@"알림이 꺼져 있습니다");
    alert.informativeText = L(@"정기 점검 알림을 받으려면 시스템 설정 › 알림 › BroomService에서 알림을 허용하세요.");
    [alert addButtonWithTitle:L(@"시스템 설정 열기")];
    [alert addButtonWithTitle:L(@"닫기")];
    void (^handler)(NSModalResponse) = ^(NSModalResponse r) {
      if (r == NSAlertFirstButtonReturn)
          [NSWorkspace.sharedWorkspace
              openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.Notifications-Settings.extension"]];
    };
    if (window)
        [alert beginSheetModalForWindow:window completionHandler:handler];
    else
        handler([alert runModal]);
}
}  // namespace

CUReminderInterval CUReminderCurrent(void) {
    return (CUReminderInterval)[NSUserDefaults.standardUserDefaults integerForKey:kIntervalKey];
}

void CUSetReminder(CUReminderInterval interval, NSWindow* window) {
    if (interval == CUReminderOff) {
        [NSUserDefaults.standardUserDefaults setInteger:CUReminderOff forKey:kIntervalKey];
        schedule(CUReminderOff);
        return;
    }
    [UNUserNotificationCenter.currentNotificationCenter
        requestAuthorizationWithOptions:UNAuthorizationOptionAlert | UNAuthorizationOptionSound
                      completionHandler:^(BOOL granted, NSError* error) {
                        dispatch_async(dispatch_get_main_queue(), ^{
                          if (!granted) {
                              showDenied(window);
                              return;
                          }
                          [NSUserDefaults.standardUserDefaults setInteger:interval forKey:kIntervalKey];
                          schedule(interval);
                        });
                      }];
}

void CUReminderRefresh(void) {
    CUReminderInterval interval = CUReminderCurrent();
    if (interval == CUReminderOff) return;
    [UNUserNotificationCenter.currentNotificationCenter getNotificationSettingsWithCompletionHandler:^(UNNotificationSettings* s) {
      if (s.authorizationStatus != UNAuthorizationStatusAuthorized) return;
      dispatch_async(dispatch_get_main_queue(), ^{
        schedule(interval);
      });
    }];
}

NSDate* CUReminderNextDate(void) {
    CUReminderInterval interval = CUReminderCurrent();
    if (interval == CUReminderOff) return nil;
    return [NSCalendar.currentCalendar nextDateAfterDate:NSDate.date
                                       matchingComponents:triggerComponents(interval)
                                                  options:NSCalendarMatchNextTime];
}
