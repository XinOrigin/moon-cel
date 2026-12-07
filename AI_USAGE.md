# AI Usage Disclosure (`moon-cel`)

In accordance with MoonBit 2026 Open-Source Hackathon transparency guidelines, this project was developed with AI-assisted coding and verification workflows under direct human architectural direction.

## How AI Was Used
- **Architecture & Spec Design**: Translating `cel-spec` semantics (lexer escapes, macro expansions, Kleene 3-valued truth tables, cross-type numeric ordering, Kubernetes-style cost estimation, Thompson NFA regex, RFC 3339 Hinnant calendar math, and partial evaluation residual pruning) into modular, zero-dependency MoonBit packages.
- **Test & Verification Authoring**: Writing adversarial hardening tests (64-bit overflow boundaries, optimizer error-preservation checks, ReDoS patterns, parser/runtime depth & cost bombs, Base64/UTF-8/RFC 3339 negative tests) and an independent 49-vector Python differential oracle.
- **Browser Demo & Tooling**: Generating the safe-DOM (`textContent` / `createElement`, zero `innerHTML`) 3-backend WasmGC/Wasm/JS interactive playground and CI workflows.

## Human Oversight & Independent Verification
All code, specifications, and claims were verified through deterministic automated gates rather than trusted on faith:
1. `moon fmt --check`, `moon info` (`.mbti` interface freshness), and `moon check --deny-warn --target all`.
2. `moon test --deny-warn --target all` passing across `wasm`, `wasm-gc`, `js`, and `native`.
3. `scripts/verify_oracle.py` validating byte-identical `native == js` CLI/example parity and 49 differential vectors against Python standard-library reference implementations.
4. `scripts/build_web_demo.py` validating zero-import WasmGC/Wasm 1.0 instantiation and `BIT_EXACT` 3-backend parity across 5 workloads in Node.js.
5. `moon package --list` confirming clean publish archive hygiene with zero external `[deps]`.
