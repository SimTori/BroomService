#pragma once

#import <Cocoa/Cocoa.h>

#include <memory>

namespace broomservice {
struct DiskNode;
}

// 지난번과 비교: 끝까지 마친 스캔의 합계를 저장해 두고, 다음 스캔 결과 옆에 "지난 스캔보다 얼마나 늘었는지"를 보여 준다.
// 사실만 보여 줄 뿐, 무엇을 지울지는 정하지 않는다.
// ~/Library/Application Support/BroomService/compare/ 에 저장한다.

// 탭 하나의 합계 (앱 정리 › 앱, 정리함 › 중복 파일 …). key는 언어와 무관한 이름.
// 지난 합계와 비교한 문장을 돌려주고(지난 기록이 없으면 nil) 이번 합계를 저장한다.
NSString* CUCompareTotals(NSString* key, NSUInteger count, uint64_t bytes);

// 크기 변화 "+1.2 GB" / "−300 MB" (1 MB 미만이면 nil)
NSString* CUDeltaText(int64_t delta);

// 디스크 용량: 같은 위치를 지난번에 스캔했을 때의 폴더별 크기
@interface CUDiskSnapshot : NSObject
@property (nonatomic, readonly) NSDate* date;
@property (nonatomic, readonly) uint64_t total;
// 지난 스캔에 그 경로가 있었으면 크기, 없었으면 -1 (너무 작거나 깊어서 기록하지 않은 경로도 -1)
- (int64_t)sizeForPath:(NSString*)path;
- (BOOL)recordedChildrenOf:(NSString*)path;  // 그 폴더의 하위 항목까지 기록했는지 (새로 생긴 항목 판단용)
@end

// 지난번 스냅숏을 읽고(없으면 nil) 이번 스캔으로 바꿔 저장한다
CUDiskSnapshot* CUDiskSnapshotSwap(NSString* rootPath, const broomservice::DiskNode* root);
