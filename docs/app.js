import {
  img_version,
  img_qr_png_hex,
  img_qr_max_bytes,
  img_qr_filter_png_hex,
  img_png_summary,
  img_partial_demo,
  img_partial_scan,
  img_partial_plan,
  img_partial_plan_at,
  img_budget,
  img_recipe_run,
} from "./playground.js";

const $ = (sel) => document.querySelector(sel);
const $$ = (sel) => Array.from(document.querySelectorAll(sel));
const setText = (id, text) => {
  const node = $(id);
  if (node) node.textContent = text;
};

/* ---------- 主题 ---------- */

const THEME_KEY = "image-mbt-theme";
const themeToggle = $("#theme-toggle");

function applyTheme(theme) {
  document.documentElement.dataset.theme = theme;
  if (themeToggle) {
    themeToggle.textContent = theme === "dark" ? "◐" : "☀";
    themeToggle.setAttribute(
      "aria-label",
      theme === "dark" ? "切换到浅色主题" : "切换到深色主题",
    );
    themeToggle.title = themeToggle.getAttribute("aria-label");
  }
}

if (themeToggle) {
  themeToggle.addEventListener("click", () => {
    const next = document.documentElement.dataset.theme === "dark" ? "light" : "dark";
    applyTheme(next);
    try {
      localStorage.setItem(THEME_KEY, next);
    } catch {
      /* 隐私模式忽略 */
    }
  });
  applyTheme(document.documentElement.dataset.theme === "light" ? "light" : "dark");
}

/* ---------- hex → PNG ---------- */

function hexToBytes(hex) {
  if (!hex || hex.length === 0 || hex.length % 2 !== 0) return null;
  const out = new Uint8Array(hex.length / 2);
  for (let i = 0; i < out.length; i++) {
    const value = Number.parseInt(hex.slice(i * 2, i * 2 + 2), 16);
    if (Number.isNaN(value)) return null;
    out[i] = value;
  }
  return out;
}

function showPng(image, hex) {
  const bytes = hexToBytes(hex);
  if (!bytes) return 0;
  if (image.dataset.url) URL.revokeObjectURL(image.dataset.url);
  const url = URL.createObjectURL(new Blob([bytes], { type: "image/png" }));
  image.src = url;
  image.dataset.url = url;
  image.style.display = "block";
  return bytes.length;
}

/** 生成失败时清掉旧图，避免「报错但画面仍是上一次的二维码」。 */
function hidePng(image) {
  if (!image) return;
  if (image.dataset.url) {
    URL.revokeObjectURL(image.dataset.url);
    delete image.dataset.url;
  }
  image.removeAttribute("src");
  image.style.display = "none";
}

/* ---------- 演示动作 ---------- */

// ISO 18004 要求二维码四周静区 ≥ 4 模块；后端也会把更小的值夹到 4。
const QR_QUIET_ZONE = 4;

let qrMaxBytes = 17;
try {
  qrMaxBytes = img_qr_max_bytes();
} catch {
  /* 旧构建产物兜底：v1-L 固定 17 字节 */
}

let lastHex = "";
let lastKind = "";

/** 输入变化后，之前的 PNG 摘要不再代表当前参数，必须显式失效。 */
function invalidateSummary() {
  lastHex = "";
  lastKind = "";
  setText("#summary-out", "参数已变更，请重新生成后再取摘要");
}

function utf8Length(text) {
  return new TextEncoder().encode(text).length;
}

function qrFailureText(text) {
  const bytes = utf8Length(text.trim());
  if (bytes === 0) return "生成失败：请输入文本";
  return `生成失败：${bytes} 字节超出 ${qrMaxBytes} 字节上限（UTF-8，中文 1 字 = 3 字节）`;
}

function runQr() {
  const text = $("#qr-text").value;
  const modulePx = Number($("#qr-module").value);
  const image = $("#qr-img");
  const started = performance.now();
  const hex = img_qr_png_hex(text, modulePx, QR_QUIET_ZONE);
  if (!hex) {
    hidePng(image);
    lastHex = "";
    lastKind = "";
    setText("#qr-out", qrFailureText(text));
    setText("#hero-size", "—");
    return;
  }
  const bytes = showPng(image, hex);
  lastHex = hex;
  lastKind = "QR";
  const ms = (performance.now() - started).toFixed(1);
  setText("#qr-out", `PNG ${bytes} 字节 · 模块 ${modulePx}px · 静区 ${QR_QUIET_ZONE} · ${ms} ms`);
  setText("#hero-size", `${bytes} B`);
  image.alt = `二维码：${text}`;
}

function runFilter() {
  const text = $("#filter-text").value;
  const brightness = Number($("#filter-brightness").value);
  const blur = Number($("#filter-blur").value);
  const image = $("#filter-img");
  const started = performance.now();
  const hex = img_qr_filter_png_hex(text, brightness, blur);
  if (!hex) {
    hidePng(image);
    lastHex = "";
    lastKind = "";
    setText("#filter-out", qrFailureText(text).replace("生成失败", "处理失败"));
    setText("#hero-size", "—");
    return;
  }
  const bytes = showPng(image, hex);
  lastHex = hex;
  lastKind = "滤镜";
  const ms = (performance.now() - started).toFixed(1);
  setText(
    "#filter-out",
    `亮度 ${brightness} · 方框模糊 ${blur}px · PNG ${bytes} 字节 · ${ms} ms`,
  );
  setText("#hero-size", `${bytes} B`);
  image.alt = `滤镜二维码：${text}（亮度 ${brightness}，模糊 ${blur}px）`;
}

function runSummary() {
  if (!lastHex) {
    setText("#summary-out", "先生成一张 PNG（QR 或滤镜）");
    return;
  }
  try {
    const summary = img_png_summary(lastHex);
    setText("#summary-out", summary ? `${lastKind}：${summary}` : "解码失败");
  } catch {
    setText("#summary-out", "解码失败");
  }
}


/* ---------- Recipe 卡 ---------- */

const STEP_COLORS = ["#2563eb", "#7c3aed", "#0ea5e9", "#f59e0b", "#10b981", "#ef4444"];

/** 参数缺省：卡上没给滑杆的那维用库默认（longest=0 表示原尺寸、quality=85、block=8）。 */
function recipeParams(card) {
  const params = { longest: 0, quality: 85, block: 8 };
  card.querySelectorAll("[data-param]").forEach((el) => {
    const key = el.dataset.param;
    if (key) params[key] = Number(el.value);
  });
    return params;
}

/** 按 ms 比例铺彩条；某一步太短（< 总量的 2%）时给个最小宽度，否则看不见也点不到。 */
function renderStepBar(bar, steps, total) {
  bar.textContent = "";
  const sum = steps.reduce((acc, step) => acc + Math.max(step.ms, 0), 0);
  steps.forEach((step, i) => {
    const seg = document.createElement("span");
    const ms = Math.max(step.ms, 0);
    seg.className = "seg";
    seg.style.flexGrow = String(sum > 0 ? ms / sum : 1 / steps.length);
    seg.style.background = STEP_COLORS[i % STEP_COLORS.length];
    const code = document.createElement("em");
    code.textContent = step.step;
    seg.appendChild(code);
    seg.title = total > 0 ? `${step.step} · ${step.ms} ms（${((ms / sum) * 100).toFixed(0)}%）` : step.step;
    bar.appendChild(seg);
  });
}

function runRecipeCard(button) {
  const card = button.closest(".recipe-card");
  if (!card) return;
  const name = card.dataset.recipe;
  const params = recipeParams(card);
  const image = card.querySelector(".demo-img");
  const bar = card.querySelector(".step-bar");
  const meta = card.querySelector(".rc-meta");
  let raw = "";
  try {
    raw = img_recipe_run(name, params.longest, params.quality, params.block);
  } catch {
    raw = "";
  }
  if (!raw) {
    hidePng(image);
    bar.textContent = "";
    meta.textContent = `${name} 失败：参数越界或图像无法解码`;
    return;
  }
  const out = JSON.parse(raw);
  showPng(image, out.png);
  renderStepBar(bar, out.steps, out.total_ms);
  const shape = `${out.w}×${out.h} · ${out.ch}ch · ${out.bytes} B · ${out.format}`;
  meta.textContent = `${name} · ${shape} · 合计 ${out.total_ms} ms（${out.steps.length} 步，页面计时归零：ms 全来自回执）`;
  image.alt = `${name} 输出：${shape}`;
}

const ACTIONS = { qr: runQr, filter: runFilter, summary: runSummary, recipe: runRecipeCard };

$$("button[data-run]").forEach((button) => {
  button.addEventListener("click", () => {
    const action = ACTIONS[button.dataset.run];
    if (action) action(button);
  });
});

const ENTER_ACTIONS = [
  ["#qr-text", "qr"],
  ["#filter-text", "filter"],
];

ENTER_ACTIONS.forEach(([selector, action]) => {
  const field = $(selector);
  if (!field) return;
  field.addEventListener("keydown", (event) => {
    if (event.key !== "Enter") return;
    event.preventDefault();
    const button = $(`button[data-run="${action}"]`);
    if (button) button.click();
  });
});

["#qr-text", "#filter-text", "#qr-module"].forEach((selector) => {
  const field = $(selector);
  if (!field) return;
  field.addEventListener("input", () => {
    if (lastHex) invalidateSummary();
  });
});

/* ---------- 半扫描滑杆 ---------- */

const pctInput = $("#partial-pct");
const pctImage = $("#partial-img");
const pctOut = $("#partial-out");

function renderPartial(pct) {
  const raw = img_partial_demo(pct);
  let data = null;
  try {
    data = JSON.parse(raw);
  } catch {
    data = null;
  }
  if (!data || !data.png) {
    if (pctOut) pctOut.textContent = `pct=${pct}% · wasm 返回空（编码或解码失败）`;
    return;
  }
  const shown = showPng(pctImage, data.png);
  const where = data.finished
    ? `解完 ${data.jpeg.toLocaleString()} B 全长`
    : `停在 scan ${data.scan} · ${data.done}/${data.total} ${data.stuck ? "（字节用尽）" : "（继续可解）"}`;
  if (pctOut) {
    pctOut.textContent =
      `pct=${pct}% · 喂 ${data.fed.toLocaleString()} / ${data.jpeg.toLocaleString()} B · ${where} · 成型帧 PNG ${shown.toLocaleString()} B`;
  }
}

if (pctInput) {
  let queued = false;
  const label = $("#partial-pct-value");
  const run = () => {
    queued = false;
    const pct = Number(pctInput.value);
    if (label) label.textContent = `${pct}%`;
    renderPartial(pct);
  };
  pctInput.addEventListener("input", () => {
    if (label) label.textContent = `${pctInput.value}%`;
    if (queued) return;
    queued = true;
    requestAnimationFrame(run);
  });
  if (label) label.textContent = `${pctInput.value}%`;
  // 首次渲染推迟到空闲，避免和首屏其它 wasm 调用抢时间
  const first = () => setTimeout(run, 250);
  if ("requestIdleCallback" in window) requestIdleCallback(first);
  else first();
}

/* ---------- 按扫描停的滑杆 ---------- */

const scanInput = $("#scan-k");
const scanImage = $("#scan-img");
const scanOut = $("#scan-out");

function renderScan(k) {
  const raw = img_partial_scan(k);
  let data = null;
  try {
    data = JSON.parse(raw);
  } catch {
    data = null;
  }
  if (!data || !data.png) {
    if (scanOut) scanOut.textContent = `k=${k} · wasm 返回空（编码或解码失败）`;
    return;
  }
  if (scanInput && data.scans > 0 && Number(scanInput.max) !== data.scans) {
    scanInput.max = String(data.scans);
  }
  const label = $("#scan-k-value");
  if (label) label.textContent = `${k} / ${data.scans}`;
  const shown = showPng(scanImage, data.png);
  if (scanOut) {
    const tail = data.finished ? "全部扫描解完" : `该条 ${data.done}/${data.total} 单位`;
    scanOut.textContent =
      `只解完前 ${k} 条扫描（共 ${data.scans} 条）· ${tail} · 成型帧 PNG ${shown.toLocaleString()} B`;
  }
}

if (scanInput) {
  let queuedScan = false;
  const runScan = () => {
    queuedScan = false;
    renderScan(Number(scanInput.value));
  };
  scanInput.addEventListener("input", () => {
    if (queuedScan) return;
    queuedScan = true;
    requestAnimationFrame(runScan);
  });
  const first = () => {
    renderPlan();
    setTimeout(runScan, 350);
  };
  if ("requestIdleCallback" in window) requestIdleCallback(first);
  else first();
}

/* ---------- 停点代价表 + 预算反解（同一条链的正反向） ---------- */

const scanPlan = $("#scan-plan");

/** 全档代价表只算一次：滑杆拖动时拿它做零成本判定，wasm 只在停手后复核真实帧。 */
let planCache = null;

function parseJson(raw) {
  try {
    return JSON.parse(raw);
  } catch {
    return null;
  }
}

function loadPlan() {
  if (planCache) return planCache;
  const data = parseJson(img_partial_plan());
  if (!data || !Array.isArray(data.plan)) return null;
  planCache = data;
  return planCache;
}

/** 与 CLI / wasm 同一规则：装得下的最深档；一档都装不下记 0。 */
function pickFromPlan(rows, limit) {
  let pick = 0;
  let png = 0;
  let used = 0;
  for (const r of rows) {
    if (r.png <= limit) {
      pick = r.scan;
      png = r.png;
      used = r.bytes;
    }
  }
  return { pick, png, used };
}

const kbOf = (n) => `${(n / 1024).toFixed(1)}KB`;

/** limit 为 0 时只列代价，不判装不装得下。 */
function planText(limit) {
  const base = loadPlan();
  if (!base) return "停点代价表不可用";
  const rows = base.plan;
  const pick = limit > 0 ? pickFromPlan(rows, limit).pick : -1;
  const marks = rows.map((r) => {
    const tag = limit <= 0 ? "" : r.png <= limit ? (r.scan === pick ? " ✓选" : " ✓") : " ✗";
    return `K${r.scan}: ${kbOf(r.bytes)}→${kbOf(r.png)}${tag}`;
  });
  const head =
    `停点代价（JPEG ${kbOf(base.jpeg)} / ${base.scans} 条扫描，收多少字节 → 帧多大）` +
    (limit > 0 ? `，按 ${kbOf(limit)} 预算打勾` : "");
  return `${head}：${marks.join(" · ")}`;
}

function renderPlan() {
  if (!scanPlan) return;
  scanPlan.textContent = planText(0);
}

const budgetInput = $("#budget-kb");
const budgetImage = $("#budget-img");
const budgetOut = $("#budget-out");
const budgetHint = $("#budget-hint");

let budgetTimer = 0;

/** 拖动过程：只用缓存的全档表，零解码给出挑档结论。 */
function renderBudgetInstant(kbTarget) {
  const limit = Math.max(1, Math.round(kbTarget)) * 1024;
  if (scanPlan) scanPlan.textContent = planText(limit);
  const label = $("#budget-kb-value");
  if (label) label.textContent = `${kbTarget}KB`;
  const base = loadPlan();
  if (!base) return;
  const rows = base.plan;
  const p = pickFromPlan(rows, limit);
  const minPng = rows.length > 0 ? rows[0].png : 0;
  if (budgetHint) {
    budgetHint.textContent =
      p.pick > 0
        ? `预算 ${kbOf(limit)} → 最深 K${p.pick}/${base.scans} · 帧 ${kbOf(p.png)} · 已收 JPEG ${kbOf(p.used)} · 余量 ${kbOf(limit - p.png)}`
        : `预算 ${kbOf(limit)} 装不下最浅一档（K1 帧 ${kbOf(minPng)}）`;
  }
  if (budgetOut) {
    budgetOut.textContent =
      p.pick > 0
        ? `在 ${kbTarget}KB 预算内能解到第 ${p.pick} 条扫描（共 ${base.scans} 条）：帧 ${p.png.toLocaleString()} B。`
        : `连第 1 条扫描的帧（${minPng.toLocaleString()} B）都超过 ${kbTarget}KB：这条预算给不出可显示帧，下面是 K1 参考帧。`;
  }
}

/** 停手后：wasm 一趟同时出表、挑档与该档真实帧，用来确认即时判定。 */
function renderBudgetConfirmed(kbTarget, bytes) {
  const data = parseJson(img_partial_plan_at(bytes));
  if (!data || !data.hex || !data.budget) return;
  if (budgetImage) showPng(budgetImage, data.hex);
  if (scanPlan) scanPlan.textContent = planText(bytes);
  const b = data.budget;
  if (budgetHint) {
    budgetHint.textContent = b.fit
      ? `预算 ${kbOf(bytes)} → 反解 K${b.scan_no}/${data.scans} · 帧 ${kbOf(b.png_bytes)} · 已收 JPEG ${kbOf(b.bytes_used)} · 余量 ${kbOf(b.headroom_bytes)}`
      : `预算 ${kbOf(bytes)} 连 K1 的帧（${kbOf(b.png_bytes)}）都装不下；下图是退回的参考帧。`;
  }
  if (budgetOut) {
    budgetOut.textContent = b.fit
      ? `在 ${kbTarget}KB 预算内能解到第 ${b.scan_no} 条扫描（共 ${data.scans} 条）：帧 ${b.png_bytes.toLocaleString()} B，wasm 一趟出表与挑档。`
      : `这条预算给不出可显示帧：最浅一档 ${b.png_bytes.toLocaleString()} B 已超上限。`;
  }
}

if (budgetInput) {
  let queued = false;
  const fire = () => {
    const kbTarget = Number(budgetInput.value) || 0;
    renderBudgetInstant(kbTarget);
    clearTimeout(budgetTimer);
    budgetTimer = setTimeout(() => {
      renderBudgetConfirmed(kbTarget, Math.max(1, Math.round(kbTarget)) * 1024);
    }, 240);
  };
  budgetInput.addEventListener("input", () => {
    if (queued) return;
    queued = true;
    requestAnimationFrame(() => {
      queued = false;
      fire();
    });
  });
  const firstBudget = () => setTimeout(() => {
    if (scanPlan) scanPlan.textContent = planText(0);
    renderBudgetInstant(Number(budgetInput.value) || 0);
  }, 520);
  if ("requestIdleCallback" in window) requestIdleCallback(firstBudget);
  else firstBudget();
}

/* ---------- 复制 ---------- */

async function copyText(text) {
  if (navigator.clipboard && window.isSecureContext) {
    await navigator.clipboard.writeText(text);
    return;
  }
  const area = document.createElement("textarea");
  area.value = text;
  area.setAttribute("readonly", "");
  area.style.position = "fixed";
  area.style.opacity = "0";
  document.body.appendChild(area);
  area.select();
  document.execCommand("copy");
  document.body.removeChild(area);
}

$$("[data-copy-target]").forEach((button) => {
  button.addEventListener("click", async () => {
    const target = document.getElementById(button.dataset.copyTarget);
    if (!target) return;
    const original = button.textContent;
    try {
      await copyText(target.textContent.trim());
      button.textContent = "已复制";
    } catch {
      button.textContent = "复制失败";
    }
    setTimeout(() => {
      button.textContent = original;
    }, 1400);
  });
});

/* ---------- 导航高亮 ---------- */

const navLinks = $$(".nav a");
const sections = navLinks
  .map((link) => document.querySelector(link.getAttribute("href")))
  .filter(Boolean);

if ("IntersectionObserver" in window && sections.length > 0) {
  const observer = new IntersectionObserver(
    (entries) => {
      entries.forEach((entry) => {
        if (!entry.isIntersecting) return;
        navLinks.forEach((link) => {
          link.classList.toggle(
            "active",
            link.getAttribute("href") === `#${entry.target.id}`,
          );
        });
      });
    },
    { rootMargin: "-45% 0px -50% 0px", threshold: 0 },
  );
  sections.forEach((section) => observer.observe(section));
}

/* ---------- 移动端导航（< 960px 折叠为抽屉） ---------- */

const nav = $(".nav");
const navToggle = $("#nav-toggle");

if (nav && navToggle) {
  const setOpen = (open) => {
    nav.dataset.open = open ? "true" : "false";
    navToggle.setAttribute("aria-expanded", open ? "true" : "false");
  };
  setOpen(false);
  navToggle.addEventListener("click", () => {
    setOpen(nav.dataset.open !== "true");
  });
  $$(".nav a").forEach((link) => {
    link.addEventListener("click", () => setOpen(false));
  });
  document.addEventListener("keydown", (event) => {
    if (event.key === "Escape") setOpen(false);
  });
}

/* ---------- 初始化 ---------- */

setText("#hero-version", img_version());
setText("#hero-exports", "5");

try {
  const heroHex = img_qr_png_hex("image.mbt", 4, QR_QUIET_ZONE);
  const heroBytes = showPng($("#hero-qr"), heroHex);
  if (heroBytes > 0) {
    setText("#hero-size", `${heroBytes} B`);
    setText("#hero-status", "已就绪 · 本地计算");
  } else {
    setText("#hero-status", "生成失败");
  }
} catch {
  setText("#hero-status", "运行失败");
}

runQr();

/* 滑杆旁的读数：拖动时先更新数字，点「运行」才真正算。 */
$$(".recipe-card [data-param]").forEach((input) => {
  input.addEventListener("input", () => {
    const val = input.closest(".recipe-card").querySelector("[data-role='val']");
    if (val) val.textContent = input.value;
  });
});
