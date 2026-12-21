function sendMsg(msg) {
  return new Promise((resolve) => {
    chrome.runtime.sendMessage(msg, (resp) => resolve(resp || { ok: false }));
  });
}

const els = {
  enabled: document.getElementById("enabled"),
  enableUiTranslation: document.getElementById("enableUiTranslation"),
  enableFullAutoTranslate: document.getElementById("enableFullAutoTranslate"),
  enableRepoCards: document.getElementById("enableRepoCards"),
  enableReadmeAuto: document.getElementById("enableReadmeAuto"),
  displayMode: document.getElementById("displayMode"),
  engine: document.getElementById("engine"),
  llmBox: document.getElementById("llmBox"),
  llmBaseUrl: document.getElementById("llmBaseUrl"),
  llmApiKey: document.getElementById("llmApiKey"),
  llmModel: document.getElementById("llmModel"),
  githubToken: document.getElementById("githubToken"),
  cacheStats: document.getElementById("cacheStats"),
  statusMsg: document.getElementById("statusMsg"),
  btnSave: document.getElementById("btnSave"),
  btnExport: document.getElementById("btnExport"),
  btnImport: document.getElementById("btnImport"),
  btnClear: document.getElementById("btnClear"),
  importFile: document.getElementById("importFile")
};

function showStatus(msg, isError = false) {
  els.statusMsg.textContent = msg;
  els.statusMsg.style.color = isError ? "#cf222e" : "#1a7f37";
  setTimeout(() => {
    if (els.statusMsg.textContent === msg) els.statusMsg.textContent = "";
  }, 2600);
}

function toggleLlmVisibility() {
  els.llmBox.classList.toggle("hidden", els.engine.value !== "llm");
}

async function refreshStats() {
  const res = await sendMsg({ type: "GET_CACHE_STATS" });
  if (res.ok) {
    els.cacheStats.textContent = `已缓存 ${res.repoCount} 个仓库中文说明，${res.textCount} 段文本译文`;
  }
}

async function load() {
  const res = await sendMsg({ type: "GET_SETTINGS" });
  if (res.ok && res.settings) {
    const s = res.settings;
    els.enabled.checked = !!s.enabled;
    els.enableUiTranslation.checked = !!s.enableUiTranslation;
    els.enableFullAutoTranslate.checked = s.enableFullAutoTranslate !== false;
    els.enableRepoCards.checked = !!s.enableRepoCards;
    els.enableReadmeAuto.checked = !!s.enableReadmeAuto;
    els.displayMode.value = s.displayMode || "replace";
    els.engine.value = s.engine || "free";
    els.llmBaseUrl.value = s.llmBaseUrl || "https://api.deepseek.com/v1";
    els.llmApiKey.value = s.llmApiKey || "";
    els.llmModel.value = s.llmModel || "deepseek-chat";
    els.githubToken.value = s.githubToken || "";
    toggleLlmVisibility();
  }
  await refreshStats();
}

els.engine.addEventListener("change", toggleLlmVisibility);

els.btnSave.addEventListener("click", async () => {
  const payload = {
    enabled: els.enabled.checked,
    enableUiTranslation: els.enableUiTranslation.checked,
    enableFullAutoTranslate: els.enableFullAutoTranslate.checked,
    enableRepoCards: els.enableRepoCards.checked,
    enableReadmeAuto: els.enableReadmeAuto.checked,
    displayMode: els.displayMode.value,
    engine: els.engine.value,
    llmBaseUrl: els.llmBaseUrl.value.trim(),
    llmApiKey: els.llmApiKey.value.trim(),
    llmModel: els.llmModel.value.trim(),
    githubToken: els.githubToken.value.trim()
  };
  const res = await sendMsg({ type: "SAVE_SETTINGS", settings: payload });
  if (res.ok) showStatus("设置已保存，刷新 GitHub 页面立即生效");
  else showStatus("保存失败：" + (res.error || "未知错误"), true);
});

els.btnClear.addEventListener("click", async () => {
  const res = await sendMsg({ type: "CLEAR_CACHE" });
  if (res.ok) {
    showStatus(`已清理 ${res.removed} 条缓存`);
    await refreshStats();
  }
});

els.btnExport.addEventListener("click", async () => {
  const res = await sendMsg({ type: "EXPORT_REPO_CACHE" });
  if (!res.ok) return showStatus("导出失败", true);
  const blob = new Blob([JSON.stringify(res.repos, null, 2)], { type: "application/json" });
  const url = URL.createObjectURL(blob);
  const a = document.createElement("a");
  a.href = url;
  a.download = "github-zh-insight-cache.json";
  a.click();
  URL.revokeObjectURL(url);
  showStatus("中文备注库已导出");
});

els.btnImport.addEventListener("click", () => els.importFile.click());

els.importFile.addEventListener("change", async (e) => {
  const file = e.target.files[0];
  if (!file) return;
  try {
    const json = JSON.parse(await file.text());
    const res = await sendMsg({ type: "IMPORT_REPO_CACHE", repos: json });
    if (res.ok) {
      showStatus(`成功导入 ${res.count} 条仓库中文备注`);
      await refreshStats();
    }
  } catch (_) {
    showStatus("导入失败：JSON 格式无效", true);
  }
  e.target.value = "";
});

load();
