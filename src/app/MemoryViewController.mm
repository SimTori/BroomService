#import "MemoryViewController.h"

#include <signal.h>
#include <unistd.h>

#include <memory>
#include <vector>

#include "MemoryMonitor.hpp"
#include "SystemItems.hpp"
#import "MemoryViews.h"
#import "UIHelpers.h"

@interface MemoryViewController () <NSTableViewDataSource, NSTableViewDelegate>
@end

@implementation MemoryViewController {
    broomservice::MemoryStats _stats;
    std::vector<broomservice::ProcessMemory> _processes;

    StatCardView* _usedCard;
    StatCardView* _pressureCard;
    StatCardView* _cachedCard;
    StatCardView* _swapCard;
    SegmentBarView* _bar;
    NSStackView* _legend;
    UsageGraphView* _graph;
    NSButton* _optimizeButton;
    NSProgressIndicator* _spinner;
    NSTextField* _resultLabel;
    NSTableView* _table;
    NSButton* _quitButton;
    NSTimer* _timer;
    int _tick;
    BOOL _optimizing;
}

// ------------------------------------------------------------------ 화면 구성

- (NSArray<NSColor*>*)segmentColors {
    return @[ NSColor.systemBlueColor, NSColor.systemOrangeColor, NSColor.systemPurpleColor, NSColor.systemTealColor ];
}

- (void)loadView {
    NSView* root = [NSView new];

    NSTextField* title = CULabel(L(@"메모리"), 24, NSFontWeightBold, nil);
    NSTextField* hint = CULabel(L(@"RAM 사용 현황을 실시간으로 보고, 필요할 때 메모리를 정리합니다."), 12,
                                NSFontWeightRegular, NSColor.secondaryLabelColor);
    _optimizeButton = CUPrimaryButton(L(@"메모리 최적화"), self, @selector(optimize:));
    _optimizeButton.image = CUSymbol(@"bolt.fill", 12);
    _optimizeButton.imagePosition = NSImageLeading;
    _optimizeButton.controlSize = NSControlSizeLarge;
    _spinner = [NSProgressIndicator new];
    _spinner.style = NSProgressIndicatorStyleSpinning;
    _spinner.controlSize = NSControlSizeSmall;
    _spinner.displayedWhenStopped = NO;
    _spinner.translatesAutoresizingMaskIntoConstraints = NO;
    NSStackView* header = CUHStack(@[ CUVStack(@[ title, hint ], 4), CUSpacer(), _spinner, _optimizeButton ], 10);

    _usedCard = [[StatCardView alloc] initWithTitle:L(@"사용 중") symbol:@"memorychip"];
    _pressureCard = [[StatCardView alloc] initWithTitle:L(@"메모리 압박") symbol:@"gauge.medium"];
    _cachedCard = [[StatCardView alloc] initWithTitle:L(@"캐시된 파일") symbol:@"doc.on.doc"];
    _swapCard = [[StatCardView alloc] initWithTitle:L(@"스왑 사용") symbol:@"arrow.left.arrow.right"];
    NSStackView* cards = CUHStack(@[ _usedCard, _pressureCard, _cachedCard, _swapCard ], 12);
    cards.distribution = NSStackViewDistributionFillEqually;
    cards.alignment = NSLayoutAttributeTop;

    _bar = [SegmentBarView new];
    _bar.translatesAutoresizingMaskIntoConstraints = NO;
    _legend = CUHStack(@[], 16);

    _graph = [UsageGraphView new];
    _graph.translatesAutoresizingMaskIntoConstraints = NO;

    _resultLabel = CULabel(L(@"macOS는 남는 RAM을 파일 캐시로 활용하므로 '여유 메모리'가 적은 것은 정상입니다. "
                           @"메모리 압박이 '경고' 이상일 때 최적화하거나 많이 쓰는 앱을 종료하세요."),
                           11.5, NSFontWeightRegular, NSColor.secondaryLabelColor);
    _resultLabel.maximumNumberOfLines = 2;
    _resultLabel.lineBreakMode = NSLineBreakByWordWrapping;

    NSTextField* procTitle = CULabel(L(@"메모리를 많이 사용하는 프로세스"), 14, NSFontWeightSemibold, nil);
    _quitButton = CUButton(L(@"선택한 프로세스 종료"), self, @selector(quitSelected:));
    _quitButton.enabled = NO;
    NSStackView* procHeader = CUHStack(@[ procTitle, CUSpacer(), _quitButton ], 8);

    _table = [NSTableView new];
    _table.style = NSTableViewStyleInset;
    _table.rowHeight = 28;
    _table.dataSource = self;
    _table.delegate = self;
    _table.allowsMultipleSelection = YES;
    struct ColumnDef {
        NSString* ident;
        NSString* title;
        CGFloat width;
    };
    for (ColumnDef c : {ColumnDef{@"name", L(@"이름"), 360}, ColumnDef{@"pid", @"PID", 80}, ColumnDef{@"mem", L(@"메모리"), 110},
                        ColumnDef{@"user", L(@"사용자"), 110}}) {
        NSTableColumn* col = [[NSTableColumn alloc] initWithIdentifier:c.ident];
        col.title = c.title;
        col.width = c.width;
        [_table addTableColumn:col];
    }
    NSScrollView* scroll = [NSScrollView new];
    scroll.documentView = _table;
    scroll.hasVerticalScroller = YES;
    scroll.translatesAutoresizingMaskIntoConstraints = NO;

    for (NSView* v in @[ header, cards, _bar, _legend, _graph, _resultLabel, procHeader, scroll ]) [root addSubview:v];
    const CGFloat m = 24;
    [NSLayoutConstraint activateConstraints:@[
        [header.topAnchor constraintEqualToAnchor:root.topAnchor constant:8],
        [header.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:m],
        [header.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-m],

        [cards.topAnchor constraintEqualToAnchor:header.bottomAnchor constant:18],
        [cards.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:m],
        [cards.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-m],

        [_bar.topAnchor constraintEqualToAnchor:cards.bottomAnchor constant:16],
        [_bar.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:m],
        [_bar.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-m],
        [_bar.heightAnchor constraintEqualToConstant:14],
        [_legend.topAnchor constraintEqualToAnchor:_bar.bottomAnchor constant:8],
        [_legend.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:m],

        [_graph.topAnchor constraintEqualToAnchor:_legend.bottomAnchor constant:14],
        [_graph.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:m],
        [_graph.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-m],
        [_graph.heightAnchor constraintEqualToConstant:110],

        [_resultLabel.topAnchor constraintEqualToAnchor:_graph.bottomAnchor constant:10],
        [_resultLabel.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:m],
        [_resultLabel.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-m],

        [procHeader.topAnchor constraintEqualToAnchor:_resultLabel.bottomAnchor constant:18],
        [procHeader.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:m],
        [procHeader.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-m],
        [scroll.topAnchor constraintEqualToAnchor:procHeader.bottomAnchor constant:8],
        [scroll.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:m - 10],
        [scroll.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-(m - 10)],
        [scroll.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-16],
        [scroll.heightAnchor constraintGreaterThanOrEqualToConstant:120],
    ]];
    self.view = root;
    [self refreshStats];
    [self refreshProcesses];
}

- (NSView*)legendItem:(NSString*)name value:(uint64_t)value color:(NSColor*)color {
    NSView* dot = [NSView new];
    dot.wantsLayer = YES;
    dot.layer.cornerRadius = 4;
    dot.layer.backgroundColor = color.CGColor;
    dot.translatesAutoresizingMaskIntoConstraints = NO;
    [dot.widthAnchor constraintEqualToConstant:8].active = YES;
    [dot.heightAnchor constraintEqualToConstant:8].active = YES;
    NSTextField* label = CULabel([NSString stringWithFormat:@"%@ %@", name, CUMemory(value)], 11.5, NSFontWeightRegular,
                                 NSColor.secondaryLabelColor);
    return CUHStack(@[ dot, label ], 5);
}

// ------------------------------------------------------------------ 갱신

- (void)viewDidAppear {
    [super viewDidAppear];
    [self refreshStats];
    [self refreshProcesses];
    _timer = [NSTimer scheduledTimerWithTimeInterval:1.0 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
}

- (void)viewWillDisappear {
    [super viewWillDisappear];
    [_timer invalidate];
    _timer = nil;
}

- (void)tick:(NSTimer*)timer {
    [self refreshStats];
    if (++_tick % 3 == 0) [self refreshProcesses];
}

- (void)refreshStats {
    _stats = broomservice::readMemoryStats();
    const auto& s = _stats;
    double usedRatio = s.total ? (double)s.used() / (double)s.total : 0;

    _usedCard.valueLabel.stringValue = CUMemory(s.used());
    _usedCard.detailLabel.stringValue = [NSString stringWithFormat:L(@"전체 %@ 중 %.0f%%"), CUMemory(s.total), usedRatio * 100];

    NSColor* pressureColor = s.pressure == broomservice::MemoryPressure::Normal    ? NSColor.systemGreenColor
                             : s.pressure == broomservice::MemoryPressure::Warning ? NSColor.systemOrangeColor
                                                                              : NSColor.systemRedColor;
    _pressureCard.valueLabel.stringValue = CULStr(broomservice::pressureName(s.pressure));
    _pressureCard.valueLabel.textColor = pressureColor;
    _pressureCard.detailLabel.stringValue = s.pressure == broomservice::MemoryPressure::Normal ? L(@"메모리가 충분합니다")
                                                                                          : L(@"메모리가 부족합니다");
    _cachedCard.valueLabel.stringValue = CUMemory(s.cached);
    _cachedCard.detailLabel.stringValue = [NSString stringWithFormat:L(@"여유 %@"), CUMemory(s.free)];
    _swapCard.valueLabel.stringValue = CUMemory(s.swapUsed);
    _swapCard.detailLabel.stringValue = s.swapUsed > 0 ? L(@"디스크를 메모리처럼 사용 중") : L(@"사용 안 함");

    [_bar setSegments:@[ @(s.app), @(s.wired), @(s.compressed), @(s.cached), @(s.free) ]
               colors:[[self segmentColors] arrayByAddingObject:NSColor.quaternaryLabelColor]];

    for (NSView* v in _legend.arrangedSubviews.copy) [v removeFromSuperview];
    NSArray<NSColor*>* colors = [self segmentColors];
    [_legend addArrangedSubview:[self legendItem:L(@"앱 메모리") value:s.app color:colors[0]]];
    [_legend addArrangedSubview:[self legendItem:L(@"와이어드") value:s.wired color:colors[1]]];
    [_legend addArrangedSubview:[self legendItem:L(@"압축됨") value:s.compressed color:colors[2]]];
    [_legend addArrangedSubview:[self legendItem:L(@"캐시") value:s.cached color:colors[3]]];
    [_legend addArrangedSubview:[self legendItem:L(@"여유") value:s.free color:NSColor.tertiaryLabelColor]];

    _graph.lineColor = pressureColor == NSColor.systemGreenColor ? NSColor.controlAccentColor : pressureColor;
    [_graph addSample:usedRatio];
}

- (void)refreshProcesses {
    // 선택 유지: PID 기준
    NSMutableSet<NSNumber*>* selectedPids = [NSMutableSet set];
    [_table.selectedRowIndexes enumerateIndexesUsingBlock:^(NSUInteger row, BOOL* stop) {
      if (row < self->_processes.size()) [selectedPids addObject:@(self->_processes[row].pid)];
    }];

    _processes = broomservice::topProcesses(40);
    for (auto& p : _processes) {
        NSRunningApplication* app = [NSRunningApplication runningApplicationWithProcessIdentifier:p.pid];
        if (app.localizedName) p.name = CUStd(app.localizedName);
    }
    [_table reloadData];

    NSMutableIndexSet* restore = [NSMutableIndexSet indexSet];
    for (size_t i = 0; i < _processes.size(); ++i)
        if ([selectedPids containsObject:@(_processes[i].pid)]) [restore addIndex:i];
    [_table selectRowIndexes:restore byExtendingSelection:NO];
}

// ------------------------------------------------------------------ 테이블

- (NSInteger)numberOfRowsInTableView:(NSTableView*)tableView {
    return (NSInteger)_processes.size();
}

- (NSView*)tableView:(NSTableView*)tv viewForTableColumn:(NSTableColumn*)column row:(NSInteger)row {
    NSString* ident = column.identifier;
    NSString* cellId = [ident isEqualToString:@"name"] ? @"ProcName" : @"ProcText";
    NSTableCellView* cell = [tv makeViewWithIdentifier:cellId owner:self];
    if (!cell) {
        cell = [NSTableCellView new];
        cell.identifier = cellId;
        NSTextField* f = CULabel(@"", 12.5, NSFontWeightRegular, nil);
        [cell addSubview:f];
        cell.textField = f;
        NSLayoutXAxisAnchor* leading = cell.leadingAnchor;
        CGFloat offset = 2;
        if ([cellId isEqualToString:@"ProcName"]) {
            NSImageView* icon = [NSImageView new];
            icon.translatesAutoresizingMaskIntoConstraints = NO;
            [cell addSubview:icon];
            cell.imageView = icon;
            [NSLayoutConstraint activateConstraints:@[
                [icon.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:2],
                [icon.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
                [icon.widthAnchor constraintEqualToConstant:20],
                [icon.heightAnchor constraintEqualToConstant:20],
            ]];
            leading = icon.trailingAnchor;
            offset = 8;
        }
        [NSLayoutConstraint activateConstraints:@[
            [f.leadingAnchor constraintEqualToAnchor:leading constant:offset],
            [f.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-2],
            [f.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
        ]];
    }

    const auto& p = _processes[(size_t)row];
    if ([ident isEqualToString:@"name"]) {
        cell.textField.stringValue = CUStr(p.name);
        NSRunningApplication* app = [NSRunningApplication runningApplicationWithProcessIdentifier:p.pid];
        cell.imageView.image = app.icon ?: CUSymbol(@"gearshape", 14);
    } else if ([ident isEqualToString:@"pid"]) {
        cell.textField.stringValue = [NSString stringWithFormat:@"%d", p.pid];
        cell.textField.textColor = NSColor.secondaryLabelColor;
    } else if ([ident isEqualToString:@"mem"]) {
        cell.textField.stringValue = CUMemory(p.footprint);
        cell.textField.font = [NSFont monospacedDigitSystemFontOfSize:12.5 weight:NSFontWeightMedium];
        cell.textField.textColor = p.footprint > (2ULL << 30) ? NSColor.systemOrangeColor : NSColor.labelColor;
    } else {
        cell.textField.stringValue = p.uid == 0 ? @"root" : p.uid == getuid() ? NSUserName() : L(@"시스템");
        cell.textField.textColor = NSColor.secondaryLabelColor;
    }
    return cell;
}

- (void)tableViewSelectionDidChange:(NSNotification*)notification {
    _quitButton.enabled = _table.selectedRowIndexes.count > 0;
}

// ------------------------------------------------------------------ 동작

- (void)quitSelected:(id)sender {
    __block std::vector<broomservice::ProcessMemory> targets;
    NSMutableArray<NSString*>* names = [NSMutableArray array];
    NSMutableArray<NSString*>* refused = [NSMutableArray array];
    [_table.selectedRowIndexes enumerateIndexesUsingBlock:^(NSUInteger row, BOOL* stop) {
      if (row >= self->_processes.size()) return;
      const auto& p = self->_processes[row];
      if (p.uid != getuid() || p.pid == getpid()) {
          [refused addObject:CUStr(p.name)];
          return;
      }
      targets.push_back(p);
      [names addObject:CUStr(p.name)];
    }];
    if (refused.count && targets.empty()) {
        CUInfo(self.view.window, L(@"종료할 수 없는 프로세스입니다"),
               L(@"시스템 프로세스와 다른 사용자의 프로세스는 종료할 수 없습니다."));
        return;
    }
    NSString* message = [NSString stringWithFormat:L(@"%@\n\n저장하지 않은 작업은 사라질 수 있습니다."),
                                                   [names componentsJoinedByString:@", "]];
    if (!CUConfirm(self.view.window, L(@"선택한 프로세스를 종료할까요?"), message, L(@"종료"), nil)) return;

    for (const auto& p : targets) {
        NSRunningApplication* app = [NSRunningApplication runningApplicationWithProcessIdentifier:p.pid];
        if (app)
            [app terminate];  // 앱에는 정상 종료를 요청 (저장 확인 창이 뜰 수 있음)
        else
            kill(p.pid, SIGTERM);
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
      [self refreshProcesses];
      [self refreshStats];
    });
}

- (void)optimize:(id)sender {
    if (_optimizing) return;
    // purge 는 디스크 캐시 전체를 내보내는 무거운 커널 작업이라, 실행 중 몇 초간 coreaudiod 의
    // 실시간 오디오 스레드가 제때 버퍼를 채우지 못해 "지직" 소리(버퍼 언더런)가 날 수 있다.
    if (broomservice::isAudioPlaying() &&
        !CUConfirm(self.view.window, L(@"지금 소리가 재생 중입니다"),
                   L(@"메모리 최적화(purge)는 디스크 캐시 전체를 비우는 무거운 작업입니다. 실행되는 몇 초 동안 시스템이 잠깐 멈칫하면서 "
                   @"오디오 버퍼가 제때 채워지지 않아 스피커에서 \"지직\" 하는 소리가 날 수 있습니다. 스피커나 Mac에는 해가 없습니다.\n\n"
                   @"음악·영상을 잠시 멈춘 뒤 실행하는 것을 권장합니다."),
                   L(@"그래도 실행"), nil))
        return;
    _optimizing = YES;
    _optimizeButton.enabled = NO;
    [_spinner startAnimation:nil];
    _resultLabel.stringValue = L(@"관리자 암호를 입력하면 비활성 메모리와 디스크 캐시를 비웁니다…");

    auto before = std::make_shared<broomservice::MemoryStats>(broomservice::readMemoryStats());
    // purge는 관리자 권한이 필요하다. macOS 표준 인증 창을 통해 실행한다.
    NSTask* task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/osascript"];
    task.arguments = @[ @"-e", @"do shell script \"/usr/sbin/purge\" with administrator privileges" ];
    task.standardOutput = [NSPipe pipe];
    task.standardError = [NSPipe pipe];
    __weak MemoryViewController* weakSelf = self;
    task.terminationHandler = ^(NSTask* t) {
      int status = t.terminationStatus;
      dispatch_async(dispatch_get_main_queue(), ^{
        MemoryViewController* s = weakSelf;
        if (!s) return;
        s->_optimizing = NO;
        s->_optimizeButton.enabled = YES;
        [s->_spinner stopAnimation:nil];
        [s refreshStats];
        if (status != 0) {
            s->_resultLabel.stringValue = L(@"최적화가 취소되었습니다.");
            return;
        }
        const auto& after = s->_stats;
        uint64_t freed = after.free > before->free ? after.free - before->free : 0;
        s->_resultLabel.stringValue =
            [NSString stringWithFormat:L(@"완료: 여유 메모리 %@ → %@ (+%@). 캐시 %@ → %@"), CUMemory(before->free),
                                       CUMemory(after.free), CUMemory(freed), CUMemory(before->cached), CUMemory(after.cached)];
        s->_resultLabel.textColor = NSColor.systemGreenColor;
        [s refreshProcesses];
      });
    };
    NSError* error = nil;
    if (![task launchAndReturnError:&error]) {
        _optimizing = NO;
        _optimizeButton.enabled = YES;
        [_spinner stopAnimation:nil];
        _resultLabel.stringValue = error.localizedDescription ?: L(@"실행할 수 없습니다.");
    }
}

@end
