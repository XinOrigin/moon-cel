# `moon-cel` (`XinOrigin/moon_cel` `v0.2.7` draft) — MoonBit 2026 开源大赛申报与评审导览

> **`v0.2.7` 路线 B 发布草稿导览（32 个上游文件全导出 `2,698 / 2,702` = `99.9%`，含完整 CEL v0.26.0 `proto2`/`proto3`/`enums`/`proto2_ext`/`block_ext`/`type_deductions` + 完整 RE2 Unicode + IANA TZDB 2026f，`0` 条 protobuf 跳过）。** RE2 兼容性与对照见 [COMPATIBILITY.md](COMPATIBILITY.md#regular-expression-dialect-cel-02)，历史/现代时区证据见 [TZDB 2026f 技术验证](TZDB-2026f-VERIFICATION.md)；下文标注为“TZDB/RE2 前（`v0.2.1` M4）”的数据为历史同机对拍基线，未重测指标不做跨版本外推。

> **发布状态**。本文对应快照 `243f453` 的 `v0.2.7` 发布草稿。当前 `mooncakes.io` 尚未发布 `0.2.7`，`CEL_CONF` / `CEL_CORE` 最终门禁结果仍待收录。
>
> **仓库地址**：[`https://github.com/XinOrigin/moon-cel`](https://github.com/XinOrigin/moon-cel)（`Apache-2.0` · 纯 MoonBit 实现 · 零外部 `[deps]`）  
> **包注册中心**：[`XinOrigin/moon_cel`（mooncakes.io）](https://mooncakes.io/docs/XinOrigin/moon_cel)  
> **版本演进**：`v0.1.0` 核心引擎 → `v0.2.0` `cel-spec` 一致性与外部基准 → `v0.2.1` 16 项红队缺陷修复与 MCP/Edge 示例 → `v0.2.2` Apache-2.0 §4(d) 全渠道同步与构建门禁加固 → `v0.2.3` 嵌入式 IANA TZDB 2026f（598 时区历史+现代转换规则） → `v0.2.4` 补全 RE2 规范 → `v0.2.5` 全部 32 个 `cel-spec` 文件导出（`container` 命名空间、`//` 注释与保留字字段、WKT 校验、`Unicode-3.0`/`BSD-3-Clause` 完整声明） → `v0.2.6` 完成 `block_ext` (`25/25`)、HM 多态 `type_deductions` (`45/45`)、Worker 鉴权收敛及全量安全/规范边界加固 → `v0.2.7` 路线 B 收口 `MessageSchema`、Proto presence、`oneof`、扩展与 `Any`
> **在线零安装演示与三后端对比**：[`https://xinorigin.github.io/moon-cel/`](https://xinorigin.github.io/moon-cel/)

---

## 一、项目定位与核心差异

### 项目定位
**`moon-cel` 是一个零外部依赖的纯 MoonBit Google CEL（Common Expression Language）表达式与策略引擎**，面向本地、`wasm-gc`、`wasm` 与 `js` 四个目标平台。

引擎实现了 `cel-spec v0.26.0` 词法/语法解析、v1/v2 宏、`cel.bind`、`cel.block`/`cel.index`、`container` 命名空间、**完整消息语义**（`MessageSchema` 支持 `Proto2`/`Proto3` 语法、消息字段自定义与零值默认值、嵌套空消息遍历、proto2 显式 vs proto3 隐式字段存在性、`oneof` 互斥、`EnumSchema`、`proto.hasExt`/`proto.getExt`、纯 MoonBit `google.protobuf.Any` 线格式编解码与全部 WKT）、HM 多态静态类型推导与代价预算、单遍 `O(N)` 记忆化部分求值（可重解析残差策略）、符合 Google RE2 规范的线性时间 Thompson NFA 正则及嵌入式 **IANA TZDB 2026f**（`598` 时区历史与现代转换规则，不依赖宿主系统时区库）；`v0.2.7` 草稿沿用零宿主导入 WasmGC 能力（`1,155.2 KiB` / `1,182,941 B`，`0` imports），适用于 AI Agent MCP 工具调用护栏、Kubernetes 准入校验与边缘策略沙箱。

### 生态定位与跨语言实测对比

下表对比了同赛道 Google CEL 实现在规范覆盖、Wasm 体积、延迟与能力边界上的实测表现（同机 M4 基准采集于 TZDB/RE2 前 `v0.2.1` 基线，详见 [`docs/BENCHMARKS.md`](BENCHMARKS.md)；同生态的 `jaredzhou/mooncedar@0.1.5` 实现的是 AWS Cedar `permit`/`forbid` 策略模型而非 Google CEL，故不列入下表）：

| 对比维度 | `XinOrigin/moon_cel` (`v0.2.7` draft, M4 时延测于 TZDB 前 `v0.2.1`) | `aloyscc/moon_cel` (`0.1.0`) | `cel.dev/cel-go` (`v0.33.4`) | `@marcbachmann/cel-js` (`v8.0.0`) |
| --- | --- | --- | --- | --- |
| 语言 / 模型与依赖 | Google CEL (`cel-spec v0.26.0`)，纯 MoonBit 0 外部依赖 | Google CEL (`v0.25.3` 有界 v0.1 子集)，纯 MoonBit | 官方 Go 参考实现 (+ Protobuf + ANTLR4) | 纯 JS CEL (0 npm 依赖) |
| 官方 `cel-spec` 一致性 | 2,698 / 2,702 (99.9%，30 个已实现套件，29/30 达 100%，`0` 跳过) | 未宣称（有界 v0.1 子集） | 参考基准 ~100%（含 `.proto` 与 `network_ext`） | 部分支持（不支持 RE2 `(?i)`） |
| Wasm 体积与宿主导入 | 含全量 TZDB+RE2 Unicode 后 `1,155.2 KiB`（`1,182,941 B`）0 导入（`v0.2.1` 基线 `473.4 KiB`） | —（未发布 Wasm SDK） | 25.26 MiB（gz 4.81 MiB），24 导入 + 16.6 KiB `wasm_exec.js` | —（纯 JS ~222 KiB） |
| Node v26 子进程冷启动 | 35.5 ms *（TZDB 前 `v0.2.1` M4 基线）* | — | 184.1 ms | —（纯 JS） |
| Wasm 编译 / 部分求值 | 编译 53.5 µs / 部分求值 7.29 µs *（FFI 16.7 µs，TZDB 前基线）* | 不支持部分求值 | 编译 2.36 ms / 部分求值 450.6 µs（FFI 368.2 µs） | 仅解析 7.36 µs（无编译/部分求值） |
| 宏、`optionals` 与扩展 | v1 + `macros2`、`cel.bind`、`optionals` (89/89)、6 套标准扩展、IANA TZDB 2026f（598 时区）+ 完整 RE2 | v1 宏 + 基础字符串（无 `optionals`/时区） | 全量 + K8s `network_ext` | v1、`cel.bind`、可选子集 |
| ReDoS 正则 (`^(a+)+b$`，24 个 `'a'` + `'!'`) | 线性 Thompson NFA + Unicode RE2（TZDB 前 `v0.2.1` WasmGC 7.99 µs，Native 6.26 µs） | 有界子集（无分组/字符类/分支） | 线性 Go RE2（Wasm 19.0 µs，Native 1.44 µs） | JS `RegExp` 指数回溯（136.1 ms） |
| 消息语义与 `.proto` 支持 | 完整 `Proto2`/`Proto3` 消息语义（默认值、存在性、`oneof`、枚举、扩展、`Any` 线格式）+ JSON/`ObjectSchema` + WKT | 不支持 | 完整 `.proto` 描述符反射 | JSON / JS 对象 |

> **实测口径与各实现优势区间**：全部同机基准采集于 Apple M4（`arm64`）、Node.js v26.13.1、Go 1.27.4（`-ldflags="-s -w"`）；冷启动为 5 次独立 Node 子进程中位数（含进程启动、Wasm 实例化、1 环境、1 策略编译、1 次 JSON 解析与求值）。在 Native `arm64` 侧，`cel-go` 在预解析 Go map 稳态求值上领先（2.29 µs vs 8.82 µs），`moon-cel` 在原生编译（33.4 µs vs 251.8 µs）、部分求值（5.74 µs vs 50.2 µs）与端到端 JSON 护栏（9.64 µs vs 11.6 µs）领先；在无 Wasm FFI 与 RE2 `(?i)` 需求的良性原生 JS 对象求值场景，`cel-js` 保持更低调用开销（W1 为 1.83 µs，W2 为 3.96 µs）。

### 核心架构与实现要点
1. **CEL 规范与完整消息语义覆盖**：
   在零外部依赖与零整文件排除下，覆盖 30 个 `cel-spec v0.26.0` 核心、标准扩展、`proto2`/`proto2_ext`/`proto3`/`enums`/`block_ext`/`type_deductions` 套件的 `2,698 / 2,702`（99.9%，29/30 套件 100.0%，`0` 条 protobuf 跳过，使用精确 IEEE-754 浮点比较）。完整实现 `MessageSchema`（`Proto2`/`Proto3` 存在性区分、字段默认值、嵌套默认消息访问、`oneof` 互斥、`set_null` 与重复/映射空值裁剪、`EnumSchema`、`proto.hasExt`/`proto.getExt` 与 `google.protobuf.Any` 纯 MoonBit 线格式编解码）；运行时按 Kleene 三值逻辑吸收非致命操作数错误，同时保证 `EvalLimits` 步数超限错误不被短路吞没，并通过单遍记忆化 `prune_from_memo` 将挂起策略剪枝为可重新编译执行的表面 CEL 残差语法。
2. **零导入 WasmGC 沙箱与 MCP / Edge 护栏**：
   含完整 IANA TZDB 2026f 与 RE2 Unicode 查表后编译为零宿主导入 WasmGC 模块（配零依赖 SDK：`npm/index.mjs` + `npm/edge.mjs`），内置预编译策略句柄表；TZDB 前 `v0.2.1` 基线（`473.4 KiB`）同机 Node v26 子进程冷启动 `35.5 ms`、编译 `53.5 µs`、跨 JS↔Wasm JSON 边界部分求值 `16.7 µs`（同机 `cel-go` Go Wasm 分别为 `184.1 ms`、`2.36 ms` 与 `368.2 µs`）。附带 JSON-RPC 2.0 Stdio MCP 拦截器（[`npm/mcp_stdio_guardrail.mjs`](../npm/mcp_stdio_guardrail.mjs)，返回 `-32001 POLICY_BLOCKED` / `-32002 REQUIRE_HUMAN_APPROVAL` 及残差/`cost_used`）与 Cloudflare Worker 示例（[`examples/cf_worker_guardrail/`](../examples/cf_worker_guardrail/README.md)）。
3. **线性 Thompson NFA 正则与抗 DoS 资源上限**：
   自研 Thompson NFA 引擎在 `^(a+)+b$` 病态正则上保持微秒级线性耗时：24 个 `'a'` + `'!'` 下 WasmGC 为 `7.99 µs`、Native 为 `6.26 µs`（`@marcbachmann/cel-js` 为 `136.1 ms`，V8 浏览器 `RegExp` 为 `119.2 ms`）；增至 28 个 `'a'` + `'!'` 时 WasmGC 仍仅 `8.69 µs`（`cel-js` 退化至 `>2.1 s`）。结合 `v0.2.1` 修复的 16 项红队边界缺陷（解析链深度上限、KMP 线性子串匹配、1 MiB 折叠/连接上限、DAG 计量、`display`/`to_json` 截断上限），避免单线程 Edge 与浏览器事件循环被恶意表达式卡死。

---

## 二、《章程 5.1 阶段三》9 项硬指标验收证据表

以下 9 项按 `v0.2.7` 发布草稿整理当前验收证据；性能微基准与冷启动时延继续按 TZDB/RE2 前（`v0.2.1`）实测口径标注。

| # | 《章程 5.1 阶段三》指标 | 验收实证与可点击入口 |
| :-: | --- | --- |
| 1 | 公开开源仓库、原创与协议 | [`XinOrigin/moon-cel`](https://github.com/XinOrigin/moon-cel) · [`LICENSE`](../LICENSE)（`Apache-2.0`）· [`NOTICE`](../NOTICE) · [`moon.mod`](../moon.mod) 零外部 `[deps]` |
| 2 | `mooncakes.io` 包配置与归档洁净 | [`mooncakes.io/docs/XinOrigin/moon_cel`](https://mooncakes.io/docs/XinOrigin/moon_cel)；[`.moonignore`](../.moonignore) 排除 `scripts/`、`docs/`、`npm/` 等非包文件并通过 [`scripts/verify_package.py`](../scripts/verify_package.py) 校验当前草稿清单/许可证/时区与 Unicode 表一致性 |
| 3 | 语义化版本与变更日志 | [`CHANGELOG.md`](../CHANGELOG.md) 记录 `v0.1.0` → `v0.2.7` 发布草稿的完整变更及审计加固说明 |
| 4 | 静态检查、格式与 `.mbti` 接口 | `moon check --warn-list '@a' --target all` 0 错误 0 告警；`moon fmt --check`、`moon info` 校验 `.mbti` 零漂移、`scripts/generate_tzdb.py --check` 与 `scripts/generate_re2_unicode.py --check` 零偏移 |
| 5 | 全目标测试与可执行文档测试 | 187 项 MoonBit 单测（含 [`README.mbt.md`](../README.mbt.md)、[`moon_cel_message_test.mbt`](../moon_cel_message_test.mbt) 与 [`regex/regex_dialect_test.mbt`](../regex/regex_dialect_test.mbt)），覆盖 `wasm`/`wasm-gc`/`js`/`native` 四端共 748 次运行 |
| 6 | 多平台自动化 CI | [`.github/workflows/ci.yml`](../.github/workflows/ci.yml) 在 `ubuntu-latest` / `macos-latest` / `windows-latest` 全绿（四端单测、Worker 测试、RE2 98 向量与 Python 80 向量覆盖三系统；TZDB `123,927` 向量、`cel-go` `44` 参考向量、npm tarball 冒烟与 Pages 资产校验于 `ubuntu-latest` 与本地门禁执行） |
| 7 | 示例、MCP 护栏与差分预言机 | [`cmd/main`](../cmd/main/main.mbt)、[`examples/agent_guardrail`](../examples/agent_guardrail/main.mbt)、[`npm/mcp_stdio_guardrail.mjs`](../npm/mcp_stdio_guardrail.mjs)（`npm/test_mcp_stdio.mjs` 通过）、[`npm/test_worker.mjs`](../npm/test_worker.mjs)、[`scripts/verify_oracle.py`](../scripts/verify_oracle.py)（`native == js` + 80/80 向量 & 4/4 残差等价）、Go 1.27.4 `regexp` 98/98 RE2 差分（[`scripts/verify_re2_oracle.py`](../scripts/verify_re2_oracle.py)）、13 WasmGC SDK / 6 Pages 向量与 598 时区 `TZif` CI 对拍、及 [`scripts/conformance/run_conformance.py`](../scripts/conformance/run_conformance.py)（2,698/2,702） |
| 8 | 量化性能基准与在线演示 | [`moon_cel_bench_test.mbt`](../moon_cel_bench_test.mbt) + [`scripts/bench_external.py`](../scripts/bench_external.py) 同机对拍 `cel-go v0.33.4` 与 `cel-js v8.0.0`（TZDB 前 `v0.2.1` 基线见 [`docs/BENCHMARKS.md`](BENCHMARKS.md)）；在线演示见文首链接（含 `TZDB 2026f` 历史时区预设） |
| 9 | 工程文档与 AI 使用披露 | 齐备使用手册、架构、一致性、TZDB 2026f 专项报告、基准、`NOTICE`（入口见第五节）与详述 12 项黑盒规范缺陷及 16 项红队 P0 缺陷修复记录的 [`AI_USAGE.md`](../AI_USAGE.md) |

### 历史时区实测案例与口径说明

- 上游数据：[IANA TZDB 2026f](https://www.iana.org/time-zones)（POSIX 主数据集与 `backward` 链接，共 `598` 个时区；遵循标准 POSIX 主规则而非 `backzone` 覆写，未来修法需更新快照）；原始数据包 SHA-256 与 157 行 `moonbitlang/core` 上游声明见 [`NOTICE`](../NOTICE)。
- 可复现对照：`timestamp('2006-03-20T12:00:00Z').getHours('America/New_York')` 在 `v0.2.3` 返回 **`7`**（2007 年同日同 UTC 时刻返回 `8`，正确区分 2006 年 4 月夏令时起算与 2007 年起 3 月起算；`v0.2.2` 旧版误返回 `8`）；详见 [TZDB 2026f 验证报告](TZDB-2026f-VERIFICATION.md)。

---

## 三、评审维度与核验索引（4×25 分制对齐）

| 评审维度 | 权重 | 工程实证与评委核验入口 |
| --- | :-: | --- |
| **1. 工程规范与跨端质量** | 25% | 对应第二节条目 1–6：11 包无环依赖、0 外部 `[deps]`、`--warn-list '@a'` 0 告警、`.mbti` 与生成器 `--check` 零漂移、187 项四端单测与三平台 CI 通过。 |
| **2. 规范完整度与核心机制** | 25% | `cel-spec v0.26.0` 30 个套件 2,698/2,702（99.9%，29/30 套件 100%，含 `proto2`/`proto3`/`enums`/`proto2_ext`/`block_ext`/`type_deductions`，`0` 整文件排除、`0` protobuf 跳过）+ 完整消息语义（默认值、proto2/3 存在性、`oneof`、`Any` 线格式）+ 完整 RE2（Unicode 17.0.0 `SimpleFold`、`98/98` Go `regexp` 差分）+ 598 时区 `IANA TZDB 2026f`；具备单遍 `O(N)` 记忆化部分求值（可重解析残差 AST）、零导入 WasmGC 句柄缓存及 MCP Stdio `-32002` 审批拦截流。 |
| **3. 实测性能与可复现性** | 25% | `scripts/bench_external.py` 在历史基线同机对拍 `cel-go v0.33.4`（`v0.2.1` Wasm `473.4 KiB` vs `25.26 MiB`；含全量 TZDB+RE2 Unicode 后现有 `v0.2.6` 基线为 `1,155.2 KiB` / `1,182,941 B`）与 `cel-js v8.0.0`（24 `'a'` + `'!'` 7.99 µs vs 136.1 ms）；`run_conformance.py`、`verify_re2_oracle.py`、`verify_reference_vectors.py` 与 `verify_tzdb_wasm.py` 可直接复现。 |
| **4. 生态边界与工程披露** | 25% | 明确列出未实现项与语料分母：4 项有意精确比较 `big_lossy_double`、`0` 项类型显示归一化、精确 IEEE-754 浮点比较、待补充套件 `network_ext`（0/69）、全部 32 个文件无整文件排除且 `0` 条 protobuf 用例跳过（`unknowns.textproto` 为上游 0 用例空桩）；[`AI_USAGE.md`](../AI_USAGE.md) 公开历次规范缺陷与红队缺陷修复记录。 |

---

## 四、3 分钟在线验证指南（Playground → MCP Guardrail → 3-Backend Arena）

无需安装 MoonBit 或本地依赖，在支持 WasmGC 的现代浏览器中打开 [`https://xinorigin.github.io/moon-cel/`](https://xinorigin.github.io/moon-cel/)（源码见 [`docs/index.html`](index.html)，全部计算在浏览器本地完成，不上传数据）。

### 第 1 分钟：Tab 1 `CEL Playground & ReDoS Duel`（部分求值与 ReDoS 对比）
1. **默认历史时区与 RE2 预设**：页面加载后在 `WasmGC (0 imports)` 后端自动运行首项预设 `Historical timezones (TZDB 2026f)`（预期结果 `[7, 8, 21, 7, 30]`）。也可点击 `RE2 Unicode Folding & Properties` 验证 `(?i)é`/`Σ`/`\p{L}`，或点击 `cel.bind + Optional (.?) + Partial Eval`（将 `device.trusted, user.mfa_verified` 标为未知路径），右侧面板显示残差 `((true && device.trusted) && user.mfa_verified)`。
2. **ReDoS 对比测试**：点击页面下方的 `Run ReDoS Duel`（在 `^(a+)+b$` 上匹配 24 个 `'a'` + `'!'`）。
3. **观察结果**：`moon-cel Thompson NFA` 会在微秒级返回 `false`；随后 `Browser Native JS RegExp` 因指数回溯通常耗时数十至上百毫秒（视具体浏览器与硬件而定，页面会实时显示两者耗时比）。

### 第 2 分钟：Tab 2 `AI Agent MCP Guardrail`（预编译句柄与残差审批流）
1. **触发待审批残差**：切换至 `AI Agent MCP Guardrail` 选项卡（默认已加载 Preset `4. Off-Hours Prod Deploy (Pending Approval)`，模拟高费用 `deploy_prod` 且 `agent.human_approved` 未知）。
2. **观察结果**：顶部横幅显示黄色 `REQUIRE_HUMAN_APPROVAL`（`Paused: Waiting on Human Approval Residual`）；4 条预编译策略句柄中，破坏性 Shell 拦截与敏感路径检查返回 `ALLOW`，预算策略输出残差 `(true && agent.human_approved)`、非工作时间生产发布策略输出 `(false || agent.human_approved)`（状态均为 `PENDING`）。
3. **审批放行与拦截验证**：点击 `Grant human_approved = true`，状态变为绿色 `APPROVED`（`Tool Call Allowed`）；再切换顶部的 `2. Prompt-Injected rm -rf` 或 `3. Secret .env Exfiltration`，状态变为红色 `BLOCKED`。
4. **本地 MCP Stdio CLI 验证（可选）**：如需在本地验证完整的 JSON-RPC 2.0 Stdio 拦截流程，可执行：
   ```bash
   node npm/test_mcp_stdio.mjs
   ```

### 第 3 分钟：Tab 3 `3-Backend Arena`（WasmGC vs Wasm 1.0 vs MoonBit JS）
1. **运行三后端对比**：点击 `3-Backend Arena` 选项卡，浏览器会在 `WasmGC (1,155.2 KiB / 1,182,941 B, 0 imports)`、`Wasm 1.0 (1,474.6 KiB / 1,509,940 B, 0 imports)` 与 `MoonBit JS (4,461,137 B)` 上依次运行 5 组预设负载（`0. Full Compile`、`1. AI Agent MCP Guardrail`、`2. K8s Admission + .?`、`3. Partial Evaluation + O(N) Residual`、`4. ReDoS NFA + Extensions`）。
2. **观察结果**：页面会对所选后端做 build-pinned SHA-256 完整性核验（防旧版/篡改回落），界面列出三端在 5 项负载下的耗时对比，且 `Parity` 列均显示 `BIT_EXACT`（三后端输出结果的 32 位校验和一致）。

---

## 五、本地复现命令与文件索引

```bash
python3 scripts/conformance/run_conformance.py   # 官方 cel-spec 黑盒一致性 (2,698/2,702)
python3 scripts/verify_re2_oracle.py --check-sdk # 98 组 Go RE2 差分对照
python3 scripts/bench_external.py --write-svg    # 同机外部基线对拍 (cel-go / cel-js)
python3 scripts/verify_oracle.py                 # 80 向量差分预言机 + 4 组残差等价 + CLI 对拍
node npm/test_worker.mjs                         # Cloudflare Worker 护栏路由单测
node npm/test_mcp_stdio.mjs                      # MCP JSON-RPC 2.0 Stdio 护栏 E2E
```

- **核心脚本与示例入口**：[`scripts/conformance/run_conformance.py`](../scripts/conformance/run_conformance.py) · [`scripts/bench_external.py`](../scripts/bench_external.py) · [`scripts/verify_oracle.py`](../scripts/verify_oracle.py) · [`npm/mcp_stdio_guardrail.mjs`](../npm/mcp_stdio_guardrail.mjs) · [`examples/cf_worker_guardrail/worker.mjs`](../examples/cf_worker_guardrail/worker.mjs)
- **项目文档索引**：[`PROJECT_PROPOSAL.md`](../PROJECT_PROPOSAL.md) · [`README.mbt.md`](../README.mbt.md) · [`docs/ARCHITECTURE.md`](ARCHITECTURE.md) · [`docs/CONFORMANCE_REPORT.md`](CONFORMANCE_REPORT.md) · [`docs/BENCHMARKS.md`](BENCHMARKS.md) · [`AI_USAGE.md`](../AI_USAGE.md) · [`NOTICE`](../NOTICE)

---

## 六、飞书申报表可直接复制文案

> **版本口径整理至 `v0.2.7` 发布草稿。** 本节字段严格对应飞书报名表字数限制（若表单第 10 题申报书要求“不要使用 AI 编写”，请仍用您自己的语言独立改写第 10 题附件）。

### 6.1 飞书项目精简简介（严格 ≤ 200 字）

```text
moon-cel是纯MoonBit零依赖CEL v0.26.0引擎，完整实现Proto2/Proto3消息语义(字段默认值、存在性区别、oneof、枚举、扩展与Any线格式)、v1/v2宏、cel.bind、cel.block、HM推导、optionals、O(N)部分求值、完整RE2及TZDB 2026f 598时区，cel-spec 30套件2698/2702(99.9%，29/30达100%，0跳过)；WasmGC零导入。
```

### 6.2 飞书技术亮点与创新说明（严格 ≤ 500 字）

```text
moon-cel为纯MoonBit零依赖Google CEL v0.26.0引擎：
1）完整消息与规范覆盖：实现Proto2/Proto3消息模型(字段默认值、存在性has()区别、oneof、枚举、proto2扩展与Any线格式编解码)；cel-spec 32文件全导出0跳过，30套件2698/2702(99.9%，29/30套件100%)；RE2 Unicode经98项Go差分零差；嵌入TZDB 2026f 598时区历史规则。
2）零导入WasmGC：含全量TZDB与Unicode表编译为零宿主导入WasmGC沙箱(cel-go达25.26MiB/24导入)。
3）部分求值与护栏：O(N)残差剪枝，支持元素级Unknown、作用域隔离与可重解析AST；附CF Worker与MCP网关。
4）抗DoS与验证：Thompson NFA防回溯；187项四端单测(748运行)、80向量差分与44条cel-go向量，三系统CI通过。
```
