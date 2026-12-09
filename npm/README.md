# `@xinorigin/moon-cel`

Zero-dependency Google CEL (Common Expression Language) engine compiled from pure MoonBit to a **zero-import WasmGC** binary.

- **99.8% official `google/cel-spec` v0.26.0 conformance** across 22 core & standard extension suites (**21/22 suites at 100.0%** — [Conformance Report](https://github.com/XinOrigin/moon-cel/blob/main/docs/CONFORMANCE_REPORT.md))
- **0 host imports**, **0 npm dependencies** — runs in Node.js 22+, Deno, Bun, modern browsers, and Cloudflare Workers
- **Pre-compiled program handles** (`compile` / `eval` / `evalPartial` / `free`) with static type checking, AST constant folding, and cost budgeting
- **Partial evaluation** ($O(N)$ memoized residual pruning) for AI Agent MCP guardrails and deferred policy checks
- **ReDoS-proof Thompson NFA** regex, `cel.bind`, full `optionals` (`.?`, `[?]`), `macros2`, `string.format`, `sets`, `lists`, `math`, `base64`, and IANA DST timestamps

## Install

```bash
npm install @xinorigin/moon-cel
```

## Quickstart (Node.js 22+ / Deno / Bun / Browser)

```js
import { createCelEngine } from '@xinorigin/moon-cel';

const cel = await createCelEngine();
const policy = cel.compile(
  "cel.bind(lvl, user.?level.orValue(0), env == 'prod' && lvl >= 3 && user.mfa_verified)",
);

// Partial evaluation emits minimal residual AST for unknown attributes
const pending = policy.evalPartial(
  { env: 'prod', user: { level: 5 } },
  ['user.mfa_verified'],
);
// pending.residual === 'user.mfa_verified'

const allowed = policy.eval({
  env: 'prod',
  user: { level: 5, mfa_verified: true },
});
// allowed.value_json === true

// Release the in-Wasm handle when no longer needed (idempotent)
policy.free();
```

## Cloudflare Workers & Edge Runtimes

`@xinorigin/moon-cel` exposes a pure-Web entrypoint (`./edge.mjs`, zero `node:*` imports — no `nodejs_compat` flag required) automatically selected via `package.json` conditional exports (`workerd`, `worker`, `browser`, `edge-light`) or explicitly via `@xinorigin/moon-cel/edge`.

Import the bundled `.wasm` module directly (Cloudflare Workers resolves `.wasm` imports to a pre-compiled `WebAssembly.Module`):

```js
import { createCelEngine } from '@xinorigin/moon-cel/edge';
import celWasm from '@xinorigin/moon-cel/moon_cel_gc.wasm';

let enginePromise;

export default {
  async fetch(request) {
    enginePromise ??= createCelEngine(celWasm).catch((err) => {
      enginePromise = null;
      throw err;
    });
    const cel = await enginePromise;
    const prog = cel.compile("request.method == 'GET' && user.role == 'admin'");
    try {
      const res = prog.eval({
        request: { method: request.method },
        user: { role: 'admin' },
      });
      return Response.json(res);
    } finally {
      prog.free();
    }
  },
};
```

## API

- `createCelEngine(wasmSource?)` — instantiates from bundled `moon_cel_gc.wasm`, `BufferSource`, `WebAssembly.Module`, `Response`, `URL`, or path string.
- `cel.compile(expr)` — compiles once into a `CompiledProgram` handle (`staticType`, `minCost`, `maxCost`, `foldedNodes`, `optimizedExpr`).
  - `prog.eval(ctx?, maxCost?)` — evaluates against a JSON object or JSON string (`maxCost` clamped to `[1, 2_147_483_647]`).
  - `prog.evalPartial(ctx?, unknowns?, maxCost?)` — evaluates with unknown paths and returns `residual`.
  - `prog.free()` — frees the in-Wasm handle slot for reuse (idempotent, returns `boolean`).
- `cel.evalPlayground(expr, ctx?, unknowns?, maxCost?)` — one-shot compile + static analysis + evaluation.
- `cel.evalGuardrailSuite(ctx?, unknowns?)` — evaluates the built-in 4-policy AI Agent MCP guardrail suite.

## Links

- [GitHub Repository](https://github.com/XinOrigin/moon-cel)
- [Live Interactive WasmGC Playground](https://xinorigin.github.io/moon-cel/)

## License & Upstream Notices

Licensed under `Apache-2.0` (see [`LICENSE`](LICENSE)). The bundled `moon_cel_gc.wasm` links compiled `moonbitlang/core` runtime components and distributes the complete verbatim upstream `NOTICE`—including International Digital Economy Academy (`IDEA`) attribution and third-party BSD/MIT/SunPro notices (`The Go Authors`, `V8`, `fdlibm`, `musl`, `SunPro`, `FreeBSD`)—in [`NOTICE`](NOTICE) per Apache-2.0 §4(d).
- [Conformance Report](https://github.com/XinOrigin/moon-cel/blob/main/docs/CONFORMANCE_REPORT.md)

## License

[Apache-2.0](./LICENSE) — see [NOTICE](./NOTICE) for upstream `moonbitlang/core` (International Digital Economy Academy / IDEA) and third-party notices preserved under Apache-2.0 Section 4(d).
