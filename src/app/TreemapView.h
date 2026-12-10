#pragma once

#import <Cocoa/Cocoa.h>

namespace broomservice {
struct DiskNode;
}

// DiskNode 트리를 squarified treemap으로 그린다. 2단계 깊이까지 중첩해서 보여준다.
@interface TreemapView : NSView

@property (nonatomic) broomservice::DiskNode* node;         // 현재 보고 있는 폴더
@property (nonatomic) broomservice::DiskNode* highlighted;  // 강조 표시할 항목 (목록에서 선택)
@property (nonatomic, copy) NSString* placeholder;  // 노드가 없을 때 안내 문구
@property (nonatomic, copy) void (^onOpen)(broomservice::DiskNode* node);
@property (nonatomic, copy) void (^onHover)(broomservice::DiskNode* node);
@property (nonatomic, copy) void (^onSelect)(broomservice::DiskNode* node);
@property (nonatomic, copy) NSMenu* (^menuForNode)(broomservice::DiskNode* node);

+ (NSColor*)colorForIndex:(NSInteger)index node:(const broomservice::DiskNode*)node;
- (void)reload;

@end
