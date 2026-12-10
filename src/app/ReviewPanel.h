#pragma once

#import <Cocoa/Cocoa.h>

// 목록의 한 줄
@interface ReviewItem : NSObject
@property (nonatomic, copy) NSString* title;
@property (nonatomic, copy) NSString* subtitle;
@property (nonatomic, copy) NSString* column1;
@property (nonatomic, copy) NSString* column2;
@property (nonatomic, strong) NSColor* column2Color;
@property (nonatomic, strong) NSImage* icon;
@property (nonatomic, copy) NSString* path;      // Finder에서 보기 / 썸네일 대상
@property (nonatomic) BOOL wantsThumbnail;
@property (nonatomic) BOOL header;               // 묶음 제목 줄 (체크 불가)
@property (nonatomic) BOOL checkable;
@property (nonatomic) BOOL checked;
@property (nonatomic) uint64_t bytes;
@property (nonatomic) NSInteger tag;             // 컨트롤러가 쓰는 식별자
@property (nonatomic, strong) id payload;
@end

// 상단 탭 하나
@interface ReviewCategory : NSObject
@property (nonatomic, copy) NSString* name;
@property (nonatomic, copy) NSString* info;           // 탭을 고르면 설명 줄에 표시
@property (nonatomic, copy) NSString* primaryAction;
@property (nonatomic, copy) NSString* secondaryAction;
@property (nonatomic) BOOL secondaryNeedsSelection;
@property (nonatomic, copy) NSString* emptyText;
@property (nonatomic, copy) NSString* nameColumnTitle;
@property (nonatomic, copy) NSString* column1Title;
@property (nonatomic, copy) NSString* column2Title;
@property (nonatomic, copy) NSArray<NSString*>* filterTitles;
@property (nonatomic) NSInteger filterIndex;
@property (nonatomic, strong) NSArray<ReviewItem*>* items;
@property (nonatomic) NSInteger tag;
@property (nonatomic) BOOL loading;  // 탭 제목에 개수 대신 "…" 표시
@property (nonatomic, copy) NSString* identifier;  // 언어와 무관한 이름 (무시 목록 키). 없으면 name
@property (nonatomic) BOOL ignorable;
@property (nonatomic, copy) NSString* comparison;  // 지난 스캔과 비교한 문장 (탭 줄에 표시)  // "무시하기"로 항목을 목록에서 숨길 수 있음 (무시 목록에서 되살림)
- (NSArray<ReviewItem*>*)checkedItems;
@end

// 앱 정리 화면과 같은 구성의 페이지:
// 제목·설명 + 스캔/중지 버튼 / 탭 + 필터 + 상태 / 표 / 하단 바(선택 요약, 모두 선택, Finder에서 보기, 실행)
@interface ReviewPanel : NSView
- (instancetype)initWithTitle:(NSString*)title hint:(NSString*)hint idleText:(NSString*)idleText;

@property (nonatomic, strong) NSArray<ReviewCategory*>* categories;
@property (nonatomic) NSInteger selectedIndex;
@property (nonatomic) BOOL scanning;   // YES면 스캔 버튼이 "중지"로 바뀐다
@property (nonatomic) BOOL hasScanned;
@property (nonatomic, copy) NSString* status;
@property (nonatomic, copy) NSString* ignoreScope;  // 무시 목록 키의 화면 이름 (언어와 무관). 없으면 제목
@property (nonatomic) BOOL hidesScanButton;  // 스캔이 필요 없는 페이지 (정리 기록)

@property (nonatomic, copy) void (^onScan)(void);
@property (nonatomic, copy) void (^onStop)(void);
@property (nonatomic, copy) void (^onAction)(ReviewCategory* category, NSArray<ReviewItem*>* checked, BOOL secondary);
@property (nonatomic, copy) void (^onFilterChanged)(ReviewCategory* category);

- (void)reloadData;
// 실행 중에는 버튼을 막고 상태 줄에 메시지를 띄운다
- (void)setBusy:(BOOL)busy message:(NSString*)message;
@end
