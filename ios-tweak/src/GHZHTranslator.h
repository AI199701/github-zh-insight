#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^GHZHTranslateCallback)(NSString * _Nullable translated);

@interface GHZHConfig : NSObject
@property (nonatomic, assign) BOOL enabled;
@property (nonatomic, assign) BOOL enableUI;
@property (nonatomic, assign) BOOL enableWebView;
@property (nonatomic, assign) BOOL enableAutoTranslate;
@property (nonatomic, assign) BOOL bilingualMode;
@property (nonatomic, assign) BOOL showFloatingButton;
@property (nonatomic, copy) NSString *engine; // @"free" or @"llm"
@property (nonatomic, copy) NSString *llmBaseUrl;
@property (nonatomic, copy) NSString *llmApiKey;
@property (nonatomic, copy) NSString *llmModel;

+ (instancetype)shared;
- (void)save;
@end

@interface GHZHTranslator : NSObject
+ (instancetype)shared;

- (nullable NSString *)cachedTranslationFor:(NSString *)text;
- (void)translateText:(NSString *)text completion:(GHZHTranslateCallback)completion;
- (void)translateBatch:(NSArray<NSString *> *)texts completion:(void (^)(NSArray<NSString *> *results))completion;
- (NSUInteger)cacheCount;
- (NSString *)statsSummary;
- (void)clearCache;
@end

NS_ASSUME_NONNULL_END
