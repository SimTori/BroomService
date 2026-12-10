#pragma once

#import <Cocoa/Cocoa.h>

// BroomService이 쓰는 권한. 전체 디스크 접근 권한은 쓰지 않고, 필요한 것만 하나씩 사용자가 정한다.
typedef NS_ENUM(NSInteger, CUPermission) {
    CUPermissionDesktop = 0,
    CUPermissionDocuments,
    CUPermissionDownloads,
    CUPermissionICloudDrive,
    CUPermissionAppData,     // 다른 앱의 데이터 (~/Library/Containers)
    CUPermissionAutomation,  // System Events 제어 (로그인 항목)
    CUPermissionCount
};

// 사용자가 BroomService 안에서 정한 값. macOS 쪽 허용 여부와는 별개다.
typedef NS_ENUM(NSInteger, CUPermissionChoice) {
    CUPermissionUndecided = 0,
    CUPermissionAllow = 1,
    CUPermissionExclude = 2,
};

NSString* CUPermissionName(CUPermission permission);
CUPermissionChoice CUPermissionGetChoice(CUPermission permission);
void CUPermissionSetChoice(CUPermission permission, CUPermissionChoice choice);
void CUOpenPermissionSettings(CUPermission permission);

// 폴더 권한이 지키는 경로 (디스크 용량에서 어떤 권한이 필요한지 고를 때 쓴다). 자동화는 빈 배열.
NSArray<NSString*>* CUPermissionPaths(CUPermission permission);

// 스캔 전에 부른다. 아직 정하지 않은 권한을 하나씩 묻고(허용 / 제외 / 취소),
// "제외"한 위치는 모든 스캐너에서 빠지도록 적용한 뒤 completion을 부른다.
void CURequestPermissions(NSWindow* window, NSArray<NSNumber*>* permissions, void (^completion)(BOOL proceed));

// 로그인 항목을 읽어도 되는지 (허용으로 정했고 macOS도 허용한 경우). 메인 스레드가 아니어도 된다.
BOOL CUAutomationUsable(void);

// 권한 확인 창 (앱 메뉴 › 권한 확인…): 권한마다 허용 / 제외를 고른다.
@interface PermissionsWindowController : NSWindowController
+ (instancetype)shared;
@end
