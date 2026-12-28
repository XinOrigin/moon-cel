# `moon-cel` Architecture

> **`v0.2.7` architecture (`All-32-File cel-spec incl. Proto2, Proto3, block_ext & type_deductions` + `Full RE2 Unicode regex` + `IANA TZDB 2026f`).** The benchmark timing section at the bottom records pre-TZDB (`v0.2.1` / `473.4 KiB`) M4 measurements. The current release includes schema-driven Proto2 and Proto3 messages, `cel.block` / `cel.index` lazy memoized slots, polymorphic Hindley-Milner `type_deductions` checking (`RichType`), authenticated Cloudflare Worker gateway trust boundaries, and `0`-import WasmGC (`1,216.7 KiB` / `1,245,881 B`) ([compatibility ledger](COMPATIBILITY.md#regular-expression-dialect-cel-02)).

## Package Dependency DAG

All **11 MoonBit packages** form a strict acyclic dependency graph depending exclusively on `moonbitlang/core` — zero external `[deps]`, zero C/JS FFI in core, and a clean single-import root facade (`pkg.generated.mbti`) with zero demo glue:

```mermaid
flowchart TD
  CMD["cmd/main (CLI Showcase)"] --> ROOT["moon_cel (Single-Import Root Facade)"]
  EX["examples/agent_guardrail (Agent Policy Demo)"] --> ROOT
  WASM_SDK["npm/index.mjs + edge.mjs + mcp_stdio_guardrail.mjs + cf_worker_guardrail"] -. "0-import WasmGC (1,216.7 KiB)" .-> ROOT

  ROOT --> CHECKER["checker (TypeEnv / MessageSchema / ObjectSchema / WKT / CostEstimate)"]
  ROOT --> OPT["optimize (Sound Folding, 1 MiB Cap, Kleene Dead-Branch Pruning)"]
  ROOT --> PARSER["parser (Depth/Chain-Guarded, v1+v2 Macros, cel.bind, Optionals)"]
  ROOT --> RUNTIME["runtime (Kleene 3-Valued, EvalLimits, KMP, format.mbt, O(N) Partial Eval)"]

  CHECKER --> PARSER
  CHECKER --> REGEX["regex (Linear Thompson NFA, Full RE2 + Unicode 17.0.0)"]
  CHECKER --> AST["ast (Expr, CelType, CEP-348 Pretty-Printer)"]

  OPT --> AST
  PARSER --> LEXER["lexer (UTF-8 Spans, Int64::MIN, CEP-348 Backticks, Scalar Escapes)"]
  PARSER --> AST
  LEXER --> AST

  RUNTIME --> AST
  RUNTIME --> REGEX
  RUNTIME --> CHRONO["chrono (RFC 3339, Hinnant Calendar, 598 IANA TZDB 2026f Zones)"]

  AST --> CORE["moonbitlang/core (Zero External Dependencies)"]
  CHRONO --> CORE
  REGEX --> CORE
```

## Compilation & Evaluation Pipeline

1. **Lex (`lexer/`)**: Exact byte offsets and `line:col` spans; `IntMinMagnitude` for `-9223372036854775808`; CEP-348 backtick-escaped field identifiers (`` .`/api/v1` ``); strict `\u`/`\U` Unicode scalar validation (`LEX_INVALID_ESCAPE` on surrogates & `> 0x10FFFF`); CEL reserved-word rejection.
2. **Parse & Macro Expansion (`parser/`)**: Depth- and chain-guarded (`enter_chain`) recursive-descent parser handles unary/binary/postfix chains (including `Int64::MIN.field` / `[0]` / `.f()`) and expands all v1 macros (`has`, `all`, `exists`, `exists_one`, `map`, `filter`), **`macros2`** two-variable comprehensions (`all`/`exists`/`existsOne`/`transformList`/`transformMap`), **`cel.bind`**, and complete **`optionals`** syntax (`.?`, `[?]`, `[?e]`, `{?k: v}`, `T{?f: v}`). `ast/ast.mbt` decompiles every v1/v2 comprehension (including constant-folded predicates/filters and parenthesized negative/unary receivers) back into **100% re-parseable CEL source (`Expr::pretty()`)**.
3. **Static Check & Cost Budgeting (`checker/`)**: Validates `TypeEnv`, `MessageSchema` (`Proto2`/`Proto3` syntax, defaults, presence, `oneof`s, `EnumSchema`, `ExtensionSchema`), JSON/`ObjectSchema` / `OptStruct`, all `google.protobuf.*` well-known wrapper/value/timestamp/duration/`Any`/`FieldMask` types, nullable vs primitive `== null` comparisons, `sort()` orderability, `math.greatest`/`least` numeric lists, longest-prefix qualified identifiers, namespace variable shadowing (`allow_undeclared_vars` JSON payload keys vs extension calls), compile-time regex check, and computes static `min_cost` / `max_cost` / `max_comprehension_depth` (covering `lists.range`, `sets.*`, `distinct`, `sort`, `sortBy`, `flatten`, and `Comprehension2`).
4. **Sound Optimization (`optimize/`)**: Constant-folds pure literal subtrees (capped at `1 MiB` for string concatenation) while preserving division-by-zero and integer overflow; guards Kleene dead-branch elimination with `is_definitely_bool` so non-bool type errors are never swallowed.
5. **Metered Kleene Execution & Extensions (`runtime/`, `chrono/`, `regex/`)**:
   - Non-absorbable `CostLimitExceeded` / `DepthLimitExceeded` limits + cost metering across concatenation, recursive container `==`, `sets_ext`, `lists_ext`, `transformMap` (`__map_insert__`), `list.join` (1 MiB cap), `string.split`/`replace` (linear-time KMP `find_subchars_kmp`), `string.format` ($O(1)$ incremental 1 MiB cap + exact `>= 2^63` fixed doubles + subnormal `%e`), Base64, quoting, and `cel.bind` DAG bombs.
   - Depth/node-bounded `Value::display()` and `Value::to_json()`, compiled Thompson NFA regex cache per `EvalState` (full RE2 with Unicode 17.0.0 `SimpleFold`, 38 Categories & 174 Scripts `\p{...}`/`\P{...}`, `\Q...\E`, octals `\0`..`\777`, all 14 POSIX classes, `(?P<name>...)`, `(?U)`, and quantifier overflow `LimitExceeded`), and `598` pure-MoonBit IANA TZDB 2026f canonical & backward-link zones (`chrono/tz.mbt` + `chrono/tzdb_generated.mbt`) supporting historical and modern DST transitions without host OS timezone queries.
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
| **Pure-MoonBit `MessageSchema` (`Proto2`/`Proto3`) + `Any` wire codec + JSON/`ObjectSchema` instead of bundling Go Protobuf reflection** | `cel-go` bundles `google.golang.org/protobuf` + `cel.dev/expr` descriptors (`25.26 MiB` Wasm, `24` `gojs.*` imports) | **Zero-import WasmGC** with full CEL v0.26.0 message semantics (field defaults, proto2/proto3 presence, `oneof`, enums, extensions, `Any` wire codec) passing `2,698/2,702` (`99.9%`, `0` skipped proto cases) | Callers register explicit `MessageSchema`/`EnumSchema`/`ExtensionSchema` descriptors instead of shipping raw `.pb` FileDescriptorSets; optional K8s `network_ext` (`0/69`) remains on the roadmap |
| **Pure-MoonBit Thompson NFA (`regex/`)** | JS `RegExp` backtracking (`@marcbachmann/cel-js`) | Guaranteed $O(n \cdot m)$ linear-time ReDoS immunity (**`7.99 µs`** vs `136.1 ms` at 24 `'a'`s = **17,024× faster**) + full RE2 Unicode `SimpleFold`, `\p{...}`, `\Q...\E`, octals, and 14 POSIX classes | `matches()` returns `Bool` without capture offsets; resource caps (`4096` states, `max_states * 8` AST nodes, `128` depth, `1000` repeat) bound pathological patterns |
| **Embedded IANA TZDB 2026f transitions in pure MoonBit (`chrono/tz.mbt` + `chrono/tzdb_generated.mbt`)** | Host OS TZ queries (fail in 0-import Wasm) or modern-only rules | `0` host OS TZ dependencies, `598` zones with historical & modern transitions (`123,927/123,927` `TZif` CI oracle parity), identical across WasmGC, Wasm 1.0, JS, and Native | Snapshot-bound to IANA TZDB 2026f POSIX main data + links (`backzone` non-Joda overrides excluded; future legal changes require snapshot update) |
| **Exact `Int64`/`UInt64`/`Double` ordering** | Lossy `int64 -> float64` coercion before `<`/`<=`/`>`/`>=` | Preserves mathematical truth ($2^{63}-1 < 2^{63}$ is `true`, matching Python and `cel-spec/doc/langdef.md`) | Intentionally diverges on 4 legacy `big_lossy_double` tests in `comparisons` (520/524) |
| **Non-absorbable `EvalLimits` + static `CostEstimate` + KMP** | Parse-only limits (`cel-js`) or un-metered built-ins | Stops ReDoS, parser chain bombs, 1 MiB+ string/list bombs, `cel.bind` DAG bombs, and $O(N^2)$ `replace`/`split` | Adds light per-node cost counter increment on evaluation paths |

## Measured Performance (`v0.2.0` / `v0.2.1` Pre-TZDB Historical Baseline)

Full live-measured external benchmarks against Google `cel.dev/cel-go v0.33.4` and `@marcbachmann/cel-js v8.0.0` are documented in [docs/BENCHMARKS.md](BENCHMARKS.md) and reproduced via `python3 scripts/bench_external.py --write-svg`.

### Summary: Node.js v26 WasmGC vs `cel-go` Go Wasm (`-ldflags="-s -w"`)

| Metric | `moon-cel` WasmGC | `cel-go` Go Wasm | Ratio |
| :--- | ---: | ---: | :--- |
| **Raw / Gzip Binary Size** | **`473.4 KiB`** / **`177.2 KiB`** | `25.26 MiB` / `4.81 MiB` | **54.6× / 27.8× smaller** |
| **Host Imports / JS Glue** | **`0` imports / `0 B`** *(optional SDK: `npm/index.mjs` `2.4 KiB` + `npm/edge.mjs` `8.9 KiB`)* | `24` (`gojs.*`) / `16.6 KiB` `wasm_exec.js` | **Zero-import sandbox** |
| **Symmetric Cold Start (5 fresh procs, 1 env + 1 policy)** | **`35.5 ms`** *(min `34.1 ms`)* | `184.1 ms` *(min `149.2 ms`)* | **5.2× faster** |
| **W0: Full Compile Pipeline** | **`53.5 µs`** | `2,363.8 µs` *(2.36 ms)* | **44.2× faster** |
| **W1: AI Agent MCP Guardrail** | **`11.6 µs`** *(FFI: `30.9 µs`)* | `31.4 µs` *(FFI: `97.9 µs`)* | **2.70×** *(FFI: **3.17×**)* |
| **W2: K8s Admission + `.?`** | **`13.1 µs`** *(FFI: `31.8 µs`)* | `42.4 µs` *(FFI: `123.3 µs`)* | **3.24×** *(FFI: **3.88×**)* |
| **W3: Partial Eval + Residual** | **`7.29 µs`** *(FFI: `16.7 µs`)* | `450.6 µs` *(FFI: `368.2 µs`)* | **61.8×** *(FFI: **22.1×**)* |
| **W4: ReDoS NFA + Extensions** | **`9.97 µs`** *(ReDoS FFI: `10.8 µs`)* | `16.2 µs` *(ReDoS FFI: `22.5 µs`)* | **1.62×** *(FFI: **2.08×**)* |

### Summary: Native Release (`moon bench --release --target native`, Apple M4)

| Benchmark | Idle P-Core (`moon bench`) | Atomic Concurrent vs `cel-go` Native |
| :--- | ---: | :--- |
| Full compile (`lex + parse + check + cost + fold`) | `11.22 µs` | **`33.4 µs`** vs `251.8 µs` (**7.5× faster**; ~22× on idle P-core) |
| Partial eval + $O(N)$ memoized residual pruning | **`5.17 µs`** | **`5.74 µs`** vs `50.2 µs` (**8.7× faster**) |
| AI Agent MCP guardrail (`eval_json` incl. JSON parse) | `17.02 µs` | **`9.64 µs`** vs `11.6 µs` (**1.2× faster**) |
| AI Agent MCP guardrail (pre-parsed `Activation`) | `11.14 µs` | `8.82 µs` vs `2.29 µs` (`3.9× Go`) |
| K8s admission comprehension + `.?` optional (N=3) | `15.90 µs` | `16.9 µs` vs `5.36 µs` (`3.1× Go`) |
| Comprehension scale (`N=200` + cached NFA regex) | `538.57 µs` | `715.9 µs` vs `412.9 µs` (`1.7× Go`) |
| Thompson NFA ReDoS (`^(a+)+b$`, `30 'a's + '!'`) | `8.82 µs` | `6.26 µs` vs `1.44 µs` (both linear $O(n \cdot m)$) |
| Kleene 3-valued comprehension error absorption | `3.05 µs` | `2.76 µs` vs `0.70 µs` (`3.9× Go`) |
