# AI Usage Disclosure (`moon-cel`)

In accordance with MoonBit 2026 Open-Source Hackathon transparency guidelines, this project was developed with AI-assisted coding and verification workflows under direct human architectural direction.

## How AI Was Used
- **Architecture & Spec Design**: Translating `cel-spec` semantics (lexer escapes, macro expansions, Kleene 3-valued truth tables, cross-type numeric ordering, Kubernetes-style cost estimation, Thompson NFA regex, RFC 3339 Hinnant calendar math, and partial evaluation residual pruning) into modular, zero-dependency MoonBit packages.
- **Test & Verification Authoring**: Writing adversarial hardening tests (64-bit overflow boundaries, optimizer error-preservation checks, ReDoS patterns, parser/runtime depth & cost bombs, `cel.bind` DAG-amplification bombs, Base64/UTF-8/RFC 3339 negative tests), an independent **80-vector Python differential oracle** (including macro residual re-evaluation equivalence), and an automated black-box conformance harness against the official **`google/cel-spec` v0.26.0** test corpus (**1,771 / 1,775 = 99.8%** across all 22 core & standard extension suites).
- **Browser Demo & Tooling**: Generating the safe-DOM (`textContent` / `createElement`, zero `innerHTML`) 3-backend WasmGC/Wasm/JS interactive playground, zero-dependency `npm/` WasmGC SDK, and 3-OS CI workflows.

## Human Oversight & Independent Verification
All code, specifications, and claims were verified through deterministic automated gates rather than trusted on faith:
1. `moon fmt --check`, `moon info` (`.mbti` interface freshness), and `moon check --deny-warn --target all`.
2. `moon test --deny-warn --target all` passing **111 / 111** tests across `wasm`, `wasm-gc`, `js`, and `native` (444 runs).
3. Official `google/cel-spec` v0.26.0 black-box conformance audit (**1,771 / 1,775 = 99.8%**, 21/22 suites at 100.0% — see [docs/CONFORMANCE_REPORT.md](docs/CONFORMANCE_REPORT.md)).
4. `scripts/verify_oracle.py` validating byte-identical `native == js` CLI/example parity and **80 / 80** differential vectors against Python reference implementations.
5. `scripts/build_web_demo.py` & `node npm/test.mjs` validating zero-import WasmGC/Wasm 1.0 instantiation and `BIT_EXACT` 3-backend parity across 5 workloads in Node.js.
6. `moon package --list` and a fresh external single-import workspace consumer confirming clean publish archive hygiene with zero external `[deps]`.
