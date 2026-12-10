#pragma once

#import <Cocoa/Cocoa.h>

#include <cstdint>
#include <string>

// 화면에 보이는 글자. 한국어 원문이 키이고, 영어는 en.lproj/Localizable.strings 에 있다.
NSString* CULocalized(NSString* korean);
#define L(s) CULocalized(s)
// 지금 화면 언어에 맞춘 날짜 형식 (template 예: "yMMMd", "yMMMdjmm")
NSDateFormatter* CUDateFormatter(NSString* dateTemplate);
// 앱 언어 (앱 메뉴 › 언어): nil = 시스템 설정 따르기, @"ko", @"en". 바꾸면 다시 열어야 적용된다.
NSString* CUAppLanguage(void);
void CUSetAppLanguage(NSString* language);

NSString* CUStr(const std::string& s);
// 코어 엔진이 돌려준 고정 문구(분류 이름 등)를 화면 언어로
NSString* CULStr(const std::string& s);
std::string CUStd(NSString* s);
NSString* CUBytes(uint64_t bytes);
NSString* CUMemory(uint64_t bytes);
// "오늘", "3일 전", "2개월 전" ...
NSString* CURelativeDate(int64_t unixTime);

NSTextField* CULabel(NSString* text, CGFloat size, NSFontWeight weight, NSColor* color);
NSButton* CUButton(NSString* title, id target, SEL action);
NSButton* CUPrimaryButton(NSString* title, id target, SEL action);
NSImage* CUSymbol(NSString* name, CGFloat pointSize);
NSStackView* CUHStack(NSArray<NSView*>* views, CGFloat spacing);
NSStackView* CUVStack(NSArray<NSView*>* views, CGFloat spacing);
NSView* CUSpacer(void);

// 휴지통으로 이동 (권한이 필요한 경우 Finder처럼 인증을 요청한다).
// 옮긴 항목은 정리 기록에 남아 나중에 원래 위치로 되돌릴 수 있다. sizes: 경로 → 크기 (모르면 nil)
void CURecycle(NSArray<NSURL*>* urls, NSString* source, NSDictionary<NSString*, NSNumber*>* sizes,
               void (^completion)(NSArray<NSURL*>* trashed, NSError* error));
void CURevealInFinder(NSArray<NSString*>* paths);

// 확인 대화상자. 확인하면 YES.
BOOL CUConfirm(NSWindow* window, NSString* title, NSString* message, NSString* confirmTitle, NSString* details);
void CUInfo(NSWindow* window, NSString* title, NSString* message);

// 색이 있는 둥근 사각형 위에 SF Symbol을 그린 아이콘
NSImage* CUBadgeIcon(NSString* symbol, NSColor* color, CGFloat size);
