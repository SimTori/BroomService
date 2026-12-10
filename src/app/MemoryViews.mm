#import "MemoryViews.h"

#include <deque>

#import "UIHelpers.h"

@implementation SegmentBarView {
    NSArray<NSNumber*>* _values;
    NSArray<NSColor*>* _colors;
}

- (void)setSegments:(NSArray<NSNumber*>*)values colors:(NSArray<NSColor*>*)colors {
    _values = values;
    _colors = colors;
    self.needsDisplay = YES;
}

- (void)drawRect:(NSRect)dirtyRect {
    NSRect b = self.bounds;
    CGFloat radius = MIN(b.size.height / 2, 6);
    NSBezierPath* clip = [NSBezierPath bezierPathWithRoundedRect:b xRadius:radius yRadius:radius];
    [NSColor.quaternaryLabelColor setFill];
    [clip fill];
    double total = 0;
    for (NSNumber* v in _values) total += v.doubleValue;
    if (total <= 0) return;

    [NSGraphicsContext saveGraphicsState];
    [clip addClip];
    CGFloat x = b.origin.x;
    for (NSUInteger i = 0; i < _values.count; ++i) {
        CGFloat w = (CGFloat)(_values[i].doubleValue / total) * b.size.width;
        [_colors[i % _colors.count] setFill];
        NSRectFill(NSMakeRect(x, b.origin.y, w, b.size.height));
        x += w;
    }
    [NSGraphicsContext restoreGraphicsState];
}

@end

@implementation StatCardView

- (instancetype)initWithTitle:(NSString*)title symbol:(NSString*)symbol {
    if ((self = [super initWithFrame:NSZeroRect])) {
        self.translatesAutoresizingMaskIntoConstraints = NO;
        self.wantsLayer = YES;
        self.layer.cornerRadius = 10;

        NSImageView* icon = [NSImageView imageViewWithImage:CUSymbol(symbol, 13)];
        icon.contentTintColor = NSColor.secondaryLabelColor;
        icon.translatesAutoresizingMaskIntoConstraints = NO;
        NSTextField* titleLabel = CULabel(title, 12, NSFontWeightMedium, NSColor.secondaryLabelColor);
        _valueLabel = CULabel(@"—", 22, NSFontWeightSemibold, nil);
        _valueLabel.font = [NSFont monospacedDigitSystemFontOfSize:22 weight:NSFontWeightSemibold];
        _detailLabel = CULabel(@"", 11, NSFontWeightRegular, NSColor.secondaryLabelColor);

        NSStackView* top = CUHStack(@[ icon, titleLabel ], 5);
        NSStackView* stack = CUVStack(@[ top, _valueLabel, _detailLabel ], 4);
        [self addSubview:stack];
        [NSLayoutConstraint activateConstraints:@[
            [stack.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:14],
            [stack.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-10],
            [stack.topAnchor constraintEqualToAnchor:self.topAnchor constant:12],
            [stack.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-12],
        ]];
    }
    return self;
}

- (void)updateLayer {
    self.layer.backgroundColor = [NSColor.labelColor colorWithAlphaComponent:0.05].CGColor;
}

- (BOOL)wantsUpdateLayer {
    return YES;
}

@end

@implementation UsageGraphView {
    std::deque<double> _samples;
}

static const size_t kMaxSamples = 120;

- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) _lineColor = NSColor.controlAccentColor;
    return self;
}

- (void)addSample:(double)value {
    _samples.push_back(MAX(0.0, MIN(1.0, value)));
    while (_samples.size() > kMaxSamples) _samples.pop_front();
    self.needsDisplay = YES;
}

- (void)drawRect:(NSRect)dirtyRect {
    NSRect b = self.bounds;
    NSBezierPath* bg = [NSBezierPath bezierPathWithRoundedRect:b xRadius:10 yRadius:10];
    [[NSColor.labelColor colorWithAlphaComponent:0.05] setFill];
    [bg fill];

    // 25% 단위 가이드 선
    [[NSColor.labelColor colorWithAlphaComponent:0.08] setStroke];
    for (int i = 1; i < 4; ++i) {
        CGFloat y = b.origin.y + b.size.height * i / 4.0;
        NSBezierPath* line = [NSBezierPath bezierPath];
        [line moveToPoint:NSMakePoint(b.origin.x + 8, y)];
        [line lineToPoint:NSMakePoint(NSMaxX(b) - 8, y)];
        line.lineWidth = 1;
        [line stroke];
    }

    NSDictionary* small = @{
        NSFontAttributeName : [NSFont systemFontOfSize:10],
        NSForegroundColorAttributeName : NSColor.tertiaryLabelColor
    };
    [L(@"최근 2분") drawAtPoint:NSMakePoint(b.origin.x + 10, NSMaxY(b) - 16) withAttributes:small];

    if (_samples.size() < 2) return;
    const CGFloat inset = 6;
    NSRect plot = NSInsetRect(b, inset, inset);
    CGFloat step = plot.size.width / (CGFloat)(kMaxSamples - 1);
    CGFloat x0 = NSMaxX(plot) - step * (CGFloat)(_samples.size() - 1);

    NSBezierPath* line = [NSBezierPath bezierPath];
    for (size_t i = 0; i < _samples.size(); ++i) {
        NSPoint p = NSMakePoint(x0 + step * (CGFloat)i, plot.origin.y + plot.size.height * (CGFloat)_samples[i]);
        if (i == 0)
            [line moveToPoint:p];
        else
            [line lineToPoint:p];
    }
    NSBezierPath* area = [line copy];
    [area lineToPoint:NSMakePoint(NSMaxX(plot), plot.origin.y)];
    [area lineToPoint:NSMakePoint(x0, plot.origin.y)];
    [area closePath];
    NSGradient* g = [[NSGradient alloc] initWithStartingColor:[_lineColor colorWithAlphaComponent:0.35]
                                                  endingColor:[_lineColor colorWithAlphaComponent:0.02]];
    [g drawInBezierPath:area angle:-90];
    [_lineColor setStroke];
    line.lineWidth = 2;
    line.lineJoinStyle = NSLineJoinStyleRound;
    [line stroke];
}

@end
