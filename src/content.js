// GitHub 全中文视界 - 页面实时汉化 + 仓库外部中文标题与用途卡片注入

(() => {
  const SKIP_TAGS = new Set([
    "SCRIPT", "STYLE", "NOSCRIPT", "CODE", "PRE", "KBD", "SAMP", "VAR",
    "TEXTAREA", "INPUT", "SELECT", "OPTION", "SVG", "PATH", "CANVAS", "IMG"
  ]);

  const NON_REPO_FIRST_SEGMENTS = new Set([
    "settings", "notifications", "explore", "trending", "topics", "collections",
    "events", "sponsors", "marketplace", "pricing", "features", "enterprise",
    "login", "signup", "join", "logout", "search", "pulls", "issues", "codespaces",
    "stars", "orgs", "organizations", "new", "import", "about", "site", "security",
    "customer-stories", "solutions", "team", "apps", "copilot", "dashboard",
    "account", "watching", "sessions", "password_reset", "users", "gists"
  ]);

  let settings = {
    enabled: true,
    enableUiTranslation: true,
    enableRepoCards: true,
    enableReadmeAuto: true,
    enableFullAutoTranslate: true,
    displayMode: "replace"
  };

  let scanTimer = null;
  let readmeTranslated = false;

  function sendMsg(msg) {
    return new Promise((resolve) => {
      try {
        chrome.runtime.sendMessage(msg, (resp) => {
          if (chrome.runtime.lastError) {
            resolve({ ok: false, error: chrome.runtime.lastError.message });
          } else {
            resolve(resp || { ok: false });
          }
        });
      } catch (e) {
        resolve({ ok: false, error: String(e) });
      }
    });
  }

  function isInsideProtectedZone(el) {
    if (!el || el.nodeType !== 1) return false;
    return Boolean(
      el.closest(
        ".ghzh-widget, .ghzh-dock, .ghzh-inline-badge, .ghzh-dir-hint, .blob-code, .blob-wrapper, .react-code-text, .highlight, pre, code, .js-file-line-container, [data-testid='code-cell'], .QueryBuilder, [class*='QueryBuilder'], [class*='SearchInput'], [role='combobox'], [contenteditable='true'], [data-testid='search-input'], [data-testid='query-builder-test'], [data-testid*='filter-input']"
      )
    );
  }

  // ==================== 1. 全站界面导航与按钮词典汉化 ====================
  function matchUiDict(raw) {
    const t = raw.trim();
    if (!t || t.length > 90) return null;
    if (/^[\d\s,.\-+%:/#]+$/.test(t)) return null;
    if (window.GHZH_UI_EXACT && Object.prototype.hasOwnProperty.call(window.GHZH_UI_EXACT, t)) {
      return window.GHZH_UI_EXACT[t];
    }
    if (window.GHZH_UI_PATTERNS) {
      for (const [re, rep] of window.GHZH_UI_PATTERNS) {
        if (re.test(t)) return t.replace(re, rep);
      }
    }
    return null;
  }

  function translateUiTree(root = document.body) {
    if (!settings.enabled || !settings.enableUiTranslation || !root) return;

    const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, {
      acceptNode(node) {
        if (!node.nodeValue || !node.nodeValue.trim()) return NodeFilter.FILTER_REJECT;
        const p = node.parentElement;
        if (!p || SKIP_TAGS.has(p.tagName)) return NodeFilter.FILTER_REJECT;
        if (isInsideProtectedZone(p)) return NodeFilter.FILTER_REJECT;
        // 避免误翻代码仓库文件名和用户账号名
        if (p.closest(".markdown-body, .react-directory-row-name-cell-large-screen, .react-directory-row-name-cell-small-screen, [data-testid='repo-name']")) {
          return NodeFilter.FILTER_REJECT;
        }
        return NodeFilter.FILTER_ACCEPT;
      }
    });

    const nodes = [];
    let cur;
    while ((cur = walker.nextNode())) nodes.push(cur);

    for (const n of nodes) {
      const p = n.parentElement;
      if (!p) continue;
      const orig = n.nodeValue;
      // 特殊处理顶部搜索框 "Type <kbd>/</kbd> to search"，避免把动词 Type 误译成“类型”
      if (orig.trim() === "Type" && p.closest("qbsearch-input, [data-target='qbsearch-input.inputButton'], .AppHeader-search, button")) {
        const sibText = (p.innerText || p.textContent || "").toLowerCase();
        if (sibText.includes("search") || sibText.includes("搜索")) {
          const leading = orig.match(/^\s*/)[0];
          const trailing = orig.match(/\s*$/)[0];
          n.nodeValue = leading + "按" + trailing;
          continue;
        }
      }
      const translated = matchUiDict(orig);
      if (translated && translated !== orig.trim()) {
        if (!p.dataset.ghzhOrigTitle) p.dataset.ghzhOrigTitle = orig.trim();
        const leading = orig.match(/^\s*/)[0];
        const trailing = orig.match(/\s*$/)[0];
        n.nodeValue = leading + translated + trailing;
      }
    }

    // 翻译悬浮提示（tool-tip / role="tooltip" / title / aria-label）
    translateTooltipsAndMenus(root);

    // 翻译常见输入框 placeholder / data-placeholder（词典未命中的英文占位符自动调用翻译）
    root.querySelectorAll("input[placeholder], textarea[placeholder], [data-placeholder]").forEach((inp) => {
      if (inp.dataset.ghzhPhDone) return;
      const attr = inp.hasAttribute("placeholder") ? "placeholder" : "data-placeholder";
      const ph = (inp.getAttribute(attr) || "").trim();
      if (!ph) return;
      const hit = matchUiDict(ph);
      if (hit) {
        inp.dataset.ghzhPhDone = "1";
        inp.setAttribute(attr, hit);
      } else if (settings.enableFullAutoTranslate && looksTranslatableEnglish(ph)) {
        inp.dataset.ghzhPhDone = "1";
        sendMsg({ type: "TRANSLATE_TEXT", text: ph }).then((resp) => {
          if (resp.ok && resp.translated && resp.translated !== ph) {
            inp.setAttribute(attr, resp.translated);
          }
        });
      }
    });

    // 翻译 relative-time 相对时间（兼容 Shadow DOM 与原生 lang 属性，去除多余的 "on "）
    root.querySelectorAll("relative-time").forEach((rt) => {
      if (rt.getAttribute("lang") !== "zh-CN") {
        rt.setAttribute("lang", "zh-CN");
      }
      const cleanRel = (s) => {
        const trimmed = s.replace(/^on\s+/i, "").trim();
        return matchUiDict(trimmed) || trimmed;
      };
      if (rt.shadowRoot && rt.shadowRoot.textContent) {
        const st = rt.shadowRoot.textContent.trim();
        const next = cleanRel(st);
        if (next && next !== st) rt.shadowRoot.textContent = next;
      } else {
        const txt = (rt.textContent || "").trim();
        const next = cleanRel(txt);
        if (next && next !== txt) rt.textContent = next;
      }
    });
  }

  // 专门处理悬浮提示（tool-tip、role=tooltip、title）和弹出下拉菜单（role=menu/menuitem/anchored-position）
  function translateTooltipsAndMenus(root = document.body) {
    if (!settings.enabled || !root) return;

    const tipNodes = root.querySelectorAll(
      "tool-tip, [role='tooltip'], [role='menuitem'], [role='menuitemcheckbox'], [role='menuitemradio'], [role='menu'] span, [role='menu'] a, [role='listbox'] span, anchored-position span, anchored-position a"
    );
    tipNodes.forEach((el) => {
      if (isInsideProtectedZone(el)) return;
      if (el.childElementCount > 0) return;
      const raw = (el.textContent || "").trim();
      if (!raw || raw.length > 120) return;
      const dictHit = matchUiDict(raw);
      if (dictHit && dictHit !== raw) {
        el.textContent = dictHit;
        el.dataset.ghzhTipDone = "1";
        return;
      }
      if (settings.enableFullAutoTranslate && !el.dataset.ghzhTipDone && looksTranslatableEnglish(raw)) {
        el.dataset.ghzhTipDone = "1";
        sendMsg({ type: "TRANSLATE_TEXT", text: raw }).then((resp) => {
          if (resp.ok && resp.translated && resp.translated !== raw) {
            el.textContent = resp.translated;
          }
        });
      }
    });

    // 原生 title 属性悬浮提示词典替换
    root.querySelectorAll("[title]").forEach((el) => {
      if (isInsideProtectedZone(el) || el.dataset.ghzhTitleAttrDone) return;
      const raw = (el.getAttribute("title") || "").trim();
      if (!raw || raw.length > 120) return;
      const hit = matchUiDict(raw);
      if (hit && hit !== raw) {
        el.setAttribute("title", hit);
        el.dataset.ghzhTitleAttrDone = "1";
      }
    });
  }

  // ==================== 2. 仓库识别与外部中文标题/用途卡片注入 ====================
  function parseRepoFullName(href) {
    if (!href) return null;
    try {
      const u = new URL(href, location.origin);
      if (u.origin !== "https://github.com") return null;
      const parts = u.pathname.replace(/^\/+|\/+$/g, "").split("/");
      if (parts.length !== 2) return null;
      const [owner, repo] = parts;
      if (!owner || !repo) return null;
      if (NON_REPO_FIRST_SEGMENTS.has(owner.toLowerCase())) return null;
      if (repo.includes(".") && /\.(png|jpg|svg|css|js|ico)$/i.test(repo)) return null;
      return `${owner}/${repo}`;
    } catch (_) {
      return null;
    }
  }

  const IGNORED_DESC_RE =
    /there was an error while loading|something went wrong|please reload this page|加载时出错|请重新加载此页面|unable to load/i;

  function isValidDescEl(el) {
    if (!el) return false;
    // 严格排除标题、链接与隐藏菜单：绝不能把可点击的仓库标题链接当成简介隐藏掉
    if (
      el.closest(
        ".ghzh-widget, a, h1, h2, h3, h4, .search-title, [data-testid='repo-name'], details, details-menu, details-dialog, include-fragment, dialog, modal-dialog, [hidden], .d-none, .js-toggler-container, .js-social-form, .js-user-list-menu-content, [role='menu'], [role='dialog']"
      )
    ) {
      return false;
    }
    const txt = (el.innerText || el.textContent || "").trim();
    if (!txt || txt.length < 2) return false;
    if (/^[a-z0-9._-]+\/[a-z0-9._-]+$/i.test(txt)) return false;
    if (IGNORED_DESC_RE.test(txt)) return false;
    return true;
  }

  function extractCardDescAndTopics(container) {
    if (!container) return { pageDesc: "", descEl: null, topics: [] };
    let pageDesc = "";
    let descEl = null;
    // 严格按优先级查找真实仓库简介（移除 .search-match，避免搜索页误抓仓库标题链接！）
    const descSelectors = [
      "p[itemprop='description']",
      "[data-testid='repo-description']",
      "[data-testid*='description']",
      "[class*='Description']",
      "[class*='description']",
      "p.col-9",
      "p.f4.my-3",
      "p.d-inline-block.color-fg-muted",
      "p.color-fg-muted"
    ];
    for (const sel of descSelectors) {
      const candidates = container.querySelectorAll(sel);
      for (const el of candidates) {
        if (isValidDescEl(el) && !el.querySelector("a[href]")) {
          pageDesc = (el.innerText || el.textContent || "").trim();
          descEl = el;
          break;
        }
      }
      if (pageDesc) break;
    }
    // 兜底适配新版 /repos 列表行：找行内独立的文本描述块（排除仓库名、私有标签、语言、更新时间）
    if (!pageDesc) {
      const blocks = container.querySelectorAll("div, span");
      for (const el of blocks) {
        if (el.childElementCount > 0 || !isValidDescEl(el)) continue;
        if (el.closest("a, button, h1, h2, h3, h4, relative-time, .Label, [class*='Label']")) continue;
        const t = (el.innerText || el.textContent || "").trim();
        if (t.length < 8 || t.length > 400) continue;
        if (/^(公开|私有|Public|Private|更新于|Updated|JavaScript|TypeScript|Python|Go|Rust)/i.test(t)) continue;
        if (/^[\d\s,.\-·•]+$/.test(t)) continue;
        pageDesc = t;
        descEl = el;
        break;
      }
    }
    const topics = [];
    container.querySelectorAll("a.topic-tag, a[data-octo-click='topic_click']").forEach((a) => {
      if (a.closest("details, details-menu, [hidden]")) return;
      const t = (a.innerText || "").trim();
      if (t) topics.push(t);
    });
    return { pageDesc, descEl, topics };
  }

  function renderRepoWidget(hostEl, fullName, mode, data, isLoading = false, anchorEl = null, origDescEl = null) {
    // 彻底去掉多余的“正在解析中文用途…”占位框：仅在解析完成有结果时渲染，或点击“刷新”时只更新原卡片文字
    const scopeRoot = hostEl.closest("main, aside, dialog, [role='dialog']") || document.body;
    let widget =
      hostEl.querySelector(`.ghzh-widget[data-repo="${CSS.escape(fullName)}"]`) ||
      (mode === "card"
        ? (hostEl.closest("li, article, [class*='ListItem'], [class*='ItemRow'], div.border-bottom") || hostEl).querySelector(
            `.ghzh-widget[data-repo="${CSS.escape(fullName)}"]`
          )
        : null);

    if (isLoading) {
      if (widget) {
        const titleNode = widget.querySelector(".ghzh-title");
        if (titleNode) titleNode.textContent = "正在刷新…";
      }
      return widget;
    }

    if (!widget) {
      // 同一区域（如 main 列表）防重复
      if (mode === "card" && scopeRoot.querySelector(`.ghzh-widget.ghzh-mode-card[data-repo="${CSS.escape(fullName)}"]`)) {
        return null;
      }
      widget = document.createElement(mode === "compact" ? "span" : "div");
      widget.className = `ghzh-widget ghzh-mode-${mode}`;
      widget.dataset.repo = fullName;
      if (mode !== "compact" && anchorEl && anchorEl.parentElement) {
        anchorEl.insertAdjacentElement("afterend", widget);
      } else {
        hostEl.appendChild(widget);
      }
    }

    const cat = data.category || "开源项目";
    const title = data.zhTitle || fullName;
    const summary = data.zhSummary || "";

    if (mode === "compact") {
      widget.title = `${fullName}\n用途：${summary || title}`;
      widget.innerHTML = `<span class="ghzh-pill-title">${escapeHtml(title)}</span>`;
      return widget;
    }

    // 在纯中文模式下，仅隐藏纯文本原始英文简介，绝不隐藏任何包含链接或标题的元素
    const origIsChinese = data.rawDesc && /[\u4e00-\u9fff]/.test(data.rawDesc) && (data.rawDesc.match(/[\u4e00-\u9fff]/g) || []).length / Math.max(1, data.rawDesc.length) >= 0.35;
    if (origDescEl && !origDescEl.closest("a, h1, h2, h3, h4, .search-title") && !origDescEl.querySelector("a[href]")) {
      if (settings.displayMode === "replace" && summary && !origIsChinese) {
        origDescEl.classList.add("ghzh-hidden-orig");
      } else {
        origDescEl.classList.remove("ghzh-hidden-orig");
      }
    }

    const origLine =
      settings.displayMode === "bilingual" && data.rawDesc && !origIsChinese
        ? `<div class="ghzh-raw-desc">原文：${escapeHtml(data.rawDesc)}</div>`
        : "";

    const isDuplicateChinese =
      data.rawDesc &&
      summary &&
      data.rawDesc.trim() === summary.trim() &&
      /[\u4e00-\u9fff]/.test(data.rawDesc);

    const summaryHtml =
      summary && !isDuplicateChinese ? `<div class="ghzh-summary">${escapeHtml(summary)}</div>` : "";

    const repoHref = `https://github.com/${fullName}`;
    widget.innerHTML = `
      <div class="ghzh-card-top">
        <span class="ghzh-cat">${escapeHtml(cat)}</span>
        <a class="ghzh-title" href="${escapeHtml(repoHref)}">${escapeHtml(title)}</a>
        <span class="ghzh-actions">
          <button type="button" class="ghzh-btn-mini" data-act="edit" title="自定义中文备注">改名</button>
          <button type="button" class="ghzh-btn-mini" data-act="refresh" title="重新翻译总结">刷新</button>
        </span>
      </div>
      ${summaryHtml}
      ${origLine}
    `;

    widget.querySelector("[data-act='edit']")?.addEventListener("click", async (e) => {
      e.preventDefault();
      e.stopPropagation();
      const newTitle = prompt(`为 ${fullName} 设置中文标题：`, data.zhTitle || "");
      if (newTitle === null) return;
      const newSummary = prompt(`为 ${fullName} 设置一句话中文用途：`, data.zhSummary || "");
      if (newSummary === null) return;
      const resp = await sendMsg({
        type: "SAVE_CUSTOM_REPO",
        payload: { fullName, zhTitle: newTitle.trim(), zhSummary: newSummary.trim(), category: data.category }
      });
      if (resp.ok) renderRepoWidget(hostEl, fullName, mode, resp.data, false, anchorEl, origDescEl);
    });

    widget.querySelector("[data-act='refresh']")?.addEventListener("click", async (e) => {
      e.preventDefault();
      e.stopPropagation();
      renderRepoWidget(hostEl, fullName, mode, data, true, anchorEl, origDescEl);
      const resp = await sendMsg({
        type: "ANALYZE_REPO",
        payload: { fullName, pageDesc: data.rawDesc || "", forceRefresh: true }
      });
      if (resp.ok) renderRepoWidget(hostEl, fullName, mode, resp.data, false, anchorEl, origDescEl);
    });

    return widget;
  }

  function escapeHtml(s) {
    return String(s || "")
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;");
  }

  async function processRepoTarget(hostEl, fullName, mode, pageDesc, topics, anchorEl = null, descEl = null) {
    if (!hostEl || hostEl.dataset.ghzhRepoProcessed === fullName) return;
    // 防重复：同一列表项或主列表内已有该仓库卡片则直接跳过
    const itemScope = hostEl.closest("li, article, [class*='ListItem'], [class*='ItemRow'], div.border-bottom") || hostEl;
    if (itemScope.querySelector(`.ghzh-widget[data-repo="${CSS.escape(fullName)}"]`)) return;
    hostEl.dataset.ghzhRepoProcessed = fullName;

    // 静默后台解析，解析完直接展示清晰中文用途卡片（不渲染多余的“正在解析中文用途…”占位框）
    const resp = await sendMsg({
      type: "ANALYZE_REPO",
      payload: { fullName, pageDesc, topics }
    });
    if (resp.ok && resp.data) {
      renderRepoWidget(hostEl, fullName, mode, resp.data, false, anchorEl, descEl);
    } else {
      delete hostEl.dataset.ghzhRepoProcessed;
    }
  }

  function findRepoLinkInCard(card) {
    // 严格按标题优先级查找仓库链接，避免误匹配 Star/Login 等操作链接
    const prioritySelectors = [
      "h3 a[href]",
      "h2 a[href]",
      "h1 a[href]",
      "a[itemprop='name codeRepository']",
      ".search-title a[href]",
      "a[href]"
    ];
    for (const sel of prioritySelectors) {
      const links = card.querySelectorAll(sel);
      for (const a of links) {
        if (a.closest(".ghzh-widget")) continue;
        const fullName = parseRepoFullName(a.getAttribute("href"));
        if (fullName) return { link: a, fullName };
      }
    }
    return null;
  }

  function scanRepoCards() {
    if (!settings.enabled || !settings.enableRepoCards) return;

    const candidates = [];
    const seenReposOnPage = new Set();

    // A. 星标页、个人仓库列表、趋势榜、Explore 卡片、置顶卡片、搜索结果（使用语义选择器，兼容 GitHub class 变更）
    const cardContainers = document.querySelectorAll(
      [
        "article.Box-row",
        "div.pinned-item-list-item",
        "li[itemprop='owns']",
        "#user-repositories-list li",
        "[data-testid='results-list'] > div",
        "div.col-12.border-bottom",
        "li.col-12.border-bottom"
      ].join(",")
    );

    cardContainers.forEach((card) => {
      if (card.closest("aside, .dashboard-sidebar")) return;
      const found = findRepoLinkInCard(card);
      if (!found) return;
      const { link, fullName } = found;
      const heading = link.closest("h1, h2, h3, h4, .search-title") || link.parentElement;
      const anchorEl = heading?.parentElement && heading.parentElement !== card ? heading.parentElement : heading;
      const { pageDesc, descEl, topics } = extractCardDescAndTopics(card);
      seenReposOnPage.add(fullName);
      candidates.push({ hostEl: card, anchorEl, descEl, fullName, mode: "card", pageDesc, topics });
    });

    // A2. 兜底扫描：主内容区 h2/h3 仓库标题链接
    document.querySelectorAll("main h2 a[href], main h3 a[href]").forEach((link) => {
      if (link.closest(".ghzh-widget, .markdown-body, #repository-container-header")) return;
      const fullName = parseRepoFullName(link.getAttribute("href"));
      if (!fullName || seenReposOnPage.has(fullName)) return;
      const card = link.closest("article, li, div.border-bottom, div.Box-row, div.Box") || link.parentElement?.parentElement;
      if (!card) return;
      const heading = link.closest("h2, h3") || link.parentElement;
      const anchorEl = heading?.parentElement && heading.parentElement !== card ? heading.parentElement : heading;
      const { pageDesc, descEl, topics } = extractCardDescAndTopics(card);
      seenReposOnPage.add(fullName);
      candidates.push({ hostEl: card, anchorEl, descEl, fullName, mode: "card", pageDesc, topics });
    });

    // A3. 适配新版 React「全部仓库」(/repos) 与其他列表视图中的仓库行
    if (/^\/(repos|stars|search|explore|trending)\b/i.test(location.pathname) || /[?&]tab=(repositories|stars)/i.test(location.search)) {
      document.querySelectorAll("main a[href]").forEach((link) => {
        if (link.closest(".ghzh-widget, .markdown-body, #repository-container-header, nav")) return;
        const fullName = parseRepoFullName(link.getAttribute("href"));
        if (!fullName || seenReposOnPage.has(fullName)) return;
        const linkText = (link.innerText || "").replace(/\s+/g, "").toLowerCase();
        const repoSlug = fullName.split("/")[1].toLowerCase();
        // 只匹配真正展示仓库名的主链接，跳过头像/统计数字链接
        if (!linkText.includes(repoSlug)) return;
        // 优先取外层 <li> / <article> / border-bottom 行容器，避免被内层 ListItemTitle 截断导致读不到下方简介
        const row = link.closest("li, article, div.border-bottom") || link.closest("[class*='ListItem'], [class*='ItemRow']");
        if (!row || row.querySelector(".ghzh-widget")) return;
        // 放在仓库标题与“私有/公开”标签的右侧（原位横排，绝不挤到最左边）
        const headingWrap = link.closest("h1, h2, h3, h4") || link.parentElement;
        const nextBadge = headingWrap && headingWrap.nextElementSibling && /私有|公开|Public|Private/i.test(headingWrap.nextElementSibling.textContent || "")
          ? headingWrap.nextElementSibling
          : null;
        const anchorEl = nextBadge || headingWrap;
        const { pageDesc, descEl, topics } = extractCardDescAndTopics(row);
        seenReposOnPage.add(fullName);
        candidates.push({ hostEl: row, anchorEl, descEl, fullName, mode: "card", pageDesc, topics });
      });
    }

    // B. 首页左侧“常用仓库”列表、全局左侧抽屉“常用仓库”与推荐仓库（紧凑行）
    document
      .querySelectorAll("aside a[href], .dashboard-sidebar a[href], [aria-label='Explore repositories'] a[href], dialog a[href], [role='dialog'] a[href], nav a[href]")
      .forEach((link) => {
        if (link.closest(".ghzh-widget, header, .UnderlineNav")) return;
        const fullName = parseRepoFullName(link.getAttribute("href"));
        if (!fullName) return;
        const li = link.closest("li, div.py-2") || link.parentElement;
        if (!li || li.querySelector(".ghzh-widget")) return;
        // 全局弹出抽屉 (<dialog>) 内直接渲染，避免固定定位容器不被 IntersectionObserver 触发
        if (link.closest("dialog, [role='dialog']")) {
          processRepoTarget(li, fullName, "compact", "", [], null, null);
        } else {
          candidates.push({ hostEl: li, fullName, mode: "compact", pageDesc: "", topics: [] });
        }
      });

    // C. 仓库详情页顶部标题栏（兼容传统布局与新版 React 布局，直接在顶部渲染中文标题 + 一句话用途）
    const pathParts = location.pathname.replace(/^\/+|\/+$/g, "").split("/");
    if (pathParts.length >= 2 && !NON_REPO_FIRST_SEGMENTS.has(pathParts[0].toLowerCase())) {
      const repoHeader =
        document.querySelector("#repository-container-header") ||
        document.querySelector("#repo-title-component")?.closest("div") ||
        document.querySelector("main [class*='TitleHeader']") ||
        document.querySelector("main .Layout-main") ||
        document.querySelector("main");
      if (repoHeader) {
        const fullName = `${pathParts[0]}/${pathParts[1]}`;
        const aboutEl = document.querySelector(".BorderGrid-cell p, p[class*='description__'], p.f4.my-3");
        const aboutDesc = isValidDescEl(aboutEl) ? (aboutEl.innerText || "").trim() : "";
        const topics = Array.from(document.querySelectorAll(".BorderGrid-cell a.topic-tag, a.topic-tag")).map((a) =>
          (a.innerText || "").trim()
        );
        const topAnchor = repoHeader.matches("main") ? repoHeader.firstElementChild : null;
        processRepoTarget(repoHeader, fullName, "card", aboutDesc, topics, topAnchor, null);
      }
    }

    // 去重并优先处理可见区域
    const seenHosts = new Set();
    for (const c of candidates) {
      if (!c.hostEl || seenHosts.has(c.hostEl)) continue;
      seenHosts.add(c.hostEl);
      observeAndProcess(c);
    }
  }

  const intersectionMap = new WeakMap();
  const repoObserver = new IntersectionObserver(
    (entries) => {
      for (const entry of entries) {
        if (!entry.isIntersecting) continue;
        const item = intersectionMap.get(entry.target);
        if (item) {
          repoObserver.unobserve(entry.target);
          intersectionMap.delete(entry.target);
          processRepoTarget(item.hostEl, item.fullName, item.mode, item.pageDesc, item.topics, item.anchorEl || null, item.descEl || null);
        }
      }
    },
    { rootMargin: "220px 0px" }
  );

  function observeAndProcess(item) {
    if (item.hostEl.dataset.ghzhRepoProcessed === item.fullName) return;
    if (intersectionMap.has(item.hostEl)) return;
    intersectionMap.set(item.hostEl, item);
    repoObserver.observe(item.hostEl);
  }

  // ==================== 2.5 仓库文件树文件夹/关键文件中文用途注释 ====================
  function matchDirHint(name) {
    if (!name || !window.GHZH_DIR_HINTS) return null;
    const raw = name.trim().replace(/\/+$/, "");
    const lower = raw.toLowerCase();
    if (window.GHZH_DIR_HINTS[lower]) return window.GHZH_DIR_HINTS[lower];
    // 处理多级折叠目录如 ".agents/plugins" -> 依次匹配每段或末段
    if (lower.includes("/")) {
      const parts = lower.split("/").filter(Boolean);
      const hints = parts.map((p) => window.GHZH_DIR_HINTS[p]).filter(Boolean);
      if (hints.length) return hints[hints.length - 1];
    }
    // 规则兜底匹配常见后缀/前缀
    if (/-plugin$/i.test(lower)) return `${raw.replace(/^\./, "").replace(/-plugin$/i, "")} 插件目录`;
    if (/-ts$|-js$/i.test(lower)) return "TypeScript/JS SDK 实现";
    if (/-py$|-python$/i.test(lower)) return "Python SDK 实现";
    if (/-sdk$/i.test(lower)) return "软件开发工具包 (SDK)";
    if (/-mcp$/i.test(lower)) return "MCP 服务模块";
    if (/-cli$/i.test(lower)) return "命令行工具模块";
    if (/\.github/i.test(lower)) return "GitHub 自动化配置";
    if (/^docker/i.test(lower)) return "容器化部署配置";
    return null;
  }

  function annotateFileTree() {
    if (!settings.enabled || !settings.enableUiTranslation) return;
    const nameCells = document.querySelectorAll(
      ".react-directory-row-name-cell-large-screen .react-directory-truncate, .react-directory-row-name-cell-small-screen .react-directory-truncate"
    );
    nameCells.forEach((cell) => {
      if (cell.dataset.ghzhDirAnnotated) return;
      const link = cell.querySelector("a[href]");
      if (!link) return;
      const name = (link.textContent || "").trim();
      const hint = matchDirHint(name);
      cell.dataset.ghzhDirAnnotated = "1";
      if (!hint) return;
      const badge = document.createElement("span");
      badge.className = "ghzh-dir-hint";
      badge.textContent = hint;
      cell.appendChild(badge);
    });
  }

  // ==================== 3. 全页地毯式英文自动兜底翻译（纯 TextNode 原地替换 UI，不破坏按钮排版；README 双语块） ====================
  let fullBatchQueue = [];
  let fullBatchTimer = null;
  const translatedTextNodes = new WeakSet();
  const observedTextNodesMap = new WeakMap();

  function looksTranslatableEnglish(text) {
    const t = (text || "").trim();
    if (!t || t.length < 2 || t.length > 1500) return false;
    if (!/[A-Za-z]{2,}/.test(t)) return false;
    // 跳过看起来像 URL、命令、纯代码符号、文件名、版本号、邮箱、搜索语法或纯编程语言名
    if (/^(https?:\/\/|git@|npm |pnpm |pip |python |node |docker |curl |v?\d+\.\d+|is:|in:|org:|user:|repo:|contributed-by:|@me\b)/i.test(t)) return false;
    if (/contributed-by:|@me\b/i.test(t)) return false;
    if (/^[a-z0-9._-]+\/[a-z0-9._-]+$/i.test(t)) return false;
    if (/^[a-z0-9_.-]+\.(js|ts|mjs|cjs|py|go|rs|java|cpp|c|h|md|json|yml|yaml|toml|xml|html|css|sh|bat|exe|zip|crx|png|jpg|svg)$/i.test(t)) return false;
    if (/^(JavaScript|TypeScript|Python|Rust|Go|Java|HTML|CSS|Shell|C\+\+|C#|PHP|Ruby|Swift|Kotlin|Dart|Vue|SCSS|Dockerfile|Makefile|JSON|YAML|Markdown|GitHub|Copilot|MIT|GPL|Apache)$/i.test(t)) return false;
    const zh = (t.match(/[\u4e00-\u9fff]/g) || []).length;
    if (zh / t.length >= 0.35) return false;
    return true;
  }

  async function flushFullTranslateBatch() {
    fullBatchTimer = null;
    if (fullBatchQueue.length === 0) return;
    const items = fullBatchQueue.splice(0, 12);
    if (fullBatchQueue.length > 0) {
      fullBatchTimer = setTimeout(flushFullTranslateBatch, 100);
    }
    const texts = items.map((x) => x.text);
    const resp = await sendMsg({ type: "TRANSLATE_BATCH", texts });
    if (!resp.ok || !Array.isArray(resp.translated)) return;

    for (let i = 0; i < items.length; i++) {
      const item = items[i];
      const tr = (resp.translated[i] || "").trim();
      if (!tr || tr === item.text) continue;
      if (item.kind === "textnode") {
        // UI 文本节点原地替换：绝不在按钮/菜单里追加多余蓝框，完整保留图标与排版
        const orig = item.node.nodeValue || "";
        const leading = orig.match(/^\s*/)[0];
        const trailing = orig.match(/\s*$/)[0];
        item.node.nodeValue = leading + tr + trailing;
      } else {
        // Markdown README 长文档块：在下方附加整洁的中文译文块
        const el = item.el;
        if (el.querySelector(":scope > .ghzh-md-trans")) continue;
        const div = document.createElement("div");
        div.className = "ghzh-md-trans";
        div.textContent = tr;
        el.appendChild(div);
      }
    }
  }

  function scheduleBatchFlush() {
    if (fullBatchQueue.length > 0 && !fullBatchTimer) {
      fullBatchTimer = setTimeout(flushFullTranslateBatch, 110);
    }
  }

  const autoTextObserver = new IntersectionObserver(
    (entries) => {
      for (const entry of entries) {
        if (!entry.isIntersecting) continue;
        const el = entry.target;
        autoTextObserver.unobserve(el);

        // A. 如果是挂在该容器下的待翻译 UI TextNodes
        const tnList = observedTextNodesMap.get(el);
        if (tnList && tnList.length) {
          observedTextNodesMap.delete(el);
          for (const node of tnList) {
            if (translatedTextNodes.has(node)) continue;
            const text = (node.nodeValue || "").trim();
            if (!looksTranslatableEnglish(text) || IGNORED_DESC_RE.test(text)) continue;
            translatedTextNodes.add(node);
            fullBatchQueue.push({ kind: "textnode", node, text });
          }
          continue;
        }

        // B. Markdown README 块级元素
        if (el.dataset.ghzhAutoDone) continue;
        const text = (el.innerText || el.textContent || "").trim();
        if (!looksTranslatableEnglish(text)) continue;
        el.dataset.ghzhAutoDone = "1";
        fullBatchQueue.push({ kind: "markdown", el, text });
      }
      scheduleBatchFlush();
    },
    { rootMargin: "220px 0px" }
  );

  function scanVisibleEnglishElements() {
    if (!settings.enabled || !settings.enableFullAutoTranslate) return;

    // 1. 地毯式扫描整页所有非代码区的可见 UI 文本节点（侧边栏、按钮、下拉菜单、筛选栏、表格、弹窗、简介无死角覆盖）
    const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, {
      acceptNode(node) {
        if (translatedTextNodes.has(node)) return NodeFilter.FILTER_REJECT;
        const raw = (node.nodeValue || "").trim();
        if (!raw || raw.length < 2 || raw.length > 600) return NodeFilter.FILTER_REJECT;
        const p = node.parentElement;
        if (!p || SKIP_TAGS.has(p.tagName)) return NodeFilter.FILTER_REJECT;
        if (isInsideProtectedZone(p)) return NodeFilter.FILTER_REJECT;
        if (p.closest(".markdown-body, [hidden], .d-none, .js-user-list-menu-content, .ghzh-hidden-orig")) {
          return NodeFilter.FILTER_REJECT;
        }
        // 保护仓库文件树文件名、用户名、分支名、commit 哈希、仓库 owner/repo 主链接
        if (
          p.closest(
            ".react-directory-row-name-cell-large-screen, .react-directory-row-name-cell-small-screen, .vcard-names, #repo-title-component, [itemprop='author'], [data-testid='repo-name'], .branch-name, .commit-ref, .user-mention"
          )
        ) {
          return NodeFilter.FILTER_REJECT;
        }
        const a = p.closest("a[href]");
        if (a && (parseRepoFullName(a.getAttribute("href")) || a.getAttribute("data-hovercard-type") === "user" || a.getAttribute("data-hovercard-type") === "organization")) {
          return NodeFilter.FILTER_REJECT;
        }
        if (IGNORED_DESC_RE.test(raw)) return NodeFilter.FILTER_REJECT;
        if (!looksTranslatableEnglish(raw)) return NodeFilter.FILTER_REJECT;
        return NodeFilter.FILTER_ACCEPT;
      }
    });

    let cur;
    while ((cur = walker.nextNode())) {
      const p = cur.parentElement;
      if (!p) continue;
      // 如果先命中词典则 0ms 原地替换
      const dictHit = matchUiDict(cur.nodeValue || "");
      if (dictHit && dictHit !== cur.nodeValue.trim()) {
        const leading = (cur.nodeValue || "").match(/^\s*/)[0];
        const trailing = (cur.nodeValue || "").match(/\s*$/)[0];
        cur.nodeValue = leading + dictHit + trailing;
        translatedTextNodes.add(cur);
        continue;
      }

      // 关键修复：若当前已在可视区（含上下 260px 缓冲），直接入队翻译，彻底避开 Chromium IntersectionObserver 对 inline <span> 漏触发问题
      const rect = p.getBoundingClientRect();
      const inViewNow =
        rect.width > 0 &&
        rect.height > 0 &&
        rect.bottom >= -260 &&
        rect.top <= (window.innerHeight || 900) + 260;

      if (inViewNow) {
        const text = (cur.nodeValue || "").trim();
        translatedTextNodes.add(cur);
        fullBatchQueue.push({ kind: "textnode", node: cur, text });
        continue;
      }

      // 屏幕外节点挂到最近的块级容器上由 IntersectionObserver 滚入时再译
      const observeHost = p.closest("a, button, li, div, p, h1, h2, h3, h4, td, th, label, section, article") || p;
      let list = observedTextNodesMap.get(observeHost);
      if (!list) {
        list = [];
        observedTextNodesMap.set(observeHost, list);
        autoTextObserver.observe(observeHost);
      }
      if (!list.includes(cur)) list.push(cur);
    }
    scheduleBatchFlush();

    // 2. README / Markdown 长文档块级双语翻译（代码块严格保留原样）
    if (settings.enableReadmeAuto) {
      const mdSelectors = [
        ".markdown-body p",
        ".markdown-body li",
        ".markdown-body h1",
        ".markdown-body h2",
        ".markdown-body h3",
        ".markdown-body h4",
        ".markdown-body td",
        ".markdown-body th",
        ".markdown-body blockquote"
      ].join(",");

      document.querySelectorAll(mdSelectors).forEach((el) => {
        if (el.dataset.ghzhAutoDone || el.dataset.ghzhObserved) return;
        if (isInsideProtectedZone(el)) return;
        // 如果 li 包含嵌套 ul/ol，只提取该 li 直接子节点文本进行原地翻译，不跳过
        if (el.tagName === "LI" && el.querySelector("ul, ol")) {
          for (const child of el.childNodes) {
            if (child.nodeType === 3 && !translatedTextNodes.has(child)) {
              const t = (child.nodeValue || "").trim();
              if (looksTranslatableEnglish(t) && !IGNORED_DESC_RE.test(t)) {
                let list = observedTextNodesMap.get(el);
                if (!list) {
                  list = [];
                  observedTextNodesMap.set(el, list);
                  autoTextObserver.observe(el);
                }
                if (!list.includes(child)) list.push(child);
              }
            }
          }
          el.dataset.ghzhObserved = "1";
          return;
        }
        if (el.querySelector("p, div, ul, ol, table, pre")) return;
        const text = (el.innerText || el.textContent || "").trim();
        if (!looksTranslatableEnglish(text) || IGNORED_DESC_RE.test(text)) return;
        el.dataset.ghzhObserved = "1";
        autoTextObserver.observe(el);
      });
    }
  }

  async function translateMarkdownBodies() {
    const blocks = document.querySelectorAll(
      ".markdown-body p, .markdown-body li, .markdown-body h1, .markdown-body h2, .markdown-body h3, .markdown-body blockquote"
    );
    const items = [];
    for (const el of blocks) {
      if (el.dataset.ghzhMdDone || el.dataset.ghzhAutoDone || el.closest("pre, code, table")) continue;
      const text = (el.innerText || "").trim();
      if (!looksTranslatableEnglish(text)) continue;
      el.dataset.ghzhMdDone = "1";
      el.dataset.ghzhAutoDone = "1";
      items.push({ el, text });
    }
    for (let i = 0; i < items.length; i += 10) {
      const slice = items.slice(i, i + 10);
      const resp = await sendMsg({ type: "TRANSLATE_BATCH", texts: slice.map((x) => x.text) });
      if (resp.ok && Array.isArray(resp.translated)) {
        slice.forEach((it, idx) => {
          const tr = (resp.translated[idx] || "").trim();
          if (tr && tr !== it.text && !it.el.querySelector(":scope > .ghzh-md-trans")) {
            const div = document.createElement("div");
            div.className = "ghzh-md-trans";
            div.textContent = tr;
            it.el.appendChild(div);
          }
        });
      }
    }
    readmeTranslated = true;
    return items.length;
  }

  // ==================== 4. 页面右下角悬浮快捷栏 ====================
  function ensureFloatingDock() {
    if (document.querySelector(".ghzh-dock")) return;
    const dock = document.createElement("div");
    dock.className = "ghzh-dock";
    dock.innerHTML = `
      <span class="ghzh-dock-dot"></span>
      <span class="ghzh-dock-label">中文视界</span>
      <button type="button" class="ghzh-dock-btn" data-act="toggle-enable"></button>
      <button type="button" class="ghzh-dock-btn" data-act="translate-readme">翻译正文</button>
    `;
    document.body.appendChild(dock);

    const toggleBtn = dock.querySelector("[data-act='toggle-enable']");
    const readmeBtn = dock.querySelector("[data-act='translate-readme']");

    function syncDock() {
      toggleBtn.textContent = settings.enabled ? "已开启" : "已暂停";
      dock.classList.toggle("ghzh-dock-off", !settings.enabled);
    }
    syncDock();

    toggleBtn.addEventListener("click", async () => {
      const next = !settings.enabled;
      await sendMsg({ type: "SAVE_SETTINGS", settings: { enabled: next } });
      location.reload();
    });

    readmeBtn.addEventListener("click", async () => {
      readmeBtn.textContent = "翻译中…";
      readmeBtn.disabled = true;
      await translateMarkdownBodies();
      readmeBtn.textContent = "已翻译正文";
      readmeBtn.disabled = false;
    });
  }

  function scheduleScan() {
    if (scanTimer) clearTimeout(scanTimer);
    scanTimer = setTimeout(() => {
      translateUiTree(document.body);
      annotateFileTree();
      scanRepoCards();
      scanVisibleEnglishElements();
    }, 180);
  }

  async function bootstrap() {
    const resp = await sendMsg({ type: "GET_SETTINGS" });
    if (resp.ok && resp.settings) settings = resp.settings;

    ensureFloatingDock();
    if (!settings.enabled) return;

    scheduleScan();

    // 监听 GitHub SPA (Turbo) 路由切换与动态 DOM 变化
    document.addEventListener("turbo:load", () => {
      readmeTranslated = false;
      scheduleScan();
    });
    document.addEventListener("turbo:render", scheduleScan);
    document.addEventListener("pjax:end", scheduleScan);

    // 鼠标移入按钮/链接时即时检查并翻译其关联的 tool-tip、title、.tooltipped[aria-label] 或 data-tooltip 悬浮说明
    document.addEventListener(
      "pointerenter",
      (ev) => {
        if (!settings.enabled || !settings.enableFullAutoTranslate) return;
        const target = ev.target && ev.target.nodeType === 1 ? ev.target : null;
        if (!target || isInsideProtectedZone(target)) return;

        const translateAttr = (el, attrName) => {
          const flag = "ghzhAttr_" + attrName.replace(/[^a-z]/gi, "");
          if (el.dataset[flag]) return;
          const val = (el.getAttribute && el.getAttribute(attrName) || "").trim();
          if (!val || val.length > 120 || !looksTranslatableEnglish(val)) return;
          el.dataset[flag] = "1";
          const hit = matchUiDict(val);
          if (hit) {
            el.setAttribute(attrName, hit);
          } else {
            sendMsg({ type: "TRANSLATE_TEXT", text: val }).then((resp) => {
              if (resp.ok && resp.translated) el.setAttribute(attrName, resp.translated);
            });
          }
        };

        if (target.hasAttribute("title")) translateAttr(target, "title");
        if (target.hasAttribute("data-tooltip")) translateAttr(target, "data-tooltip");
        if (target.hasAttribute("aria-label") && (target.classList.contains("tooltipped") || target.matches("button, a, [role='button']"))) {
          translateAttr(target, "aria-label");
        }

        const describedIds = [
          target.getAttribute && target.getAttribute("aria-labelledby"),
          target.getAttribute && target.getAttribute("aria-describedby")
        ].filter(Boolean);
        for (const idList of describedIds) {
          for (const tipId of idList.split(/\s+/)) {
            const tipEl = document.getElementById(tipId);
            if (tipEl) translateTooltipsAndMenus(tipEl.parentElement || document.body);
          }
        }
      },
      true
    );

    // 点击展开折叠菜单/手风琴/抽屉时延迟触发一次扫描（兼容仅移除 hidden 或修改 aria-expanded 的交互）
    document.addEventListener(
      "click",
      () => {
        if (settings.enabled) setTimeout(scheduleScan, 180);
      },
      true
    );

    const mo = new MutationObserver((mutations) => {
      for (const m of mutations) {
        if (m.type === "attributes") {
          scheduleScan();
          break;
        }
        if (m.addedNodes && m.addedNodes.length > 0) {
          const first = m.addedNodes[0];
          if (first.nodeType === 1 && (first.classList?.contains("ghzh-widget") || first.classList?.contains("ghzh-dir-hint"))) continue;
          scheduleScan();
          break;
        }
      }
    });
    mo.observe(document.body, {
      childList: true,
      subtree: true,
      attributes: true,
      attributeFilter: ["hidden", "open", "aria-expanded"]
    });
  }

  chrome.storage.onChanged.addListener((changes) => {
    if (changes.settings && changes.settings.newValue) {
      settings = { ...settings, ...changes.settings.newValue };
      scheduleScan();
    }
  });

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", bootstrap);
  } else {
    bootstrap();
  }
})();
