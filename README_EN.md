# GitHub ZH Insight (GitHub 全中文视界)

[简体中文](./README.md) | [English](./README_EN.md)

A lightweight, open-source Manifest V3 browser extension that translates GitHub's navigation, sidebar, and visible UI into Chinese in real time, and injects a **Category Badge + Chinese Title + One-Sentence Purpose Summary** directly outside repository cards (Stars, Repositories, Search, Trending, and Sidebars)—so you can understand what any project does at a glance without clicking into it.

---

## Key Features

- **Real-Time Full-Site Chinese UI**: Instantly translates GitHub navigation bars, side drawers, repo tabs, filters, relative timestamps, and remaining visible English UI text while strictly skipping code blocks and file paths.
- **External Repository Purpose Cards**: Automatically displays a Chinese title and concise purpose summary right on repository list cards (Stars, Trending, Search, Profile Repositories, and Sidebar). Supports both Clean Chinese mode and Bilingual mode.
- **Auto-Fallback for Blank Descriptions**: When a repository card has no visible description, the background worker automatically fetches public metadata and README excerpts from the GitHub REST API to generate a Chinese overview.
- **Dual Translation Engines + Local Cache**:
  - **Zero-Config Free Mode (Default)**: Works out of the box with a 14-day local `chrome.storage.local` cache.
  - **Custom LLM Summarization Mode (Optional)**: Connect any OpenAI-compatible endpoint (DeepSeek, OpenAI, local gateways, etc.) for more natural Chinese titles and summaries.
- **Custom Labels & Portable Cache**: Click "改名" (Rename) on any card to save custom notes, and export/import your Chinese note library as JSON.
- **Automatic Bilingual README Translation**: Translates visible README and issue text while keeping code blocks untouched.

---

## Supported Devices & Browsers

Built purely with standard Web APIs (Manifest V3, zero OS-specific native binaries), **the exact same package works across platforms**:

- **Desktop**: Windows, macOS (both Apple Silicon & Intel), and Linux
  - Tested on: Google Chrome, Microsoft Edge, ego (lite)
  - Compatible with: Brave, Arc, Vivaldi, and other Chromium-based browsers
- **Android**: Works on any Android browser that supports loading standard Chromium extensions (`.crx` / `.zip`), such as Kiwi Browser, Mises, Lemur, or Edge Canary.
- **iOS (TrollStore)**: A standalone zero-dependency `arm64` `.dylib` tweak (`GitHubZHInsight-iOS-arm64.dylib`) is included for injection into the official GitHub iOS app via **TrollFools** or IPA injection. See [ios-tweak/README.md](./ios-tweak/README.md).

---

## Installation (3 Distribution Formats)

Download release assets from the [Releases page](../../releases) or clone this repository:

### Option 1: Single-File `.crx` Drag-and-Drop (Fastest)
1. Open the extensions management page:
   - Chrome / ego: `chrome://extensions`
   - Edge: `edge://extensions`
2. Enable **Developer mode** in the top-right corner.
3. Drag and drop `github-zh-insight-v1.2.8.crx` onto the page and confirm installation.

### Option 2: Unpacked Folder (Recommended for Development & Customization)
1. Clone this repository, or download `github-zh-insight-v1.2.8.zip` and **extract it into a folder** containing `manifest.json`.
2. Enable **Developer mode** on `chrome://extensions` (or `edge://extensions`), click **Load unpacked**, and select the extracted folder.

> **Note on `.zip` Archives**: Chromium browsers do not natively accept dragging raw `.zip` files onto `chrome://extensions`. Extract the `.zip` first to load as a folder, or use the `.crx` file for single-file drag-and-drop installation.

---

## Usage Guide

1. Visit any GitHub page (e.g., your Stars page, Trending, or Search) to see the localized UI and repository summary cards immediately.
2. Click the extension icon in your browser toolbar to open the control panel:
   - Toggle UI translation, full-page fallback translation, external repo cards, and automatic README translation.
   - Switch between Clean Chinese and Bilingual display modes.
   - Switch between Free Mode and Custom LLM Mode (enter your own API Base URL, API Key, and Model).
   - Optionally enter a read-only GitHub Personal Access Token (PAT) to avoid the 60 req/hr unauthenticated GitHub API rate limit when resolving repos without descriptions.
   - Export, import, or clear the local cache.
3. Use the compact floating dock in the bottom-right corner on GitHub pages to pause/resume or trigger README translation at any time.

---

## Privacy, Risk Notice & Prohibited Uses (Important)

Please read carefully before installing, modifying, or redistributing this extension:

### 1. Privacy & Data Handling
- **100% Local & Serverless**: This extension has **no proprietary backend server** and does not collect, track, or upload your GitHub credentials, cookies, or browsing history.
- All preferences, optional API keys, and caches are stored strictly locally in your browser's `chrome.storage.local`.
- Public text sent for translation goes directly from your browser to either the public translation endpoint (Free Mode) or the LLM API endpoint you configure. **Do not enable automatic translation on confidential or sensitive private repositories.**
- If you supply a GitHub PAT, use minimal public read-only scopes and never share or commit your token.

### 2. Risks & Disclaimer
- **Translation Accuracy**: Automated translations and LLM summaries may contain inaccuracies or nuance loss. Always refer to the original repository documentation and license for authoritative details.
- **Third-Party Rate Limits**: Public translation endpoints and unauthenticated GitHub API calls are subject to third-party rate limits and network availability.
- **UI Changes**: GitHub frequently updates its frontend DOM structure; minor layout adjustments may occasionally be needed.
- **No Affiliation / As-Is**: This is an independent community open-source tool with no affiliation with or endorsement by GitHub, Inc. Provided "AS IS" without warranty of any kind.

### 3. Intended & Prohibited Uses
- **Intended Use**: Personal learning, open-source discovery, reading assistance, and non-commercial productivity research.
- **Prohibited Uses**:
  - Do **not** modify or use this project for high-frequency scraping, automated bulk harvesting, API flooding, or bypassing GitHub or third-party access controls / anti-abuse mechanisms.
  - Do **not** use this project for any activity that violates applicable laws, infringes intellectual property, or breaches the GitHub Terms of Service.
  - Do **not** resell this open-source project as an official GitHub product or redistribute modified builds containing malicious code.

---

## Acknowledgements & Inspiration

The product design and architecture of this project were inspired by the following outstanding open-source community projects. Sincere thanks to their authors and contributors:

- [FluentRead/FluentRead](https://github.com/FluentRead/FluentRead) — inspired the multi-engine translation architecture, local persistent caching, and non-intrusive bilingual reading experience.
- [setube/github-chinese](https://github.com/setube/github-chinese) — inspired the GitHub UI terminology dictionary and localization coverage approach.

> **Independent Implementation Notice**: All source code in this repository is written cleanly from scratch as a lightweight Manifest V3 extension without copying source code from the projects above, and is independently released under the MIT License.

---

## License

Released under the [MIT License](./LICENSE). Issues and Pull Requests are welcome.
