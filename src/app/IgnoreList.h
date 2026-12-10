#pragma once

#import <Cocoa/Cocoa.h>

// 무시한 항목 하나: 어느 화면(place)의 어떤 경로인지
@interface CUIgnoreEntry : NSObject
@property (nonatomic, copy) NSString* path;
@property (nonatomic, copy) NSString* place;  // 예: "정리함 › 개발 도구", "앱 정리 › 업데이트"
@property (nonatomic, strong) NSDate* date;
@end

extern NSNotificationName const CUIgnoreListDidChangeNotification;

// 무시 목록. 무시한 항목은 그 화면의 스캔 결과에 나오지 않는다 (파일은 건드리지 않음).
// ~/Library/Application Support/BroomService/ignore.json 에 저장한다.
@interface CUIgnoreList : NSObject
+ (instancetype)shared;
@property (nonatomic, readonly) NSArray<CUIgnoreEntry*>* entries;  // 최근에 넣은 순
- (BOOL)containsPath:(NSString*)path place:(NSString*)place;
- (void)addPaths:(NSArray<NSString*>*)paths place:(NSString*)place;
- (void)removeEntries:(NSArray<CUIgnoreEntry*>*)entries;
@end

// 무시 목록 창 (앱 메뉴 › 무시 목록…): 고른 항목을 다시 보이게 한다.
@interface IgnoreListWindowController : NSWindowController
+ (instancetype)shared;
@end
