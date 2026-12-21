#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface GHZHUIHook : NSObject
+ (void)installAllHooks;
+ (NSUInteger)scanAndTranslateVisibleViewsInWindow:(nullable UIWindow *)window;
+ (NSString *)collectDiagnosticReportForWindow:(nullable UIWindow *)window;
@end

NS_ASSUME_NONNULL_END
