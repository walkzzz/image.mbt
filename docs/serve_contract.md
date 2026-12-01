# `imgtool serve` 命令面契约（serve@1）

> 状态：**契约已冻结，监听未实现**（`implemented: false`）。本文件是命令面的唯一真值来源之一，
> 另一份是 `imgtool serve --plan` 的 JSON；`scripts/check_serve_contract.mjs` 保证两者不漂移。

为什么先冻结命令面再动手实现：HTTP 层的每一条路由、每一个字段、每一个状态码一旦上线就会被调用方
写死，改一次就是一次破坏性变更。先把面定下来，实现阶段就只剩"填空"，不会边写边改口。

## 1. 启动

```
imgtool serve [--addr 127.0.0.1] [--port 8730] [--max-conn 4]
              [--mem-budget BYTES] [--max-pixels N] [--max-ms MS]
              [--plan]
```

| 开关 | 默认 | 语义 |
|---|---|---|
| `--addr` | `127.0.0.1` | 监听地址。默认只绑回环，对外暴露必须显式写 |
| `--port` | `8730` | 端口，1–65535，越界回 `process/invalid_argument` |
| `--max-conn` | `4` | 并发的处理任务上限，1–64 |
| `--mem-budget` | `268435456` | 单请求内存预算，同时是**请求体上限**（超了直接 413，不进内存） |
| `--max-pixels` | 由预算换算 | 单请求像素上限 |
| `--max-ms` | `10000` | 单请求软截止；`<=0` 不限时 |
| `--plan` | — | **只打印契约 JSON 并退出**，不监听。这是本版唯一已实现的行为 |

预算三个开关与 CLI 同名同义，不做第二套命名——调用方从 CLI 迁到 HTTP 时不需要重新学参数。

## 2. 路由

| 方法 | 路径 | 语义 | 成功响应 |
|---|---|---|---|
| `GET` | `/healthz` | 存活探测：版本、uptime、当前并发 | `200` JSON `{ok,version,uptime_s,max_conn}` |
| `GET` | `/version` | 版本与构建目标 | `200` JSON `{ok,version,target}` |
| `GET` | `/recipes` | 8 条 Recipe 的 id / summary / 计划步骤链，与 `imgtool recipes` 同源 | `200` JSON `{ok,recipes:[...]}` |
| `POST` | `/recipe/:name` | 请求体是图片字节；query 参数与同名 CLI flags 同义；默认回图 | `200` 图字节 + `X-Img-*` 头；`?format=json` 回 JSON |

v1 没有写接口，也没有"处理完落盘"的模式：请求体进来、结果字节出去，服务端不碰磁盘。
要落盘由调用方自己做——这条约束让服务可以跑在只读容器里。

## 3. 请求参数（query string）

与 CLI flags 同名同义，不另起一套：

| 参数 | 语义 |
|---|---|
| `format` | 输出格式（`png` / `jpeg` / `webp` / `pnm`），省略按 `accept` 推断 |
| `quality` | `1`–`100`，仅 JPEG / WebP 有损 |
| `max-pixels` | 单请求像素上限，覆盖服务级默认 |
| `max-bytes` | 单请求输出体积上限（超了回 `budget/limit_bytes`） |
| `max-ms` | 单请求软截止（命中回 `budget/limit_time`） |
| `dry-run` | `1` 时只回 JSON 元信息，不回图字节 |

## 4. 状态码

状态码只做粗分类，**调用方应按 JSON 里的 `code` 分流**（码与 CLI 完全同族）：

| 状态码 | 对应 `code` 家族 | 说明 |
|---|---|---|
| `200` | — | 成功（图字节或 JSON） |
| `400` | `decode/*` | 坏图 / 不支持的格式 |
| `404` | — | 未知 Recipe 名 |
| `405` | — | 方法不允许（如 `GET /recipe/:name`） |
| `413` | `budget/limit_bytes` | 请求体或输出体积超限 |
| `422` | `process/*` · `budget/limit_pixels` · `budget/limit_time` · `invalid_argument` | 参数或算力/时间预算问题 |
| `500` | `encode/*` · 内部异常 | 兜底，不 panic，一律回 JSON |
| `503` | — | 并发已满，附 `Retry-After: 1` |

失败体固定为 `{ok:false, code, message, hint}`，与 CLI 完全一致——这样同一个客户端解析器能同时吃 CLI
和 HTTP 的返回。

## 5. 响应头

| 头 | 说明 |
|---|---|
| `Content-Type` | `image/png` 等，或 `application/json` |
| `Content-Length` | 必有；**不支持 chunked 请求体**，实现阶段靠它提前判 413 |
| `X-Img-Width` / `X-Img-Height` / `X-Img-Channels` | 输出图元信息 |
| `X-Img-Bytes` | 输出字节数 |
| `X-Img-Ms` | 处理耗时，毫秒，3 位小数 |
| `X-Img-Recipe` | 命中的 Recipe 名 |
| `Retry-After` | 仅 `503` 出现，固定 `1` 秒 |

## 6. 并发模型

单线程 async：`Server::run_forever(handler, max_connections=max_conn)`。任务级并发，峰值内存
≈ `max_conn` × 单请求预算（默认 4 × 256 MiB）。满载时新连接回 `503` + `Retry-After: 1`。

这条不是实现细节而是**对外承诺**：`--max-conn` 就是调用方能拿来算内存的那一个数。

## 7. 退出码

| 码 | 含义 |
|---|---|
| `0` | 正常（服务被信号终止） |
| `1` | 启动失败：端口占用 / 参数非法 / 契约校验失败 |
| `2` | 预算不可满足（沿用 `budget/unsatisfiable` 合同） |

## 8. 当前状态

`imgtool serve --plan` → 契约 JSON，退出码 `0`。
`imgtool serve`（任意监听参数）→ `{ok:false, code:"serve/not_implemented", exit_code:1}`，参数先做范围校验
（`--port`、`--max-conn` 越界会先报 `process/invalid_argument`），再报未实现。

**为什么不先起一个空壳服务**：空壳的每一条行为都是"还没想清楚"的默认值，客户端一旦接入就会把这些
默认值当契约。宁可让调用方先照契约写客户端，也不上线一个行为待定的端口。

## 9. 不承诺

- 不做 TLS 终止（放在反向代理后面）。
- 不做鉴权（默认只绑回环；对外暴露时由前置代理负责）。
- 不做请求队列：满载即 `503`，不排队，避免延迟不可预期。
- 不做多版本共存：`schema` 变更即破坏性变更，只能整体升级。
