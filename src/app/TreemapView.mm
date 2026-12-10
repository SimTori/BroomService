#import "TreemapView.h"

#include <vector>

#include "DiskScanner.hpp"
#include "Treemap.hpp"
#import "UIHelpers.h"

namespace {
struct Cell {
    NSRect rect;
    broomservice::DiskNode* node;
    broomservice::DiskNode* top;  // 1단계 조상 (색상 기준)
    int depth;               // 1 또는 2
    NSInteger colorIndex;
};

constexpr size_t kMaxItems = 300;
constexpr CGFloat kHeader = 18;
}  // namespace

@implementation TreemapView {
    std::vector<Cell> _cells;
    NSSize _layoutSize;
    broomservice::DiskNode* _layoutNode;
    broomservice::DiskNode* _hover;
    NSTrackingArea* _tracking;
}

+ (NSColor*)colorForIndex:(NSInteger)index node:(const broomservice::DiskNode*)node {
    if (node && node->isAggregate) return NSColor.systemGrayColor;
    static NSArray<NSColor*>* palette;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
      palette = @[
          NSColor.systemBlueColor, NSColor.systemPurpleColor, NSColor.systemPinkColor, NSColor.systemOrangeColor,
          NSColor.systemTealColor, NSColor.systemGreenColor, NSColor.systemIndigoColor, NSColor.systemRedColor,
          NSColor.systemYellowColor, NSColor.systemBrownColor, NSColor.systemMintColor, NSColor.systemCyanColor
      ];
    });
    return palette[(NSUInteger)index % palette.count];
}

- (BOOL)isFlipped {
    return YES;
}

- (void)setNode:(broomservice::DiskNode*)node {
    _node = node;
    _hover = nullptr;
    _highlighted = nullptr;
    [self reload];
}

- (void)setHighlighted:(broomservice::DiskNode*)highlighted {
    _highlighted = highlighted;
    self.needsDisplay = YES;
}

- (void)reload {
    _layoutNode = nullptr;
    self.needsDisplay = YES;
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_tracking) [self removeTrackingArea:_tracking];
    _tracking = [[NSTrackingArea alloc]
        initWithRect:NSZeroRect
             options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow |
                     NSTrackingInVisibleRect
               owner:self
            userInfo:nil];
    [self addTrackingArea:_tracking];
}

// ------------------------------------------------------------------ 레이아웃

- (void)layoutChildrenOf:(broomservice::DiskNode*)parent
                  inRect:(NSRect)rect
                   depth:(int)depth
                     top:(broomservice::DiskNode*)top
              colorIndex:(NSInteger)colorIndex {
    std::vector<double> values;
    std::vector<broomservice::DiskNode*> nodes;
    for (auto& c : parent->children) {
        if (c->size == 0) break;  // 내림차순 정렬되어 있음
        if (nodes.size() >= kMaxItems) break;
        values.push_back(static_cast<double>(c->size));
        nodes.push_back(c.get());
    }
    auto rects = broomservice::squarify(values, {rect.origin.x, rect.origin.y, rect.size.width, rect.size.height});
    for (size_t i = 0; i < nodes.size(); ++i) {
        NSRect r = NSMakeRect(rects[i].x, rects[i].y, rects[i].w, rects[i].h);
        if (r.size.width < 1.5 || r.size.height < 1.5) continue;
        broomservice::DiskNode* n = nodes[i];
        NSInteger ci = depth == 1 ? (NSInteger)i : colorIndex;
        _cells.push_back({r, n, depth == 1 ? n : top, depth, ci});
        if (depth == 1 && n->isDir && !n->children.empty() && r.size.width > 70 && r.size.height > 50) {
            NSRect inner = NSMakeRect(r.origin.x + 3, r.origin.y + kHeader, r.size.width - 6, r.size.height - kHeader - 3);
            [self layoutChildrenOf:n inRect:inner depth:2 top:n colorIndex:ci];
        }
    }
}

- (void)ensureLayout {
    if (_layoutNode == _node && NSEqualSizes(_layoutSize, self.bounds.size)) return;
    _cells.clear();
    _layoutNode = _node;
    _layoutSize = self.bounds.size;
    if (!_node || _node->size == 0) return;
    [self layoutChildrenOf:_node inRect:NSInsetRect(self.bounds, 1, 1) depth:1 top:nullptr colorIndex:0];
}

// ------------------------------------------------------------------ 그리기

- (void)drawLabel:(NSString*)text in:(NSRect)rect size:(CGFloat)size weight:(NSFontWeight)weight {
    NSShadow* shadow = [NSShadow new];
    shadow.shadowColor = [NSColor colorWithWhite:0 alpha:0.45];
    shadow.shadowOffset = NSMakeSize(0, -0.5);
    shadow.shadowBlurRadius = 1.5;
    NSMutableParagraphStyle* ps = [NSMutableParagraphStyle new];
    ps.lineBreakMode = NSLineBreakByTruncatingTail;
    [text drawWithRect:rect
               options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingTruncatesLastVisibleLine
            attributes:@{
                NSFontAttributeName : [NSFont systemFontOfSize:size weight:weight],
                NSForegroundColorAttributeName : NSColor.whiteColor,
                NSShadowAttributeName : shadow,
                NSParagraphStyleAttributeName : ps,
            }
               context:nil];
}

- (void)drawRect:(NSRect)dirtyRect {
    [NSColor.windowBackgroundColor setFill];
    NSRectFill(self.bounds);

    if (!_node || _node->size == 0) {
        NSString* msg = _node ? L(@"비어 있는 폴더입니다") : (self.placeholder ?: L(@"스캔할 위치를 고르고 '스캔'을 누르세요"));
        NSDictionary* attrs = @{
            NSFontAttributeName : [NSFont systemFontOfSize:14 weight:NSFontWeightMedium],
            NSForegroundColorAttributeName : NSColor.secondaryLabelColor
        };
        NSSize s = [msg sizeWithAttributes:attrs];
        [msg drawAtPoint:NSMakePoint(NSMidX(self.bounds) - s.width / 2, NSMidY(self.bounds) - s.height / 2)
            withAttributes:attrs];
        return;
    }

    [self ensureLayout];
    NSColor* gap = NSColor.windowBackgroundColor;
    BOOL dark = [self.effectiveAppearance bestMatchFromAppearancesWithNames:@[
        NSAppearanceNameAqua, NSAppearanceNameDarkAqua
    ]] == NSAppearanceNameDarkAqua;

    for (const Cell& c : _cells) {
        if (!NSIntersectsRect(c.rect, dirtyRect)) continue;
        NSColor* base = [TreemapView colorForIndex:c.colorIndex node:c.node];
        NSColor* fill;
        if (c.depth == 1) {
            fill = [base blendedColorWithFraction:(dark ? 0.35 : 0.15) ofColor:NSColor.blackColor];
        } else {
            // 형제끼리 명도를 조금씩 달리해 구분되게 한다
            CGFloat t = 0.05 + 0.25 * (CGFloat)((reinterpret_cast<uintptr_t>(c.node) >> 4) % 5) / 4.0;
            fill = [base blendedColorWithFraction:t ofColor:dark ? NSColor.blackColor : NSColor.whiteColor];
            if (c.node->isAggregate) fill = [NSColor.systemGrayColor blendedColorWithFraction:0.2 ofColor:NSColor.whiteColor];
        }
        NSRect r = NSInsetRect(c.rect, 0.5, 0.5);
        NSBezierPath* path = [NSBezierPath bezierPathWithRoundedRect:r xRadius:c.depth == 1 ? 4 : 2 yRadius:c.depth == 1 ? 4 : 2];
        [fill setFill];
        [path fill];
        [gap setStroke];
        path.lineWidth = 1;
        [path stroke];

        NSString* name = c.node->isAggregate ? [NSString stringWithFormat:L(@"작은 파일 %llu개"), (unsigned long long)c.node->fileCount]
                                             : CUStr(c.node->name);
        if (c.depth == 1 && r.size.width > 46 && r.size.height > 16) {
            NSString* label = [NSString stringWithFormat:@"%@  %@", name, CUBytes(c.node->size)];
            [self drawLabel:label in:NSMakeRect(r.origin.x + 5, r.origin.y + 2, r.size.width - 10, 15) size:11 weight:NSFontWeightSemibold];
        } else if (c.depth == 2 && r.size.width > 54 && r.size.height > 24) {
            [self drawLabel:name in:NSMakeRect(r.origin.x + 4, r.origin.y + 3, r.size.width - 8, 14) size:10 weight:NSFontWeightRegular];
            if (r.size.height > 38)
                [self drawLabel:CUBytes(c.node->size)
                             in:NSMakeRect(r.origin.x + 4, r.origin.y + 16, r.size.width - 8, 14)
                           size:9.5
                         weight:NSFontWeightRegular];
        }
    }

    // 강조 테두리
    for (broomservice::DiskNode* target : {_highlighted, _hover}) {
        if (!target) continue;
        for (const Cell& c : _cells) {
            if (c.node != target) continue;
            NSBezierPath* p = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(c.rect, 1.5, 1.5) xRadius:4 yRadius:4];
            p.lineWidth = target == _highlighted ? 3 : 2;
            [(target == _highlighted ? NSColor.controlAccentColor : NSColor.whiteColor) setStroke];
            [p stroke];
        }
    }
}

// ------------------------------------------------------------------ 마우스

- (const Cell*)cellAt:(NSPoint)p {
    [self ensureLayout];
    const Cell* best = nullptr;
    for (const Cell& c : _cells)
        if (NSPointInRect(p, c.rect) && (!best || c.depth > best->depth)) best = &c;
    return best;
}

- (void)mouseMoved:(NSEvent*)event {
    const Cell* c = [self cellAt:[self convertPoint:event.locationInWindow fromView:nil]];
    broomservice::DiskNode* n = c ? c->node : nullptr;
    if (n != _hover) {
        _hover = n;
        self.needsDisplay = YES;
        if (self.onHover) self.onHover(n);
    }
}

- (void)mouseExited:(NSEvent*)event {
    _hover = nullptr;
    self.needsDisplay = YES;
    if (self.onHover) self.onHover(nullptr);
}

- (void)mouseUp:(NSEvent*)event {
    const Cell* c = [self cellAt:[self convertPoint:event.locationInWindow fromView:nil]];
    if (!c) return;
    if (event.clickCount >= 2 || c->node->isDir || c->top->isDir) {
        // 폴더를 누르면 그 안으로 들어간다. 파일을 누르면 그 파일이 든 폴더로.
        broomservice::DiskNode* target = c->node->isDir ? c->node : c->top;
        if (target && target->isDir && self.onOpen) {
            self.onOpen(target);
            return;
        }
    }
    if (self.onSelect) self.onSelect(c->node);
}

- (NSMenu*)menuForEvent:(NSEvent*)event {
    const Cell* c = [self cellAt:[self convertPoint:event.locationInWindow fromView:nil]];
    if (!c || !self.menuForNode) return nil;
    return self.menuForNode(c->node);
}

@end
