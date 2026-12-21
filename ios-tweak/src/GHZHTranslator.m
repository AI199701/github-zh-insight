#import "GHZHTranslator.h"
#import "GHZHDict.h"

static NSString * const kGHZHDefaultsKey = @"com.ai199701.ghzh.settings.v1";

@implementation GHZHConfig

+ (instancetype)shared {
    static GHZHConfig *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        inst = [[GHZHConfig alloc] init];
        [inst load];
    });
    return inst;
}

- (void)load {
    NSDictionary *d = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kGHZHDefaultsKey];
    self.enabled = d[@"enabled"] ? [d[@"enabled"] boolValue] : YES;
    self.enableUI = d[@"enableUI"] ? [d[@"enableUI"] boolValue] : YES;
    self.enableWebView = d[@"enableWebView"] ? [d[@"enableWebView"] boolValue] : YES;
    self.enableAutoTranslate = d[@"enableAutoTranslate"] ? [d[@"enableAutoTranslate"] boolValue] : YES;
    self.bilingualMode = d[@"bilingualMode"] ? [d[@"bilingualMode"] boolValue] : NO;
    self.showFloatingButton = d[@"showFloatingButton"] ? [d[@"showFloatingButton"] boolValue] : YES;
    self.engine = [d[@"engine"] isKindOfClass:[NSString class]] ? d[@"engine"] : @"free";
    self.llmBaseUrl = [d[@"llmBaseUrl"] isKindOfClass:[NSString class]] ? d[@"llmBaseUrl"] : @"https://api.deepseek.com/v1";
    self.llmApiKey = [d[@"llmApiKey"] isKindOfClass:[NSString class]] ? d[@"llmApiKey"] : @"";
    self.llmModel = [d[@"llmModel"] isKindOfClass:[NSString class]] ? d[@"llmModel"] : @"deepseek-chat";
}

- (void)save {
    NSDictionary *d = @{
        @"enabled": @(self.enabled),
        @"enableUI": @(self.enableUI),
        @"enableWebView": @(self.enableWebView),
        @"enableAutoTranslate": @(self.enableAutoTranslate),
        @"bilingualMode": @(self.bilingualMode),
        @"showFloatingButton": @(self.showFloatingButton),
        @"engine": self.engine ?: @"free",
        @"llmBaseUrl": self.llmBaseUrl ?: @"https://api.deepseek.com/v1",
        @"llmApiKey": self.llmApiKey ?: @"",
        @"llmModel": self.llmModel ?: @"deepseek-chat"
    };
    [[NSUserDefaults standardUserDefaults] setObject:d forKey:kGHZHDefaultsKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

@end

@interface GHZHTranslator ()
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *cache;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableArray<GHZHTranslateCallback> *> *inflight;
@property (nonatomic, strong) NSMutableArray<NSString *> *pendingQueue;
@property (nonatomic, strong) dispatch_queue_t syncQueue;
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, assign) BOOL flushScheduled;
@property (nonatomic, assign) BOOL saveScheduled;
@property (nonatomic, assign) NSUInteger statRequests;
@property (nonatomic, assign) NSUInteger statSuccesses;
@property (nonatomic, assign) NSUInteger statFailures;
@end

@implementation GHZHTranslator

+ (instancetype)shared {
    static GHZHTranslator *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        inst = [[GHZHTranslator alloc] init];
    });
    return inst;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _syncQueue = dispatch_queue_create("com.ai199701.ghzh.translator", DISPATCH_QUEUE_SERIAL);
        _cache = [NSMutableDictionary dictionary];
        _inflight = [NSMutableDictionary dictionary];
        _pendingQueue = [NSMutableArray array];

        NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration defaultSessionConfiguration];
        cfg.timeoutIntervalForRequest = 12.0;
        cfg.timeoutIntervalForResource = 20.0;
        cfg.HTTPMaximumConnectionsPerHost = 4;
        _session = [NSURLSession sessionWithConfiguration:cfg];

        [self loadCacheFromDisk];
    }
    return self;
}

- (NSString *)cacheFilePath {
    NSArray<NSString *> *paths = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES);
    NSString *dir = paths.firstObject ?: NSTemporaryDirectory();
    return [dir stringByAppendingPathComponent:@"GHZHInsightCache.json"];
}

- (void)loadCacheFromDisk {
    dispatch_async(self.syncQueue, ^{
        NSData *data = [NSData dataWithContentsOfFile:[self cacheFilePath]];
        if (!data) return;
        id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if ([obj isKindOfClass:[NSDictionary class]]) {
            [self.cache addEntriesFromDictionary:obj];
        }
    });
}

- (void)scheduleSaveCache {
    if (self.saveScheduled) return;
    self.saveScheduled = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)), self.syncQueue, ^{
        self.saveScheduled = NO;
        // 限制最大缓存条目数，避免长期使用内存过大
        if (self.cache.count > 6000) {
            NSArray *keys = [self.cache.allKeys subarrayWithRange:NSMakeRange(0, 1500)];
            [self.cache removeObjectsForKeys:keys];
        }
        NSData *data = [NSJSONSerialization dataWithJSONObject:self.cache options:0 error:nil];
        if (data) {
            [data writeToFile:[self cacheFilePath] atomically:YES];
        }
    });
}

- (nullable NSString *)cachedTranslationFor:(NSString *)text {
    if (!text) return nil;
    NSString *clean = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (clean.length == 0) return nil;
    NSString *dictHit = [GHZHDict translateExactOrPattern:clean];
    if (dictHit) return dictHit;

    __block NSString *hit = nil;
    dispatch_sync(self.syncQueue, ^{
        hit = self.cache[clean];
    });
    return hit;
}

- (NSUInteger)cacheCount {
    __block NSUInteger count = 0;
    dispatch_sync(self.syncQueue, ^{
        count = self.cache.count;
    });
    return count;
}

- (NSString *)statsSummary {
    __block NSString *s = nil;
    dispatch_sync(self.syncQueue, ^{
        s = [NSString stringWithFormat:@"缓存=%lu 在线请求=%lu 成功=%lu 失败=%lu",
             (unsigned long)self.cache.count,
             (unsigned long)self.statRequests,
             (unsigned long)self.statSuccesses,
             (unsigned long)self.statFailures];
    });
    return s ?: @"";
}

- (void)clearCache {
    dispatch_async(self.syncQueue, ^{
        [self.cache removeAllObjects];
        [[NSFileManager defaultManager] removeItemAtPath:[self cacheFilePath] error:nil];
    });
}

- (void)translateText:(NSString *)text completion:(GHZHTranslateCallback)completion {
    if (!text || !completion) return;
    NSString *clean = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (clean.length == 0) {
        completion(nil);
        return;
    }

    NSString *dictHit = [GHZHDict translateExactOrPattern:clean];
    if (dictHit) {
        completion(dictHit);
        return;
    }

    dispatch_async(self.syncQueue, ^{
        NSString *cached = self.cache[clean];
        if (cached) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(cached);
            });
            return;
        }

        NSMutableArray<GHZHTranslateCallback> *callbacks = self.inflight[clean];
        if (callbacks) {
            [callbacks addObject:[completion copy]];
            return;
        }

        self.inflight[clean] = [NSMutableArray arrayWithObject:[completion copy]];
        [self.pendingQueue addObject:clean];
        [self scheduleFlush];
    });
}

- (void)translateBatch:(NSArray<NSString *> *)texts completion:(void (^)(NSArray<NSString *> *))completion {
    if (!texts || texts.count == 0) {
        if (completion) completion(@[]);
        return;
    }
    NSMutableArray<NSString *> *results = [NSMutableArray arrayWithCapacity:texts.count];
    for (NSString *t in texts) [results addObject:t ?: @""];

    dispatch_group_t group = dispatch_group_create();
    for (NSUInteger i = 0; i < texts.count; i++) {
        NSString *t = texts[i];
        dispatch_group_enter(group);
        [self translateText:t completion:^(NSString * _Nullable translated) {
            @synchronized (results) {
                if (translated.length > 0) results[i] = translated;
            }
            dispatch_group_leave(group);
        }];
    }
    dispatch_group_notify(group, dispatch_get_main_queue(), ^{
        if (completion) completion([results copy]);
    });
}

- (void)scheduleFlush {
    if (self.flushScheduled) return;
    self.flushScheduled = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)), self.syncQueue, ^{
        self.flushScheduled = NO;
        [self flushBatch];
    });
}

- (void)flushBatch {
    if (self.pendingQueue.count == 0) return;
    NSUInteger batchSize = MIN((NSUInteger)8, self.pendingQueue.count);
    NSMutableArray<NSString *> *batch = [NSMutableArray arrayWithCapacity:batchSize];
    NSUInteger totalLen = 0;
    while (self.pendingQueue.count > 0 && batch.count < 8) {
        NSString *item = self.pendingQueue.firstObject;
        if (batch.count > 0 && totalLen + item.length > 1300) break;
        [self.pendingQueue removeObjectAtIndex:0];
        [batch addObject:item];
        totalLen += item.length;
    }
    if (self.pendingQueue.count > 0) {
        [self scheduleFlush];
    }

    GHZHConfig *cfg = [GHZHConfig shared];
    if ([cfg.engine isEqualToString:@"llm"] && cfg.llmApiKey.length > 0) {
        [self requestLLMForBatch:batch completion:^(NSArray<NSString *> * _Nullable translated) {
            if (translated && translated.count == batch.count) {
                [self finishBatch:batch results:translated];
            } else {
                [self requestFreeChainForBatch:batch];
            }
        }];
    } else {
        [self requestFreeChainForBatch:batch];
    }
}

- (void)finishBatch:(NSArray<NSString *> *)originals results:(NSArray<NSString *> *)results {
    dispatch_async(self.syncQueue, ^{
        BOOL changed = NO;
        self.statRequests += originals.count;
        for (NSUInteger i = 0; i < originals.count; i++) {
            NSString *orig = originals[i];
            NSString *tr = (i < results.count) ? results[i] : nil;
            if (tr.length > 0 && ![tr isEqualToString:orig]) {
                self.cache[orig] = tr;
                self.statSuccesses++;
                changed = YES;
            } else {
                self.statFailures++;
            }
            NSArray<GHZHTranslateCallback> *cbs = [self.inflight[orig] copy];
            [self.inflight removeObjectForKey:orig];
            if (cbs.count > 0) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    for (GHZHTranslateCallback cb in cbs) cb(tr);
                });
            }
        }
        if (changed) [self scheduleSaveCache];
    });
}

#pragma mark - 三重免费翻译容灾链

- (void)requestFreeChainForBatch:(NSArray<NSString *> *)batch {
    // 1) clients5.google.com 原生多 q= 数组批量接口
    NSURLComponents *comps = [NSURLComponents componentsWithString:@"https://clients5.google.com/translate_a/t"];
    NSMutableArray<NSURLQueryItem *> *qItems = [NSMutableArray arrayWithObjects:
        [NSURLQueryItem queryItemWithName:@"client" value:@"dict-chrome-ex"],
        [NSURLQueryItem queryItemWithName:@"sl" value:@"en"],
        [NSURLQueryItem queryItemWithName:@"tl" value:@"zh-CN"],
        nil];
    for (NSString *s in batch) {
        NSString *clipped = s.length > 1000 ? [s substringToIndex:1000] : s;
        [qItems addObject:[NSURLQueryItem queryItemWithName:@"q" value:clipped]];
    }
    comps.queryItems = qItems;
    NSURL *url = comps.URL;
    if (!url) {
        [self fallbackSingleForBatch:batch];
        return;
    }

    [[self.session dataTaskWithURL:url completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
        if (!error && http.statusCode == 200 && data) {
            id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if ([obj isKindOfClass:[NSArray class]] && [(NSArray *)obj count] == batch.count) {
                NSMutableArray<NSString *> *out = [NSMutableArray arrayWithCapacity:batch.count];
                for (id elem in (NSArray *)obj) {
                    if ([elem isKindOfClass:[NSString class]]) {
                        [out addObject:[(NSString *)elem stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]];
                    } else if ([elem isKindOfClass:[NSArray class]] && [(NSArray *)elem count] > 0 && [[(NSArray *)elem firstObject] isKindOfClass:[NSString class]]) {
                        [out addObject:[[(NSArray *)elem firstObject] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]];
                    } else {
                        [out addObject:@""];
                    }
                }
                [self finishBatch:batch results:out];
                return;
            }
        }
        [self fallbackSingleForBatch:batch];
    }] resume];
}

- (void)fallbackSingleForBatch:(NSArray<NSString *> *)batch {
    // 2) 回退 translate.googleapis.com -> 3) 回退 MyMemory
    NSMutableArray<NSString *> *out = [NSMutableArray arrayWithCapacity:batch.count];
    for (NSUInteger i = 0; i < batch.count; i++) [out addObject:@""];

    dispatch_group_t g = dispatch_group_create();
    for (NSUInteger i = 0; i < batch.count; i++) {
        NSString *text = batch[i];
        dispatch_group_enter(g);
        [self requestGoogleSingle:text completion:^(NSString * _Nullable tr) {
            if (tr.length > 0) {
                @synchronized (out) { out[i] = tr; }
                dispatch_group_leave(g);
            } else {
                [self requestMyMemory:text completion:^(NSString * _Nullable tr2) {
                    if (tr2.length > 0) {
                        @synchronized (out) { out[i] = tr2; }
                    }
                    dispatch_group_leave(g);
                }];
            }
        }];
    }
    dispatch_group_notify(g, self.syncQueue, ^{
        [self finishBatch:batch results:out];
    });
}

- (void)requestGoogleSingle:(NSString *)text completion:(GHZHTranslateCallback)completion {
    NSURLComponents *comps = [NSURLComponents componentsWithString:@"https://translate.googleapis.com/translate_a/single"];
    NSString *clipped = text.length > 1200 ? [text substringToIndex:1200] : text;
    comps.queryItems = @[
        [NSURLQueryItem queryItemWithName:@"client" value:@"gtx"],
        [NSURLQueryItem queryItemWithName:@"sl" value:@"en"],
        [NSURLQueryItem queryItemWithName:@"tl" value:@"zh-CN"],
        [NSURLQueryItem queryItemWithName:@"dt" value:@"t"],
        [NSURLQueryItem queryItemWithName:@"q" value:clipped]
    ];
    if (!comps.URL) { completion(nil); return; }
    [[self.session dataTaskWithURL:comps.URL completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
        if (!error && http.statusCode == 200 && data) {
            id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if ([obj isKindOfClass:[NSArray class]] && [(NSArray *)obj count] > 0 && [[(NSArray *)obj firstObject] isKindOfClass:[NSArray class]]) {
                NSMutableString *joined = [NSMutableString string];
                for (id seg in (NSArray *)[(NSArray *)obj firstObject]) {
                    if ([seg isKindOfClass:[NSArray class]] && [(NSArray *)seg count] > 0 && [[(NSArray *)seg firstObject] isKindOfClass:[NSString class]]) {
                        [joined appendString:[(NSArray *)seg firstObject]];
                    }
                }
                if (joined.length > 0) {
                    completion([joined stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]);
                    return;
                }
            }
        }
        completion(nil);
    }] resume];
}

- (void)requestMyMemory:(NSString *)text completion:(GHZHTranslateCallback)completion {
    NSURLComponents *comps = [NSURLComponents componentsWithString:@"https://api.mymemory.translated.net/get"];
    NSString *clipped = text.length > 450 ? [text substringToIndex:450] : text;
    comps.queryItems = @[
        [NSURLQueryItem queryItemWithName:@"langpair" value:@"en|zh-CN"],
        [NSURLQueryItem queryItemWithName:@"q" value:clipped]
    ];
    if (!comps.URL) { completion(nil); return; }
    [[self.session dataTaskWithURL:comps.URL completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
        if (!error && http.statusCode == 200 && data) {
            id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if ([obj isKindOfClass:[NSDictionary class]]) {
                NSString *tr = obj[@"responseData"][@"translatedText"];
                if ([tr isKindOfClass:[NSString class]] && tr.length > 0 && ![tr containsString:@"MYMEMORY WARNING"]) {
                    completion([tr stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]);
                    return;
                }
            }
        }
        completion(nil);
    }] resume];
}

#pragma mark - 可选自定义大模型接口

- (void)requestLLMForBatch:(NSArray<NSString *> *)batch completion:(void (^)(NSArray<NSString *> * _Nullable))completion {
    GHZHConfig *cfg = [GHZHConfig shared];
    NSString *base = [cfg.llmBaseUrl stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/ "]];
    NSString *endpoint = [base hasSuffix:@"/chat/completions"] ? base : [base stringByAppendingString:@"/chat/completions"];
    NSURL *url = [NSURL URLWithString:endpoint];
    if (!url) { completion(nil); return; }

    NSData *jsonInput = [NSJSONSerialization dataWithJSONObject:batch options:0 error:nil];
    NSString *inputStr = [[NSString alloc] initWithData:jsonInput encoding:NSUTF8StringEncoding] ?: @"[]";

    NSDictionary *payload = @{
        @"model": cfg.llmModel.length > 0 ? cfg.llmModel : @"deepseek-chat",
        @"temperature": @(0.1),
        @"messages": @[
            @{
                @"role": @"system",
                @"content": @"你是 GitHub 中文导读翻译助手。把输入的 JSON 字符串数组逐条翻译成自然、简洁、易懂的简体中文（保持技术术语准确，仓库用途说明直白易懂），严格只输出等长的 JSON 字符串数组，不要任何多余文字或代码块。"
            },
            @{
                @"role": @"user",
                @"content": inputStr
            }
        ]
    };

    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.HTTPMethod = @"POST";
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [req setValue:[NSString stringWithFormat:@"Bearer %@", cfg.llmApiKey] forHTTPHeaderField:@"Authorization"];
    req.HTTPBody = [NSJSONSerialization dataWithJSONObject:payload options:0 error:nil];

    [[self.session dataTaskWithRequest:req completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
        if (!error && http.statusCode == 200 && data) {
            id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            NSString *content = nil;
            if ([obj isKindOfClass:[NSDictionary class]]) {
                NSArray *choices = obj[@"choices"];
                if ([choices isKindOfClass:[NSArray class]] && choices.count > 0) {
                    content = choices[0][@"message"][@"content"];
                }
            }
            if ([content isKindOfClass:[NSString class]]) {
                NSRange start = [content rangeOfString:@"["];
                NSRange end = [content rangeOfString:@"]" options:NSBackwardsSearch];
                if (start.location != NSNotFound && end.location != NSNotFound && end.location > start.location) {
                    NSString *sub = [content substringWithRange:NSMakeRange(start.location, end.location - start.location + 1)];
                    id arr = [NSJSONSerialization JSONObjectWithData:[sub dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
                    if ([arr isKindOfClass:[NSArray class]] && [(NSArray *)arr count] == batch.count) {
                        completion(arr);
                        return;
                    }
                }
            }
        }
        completion(nil);
    }] resume];
}

@end
