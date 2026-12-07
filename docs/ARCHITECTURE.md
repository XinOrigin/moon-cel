# `moon-cel` Architecture

## Package Dependency DAG

All **11 MoonBit packages** form a strict acyclic dependency graph depending exclusively on `moonbitlang/core` — zero external `[deps]`, zero C/JS FFI in core, and a clean single-import root facade (`pkg.generated.mbti`) with zero demo glue:

```mermaid
flowchart TD
  CMD["cmd/main (CLI Showcase)"] --> ROOT["moon_cel (Single-Import Root Facade)"]
  EX["examples/agent_guardrail (Agent Policy Demo)"] --> ROOT
  WASM_SDK["npm/index.mjs + mcp_stdio_guardrail.mjs + cf_worker_guardrail"] -. "0-import WasmGC (431.9 KiB)" .-> ROOT

  ROOT --> CHECKER["checker (TypeEnv / ObjectSchema / 14 WKT / Static CostEstimate)"]
  ROOT --> OPT["optimize (Sound Folding, 1 MiB Cap, Kleene Dead-Branch Pruning)"]
  ROOT --> PARSER["parser (Depth/Chain-Guarded, v1+v2 Macros, cel.bind, Optionals)"]
  ROOT --> RUNTIME["runtime (Kleene 3-Valued, EvalLimits, KMP, format.mbt, O(N) Partial Eval)"]

  CHECKER --> PARSER
  CHECKER --> REGEX["regex (Linear-Time Thompson NFA, RE2 (?i) & POSIX Classes)"]
  CHECKER --> AST["ast (Expr, CelType, CEP-348 Pretty-Printer)"]

  OPT --> AST
  PARSER --> LEXER["lexer (UTF-8 Spans, Int64::MIN, CEP-348 Backticks, Scalar Escapes)"]
  PARSER --> AST
  LEXER --> AST

  RUNTIME --> AST
  RUNTIME --> REGEX
  RUNTIME --> CHRONO["chrono (RFC 3339, Hinnant Calendar, ~100+ IANA POSIX DST Zones)"]

  AST --> CORE["moonbitlang/core (Zero External Dependencies)"]
  CHRONO --> CORE
  REGEX --> CORE
```

## Compilation & Evaluation Pipeline

1. **Lex (`lexer/`)**: Exact byte offsets and `line:col` spans; `IntMinMagnitude` for `-9223372036854775808`; CEP-348 backtick-escaped field identifiers (`` .`/api/v1` ``); strict `\u`/`\U` Unicode scalar validation (`LEX_INVALID_ESCAPE` on surrogates & `> 0x10FFFF`); CEL reserved-word rejection.
2. **Parse & Macro Expansion (`parser/`)**: Depth- and chain-guarded (`enter_chain`) recursive-descent parser handles unary/binary/postfix chains (including `Int64::MIN.field` / `[0]` / `.f()`) and expands all v1 macros (`has`, `all`, `exists`, `exists_one`, `map`, `filter`), **`macros2`** two-variable comprehensions (`all`/`exists`/`existsOne`/`transformList`/`transformMap`), **`cel.bind`**, and complete **`optionals`** syntax (`.?`, `[?]`, `[?e]`, `{?k: v}`, `T{?f: v}`). `ast/ast.mbt` decompiles every v1/v2 comprehension (including constant-folded predicates/filters and parenthesized negative/unary receivers) back into **100% re-parseable CEL source (`Expr::pretty()`)**.
3. **Static Check & Cost Budgeting (`checker/`)**: Validates `TypeEnv`, `ObjectSchema` / `OptStruct`, all 14 `google.protobuf.*` well-known wrapper/value/timestamp/duration types, nullable vs primitive `== null` comparisons, `sort()` orderability, `math.greatest`/`least` numeric lists, longest-prefix qualified identifiers, namespace variable shadowing (`allow_undeclared_vars` JSON payload keys vs extension calls), compile-time regex check, and computes static `min_cost` / `max_cost` / `max_comprehension_depth` (covering `lists.range`, `sets.*`, `distinct`, `sort`, `sortBy`, `flatten`, and `Comprehension2`).
4. **Sound Optimization (`optimize/`)**: Constant-folds pure literal subtrees (capped at `1 MiB` for string concatenation) while preserving division-by-zero and integer overflow; guards Kleene dead-branch elimination with `is_definitely_bool` so non-bool type errors are never swallowed.
5. **Metered Kleene Execution & Extensions (`runtime/`, `chrono/`, `regex/`)**:
   - Non-absorbable `CostLimitExceeded` / `DepthLimitExceeded` limits + cost metering across concatenation, recursive container `==`, `sets_ext`, `lists_ext`, `transformMap` (`__map_insert__`), `list.join` (1 MiB cap), `string.split`/`replace` (linear-time KMP `find_subchars_kmp`), `string.format` ($O(1)$ incremental 1 MiB cap + exact `>= 2^63` fixed doubles + subnormal `%e`), Base64, quoting, and `cel.bind` DAG bombs.
   - Depth/node-bounded `Value::display()` and `Value::to_json()`, compiled Thompson NFA regex cache per `EvalState` (with POSIX `[[:...:]]` classes and quantifier overflow `LimitExceeded`), and ~100+ pure-MoonBit IANA POSIX DST zones (incl. 2024–2026 updates for `Asia/Almaty`, `Africa/Cairo`, `Asia/Jerusalem`).
6. **Zero-Import WasmGC / Wasm 1.0 String & Handle FFI (`scripts/build_web_demo.py` & `npm/`)**:
   - Compiles dynamic CEL expressions into an in-Wasm `Array[Program]` handle table via a bounds-checked 2 MiB byte staging buffer with **`0` host imports**, powering [docs/index.html](index.html), the zero-dependency `npm/` SDK, `npm/mcp_stdio_guardrail.mjs`, and `examples/cf_worker_guardrail/`.

## $O(N)$ Partial Evaluation & Residual Pruning Flow

```mermaid
flowchart LR
  EXPR["Compiled CEL AST"] --> EVAL["eval_partial (UnknownSet + EvalLimits)"]
  CTX["Partial JSON / Activation + Unknown Paths"] --> EVAL
  EVAL -->|"Scope Check"| SCOPE["Local Loop & cel.bind Vars Immune to Unknown Hijack"]
  SCOPE -->|"Kleene & Container Short-Circuit"| KLEENE["Absorb Concrete False/True ([0, u].all(x, x > 0) -> false)"]
  KLEENE -->|"Memoize node_vals"| PRUNE["O(N) prune_from_memo"]
  PRUNE -->|"4096-Node Literal Cap + cel.bind Retention"| PRETTY["Expr::pretty() -> 100% Re-Parseable Residual CEL"]
```

- **Unknown Propagation & Local Scope Isolation**: `Activation::with_unknown` paths trigger `Value::Unknown` only for free identifiers/paths—comprehension iterators and `cel.bind` locals shadow external unknown paths so `[{'y': 10}].all(x, x.y == 10)` still resolves to `true` even if `x.y` is marked unknown.
- **Element-Level Container Unknowns & Kleene Short-Circuiting**: Lists and maps holding an `Unknown` element retain concrete sibling elements (`[10, u][0] == 10`, `{'a': 42, 'b': u}.a == 42`), allowing comprehensions, `in`, `&&`/`||`, and ternary branches to resolve early or merge nested unknown sets cleanly while still metering exponential DAGs (`u ? dag : dag`).
- **Single-Pass Memoized Residual Pruning**: `prune_from_memo` replaces resolved subtrees with literals (capped at `4096` AST nodes so `u ? lists.range(5000) : []` stays compact), retains `cel.bind(...)` wrappers whenever non-literal concrete bindings remain referenced, and formats valid re-compilable CEL via `Expr::pretty()`.

## MoonBit-Native Architectural Trade-Offs

| Design Decision | Alternative (`cel-go` / `cel-js`) | Benefit Achieved in `moon-cel` | Honest Trade-Off Disclosed |
| :--- | :--- | :--- | :--- |
| **JSON / `ObjectSchema` + 14 WKT instead of `.proto` descriptor reflection** | `cel-go` bundles `google.golang.org/protobuf` + `cel.dev/expr` descriptors (`25.25 MiB` Wasm, `24` `gojs.*` imports) | **`431.9 KiB` WasmGC (`164.2 KiB` gz)** with **`0` host imports** (**59.9× smaller raw**), **`69.8 ms`** cold start (**9.1× faster**), **`37.0 µs`** Wasm compile (**128× faster**) | Binary `.proto` wire-reflection (`TestAllTypes` `119` skipped + `808` excluded cases) is out of scope |
| **Pure-MoonBit Thompson NFA (`regex/`)** | JS `RegExp` backtracking (`@marcbachmann/cel-js`) | Guaranteed $O(n \cdot m)$ linear-time ReDoS immunity (**`17.2 µs`** vs `162.7 ms` at 24 `'a'`s = **9,442× faster**) + full RE2 `(?i)` & POSIX classes | Slightly slower than Go's native C-speed `regexp` on benign `N=200` steady-state loops (`827 µs` vs `507 µs`) |
| **Modern POSIX DST rules in pure MoonBit (`chrono/tz.mbt`)** | Bundling full historical pre-2007 IANA TZDB binary tables | `0` host OS TZ dependencies and identical `BIT_EXACT` results across browser WasmGC, Wasm 1.0, JS, and Native | Pre-2007 historical regional TZDB law transitions are not embedded |
| **Exact `Int64`/`UInt64`/`Double` ordering** | Lossy `int64 -> float64` coercion before `<`/`<=`/`>`/`>=` | Preserves mathematical truth ($2^{63}-1 < 2^{63}$ is `true`, matching Python and `cel-spec/doc/langdef.md`) | Intentionally diverges on 4 legacy `big_lossy_double` tests in `comparisons` (476/480) |
| **Non-absorbable `EvalLimits` + static `CostEstimate` + KMP** | Parse-only limits (`cel-js`) or un-metered built-ins | Stops ReDoS, parser chain bombs, 1 MiB+ string/list bombs, `cel.bind` DAG bombs, and $O(N^2)$ `replace`/`split` | Adds light per-node cost counter increment on evaluation paths |

## Measured Performance (`v0.2.0` / `v0.2.1`)

Full live-measured external benchmarks against Google `cel.dev/cel-go v0.33.4` and `@marcbachmann/cel-js v8.0.0` are documented in [docs/BENCHMARKS.md](BENCHMARKS.md) and reproduced via `python3 scripts/bench_external.py --write-svg`.

### Summary: Node.js v24 WasmGC vs `cel-go` Go Wasm (`-ldflags="-s -w"`)

| Metric | `moon-cel` WasmGC | `cel-go` Go Wasm | Ratio |
| :--- | ---: | ---: | :--- |
| **Raw / Gzip Binary Size** | **`431.9 KiB`** / **`164.2 KiB`** | `25.25 MiB` / `4.80 MiB` | **59.9× / 30.0× smaller** |
| **Host Imports / JS Glue** | **`0` imports / `0 B`** | `24` (`gojs.*`) / `16.6 KiB` `wasm_exec.js` | **Zero-import sandbox** |
| **Cold Start (5 fresh procs)** | **`69.8 ms`** *(min `46.2 ms`)* | `633.7 ms` *(min `540.8 ms`)* | **9.1× faster** |
| **W0: Full Compile Pipeline** | **`37.0 µs`** | `4,734.2 µs` *(4.73 ms)* | **128.1× faster** |
| **W1: AI Agent MCP Guardrail** | **`13.3 µs`** *(FFI: `54.8 µs`)* | `46.8 µs` *(FFI: `215.5 µs`)* | **3.52×** *(FFI: **3.93×**)* |
| **W2: K8s Admission + `.?`** | **`18.5 µs`** *(FFI: `49.1 µs`)* | `53.2 µs` *(FFI: `245.9 µs`)* | **2.88×** *(FFI: **5.01×**)* |
| **W3: Partial Eval + Residual** | **`7.63 µs`** *(FFI: `28.6 µs`)* | `786.1 µs` *(FFI: `979.5 µs`)* | **103.0×** *(FFI: **34.2×**)* |
| **W4: ReDoS NFA + Extensions** | **`15.4 µs`** *(ReDoS FFI: `21.1 µs`)* | `23.4 µs` *(ReDoS FFI: `53.1 µs`)* | **1.52×** *(FFI: **2.52×**)* |

### Summary: Native Release (`moon bench --release --target native`, Apple M4)

| Benchmark | Idle P-Core (`moon bench`) | Atomic Concurrent vs `cel-go` Native |
| :--- | ---: | :--- |
| Full compile (`lex + parse + check + cost + fold`) | `11.22 µs` | **`71.5 µs`** vs `311.4 µs` (**4.4× faster**; ~43× on idle P-core) |
| Partial eval + $O(N)$ memoized residual pruning | **`5.17 µs`** | **`6.46 µs`** vs `67.2 µs` (**10.4× faster**) |
| AI Agent MCP guardrail (`eval_json` incl. JSON parse) | `17.02 µs` | `19.9 µs` vs `15.1 µs` (`1.3× Go`) |
| AI Agent MCP guardrail (pre-parsed `Activation`) | `11.14 µs` | `11.0 µs` vs `2.49 µs` (`4.4× Go`) |
| K8s admission comprehension + `.?` optional (N=3) | `15.90 µs` | `21.7 µs` vs `6.55 µs` (`3.3× Go`) |
| Comprehension scale (`N=200` + cached NFA regex) | `538.57 µs` | `826.6 µs` vs `507.1 µs` (`1.6× Go`) |
| Thompson NFA ReDoS (`^(a+)+b$`, `30 'a's + '!'`) | `8.82 µs` | `9.40 µs` vs `1.62 µs` (both linear $O(n \cdot m)$) |
| Kleene 3-valued comprehension error absorption | `3.05 µs` | `2.98 µs` vs `0.77 µs` (`3.9× Go`) |
