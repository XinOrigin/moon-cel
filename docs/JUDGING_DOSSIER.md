# `moon-cel` (`XinOrigin/moon_cel` `v0.2.1`) — MoonBit 2026 开源大赛申报与评审导览包

> **仓库地址**：[`https://github.com/XinOrigin/moon-cel`](https://github.com/XinOrigin/moon-cel)（`Apache-2.0` · 纯原创 · 零外部依赖）
> **包注册中心**：[`XinOrigin/moon_cel`（mooncakes.io）](https://mooncakes.io/docs/XinOrigin/moon_cel)（零外部 `[deps]`）
> **当前演进版本**：`v0.2.1`（`v0.1.0` 核心引擎 → `v0.2.0` 官方 `google/cel-spec` v0.26.0 99.8% 一致性与外部基准 → `v0.2.1` 16 项红队 P0 对抗加固 + MCP Stdio 护栏网关 + Cloudflare Worker 边缘模板）
> **在线零安装演示与三后端竞技场**：[`https://xinorigin.github.io/moon-cel/`](https://xinorigin.github.io/moon-cel/)

---

## 一、项目一句话定位与核心差异化

### 一句话定位
**`moon-cel` 是纯 MoonBit、零第三方依赖的生产级 Google CEL（Common Expression Language）策略与表达式引擎**——覆盖词法/语法、v1/v2 宏与 `cel.bind`、静态类型与 Kubernetes 级静态代价预算、$O(N)$ 记忆化部分求值（可重解析残差策略）、线性时间 Thompson NFA 正则与 ~100+ 纯 MoonBit IANA DST 时区，编译成 **473.4 KiB 零导入 WasmGC 沙箱**与 `wasm`/`js`/`native` 全四端，为 **AI Agent MCP 工具调用护栏**、**K8s 准入校验**与**边缘零冷启动风控**提供微秒级确定性执行。

### 诚实生态定位与跨语言实测对比（全部数据源于 [`docs/BENCHMARKS.md`](BENCHMARKS.md)）
在 MoonBit 与 JS/Go 生态中，同类包存在明确的定位与能力差异（以下全部对比经源码、`mooncakes.io` API 元数据及同机实测验证）：
- `aloyscc/moon_cel@0.1.0` 明确声明为 *"intentionally bounded v0.1 subset"*（未实现 `optionals`、时间戳/持续时间、`string.format` / `sets_ext` / `lists_ext` / `macros2`、部分求值、Wasm SDK 及正则分组/字符类/分支）；
- `jaredzhou/mooncedar@0.1.5` 实现的是 **AWS Cedar**（`permit`/`forbid` RBAC/ABAC，依赖 `moonbitlang/x@0.4.45`、`preferred_target: "native"`），而非 Google CEL；
- Google 官方 `cel.dev/cel-go@v0.33.4` 虽拥有完整 `.proto` 反射，但编译为 Go Wasm 体积高达 **`25.26 MiB`**（gzip `4.81 MiB`）且需 **`24` 个 `gojs.*` 宿主导入**与 `16.6 KiB` `wasm_exec.js`；
- 纯 JS `@marcbachmann/cel-js@v8.0.0` 拒绝 RE2 `(?i)` 标志、易受 **ReDoS 指数级回溯攻击**（24 个 `'a'` 阻塞 **`136.1 ms`**），且缺少部分求值、运行时成本计量与 Wasm 沙箱隔离。

| 对比维度 | `XinOrigin/moon_cel` (`v0.2.1`) | `aloyscc/moon_cel` (`0.1.0`) | `jaredzhou/mooncedar` (`0.1.5`) | Google `cel.dev/cel-go` (`v0.33.4`) | `@marcbachmann/cel-js` (`v8.0.0`) |
| --- | --- | --- | --- | --- | --- |
| **语言 / 模型与依赖** | Google CEL (`cel-spec v0.26.0`)，纯 MoonBit **`0` 外部依赖** | Google CEL (`v0.25.3` 有界子集)，纯 MoonBit | AWS Cedar (`permit`/`forbid`)，依赖 `moonbitlang/x` | 官方 Go 参考实现 (+ Protobuf + ANTLR4) | 纯 JS CEL (`0` npm 依赖) |
| **官方 `cel-spec` 一致性** | **1,771 / 1,775 (99.8%)**，22 核心+标准扩展套件 **21/22 达 100%** | 未宣称（有界 v0.1 子集） | N/A（Cedar 494 测） | 参考基准 ~100%（含 `.proto` 反射） | 部分支持（不支持 `(?i)`） |
| **Wasm 体积、导入与对称冷启动** | **`473.4 KiB`**（gz **`177.2 KiB`**），**`0` 导入**，冷启动 **`35.5 ms`** | 未发布 Wasm SDK | 未发布 Wasm SDK | `25.26 MiB`（gz `4.81 MiB`），`24` 导入，`184.1 ms` (**5.2× 慢**) | N/A（纯 JS ~`222 KiB`） |
| **Wasm 编译 / FFI 部分求值** | 编译 **`53.5 µs`** / FFI 部分求值 **`16.7 µs`** | 不支持部分求值 | `evaluate` + `reauthorize` | 编译 `2,364 µs` (**44.2× 慢**) / FFI 部分求值 `368.2 µs` (**22.1× 慢**) | 仅解析 `7.36 µs`（无部分求值） |
| **宏、`optionals` 与标准扩展** | 全量 v1 + `macros2` + `cel.bind` + `optionals` (89/89) + 6 扩展 + IANA DST | v1 宏 + 基础字符串（无 `optionals`/时区） | Cedar 实体与集合操作 | 全量 + K8s `network_ext` | v1 + `cel.bind` + 可选子集 |
| **ReDoS 安全 (`^(a+)+b$`, 24`'a'`)** | 线性 Thompson NFA（WasmGC **`7.99 µs`**，Native **`6.26 µs`**） | 有界子集（无分组/字符类/分支） | `like` 通配符匹配 | 线性 Go RE2（Wasm `19.0 µs`，Native `1.44 µs`） | **易受攻击**（`136.1 ms` = **慢 17,024×**） |
| **`.proto` 反射诚实边界** | 14 个 `google.protobuf.*` 常见类型 + JSON/`ObjectSchema` | 不支持 | N/A（Cedar JSON） | **完整** `.proto` 描述符反射 | JSON / JS 对象 |

### 三大核心技术支柱
1. **支柱一 · 高合规纯 MoonBit Google CEL 引擎与可重解析 $O(N)$ 部分求值**：
   在零外部依赖下覆盖 22 个 `cel-spec v0.26.0` 核心与标准扩展套件（**1,771 / 1,775 = 99.8%**，**21/22 套件 100.0%**）。运行时支持 Kleene 三值逻辑错误吸收、不可绕过的 `EvalLimits`、元素级容器 `Unknown`、局部循环/`cel.bind` 变量防劫持、`4096` 节点字面量预算，以及单遍记忆化 `prune_from_memo` 将挂起策略（如 `agent.human_approved`）剪枝为 **100% 可重新编译执行的 CEL 残差 AST**。
2. **支柱二 · 473.4 KiB 零导入 WasmGC 沙箱与 MCP / Edge AI Agent 护栏**：
   编译为 **`473.4 KiB`（gzip `177.2 KiB`）零宿主导入** WasmGC 模块（配零依赖 SDK：`npm/index.mjs` `2.4 KiB` + `npm/edge.mjs` `6.5 KiB`），内置预编译策略句柄表，在 Node v26 下对称 1-Env/1-Policy 冷启动 **`35.5 ms`**（较 `cel-go` Wasm 快 **5.2×**）、编译快 **44.2×**、跨 JS↔Wasm JSON 边界部分求值快 **22.1×**。直接驱动零依赖 [`npm/mcp_stdio_guardrail.mjs`](../npm/mcp_stdio_guardrail.mjs)（真实 JSON-RPC 2.0 Stdio MCP 拦截器：`-32001 POLICY_BLOCKED` / `-32002 REQUIRE_HUMAN_APPROVAL` + 残差策略 / `cost_used` 审计）与零冷启动 Cloudflare Worker 边缘网关（[`examples/cf_worker_guardrail/`](../examples/cf_worker_guardrail/README.md)）。
3. **支柱三 · 线性时间 Thompson NFA 防 ReDoS 与全栈抗 DoS 纵深**：
   自研 Thompson NFA 引擎在 24–30 个 `'a'` 的 `^(a+)+b$` 恶意载荷下保持 **`6.26 µs`–`8.69 µs`** 恒定微秒级线性耗时，较 V8 `RegExp` / `@marcbachmann/cel-js`（`119.2 ms`–`136.1 ms`）快 **14,908×–17,024×**；配合 `v0.2.1` 16 项红队 P0 加固（解析链深度炸弹、KMP 线性子串匹配、1 MiB 折叠/连接上限、DAG 计量、`display`/`to_json` 截断边界），彻底封堵单线程 Edge/浏览器事件循环卡死风险。

---

## 二、《章程 5.1 阶段三》9/9 硬指标验收证据表

| # | 《章程 5.1 阶段三》硬指标 | 达标状态 | 可点击实证与实测数据 |
| :-: | --- | :-: | --- |
| **1** | **公开开源仓库、原创实现与合规协议** | ✅ 已达成 | [`XinOrigin/moon-cel`](https://github.com/XinOrigin/moon-cel) · [`LICENSE`](../LICENSE)（`Apache-2.0`）· [`NOTICE`](../NOTICE) · [`moon.mod`](../moon.mod) 零外部 `[deps]`，纯 MoonBit 原创实现 |
| **2** | **`mooncakes.io` 包配置与发布归档洁净** | ✅ 已达成 | [`mooncakes.io/docs/XinOrigin/moon_cel`](https://mooncakes.io/docs/XinOrigin/moon_cel)；[`.moonignore`](../.moonignore) 排除 `scripts/`、`docs/`、`npm/`、重复 `README.md` 等非包文件并通过 `moon package --list` 洁净断言 |
| **3** | **语义化版本与完整变更日志** | ✅ 已达成 | [`CHANGELOG.md`](../CHANGELOG.md) 完整记录 `v0.1.0` → `v0.2.0`（`cel-spec` 99.8% 冲刺）→ `v0.2.1`（16 项红队 P0 加固、MCP Stdio 护栏、外部基准） |
| **4** | **严格静态检查、格式规范与 `.mbti` 公共接口** | ✅ 已达成 | `moon check --warn-list '@a' --target all` **0 错误 0 告警**；`moon fmt --check` 与 `moon info` 校验全部 11 个包 `pkg.generated.mbti` 零漂移；CI 与脚本同时支持 `--warn-list '@a'`（及 `--deny-warn` 回退） |
| **5** | **全目标自动化测试与可执行文档测试** | ✅ 已达成 | **153 项 MoonBit 单测**（含 [`README.mbt.md`](../README.mbt.md) 4 项 `` ```moonbit check `` 文档测试），四端全量 **612 次运行（`--warn-list '@a'`，0 告警）** 并在 `v0.2.1` 3-OS CI 全绿（[PR #2 Run `#47992955558`](https://github.com/XinOrigin/moon-cel/actions/runs/47992955558)） |
| **6** | **多平台自动化 CI 全绿** | ✅ 已达成 | [`.github/workflows/ci.yml`](../.github/workflows/ci.yml) 在 **`ubuntu-latest`、`macos-latest`、`windows-latest`** 三系统全绿（`v0.2.1` [PR #2 Run `#47992955558`](https://github.com/XinOrigin/moon-cel/actions/runs/47992955558)，已加固 Windows Python/UTF-8/路径规范化与 `--warn-list '@a'`） |
| **7** | **端到端可运行示例、MCP 护栏与差分预言机** | ✅ 已达成 | [`cmd/main`](../cmd/main/main.mbt)、[`examples/agent_guardrail`](../examples/agent_guardrail/main.mbt)、[`npm/mcp_stdio_guardrail.mjs`](../npm/mcp_stdio_guardrail.mjs)（`npm/test_mcp_stdio.mjs` E2E 通过）、[`scripts/verify_oracle.py`](../scripts/verify_oracle.py)（`native == js` + **80/80** 差分向量 & **4/4** 残差等价）、[`scripts/conformance/run_conformance.py`](../scripts/conformance/run_conformance.py)（**1,771/1,775**） |
| **8** | **量化性能基准（含外部实测）与在线演示** | ✅ 已达成 | [`moon_cel_bench_test.mbt`](../moon_cel_bench_test.mbt) 原生基准 + [`scripts/bench_external.py`](../scripts/bench_external.py) 同机对拍 `cel-go v0.33.4` 与 `cel-js v8.0.0`（[`docs/BENCHMARKS.md`](BENCHMARKS.md) & [`docs/assets/bench_external.svg`](assets/bench_external.svg)）；在线 WasmGC 演示 [`https://xinorigin.github.io/moon-cel/`](https://xinorigin.github.io/moon-cel/) |
| **9** | **完整工程文档与 AI 使用透明披露** | ✅ 已达成 | 齐备 [`README.mbt.md`](../README.mbt.md)、[`ARCHITECTURE.md`](ARCHITECTURE.md)、[`CONFORMANCE_REPORT.md`](CONFORMANCE_REPORT.md)、[`BENCHMARKS.md`](BENCHMARKS.md)、[`NOTICE`](../NOTICE) 与详述 **12+16 项 Harness 拦错实录** 的 [`AI_USAGE.md`](../AI_USAGE.md) |

---

## 三、评委 4×25 分制评审维度对齐表

| 评审维度（满分 100） | 分值 | 核心得分要点与实证锚点 |
| --- | :-: | --- |
| **1. 工程规范与跨端质量** | **25** | 11 包无环 DAG、0 外部 `[deps]`、`--warn-list '@a'` 零告警、**153 项 MoonBit 单测**（含 4 项 `README.mbt.md` 文档测试）、`.mbti` 零漂移、`v0.2.1` 3-OS CI 全绿（[PR #2 Run `#47992955558`](https://github.com/XinOrigin/moon-cel/actions/runs/47992955558)）、干净的 `.moonignore` 与 `NOTICE` 合规披露。 |
| **2. 规范完整度与技术创新** | **25** | 官方 `cel-spec v0.26.0` 核心+标准扩展 **1,771/1,775 (99.8%，21/22 套件 100%)**；创新性提出局部作用域免疫的 $O(N)$ 记忆化部分求值（100% 可重解析宏残差）+ 零导入 WasmGC 句柄缓存 + MCP Stdio `-32002` 审批流。 |
| **3. 实测性能与可验证实证** | **25** | `scripts/bench_external.py` 原子同机对拍 `cel-go v0.33.4`（Wasm 体积小 **54.6×**、对称冷启动快 **5.2×**、编译快 **44.2×**、Wasm FFI 部分求值快 **22.1×**）与 `cel-js v8.0.0`（ReDoS 快 **17,024×**）；三后端 `BIT_EXACT` 校验；`run_conformance.py` 一键复现。 |
| **4. 生态价值与透明诚实度** | **25** | 诚实披露竞品边界（对比 `aloyscc/moon_cel`、`jaredzhou/mooncedar`、`cel-go`、`cel-js`）、明确标注 `network_ext` 为 **`0/69` (Out of Scope)**、8 个 `.proto` 描述符文件（808 用例）、`119` 跳过用例拆分（`106` proto2/proto3 + `13` 非 proto `container` 命名空间）及 `5` 项类型显示归一化；完整记录 `12` 项黑盒缺陷与 `16` 项红队 P0 漏洞清零过程（[`AI_USAGE.md`](../AI_USAGE.md)）。 |

---

## 四、评委 3 分钟零安装实操演示剧本（Playground → MCP Guardrail → 3-Backend Arena）

无需安装 MoonBit 或任何本地依赖，直接在支持 WasmGC 的现代浏览器中打开：
👉 **[`https://xinorigin.github.io/moon-cel/`](https://xinorigin.github.io/moon-cel/)**（[`docs/index.html`](index.html)，纯前端安全 DOM API，0 `innerHTML`，零服务器上传）

### 第 1 分钟：Tab 1 `CEL Playground & ReDoS Duel`（部分求值 + ReDoS 现场对决）
1. **默认部分求值体验**：页面打开即在 **WasmGC（`0` imports）** 后端自动执行预设 **`cel.bind + Optional (.?) + Partial Eval`**，将 `device.trusted, user.mfa_verified` 标为未知路径，右侧即时输出 Static Type `bool`、Cost Budget 与简化后的残差策略 `device.trusted && user.mfa_verified`。也可切换顶部 **`v0.2.0 Extensions (format, sets, lists, macros2, IANA TZ)`** 或 **`Unicode Emoji & CJK`** 一键验证。
2. **现场 ReDoS 对决**：点击页面下方红色按钮 **`Run ReDoS Duel`**（在 `^(a+)+b$` 上匹配 24 个 `'a'` + `'!'`）。
3. **可观察现象**：**`moon-cel Thompson NFA`** 在 **~0.01 ms（~8 µs 级）** 返回 `false`；紧接着 **`Browser Native JS RegExp`** 因指数级回溯导致页面明显卡顿 **`~119–136 ms`**（页面实时显示两者倍数差约 **`~10,000×–17,000× slower!`**）。

### 第 2 分钟：Tab 2 `AI Agent MCP Guardrail`（预编译句柄 + 残差人机审批流）
1. **触发待审批残差**：切换至 **`AI Agent MCP Guardrail`** 选项卡（默认已加载 Preset **`4. Off-Hours Prod Deploy (Pending Approval)`**，模拟高费用 `deploy_prod` 且 `agent.human_approved` 未知）。
2. **可观察现象**：顶部盾牌横幅显示黄色 **`REQUIRE_HUMAN_APPROVAL`** (`Paused: Waiting on Human Approval Residual`)；4 条预编译策略句柄中，破坏性 Shell 拦截与敏感路径防泄漏即时 `ALLOW`，预算与非工作时间生产发布策略返回 `PENDING`，并精准输出最小残差 **`agent.human_approved`**。
3. **人工批复放行 & 拒绝演示**：点击绿色按钮 **`Grant human_approved = true`**，即时变为绿色 **`APPROVED`**（`Tool Call Allowed`）；再点击顶部 **`2. Prompt-Injected rm -rf`** 或 **`3. Secret .env Exfiltration`**，即时变为红色 **`BLOCKED`**。
4. **本地 MCP Stdio CLI 加分验证**：如评委在本地运行，一条命令即可跑通真实 JSON-RPC 2.0 MCP Stdio 拦截全流程：
   ```bash
   node npm/test_mcp_stdio.mjs
   ```

### 第 3 分钟：Tab 3 `3-Backend Arena`（零导入 WasmGC vs Wasm 1.0 vs MoonBit JS）
1. **切换竞技场**：点击 **`3-Backend Arena`** 选项卡，系统自动在浏览器内对 **`WasmGC (473.4 KiB, 0 imports)`**、**`Wasm 1.0 (632.2 KiB, 0 imports)`** 与 **`MoonBit JS (2,245.6 KiB)`** 同场跑完 5 组标准负载（`0. Full Compile`、`1. AI Agent MCP Guardrail`、`2. K8s Admission + .?`、`3. Partial Evaluation + O(N) Residual`、`4. ReDoS NFA + Extensions`）。
2. **可观察现象**：`WasmGC` 体积仅为 JS 的 **1/4.74**、以微秒级领跑全部 5 项基准，且 **`Parity`** 列全部绿标显示 **`BIT_EXACT`**（三后端输出 32 位校验和 100% 比特级一致）。

---

## 五、核心复现脚本与文件索引

- **一键官方 `cel-spec` 黑盒一致性复现**：[`scripts/conformance/run_conformance.py`](../scripts/conformance/run_conformance.py)（`python3 scripts/conformance/run_conformance.py`）
- **一键外部基线压测（`cel-go v0.33.4` + `cel-js v8.0.0`）**：[`scripts/bench_external.py`](../scripts/bench_external.py)（`python3 scripts/bench_external.py --write-svg`）
- **真实 MCP JSON-RPC 2.0 Stdio 护栏服务端**：[`npm/mcp_stdio_guardrail.mjs`](../npm/mcp_stdio_guardrail.mjs)（E2E 测试：[`npm/test_mcp_stdio.mjs`](../npm/test_mcp_stdio.mjs)）
- **Python 差分预言机（80 向量 + 4 残差等价 + CLI 对拍）**：[`scripts/verify_oracle.py`](../scripts/verify_oracle.py)
- **Cloudflare Worker 边缘零冷启动网关示例**：[`examples/cf_worker_guardrail/worker.mjs`](../examples/cf_worker_guardrail/worker.mjs)
- **项目文档矩阵**：[`README.mbt.md`](../README.mbt.md) · [`docs/BENCHMARKS.md`](BENCHMARKS.md) · [`docs/CONFORMANCE_REPORT.md`](CONFORMANCE_REPORT.md) · [`docs/ARCHITECTURE.md`](ARCHITECTURE.md) · [`AI_USAGE.md`](../AI_USAGE.md) · [`NOTICE`](../NOTICE)

---

## 六、飞书申报表可直接复制文案

### 6.1 飞书项目精简简介（严格 ≤ 200 字，当前 190 字）

```text
moon-cel(v0.2.1)是纯MoonBit零依赖Google CEL引擎：支持v1/v2宏、cel.bind、optionals、6大扩展与O(N)部分求值，官方cel-spec核心1771/1775(99.8%)通过；WasmGC仅473.4KiB零导入(较cel-go小54.6x、对称冷启动快5.2x、ReDoS较cel-js快17024x)，153项单测覆盖四端。
```

### 6.2 飞书技术亮点与创新说明（严格 ≤ 500 字，当前 475 字）

```text
moon-cel(v0.2.1)纯MoonBit零依赖Google CEL引擎，四大亮点：
1）高合规引擎：官方cel-spec v0.26.0核心+扩展1771/1775(99.8%，21/22套件100%)，支持cel.bind、optionals、macros2、string.format、sets/lists/math/base64与IANA DST。
2）极致WasmGC：473.4KiB(gz 177.2KiB)零导入，较cel-go Wasm小54.6x、对称冷启动快5.2x(35.5ms)、编译快44.2x、FFI部分求值快22.1x，三端BIT_EXACT。
3）O(N)部分求值与护栏：元素级Unknown、局部作用域隔离与可重解析残差；内置MCP Stdio网关与CF Worker边缘模板。
4）安全纵深：Thompson NFA免疫ReDoS(24'a'仅7.99µs，较cel-js快17024x)；12项cel-spec+16项红队P0清零，153项单测+80向量预言机本地验证，v0.2.0 3-OS CI全绿。
```
