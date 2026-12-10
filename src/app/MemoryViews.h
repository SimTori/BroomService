#pragma once

#import <Cocoa/Cocoa.h>

// 여러 구간으로 나뉜 가로 막대 (메모리 구성, 디스크 사용량)
@interface SegmentBarView : NSView
- (void)setSegments:(NSArray<NSNumber*>*)values colors:(NSArray<NSColor*>*)colors;
@end

// 제목 / 큰 숫자 / 설명으로 된 카드
@interface StatCardView : NSView
@property (nonatomic, readonly) NSTextField* valueLabel;
@property (nonatomic, readonly) NSTextField* detailLabel;
- (instancetype)initWithTitle:(NSString*)title symbol:(NSString*)symbol;
@end

// 최근 사용률(0~1) 추이 그래프
@interface UsageGraphView : NSView
@property (nonatomic, strong) NSColor* lineColor;
- (void)addSample:(double)value;
@end
