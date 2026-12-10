#import "IgnoreList.h"

#import "UIHelpers.h"

NSNotificationName const CUIgnoreListDidChangeNotification = @"CUIgnoreListDidChangeNotification";

namespace {
NSString* keyFor(NSString* path, NSString* place) { return [NSString stringWithFormat:@"%@\n%@", place, path]; }

NSString* tildePath(NSString* p) {
    NSString* home = NSHomeDirectory();
    return [p hasPrefix:home] ? [@"~" stringByAppendingString:[p substringFromIndex:home.length]] : p;
}
}  // namespace

@implementation CUIgnoreEntry
@end

@implementation CUIgnoreList {
    NSMutableArray<CUIgnoreEntry*>* _entries;
    NSMutableSet<NSString*>* _keys;
    NSURL* _fileURL;
}

+ (instancetype)shared {
    static CUIgnoreList* shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
      shared = [CUIgnoreList new];
    });
    return shared;
}

- (instancetype)init {
    if ((self = [super init])) {
        NSURL* support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory
                                                              inDomains:NSUserDomainMask]
                             .firstObject;
        NSURL* dir = [support URLByAppendingPathComponent:@"BroomService" isDirectory:YES];
        [NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil];
        _fileURL = [dir URLByAppendingPathComponent:@"ignore.json"];
        _entries = [NSMutableArray array];
        _keys = [NSMutableSet set];
        [self load];
    }
    return self;
}

- (NSArray<CUIgnoreEntry*>*)entries {
    return _entries;
}

- (void)load {
    NSData* data = [NSData dataWithContentsOfURL:_fileURL];
    if (!data) return;
    NSArray* list = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![list isKindOfClass:NSArray.class]) return;
    for (NSDictionary* d in list) {
        if (![d isKindOfClass:NSDictionary.class] || ![d[@"path"] isKindOfClass:NSString.class] ||
            ![d[@"place"] isKindOfClass:NSString.class])
            continue;
        CUIgnoreEntry* e = [CUIgnoreEntry new];
        e.path = d[@"path"];
        e.place = d[@"place"];
        e.date = [NSDate dateWithTimeIntervalSince1970:[d[@"date"] doubleValue]];
        if ([_keys containsObject:keyFor(e.path, e.place)]) continue;
        [_keys addObject:keyFor(e.path, e.place)];
        [_entries addObject:e];
    }
}

- (void)save {
    NSMutableArray* list = [NSMutableArray array];
    for (CUIgnoreEntry* e in _entries)
        [list addObject:@{@"path" : e.path, @"place" : e.place, @"date" : @(e.date.timeIntervalSince1970)}];
    NSData* data = [NSJSONSerialization dataWithJSONObject:list options:NSJSONWritingPrettyPrinted error:nil];
    [data writeToURL:_fileURL atomically:YES];
    [NSNotificationCenter.defaultCenter postNotificationName:CUIgnoreListDidChangeNotification object:self];
}

- (BOOL)containsPath:(NSString*)path place:(NSString*)place {
    return path.length && place.length && [_keys containsObject:keyFor(path, place)];
}

- (void)addPaths:(NSArray<NSString*>*)paths place:(NSString*)place {
    NSDate* now = [NSDate date];
    BOOL changed = NO;
    for (NSString* path in paths) {
        if (!path.length || [self containsPath:path place:place]) continue;
        CUIgnoreEntry* e = [CUIgnoreEntry new];
        e.path = path;
        e.place = place;
        e.date = now;
        [_entries insertObject:e atIndex:0];
        [_keys addObject:keyFor(path, place)];
        changed = YES;
    }
    if (changed) [self save];
}

- (void)removeEntries:(NSArray<CUIgnoreEntry*>*)entries {
    if (!entries.count) return;
    NSSet* remove = [NSSet setWithArray:entries];
    [_entries filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(CUIgnoreEntry* e, NSDictionary* b) {
                return ![remove containsObject:e];
              }]];
    for (CUIgnoreEntry* e in entries) [_keys removeObject:keyFor(e.path, e.place)];
    [self save];
}

@end

// ------------------------------------------------------------------ 무시 목록 창

@interface IgnoreListWindowController () <NSTableViewDataSource, NSTableViewDelegate>
@end

@implementation IgnoreListWindowController {
    NSTableView* _table;
    NSTextField* _summary;
    NSTextField* _emptyLabel;
    NSButton* _reveal;
    NSButton* _restore;
    NSDateFormatter* _dateFormatter;
    NSArray<CUIgnoreEntry*>* _rows;
}

+ (instancetype)shared {
    static IgnoreListWindowController* shared;
    if (!shared) shared = [IgnoreListWindowController new];
    return shared;
}

- (instancetype)init {
    NSWindow* w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 720, 460)
                                              styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                        NSWindowStyleMaskResizable
                                                backing:NSBackingStoreBuffered
                                                  defer:NO];
    w.title = L(@"무시 목록");
    w.releasedWhenClosed = NO;
    w.minSize = NSMakeSize(560, 320);
    if ((self = [super initWithWindow:w])) {
        _dateFormatter = CUDateFormatter(@"yMMMd");
        [self build];
        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(reload)
                                                   name:CUIgnoreListDidChangeNotification
                                                 object:nil];
        [self reload];
    }
    return self;
}

- (void)build {
    NSView* root = self.window.contentView;
    NSTextField* intro = CULabel(L(@"스캔 결과에서 무시하기로 한 항목입니다. 파일은 그대로 있고, 그 화면의 목록에만 나오지 않습니다. "
                                 @"고른 항목을 \"다시 보이기\"하면 다음 목록부터 다시 나옵니다."),
                                 12, NSFontWeightRegular, NSColor.secondaryLabelColor);
    intro.maximumNumberOfLines = 2;
    intro.lineBreakMode = NSLineBreakByWordWrapping;
    intro.translatesAutoresizingMaskIntoConstraints = NO;
    [intro setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                    forOrientation:NSLayoutConstraintOrientationHorizontal];

    _table = [NSTableView new];
    _table.style = NSTableViewStyleInset;
    _table.rowHeight = 40;
    _table.allowsMultipleSelection = YES;
    _table.dataSource = self;
    _table.delegate = self;
    _table.usesAlternatingRowBackgroundColors = NO;
    _table.columnAutoresizingStyle = NSTableViewFirstColumnOnlyAutoresizingStyle;
    for (NSArray* c in @[ @[ @"name", L(@"항목 · 위치"), @340 ], @[ @"place", L(@"무시한 화면"), @170 ], @[ @"date", L(@"무시한 날짜"), @120 ] ]) {
        NSTableColumn* col = [[NSTableColumn alloc] initWithIdentifier:c[0]];
        col.title = c[1];
        col.width = [c[2] doubleValue];
        col.minWidth = 80;
        [_table addTableColumn:col];
    }
    NSScrollView* scroll = [NSScrollView new];
    scroll.documentView = _table;
    scroll.hasVerticalScroller = YES;
    scroll.borderType = NSNoBorder;
    scroll.translatesAutoresizingMaskIntoConstraints = NO;

    _emptyLabel = CULabel(L(@"무시한 항목이 없습니다."), 13, NSFontWeightMedium, NSColor.secondaryLabelColor);
    _emptyLabel.translatesAutoresizingMaskIntoConstraints = NO;

    _summary = CULabel(@"", 12, NSFontWeightMedium, nil);
    _reveal = CUButton(L(@"Finder에서 보기"), self, @selector(reveal:));
    _restore = CUPrimaryButton(L(@"다시 보이기"), self, @selector(restore:));
    NSStackView* footer = CUHStack(@[ _summary, CUSpacer(), _reveal, _restore ], 10);

    for (NSView* v in @[ intro, scroll, _emptyLabel, footer ]) [root addSubview:v];
    [NSLayoutConstraint activateConstraints:@[
        [intro.topAnchor constraintEqualToAnchor:root.topAnchor constant:16],
        [intro.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:20],
        [intro.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-20],
        [scroll.topAnchor constraintEqualToAnchor:intro.bottomAnchor constant:12],
        [scroll.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:10],
        [scroll.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-10],
        [scroll.bottomAnchor constraintEqualToAnchor:footer.topAnchor constant:-12],
        [_emptyLabel.centerXAnchor constraintEqualToAnchor:scroll.centerXAnchor],
        [_emptyLabel.centerYAnchor constraintEqualToAnchor:scroll.centerYAnchor],
        [footer.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:20],
        [footer.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-20],
        [footer.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-16],
    ]];
}

- (void)showWindow:(id)sender {
    if (!self.window.isVisible) [self.window center];
    [self reload];
    [super showWindow:sender];
}

- (void)reload {
    _rows = CUIgnoreList.shared.entries.copy;
    [_table reloadData];
    _emptyLabel.hidden = _rows.count > 0;
    [self updateFooter];
}

- (void)updateFooter {
    NSUInteger sel = _table.selectedRowIndexes.count;
    _summary.stringValue = sel ? [NSString stringWithFormat:L(@"%lu개 중 %lu개 선택"), (unsigned long)_rows.count, (unsigned long)sel]
                               : [NSString stringWithFormat:L(@"%lu개 항목"), (unsigned long)_rows.count];
    _restore.enabled = sel > 0;
    _reveal.enabled = sel > 0;
}

- (NSArray<CUIgnoreEntry*>*)selectedEntries {
    NSMutableArray* out = [NSMutableArray array];
    [_table.selectedRowIndexes enumerateIndexesUsingBlock:^(NSUInteger r, BOOL* stop) {
      if (r < self->_rows.count) [out addObject:self->_rows[r]];
    }];
    return out;
}

- (void)reveal:(id)sender {
    NSMutableArray* paths = [NSMutableArray array];
    for (CUIgnoreEntry* e in [self selectedEntries])
        if ([NSFileManager.defaultManager fileExistsAtPath:e.path]) [paths addObject:e.path];
    if (paths.count) CURevealInFinder(paths);
}

- (void)restore:(id)sender {
    NSArray* entries = [self selectedEntries];
    [CUIgnoreList.shared removeEntries:entries];
    [_table deselectAll:nil];
    _summary.stringValue = [NSString stringWithFormat:L(@"%lu개 항목을 다시 보이게 했습니다."), (unsigned long)entries.count];
}

// ------------------------------------------------------------------ 표

- (NSInteger)numberOfRowsInTableView:(NSTableView*)tv {
    return (NSInteger)_rows.count;
}

- (void)tableViewSelectionDidChange:(NSNotification*)n {
    [self updateFooter];
}

- (NSView*)tableView:(NSTableView*)tv viewForTableColumn:(NSTableColumn*)column row:(NSInteger)row {
    CUIgnoreEntry* e = _rows[(NSUInteger)row];
    NSString* ident = column.identifier;
    NSTableCellView* cell = [tv makeViewWithIdentifier:ident owner:self];
    if (!cell) {
        cell = [NSTableCellView new];
        cell.identifier = ident;
        if ([ident isEqualToString:@"name"]) {
            NSImageView* icon = [NSImageView new];
            icon.translatesAutoresizingMaskIntoConstraints = NO;
            NSTextField* title = CULabel(@"", 13, NSFontWeightMedium, nil);
            title.lineBreakMode = NSLineBreakByTruncatingMiddle;
            NSTextField* detail = CULabel(@"", 11, NSFontWeightRegular, NSColor.secondaryLabelColor);
            detail.lineBreakMode = NSLineBreakByTruncatingMiddle;
            detail.tag = 1;
            for (NSView* v in @[ icon, title, detail ]) [cell addSubview:v];
            cell.imageView = icon;
            cell.textField = title;
            [NSLayoutConstraint activateConstraints:@[
                [icon.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:2],
                [icon.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
                [icon.widthAnchor constraintEqualToConstant:26],
                [icon.heightAnchor constraintEqualToConstant:26],
                [title.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:8],
                [title.trailingAnchor constraintLessThanOrEqualToAnchor:cell.trailingAnchor],
                [title.bottomAnchor constraintEqualToAnchor:cell.centerYAnchor constant:1],
                [detail.leadingAnchor constraintEqualToAnchor:title.leadingAnchor],
                [detail.trailingAnchor constraintLessThanOrEqualToAnchor:cell.trailingAnchor],
                [detail.topAnchor constraintEqualToAnchor:cell.centerYAnchor constant:2],
            ]];
        } else {
            NSTextField* f = CULabel(@"", 12, NSFontWeightRegular, NSColor.secondaryLabelColor);
            f.lineBreakMode = NSLineBreakByTruncatingTail;
            [cell addSubview:f];
            cell.textField = f;
            [NSLayoutConstraint activateConstraints:@[
                [f.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:4],
                [f.trailingAnchor constraintLessThanOrEqualToAnchor:cell.trailingAnchor constant:-4],
                [f.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
            ]];
        }
    }
    if ([ident isEqualToString:@"name"]) {
        BOOL exists = [NSFileManager.defaultManager fileExistsAtPath:e.path];
        cell.textField.stringValue = e.path.lastPathComponent;
        NSTextField* detail = [cell viewWithTag:1];
        detail.stringValue = exists ? tildePath(e.path.stringByDeletingLastPathComponent)
                                    : [tildePath(e.path.stringByDeletingLastPathComponent) stringByAppendingString:L(@" · 지금은 없음")];
        cell.imageView.image = exists ? [NSWorkspace.sharedWorkspace iconForFile:e.path] : CUSymbol(@"doc", 20);
    } else if ([ident isEqualToString:@"place"]) {
        NSMutableArray* parts = [NSMutableArray array];
        for (NSString* part in [e.place componentsSeparatedByString:@" › "]) [parts addObject:L(part)];
        cell.textField.stringValue = [parts componentsJoinedByString:@" › "];
    } else {
        cell.textField.stringValue = [_dateFormatter stringFromDate:e.date];
    }
    return cell;
}

@end
