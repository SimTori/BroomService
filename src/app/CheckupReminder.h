#pragma once

#import <Cocoa/Cocoa.h>

// 정기 점검 알림: 사용자가 켠 경우에만, 정한 주기마다 "점검해 볼 때"라는 알림 하나를 보낸다.
// 알림은 아무것도 스캔하거나 지우지 않는다. 누르면 BroomService 창이 열릴 뿐이다.
typedef NS_ENUM(NSInteger, CUReminderInterval) {
    CUReminderOff = 0,
    CUReminderWeekly,   // 매주 월요일 오전 10시
    CUReminderMonthly,  // 매월 1일 오전 10시
};

CUReminderInterval CUReminderCurrent(void);
// 알림 권한을 묻고(처음 한 번, macOS가 묻는다) 허용되면 예약한다. 거부되어 있으면 알려 주고 바꾸지 않는다.
void CUSetReminder(CUReminderInterval interval, NSWindow* window);
// 앱을 열 때: 켜 둔 알림이 예약되어 있게 맞춘다 (권한은 묻지 않는다)
void CUReminderRefresh(void);
// 다음 알림 시각 (꺼져 있으면 nil)
NSDate* CUReminderNextDate(void);
