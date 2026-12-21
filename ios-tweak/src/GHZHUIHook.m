#import "GHZHUIHook.h"
#import "GHZHDict.h"
#import "GHZHTranslator.h"
#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

static const void *kGHZHOrigTextKey = &kGHZHOrigTextKey;
static const void *kGHZHDoneTextKey = &kGHZHDoneTextKey;
static const void *kGHZHWebInjectedKey = &kGHZHWebInjectedKey;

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
    if (isLongDesc && orig.length >= 28 && orig.length <= 260) {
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

static NSAttributedString *ghzh_replaceAttributedPreservingStyle(NSAttributedString *origAttr, NSString *translatedText) {
    if (!origAttr || origAttr.length == 0) {
        return [[NSAttributedString alloc] initWithString:translatedText ?: @""];
    }
    NSDictionary *baseAttrs = [origAttr attributesAtIndex:0 effectiveRange:nil];
    return [[NSAttributedString alloc] initWithString:translatedText attributes:baseAttrs];
}

// 逐段重建富文本，尽量保留原文档各段落的字体大小/粗细/颜色（例如 README 标题与正文）
static NSAttributedString *ghzh_rebuildAttributedParagraphs(NSAttributedString *origAttr,
                                                          NSArray<NSString *> *origParas,
                                                          NSArray<NSString *> *mergedParas) {
    if (!origAttr || origAttr.length == 0) {
        return [[NSAttributedString alloc] initWithString:[mergedParas componentsJoinedByString:@"\n"]];
    }
    NSMutableAttributedString *out = [[NSMutableAttributedString alloc] init];
    NSUInteger cursor = 0;
    NSUInteger maxLen = origAttr.length;
    NSDictionary *fallbackAttrs = [origAttr attributesAtIndex:0 effectiveRange:nil];

    for (NSUInteger i = 0; i < mergedParas.count; i++) {
        NSUInteger sampleIdx = MIN(cursor, maxLen - 1);
        NSDictionary *attrs = [origAttr attributesAtIndex:sampleIdx effectiveRange:nil] ?: fallbackAttrs;
        NSString *line = mergedParas[i];
        if (i + 1 < mergedParas.count) {
            line = [line stringByAppendingString:@"\n"];
        }
        [out appendAttributedString:[[NSAttributedString alloc] initWithString:line attributes:attrs]];
        if (i < origParas.count) {
            cursor += origParas[i].length + 1;
        }
    }
    return [out copy];
}

static void ghzh_processTextView(UITextView *tv, BOOL fromSetter, BOOL force, NSAttributedString * _Nullable incomingAttr, NSString * _Nullable incomingStr);
static void ghzh_processLabel(UILabel *lbl, BOOL force);
static void ghzh_ensureWebViewBridge(WKWebView *wv);
static NSString *ghzh_webViewInjectedJS(void);

// 触发当前前台窗口的自定义绘制视图重绘（配合 NSAttributedString draw Hook）
static BOOL g_ghzhRedrawScheduled = NO;
static void ghzh_scheduleActiveWindowRedraw(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (g_ghzhRedrawScheduled) return;
        g_ghzhRedrawScheduled = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.18 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            g_ghzhRedrawScheduled = NO;
            for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
                if (scene.activationState != UISceneActivationStateForegroundActive) continue;
                if (![scene isKindOfClass:[UIWindowScene class]]) continue;
                for (UIWindow *w in ((UIWindowScene *)scene).windows) {
                    if (w.hidden) continue;
                    // 仅对最常见可能承载自绘文本的可见子视图发出 setNeedsDisplay
                    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:w];
                    NSUInteger visited = 0;
                    while (stack.count > 0 && visited < 400) {
                        UIView *v = stack.lastObject;
                        [stack removeLastObject];
                        visited++;
                        if (v.hidden || v.alpha < 0.05) continue;
                        if (![v isKindOfClass:[UILabel class]] && ![v isKindOfClass:[UIImageView class]]) {
                            [v setNeedsDisplay];
                        }
                        for (UIView *sub in v.subviews) {
                            [stack addObject:sub];
                        }
                    }
                }
            }
        });
    });
}

#pragma mark - NSBundle Hook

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

#pragma mark - UILabel Hook

@interface UILabel (GHZH)
- (void)ghzh_setText:(nullable NSString *)text;
- (void)ghzh_setAttributedText:(nullable NSAttributedString *)attributedText;
@end

@implementation UILabel (GHZH)

- (void)ghzh_setText:(nullable NSString *)text {
    GHZHConfig *cfg = [GHZHConfig shared];
    if (!cfg.enabled || !cfg.enableUI || !text || text.length == 0 || ghzh_isMonospaceFont(self.font)) {
        [self ghzh_setText:text];
        return;
    }

    NSString *trimmed = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *doneMarker = objc_getAssociatedObject(self, kGHZHDoneTextKey);
    if (doneMarker && [doneMarker isEqualToString:trimmed]) {
        [self ghzh_setText:text];
        return;
    }

    NSString *cached = [[GHZHTranslator shared] cachedTranslationFor:trimmed];
    if (cached && ![cached isEqualToString:trimmed]) {
        BOOL isLong = (trimmed.length >= 28 && self.numberOfLines != 1);
        NSString *out = ghzh_formatTranslated(trimmed, cached, isLong);
        objc_setAssociatedObject(self, kGHZHDoneTextKey, out, OBJC_ASSOCIATION_COPY_NONATOMIC);
        [self ghzh_setText:out];
        return;
    }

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
                NSString *out = ghzh_formatTranslated(trimmed, translated, isLong);
                objc_setAssociatedObject(strongSelf, kGHZHDoneTextKey, out, OBJC_ASSOCIATION_COPY_NONATOMIC);
                [strongSelf ghzh_setText:out];
                [strongSelf invalidateIntrinsicContentSize];
                [strongSelf setNeedsLayout];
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
    NSString *doneMarker = objc_getAssociatedObject(self, kGHZHDoneTextKey);
    if (doneMarker && [doneMarker isEqualToString:plain]) {
        [self ghzh_setAttributedText:attributedText];
        return;
    }

    NSString *cached = [[GHZHTranslator shared] cachedTranslationFor:plain];
    if (cached && ![cached isEqualToString:plain]) {
        BOOL isLong = (plain.length >= 28 && self.numberOfLines != 1);
        NSString *out = ghzh_formatTranslated(plain, cached, isLong);
        objc_setAssociatedObject(self, kGHZHDoneTextKey, out, OBJC_ASSOCIATION_COPY_NONATOMIC);
        [self ghzh_setAttributedText:ghzh_replaceAttributedPreservingStyle(attributedText, out)];
        return;
    }

    [self ghzh_setAttributedText:attributedText];

    if (cfg.enableAutoTranslate && [GHZHDict looksTranslatableEnglish:plain]) {
        objc_setAssociatedObject(self, kGHZHOrigTextKey, plain, OBJC_ASSOCIATION_COPY_NONATOMIC);
        NSAttributedString *savedAttr = [attributedText copy];
        __weak typeof(self) weakSelf = self;
        [[GHZHTranslator shared] translateText:plain completion:^(NSString * _Nullable translated) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || !translated || [translated isEqualToString:plain]) return;
            NSString *expected = objc_getAssociatedObject(strongSelf, kGHZHOrigTextKey);
            NSString *current = [strongSelf.attributedText.string stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if ([expected isEqualToString:plain] && [current isEqualToString:plain]) {
                BOOL isLong = (plain.length >= 28 && strongSelf.numberOfLines != 1);
                NSString *out = ghzh_formatTranslated(plain, translated, isLong);
                objc_setAssociatedObject(strongSelf, kGHZHDoneTextKey, out, OBJC_ASSOCIATION_COPY_NONATOMIC);
                [strongSelf ghzh_setAttributedText:ghzh_replaceAttributedPreservingStyle(savedAttr, out)];
                [strongSelf invalidateIntrinsicContentSize];
                [strongSelf setNeedsLayout];
            }
        }];
    }
}

@end

#pragma mark - UITextView Hook（完整覆盖 setText + setAttributedText，适配原生 Markdown README 与仓库简介）

@interface UITextView (GHZH)
- (void)ghzh_setText:(nullable NSString *)text;
- (void)ghzh_setAttributedText:(nullable NSAttributedString *)attributedText;
@end

@implementation UITextView (GHZH)

- (void)ghzh_setText:(nullable NSString *)text {
    GHZHConfig *cfg = [GHZHConfig shared];
    if (!cfg.enabled || !cfg.enableUI || self.editable || !text || text.length == 0 || ghzh_isMonospaceFont(self.font)) {
        [self ghzh_setText:text];
        return;
    }
    ghzh_processTextView(self, YES, NO, nil, text);
}

- (void)ghzh_setAttributedText:(nullable NSAttributedString *)attributedText {
    GHZHConfig *cfg = [GHZHConfig shared];
    if (!cfg.enabled || !cfg.enableUI || self.editable || !attributedText || attributedText.length == 0 || ghzh_isMonospaceFont(self.font)) {
        [self ghzh_setAttributedText:attributedText];
        return;
    }
    UIFont *firstFont = [attributedText attribute:NSFontAttributeName atIndex:0 effectiveRange:nil];
    if (ghzh_isMonospaceFont(firstFont)) {
        [self ghzh_setAttributedText:attributedText];
        return;
    }
    ghzh_processTextView(self, YES, NO, attributedText, nil);
}

@end

static void ghzh_processTextView(UITextView *tv, BOOL fromSetter, BOOL force, NSAttributedString * _Nullable incomingAttr, NSString * _Nullable incomingStr) {
    NSAttributedString *attr = incomingAttr ?: tv.attributedText;
    NSString *raw = incomingStr ?: (attr ? attr.string : tv.text);
    if (!raw || raw.length == 0) {
        if (fromSetter) {
            if (incomingAttr) [tv ghzh_setAttributedText:incomingAttr];
            else [tv ghzh_setText:incomingStr];
        }
        return;
    }

    NSString *trimmed = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *doneMarker = objc_getAssociatedObject(tv, kGHZHDoneTextKey);
    if (doneMarker && [doneMarker isEqualToString:trimmed]) {
        if (fromSetter) {
            if (incomingAttr) [tv ghzh_setAttributedText:incomingAttr];
            else [tv ghzh_setText:incomingStr];
        }
        return;
    }

    if (!fromSetter && !force) {
        NSString *origMarker = objc_getAssociatedObject(tv, kGHZHOrigTextKey);
        if (origMarker && [origMarker isEqualToString:trimmed]) {
            return;
        }
    }

    NSString *cached = [[GHZHTranslator shared] cachedTranslationFor:trimmed];
    if (cached && ![cached isEqualToString:trimmed]) {
        NSString *out = ghzh_formatTranslated(trimmed, cached, trimmed.length >= 28);
        objc_setAssociatedObject(tv, kGHZHDoneTextKey, out, OBJC_ASSOCIATION_COPY_NONATOMIC);
        if (attr && attr.length > 0) {
            [tv ghzh_setAttributedText:ghzh_replaceAttributedPreservingStyle(attr, out)];
        } else {
            [tv ghzh_setText:out];
        }
        [tv invalidateIntrinsicContentSize];
        [tv setNeedsLayout];
        return;
    }

    if (fromSetter) {
        if (incomingAttr) [tv ghzh_setAttributedText:incomingAttr];
        else [tv ghzh_setText:incomingStr];
    }

    GHZHConfig *cfg = [GHZHConfig shared];
    if (!cfg.enableAutoTranslate) return;

    // 含多段落的长文本（如 README），按换行逐段翻译并保留各段原字体样式
    if (trimmed.length > 350 && [trimmed containsString:@"\n"]) {
        NSArray<NSString *> *paras = [trimmed componentsSeparatedByString:@"\n"];
        NSMutableArray<NSString *> *toTranslate = [NSMutableArray array];
        NSMutableArray<NSNumber *> *indices = [NSMutableArray array];
        for (NSUInteger i = 0; i < paras.count; i++) {
            NSString *p = [paras[i] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if ([GHZHDict looksTranslatableEnglish:p]) {
                [toTranslate addObject:p];
                [indices addObject:@(i)];
            }
        }
        if (toTranslate.count == 0) return;

        objc_setAssociatedObject(tv, kGHZHOrigTextKey, trimmed, OBJC_ASSOCIATION_COPY_NONATOMIC);
        NSAttributedString *savedAttr = attr ? [attr copy] : nil;
        __weak UITextView *weakTV = tv;
        [[GHZHTranslator shared] translateBatch:toTranslate completion:^(NSArray<NSString *> *results) {
            __strong UITextView *strongTV = weakTV;
            if (!strongTV || strongTV.editable) return;
            NSString *expected = objc_getAssociatedObject(strongTV, kGHZHOrigTextKey);
            NSString *cur = [strongTV.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (![expected isEqualToString:trimmed] || ![cur isEqualToString:trimmed]) return;

            NSMutableArray<NSString *> *merged = [paras mutableCopy];
            for (NSUInteger k = 0; k < indices.count && k < results.count; k++) {
                NSUInteger idx = [indices[k] unsignedIntegerValue];
                NSString *tr = results[k];
                if (tr.length > 0 && ![tr isEqualToString:toTranslate[k]]) {
                    merged[idx] = cfg.bilingualMode ? [NSString stringWithFormat:@"%@\n%@", paras[idx], tr] : tr;
                }
            }
            NSString *finalStr = [merged componentsJoinedByString:@"\n"];
            objc_setAssociatedObject(strongTV, kGHZHDoneTextKey, finalStr, OBJC_ASSOCIATION_COPY_NONATOMIC);
            if (savedAttr) {
                [strongTV ghzh_setAttributedText:ghzh_rebuildAttributedParagraphs(savedAttr, paras, merged)];
            } else {
                [strongTV ghzh_setText:finalStr];
            }
            [strongTV invalidateIntrinsicContentSize];
            [strongTV setNeedsLayout];
        }];
        return;
    }

    if ([GHZHDict looksTranslatableEnglish:trimmed]) {
        objc_setAssociatedObject(tv, kGHZHOrigTextKey, trimmed, OBJC_ASSOCIATION_COPY_NONATOMIC);
        NSAttributedString *savedAttr = attr ? [attr copy] : nil;
        __weak UITextView *weakTV = tv;
        [[GHZHTranslator shared] translateText:trimmed completion:^(NSString * _Nullable translated) {
            __strong UITextView *strongTV = weakTV;
            if (!strongTV || strongTV.editable || !translated || [translated isEqualToString:trimmed]) return;
            NSString *expected = objc_getAssociatedObject(strongTV, kGHZHOrigTextKey);
            NSString *cur = [strongTV.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (![expected isEqualToString:trimmed] || ![cur isEqualToString:trimmed]) return;

            NSString *out = ghzh_formatTranslated(trimmed, translated, trimmed.length >= 28);
            objc_setAssociatedObject(strongTV, kGHZHDoneTextKey, out, OBJC_ASSOCIATION_COPY_NONATOMIC);
            if (savedAttr) {
                [strongTV ghzh_setAttributedText:ghzh_replaceAttributedPreservingStyle(savedAttr, out)];
            } else {
                [strongTV ghzh_setText:out];
            }
            [strongTV invalidateIntrinsicContentSize];
            [strongTV setNeedsLayout];
        }];
    }
}

static void ghzh_processLabel(UILabel *lbl, BOOL force) {
    if (!lbl || lbl.hidden || lbl.alpha < 0.05 || ghzh_isMonospaceFont(lbl.font)) return;
    if (lbl.attributedText.length > 0) {
        NSString *plain = [lbl.attributedText.string stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        NSString *done = objc_getAssociatedObject(lbl, kGHZHDoneTextKey);
        if (done && [done isEqualToString:plain]) return;
        if (!force) {
            NSString *orig = objc_getAssociatedObject(lbl, kGHZHOrigTextKey);
            if (orig && [orig isEqualToString:plain]) return;
        }
        [lbl setAttributedText:lbl.attributedText];
    } else if (lbl.text.length > 0) {
        NSString *plain = [lbl.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        NSString *done = objc_getAssociatedObject(lbl, kGHZHDoneTextKey);
        if (done && [done isEqualToString:plain]) return;
        if (!force) {
            NSString *orig = objc_getAssociatedObject(lbl, kGHZHOrigTextKey);
            if (orig && [orig isEqualToString:plain]) return;
        }
        [lbl setText:lbl.text];
    }
}

#pragma mark - NSAttributedString CoreGraphics 绘制 Hook（覆盖 StyledTextKit / 自绘 Markdown 视图）

@interface NSAttributedString (GHZHDraw)
- (void)ghzh_drawWithRect:(CGRect)rect options:(NSStringDrawingOptions)options context:(nullable NSStringDrawingContext *)context;
- (void)ghzh_drawInRect:(CGRect)rect;
@end

@implementation NSAttributedString (GHZHDraw)

- (void)ghzh_drawWithRect:(CGRect)rect options:(NSStringDrawingOptions)options context:(nullable NSStringDrawingContext *)context {
    static __thread BOOL t_inDraw = NO;
    GHZHConfig *cfg = [GHZHConfig shared];
    if (t_inDraw || !cfg.enabled || !cfg.enableUI || self.length < 4 || self.length > 1200) {
        [self ghzh_drawWithRect:rect options:options context:context];
        return;
    }
    UIFont *firstFont = [self attribute:NSFontAttributeName atIndex:0 effectiveRange:nil];
    if (ghzh_isMonospaceFont(firstFont)) {
        [self ghzh_drawWithRect:rect options:options context:context];
        return;
    }

    NSString *trimmed = [self.string stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (![GHZHDict looksTranslatableEnglish:trimmed]) {
        [self ghzh_drawWithRect:rect options:options context:context];
        return;
    }

    NSString *cached = [[GHZHTranslator shared] cachedTranslationFor:trimmed];
    if (cached && ![cached isEqualToString:trimmed]) {
        t_inDraw = YES;
        NSAttributedString *trAttr = ghzh_replaceAttributedPreservingStyle(self, cached);
        [trAttr ghzh_drawWithRect:rect options:options context:context];
        t_inDraw = NO;
        return;
    }

    [self ghzh_drawWithRect:rect options:options context:context];
    if (cfg.enableAutoTranslate) {
        [[GHZHTranslator shared] translateText:trimmed completion:^(NSString * _Nullable translated) {
            if (translated.length > 0 && ![translated isEqualToString:trimmed]) {
                ghzh_scheduleActiveWindowRedraw();
            }
        }];
    }
}

- (void)ghzh_drawInRect:(CGRect)rect {
    static __thread BOOL t_inDrawIn = NO;
    GHZHConfig *cfg = [GHZHConfig shared];
    if (t_inDrawIn || !cfg.enabled || !cfg.enableUI || self.length < 4 || self.length > 1200) {
        [self ghzh_drawInRect:rect];
        return;
    }
    UIFont *firstFont = [self attribute:NSFontAttributeName atIndex:0 effectiveRange:nil];
    if (ghzh_isMonospaceFont(firstFont)) {
        [self ghzh_drawInRect:rect];
        return;
    }
    NSString *trimmed = [self.string stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (![GHZHDict looksTranslatableEnglish:trimmed]) {
        [self ghzh_drawInRect:rect];
        return;
    }
    NSString *cached = [[GHZHTranslator shared] cachedTranslationFor:trimmed];
    if (cached && ![cached isEqualToString:trimmed]) {
        t_inDrawIn = YES;
        NSAttributedString *trAttr = ghzh_replaceAttributedPreservingStyle(self, cached);
        [trAttr ghzh_drawInRect:rect];
        t_inDrawIn = NO;
        return;
    }
    [self ghzh_drawInRect:rect];
    if (cfg.enableAutoTranslate) {
        [[GHZHTranslator shared] translateText:trimmed completion:^(NSString * _Nullable translated) {
            if (translated.length > 0 && ![translated isEqualToString:trimmed]) {
                ghzh_scheduleActiveWindowRedraw();
            }
        }];
    }
}

@end

#pragma mark - UIButton / NavBar / TabBar / TextField / SearchBar / CATextLayer Hooks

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

@interface CATextLayer (GHZH)
@end

@implementation CATextLayer (GHZH)
- (void)ghzh_setString:(nullable id)string {
    GHZHConfig *cfg = [GHZHConfig shared];
    if (!cfg.enabled || !cfg.enableUI || !string) {
        [self ghzh_setString:string];
        return;
    }
    NSString *plain = nil;
    NSAttributedString *attr = nil;
    if ([string isKindOfClass:[NSString class]]) plain = (NSString *)string;
    else if ([string isKindOfClass:[NSAttributedString class]]) {
        attr = (NSAttributedString *)string;
        plain = attr.string;
    }
    if (!plain || plain.length == 0) {
        [self ghzh_setString:string];
        return;
    }
    NSString *trimmed = [plain stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *cached = [[GHZHTranslator shared] cachedTranslationFor:trimmed];
    if (cached && ![cached isEqualToString:trimmed]) {
        if (attr) [self ghzh_setString:ghzh_replaceAttributedPreservingStyle(attr, cached)];
        else [self ghzh_setString:cached];
        return;
    }
    [self ghzh_setString:string];
    if (cfg.enableAutoTranslate && [GHZHDict looksTranslatableEnglish:trimmed]) {
        __weak typeof(self) weakSelf = self;
        NSAttributedString *savedAttr = attr ? [attr copy] : nil;
        [[GHZHTranslator shared] translateText:trimmed completion:^(NSString * _Nullable translated) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || !translated || [translated isEqualToString:trimmed]) return;
            if (savedAttr) [strongSelf ghzh_setString:ghzh_replaceAttributedPreservingStyle(savedAttr, translated)];
            else [strongSelf ghzh_setString:translated];
        }];
    }
}
@end

#pragma mark - 递归扫描辅助（C 函数，零 Block 循环引用）

static void ghzh_scanViewTree(UIView *v, int depth, int maxDepth, BOOL force, NSUInteger *touched) {
    if (!v || v.hidden || v.alpha < 0.05 || depth > maxDepth) return;
    if ([v isKindOfClass:[UILabel class]]) {
        ghzh_processLabel((UILabel *)v, force);
        if (touched) (*touched)++;
    } else if ([v isKindOfClass:[UITextView class]]) {
        UITextView *tv = (UITextView *)v;
        if (!tv.editable) {
            ghzh_processTextView(tv, NO, force, nil, nil);
            if (touched) (*touched)++;
        }
    } else if ([v isKindOfClass:[WKWebView class]]) {
        WKWebView *wv = (WKWebView *)v;
        ghzh_ensureWebViewBridge(wv);
        [wv evaluateJavaScript:ghzh_webViewInjectedJS() completionHandler:nil];
        if (touched) (*touched)++;
    }

    for (CALayer *layer in v.layer.sublayers) {
        if ([layer isKindOfClass:[CATextLayer class]]) {
            CATextLayer *tl = (CATextLayer *)layer;
            if (tl.string) [tl setString:tl.string];
        }
    }
    for (UIView *sub in v.subviews) {
        ghzh_scanViewTree(sub, depth + 1, maxDepth, force, touched);
    }
}

#pragma mark - UIViewController / UITableViewCell / UICollectionViewCell 扫描补漏

@interface UIViewController (GHZH)
@end

@implementation UIViewController (GHZH)
- (void)ghzh_viewDidAppear:(BOOL)animated {
    [self ghzh_viewDidAppear:animated];
    if (![GHZHConfig shared].enabled) return;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf.view.window) {
            NSUInteger t = 0;
            ghzh_scanViewTree(strongSelf.view, 0, 20, NO, &t);
        }
    });
}
@end

@interface UITableViewCell (GHZH)
@end

@implementation UITableViewCell (GHZH)
- (void)ghzh_layoutSubviews {
    [self ghzh_layoutSubviews];
    if (![GHZHConfig shared].enabled) return;
    ghzh_scanViewTree(self.contentView, 0, 8, NO, NULL);
}
@end

@interface UICollectionViewCell (GHZH)
@end

@implementation UICollectionViewCell (GHZH)
- (void)ghzh_layoutSubviews {
    [self ghzh_layoutSubviews];
    if (![GHZHConfig shared].enabled) return;
    ghzh_scanViewTree(self.contentView, 0, 8, NO, NULL);
}
@end

#pragma mark - WKWebView Hook（覆盖 initWithFrame / initWithCoder / loadHTMLString / loadData / loadRequest）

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
    "if(window.__ghzhInstalled){if(window.__ghzhScan)window.__ghzhScan();return;}window.__ghzhInstalled=true;"
    "var st=document.createElement('style');"
    "st.textContent='.ghzh-ios-tr{margin-top:4px;padding:4px 8px;border-left:3px solid #1677ff;background:rgba(22,119,255,0.08);border-radius:0 4px 4px 0;font-size:0.94em;line-height:1.5;}';"
    "(document.head||document.documentElement).appendChild(st);"
    "var seq=0,pending={};"
    "window.__ghzhDeliver=function(msg){var cb=pending[msg.id];if(cb){delete pending[msg.id];cb(msg.results||[]);}};"
    "function looksEn(t){if(!t||t.length<4||t.length>1500)return false;if(!/[A-Za-z]{3,}/.test(t))return false;if(/^(https?:\\/\\/|git@|npm |pip |python |curl )/i.test(t))return false;var zh=(t.match(/[\\u4e00-\\u9fff]/g)||[]).length;return zh/t.length<0.35;}"
    "var q=[],timer=null;"
    "function flush(){timer=null;if(!q.length)return;var batch=q.splice(0,8);if(q.length)timer=setTimeout(flush,120);"
    "var id='r'+(++seq);pending[id]=function(res){for(var i=0;i<batch.length;i++){var tr=(res[i]||'').trim();if(tr&&tr!==batch[i].t&&!batch[i].el.querySelector(':scope>.ghzh-ios-tr')){var d=document.createElement('div');d.className='ghzh-ios-tr';d.textContent=tr;batch[i].el.appendChild(d);}}};"
    "try{window.webkit.messageHandlers.ghzhBridge.postMessage({id:id,texts:batch.map(function(x){return x.t;})});}catch(e){}}"
    "function scan(){document.querySelectorAll('p,li,h1,h2,h3,h4,td,th,blockquote').forEach(function(el){if(el.dataset.ghzhD)return;if(el.closest('pre,code,kbd,.ghzh-ios-tr'))return;if(el.querySelector('p,div,ul,ol,table,pre'))return;var t=(el.innerText||'').trim();if(!looksEn(t))return;el.dataset.ghzhD='1';q.push({el:el,t:t});});if(q.length&&!timer)timer=setTimeout(flush,120);}"
    "window.__ghzhScan=scan;"
    "setTimeout(scan,350);new MutationObserver(function(){setTimeout(scan,250);}).observe(document.documentElement,{childList:true,subtree:true});"
    "})();";
}

static void ghzh_ensureWebViewBridge(WKWebView *wv) {
    if (!wv || ![GHZHConfig shared].enabled || ![GHZHConfig shared].enableWebView) return;
    if (objc_getAssociatedObject(wv, kGHZHWebInjectedKey)) return;
    objc_setAssociatedObject(wv, kGHZHWebInjectedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    @try {
        WKUserContentController *ucc = wv.configuration.userContentController;
        if (!ucc) return;
        GHZHWebBridge *bridge = [[GHZHWebBridge alloc] init];
        bridge.webView = wv;
        [ucc removeScriptMessageHandlerForName:@"ghzhBridge"];
        [ucc addScriptMessageHandler:bridge name:@"ghzhBridge"];
        WKUserScript *script = [[WKUserScript alloc] initWithSource:ghzh_webViewInjectedJS()
                                                      injectionTime:WKUserScriptInjectionTimeAtDocumentEnd
                                                   forMainFrameOnly:NO];
        [ucc addUserScript:script];
    } @catch (__unused NSException *ex) {}
}

@interface WKWebView (GHZH)
@end

@implementation WKWebView (GHZH)

- (instancetype)ghzh_initWithFrame:(CGRect)frame configuration:(WKWebViewConfiguration *)configuration {
    WKWebView *wv = [self ghzh_initWithFrame:frame configuration:configuration];
    ghzh_ensureWebViewBridge(wv);
    return wv;
}

- (nullable instancetype)ghzh_initWithCoder:(NSCoder *)coder {
    WKWebView *wv = [self ghzh_initWithCoder:coder];
    ghzh_ensureWebViewBridge(wv);
    return wv;
}

- (nullable WKNavigation *)ghzh_loadHTMLString:(NSString *)string baseURL:(nullable NSURL *)baseURL {
    ghzh_ensureWebViewBridge(self);
    WKNavigation *nav = [self ghzh_loadHTMLString:string baseURL:baseURL];
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf evaluateJavaScript:ghzh_webViewInjectedJS() completionHandler:nil];
    });
    return nav;
}

- (nullable WKNavigation *)ghzh_loadData:(NSData *)data MIMEType:(NSString *)MIMEType characterEncodingName:(NSString *)characterEncodingName baseURL:(NSURL *)baseURL {
    ghzh_ensureWebViewBridge(self);
    WKNavigation *nav = [self ghzh_loadData:data MIMEType:MIMEType characterEncodingName:characterEncodingName baseURL:baseURL];
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf evaluateJavaScript:ghzh_webViewInjectedJS() completionHandler:nil];
    });
    return nav;
}

- (nullable WKNavigation *)ghzh_loadRequest:(NSURLRequest *)request {
    ghzh_ensureWebViewBridge(self);
    WKNavigation *nav = [self ghzh_loadRequest:request];
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf evaluateJavaScript:ghzh_webViewInjectedJS() completionHandler:nil];
    });
    return nav;
}

@end

#pragma mark - 主窗口地毯式扫描与视图树诊断

static void ghzh_collectDiagnosticTree(UIView *v,
                                       int depth,
                                       NSMutableDictionary<NSString *, NSNumber *> *classCounts,
                                       NSMutableArray<NSString *> *webViews,
                                       NSMutableArray<NSString *> *samples) {
    if (!v || v.hidden || depth > 28) return;
    NSString *cls = NSStringFromClass([v class]);
    classCounts[cls] = @([classCounts[cls] integerValue] + 1);

    if ([v isKindOfClass:[WKWebView class]]) {
        WKWebView *wv = (WKWebView *)v;
        [webViews addObject:[NSString stringWithFormat:@"WKWebView url=%@ frame=%@",
                             wv.URL.absoluteString ?: @"(html)",
                             NSStringFromCGRect(wv.frame)]];
    }

    if (samples.count < 30) {
        NSString *preview = nil;
        NSString *srcTag = @"";
        if ([v isKindOfClass:[UILabel class]]) {
            preview = ((UILabel *)v).text;
            srcTag = @"label";
        } else if ([v isKindOfClass:[UITextView class]]) {
            preview = ((UITextView *)v).text;
            srcTag = @"textview";
        } else if (v.accessibilityLabel.length > 10) {
            preview = v.accessibilityLabel;
            srcTag = @"a11y";
        }
        if (preview.length > 12 && [GHZHDict looksTranslatableEnglish:preview]) {
            NSString *shortP = preview.length > 64 ? [preview substringToIndex:64] : preview;
            [samples addObject:[NSString stringWithFormat:@"[%@:%@] %@",
                                cls, srcTag, [shortP stringByReplacingOccurrencesOfString:@"\n" withString:@" "]]];
        }
    }

    for (CALayer *layer in v.layer.sublayers) {
        if ([layer isKindOfClass:[CATextLayer class]] && samples.count < 30) {
            id s = ((CATextLayer *)layer).string;
            NSString *p = [s isKindOfClass:[NSAttributedString class]] ? [(NSAttributedString *)s string] : ([s isKindOfClass:[NSString class]] ? s : nil);
            if (p.length > 12 && [GHZHDict looksTranslatableEnglish:p]) {
                NSString *shortP = p.length > 64 ? [p substringToIndex:64] : p;
                [samples addObject:[NSString stringWithFormat:@"[CATextLayer] %@", [shortP stringByReplacingOccurrencesOfString:@"\n" withString:@" "]]];
            }
        }
    }

    for (UIView *sub in v.subviews) {
        ghzh_collectDiagnosticTree(sub, depth + 1, classCounts, webViews, samples);
    }
}

@implementation GHZHUIHook

+ (void)installAllHooks {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        @try {
            ghzh_swizzle([NSBundle class], @selector(localizedStringForKey:value:table:), @selector(ghzh_localizedStringForKey:value:table:));
            ghzh_swizzle([UILabel class], @selector(setText:), @selector(ghzh_setText:));
            ghzh_swizzle([UILabel class], @selector(setAttributedText:), @selector(ghzh_setAttributedText:));
            ghzh_swizzle([UITextView class], @selector(setText:), @selector(ghzh_setText:));
            ghzh_swizzle([UITextView class], @selector(setAttributedText:), @selector(ghzh_setAttributedText:));
            ghzh_swizzle([NSAttributedString class], @selector(drawWithRect:options:context:), @selector(ghzh_drawWithRect:options:context:));
            ghzh_swizzle([NSAttributedString class], @selector(drawInRect:), @selector(ghzh_drawInRect:));
            ghzh_swizzle([UIButton class], @selector(setTitle:forState:), @selector(ghzh_setTitle:forState:));
            ghzh_swizzle([UINavigationItem class], @selector(setTitle:), @selector(ghzh_setTitle:));
            ghzh_swizzle([UITabBarItem class], @selector(setTitle:), @selector(ghzh_setTitle:));
            ghzh_swizzle([UITextField class], @selector(setPlaceholder:), @selector(ghzh_setPlaceholder:));
            ghzh_swizzle([UISearchBar class], @selector(setPlaceholder:), @selector(ghzh_setPlaceholder:));
            ghzh_swizzle([CATextLayer class], @selector(setString:), @selector(ghzh_setString:));
            ghzh_swizzle([UIViewController class], @selector(viewDidAppear:), @selector(ghzh_viewDidAppear:));
            ghzh_swizzle([UITableViewCell class], @selector(layoutSubviews), @selector(ghzh_layoutSubviews));
            ghzh_swizzle([UICollectionViewCell class], @selector(layoutSubviews), @selector(ghzh_layoutSubviews));
            ghzh_swizzle([WKWebView class], @selector(initWithFrame:configuration:), @selector(ghzh_initWithFrame:configuration:));
            ghzh_swizzle([WKWebView class], @selector(initWithCoder:), @selector(ghzh_initWithCoder:));
            ghzh_swizzle([WKWebView class], @selector(loadHTMLString:baseURL:), @selector(ghzh_loadHTMLString:baseURL:));
            ghzh_swizzle([WKWebView class], @selector(loadData:MIMEType:characterEncodingName:baseURL:), @selector(ghzh_loadData:MIMEType:characterEncodingName:baseURL:));
            ghzh_swizzle([WKWebView class], @selector(loadRequest:), @selector(ghzh_loadRequest:));
        } @catch (__unused NSException *ex) {}
    });
}

+ (NSUInteger)scanAndTranslateVisibleViewsInWindow:(nullable UIWindow *)window {
    if (!window || ![GHZHConfig shared].enabled) return 0;
    NSUInteger touched = 0;
    ghzh_scanViewTree(window, 0, 26, YES, &touched);
    return touched;
}

+ (NSString *)collectDiagnosticReportForWindow:(nullable UIWindow *)window {
    if (!window) return @"未找到主窗口";
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSNumber *> *classCounts = [NSMutableDictionary dictionary];
    NSMutableArray<NSString *> *webViews = [NSMutableArray array];
    NSMutableArray<NSString *> *samples = [NSMutableArray array];

    UIViewController *topVC = window.rootViewController;
    while (topVC.presentedViewController) topVC = topVC.presentedViewController;
    if ([topVC isKindOfClass:[UITabBarController class]]) {
        topVC = ((UITabBarController *)topVC).selectedViewController ?: topVC;
    }
    if ([topVC isKindOfClass:[UINavigationController class]]) {
        topVC = ((UINavigationController *)topVC).visibleViewController ?: topVC;
    }

    ghzh_collectDiagnosticTree(window, 0, classCounts, webViews, samples);

    [lines addObject:@"=== GHZH iOS v1.3.1 视图诊断 ==="];
    [lines addObject:[NSString stringWithFormat:@"当前控制器: %@", topVC ? NSStringFromClass([topVC class]) : @"(无)"]];
    [lines addObject:[NSString stringWithFormat:@"翻译统计: %@", [[GHZHTranslator shared] statsSummary]]];
    if (webViews.count > 0) {
        [lines addObject:@"检测到 WKWebView:"];
        for (NSString *w in webViews) [lines addObject:[@"  " stringByAppendingString:w]];
    } else {
        [lines addObject:@"检测到 WKWebView: 无"];
    }
    NSArray *sortedKeys = [classCounts keysSortedByValueUsingComparator:^NSComparisonResult(NSNumber *a, NSNumber *b) {
        return [b compare:a];
    }];
    [lines addObject:@"主要视图类:"];
    for (NSUInteger i = 0; i < MIN((NSUInteger)18, sortedKeys.count); i++) {
        NSString *k = sortedKeys[i];
        [lines addObject:[NSString stringWithFormat:@"  %@ x%@", k, classCounts[k]]];
    }
    [lines addObject:@"当前仍为英文的控件样本:"];
    if (samples.count == 0) [lines addObject:@"  (无)"];
    else [lines addObjectsFromArray:samples];
    return [lines componentsJoinedByString:@"\n"];
}

@end
