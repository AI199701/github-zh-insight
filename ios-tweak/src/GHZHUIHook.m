#import "GHZHUIHook.h"
#import "GHZHDict.h"
#import "GHZHTranslator.h"
#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#import <objc/runtime.h>

static void ghzh_swizzle(Class cls, SEL origSel, SEL newSel) {
    if (!cls) return;
    Method origMethod = class_getInstanceMethod(cls, origSel);
    Method newMethod = class_getInstanceMethod(cls, newSel);
    if (!origMethod || !newMethod) return;

    BOOL added = class_addMethod(cls, origSel, method_getImplementation(newMethod), method_getTypeEncoding(newMethod));
    if (added) {
        class_replaceMethod(cls, newSel, method_getImplementation(origMethod), method_getTypeEncoding(origMethod));
    } else {
        method_exchangeImplementations(origMethod, newMethod);
    }
}

static BOOL ghzh_isMonospaceFont(UIFont * _Nullable font) {
    if (!font) return NO;
    UIFontDescriptorSymbolicTraits traits = font.fontDescriptor.symbolicTraits;
    if (traits & UIFontDescriptorTraitMonoSpace) return YES;
    NSString *name = font.fontName.lowercaseString;
    return [name containsString:@"mono"] || [name containsString:@"courier"] || [name containsString:@"menlo"] || [name containsString:@"code"];
}

static NSString *ghzh_formatTranslated(NSString *orig, NSString *translated, BOOL isLongDesc) {
    if (!translated || translated.length == 0) return orig;
    GHZHConfig *cfg = [GHZHConfig shared];
    NSString *display = translated;
    if (isLongDesc && orig.length >= 28) {
        NSString *cat = [GHZHDict detectCategoryForText:orig];
        if (![cat isEqualToString:@"开源项目"]) {
            display = [NSString stringWithFormat:@"【%@】%@", cat, translated];
        }
    }
    if (cfg.bilingualMode && isLongDesc) {
        return [NSString stringWithFormat:@"%@\n%@", display, orig];
    }
    return display;
}

#pragma mark - NSBundle Hook（拦截原生本地化文案）

@interface NSBundle (GHZH)
@end

@implementation NSBundle (GHZH)
- (NSString *)ghzh_localizedStringForKey:(NSString *)key value:(nullable NSString *)value table:(nullable NSString *)tableName {
    NSString *orig = [self ghzh_localizedStringForKey:key value:value table:tableName];
    GHZHConfig *cfg = [GHZHConfig shared];
    if (!cfg.enabled || !cfg.enableUI || !orig) return orig;
    NSString *hit = [GHZHDict translateExactOrPattern:orig];
    return hit ?: orig;
}
@end

#pragma mark - UILabel Hook（UI 与仓库简介自动中文）

static const void *kGHZHOrigTextKey = &kGHZHOrigTextKey;

@interface UILabel (GHZH)
@end

@implementation UILabel (GHZH)

- (void)ghzh_setText:(nullable NSString *)text {
    GHZHConfig *cfg = [GHZHConfig shared];
    if (!cfg.enabled || !cfg.enableUI || !text || text.length == 0 || ghzh_isMonospaceFont(self.font)) {
        [self ghzh_setText:text];
        return;
    }

    NSString *trimmed = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    // 1. 0ms 词典与本地缓存命中
    NSString *cached = [[GHZHTranslator shared] cachedTranslationFor:trimmed];
    if (cached && ![cached isEqualToString:trimmed]) {
        BOOL isLong = (trimmed.length >= 28 && self.numberOfLines != 1);
        [self ghzh_setText:ghzh_formatTranslated(trimmed, cached, isLong)];
        return;
    }

    // 先正常显示原文，再异步翻译并做复用安全回填
    [self ghzh_setText:text];

    if (cfg.enableAutoTranslate && [GHZHDict looksTranslatableEnglish:trimmed]) {
        objc_setAssociatedObject(self, kGHZHOrigTextKey, trimmed, OBJC_ASSOCIATION_COPY_NONATOMIC);
        __weak typeof(self) weakSelf = self;
        [[GHZHTranslator shared] translateText:trimmed completion:^(NSString * _Nullable translated) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || !translated || [translated isEqualToString:trimmed]) return;
            NSString *expected = objc_getAssociatedObject(strongSelf, kGHZHOrigTextKey);
            NSString *current = [strongSelf.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if ([expected isEqualToString:trimmed] && [current isEqualToString:trimmed]) {
                BOOL isLong = (trimmed.length >= 28 && strongSelf.numberOfLines != 1);
                [strongSelf ghzh_setText:ghzh_formatTranslated(trimmed, translated, isLong)];
            }
        }];
    }
}

- (void)ghzh_setAttributedText:(nullable NSAttributedString *)attributedText {
    GHZHConfig *cfg = [GHZHConfig shared];
    if (!cfg.enabled || !cfg.enableUI || !attributedText || attributedText.length == 0 || ghzh_isMonospaceFont(self.font)) {
        [self ghzh_setAttributedText:attributedText];
        return;
    }

    NSString *plain = [attributedText.string stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *cached = [[GHZHTranslator shared] cachedTranslationFor:plain];
    if (cached && ![cached isEqualToString:plain]) {
        NSDictionary *attrs = [attributedText attributesAtIndex:0 effectiveRange:nil];
        BOOL isLong = (plain.length >= 28 && self.numberOfLines != 1);
        NSAttributedString *rep = [[NSAttributedString alloc] initWithString:ghzh_formatTranslated(plain, cached, isLong) attributes:attrs];
        [self ghzh_setAttributedText:rep];
        return;
    }

    [self ghzh_setAttributedText:attributedText];

    if (cfg.enableAutoTranslate && [GHZHDict looksTranslatableEnglish:plain]) {
        objc_setAssociatedObject(self, kGHZHOrigTextKey, plain, OBJC_ASSOCIATION_COPY_NONATOMIC);
        NSDictionary *savedAttrs = [attributedText attributesAtIndex:0 effectiveRange:nil];
        __weak typeof(self) weakSelf = self;
        [[GHZHTranslator shared] translateText:plain completion:^(NSString * _Nullable translated) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || !translated || [translated isEqualToString:plain]) return;
            NSString *expected = objc_getAssociatedObject(strongSelf, kGHZHOrigTextKey);
            NSString *current = [strongSelf.attributedText.string stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if ([expected isEqualToString:plain] && [current isEqualToString:plain]) {
                BOOL isLong = (plain.length >= 28 && strongSelf.numberOfLines != 1);
                NSAttributedString *rep = [[NSAttributedString alloc] initWithString:ghzh_formatTranslated(plain, translated, isLong) attributes:savedAttrs];
                [strongSelf ghzh_setAttributedText:rep];
            }
        }];
    }
}

@end

#pragma mark - UIButton / NavBar / TabBar / TextField / SearchBar / TextView Hooks

@interface UIButton (GHZH)
@end

@implementation UIButton (GHZH)
- (void)ghzh_setTitle:(nullable NSString *)title forState:(UIControlState)state {
    GHZHConfig *cfg = [GHZHConfig shared];
    if (!cfg.enabled || !cfg.enableUI || !title || title.length == 0) {
        [self ghzh_setTitle:title forState:state];
        return;
    }
    NSString *trimmed = [title stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *cached = [[GHZHTranslator shared] cachedTranslationFor:trimmed];
    if (cached && ![cached isEqualToString:trimmed]) {
        [self ghzh_setTitle:cached forState:state];
        return;
    }
    [self ghzh_setTitle:title forState:state];
    if (cfg.enableAutoTranslate && [GHZHDict looksTranslatableEnglish:trimmed]) {
        __weak typeof(self) weakSelf = self;
        [[GHZHTranslator shared] translateText:trimmed completion:^(NSString * _Nullable translated) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || !translated || [translated isEqualToString:trimmed]) return;
            NSString *cur = [[strongSelf titleForState:state] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if ([cur isEqualToString:trimmed]) {
                [strongSelf ghzh_setTitle:translated forState:state];
            }
        }];
    }
}
@end

@interface UINavigationItem (GHZH)
@end

@implementation UINavigationItem (GHZH)
- (void)ghzh_setTitle:(nullable NSString *)title {
    GHZHConfig *cfg = [GHZHConfig shared];
    if (!cfg.enabled || !cfg.enableUI || !title) {
        [self ghzh_setTitle:title];
        return;
    }
    NSString *cached = [[GHZHTranslator shared] cachedTranslationFor:title];
    [self ghzh_setTitle:(cached ?: title)];
}
@end

@interface UITabBarItem (GHZH)
@end

@implementation UITabBarItem (GHZH)
- (void)ghzh_setTitle:(nullable NSString *)title {
    GHZHConfig *cfg = [GHZHConfig shared];
    if (!cfg.enabled || !cfg.enableUI || !title) {
        [self ghzh_setTitle:title];
        return;
    }
    NSString *cached = [[GHZHTranslator shared] cachedTranslationFor:title];
    [self ghzh_setTitle:(cached ?: title)];
}
@end

@interface UITextField (GHZH)
@end

@implementation UITextField (GHZH)
- (void)ghzh_setPlaceholder:(nullable NSString *)placeholder {
    GHZHConfig *cfg = [GHZHConfig shared];
    if (!cfg.enabled || !cfg.enableUI || !placeholder) {
        [self ghzh_setPlaceholder:placeholder];
        return;
    }
    NSString *cached = [[GHZHTranslator shared] cachedTranslationFor:placeholder];
    if (cached) {
        [self ghzh_setPlaceholder:cached];
        return;
    }
    [self ghzh_setPlaceholder:placeholder];
    if (cfg.enableAutoTranslate && [GHZHDict looksTranslatableEnglish:placeholder]) {
        __weak typeof(self) weakSelf = self;
        [[GHZHTranslator shared] translateText:placeholder completion:^(NSString * _Nullable translated) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (strongSelf && translated && [strongSelf.placeholder isEqualToString:placeholder]) {
                [strongSelf ghzh_setPlaceholder:translated];
            }
        }];
    }
}
@end

@interface UISearchBar (GHZH)
@end

@implementation UISearchBar (GHZH)
- (void)ghzh_setPlaceholder:(nullable NSString *)placeholder {
    GHZHConfig *cfg = [GHZHConfig shared];
    if (!cfg.enabled || !cfg.enableUI || !placeholder) {
        [self ghzh_setPlaceholder:placeholder];
        return;
    }
    NSString *cached = [[GHZHTranslator shared] cachedTranslationFor:placeholder];
    [self ghzh_setPlaceholder:(cached ?: placeholder)];
}
@end

@interface UITextView (GHZH)
@end

@implementation UITextView (GHZH)
- (void)ghzh_setText:(nullable NSString *)text {
    GHZHConfig *cfg = [GHZHConfig shared];
    // 严格跳过用户可编辑输入框和等宽代码视图
    if (!cfg.enabled || !cfg.enableUI || self.editable || !text || text.length == 0 || ghzh_isMonospaceFont(self.font)) {
        [self ghzh_setText:text];
        return;
    }
    NSString *trimmed = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *cached = [[GHZHTranslator shared] cachedTranslationFor:trimmed];
    if (cached && ![cached isEqualToString:trimmed]) {
        [self ghzh_setText:ghzh_formatTranslated(trimmed, cached, trimmed.length >= 28)];
        return;
    }
    [self ghzh_setText:text];
    if (cfg.enableAutoTranslate && [GHZHDict looksTranslatableEnglish:trimmed]) {
        __weak typeof(self) weakSelf = self;
        [[GHZHTranslator shared] translateText:trimmed completion:^(NSString * _Nullable translated) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || strongSelf.editable || !translated || [translated isEqualToString:trimmed]) return;
            NSString *cur = [strongSelf.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if ([cur isEqualToString:trimmed]) {
                [strongSelf ghzh_setText:ghzh_formatTranslated(trimmed, translated, trimmed.length >= 28)];
            }
        }];
    }
}
@end

#pragma mark - WKWebView Hook（注入 README / Issue / PR Markdown 正文双语翻译）

@interface GHZHWebBridge : NSObject <WKScriptMessageHandler>
@property (nonatomic, weak) WKWebView *webView;
@end

@implementation GHZHWebBridge

- (void)userContentController:(WKUserContentController *)userContentController didReceiveScriptMessage:(WKScriptMessage *)message {
    if (![message.name isEqualToString:@"ghzhBridge"]) return;
    if (![message.body isKindOfClass:[NSDictionary class]]) return;
    NSDictionary *body = (NSDictionary *)message.body;
    NSString *reqId = body[@"id"];
    NSArray<NSString *> *texts = body[@"texts"];
    if (![reqId isKindOfClass:[NSString class]] || ![texts isKindOfClass:[NSArray class]]) return;

    __weak typeof(self) weakSelf = self;
    [[GHZHTranslator shared] translateBatch:texts completion:^(NSArray<NSString *> *results) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf.webView) return;
        NSData *json = [NSJSONSerialization dataWithJSONObject:@{@"id": reqId, @"results": results} options:0 error:nil];
        if (!json) return;
        NSString *jsonStr = [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding];
        NSString *js = [NSString stringWithFormat:@"window.__ghzhDeliver && window.__ghzhDeliver(%@);", jsonStr];
        [strongSelf.webView evaluateJavaScript:js completionHandler:nil];
    }];
}

@end

static NSString *ghzh_webViewInjectedJS(void) {
    return @"(function(){"
    "if(window.__ghzhInstalled)return;window.__ghzhInstalled=true;"
    "var st=document.createElement('style');"
    "st.textContent='.ghzh-ios-tr{margin-top:4px;padding:4px 8px;border-left:3px solid #1677ff;background:rgba(22,119,255,0.08);border-radius:0 4px 4px 0;font-size:0.94em;line-height:1.5;}';"
    "(document.head||document.documentElement).appendChild(st);"
    "var seq=0,pending={};"
    "window.__ghzhDeliver=function(msg){var cb=pending[msg.id];if(cb){delete pending[msg.id];cb(msg.results||[]);}};"
    "function looksEn(t){if(!t||t.length<4||t.length>1500)return false;if(!/[A-Za-z]{3,}/.test(t))return false;if(/^(https?:\\/\\/|git@|npm |pip |python |curl )/i.test(t))return false;var zh=(t.match(/[\\u4e00-\\u9fff]/g)||[]).length;return zh/t.length<0.35;}"
    "var q=[],timer=null;"
    "function flush(){timer=null;if(!q.length)return;var batch=q.splice(0,10);if(q.length)timer=setTimeout(flush,120);"
    "var id='r'+(++seq);pending[id]=function(res){for(var i=0;i<batch.length;i++){var tr=(res[i]||'').trim();if(tr&&tr!==batch[i].t&&!batch[i].el.querySelector(':scope>.ghzh-ios-tr')){var d=document.createElement('div');d.className='ghzh-ios-tr';d.textContent=tr;batch[i].el.appendChild(d);}}};"
    "try{window.webkit.messageHandlers.ghzhBridge.postMessage({id:id,texts:batch.map(function(x){return x.t;})});}catch(e){}}"
    "var io=new IntersectionObserver(function(es){es.forEach(function(en){if(!en.isIntersecting)return;var el=en.target;io.unobserve(el);if(el.dataset.ghzhD)return;var t=(el.innerText||'').trim();if(!looksEn(t))return;el.dataset.ghzhD='1';q.push({el:el,t:t});});if(q.length&&!timer)timer=setTimeout(flush,120);},{rootMargin:'220px 0px'});"
    "function scan(){document.querySelectorAll('p,li,h1,h2,h3,h4,td,th,blockquote').forEach(function(el){if(el.dataset.ghzhO||el.dataset.ghzhD)return;if(el.closest('pre,code,kbd,.ghzh-ios-tr'))return;if(el.querySelector('p,div,ul,ol,table,pre'))return;var t=(el.innerText||'').trim();if(!looksEn(t))return;el.dataset.ghzhO='1';io.observe(el);});}"
    "setTimeout(scan,350);new MutationObserver(function(){setTimeout(scan,250);}).observe(document.documentElement,{childList:true,subtree:true});"
    "})();";
}

@interface WKWebView (GHZH)
@end

@implementation WKWebView (GHZH)

- (instancetype)ghzh_initWithFrame:(CGRect)frame configuration:(WKWebViewConfiguration *)configuration {
    GHZHConfig *cfg = [GHZHConfig shared];
    GHZHWebBridge *bridge = nil;
    if (cfg.enabled && cfg.enableWebView) {
        if (!configuration) configuration = [[WKWebViewConfiguration alloc] init];
        if (!configuration.userContentController) {
            configuration.userContentController = [[WKUserContentController alloc] init];
        }
        bridge = [[GHZHWebBridge alloc] init];
        @try {
            [configuration.userContentController removeScriptMessageHandlerForName:@"ghzhBridge"];
            [configuration.userContentController addScriptMessageHandler:bridge name:@"ghzhBridge"];
            WKUserScript *script = [[WKUserScript alloc] initWithSource:ghzh_webViewInjectedJS()
                                                          injectionTime:WKUserScriptInjectionTimeAtDocumentEnd
                                                       forMainFrameOnly:NO];
            [configuration.userContentController addUserScript:script];
        } @catch (__unused NSException *ex) {}
    }
    WKWebView *wv = [self ghzh_initWithFrame:frame configuration:configuration];
    if (bridge) bridge.webView = wv;
    return wv;
}

@end

@implementation GHZHUIHook

+ (void)installAllHooks {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        @try {
            ghzh_swizzle([NSBundle class], @selector(localizedStringForKey:value:table:), @selector(ghzh_localizedStringForKey:value:table:));
            ghzh_swizzle([UILabel class], @selector(setText:), @selector(ghzh_setText:));
            ghzh_swizzle([UILabel class], @selector(setAttributedText:), @selector(ghzh_setAttributedText:));
            ghzh_swizzle([UIButton class], @selector(setTitle:forState:), @selector(ghzh_setTitle:forState:));
            ghzh_swizzle([UINavigationItem class], @selector(setTitle:), @selector(ghzh_setTitle:));
            ghzh_swizzle([UITabBarItem class], @selector(setTitle:), @selector(ghzh_setTitle:));
            ghzh_swizzle([UITextField class], @selector(setPlaceholder:), @selector(ghzh_setPlaceholder:));
            ghzh_swizzle([UISearchBar class], @selector(setPlaceholder:), @selector(ghzh_setPlaceholder:));
            ghzh_swizzle([UITextView class], @selector(setText:), @selector(ghzh_setText:));
            ghzh_swizzle([WKWebView class], @selector(initWithFrame:configuration:), @selector(ghzh_initWithFrame:configuration:));
        } @catch (__unused NSException *ex) {}
    });
}

@end
