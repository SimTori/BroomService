#pragma once

#import <Cocoa/Cocoa.h>

// 메뉴 막대에서 스캔을 시작할 수 있는 화면. 스캔 버튼을 누른 것과 같다 (권한 질문 포함).
@protocol CUScanPage <NSObject>
@property (nonatomic, readonly) BOOL isScanning;
- (void)startScanFromMenu;
@end

typedef NS_ENUM(NSInteger, CUPage) {
    CUPageApps = 0,
    CUPageClutter,
    CUPageDisk,
    CUPagePerformance,
    CUPageMemory,
    CUPageHistory,
};

@interface MainWindowController : NSWindowController
- (void)showPage:(CUPage)page;
- (BOOL)isScanningPage:(CUPage)page;
// 창을 띄우고 그 화면으로 가서 스캔을 시작한다 (이미 스캔 중이면 화면만 보여 준다)
- (void)scanPage:(CUPage)page;
@end
