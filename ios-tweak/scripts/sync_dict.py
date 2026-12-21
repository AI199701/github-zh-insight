import json, re, os

DICT_JS = r"C:\Users\ltl12\.gemini\antigravity\scratch\github-zh-insight\src\dict-ui.js"
OUT_H = r"C:\Users\ltl12\.gemini\antigravity\scratch\github-zh-insight\ios-tweak\src\GHZHDict.h"
OUT_M = r"C:\Users\ltl12\.gemini\antigravity\scratch\github-zh-insight\ios-tweak\src\GHZHDict.m"

os.makedirs(os.path.dirname(OUT_H), exist_ok=True)
src = open(DICT_JS, encoding="utf-8").read()

# Extract window.GHZH_UI_EXACT = { ... };
m = re.search(r"window\.GHZH_UI_EXACT\s*=\s*\{([\s\S]*?)\n\};", src)
assert m, "GHZH_UI_EXACT not found"
exact_block = m.group(1)

pairs = []
seen = set()
for km in re.finditer(r'"((?:[^"\\]|\\.)*)"\s*:\s*"((?:[^"\\]|\\.)*)"', exact_block):
    k = json.loads('"' + km.group(1) + '"')
    v = json.loads('"' + km.group(2) + '"')
    if k not in seen:
        seen.add(k)
        pairs.append((k, v))

# Add iOS GitHub App specific native UI terms
ios_extra = [
    ("Home", "首页"),
    ("Notifications", "通知"),
    ("Explore", "发现"),
    ("Profile", "个人"),
    ("My Work", "我的工作"),
    ("Favorites", "收藏夹"),
    ("Shortcuts", "快捷入口"),
    ("Recent", "最近访问"),
    ("Trending Repositories", "热门趋势仓库"),
    ("Awesome Lists", "精选资源合集"),
    ("Starred Repositories", "星标仓库"),
    ("Browse code", "浏览代码"),
    ("View Code", "查看代码"),
    ("Commits", "提交记录"),
    ("Releases", "版本发布"),
    ("Pull Requests", "拉取请求"),
    ("Discussions", "讨论区"),
    ("Watchers", "关注者"),
    ("Stargazers", "星标用户"),
    ("Forks", "复刻"),
    ("Share", "分享"),
    ("Copy Link", "复制链接"),
    ("Open in Safari", "在 Safari 中打开"),
    ("Filter", "筛选"),
    ("Inbox", "收件箱"),
    ("Saved", "已收藏"),
    ("Done", "已完成"),
    ("Participating", "我参与的"),
    ("Mentioned", "提及我的"),
    ("Assigned", "指派给我"),
    ("Review Requested", "待我审查"),
    ("Search GitHub", "搜索 GitHub"),
    ("Jump to", "跳转到"),
    ("Cancel", "取消"),
    ("Back", "返回"),
    ("Edit", "编辑"),
    ("Save", "保存"),
    ("Settings", "设置"),
    ("Appearance", "外观"),
    ("App Icon", "应用图标"),
    ("Sign Out", "退出登录"),
    ("Add Account", "添加账号"),
    ("No Description", "暂无简介"),
    ("No description provided", "暂无项目简介"),
    ("Read more", "阅读全文"),
    ("Show more", "显示更多"),
    ("View all", "查看全部"),
    ("All", "全部"),
    ("Open", "开启中"),
    ("Closed", "已关闭"),
    ("Merged", "已合并"),
    ("Draft", "草稿"),
    ("Public", "公开"),
    ("Private", "私有"),
    ("Archived", "已归档"),
    ("Star", "标星"),
    ("Starred", "已标星"),
    ("Watch", "关注"),
    ("Watching", "已关注"),
    ("Follow", "关注"),
    ("Following", "正在关注"),
    ("Followers", "粉丝")
]
for k, v in ios_extra:
    if k not in seen:
        seen.add(k)
        pairs.append((k, v))

def objc_esc(s):
    return s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")

with open(OUT_H, "w", encoding="utf-8") as f:
    f.write("""#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface GHZHDict : NSObject
+ (nullable NSString *)translateExactOrPattern:(NSString *)raw;
+ (NSString *)detectCategoryForText:(NSString *)text;
+ (BOOL)looksTranslatableEnglish:(NSString *)text;
@end

NS_ASSUME_NONNULL_END
""")

lines = []
for k, v in pairs:
    lines.append(f'            @"{objc_esc(k)}": @"{objc_esc(v)}",')

with open(OUT_M, "w", encoding="utf-8") as f:
    f.write("""#import "GHZHDict.h"

@implementation GHZHDict

+ (NSDictionary<NSString *, NSString *> *)exactMap {
    static NSDictionary<NSString *, NSString *> *map = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        map = @{
""" + "\n".join(lines) + """
        };
    });
    return map;
}

+ (NSArray<NSArray *> *)patternRules {
    static NSArray<NSArray *> *rules = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSArray<NSArray<NSString *> *> *specs = @[
            @[@"^Updated\\\\s+(\\\\d+)\\\\s+seconds?\\\\s+ago$", @"更新于 $1 秒前"],
            @[@"^Updated\\\\s+(\\\\d+)\\\\s+minutes?\\\\s+ago$", @"更新于 $1 分钟前"],
            @[@"^Updated\\\\s+(\\\\d+)\\\\s+hours?\\\\s+ago$", @"更新于 $1 小时前"],
            @[@"^Updated\\\\s+(\\\\d+)\\\\s+days?\\\\s+ago$", @"更新于 $1 天前"],
            @[@"^Updated\\\\s+(\\\\d+)\\\\s+weeks?\\\\s+ago$", @"更新于 $1 周前"],
            @[@"^Updated\\\\s+(\\\\d+)\\\\s+months?\\\\s+ago$", @"更新于 $1 个月前"],
            @[@"^Updated\\\\s+(\\\\d+)\\\\s+years?\\\\s+ago$", @"更新于 $1 年前"],
            @[@"^Updated\\\\s+yesterday$", @"更新于昨天"],
            @[@"^Updated\\\\s+on\\\\s+(.+)$", @"更新于 $1"],
            @[@"^(\\\\d+)\\\\s+seconds?\\\\s+ago$", @"$1 秒前"],
            @[@"^(\\\\d+)\\\\s+minutes?\\\\s+ago$", @"$1 分钟前"],
            @[@"^(\\\\d+)\\\\s+hours?\\\\s+ago$", @"$1 小时前"],
            @[@"^(\\\\d+)\\\\s+days?\\\\s+ago$", @"$1 天前"],
            @[@"^(\\\\d+)\\\\s+weeks?\\\\s+ago$", @"$1 周前"],
            @[@"^(\\\\d+)\\\\s+months?\\\\s+ago$", @"$1 个月前"],
            @[@"^(\\\\d+)\\\\s+years?\\\\s+ago$", @"$1 年前"],
            @[@"^(\\\\d+[.,\\\\d]*[kKmM]?)\\\\s+stars?$", @"$1 星标"],
            @[@"^(\\\\d+[.,\\\\d]*[kKmM]?)\\\\s+forks?$", @"$1 复刻"],
            @[@"^(\\\\d+[.,\\\\d]*[kKmM]?)\\\\s+watching$", @"$1 关注"],
            @[@"^(\\\\d+[.,\\\\d]*[kKmM]?)\\\\s+results?$", @"共 $1 条结果"],
            @[@"^(\\\\d+)\\\\s+repositor(?:y|ies)$", @"$1 个仓库"],
            @[@"^(\\\\d+[.,\\\\d]*)\\\\s+comments?$", @"$1 条评论"],
            @[@"^(\\\\d+[.,\\\\d]*)\\\\s+commits?$", @"$1 次提交"],
            @[@"^Forked\\\\s+from\\\\s+(.+)$", @"复刻自 $1"],
            @[@"^(.+?)\\\\s+license$", @"$1 开源协议"],
            @[@"^(\\\\d+[.,\\\\d]*)\\\\s+contributions?\\\\s+in\\\\s+the\\\\s+last\\\\s+year$", @"过去一年共有 $1 次贡献"],
            @[@"^Created\\\\s+(\\\\d+[.,\\\\d]*)\\\\s+commits?\\\\s+in\\\\s+(\\\\d+[.,\\\\d]*)\\\\s+repositor(?:y|ies)$", @"在 $2 个仓库中提交了 $1 次代码"],
            @[@"^Created\\\\s+(\\\\d+[.,\\\\d]*)\\\\s+repositor(?:y|ies)$", @"新建了 $1 个仓库"],
            @[@"^Good\\\\s+morning,\\\\s*(.+)$", @"早上好，$1"],
            @[@"^Good\\\\s+afternoon,\\\\s*(.+)$", @"下午好，$1"],
            @[@"^Good\\\\s+evening,\\\\s*(.+)$", @"晚上好，$1"]
        ];
        NSMutableArray *compiled = [NSMutableArray arrayWithCapacity:specs.count];
        for (NSArray<NSString *> *s in specs) {
            NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:s[0]
                                                                                options:NSRegularExpressionCaseInsensitive
                                                                                  error:nil];
            if (re) [compiled addObject:@[re, s[1]]];
        }
        rules = [compiled copy];
    });
    return rules;
}

+ (nullable NSString *)translateExactOrPattern:(NSString *)raw {
    if (!raw || raw.length == 0 || raw.length > 160) return nil;
    NSString *trimmed = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) return nil;

    NSString *exact = [self exactMap][trimmed];
    if (exact) return exact;

    NSRange fullRange = NSMakeRange(0, trimmed.length);
    for (NSArray *item in [self patternRules]) {
        NSRegularExpression *re = item[0];
        NSString *tmpl = item[1];
        if ([re firstMatchInString:trimmed options:0 range:fullRange]) {
            return [re stringByReplacingMatchesInString:trimmed options:0 range:fullRange withTemplate:tmpl];
        }
    }
    return nil;
}

+ (NSString *)detectCategoryForText:(NSString *)text {
    if (!text) return @"开源项目";
    NSString *low = text.lowercaseString;
    NSArray<NSArray<NSString *> *> *cats = @[
        @[@"多智能体", @"multi-agent|multiagent|swarm|orchestrat|agent-team|autogen|langgraph|metagpt"],
        @[@"AI智能体", @"agent|claude-code|codex|openclaw|mcp|skill"],
        @[@"大模型工具", @"llm|gpt|claude|gemini|deepseek|openai|ollama|prompt|rag"],
        @[@"视频音频", @"video|audio|tts|voice|ffmpeg|subtitle|music"],
        @[@"图像设计", @"image|design|canvas|figma|3d|blender"],
        @[@"浏览器插件", @"browser|extension|chrome|firefox|userscript|playwright"],
        @[@"开发工具", @"framework|sdk|cli|compiler|runtime|library|database|docker|api"],
        @[@"安全逆向", @"security|reverse|pentest|ctf|frida|trollstore|dylib"],
        @[@"资源合集", @"awesome|curated|collection|guide|tutorial"]
    ];
    for (NSArray<NSString *> *c in cats) {
        NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:c[1] options:NSRegularExpressionCaseInsensitive error:nil];
        if ([re firstMatchInString:low options:0 range:NSMakeRange(0, low.length)]) {
            return c[0];
        }
    }
    return @"开源项目";
}

+ (BOOL)looksTranslatableEnglish:(NSString *)text {
    if (!text) return NO;
    NSString *t = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (t.length < 3 || t.length > 1200) return NO;

    NSUInteger zhCount = 0;
    NSUInteger enCount = 0;
    for (NSUInteger i = 0; i < t.length; i++) {
        unichar ch = [t characterAtIndex:i];
        if (ch >= 0x4E00 && ch <= 0x9FFF) zhCount++;
        else if ((ch >= 'A' && ch <= 'Z') || (ch >= 'a' && ch <= 'z')) enCount++;
    }
    if (enCount < 3) return NO;
    if ((double)zhCount / (double)t.length >= 0.35) return NO;

    // 跳过 URL、命令、owner/repo、单单词用户名、文件名、版本号、commit 哈希、搜索语法、常见编程语言名
    static NSRegularExpression *skipRe = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        skipRe = [NSRegularExpression regularExpressionWithPattern:
            @"^(https?://|git@|npm |pnpm |pip |python |node |docker |curl |v?\\\\d+\\\\.\\\\d+|[0-9a-f]{7,40}$|[a-z0-9._-]+/[a-z0-9._-]+$|[a-z0-9_.-]+\\\\.(js|ts|py|go|rs|swift|m|h|c|cpp|md|json|yml|yaml|plist|dylib|ipa|zip|crx|png|jpg|svg)$|(is|in|org|user|repo|contributed-by):|@[a-z0-9_-]+$|^(JavaScript|TypeScript|Python|Swift|Objective-C|Rust|Go|Java|HTML|CSS|Shell|C\\\\+\\\\+|C#|PHP|Ruby|Kotlin|Dart|Vue|GitHub|Copilot|MIT|GPL|Apache)$)"
            options:NSRegularExpressionCaseInsensitive
            error:nil];
    });
    if ([skipRe firstMatchInString:t options:0 range:NSMakeRange(0, t.length)]) return NO;

    // 跳过单个纯小写/驼峰标识符（极可能是分支名/用户名/文件夹名），但允许含空格的短语或首字母大写的 UI 词
    if ([t rangeOfString:@" "].location == NSNotFound) {
        if ([t rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"_-./#"]].location != NSNotFound) {
            return NO;
        }
        unichar first = [t characterAtIndex:0];
        if (first >= 'a' && first <= 'z') return NO;
    }

    return YES;
}

@end
""")

print(f"Synced {len(pairs)} UI dictionary entries -> {OUT_M}")
