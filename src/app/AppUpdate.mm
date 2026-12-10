#import "AppUpdate.h"

namespace {
NSString* const kAutoCheckKey = @"update.autoCheck";
NSString* const kLastCheckKey = @"update.lastCheck";
NSString* const kSkippedKey = @"update.skippedVersion";

NSString* currentVersion() {
    return [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"0";
}

NSString* repository() {
    return [NSBundle.mainBundle objectForInfoDictionaryKey:@"BSUpdateRepository"];
}

NSString* stripV(NSString* v) {
    return [v hasPrefix:@"v"] || [v hasPrefix:@"V"] ? [v substringFromIndex:1] : v;
}

struct Release {
    NSString* version;
    NSString* pageURL;
    NSString* notes;
    NSDate* published;
};

void showAlert(NSAlert* alert) {
    [NSApp activateIgnoringOtherApps:YES];
    [alert runModal];
}

void showError(NSString* message) {
    NSAlert* alert = [NSAlert new];
    alert.messageText = @"업데이트를 확인하지 못했습니다";
    alert.informativeText = message;
    showAlert(alert);
}

void showNewVersion(const Release& r, BOOL automatic) {
    NSDateFormatter* f = [NSDateFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"ko_KR"];
    f.dateFormat = @"yyyy년 M월 d일";
    NSAlert* alert = [NSAlert new];
    alert.messageText = [NSString stringWithFormat:@"BroomService %@이 나왔습니다", r.version];
    alert.informativeText = [NSString stringWithFormat:@"지금 쓰는 버전은 %@입니다.%@\n\n"
                                                       @"릴리스 페이지에서 내려받아 직접 설치하세요. BroomService가 대신 내려받거나 설치하지 않습니다.",
                                                       currentVersion(),
                                                       r.published ? [NSString stringWithFormat:@" (%@ 배포)", [f stringFromDate:r.published]] : @""];
    if (r.notes.length) {
        NSScrollView* scroll = [NSTextView scrollableTextView];
        scroll.frame = NSMakeRect(0, 0, 440, 160);
        NSTextView* text = scroll.documentView;
        text.string = r.notes;
        text.editable = NO;
        text.font = [NSFont systemFontOfSize:12];
        alert.accessoryView = scroll;
    }
    [alert addButtonWithTitle:@"릴리스 페이지 열기"];
    [alert addButtonWithTitle:@"나중에"];
    if (automatic) [alert addButtonWithTitle:@"이 버전 건너뛰기"];
    [NSApp activateIgnoringOtherApps:YES];
    NSModalResponse resp = [alert runModal];
    if (resp == NSAlertFirstButtonReturn && r.pageURL)
        [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:r.pageURL]];
    else if (resp == NSAlertThirdButtonReturn)
        [NSUserDefaults.standardUserDefaults setObject:r.version forKey:kSkippedKey];
}

// 최신 릴리스를 가져온다. completion은 메인 스레드에서 (release, 오류 메시지) 중 하나로 불린다.
void fetchLatest(void (^completion)(const Release* release, NSString* error)) {
    NSString* repo = repository();
    if (!repo.length) {
        completion(nullptr, @"확인할 GitHub 저장소가 설정되어 있지 않습니다.");
        return;
    }
    NSURL* url = [NSURL URLWithString:[NSString stringWithFormat:@"https://api.github.com/repos/%@/releases/latest", repo]];
    NSMutableURLRequest* req = [NSMutableURLRequest requestWithURL:url];
    req.timeoutInterval = 15;
    [req setValue:@"application/vnd.github+json" forHTTPHeaderField:@"Accept"];
    [req setValue:[NSString stringWithFormat:@"BroomService/%@", currentVersion()] forHTTPHeaderField:@"User-Agent"];
    NSURLSession* session = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration];
    [[session dataTaskWithRequest:req
                completionHandler:^(NSData* data, NSURLResponse* response, NSError* error) {
                  __block Release release{};
                  NSString* message = nil;
                  NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse*)response).statusCode : 0;
                  NSDictionary* json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
                  if (error) {
                      message = [NSString stringWithFormat:@"인터넷 연결을 확인하세요.\n(%@)", error.localizedDescription];
                  } else if (status == 404) {
                      message = @"아직 GitHub에 배포된 버전이 없습니다.";
                  } else if (status == 403 || status == 429) {
                      message = @"GitHub 요청 한도에 걸렸습니다. 잠시 뒤 다시 확인하세요.";
                  } else if (status != 200 || ![json isKindOfClass:NSDictionary.class] ||
                             ![json[@"tag_name"] isKindOfClass:NSString.class]) {
                      message = [NSString stringWithFormat:@"GitHub에서 알 수 없는 응답을 받았습니다 (HTTP %ld).", (long)status];
                  } else {
                      release.version = stripV(json[@"tag_name"]);
                      release.pageURL = [json[@"html_url"] isKindOfClass:NSString.class] ? json[@"html_url"] : nil;
                      release.notes = [json[@"body"] isKindOfClass:NSString.class] ? json[@"body"] : nil;
                      if ([json[@"published_at"] isKindOfClass:NSString.class])
                          release.published = [[NSISO8601DateFormatter new] dateFromString:json[@"published_at"]];
                  }
                  dispatch_async(dispatch_get_main_queue(), ^{
                    completion(message ? nullptr : &release, message);
                  });
                }] resume];
    [session finishTasksAndInvalidate];
}
}  // namespace

NSComparisonResult CUCompareVersions(NSString* a, NSString* b) {
    NSArray<NSString*>* pa = [stripV(a) componentsSeparatedByString:@"."];
    NSArray<NSString*>* pb = [stripV(b) componentsSeparatedByString:@"."];
    NSUInteger n = MAX(pa.count, pb.count);
    for (NSUInteger i = 0; i < n; ++i) {
        NSInteger x = i < pa.count ? pa[i].integerValue : 0;
        NSInteger y = i < pb.count ? pb[i].integerValue : 0;
        if (x != y) return x < y ? NSOrderedAscending : NSOrderedDescending;
    }
    return NSOrderedSame;
}

BOOL CUUpdateAutoCheckEnabled(void) {
    return [NSUserDefaults.standardUserDefaults boolForKey:kAutoCheckKey];
}

void CUSetUpdateAutoCheckEnabled(BOOL enabled) {
    [NSUserDefaults.standardUserDefaults setBool:enabled forKey:kAutoCheckKey];
}

void CUCheckForUpdateNow(void) {
    fetchLatest(^(const Release* r, NSString* error) {
      [NSUserDefaults.standardUserDefaults setObject:[NSDate date] forKey:kLastCheckKey];
      if (!r) {
          showError(error);
          return;
      }
      if (CUCompareVersions(r->version, currentVersion()) == NSOrderedDescending) {
          showNewVersion(*r, NO);
          return;
      }
      NSAlert* alert = [NSAlert new];
      alert.messageText = @"최신 버전입니다";
      alert.informativeText = [NSString stringWithFormat:@"지금 쓰는 BroomService %@이 GitHub에 배포된 최신 버전입니다.", currentVersion()];
      showAlert(alert);
    });
}

void CUCheckForUpdateAtLaunch(void) {
    if (!CUUpdateAutoCheckEnabled()) return;
    NSDate* last = [NSUserDefaults.standardUserDefaults objectForKey:kLastCheckKey];
    if (last && -last.timeIntervalSinceNow < 24 * 3600) return;
    fetchLatest(^(const Release* r, NSString* error) {
      if (!r) return;  // 자동 확인에서는 오류를 알리지 않는다 (다음에 다시 확인)
      [NSUserDefaults.standardUserDefaults setObject:[NSDate date] forKey:kLastCheckKey];
      if (CUCompareVersions(r->version, currentVersion()) != NSOrderedDescending) return;
      if ([r->version isEqualToString:[NSUserDefaults.standardUserDefaults stringForKey:kSkippedKey]]) return;
      showNewVersion(*r, YES);
    });
}
