#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface GHZHDict : NSObject
+ (nullable NSString *)translateExactOrPattern:(NSString *)raw;
+ (NSString *)detectCategoryForText:(NSString *)text;
+ (BOOL)looksTranslatableEnglish:(NSString *)text;
@end

NS_ASSUME_NONNULL_END
