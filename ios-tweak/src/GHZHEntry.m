#import <UIKit/UIKit.h>
#import "GHZHUIHook.h"
#import "GHZHPanel.h"

__attribute__((constructor))
static void ghzh_entry(void) {
    @autoreleasepool {
        // 立刻安装零依赖 ObjC Runtime 汉化钩子
        [GHZHUIHook installAllHooks];

        // 等待主窗口激活后挂载悬浮控制球与三指双击手势
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(__unused NSNotification *note) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [[GHZHPanel shared] attachToKeyWindow];
            });
        }];
    }
}
