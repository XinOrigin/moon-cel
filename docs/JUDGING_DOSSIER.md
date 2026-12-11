# `moon-cel` (`XinOrigin/moon_cel` `v0.2.2`) — MoonBit 2026 开源大赛申报与评审导览

> **归档：v0.2.2 历史评审导览，不用于重交。** 下文旧版本的范围、体积、CI 和演示标签不能用来证明新版。请以 [v0.2.3 候选版技术验证](TZDB-2026f-VERIFICATION.md) 区分已实测的候选产物和仍待验证的发布渠道。

> **仓库地址**：[`https://github.com/XinOrigin/moon-cel`](https://github.com/XinOrigin/moon-cel)（`Apache-2.0` · 纯 MoonBit 实现 · 零外部 `[deps]`）  
> **包注册中心**：[`XinOrigin/moon_cel`（mooncakes.io）](https://mooncakes.io/docs/XinOrigin/moon_cel)  
> **版本演进**：`v0.1.0` 核心引擎 → `v0.2.0` `cel-spec` 一致性与外部基准 → `v0.2.1` 16 项红队缺陷修复与 MCP/Edge 示例 → `v0.2.2` Apache-2.0 §4(d) 全渠道同步、`mooncakes.io` 链接与构建/基准门禁加固  
> **在线零安装演示与三后端对比**：[`https://xinorigin.github.io/moon-cel/`](https://xinorigin.github.io/moon-cel/)

---

## 一、项目定位与核心差异

### 项目定位
**`moon-cel` 是一个零外部依赖的纯 MoonBit Google CEL（Common Expression Language）表达式与策略引擎**，面向本地、`wasm-gc`、`wasm` 与 `js` 四个目标平台。

引擎实现了 `cel-spec v0.26.0` 词法/语法解析、v1/v2 宏与 `cel.bind`、静态类型检查与静态代价预算、单遍 `O(N)` 记忆化部分求值（可重解析残差策略）、线性时间 Thompson NFA 正则及嵌入式现代 IANA DST 时区表；编译为 `473.4 KiB`（gzip `177.2 KiB`）零宿主导入 WasmGC 模块，适用于 AI Agent MCP 工具调用护栏、Kubernetes 准入校验与边缘策略沙箱。

### 生态定位与跨语言实测对比

下表对比了同赛道 Google CEL 实现在规范覆盖、Wasm 体积、延迟与能力边界上的实测表现（全部数据源自 [`docs/BENCHMARKS.md`](BENCHMARKS.md)；同生态的 `jaredzhou/mooncedar@0.1.5` 实现的是 AWS Cedar `permit`/`forbid` 策略模型而非 Google CEL，故不列入下表）：

| 对比维度 | `XinOrigin/moon_cel` (`v0.2.2`, M4 基准测于 `v0.2.1`) | `aloyscc/moon_cel` (`0.1.0`) | `cel.dev/cel-go` (`v0.33.4`) | `@marcbachmann/cel-js` (`v8.0.0`) |
| --- | --- | --- | --- | --- |
| 语言 / 模型与依赖 | Google CEL (`cel-spec v0.26.0`)，纯 MoonBit 0 外部依赖 | Google CEL (`v0.25.3` 有界 v0.1 子集)，纯 MoonBit | 官方 Go 参考实现 (+ Protobuf + ANTLR4) | 纯 JS CEL (0 npm 依赖) |
| 官方 `cel-spec` 一致性 | 1,771 / 1,775 (99.8%，22 核心+扩展套件，21/22 达 100%) | 未宣称（有界 v0.1 子集） | 参考基准 ~100%（含 `.proto` 与 `network_ext`） | 部分支持（不支持 RE2 `(?i)`） |
| Wasm 体积与宿主导入 | 473.4 KiB（gz 177.2 KiB），0 导入 | —（未发布 Wasm SDK） | 25.26 MiB（gz 4.81 MiB），24 导入 + 16.6 KiB `wasm_exec.js` | —（纯 JS ~222 KiB） |
| Node v26 子进程冷启动 | 35.5 ms | — | 184.1 ms | —（纯 JS） |
| Wasm 编译 / 部分求值 | 编译 53.5 µs / 部分求值 7.29 µs（FFI 16.7 µs） | 不支持部分求值 | 编译 2.36 ms / 部分求值 450.6 µs（FFI 368.2 µs） | 仅解析 7.36 µs（无编译/部分求值） |
| 宏、`optionals` 与扩展 | v1 + `macros2`、`cel.bind`、`optionals` (89/89)、6 套标准扩展、现代 IANA DST | v1 宏 + 基础字符串（无 `optionals`/时区） | 全量 + K8s `network_ext` | v1、`cel.bind`、可选子集 |
| ReDoS 正则 (`^(a+)+b$`，24 个 `'a'` + `'!'`) | 线性 Thompson NFA（WasmGC 7.99 µs，Native 6.26 µs） | 有界子集（无分组/字符类/分支） | 线性 Go RE2（Wasm 19.0 µs，Native 1.44 µs） | JS `RegExp` 指数回溯（136.1 ms） |
| `.proto` 反射支持边界 | 14 个 `google.protobuf.*` 常见类型 + JSON/`ObjectSchema` | 不支持 | 完整 `.proto` 描述符反射 | JSON / JS 对象 |

> **实测口径与各实现优势区间**：全部同机基准采集于 Apple M4（`arm64`）、Node.js v26.13.1、Go 1.27.4（`-ldflags="-s -w"`）；冷启动为 5 次独立 Node 子进程中位数（含进程启动、Wasm 实例化、1 环境、1 策略编译、1 次 JSON 解析与求值）。在 Native `arm64` 侧，`cel-go` 在预解析 Go map 稳态求值上领先（2.29 µs vs 8.82 µs），`moon-cel` 在原生编译（33.4 µs vs 251.8 µs）、部分求值（5.74 µs vs 50.2 µs）与端到端 JSON 护栏（9.64 µs vs 11.6 µs）领先；在无 Wasm FFI 与 RE2 `(?i)` 需求的良性原生 JS 对象求值场景，`cel-js` 保持更低调用开销（W1 为 1.83 µs，W2 为 3.96 µs）。

### 核心架构与实现要点
1. **CEL 规范覆盖与可重解析 `O(N)` 部分求值**：
   在零外部依赖下通过 22 个 `cel-spec v0.26.0` 核心与标准扩展套件的 `1,771 / 1,775`（99.8%，21/22 套件 100.0%）。运行时按 Kleene 三值逻辑吸收非致命操作数错误，同时保证 `EvalLimits` 步数超限错误不被短路吞没；支持元素级容器 `Unknown`、局部循环/`cel.bind` 变量遮蔽隔离、`4096` 节点字面量上限，并通过单遍记忆化 `prune_from_memo` 将挂起策略（如 `agent.human_approved`）剪枝为可重新编译执行的表面 CEL 残差语法。
2. **473.4 KiB 零导入 WasmGC 沙箱与 MCP / Edge 护栏**：
   编译为 `473.4 KiB`（gzip `177.2 KiB`）零宿主导入 WasmGC 模块（配零依赖 SDK：`npm/index.mjs` `2.4 KiB` + `npm/edge.mjs` `6.5 KiB`），内置预编译策略句柄表；Node v26 下子进程冷启动 `35.5 ms`、编译 `53.5 µs`、跨 JS↔Wasm JSON 边界部分求值 `16.7 µs`（同机 `cel-go` Go Wasm 分别为 `184.1 ms`、`2.36 ms` 与 `368.2 µs`）。附带 JSON-RPC 2.0 Stdio MCP 拦截器（[`npm/mcp_stdio_guardrail.mjs`](../npm/mcp_stdio_guardrail.mjs)，返回 `-32001 POLICY_BLOCKED` / `-32002 REQUIRE_HUMAN_APPROVAL` 及残差/`cost_used`）与 Cloudflare Worker 示例（[`examples/cf_worker_guardrail/`](../examples/cf_worker_guardrail/README.md)）。
3. **线性 Thompson NFA 正则与抗 DoS 资源上限**：
   自研 Thompson NFA 引擎在 `^(a+)+b$` 病态正则上保持微秒级线性耗时：24 个 `'a'` + `'!'` 下 WasmGC 为 `7.99 µs`、Native 为 `6.26 µs`（`@marcbachmann/cel-js` 为 `136.1 ms`，V8 浏览器 `RegExp` 为 `119.2 ms`）；增至 28 个 `'a'` + `'!'` 时 WasmGC 仍仅 `8.69 µs`（`cel-js` 退化至 `>2.1 s`）。结合 `v0.2.1` 修复的 16 项红队边界缺陷（解析链深度上限、KMP 线性子串匹配、1 MiB 折叠/连接上限、DAG 计量、`display`/`to_json` 截断上限），避免单线程 Edge 与浏览器事件循环被恶意表达式卡死。

---

## 二、《章程 5.1 阶段三》9 项硬指标验收证据表

以下 9 项体现 `v0.2.2` 已发布基线的证据。历史时区修复分支的测试、制品体积、导入数量与重新发布状态必须单独核验，不能沿用这张表的旧结果。

| # | 《章程 5.1 阶段三》指标 | 验收实证与可点击入口 |
| :-: | --- | --- |
| 1 | 公开开源仓库、原创与协议 | [`XinOrigin/moon-cel`](https://github.com/XinOrigin/moon-cel) · [`LICENSE`](../LICENSE)（`Apache-2.0`）· [`NOTICE`](../NOTICE) · [`moon.mod`](../moon.mod) 零外部 `[deps]` |
| 2 | `mooncakes.io` 包配置与归档洁净 | [`mooncakes.io/docs/XinOrigin/moon_cel`](https://mooncakes.io/docs/XinOrigin/moon_cel)；[`.moonignore`](../.moonignore) 排除 `scripts/`、`docs/`、`npm/` 等非包文件并通过 `moon package --list` 断言 |
| 3 | 语义化版本与变更日志 | [`CHANGELOG.md`](../CHANGELOG.md) 记录 `v0.1.0` → `v0.2.2` 完整变更及制品 SHA-256 |
| 4 | 静态检查、格式与 `.mbti` 接口 | `moon check --warn-list '@a' --target all` 0 错误 0 告警；`moon fmt --check` 与 `moon info` 校验全部 11 包 `pkg.generated.mbti` 零漂移 |
| 5 | 全目标测试与可执行文档测试 | 153 项 MoonBit 单测（含 [`README.mbt.md`](../README.mbt.md) 4 项 `moonbit check` 文档测试），覆盖 `wasm`/`wasm-gc`/`js`/`native` 四端共 612 次运行 |
| 6 | 多平台自动化 CI | [`.github/workflows/ci.yml`](../.github/workflows/ci.yml) 在 `ubuntu-latest` / `macos-latest` / `windows-latest` 全绿（`v0.2.2` 代码/制品 `main` 基线：[Run `#48495968537`](https://github.com/XinOrigin/moon-cel/actions/runs/48495968537)，全部门禁见 [Actions](https://github.com/XinOrigin/moon-cel/actions)；四端核验运行于三系统，CLI/Oracle/打包等脚本门禁运行于 `ubuntu-latest` 与本地环境） |
| 7 | 示例、MCP 护栏与差分预言机 | [`cmd/main`](../cmd/main/main.mbt)、[`examples/agent_guardrail`](../examples/agent_guardrail/main.mbt)、[`npm/mcp_stdio_guardrail.mjs`](../npm/mcp_stdio_guardrail.mjs)（`npm/test_mcp_stdio.mjs` 通过）、[`scripts/verify_oracle.py`](../scripts/verify_oracle.py)（`native == js` + 80/80 向量 & 4/4 残差等价）、[`scripts/conformance/run_conformance.py`](../scripts/conformance/run_conformance.py)（1,771/1,775） |
| 8 | 量化性能基准与在线演示 | [`moon_cel_bench_test.mbt`](../moon_cel_bench_test.mbt) + [`scripts/bench_external.py`](../scripts/bench_external.py) 同机对拍 `cel-go v0.33.4` 与 `cel-js v8.0.0`（数据见 [`docs/BENCHMARKS.md`](BENCHMARKS.md) 与 [`docs/assets/bench_external.svg`](assets/bench_external.svg)）；在线演示见文首链接 |
| 9 | 工程文档与 AI 使用披露 | 齐备使用手册、架构、一致性、基准、`NOTICE`（入口见第五节）与详述 12 项黑盒规范缺陷及 16 项红队 P0 缺陷修复记录的 [`AI_USAGE.md`](../AI_USAGE.md) |

### 历史时区补丁的核验入口

- 上游数据：[IANA TZDB 2026f](https://www.iana.org/time-zones)，原始数据包与 SHA-256 见 [`NOTICE`](../NOTICE)。本节只记录技术验收口径，不把待运行的检查写作通过。
- 首个复核用例：在 CEL 中执行 `timestamp('2006-03-20T12:00:00Z').getHours('America/New_York')`，预期 `7`。2007 年同一月日、同一 UTC 时刻的对应表达式预期 `8`。2006 年仍适用从 4 月开始的夏令时规则，不能套用 2007 年起的 3 月规则。建议同时查询 2006 年和 2007 年的春秋切换边界。
- 分别记录历史时区差分及 `cel-spec` 官方语料子集的结果。在 `native`、`js`、`wasm`、`wasm-gc` 验证同一用例，并区分补丁源码、本地重建制品和在线已发布制品。
- 发布时以同一候选提交附上 CI 结果、Mooncakes 安装回测、离线演示复核及产物体积与 SHA-256；未复测的数字继续标注为 `v0.2.2` 基线。

---

## 三、评审维度与核验索引（4×25 分制对齐）

| 评审维度 | 权重 | 工程实证与评委核验入口 |
| --- | :-: | --- |
| **1. 工程规范与跨端质量** | 25% | 对应第二节条目 1–6：11 包无环依赖、0 外部 `[deps]`、`--warn-list '@a'` 0 告警、`.mbti` 零漂移、153 项四端单测与 `v0.2.2` 三平台 CI（`Run #48495968537`）通过。 |
| **2. 规范完整度与核心机制** | 25% | `cel-spec v0.26.0` 核心+标准扩展 1,771/1,775（99.8%，21/22 套件 100%）；具备局部作用域隔离的单遍 `O(N)` 记忆化部分求值（可重解析残差 AST）、零导入 WasmGC 句柄缓存及 MCP Stdio `-32002` 审批拦截流。 |
| **3. 实测性能与可复现性** | 25% | `scripts/bench_external.py` 同机对拍 `cel-go v0.33.4`（Wasm 473.4 KiB vs 25.26 MiB、冷启动 35.5 ms vs 184.1 ms、编译 53.5 µs vs 2.36 ms、FFI 部分求值 16.7 µs vs 368.2 µs；Native 预解析 Go map `cel-go` 2.29 µs 领先）与 `cel-js v8.0.0`（24 `'a'` + `'!'` 7.99 µs vs 136.1 ms）；Web 三端校验和 `BIT_EXACT`；`run_conformance.py` 可直接复现。 |
| **4. 生态边界与工程披露** | 25% | 明确列出未实现项与语料分母：4 项有意精确比较 `big_lossy_double`、5 项 `list<*>`/`map<*>` 类型显示归一化、K8s `network_ext` `0/69`（Out of Scope）、8 个依赖未注册 `.proto` 描述符的 `.textproto` 文件（808 用例）、119 项跳过用例（106 项 proto2/proto3 + 13 项非 proto `container` 命名空间）及 `unknowns.textproto` 0 用例空桩；[`AI_USAGE.md`](../AI_USAGE.md) 公开 12 项规范缺陷与 16 项红队缺陷修复记录。 |

---

## 四、3 分钟在线验证指南（Playground → MCP Guardrail → 3-Backend Arena）

无需安装 MoonBit 或本地依赖，在支持 WasmGC 的现代浏览器中打开 [`https://xinorigin.github.io/moon-cel/`](https://xinorigin.github.io/moon-cel/)（源码见 [`docs/index.html`](index.html)，全部计算在浏览器本地完成，不上传数据）。

### 第 1 分钟：Tab 1 `CEL Playground & ReDoS Duel`（部分求值与 ReDoS 对比）
1. **默认部分求值**：页面加载后在 `WasmGC (0 imports)` 后端自动运行预设 `cel.bind + Optional (.?) + Partial Eval`（将 `device.trusted, user.mfa_verified` 标为未知路径），右侧面板显示 Static Type `bool`、Cost Budget 以及简化后的残差表达式 `device.trusted && user.mfa_verified`。也可切换顶部的 `v0.2.0 Extensions (format, sets, lists, macros2, IANA TZ)` 或 `Unicode Emoji & CJK` 查看扩展用例。
2. **ReDoS 对比测试**：点击页面下方的 `Run ReDoS Duel`（在 `^(a+)+b$` 上匹配 24 个 `'a'` + `'!'`）。
3. **观察结果**：`moon-cel Thompson NFA` 会在微秒级返回 `false`；随后 `Browser Native JS RegExp` 因指数回溯通常耗时数十至上百毫秒（视具体浏览器与硬件而定，页面会实时显示两者耗时比）。

### 第 2 分钟：Tab 2 `AI Agent MCP Guardrail`（预编译句柄与残差审批流）
1. **触发待审批残差**：切换至 `AI Agent MCP Guardrail` 选项卡（默认已加载 Preset `4. Off-Hours Prod Deploy (Pending Approval)`，模拟高费用 `deploy_prod` 且 `agent.human_approved` 未知）。
2. **观察结果**：顶部横幅显示黄色 `REQUIRE_HUMAN_APPROVAL`（`Paused: Waiting on Human Approval Residual`）；4 条预编译策略句柄中，破坏性 Shell 拦截与敏感路径检查返回 `ALLOW`，预算与非工作时间生产发布策略返回 `PENDING`，并输出最小残差 `agent.human_approved`。
3. **审批放行与拦截验证**：点击 `Grant human_approved = true`，状态变为绿色 `APPROVED`（`Tool Call Allowed`）；再切换顶部的 `2. Prompt-Injected rm -rf` 或 `3. Secret .env Exfiltration`，状态变为红色 `BLOCKED`。
4. **本地 MCP Stdio CLI 验证（可选）**：如需在本地验证完整的 JSON-RPC 2.0 Stdio 拦截流程，可执行：
   ```bash
   node npm/test_mcp_stdio.mjs
   ```

### 第 3 分钟：Tab 3 `3-Backend Arena`（WasmGC vs Wasm 1.0 vs MoonBit JS）
1. **运行三后端对比**：点击 `3-Backend Arena` 选项卡，浏览器会在 `WasmGC (473.4 KiB, 0 imports)`、`Wasm 1.0 (632.2 KiB, 0 imports)` 与 `MoonBit JS (2,254.1 KiB)` 上依次运行 5 组预设负载（`0. Full Compile`、`1. AI Agent MCP Guardrail`、`2. K8s Admission + .?`、`3. Partial Evaluation + O(N) Residual`、`4. ReDoS NFA + Extensions`）。
2. **观察结果**：`WasmGC` 产物大小约为 JS 的 `1/4.76`，界面会列出三端在 5 项负载下的耗时对比，且 `Parity` 列均显示 `BIT_EXACT`（三后端输出结果的 32 位校验和一致）。

---

## 五、本地复现命令与文件索引

```bash
python3 scripts/conformance/run_conformance.py   # 官方 cel-spec 黑盒一致性 (1,771/1,775)
python3 scripts/bench_external.py --write-svg    # 同机外部基线对拍 (cel-go / cel-js)
python3 scripts/verify_oracle.py                 # 80 向量差分预言机 + 4 组残差等价 + CLI 对拍
node npm/test_mcp_stdio.mjs                      # MCP JSON-RPC 2.0 Stdio 护栏 E2E
```

- **核心脚本与示例入口**：[`scripts/conformance/run_conformance.py`](../scripts/conformance/run_conformance.py) · [`scripts/bench_external.py`](../scripts/bench_external.py) · [`scripts/verify_oracle.py`](../scripts/verify_oracle.py) · [`npm/mcp_stdio_guardrail.mjs`](../npm/mcp_stdio_guardrail.mjs) · [`examples/cf_worker_guardrail/worker.mjs`](../examples/cf_worker_guardrail/worker.mjs)
- **项目文档索引**：[`PROJECT_PROPOSAL.md`](../PROJECT_PROPOSAL.md) · [`README.mbt.md`](../README.mbt.md) · [`docs/ARCHITECTURE.md`](ARCHITECTURE.md) · [`docs/CONFORMANCE_REPORT.md`](CONFORMANCE_REPORT.md) · [`docs/BENCHMARKS.md`](BENCHMARKS.md) · [`AI_USAGE.md`](../AI_USAGE.md) · [`NOTICE`](../NOTICE)

---

## 六、飞书申报表可直接复制文案

> **仅保留 v0.2.2 历史记录，不要复制或重新提交本节。** 本届表单如要求本人撰写，以原报名表要求为准。

### 6.1 飞书项目精简简介（严格 ≤ 200 字，当前 191 字）

```text
moon-cel(v0.2.2)是纯MoonBit零依赖CEL引擎，覆盖v1/v2宏、cel.bind、optionals与O(N)部分求值，cel-spec核心+扩展1771/1775(99.8%)；WasmGC 473.4KiB零导入(cel-go 25.26MiB)，冷启动35.5ms，NFA防ReDoS 7.99µs(cel-js 136.1ms)，153项单测覆盖四端。
```

### 6.2 飞书技术亮点与创新说明（严格 ≤ 500 字，当前 473 字）

```text
moon-cel(v0.2.2)为纯MoonBit零依赖Google CEL引擎：
1）规范覆盖：cel-spec核心+扩展通过1771/1775(99.8%，21/22套件100%，未含.proto与network_ext)，支持v1/v2宏、cel.bind、optionals、string.format、sets/lists/math/base64与现代IANA DST。
2）WasmGC：473.4KiB(zlib gz 177.2KiB)零导入；冷启动35.5ms、编译53.5µs、FFI部分求值16.7µs(cel-go Wasm为25.26MiB/184.1ms/2.36ms/368.2µs)，Web三端校验一致。
3）部分求值与护栏：O(N)残差剪枝，支持元素级Unknown、局部作用域隔离与可重解析AST；附离线MCP策略网关与CF Worker示例。
4）抗DoS与验证：Thompson NFA防回溯(24个'a'+'!' 7.99µs，cel-js 136.1ms)；153项单测+80向量差分，三系统CI通过。
```
