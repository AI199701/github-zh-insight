#import <UIKit/UIKit.h>
#import "GHZHUIHook.h"
#import "GHZHPanel.h"

__attribute__((constructor))
static void ghzh_entry(void) {
    @autoreleasepool {
        [GHZHUIHook installAllHooks];

        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(__unused NSNotification *note) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [[GHZHPanel shared] attachToKeyWindow];
                for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
                    if ([scene isKindOfClass:[UIWindowScene class]]) {
                        UIWindow *w = ((UIWindowScene *)scene).windows.firstObject;
                        if (w) [GHZHUIHook scanAndTranslateVisibleViewsInWindow:w];
                    }
                }
            });
        }];
    }
}
