const host = "com.docket_zh.time_insights";
const activeInterval = 2000;
const inactiveInterval = 10000;
let heartbeatTimer;
let port;
let pending;
let busy = false;
let revision = 0;
let activeTabID;
let activeWindowID;
let lastLease;
let wakeTimer;

// 每个端口只保留一个请求；码头未授权当前前台浏览器时只返回空许可。
function connect() {
  if (port) return port;
  const next = chrome.runtime.connectNative(host);
  port = next;
  next.onMessage.addListener(message => {
    if (port !== next) return;
    if (message.restart) {
      port = undefined;
      lastLease = undefined;
      pending?.("");
      next.disconnect();
      schedule();
      return;
    }
    pending?.(message.lease || "");
  });
  next.onDisconnect.addListener(() => {
    void chrome.runtime.lastError;
    if (port !== next) return;
    port = undefined;
    lastLease = undefined;
    pending?.("");
  });
  return next;
}

function request(message) {
  return new Promise(resolve => {
    const channel = connect();
    const timeout = setTimeout(() => {
      channel.disconnect();
      if (port === channel) port = undefined;
      lastLease = undefined;
      pending?.("");
    }, 1500);
    pending = value => {
      clearTimeout(timeout);
      pending = undefined;
      resolve(value);
    };
    try {
      channel.postMessage(message);
    } catch {
      pending("");
    }
  });
}

const protectedHosts = ["paypal.com", "stripe.com", "alipay.com", "1password.com", "bitwarden.com",
  "mail.google.com", "outlook.live.com", "outlook.office.com", "icloud.com"];
const protectedWord = /(?:^|[^a-z0-9])(?:log[\s_-]?(?:in|on)|sign[\s_-]?(?:in|up|on)|auth(?:entication|orize)?|accounts?|oauth2?|sso|register|password|passkey|checkout|billing|payments?|wallet|banking|finance|medical|health|patient|verify|verification|2fa|mfa)(?:$|[^a-z0-9])/i;
function safeHost(raw) {
  if (!raw || raw.length > 8192) return;
  try {
    const url = new URL(raw);
    if (!["http:", "https:"].includes(url.protocol) || url.username || url.password) return;
    const host = url.hostname.replace(/\.$/, "");
    if (!/^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z][a-z0-9-]*[a-z0-9]$/i.test(host) ||
        /\.(?:local|localhost|internal|onion|test|invalid)$/.test(host) ||
        protectedHosts.some(blocked => host === blocked || host.endsWith("." + blocked))) return;
    const surface = decodeURIComponent(url.pathname + url.search + url.hash);
    if (protectedWord.test(host) || protectedWord.test(surface) ||
        /登录|注册|密码|支付|付款|结账|银行卡|账单|病历/.test(surface) ||
        /(?:token|session|credential|secret|api[_-]?key)[^&=]*=/i.test(surface)) return;
    return host;
  } catch {
    return undefined;
  }
}

// 每个获准文档只安装一次隔离世界观察器；稳定页面以消息续期，不反复注入。
function inspectPage() {
  const key = "__docklingPrivacyWatcher";
  globalThis[key]?.stop();
  const watched = new Set();
  const observers = [];
  let expires = Date.now() + 5000;
  let safe = false;
  let dirty = false;
  let stopped = false;
  const fields = 'input[type="password" i], input[autocomplete*="password" i], input[autocomplete*="username" i], input[autocomplete*="one-time-code" i], input[autocomplete*="cc-" i], input[name*="cardnumber" i], input[name*="cvc" i], form[action*="login" i], form[action*="payment" i]';
  const relevant = "input, form, iframe, frame";
  function invalidate() {
    if (stopped || Date.now() > expires) { stop(); return; }
    safe = false;
    if (dirty) return;
    dirty = true;
    chrome.runtime.sendMessage({ type: "dockling-privacy-changed" }).catch(() => stop());
  }
  function onFrameLoad(event) {
    if (["IFRAME", "FRAME"].includes(event.target?.tagName)) invalidate();
  }
  function containsFields(node) {
    return node.nodeType === 1 && (node.matches(relevant) || node.querySelector(relevant));
  }
  function protectedDocument(doc) {
    if (!watched.has(doc)) {
      watched.add(doc);
      const observer = new MutationObserver(records => {
        if (records.some(record => record.type === "attributes"
          ? record.target.matches(relevant)
          : [...record.addedNodes, ...record.removedNodes].some(containsFields))) invalidate();
      });
      observer.observe(doc, { subtree: true, childList: true, attributes: true,
        attributeFilter: ["type", "autocomplete", "name", "action", "src"] });
      doc.addEventListener("load", onFrameLoad, true);
      observers.push(observer);
    }
    if (doc.querySelector(fields)) return true;
    for (const frame of doc.querySelectorAll("iframe, frame")) {
      if (!frame.contentDocument || protectedDocument(frame.contentDocument)) return true;
    }
    return false;
  }
  function stop() {
    if (stopped) return;
    stopped = true;
    observers.forEach(observer => observer.disconnect());
    watched.forEach(doc => doc.removeEventListener("load", onFrameLoad, true));
    chrome.runtime.onMessage.removeListener(onMessage);
    delete globalThis[key];
  }
  function onMessage(message, _sender, respond) {
    if (message.type === "dockling-privacy-stop") { stop(); respond({ safe: false }); }
    if (message.type !== "dockling-privacy-check") return;
    if (stopped || Date.now() > expires) { stop(); respond({ safe: false, expired: true }); return; }
    expires = Date.now() + 5000;
    respond({ safe: safe && !dirty });
  }
  safe = document.readyState !== "loading" && !protectedDocument(document);
  chrome.runtime.onMessage.addListener(onMessage);
  globalThis[key] = { stop };
  return safe;
}

let watchedTabID;
async function stopWatching() {
  const previous = watchedTabID;
  watchedTabID = undefined;
  if (previous !== undefined) {
    try { await chrome.tabs.sendMessage(previous, { type: "dockling-privacy-stop" }); } catch { /* 文档已关闭 */ }
  }
}

let pageDirty = true;
async function pageIsSafe(tab) {
  if (watchedTabID !== tab.id) await stopWatching();
  watchedTabID = tab.id;
  if (!pageDirty) {
    try {
      const cached = await chrome.tabs.sendMessage(tab.id, { type: "dockling-privacy-check" });
      if (!cached?.expired) return cached?.safe === true;
    } catch { /* 当前文档的首次检查 */ }
  }
  pageDirty = false;
  const [result] = await chrome.scripting.executeScript({ target: { tabId: tab.id }, func: inspectPage });
  return result?.result === true;
}

async function currentTab() {
  const window = await chrome.windows.getLastFocused();
  if (!window.focused || window.type !== "normal") return;
  activeWindowID = window.id;
  if (window.incognito) return { private: true };
  const [tab] = await chrome.tabs.query({ windowId: window.id, active: true });
  activeTabID = tab?.id;
  return tab;
}

async function inspect() {
  if (busy) return;
  busy = true;
  const startingRevision = revision;
  try {
    // 需要识别私密窗口，避免误用普通配置文件的最后窗口；不查询私密标签。
    const permitted = await chrome.extension.isAllowedIncognitoAccess() &&
      await chrome.permissions.contains({
        permissions: ["tabs", "scripting"],
        origins: ["http://*/*", "https://*/*"]
      });
    const lease = await request({ status: permitted ? "ready" : "permission" });
    lastLease = lease || undefined;
    if (!lease || startingRevision !== revision) { await stopWatching(); return; }

    let tab;
    let domain;
    let status = "tab";
    try {
      tab = await currentTab();
      if (!tab) {
        status = "unfocused";
      } else if (!tab.incognito && !tab.private && tab.status === "complete") {
        domain = safeHost(tab.url);
        if (domain) {
          const safe = await pageIsSafe(tab);
          const latest = await currentTab();
          if (!safe || latest?.id !== tab.id ||
              latest.url !== tab.url || latest.status !== "complete") domain = undefined;
        }
      }
    } catch {
      domain = undefined;
    }
    if (!tab || tab.incognito || tab.private || tab.status !== "complete" || !safeHost(tab.url)) await stopWatching();
    if (startingRevision === revision) {
      await request({ status, lease, observed: Date.now(), ...(domain ? { domain } : {}) });
    }
  } catch {
    lastLease = undefined;
  } finally {
    busy = false;
    clearTimeout(heartbeatTimer);
    heartbeatTimer = setTimeout(() => void update(), lastLease ? activeInterval : inactiveInterval);
    if (startingRevision !== revision) schedule();
  }
}

let clearAt;
async function update() {
  if (busy) return;
  if (clearAt && lastLease) {
    const observed = clearAt;
    clearAt = undefined;
    busy = true;
    try {
      await request({ status: "unfocused", lease: lastLease, observed });
    } finally {
      busy = false;
    }
  } else {
    clearAt = undefined;
  }
  await inspect();
}

function schedule() {
  if (wakeTimer !== undefined) return;
  wakeTimer = setTimeout(() => {
    wakeTimer = undefined;
    void update();
  }, 0);
}

function changed() {
  pageDirty = true;
  revision += 1;
  clearAt ??= Date.now();
  schedule();
}

chrome.tabs.onActivated.addListener(({ windowId }) => {
  if (activeWindowID === undefined || windowId === activeWindowID) changed();
});
chrome.tabs.onUpdated.addListener((id, change) => {
  if (id === activeTabID && (change.url !== undefined || change.status === "loading")) changed();
});
chrome.tabs.onRemoved.addListener(id => {
  if (id === activeTabID) changed();
});
chrome.windows.onFocusChanged.addListener(changed);
chrome.permissions.onAdded.addListener(changed);
chrome.permissions.onRemoved.addListener(changed);
chrome.runtime.onStartup.addListener(schedule);
chrome.runtime.onInstalled.addListener(schedule);
chrome.runtime.onMessage.addListener((message, sender) => {
  if (message.type === "dockling-privacy-changed" && sender.tab?.id === activeTabID) changed();
});
schedule();
