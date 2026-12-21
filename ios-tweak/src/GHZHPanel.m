#import "GHZHPanel.h"
#import "GHZHTranslator.h"
#import "GHZHUIHook.h"
#import <UIKit/UIKit.h>

@interface GHZHPanel ()
@property (nonatomic, strong) UIButton *floatButton;
@property (nonatomic, assign) BOOL gestureInstalled;
@end

@implementation GHZHPanel

+ (instancetype)shared {
    static GHZHPanel *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        inst = [[GHZHPanel alloc] init];
    });
    return inst;
}

- (nullable UIWindow *)activeKeyWindow {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (scene.activationState == UISceneActivationStateForegroundActive && [scene isKindOfClass:[UIWindowScene class]]) {
            UIWindowScene *ws = (UIWindowScene *)scene;
            for (UIWindow *w in ws.windows) {
                if (w.isKeyWindow) return w;
            }
            if (ws.windows.firstObject) return ws.windows.firstObject;
        }
    }
    return nil;
}

- (nullable UIViewController *)topViewController {
    UIWindow *w = [self activeKeyWindow];
    UIViewController *vc = w.rootViewController;
    while (vc.presentedViewController) vc = vc.presentedViewController;
    return vc;
}

- (void)attachToKeyWindow {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *window = [self activeKeyWindow];
        if (!window) return;

        if (!self.gestureInstalled) {
            UITapGestureRecognizer *triple = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(onThreeFingerDoubleTap:)];
            triple.numberOfTouchesRequired = 3;
            triple.numberOfTapsRequired = 2;
            [window addGestureRecognizer:triple];
            self.gestureInstalled = YES;
        }

        if (!self.floatButton) {
            UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
            btn.frame = CGRectMake(window.bounds.size.width - 54, window.bounds.size.height * 0.68, 42, 42);
            btn.layer.cornerRadius = 21;
            btn.backgroundColor = [[UIColor colorWithRed:0.09 green:0.47 blue:1.0 alpha:0.88] copy];
            btn.layer.shadowColor = UIColor.blackColor.CGColor;
            btn.layer.shadowOpacity = 0.25;
            btn.layer.shadowOffset = CGSizeMake(0, 3);
            btn.layer.shadowRadius = 6;
            [btn setTitle:@"中" forState:UIControlStateNormal];
            [btn setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
            btn.titleLabel.font = [UIFont boldSystemFontOfSize:17];
            [btn addTarget:self action:@selector(presentSettingsSheet) forControlEvents:UIControlEventTouchUpInside];

            UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(onPan:)];
            [btn addGestureRecognizer:pan];
            self.floatButton = btn;
        }

        self.floatButton.hidden = ![GHZHConfig shared].showFloatingButton;
        if (self.floatButton.superview != window) {
            [window addSubview:self.floatButton];
        }
        [window bringSubviewToFront:self.floatButton];
    });
}

- (void)onThreeFingerDoubleTap:(UITapGestureRecognizer *)gr {
    if (gr.state == UIGestureRecognizerStateEnded) {
        [GHZHConfig shared].showFloatingButton = YES;
        [[GHZHConfig shared] save];
        self.floatButton.hidden = NO;
        [self presentSettingsSheet];
    }
}

- (void)onPan:(UIPanGestureRecognizer *)pan {
    UIView *v = pan.view;
    UIView *superview = v.superview;
    if (!v || !superview) return;
    CGPoint delta = [pan translationInView:superview];
    v.center = CGPointMake(v.center.x + delta.x, v.center.y + delta.y);
    [pan setTranslation:CGPointZero inView:superview];

    if (pan.state == UIGestureRecognizerStateEnded) {
        CGFloat pad = 10;
        CGFloat targetX = (v.center.x < superview.bounds.size.width / 2.0)
            ? (v.bounds.size.width / 2.0 + pad)
            : (superview.bounds.size.width - v.bounds.size.width / 2.0 - pad);
        CGFloat clampedY = MAX(80, MIN(superview.bounds.size.height - 90, v.center.y));
        [UIView animateWithDuration:0.22 animations:^{
            v.center = CGPointMake(targetX, clampedY);
        }];
    }
}

- (void)presentSettingsSheet {
    UIViewController *top = [self topViewController];
    if (!top) return;

    GHZHConfig *cfg = [GHZHConfig shared];
    NSUInteger cacheNum = [[GHZHTranslator shared] cacheCount];
    NSString *msg = [NSString stringWithFormat:@"v1.3.1 (TrollStore arm64)\n当前引擎：%@ · 已缓存 %lu 条\n（三指双击任意位置可随时唤出此面板）",
                     [cfg.engine isEqualToString:@"llm"] ? @"自定义大模型" : @"免费三重容灾",
                     (unsigned long)cacheNum];

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"GitHub 全中文视界" message:msg preferredStyle:UIAlertControllerStyleActionSheet];

    [sheet addAction:[UIAlertAction actionWithTitle:@"立即扫描翻译当前屏幕"
                                              style:UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *a) {
        NSUInteger n = [GHZHUIHook scanAndTranslateVisibleViewsInWindow:[self activeKeyWindow]];
        [self showToast:[NSString stringWithFormat:@"已扫描 %lu 个可见文本/网页视图", (unsigned long)n]];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"复制当前页视图诊断（用于补齐漏译）"
                                              style:UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *a) {
        NSString *report = [GHZHUIHook collectDiagnosticReportForWindow:[self activeKeyWindow]];
        [UIPasteboard generalPasteboard].string = report;
        [self showToast:@"视图诊断已复制到剪贴板，发给开发者即可精准适配"];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:(cfg.enabled ? @"总开关：已开启（点此暂停）" : @"总开关：已暂停（点此开启）")
                                              style:UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *a) {
        cfg.enabled = !cfg.enabled;
        [cfg save];
        [self showToast:cfg.enabled ? @"已开启汉化，切换页面或重开生效" : @"已暂停汉化"];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:(cfg.bilingualMode ? @"长简介模式：中英双语（切换纯中文）" : @"长简介模式：纯中文（切换双语）")
                                              style:UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *a) {
        cfg.bilingualMode = !cfg.bilingualMode;
        [cfg save];
        [self showToast:cfg.bilingualMode ? @"已切换为中英双语" : @"已切换为纯中文"];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"配置大模型接口（可选 DeepSeek / OpenAI）"
                                              style:UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *a) {
        [self presentLLMConfigAlert];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"清空本地翻译缓存"
                                              style:UIAlertActionStyleDestructive
                                            handler:^(__unused UIAlertAction *a) {
        [[GHZHTranslator shared] clearCache];
        [self showToast:@"本地翻译缓存已清空"];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"隐藏悬浮球（三指双击可恢复）"
                                              style:UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *a) {
        cfg.showFloatingButton = NO;
        [cfg save];
        self.floatButton.hidden = YES;
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"关闭" style:UIAlertActionStyleCancel handler:nil]];

    if (sheet.popoverPresentationController && self.floatButton) {
        sheet.popoverPresentationController.sourceView = self.floatButton;
        sheet.popoverPresentationController.sourceRect = self.floatButton.bounds;
    }
    [top presentViewController:sheet animated:YES completion:nil];
}

- (void)presentLLMConfigAlert {
    UIViewController *top = [self topViewController];
    if (!top) return;
    GHZHConfig *cfg = [GHZHConfig shared];

    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"大模型翻译设置"
                                                                   message:@"留空 API Key 将自动使用免费三重容灾引擎"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"接口地址，如 https://api.deepseek.com/v1";
        tf.text = cfg.llmBaseUrl;
    }];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"API Key (sk-...)，留空切回免费模式";
        tf.text = cfg.llmApiKey;
        tf.secureTextEntry = YES;
    }];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"模型名，如 deepseek-chat";
        tf.text = cfg.llmModel;
    }];

    [alert addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
        NSString *base = [alert.textFields[0].text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        NSString *key = [alert.textFields[1].text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        NSString *model = [alert.textFields[2].text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        cfg.llmBaseUrl = base.length > 0 ? base : @"https://api.deepseek.com/v1";
        cfg.llmApiKey = key ?: @"";
        cfg.llmModel = model.length > 0 ? model : @"deepseek-chat";
        cfg.engine = key.length > 0 ? @"llm" : @"free";
        [cfg save];
        [self showToast:key.length > 0 ? @"已启用大模型翻译引擎" : @"已切回免费三重容灾引擎"];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [top presentViewController:alert animated:YES completion:nil];
}

- (void)showToast:(NSString *)text {
    UIWindow *w = [self activeKeyWindow];
    if (!w) return;
    UILabel *lbl = [[UILabel alloc] init];
    lbl.text = [NSString stringWithFormat:@"  %@  ", text];
    lbl.textColor = UIColor.whiteColor;
    lbl.backgroundColor = [UIColor colorWithWhite:0.1 alpha:0.85];
    lbl.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    lbl.layer.cornerRadius = 14;
    lbl.clipsToBounds = YES;
    [lbl sizeToFit];
    lbl.frame = CGRectMake((w.bounds.size.width - lbl.bounds.size.width - 16) / 2.0,
                           w.bounds.size.height - 120,
                           lbl.bounds.size.width + 16,
                           32);
    lbl.alpha = 0;
    [w addSubview:lbl];
    [UIView animateWithDuration:0.2 animations:^{ lbl.alpha = 1; } completion:^(__unused BOOL f) {
        [UIView animateWithDuration:0.25 delay:1.8 options:0 animations:^{ lbl.alpha = 0; } completion:^(__unused BOOL f2) {
            [lbl removeFromSuperview];
        }];
    }];
}

@end
