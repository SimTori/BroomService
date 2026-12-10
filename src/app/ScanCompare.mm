#import "ScanCompare.h"

#include <CommonCrypto/CommonDigest.h>

#include <functional>

#include "DiskScanner.hpp"
#import "UIHelpers.h"

namespace {
NSURL* compareDir() {
    NSURL* support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL* dir = [support URLByAppendingPathComponent:@"BroomService/compare" isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

id readJSON(NSURL* url) {
    NSData* data = [NSData dataWithContentsOfURL:url];
    return data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
}

void writeJSON(NSURL* url, id obj) {
    NSData* data = [NSJSONSerialization dataWithJSONObject:obj options:0 error:nil];
    [data writeToURL:url atomically:YES];
}

NSString* compareDate(NSDate* d) {
    return [CUDateFormatter(@"MMMd") stringFromDate:d];
}

// 디스크 스냅숏에 남길 범위: 1 MB 이상, 위치 아래 4단계까지, 최대 2만 개
constexpr uint64_t kMinBytes = 1 << 20;
constexpr int kMaxDepth = 4;
constexpr size_t kMaxEntries = 20000;
}  // namespace

NSString* CUDeltaText(int64_t delta) {
    if (llabs(delta) < (int64_t)kMinBytes) return nil;
    return [NSString stringWithFormat:@"%@%@", delta > 0 ? @"+" : @"−", CUBytes((uint64_t)llabs(delta))];
}

NSString* CUCompareTotals(NSString* key, NSUInteger count, uint64_t bytes) {
    NSURL* url = [compareDir() URLByAppendingPathComponent:@"totals.json"];
    NSMutableDictionary* all = [readJSON(url) mutableCopy];
    if (![all isKindOfClass:NSMutableDictionary.class]) all = [NSMutableDictionary dictionary];

    NSString* text = nil;
    NSDictionary* prev = all[key];
    if ([prev isKindOfClass:NSDictionary.class] && [prev[@"date"] isKindOfClass:NSNumber.class]) {
        NSDate* date = [NSDate dateWithTimeIntervalSince1970:[prev[@"date"] doubleValue]];
        int64_t dBytes = (int64_t)bytes - [prev[@"bytes"] longLongValue];
        NSInteger dCount = (NSInteger)count - [prev[@"count"] integerValue];
        NSMutableArray* parts = [NSMutableArray array];
        if (NSString* b = CUDeltaText(dBytes)) [parts addObject:b];
        if (dCount != 0) [parts addObject:[NSString stringWithFormat:L(@"항목 %@%ld개"), dCount > 0 ? @"+" : @"−", labs(dCount)]];
        text = parts.count ? [NSString stringWithFormat:L(@"지난 스캔(%@)보다 %@"), compareDate(date), [parts componentsJoinedByString:@" · "]]
                           : [NSString stringWithFormat:L(@"지난 스캔(%@)과 같음"), compareDate(date)];
    }
    all[key] = @{@"date" : @(NSDate.date.timeIntervalSince1970), @"count" : @(count), @"bytes" : @(bytes)};
    writeJSON(url, all);
    return text;
}

@implementation CUDiskSnapshot {
    NSDictionary<NSString*, NSNumber*>* _sizes;
    NSSet<NSString*>* _expanded;
}

- (instancetype)initWithJSON:(NSDictionary*)d {
    if (![d isKindOfClass:NSDictionary.class] || ![d[@"sizes"] isKindOfClass:NSDictionary.class]) return nil;
    if ((self = [super init])) {
        _date = [NSDate dateWithTimeIntervalSince1970:[d[@"date"] doubleValue]];
        _total = [d[@"total"] unsignedLongLongValue];
        _sizes = d[@"sizes"];
        _expanded = [NSSet setWithArray:[d[@"expanded"] isKindOfClass:NSArray.class] ? d[@"expanded"] : @[]];
    }
    return self;
}

- (int64_t)sizeForPath:(NSString*)path {
    NSNumber* n = _sizes[path];
    return n ? n.longLongValue : -1;
}

- (BOOL)recordedChildrenOf:(NSString*)path {
    return [_expanded containsObject:path];
}

@end

CUDiskSnapshot* CUDiskSnapshotSwap(NSString* rootPath, const broomservice::DiskNode* root) {
    // 위치마다 파일 하나 (경로의 해시로 이름)
    const char* s = rootPath.UTF8String;
    unsigned char md[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(s, (CC_LONG)strlen(s), md);
    NSMutableString* name = [NSMutableString stringWithString:@"disk-"];
    for (int i = 0; i < 8; ++i) [name appendFormat:@"%02x", md[i]];
    NSURL* url = [compareDir() URLByAppendingPathComponent:[name stringByAppendingPathExtension:@"json"]];

    CUDiskSnapshot* prev = [[CUDiskSnapshot alloc] initWithJSON:readJSON(url)];

    NSMutableDictionary* sizes = [NSMutableDictionary dictionary];
    NSMutableArray* expanded = [NSMutableArray array];
    std::function<void(const broomservice::DiskNode*, int)> walk = [&](const broomservice::DiskNode* n, int depth) {
        if (sizes.count >= kMaxEntries) return;
        NSString* p = CUStr(n->path());
        sizes[p] = @(n->size);
        if (!n->isDir || depth >= kMaxDepth) return;
        [expanded addObject:p];
        for (const auto& c : n->children)
            if (!c->isAggregate && c->size >= kMinBytes) walk(c.get(), depth + 1);
    };
    walk(root, 0);
    writeJSON(url, @{@"root" : rootPath, @"date" : @(NSDate.date.timeIntervalSince1970), @"total" : @(root->size),
                     @"sizes" : sizes, @"expanded" : expanded});
    return prev;
}
