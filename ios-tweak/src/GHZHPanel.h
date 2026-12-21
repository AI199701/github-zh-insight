#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface GHZHPanel : NSObject
+ (instancetype)shared;
- (void)attachToKeyWindow;
- (void)presentSettingsSheet;
@end

NS_ASSUME_NONNULL_END
