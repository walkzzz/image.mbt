#!/usr/bin/env node
// imgtool MCP server —— stdio JSON-RPC 2.0，无第三方依赖。
// 设计：本进程只做协议 + 参数校验 + 文件桥接，真正的解码/编码/处理在 MoonBit 侧
// (cmd/imgtool)。这样 CLI 与 MCP 走同一条代码路径，行为不会漂移。

import { spawn } from "node:child_process";
import { fileURLToPath } from "node:url";
import path from "node:path";
import fs from "node:fs";
import os from "node:os";

const HERE = path.dirname(fileURLToPath(import.meta.url));
const REPO_ROOT = path.resolve(HERE, "../..");

// 版本从 moon.mod 读，避免手写常量长期漂移
function serverVersion() {
  try {
    const mod = fs.readFileSync(path.join(REPO_ROOT, "moon.mod"), "utf8");
    return (mod.match(/version\s*=\s*"([^"]+)"/) || [])[1] || "0.0.0";
  } catch {
    return "0.0.0";
  }
}

const SERVER_INFO = { name: "imgtool", version: serverVersion() };

function findBinary() {
  const candidates = [
    process.env.IMGTOOL_BIN,
    path.join(
      REPO_ROOT,
      "_build/native/release/build/walkzzz/image.mbt/cmd/imgtool/imgtool.exe",
    ),
    path.join(
      REPO_ROOT,
      "_build/native/release/build/walkzzz/image.mbt/cmd/imgtool/imgtool",
    ),
    path.join(REPO_ROOT, "target/release/imgtool.exe"),
  ].filter(Boolean);
  for (const c of candidates) {
    try {
      if (fs.statSync(c).isFile()) return c;
    } catch {}
  }
  throw new Error(
    "找不到 imgtool 可执行文件，请先 `moon build --release cmd/imgtool`，或用 IMGTOOL_BIN 指定路径",
  );
}

const BIN = (() => {
  try {
    return findBinary();
  } catch (e) {
    return null;
  }
})();

const MIME = {
  png: "image/png",
  jpeg: "image/jpeg",
  webp: "image/webp",
  bmp: "image/bmp",
  qoi: "image/qoi",
  gif: "image/gif",
};

function runImgTool(args) {
  return new Promise((resolve) => {
    if (!BIN) {
      resolve({
        ok: false,
        code: "process/invalid_argument",
        message: "imgtool 二进制缺失",
        hint: "先运行 moon build --release cmd/imgtool，或设置 IMGTOOL_BIN",
      });
      return;
    }
    const child = spawn(BIN, args, { windowsHide: true });
    let out = "";
    let err = "";
    child.stdout.on("data", (d) => (out += d));
    child.stderr.on("data", (d) => (err += d));
    child.on("error", (e) =>
      resolve({
        ok: false,
        code: "decode/decode_failed",
        message: `启动 imgtool 失败: ${e.message}`,
        hint: "检查可执行文件权限与路径",
      }),
    );
    child.on("close", () => {
      const line = out.trim().split("\n").filter(Boolean).pop();
      if (line) {
        try {
          resolve(JSON.parse(line));
          return;
        } catch {}
      }
      resolve({
        ok: false,
        code: "decode/decode_failed",
        message: (err || out || "imgtool 无输出").slice(0, 400),
        hint: "检查输入文件是否为有效图像",
      });
    });
  });
}

// ---------------------------------------------------------------------------
// 工具定义：6 个工具覆盖 读 / 写 / 变换 / 体检 / 脱敏
// ---------------------------------------------------------------------------

const str = (description) => ({ type: "string", description });
const int = (description, minimum) => ({
  type: "integer",
  description,
  ...(minimum ? { minimum } : {}),
});
const outProp = str("输出文件路径；省略则直接以内联图片返回（base64）");

// 7 条 Recipe 各一个工具：schema 稳定，参数即 recipe 的标志位。
// dry_run=true 时只出计划（只读容器头、不解码、不落盘），给 agent 先看代价再决定。
const dryProp = {
  type: "boolean",
  description:
    "只出步骤计划：不解码、不落盘，回 steps[] / out 尺寸 / decode_pixels / peak_frame_bytes",
};

const recipeTool = (name, description, props, required = []) => ({
  name,
  description,
  inputSchema: {
    type: "object",
    properties: { input: str("输入图像路径"), ...props, dry_run: dryProp, output: outProp },
    required: ["input", ...required],
    additionalProperties: false,
  },
});

function recipeTools() {
  return [
    recipeTool(
      "thumb",
      "缩略图：按最长边等比缩小，可给体积上限（超限自动降质量再缩）。",
      {
        longest: int("目标最长边像素（默认 512）", 1),
        max_bytes: int("输出体积上限（字节）；超限自动降质量并按 4/5 缩长边重试", 1),
        format: str("输出格式；省略时按输出扩展名推断，再无则 png"),
        quality: int("有损格式质量 1-100（默认 85）", 1),
      },
    ),
    recipeTool(
      "avatar",
      "头像：先按中心取正方形，再缩到指定边长。",
      { longest: int("正方形边长像素（默认 256）", 1) },
    ),
    recipeTool(
      "code_intake",
      "条码/二维码扫码入库：命中结果在 codes[]（kind/data/confidence/x,y,w,h），不改像素。",
      {},
    ),
    recipeTool(
      "doc_scan",
      "拍照文档增强：灰度 + CLAHE 去光照 + 自适应二值化，输出固定 1 通道 png；steps 记 text-lines 前后行数。",
      { longest: int("二值化之后再缩的最长边（默认不缩）", 1) },
    ),
    recipeTool(
      "ecom_white",
      "电商白底：边框估背景 + 距离掩膜 + 最大连通域 + 掩膜收缩，硬判合成后居中 pad 成正方形（纯色影棚背景有效）。",
      { tol: int("前景宽容度（默认 36，越大越把浅色商品当前景）", 1) },
    ),
    recipeTool(
      "redact_id",
      "证件票据脱敏：自动命中条码区 + 手工 regions，整块填纯黑（不可逆），重编码天然不带 EXIF。",
      {
        regions: str("手工框，逗号分隔可多块：\"x,y,w,h\" 或 \"x,y,w,h;x,y,w,h\""),
        block: int("命中框外扩像素（默认 4）", 0),
      },
    ),
    {
      name: "thumb_batch",
      description:
        "批量缩略：多输入逐张同一条 thumb 逻辑，回执给每张尺寸/字节与合计（peak_frame_pixels 是单张最大帧，不是累计）。",
      inputSchema: {
        type: "object",
        properties: {
          inputs: {
            type: "array",
            items: { type: "string" },
            description: "输入图像路径列表",
          },
          out_dir: str("落盘目录；省略则只回执不落盘"),
          suffix: str("输出名后缀（默认 _t）"),
          longest: int("目标最长边像素（默认 512）", 1),
          dry_run: dryProp,
        },
        required: ["inputs"],
        additionalProperties: false,
      },
    },
  ];
}
const TOOLS = [
  {
    name: "analyze",
    description:
      "读取图像头信息并统计像素（宽高、通道、均值、标准差、最小/最大）。不写文件，最快的体检入口。",
    inputSchema: {
      type: "object",
      properties: { input: str("输入图像路径（任意支持格式）") },
      required: ["input"],
      additionalProperties: false,
    },
  },
  {
    name: "decode",
    description: "解码任意支持格式并归一化为目标格式（默认 png），可同时缩放体积。",
    inputSchema: {
      type: "object",
      properties: {
        input: str("输入图像路径"),
        format: str("输出格式: png|jpeg|webp|bmp|qoi|auto；省略时按输出扩展名推断，再无则 png"),
        quality: int("jpeg/webp 质量 1-100（默认 90）", 1),
        output: outProp,
      },
      required: ["input"],
      additionalProperties: false,
    },
  },
  {
    name: "encode",
    description: "把图像写成指定格式文件；与 decode 同路径，但必须显式给 format。",
    inputSchema: {
      type: "object",
      properties: {
        input: str("输入图像路径"),
        format: str("输出格式: png|jpeg|webp|bmp|qoi（必填）"),
        quality: int("有损格式质量 1-100（默认 90）", 1),
        output: outProp,
      },
      required: ["input", "format"],
      additionalProperties: false,
    },
  },
  {
    name: "resize",
    description:
      "缩放。mode=cover 等比铺满后居中裁切；mode=contain 等比装入并留白。",
    inputSchema: {
      type: "object",
      properties: {
        input: str("输入图像路径"),
        width: int("目标宽（像素）", 1),
        height: int("目标高（像素）", 1),
        mode: str("cover（默认）或 contain"),
        format: str("输出格式；省略时按输出扩展名推断，再无则沿用输入格式"),
        quality: int("有损格式质量 1-100（默认 90）", 1),
        output: outProp,
      },
      required: ["input", "width", "height"],
      additionalProperties: false,
    },
  },
  {
    name: "crop",
    description: "矩形裁剪，越界直接报错（不静默裁）。",
    inputSchema: {
      type: "object",
      properties: {
        input: str("输入图像路径"),
        x: int("左上角 x", 0),
        y: int("左上角 y", 0),
        width: int("裁切宽", 1),
        height: int("裁切高", 1),
        format: str("输出格式；省略时按输出扩展名推断，再无则沿用输入格式"),
        quality: int("有损格式质量 1-100（默认 90）", 1),
        output: outProp,
      },
      required: ["input", "x", "y", "width", "height"],
      additionalProperties: false,
    },
  },
  {
    name: "sanitize",
    description:
      "脱敏：重编码剥元数据（EXIF/GPS/XMP/ICC/缩略图）+ 对已知区域做块均值打码 + strict 档整图模糊。policy=metadata/standard/strict。",
    inputSchema: {
      type: "object",
      properties: {
        input: str("输入图像路径"),
        policy: str("metadata（默认，只剥元数据）/ standard（+已知区域打码）/ strict（+整图模糊）"),
        regions: str("打码区域，逗号分隔可多块：\"x,y,w,h\" 或 \"x,y,w,h;x,y,w,h\""),
        block: int("打码块边长像素（默认 12）", 1),
        blur: int("strict 档 box blur 半径（默认 8）", 1),
        format: str("输出格式；省略时按输出扩展名推断，再无则按 policy 默认（strict 强制 png）"),
        quality: int("有损格式质量 1-100（默认 90）", 1),
        output: outProp,
      },
      required: ["input"],
      additionalProperties: false,
    },
  },
  ...recipeTools(),
];

// ---------------------------------------------------------------------------
// 参数 → argv
// ---------------------------------------------------------------------------

function requireArgs(params, required) {
  for (const k of required) {
    if (params[k] === undefined || params[k] === null) {
      return `缺少必填参数: ${k}`;
    }
  }
  return null;
}

function tmpOut(ext) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "imgtool-"));
  return path.join(dir, `out.${ext}`);
}

const EXT_BY_FORMAT = { png: "png", jpeg: "jpg", jpg: "jpg", webp: "webp", bmp: "bmp", qoi: "qoi", gif: "gif" };

function extFor(fmt, fallback = "png") {
  return EXT_BY_FORMAT[fmt || fallback] || fallback;
}

function guessExt(file) {
  const e = path.extname(file).replace(".", "").toLowerCase();
  return EXT_BY_FORMAT[e] || e || "png";
}

async function callTool(name, params, budget) {
  const tool = TOOLS.find((t) => t.name === name);
  if (!tool) {
    return {
      isError: true,
      payload: { ok: false, code: "process/invalid_argument", message: `未知工具: ${name}`, hint: "调用 tools/list 查看可用工具" },
    };
  }
  const missing = requireArgs(params, tool.inputSchema.required);
  if (missing) {
    return {
      isError: true,
      payload: { ok: false, code: "process/invalid_argument", message: missing, hint: "对照 inputSchema 传参" },
    };
  }

  const base = budget ? ["--mem-budget", String(budget)] : [];
  // thumb_batch 的落盘由 out_dir 决定，没有单文件 target；dry_run 一律不产文件
  const batch = name === "thumb_batch";
  const dry = params.dry_run === true;
  const target = batch
    ? ""
    : params.output || tmpOut(name === "doc_scan" ? "png" : extFor(params.format, guessExt(params.input)));
  const inline = !params.output && !batch && !dry;

  let sub;
  let rest = [];
  switch (name) {
    case "analyze":
      sub = "analyze";
      rest = [params.input];
      break;
    case "decode":
    case "encode":
      sub = "decode";
      rest = [params.input, target];
      if (params.format) rest.push("--format", params.format);
      if (params.quality) rest.push("--quality", String(params.quality));
      break;
    case "resize":
      sub = "resize";
      rest = [params.input, target, "--width", String(params.width), "--height", String(params.height)];
      if (params.mode) rest.push("--mode", params.mode);
      if (params.format) rest.push("--format", params.format);
      if (params.quality) rest.push("--quality", String(params.quality));
      break;
    case "crop":
      sub = "crop";
      rest = [
        params.input,
        target,
        "--x", String(params.x),
        "--y", String(params.y),
        "--width", String(params.width),
        "--height", String(params.height),
      ];
      if (params.format) rest.push("--format", params.format);
      if (params.quality) rest.push("--quality", String(params.quality));
      break;
    case "thumb":
    case "avatar":
    case "code_intake":
    case "doc_scan":
    case "ecom_white":
    case "redact_id": {
      sub = "recipe";
      rest = [name.replace(/_/g, "-"), params.input];
      if (!dry) rest.push(target);
      if (params.longest) rest.push("--longest", String(params.longest));
      if (params.max_bytes) rest.push("--max-bytes", String(params.max_bytes));
      if (params.quality) rest.push("--quality", String(params.quality));
      if (params.format) rest.push("--format", params.format);
      if (params.tol) rest.push("--tol", String(params.tol));
      if (params.regions) rest.push("--regions", params.regions);
      if (params.block) rest.push("--block", String(params.block));
      if (dry) rest.push("--dry-run");
      break;
    }
    case "thumb_batch":
      sub = "recipe";
      rest = ["thumb-batch", ...(Array.isArray(params.inputs) ? params.inputs : [])];
      if (params.out_dir) rest.push("--out-dir", params.out_dir);
      if (params.suffix) rest.push("--suffix", params.suffix);
      if (params.longest) rest.push("--longest", String(params.longest));
      if (dry) rest.push("--dry-run");
      break;
    case "sanitize":
      sub = "sanitize";
      rest = [params.input, target];
      if (params.policy) rest.push("--policy", params.policy);
      if (params.regions) rest.push("--regions", params.regions);
      if (params.block) rest.push("--block", String(params.block));
      if (params.blur) rest.push("--blur", String(params.blur));
      if (params.format) rest.push("--format", params.format);
      if (params.quality) rest.push("--quality", String(params.quality));
      break;
  }

  const args = [sub, ...base, ...rest];

  const res = await runImgTool(args);
  if (!res.ok) return { isError: true, payload: res };

  if (name === "analyze") return { isError: false, payload: res };

  const content = [{ type: "text", text: JSON.stringify(res) }];
  if (inline && target) {
    try {
      const bytes = fs.readFileSync(target);
      const fmt = res.format || guessExt(target);
      content.push({
        type: "image",
        data: bytes.toString("base64"),
        mimeType: MIME[fmt] || "application/octet-stream",
      });
    } catch (e) {
      return {
        isError: true,
        payload: { ok: false, code: "process/process_failed", message: `读回输出失败: ${e.message}`, hint: "检查临时目录权限" },
      };
    }
  }
  return { isError: false, payload: res, content };
}

function toolResult(r) {
  if (r.isError) {
    const p = r.payload;
    return {
      isError: true,
      content: [
        {
          type: "text",
          text: JSON.stringify({ ok: false, code: p.code, message: p.message, hint: p.hint }),
        },
      ],
    };
  }
  return { isError: false, content: r.content || [{ type: "text", text: JSON.stringify(r.payload) }] };
}

// ---------------------------------------------------------------------------
// JSON-RPC 循环
// ---------------------------------------------------------------------------

let memBudget = process.env.IMGTOOL_MEM_BUDGET || 0;

function handle(msg) {
  const id = msg.id;
  const method = msg.method;
  if (method === "initialize") {
    return {
      jsonrpc: "2.0",
      id,
      result: {
        protocolVersion: "2024-11-05",
        capabilities: { tools: { listChanged: false } },
        serverInfo: SERVER_INFO,
        instructions:
          "图像工具箱：analyze 体检、decode/encode 转格式、resize 缩放、crop 裁剪、sanitize 去元数据，以及与库层同源的 7 条 Recipe（thumb / avatar / code_intake / doc_scan / ecom_white / redact_id / thumb_batch）。每条 Recipe 都接受 dry_run:true，先出步骤计划（不解码、不落盘）。失败统一返回 {ok:false,code,message,hint}。",
      },
    };
  }
  if (method === "notifications/initialized" || method === "initialized") return null;
  if (method === "ping") return { jsonrpc: "2.0", id, result: {} };
  if (method === "tools/list") {
    return { jsonrpc: "2.0", id, result: { tools: TOOLS } };
  }
  if (method === "tools/call") {
    const name = msg.params?.name;
    const args = msg.params?.arguments || {};
    const budget = args.mem_budget || memBudget;
    return callTool(name, args, budget).then((r) => ({
      jsonrpc: "2.0",
      id,
      result: toolResult(r),
    }));
  }
  if (method === "shutdown" || method === "exit") {
    process.exit(0);
  }
  return {
    jsonrpc: "2.0",
    id,
    error: { code: -32601, message: `未实现的方法: ${method}` },
  };
}

let buf = "";
process.stdin.setEncoding("utf8");
process.stdin.on("data", async (chunk) => {
  buf += chunk;
  while (true) {
    const nl = buf.indexOf("\n");
    if (nl < 0) break;
    const line = buf.slice(0, nl).trim();
    buf = buf.slice(nl + 1);
    if (!line) continue;
    let msg;
    try {
      msg = JSON.parse(line);
    } catch {
      process.stdout.write(
        JSON.stringify({ jsonrpc: "2.0", id: null, error: { code: -32700, message: "JSON 解析失败" } }) + "\n",
      );
      continue;
    }
    try {
      const reply = await handle(msg);
      if (reply) process.stdout.write(JSON.stringify(reply) + "\n");
    } catch (e) {
      process.stdout.write(
        JSON.stringify({
          jsonrpc: "2.0",
          id: msg?.id ?? null,
          error: { code: -32603, message: String(e && e.message ? e.message : e) },
        }) + "\n",
      );
    }
  }
});
