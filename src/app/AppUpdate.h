#pragma once

#import <Cocoa/Cocoa.h>

// GitHub Releases의 최신 버전과 지금 버전을 비교해 알려 주기만 한다. 내려받기·설치는 사용자가 직접 한다.
// 저장소는 Info.plist의 BSUpdateRepository ("owner/name").

// 앱 메뉴 › 업데이트 확인… : 결과(최신 / 새 버전 / 오류)를 언제나 보여 준다.
void CUCheckForUpdateNow(void);

// 앱을 열 때: 사용자가 "시작할 때 업데이트 확인"을 켠 경우에만, 하루에 한 번 확인한다.
// 새 버전이 있고 사용자가 건너뛰지 않은 버전일 때만 알린다.
void CUCheckForUpdateAtLaunch(void);

BOOL CUUpdateAutoCheckEnabled(void);
void CUSetUpdateAutoCheckEnabled(BOOL enabled);

// "1.10.0" > "1.9.2" 처럼 숫자 단위로 비교한다. 앞의 "v"는 무시한다.
NSComparisonResult CUCompareVersions(NSString* a, NSString* b);
