#pragma once

#import <Cocoa/Cocoa.h>

@class MainWindowController;

// 메뉴 막대에 무엇을 보여 줄지
typedef NS_ENUM(NSInteger, CUStatusDisplay) {
    CUStatusDisplayIcon = 0,    // 아이콘만
    CUStatusDisplayDiskFree,    // 아이콘 + 디스크 여유 공간
    CUStatusDisplayMemoryUsed,  // 아이콘 + 메모리 사용량
};

// 메뉴 막대 아이콘 (턴다운 서비스): 디스크 여유 공간과 메모리 사용량을 보여 주고, 각 화면의 스캔을 바로 시작한다.
// 아무것도 지우지 않는다. 스캔 결과를 보고 고르는 것은 창에서 사용자가 한다.
@interface CUStatusMenu : NSObject
- (instancetype)initWithWindowController:(MainWindowController*)windowController;
@property (nonatomic, readonly) BOOL visible;
- (void)setVisible:(BOOL)visible;
@end
