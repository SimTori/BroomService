#import "UIHelpers.h"

#import "CleanupHistory.h"

#include <ctime>

#include "Util.hpp"

NSString* CULocalized(NSString* korean) {
    if (!korean.length) return korean ?: @"";
    return [NSBundle.mainBundle localizedStringForKey:korean value:korean table:nil];
}

NSDateFormatter* CUDateFormatter(NSString* dateTemplate) {
    NSString* lang = NSBundle.mainBundle.preferredLocalizations.firstObject ?: @"ko";
    NSLocale* locale = [NSLocale localeWithLocaleIdentifier:[lang isEqualToString:@"en"] ? @"en_US" : @"ko_KR"];
    NSDateFormatter* f = [NSDateFormatter new];
    f.locale = locale;
    f.dateFormat = [NSDateFormatter dateFormatFromTemplate:dateTemplate options:0 locale:locale];
    return f;
}

NSString* CUAppLanguage(void) {
    NSArray* langs = [NSUserDefaults.standardUserDefaults persistentDomainForName:NSBundle.mainBundle.bundleIdentifier][@"AppleLanguages"];
    NSString* first = [langs isKindOfClass:NSArray.class] ? langs.firstObject : nil;
    if (!first) return nil;
    return [first hasPrefix:@"en"] ? @"en" : [first hasPrefix:@"ko"] ? @"ko" : nil;
}

void CUSetAppLanguage(NSString* language) {
    if (language)
        [NSUserDefaults.standardUserDefaults setObject:@[ language ] forKey:@"AppleLanguages"];
    else
        [NSUserDefaults.standardUserDefaults removeObjectForKey:@"AppleLanguages"];
}

NSString* CUStr(const std::string& s) {
    NSString* str = [[NSString alloc] initWithBytes:s.data() length:s.size() encoding:NSUTF8StringEncoding];
    return str ?: @"";
}

std::string CUStd(NSString* s) { return s ? std::string(s.UTF8String) : std::string(); }

NSString* CULStr(const std::string& s) { return L(CUStr(s)); }

NSString* CUBytes(uint64_t bytes) { return CUStr(broomservice::formatBytes(bytes)); }
NSString* CUMemory(uint64_t bytes) { return CUStr(broomservice::formatMemory(bytes)); }

NSString* CURelativeDate(int64_t unixTime) {
    if (unixTime <= 0) return L(@"기록 없음");
    int64_t days = (static_cast<int64_t>(std::time(nullptr)) - unixTime) / 86400;
    if (days <= 0) return L(@"오늘");
    if (days == 1) return L(@"어제");
    if (days < 31) return [NSString stringWithFormat:L(@"%lld일 전"), days];
    if (days < 60) return L(@"1개월 전");
    if (days < 365) return [NSString stringWithFormat:L(@"%lld개월 전"), days / 30];
    int64_t years = days / 365, months = (days % 365) / 30;
    if (months == 0) return years == 1 ? L(@"1년 전") : [NSString stringWithFormat:L(@"%lld년 전"), years];
    return [NSString stringWithFormat:L(@"%lld년 %lld개월 전"), years, months];
}

NSTextField* CULabel(NSString* text, CGFloat size, NSFontWeight weight, NSColor* color) {
    NSTextField* label = [NSTextField labelWithString:text ?: @""];
    label.font = [NSFont systemFontOfSize:size weight:weight];
    label.textColor = color ?: NSColor.labelColor;
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    [label setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                    forOrientation:NSLayoutConstraintOrientationHorizontal];
    return label;
}

NSButton* CUButton(NSString* title, id target, SEL action) {
    NSButton* b = [NSButton buttonWithTitle:title target:target action:action];
    b.bezelStyle = NSBezelStyleRounded;
    b.translatesAutoresizingMaskIntoConstraints = NO;
    return b;
}

NSButton* CUPrimaryButton(NSString* title, id target, SEL action) {
    NSButton* b = CUButton(title, target, action);
    b.bezelColor = NSColor.controlAccentColor;
    b.keyEquivalent = @"";
    if (@available(macOS 14.0, *)) b.hasDestructiveAction = NO;
    return b;
}

NSImage* CUSymbol(NSString* name, CGFloat pointSize) {
    NSImage* img = [NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
    NSImageSymbolConfiguration* cfg = [NSImageSymbolConfiguration configurationWithPointSize:pointSize
                                                                                      weight:NSFontWeightRegular];
    return [img imageWithSymbolConfiguration:cfg];
}

NSStackView* CUHStack(NSArray<NSView*>* views, CGFloat spacing) {
    NSStackView* s = [NSStackView stackViewWithViews:views];
    s.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    s.alignment = NSLayoutAttributeCenterY;
    s.spacing = spacing;
    s.translatesAutoresizingMaskIntoConstraints = NO;
    return s;
}

NSStackView* CUVStack(NSArray<NSView*>* views, CGFloat spacing) {
    NSStackView* s = [NSStackView stackViewWithViews:views];
    s.orientation = NSUserInterfaceLayoutOrientationVertical;
    s.alignment = NSLayoutAttributeLeading;
    s.spacing = spacing;
    s.translatesAutoresizingMaskIntoConstraints = NO;
    return s;
}

NSView* CUSpacer(void) {
    NSView* v = [NSView new];
    v.translatesAutoresizingMaskIntoConstraints = NO;
    [v setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [v setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    return v;
}

void CURecycle(NSArray<NSURL*>* urls, NSString* source, NSDictionary<NSString*, NSNumber*>* sizes,
               void (^completion)(NSArray<NSURL*>*, NSError*)) {
    if (urls.count == 0) {
        completion(@[], nil);
        return;
    }
    [NSWorkspace.sharedWorkspace recycleURLs:urls
                           completionHandler:^(NSDictionary<NSURL*, NSURL*>* newURLs, NSError* error) {
                             NSArray<NSURL*>* trashed = newURLs.allKeys ?: @[];
                             dispatch_async(dispatch_get_main_queue(), ^{
                               [CUHistory.shared recordSource:source moved:newURLs sizes:sizes];
                               completion(trashed, error);
                             });
                           }];
}

void CURevealInFinder(NSArray<NSString*>* paths) {
    NSMutableArray<NSURL*>* urls = [NSMutableArray array];
    for (NSString* p in paths) [urls addObject:[NSURL fileURLWithPath:p]];
    if (urls.count) [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:urls];
}

BOOL CUConfirm(NSWindow* window, NSString* title, NSString* message, NSString* confirmTitle, NSString* details) {
    NSAlert* alert = [NSAlert new];
    alert.messageText = title;
    alert.informativeText = message ?: @"";
    alert.alertStyle = NSAlertStyleWarning;
    NSButton* ok = [alert addButtonWithTitle:confirmTitle];
    [alert addButtonWithTitle:L(@"취소")];
    if (@available(macOS 11.0, *)) ok.hasDestructiveAction = YES;

    if (details.length) {
        NSScrollView* scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 460, 160)];
        scroll.hasVerticalScroller = YES;
        scroll.borderType = NSBezelBorder;
        NSTextView* text = [[NSTextView alloc] initWithFrame:scroll.bounds];
        text.editable = NO;
        text.font = [NSFont monospacedSystemFontOfSize:10.5 weight:NSFontWeightRegular];
        text.string = details;
        text.autoresizingMask = NSViewWidthSizable;
        scroll.documentView = text;
        alert.accessoryView = scroll;
    }
    (void)window;
    return [alert runModal] == NSAlertFirstButtonReturn;
}

void CUInfo(NSWindow* window, NSString* title, NSString* message) {
    NSAlert* alert = [NSAlert new];
    alert.messageText = title;
    alert.informativeText = message ?: @"";
    [alert addButtonWithTitle:L(@"확인")];
    if (window)
        [alert beginSheetModalForWindow:window completionHandler:nil];
    else
        [alert runModal];
}

NSImage* CUBadgeIcon(NSString* symbol, NSColor* color, CGFloat size) {
    return [NSImage imageWithSize:NSMakeSize(size, size)
                          flipped:NO
                   drawingHandler:^BOOL(NSRect rect) {
                     NSBezierPath* p = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(rect, size * 0.04, size * 0.04)
                                                                       xRadius:size * 0.24
                                                                       yRadius:size * 0.24];
                     NSGradient* g = [[NSGradient alloc]
                         initWithStartingColor:[color blendedColorWithFraction:0.25 ofColor:NSColor.whiteColor]
                                   endingColor:color];
                     [g drawInBezierPath:p angle:-90];
                     NSImageSymbolConfiguration* cfg =
                         [NSImageSymbolConfiguration configurationWithPointSize:size * 0.48 weight:NSFontWeightSemibold];
                     cfg = [cfg configurationByApplyingConfiguration:
                                    [NSImageSymbolConfiguration configurationWithPaletteColors:@[ NSColor.whiteColor ]]];
                     NSImage* s = [[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil]
                         imageWithSymbolConfiguration:cfg];
                     NSSize ss = s.size;
                     [s drawInRect:NSMakeRect((size - ss.width) / 2, (size - ss.height) / 2, ss.width, ss.height)];
                     return YES;
                   }];
}
