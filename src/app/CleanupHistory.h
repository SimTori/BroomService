#pragma once

#import <Cocoa/Cocoa.h>

// 휴지통으로 옮긴 항목 하나
@interface CUHistoryItem : NSObject
@property (nonatomic, copy) NSString* originalPath;  // 원래 위치
@property (nonatomic, copy) NSString* trashedPath;   // 휴지통 안의 위치
@property (nonatomic) uint64_t bytes;                // 옮길 때 알던 크기 (모르면 0)
@end

// 한 번의 정리 (같은 확인 창에서 함께 옮긴 항목들)
@interface CUHistoryEntry : NSObject
@property (nonatomic, copy) NSString* identifier;
@property (nonatomic, strong) NSDate* date;
@property (nonatomic, copy) NSString* source;  // 앱 정리 / 정리함 / 디스크 용량
@property (nonatomic, strong) NSMutableArray<CUHistoryItem*>* items;
@end

typedef NS_ENUM(NSInteger, CUHistoryItemState) {
    CUHistoryItemInTrash,      // 휴지통에 있음 → Finder에서 되돌려 놓을 수 있음
    CUHistoryItemBackInPlace,  // 휴지통에는 없고 원래 위치에 있음 (Finder의 "되돌려 놓기" 등)
    CUHistoryItemGone,         // 휴지통을 비웠거나 다른 곳으로 옮김
};

extern NSNotificationName const CUHistoryDidChangeNotification;

// 정리 기록. ~/Library/Application Support/BroomService/history.json 에 저장한다.
@interface CUHistory : NSObject
+ (instancetype)shared;
@property (nonatomic, readonly) NSArray<CUHistoryEntry*>* entries;  // 최신순

- (void)recordSource:(NSString*)source moved:(NSDictionary<NSURL*, NSURL*>*)moved sizes:(NSDictionary<NSString*, NSNumber*>*)sizes;
+ (CUHistoryItemState)stateOfItem:(CUHistoryItem*)item;

// 기록에서만 지운다 (파일은 건드리지 않음)
- (void)forgetItems:(NSArray<CUHistoryItem*>*)items;
@end
