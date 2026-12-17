# `@xinorigin/moon-cel`

Zero-dependency Google CEL (Common Expression Language) engine compiled from pure MoonBit to a **zero-import WasmGC** binary.

- **99.8% across all 27 implemented `google/cel-spec` suites** (`2,119 / 2,123` runnable tests incl. `block_ext` & `type_deductions`; **26/27 suites at 100.0%**, `0` excluded files — [Conformance Report](https://github.com/XinOrigin/moon-cel/blob/main/docs/CONFORMANCE_REPORT.md))
- **0 host imports**, **0 npm dependencies** — runs in Node.js 22+, Deno, Bun, modern browsers, and Cloudflare Workers
- **Pre-compiled program handles** (`compile` / `eval` / `evalPartial` / `free`) with static type checking, AST constant folding, and cost budgeting
- **Partial evaluation** ($O(N)$ memoized residual pruning) for AI Agent MCP guardrails and deferred policy checks
- **ReDoS-proof Thompson NFA** regex, `cel.bind`, full `optionals` (`.?`, `[?]`), `macros2`, `string.format`, `sets`, `lists`, `math`, `base64`, and named timestamp zones based on IANA TZDB 2026f (POSIX main dataset plus backward links)

## Install (In-Repo / Local Tarball SDK)

`@xinorigin/moon-cel` is currently distributed inside the GitHub repository (`npm/`, packaged cleanly via `npm pack`; not yet published on `npmjs.org`):

```bash
# Pack a local tarball from npm/ (includes LICENSE, NOTICE, and moon_cel_gc.wasm)
npm pack ./npm
```

```js
// Import from a clone of https://github.com/XinOrigin/moon-cel, or from an installed
// tarball/package (the exports map also exposes @xinorigin/moon-cel/edge).
import { createCelEngine } from './npm/index.mjs';
```

## Quickstart (Node.js 22+ / Deno / Bun / Browser)

```js
import { createCelEngine } from './npm/index.mjs';

const cel = await createCelEngine();
const policy = cel.compile(
  "cel.bind(lvl, user.?level.orValue(0), env == 'prod' && lvl >= 3 && user.mfa_verified)",
);

// Partial evaluation emits minimal residual AST for unknown attributes
const pending = policy.evalPartial(
  { env: 'prod', user: { level: 5 } },
  ['user.mfa_verified'],
);
// pending.residual === '(true && user.mfa_verified)'
// The residual keeps the `&&` guard, so a non-bool value is still rejected when the
// field is supplied later; recompile the residual to replay it.

const allowed = policy.eval({
  env: 'prod',
  user: { level: 5, mfa_verified: true },
});
// allowed.value_json === true

// Release the in-Wasm handle when no longer needed (idempotent)
policy.free();
```

## Cloudflare Workers & Edge Runtimes

`@xinorigin/moon-cel` exposes a pure-Web entrypoint (`./edge.mjs`, zero `node:*` imports — no `nodejs_compat` flag required) automatically selected via `package.json` conditional exports (`workerd`, `worker`, `browser`, `edge-light`) when importing the packed SDK or explicitly importing `./npm/edge.mjs`.

Import the bundled `.wasm` module directly (Cloudflare Workers `CompiledWasm` pre-compiles `.wasm` at deploy time while still instantiating the module and compiling CEL policy handles at worker startup):

```js
import { createCelEngine } from './edge.mjs';
import celWasm from './moon_cel_gc.wasm';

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

- `createCelEngine(wasmSource?)` — instantiates from the bundled `moon_cel_gc.wasm`, raw bytes (`ArrayBuffer`/`ArrayBufferView`), a pre-compiled `WebAssembly.Module`, a `Response`, a `URL`, or a path string. The TypeScript declarations use structural types, so they work without the DOM lib or `@types/node`.
- `cel.compile(expr)` — compiles once into a `CompiledProgram` handle (`staticType`, `minCost`, `maxCost`, `foldedNodes`, `optimizedExpr`).
  - `prog.eval(ctx?, maxCost?)` — evaluates against a JSON object or JSON string (`maxCost` fails closed on `<= 0` or non-finite values; positive values are truncated and capped at `2_147_483_647`).
  - `prog.evalPartial(ctx?, unknowns?, maxCost?)` — evaluates with unknown paths and returns `residual`.
  - `prog.free()` — frees the in-Wasm handle slot for reuse (idempotent, returns `boolean`).
- `cel.evalPlayground(expr, ctx?, unknowns?, maxCost?)` — one-shot compile + static analysis + evaluation.
- `cel.evalGuardrailSuite(ctx?, unknowns?)` — evaluates the built-in 4-policy AI Agent MCP guardrail suite.

## Links

- [GitHub Repository](https://github.com/XinOrigin/moon-cel)
- [Live Interactive WasmGC Playground](https://xinorigin.github.io/moon-cel/)
- [Conformance Report](https://github.com/XinOrigin/moon-cel/blob/main/docs/CONFORMANCE_REPORT.md)

## License & Upstream Notices

Licensed under [Apache-2.0](./LICENSE). The bundled `moon_cel_gc.wasm` links compiled `moonbitlang/core` runtime components and distributes the complete verbatim upstream `NOTICE`—including International Digital Economy Academy (`IDEA`) attribution and third-party BSD/MIT/SunPro notices (`The Go Authors`, `V8`, `fdlibm`, `musl`, `SunPro`, `FreeBSD`)—in [NOTICE](./NOTICE) per Apache-2.0 Section 4(d).
