// GitHub 全中文视界 - 后台翻译与仓库用途分析引擎

const DEFAULT_SETTINGS = {
  enabled: true,
  enableUiTranslation: true,
  enableRepoCards: true,
  enableReadmeAuto: true,
  enableFullAutoTranslate: true,
  displayMode: "replace", // "replace" 纯中文优先 | "bilingual" 中英对照
  engine: "free", // "free" 免配置直连 | "llm" 大模型智能总结
  llmBaseUrl: "https://api.deepseek.com/v1",
  llmApiKey: "",
  llmModel: "deepseek-chat",
  githubToken: ""
};

const CACHE_PREFIX_REPO = "repo:";
const CACHE_PREFIX_TEXT = "txt:";
const REPO_CACHE_TTL_MS = 14 * 24 * 60 * 60 * 1000; // 14 天
const MAX_REPO_CONCURRENT = 5;
const MAX_TEXT_CONCURRENT = 3;

function createQueue(limit) {
  let active = 0;
  const q = [];
  const inflight = new Map();
  function pump() {
    while (active < limit && q.length > 0) {
      const job = q.shift();
      active++;
      Promise.resolve()
        .then(job.fn)
        .then(job.resolve, job.reject)
        .finally(() => {
          active--;
          pump();
        });
    }
  }
  return function enqueue(key, fn) {
    if (inflight.has(key)) return inflight.get(key);
    const p = new Promise((resolve, reject) => {
      q.push({ fn, resolve, reject });
      pump();
    }).finally(() => inflight.delete(key));
    inflight.set(key, p);
    return p;
  };
}

const enqueueRepo = createQueue(MAX_REPO_CONCURRENT);
const enqueueText = createQueue(MAX_TEXT_CONCURRENT);

async function getSettings() {
  const data = await chrome.storage.local.get("settings");
  return { ...DEFAULT_SETTINGS, ...(data.settings || {}) };
}

async function saveSettings(partial) {
  const cur = await getSettings();
  const next = { ...cur, ...partial };
  await chrome.storage.local.set({ settings: next });
  return next;
}

function hasChinese(str) {
  return /[\u4e00-\u9fff]/.test(str || "");
}

function chineseRatio(str) {
  if (!str) return 0;
  const zh = (str.match(/[\u4e00-\u9fff]/g) || []).length;
  const letters = (str.match(/[A-Za-z\u4e00-\u9fff]/g) || []).length;
  return letters === 0 ? 0 : zh / letters;
}

function detectCategory(text) {
  const rules = [
    ["多智能体", /multi[- ]?agent|swarm|orchestrat|agent[- ]?team|sub[- ]?agent|crew|autogen|langgraph|metagpt|多智能体|协同|编排|调度/i],
    ["AI智能体", /\bagents?\b|agentic|claude[- ]?code|codex|openclaw|mcp\b|skill|智能体|助手/i],
    ["大模型工具", /\bllm\b|gpt|claude|gemini|deepseek|openai|ollama|prompt|rag\b|大模型|提示词|推理/i],
    ["视频音频", /video|audio|tts|voice|ffmpeg|subtitle|caption|podcast|music|视频|音频|剪辑|配音|语音/i],
    ["图像设计", /image|design|canvas|figma|3d\b|three\.?js|blender|生图|画布|设计|插画/i],
    ["浏览器插件", /browser|extension|chrome|firefox|userscript|tampermonkey|playwright|浏览器|插件|扩展/i],
    ["电商运营", /ecommerce|e-commerce|amazon|shopify|taobao|pinduoduo|电商|跨境|店铺|商品/i],
    ["翻译汉化", /translat|i18n|chinese|bilingual|翻译|汉化|双语/i],
    ["开发工具", /framework|sdk|cli\b|compiler|runtime|library|database|docker|kubernetes|api\b|开发|框架|命令行/i],
    ["安全逆向", /security|reverse|pentest|ctf|decrypt|frida|逆向|安全|渗透/i],
    ["资源合集", /awesome|curated|collection|guide|tutorial|大全|合集|教程|指南/i]
  ];
  for (const [label, re] of rules) {
    if (re.test(text || "")) return label;
  }
  return "开源项目";
}

// 三重免费翻译自动容灾链：
// 1) clients5.google.com (支持原生多 q= 数组批量，抗限流能力强)
// 2) translate.googleapis.com
// 3) api.mymemory.translated.net (兜底)
async function translateViaClients5Batch(texts) {
  const params = new URLSearchParams();
  params.set("client", "dict-chrome-ex");
  params.set("sl", "en");
  params.set("tl", "zh-CN");
  for (const t of texts) params.append("q", t.slice(0, 1400));
  const res = await fetch(`https://clients5.google.com/translate_a/t?${params.toString()}`);
  if (!res.ok) throw new Error(`clients5 HTTP ${res.status}`);
  const data = await res.json();
  if (!Array.isArray(data) || data.length !== texts.length) {
    throw new Error("clients5 返回数量不匹配");
  }
  return data.map((item) => (Array.isArray(item) ? String(item[0] || "") : String(item || "")).trim());
}

async function translateViaGoogleSingle(text) {
  const hasEn = /[A-Za-z]{3,}/.test(text);
  const sl = hasEn ? "en" : "auto";
  const url =
    `https://translate.googleapis.com/translate_a/single?client=gtx&sl=${sl}&tl=zh-CN&dt=t&q=` +
    encodeURIComponent(text.slice(0, 1800));
  const res = await fetch(url);
  if (!res.ok) throw new Error(`googleapis HTTP ${res.status}`);
  const data = await res.json();
  if (!Array.isArray(data) || !Array.isArray(data[0])) throw new Error("googleapis 格式异常");
  return data[0].map((seg) => (Array.isArray(seg) ? seg[0] : "")).join("").trim();
}

async function translateViaMyMemory(text) {
  const url =
    "https://api.mymemory.translated.net/get?langpair=en|zh-CN&q=" +
    encodeURIComponent(text.slice(0, 480));
  const res = await fetch(url);
  if (!res.ok) throw new Error(`mymemory HTTP ${res.status}`);
  const data = await res.json();
  const tr = data?.responseData?.translatedText || "";
  if (!tr || /MYMEMORY WARNING/i.test(tr)) throw new Error("mymemory 限额");
  return tr.trim();
}

async function translateFree(text) {
  const clean = (text || "").trim();
  if (!clean) return "";
  if (chineseRatio(clean) >= 0.45) return clean;

  try {
    const [tr] = await translateViaClients5Batch([clean]);
    if (tr) return tr;
  } catch (_) {}

  try {
    const tr = await translateViaGoogleSingle(clean);
    if (tr) return tr;
  } catch (_) {}

  try {
    const tr = await translateViaMyMemory(clean);
    if (tr) return tr;
  } catch (_) {}

  throw new Error("免费翻译服务暂时繁忙");
}

// 从翻译后的长句里提炼简短直观的“中文项目名”（8-24字，一眼看懂是什么项目）
function buildShortZhTitle(repoName, zhSummary, topics = []) {
  const s = (zhSummary || "")
    .replace(/^这是一个|^一款|^一个|^开源的?|^免费的?/g, "")
    .replace(/[。.!！?？].*$/, "")
    .replace(/[（(][^）)]*[）)]/g, "")
    .trim();

  if (s) {
    // 若包含冒号（如 "我TM在做电商呢：Windows 电商桌面工作台，集成..."），优先提炼核心定位词
    const colonParts = s.split(/[：:]/).map((x) => x.trim()).filter(Boolean);
    const coreText = colonParts.length >= 2 && colonParts[1].length >= 6 ? colonParts[1] : s;
    // 避开千位分隔符数字逗号（如 3,882）
    const parts = coreText.split(/(?<!\d)[，,；;|｜—](?!\d)/).map((x) => x.trim()).filter(Boolean);
    let head = parts[0] || coreText;
    if (head.length < 7 && parts.length > 1) {
      head = `${head}，${parts[1]}`;
    }
    if (head.length >= 4 && head.length <= 26) return head;
    if (coreText.length <= 26) return coreText;
    return head.slice(0, 24) + "…";
  }
  if (topics.length > 0) {
    return `${repoName}（${topics.slice(0, 2).join("/")}）`;
  }
  return repoName;
}

// 拉取 GitHub 仓库元数据与 README 首段（用于列表页无简介的仓库）
async function fetchGitHubRepoMeta(fullName, githubToken) {
  const headers = { Accept: "application/vnd.github+json" };
  if (githubToken) headers.Authorization = `Bearer ${githubToken}`;

  const metaRes = await fetch(`https://api.github.com/repos/${fullName}`, { headers });
  if (!metaRes.ok) {
    return { description: "", topics: [], language: "", readmeExcerpt: "" };
  }
  const meta = await metaRes.json();
  let readmeExcerpt = "";

  // 如果仓库本身也没有 description，再去拉取 README 开头 600 字
  if (!meta.description || meta.description.trim().length < 6) {
    try {
      const rmRes = await fetch(`https://api.github.com/repos/${fullName}/readme`, { headers });
      if (rmRes.ok) {
        const rmJson = await rmRes.json();
        if (rmJson.content) {
          const bin = atob(rmJson.content.replace(/\n/g, ""));
          const bytes = Uint8Array.from(bin, (c) => c.charCodeAt(0));
          const md = new TextDecoder("utf-8").decode(bytes);
          // 去掉 badge、HTML 标签、代码块、链接语法，提取前两段有效文字
          const plain = md
            .replace(/```[\s\S]*?```/g, " ")
            .replace(/<[^>]+>/g, " ")
            .replace(/!\[[^\]]*\]\([^)]*\)/g, " ")
            .replace(/\[([^\]]+)\]\([^)]*\)/g, "$1")
            .replace(/^#+\s*/gm, "")
            .replace(/\s+/g, " ")
            .trim();
          readmeExcerpt = plain.slice(0, 400);
        }
      }
    } catch (_) {}
  }

  return {
    description: meta.description || "",
    topics: Array.isArray(meta.topics) ? meta.topics : [],
    language: meta.language || "",
    readmeExcerpt
  };
}

// 大模型智能提炼：把英文仓库名 + 简介 + README 变成地道中文标题和一句话用途
async function summarizeRepoWithLLM(settings, { fullName, rawDesc, topics, readmeExcerpt }) {
  const base = (settings.llmBaseUrl || "https://api.deepseek.com/v1").replace(/\/+$/, "");
  const endpoint = base.endsWith("/chat/completions") ? base : `${base}/chat/completions`;
  const repoSlug = fullName.split("/")[1] || fullName;

  const userPrompt = [
    `仓库名：${fullName}`,
    rawDesc ? `简介：${rawDesc}` : "",
    topics && topics.length ? `标签：${topics.join(", ")}` : "",
    readmeExcerpt ? `文档摘要：${readmeExcerpt}` : ""
  ]
    .filter(Boolean)
    .join("\n");

  const res = await fetch(endpoint, {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      Authorization: `Bearer ${settings.llmApiKey}`
    },
    body: JSON.stringify({
      model: settings.llmModel || "deepseek-chat",
      temperature: 0.2,
      messages: [
        {
          role: "system",
          content:
            "你是 GitHub 中文导读助手。根据仓库信息输出严格 JSON（不要 markdown 代码块）：{\"zhTitle\":\"6到16字通俗中文标题，一眼看懂用途\",\"zhSummary\":\"20到45字一句话中文用途说明，直白讲清能干嘛\",\"category\":\"2到5字分类如多智能体/开发工具/视频音频/浏览器插件\"}。"
        },
        { role: "user", content: userPrompt || `请根据仓库名称 ${repoSlug} 推测其中文标题和用途。` }
      ]
    })
  });

  if (!res.ok) throw new Error(`大模型接口异常 (${res.status})`);
  const data = await res.json();
  const content = (data.choices && data.choices[0] && data.choices[0].message && data.choices[0].message.content) || "";
  const match = content.match(/\{[\s\S]*\}/);
  if (!match) throw new Error("大模型未返回 JSON");
  const parsed = JSON.parse(match[0]);
  return {
    zhTitle: (parsed.zhTitle || repoSlug).trim(),
    zhSummary: (parsed.zhSummary || "").trim(),
    category: (parsed.category || detectCategory(`${fullName} ${rawDesc}`)).trim()
  };
}

const POLLUTED_TEXT_RE =
  /there was an error while loading|something went wrong|please reload this page|加载时出错|请重新加载此页面/i;

function isPollutedCache(entry, incomingDesc = "") {
  if (!entry) return false;
  if (
    POLLUTED_TEXT_RE.test(entry.zhTitle || "") ||
    POLLUTED_TEXT_RE.test(entry.zhSummary || "") ||
    POLLUTED_TEXT_RE.test(entry.rawDesc || "")
  ) {
    return true;
  }
  // 如果旧缓存把 owner/repo 仓库名误当成了简介（如 .search-match 误抓），自动失效重算
  if (
    !entry.custom &&
    entry.rawDesc &&
    (/^[a-z0-9._-]+\/[a-z0-9._-]+$/i.test(entry.rawDesc.trim()) ||
      entry.rawDesc.trim().toLowerCase() === (entry.fullName || "").toLowerCase())
  ) {
    return true;
  }
  // 如果旧缓存是“未填写简介直译”，但现在页面上拿到了真实简介，自动失效重算
  if (
    !entry.custom &&
    incomingDesc &&
    incomingDesc.trim().length >= 4 &&
    (!entry.rawDesc || /未填写简介|按项目名称直译/.test(entry.zhSummary || ""))
  ) {
    return true;
  }
  return false;
}

async function analyzeRepo({ fullName, pageDesc = "", topics = [], forceRefresh = false }) {
  const key = CACHE_PREFIX_REPO + fullName.toLowerCase();
  const cleanIncoming = (pageDesc || "").trim();
  if (!forceRefresh) {
    const cachedObj = await chrome.storage.local.get(key);
    const cached = cachedObj[key];
    if (
      cached &&
      !isPollutedCache(cached, cleanIncoming) &&
      (cached.custom || Date.now() - (cached.updatedAt || 0) < REPO_CACHE_TTL_MS)
    ) {
      return cached;
    }
  }

  return enqueueRepo(key, async () => {
    const settings = await getSettings();
    let rawDesc = (pageDesc || "").trim();
    if (POLLUTED_TEXT_RE.test(rawDesc)) rawDesc = "";
    let repoTopics = Array.isArray(topics) ? topics : [];
    let readmeExcerpt = "";

    // 如果列表页没有提供简介，自动调用 GitHub API 获取简介和 README 首段
    if (!rawDesc || rawDesc.length < 4) {
      try {
        const meta = await fetchGitHubRepoMeta(fullName, settings.githubToken);
        if (meta.description) rawDesc = meta.description;
        if (meta.topics.length) repoTopics = meta.topics;
        if (meta.readmeExcerpt) readmeExcerpt = meta.readmeExcerpt;
      } catch (_) {}
    }

    const repoSlug = fullName.split("/")[1] || fullName;
    const category = detectCategory(`${fullName} ${rawDesc} ${repoTopics.join(" ")} ${readmeExcerpt}`);
    let result;

    if (settings.engine === "llm" && settings.llmApiKey) {
      try {
        result = await summarizeRepoWithLLM(settings, {
          fullName,
          rawDesc,
          topics: repoTopics,
          readmeExcerpt
        });
      } catch (_) {
        // 大模型失败自动回退免费翻译
        result = null;
      }
    }

    if (!result) {
      const sourceText = rawDesc || readmeExcerpt;
      let zhSummary = "";
      let zhTitle = "";
      if (sourceText) {
        zhSummary = await translateFree(sourceText);
        zhTitle = buildShortZhTitle(repoSlug, zhSummary, repoTopics);
      } else {
        // 实在既没简介也没 README，就把仓库英文名拆词翻译
        const spaced = repoSlug.replace(/[-_]+/g, " ").replace(/([a-z])([A-Z])/g, "$1 $2");
        const translatedSlug = await translateFree(spaced);
        zhTitle = translatedSlug || repoSlug;
        zhSummary = repoTopics.length
          ? `围绕 ${repoTopics.slice(0, 3).join("、")} 的项目`
          : "该仓库暂无公开简介（私有或未填写），可点右上角「改名」自定义用途备注";
      }
      result = { zhTitle, zhSummary, category };
    }

    const entry = {
      fullName,
      zhTitle: result.zhTitle,
      zhSummary: result.zhSummary,
      category: result.category || category,
      rawDesc,
      custom: false,
      updatedAt: Date.now()
    };
    await chrome.storage.local.set({ [key]: entry });
    return entry;
  });
}

async function translateTextCached(text) {
  const clean = (text || "").trim();
  if (!clean) return "";
  if (chineseRatio(clean) >= 0.45) return clean;
  const hashKey = CACHE_PREFIX_TEXT + clean.slice(0, 120) + ":" + clean.length;
  const hit = await chrome.storage.local.get(hashKey);
  if (hit[hashKey]) return hit[hashKey];

  return enqueueText(hashKey, async () => {
    const translated = await translateFree(clean);
    if (translated) {
      await chrome.storage.local.set({ [hashKey]: translated });
    }
    return translated || clean;
  });
}

async function translateBatchCached(texts) {
  const cleaned = texts.map((t) => (t || "").trim());
  const results = new Array(cleaned.length).fill("");
  const keys = cleaned.map((t) => (t ? CACHE_PREFIX_TEXT + t.slice(0, 120) + ":" + t.length : ""));
  const nonEmptyKeys = [...new Set(keys.filter(Boolean))];
  const cachedMap = nonEmptyKeys.length ? await chrome.storage.local.get(nonEmptyKeys) : {};

  const missingIndices = [];
  for (let i = 0; i < cleaned.length; i++) {
    const t = cleaned[i];
    if (!t || chineseRatio(t) >= 0.45) {
      results[i] = t;
    } else if (cachedMap[keys[i]]) {
      results[i] = cachedMap[keys[i]];
    } else {
      missingIndices.push(i);
    }
  }

  if (missingIndices.length === 0) return results;

  const chunks = [];
  let curChunk = [];
  let curLen = 0;
  for (const idx of missingIndices) {
    const line = cleaned[idx].replace(/\r?\n+/g, " ");
    if (curChunk.length > 0 && (curLen + line.length + 12 > 1400 || curChunk.length >= 10)) {
      chunks.push(curChunk);
      curChunk = [];
      curLen = 0;
    }
    curChunk.push({ idx, line });
    curLen += line.length + 12;
  }
  if (curChunk.length) chunks.push(curChunk);

  const toStore = {};
  for (const chunk of chunks) {
    const lines = chunk.map((c) => c.line);
    const batchKey = "batch:" + lines.join("|").slice(0, 80) + ":" + lines.length;
    try {
      // 优先使用 clients5 原生数组批量接口（一次请求返回精准对应数组，无分隔符偏移问题）
      const parts = await enqueueText(batchKey, () => translateViaClients5Batch(lines));
      for (let j = 0; j < chunk.length; j++) {
        const origIdx = chunk[j].idx;
        const tr = (parts[j] || "").trim() || cleaned[origIdx];
        results[origIdx] = tr;
        if (tr !== cleaned[origIdx]) toStore[keys[origIdx]] = tr;
      }
    } catch (_) {
      // clients5 失败时回退到三重容灾逐条翻译
      await Promise.all(
        chunk.map(async (c) => {
          try {
            const tr = await translateTextCached(cleaned[c.idx]);
            results[c.idx] = tr || cleaned[c.idx];
          } catch (__) {
            results[c.idx] = cleaned[c.idx];
          }
        })
      );
    }
  }

  if (Object.keys(toStore).length) {
    await chrome.storage.local.set(toStore);
  }
  return results;
}

chrome.runtime.onMessage.addListener((msg, _sender, sendResponse) => {
  (async () => {
    try {
      if (msg.type === "GET_SETTINGS") {
        sendResponse({ ok: true, settings: await getSettings() });
      } else if (msg.type === "SAVE_SETTINGS") {
        const next = await saveSettings(msg.settings || {});
        sendResponse({ ok: true, settings: next });
      } else if (msg.type === "ANALYZE_REPO") {
        const entry = await analyzeRepo(msg.payload);
        sendResponse({ ok: true, data: entry });
      } else if (msg.type === "SAVE_CUSTOM_REPO") {
        const { fullName, zhTitle, zhSummary, category } = msg.payload;
        const key = CACHE_PREFIX_REPO + fullName.toLowerCase();
        const old = (await chrome.storage.local.get(key))[key] || {};
        const entry = {
          ...old,
          fullName,
          zhTitle: zhTitle || old.zhTitle || fullName,
          zhSummary: zhSummary !== undefined ? zhSummary : old.zhSummary || "",
          category: category || old.category || "自定义",
          custom: true,
          updatedAt: Date.now()
        };
        await chrome.storage.local.set({ [key]: entry });
        sendResponse({ ok: true, data: entry });
      } else if (msg.type === "TRANSLATE_TEXT") {
        const translated = await translateTextCached(msg.text);
        sendResponse({ ok: true, translated });
      } else if (msg.type === "TRANSLATE_BATCH") {
        const translated = await translateBatchCached(msg.texts || []);
        sendResponse({ ok: true, translated });
      } else if (msg.type === "GET_CACHE_STATS") {
        const all = await chrome.storage.local.get(null);
        let repoCount = 0;
        let textCount = 0;
        for (const k of Object.keys(all)) {
          if (k.startsWith(CACHE_PREFIX_REPO)) repoCount++;
          else if (k.startsWith(CACHE_PREFIX_TEXT)) textCount++;
        }
        sendResponse({ ok: true, repoCount, textCount });
      } else if (msg.type === "CLEAR_CACHE") {
        const all = await chrome.storage.local.get(null);
        const toRemove = Object.keys(all).filter(
          (k) => k.startsWith(CACHE_PREFIX_REPO) || k.startsWith(CACHE_PREFIX_TEXT)
        );
        if (toRemove.length) await chrome.storage.local.remove(toRemove);
        sendResponse({ ok: true, removed: toRemove.length });
      } else if (msg.type === "EXPORT_REPO_CACHE") {
        const all = await chrome.storage.local.get(null);
        const repos = {};
        for (const [k, v] of Object.entries(all)) {
          if (k.startsWith(CACHE_PREFIX_REPO)) repos[k.slice(CACHE_PREFIX_REPO.length)] = v;
        }
        sendResponse({ ok: true, repos });
      } else if (msg.type === "IMPORT_REPO_CACHE") {
        const repos = msg.repos || {};
        const toSet = {};
        let count = 0;
        for (const [k, v] of Object.entries(repos)) {
          if (v && v.zhTitle) {
            toSet[CACHE_PREFIX_REPO + k.toLowerCase()] = v;
            count++;
          }
        }
        if (count) await chrome.storage.local.set(toSet);
        sendResponse({ ok: true, count });
      } else {
        sendResponse({ ok: false, error: "未知消息类型" });
      }
    } catch (err) {
      sendResponse({ ok: false, error: String(err && err.message ? err.message : err) });
    }
  })();
  return true;
});
