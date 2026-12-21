# GitHub 全中文视界 · iOS 巨魔版（arm64 `.dylib`）

面向 **iOS TrollStore（巨魔商店）** 用户的零依赖原生动态库插件，直接注入官方 **GitHub iOS App** 即可使用完整汉化与中文导读功能，**无需越狱、不依赖 CydiaSubstrate / ElleKit**。

## 核心能力

- **零依赖原生 Hook**：纯 Objective-C Runtime 实现（仅链接苹果系统 `Foundation` / `UIKit` / `WebKit`），直接兼容 **TrollFools**、巨魔重签注入与 `insert_dylib`。
- **481 条 GitHub 高频词典 + 30 条正则规则**：导航栏、底部标签栏、按钮、筛选器、设置项、星标页、通知页、相对时间（如 `Updated 2 hours ago` → `更新于 2 小时前`）0ms 即时汉化。
- **未收录英文与仓库简介自动翻译**：异步批量翻译未收录的界面文案与仓库简介（复用 `UITableView` 单元格时带防错位校验），长简介自动识别项目领域分类（如 `【多智能体】`、`【AI智能体】`、`【开发工具】`），严格跳过等宽代码字体、URL 与 `owner/repo` 名称。
- **README / Issue / PR 正文自动双语翻译**：自动向 GitHub App 内置 `WKWebView` 注入翻译脚本，滚动阅读长文档时自动追加中文译文，严格保留 `<pre>` / `<code>` 代码块原样。
- **三重免费容灾 + 可选大模型引擎**：默认 `clients5.google.com` 原生批量 → `translate.googleapis.com` → `MyMemory` 自动容灾，并支持在 App 内配置 DeepSeek / OpenAI 等自定义大模型接口；翻译结果自动持久化缓存到本地 `Caches/GHZHInsightCache.json`。
- **内置可拖动中文悬浮球**：在 GitHub App 内部点击蓝色 `中` 悬浮球（或任意界面**三指双击**）即可打开中文控制面板：开关总汉化、切换纯中文/中英双语、配置大模型 API、查看并清空本地缓存、隐藏悬浮球。

## 巨魔安装与注入方式（二选一）

### 方式一：TrollFools 一键注入（最推荐，直接作用于 App Store 官方 GitHub App）
1. 在已安装巨魔商店（TrollStore）的 iPhone 上安装开源注入工具 **TrollFools**。
2. 从本仓库 [Releases 页面](../../releases) 下载 `GitHubZHInsight-iOS-arm64.dylib`（或解压 `.dylib.zip`）。
3. 打开 **TrollFools** → 找到已安装的 **GitHub** → 点击 **注入（Inject）** → 选中 `GitHubZHInsight-iOS-arm64.dylib`。
4. 重新打开 GitHub App，即可看到蓝色 `中` 悬浮球与实时中文界面。

### 方式二：IPA 注入重签（巨魔 / 轻松签 / ESign / `insert_dylib`）
1. 准备砸壳后的 GitHub `.ipa` 文件与 `GitHubZHInsight-iOS-arm64.dylib`。
2. 在巨魔工具或电脑端使用 `insert_dylib` 将 `GitHubZHInsight-iOS-arm64.dylib` 注入主二进制（`@rpath/GitHubZHInsight.dylib`）并放入 `Frameworks/` 目录，重签打包后用巨魔商店安装即可。

## 透明技术说明与注意事项

- **系统要求**：iOS 14.0 及以上，arm64 架构真机（iPhone / iPad）。
- **SwiftUI 覆盖边界**：GitHub iOS App 同时包含 UIKit、`WKWebView` 与部分纯 SwiftUI 视图；UIKit 列表/导航/简介、`NSBundle` 词条及 `WKWebView` 正文均可直接拦截生效，极少数纯 SwiftUI 自绘文本可能无法被 `UILabel` 钩子捕获。
- **隐私与免责**：插件完全本地运行、无任何私有服务器，API 密钥仅保存在本机 `NSUserDefaults`；仅供个人学习与阅读辅助使用，请勿用于违规用途，详见根目录 [README.md](../README.md)。
