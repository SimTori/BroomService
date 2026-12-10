// 앱 아이콘(.iconset)을 그려서 저장한다. build.sh가 iconutil로 .icns를 만든다.
//   make_icon <output.iconset>
#import <Cocoa/Cocoa.h>
#include <initializer_list>

static NSData* renderPNG(CGFloat size) {
    NSBitmapImageRep* rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nullptr
                                                                    pixelsWide:(NSInteger)size
                                                                    pixelsHigh:(NSInteger)size
                                                                 bitsPerSample:8
                                                               samplesPerPixel:4
                                                                      hasAlpha:YES
                                                                      isPlanar:NO
                                                                colorSpaceName:NSDeviceRGBColorSpace
                                                                   bytesPerRow:0
                                                                  bitsPerPixel:0];
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];

    // macOS 아이콘 격자: 1024 캔버스에 824 크기 본체
    CGFloat inset = size * 100.0 / 1024.0;
    NSRect body = NSInsetRect(NSMakeRect(0, 0, size, size), inset, inset);
    CGFloat radius = body.size.width * 0.225;
    NSBezierPath* shape = [NSBezierPath bezierPathWithRoundedRect:body xRadius:radius yRadius:radius];

    NSShadow* shadow = [NSShadow new];
    shadow.shadowColor = [NSColor colorWithWhite:0 alpha:0.3];
    shadow.shadowOffset = NSMakeSize(0, -size * 0.01);
    shadow.shadowBlurRadius = size * 0.02;
    [NSGraphicsContext saveGraphicsState];
    [shadow set];
    [[NSColor colorWithSRGBRed:0.10 green:0.45 blue:0.95 alpha:1] setFill];
    [shape fill];
    [NSGraphicsContext restoreGraphicsState];

    NSGradient* g = [[NSGradient alloc] initWithStartingColor:[NSColor colorWithSRGBRed:0.20 green:0.82 blue:0.85 alpha:1]
                                                  endingColor:[NSColor colorWithSRGBRed:0.16 green:0.36 blue:0.95 alpha:1]];
    [g drawInBezierPath:shape angle:-60];

    NSImage* symbol = [NSImage imageWithSystemSymbolName:@"sparkles" accessibilityDescription:nil];
    NSImageSymbolConfiguration* cfg = [NSImageSymbolConfiguration configurationWithPointSize:size * 0.42
                                                                                      weight:NSFontWeightSemibold];
    cfg = [cfg configurationByApplyingConfiguration:[NSImageSymbolConfiguration
                                                        configurationWithPaletteColors:@[ NSColor.whiteColor ]]];
    symbol = [symbol imageWithSymbolConfiguration:cfg];
    NSSize s = symbol.size;
    NSRect target = NSMakeRect((size - s.width) / 2, (size - s.height) / 2, s.width, s.height);
    [symbol drawInRect:target fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0];

    [NSGraphicsContext restoreGraphicsState];
    return [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
}

int main(int argc, const char* argv[]) {
    @autoreleasepool {
        if (argc < 2) return 1;
        NSString* dir = [NSString stringWithUTF8String:argv[1]];
        [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
        for (int base : {16, 32, 128, 256, 512}) {
            for (int scale : {1, 2}) {
                NSString* name = scale == 1 ? [NSString stringWithFormat:@"icon_%dx%d.png", base, base]
                                            : [NSString stringWithFormat:@"icon_%dx%d@2x.png", base, base];
                [renderPNG(base * scale) writeToFile:[dir stringByAppendingPathComponent:name] atomically:YES];
            }
        }
    }
    return 0;
}
