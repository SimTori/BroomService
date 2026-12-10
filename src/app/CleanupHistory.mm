#import "CleanupHistory.h"

#include <sys/stat.h>

NSNotificationName const CUHistoryDidChangeNotification = @"CUHistoryDidChangeNotification";

static const NSUInteger kMaxEntries = 500;

static BOOL existsNoFollow(NSString* path) {
    struct stat st;
    return path.length && lstat(path.fileSystemRepresentation, &st) == 0;
}

@implementation CUHistoryItem
@end

@implementation CUHistoryEntry
@end

@implementation CUHistory {
    NSMutableArray<CUHistoryEntry*>* _entries;
    NSURL* _fileURL;
}

+ (instancetype)shared {
    static CUHistory* shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
      shared = [CUHistory new];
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
        _fileURL = [dir URLByAppendingPathComponent:@"history.json"];
        _entries = [NSMutableArray array];
        [self load];
    }
    return self;
}

- (NSArray<CUHistoryEntry*>*)entries {
    return _entries;
}

// ------------------------------------------------------------------ 저장

- (void)load {
    NSData* data = [NSData dataWithContentsOfURL:_fileURL];
    if (!data) return;
    NSArray* list = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![list isKindOfClass:NSArray.class]) return;
    for (NSDictionary* e in list) {
        if (![e isKindOfClass:NSDictionary.class]) continue;
        CUHistoryEntry* entry = [CUHistoryEntry new];
        entry.identifier = e[@"id"] ?: NSUUID.UUID.UUIDString;
        entry.date = [NSDate dateWithTimeIntervalSince1970:[e[@"date"] doubleValue]];
        entry.source = e[@"source"] ?: @"";
        entry.items = [NSMutableArray array];
        for (NSDictionary* i in e[@"items"]) {
            CUHistoryItem* item = [CUHistoryItem new];
            item.originalPath = i[@"original"];
            item.trashedPath = i[@"trashed"];
            item.bytes = [i[@"bytes"] unsignedLongLongValue];
            if (item.originalPath && item.trashedPath) [entry.items addObject:item];
        }
        if (entry.items.count) [_entries addObject:entry];
    }
}

- (void)save {
    NSMutableArray* list = [NSMutableArray array];
    for (CUHistoryEntry* e in _entries) {
        NSMutableArray* items = [NSMutableArray array];
        for (CUHistoryItem* i in e.items) {
            [items addObject:@{@"original" : i.originalPath, @"trashed" : i.trashedPath, @"bytes" : @(i.bytes)}];
        }
        [list addObject:@{@"id" : e.identifier, @"date" : @(e.date.timeIntervalSince1970), @"source" : e.source, @"items" : items}];
    }
    NSData* data = [NSJSONSerialization dataWithJSONObject:list options:NSJSONWritingPrettyPrinted error:nil];
    [data writeToURL:_fileURL atomically:YES];
    [NSNotificationCenter.defaultCenter postNotificationName:CUHistoryDidChangeNotification object:self];
}

// ------------------------------------------------------------------ 기록

- (void)recordSource:(NSString*)source moved:(NSDictionary<NSURL*, NSURL*>*)moved sizes:(NSDictionary<NSString*, NSNumber*>*)sizes {
    if (moved.count == 0) return;
    CUHistoryEntry* entry = [CUHistoryEntry new];
    entry.identifier = NSUUID.UUID.UUIDString;
    entry.date = [NSDate date];
    entry.source = source ?: @"";
    entry.items = [NSMutableArray array];
    for (NSURL* original in moved) {
        CUHistoryItem* item = [CUHistoryItem new];
        item.originalPath = original.path;
        item.trashedPath = moved[original].path;
        item.bytes = [sizes[original.path] unsignedLongLongValue];
        [entry.items addObject:item];
    }
    [entry.items sortUsingComparator:^NSComparisonResult(CUHistoryItem* a, CUHistoryItem* b) {
      return a.bytes > b.bytes ? NSOrderedAscending : a.bytes < b.bytes ? NSOrderedDescending : NSOrderedSame;
    }];
    [_entries insertObject:entry atIndex:0];
    while (_entries.count > kMaxEntries) [_entries removeLastObject];
    [self save];
}

+ (CUHistoryItemState)stateOfItem:(CUHistoryItem*)item {
    if (existsNoFollow(item.trashedPath)) return CUHistoryItemInTrash;
    if (existsNoFollow(item.originalPath)) return CUHistoryItemBackInPlace;
    return CUHistoryItemGone;
}

- (void)forgetItems:(NSArray<CUHistoryItem*>*)items {
    NSSet* forget = [NSSet setWithArray:items];
    for (CUHistoryEntry* e in _entries)
        [e.items filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(CUHistoryItem* i, NSDictionary* b) {
                   return ![forget containsObject:i];
                 }]];
    [_entries filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(CUHistoryEntry* e, NSDictionary* b) {
                return e.items.count > 0;
              }]];
    [self save];
}

@end
