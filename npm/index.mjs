/**
 * @xinorigin/moon-cel — Zero-dependency Google CEL engine powered by 0-import MoonBit WasmGC.
 * Works in Node.js 22+, Deno, Bun, Browsers, and Cloudflare Workers.
 */

const enc = new TextEncoder();
const dec = new TextDecoder();

function pushUtf8(exp, str) {
  const u8 = enc.encode(str);
  if (exp.in_begin(u8.length) !== u8.length) {
    throw new RangeError(`moon-cel Wasm input exceeds 2 MiB limit (${u8.length} bytes)`);
  }
  const aligned = u8.length & ~3;
  let i = 0;
  for (; i < aligned; i += 4) {
    const word = (u8[i] | (u8[i + 1] << 8) | (u8[i + 2] << 16) | (u8[i + 3] << 24)) | 0;
    exp.in_push_u32(word);
  }
  for (; i < u8.length; i += 1) {
    exp.in_push_byte(u8[i]);
  }
}

function readUtf8(exp) {
  const len = exp.out_len();
  const out = new Uint8Array(len);
  const aligned = len & ~3;
  let i = 0;
  for (; i < aligned; i += 4) {
    const w = exp.out_u32(i);
    out[i] = w & 0xff;
    out[i + 1] = (w >>> 8) & 0xff;
    out[i + 2] = (w >>> 16) & 0xff;
    out[i + 3] = (w >>> 24) & 0xff;
  }
  for (; i < len; i += 1) {
    out[i] = exp.out_byte(i) & 0xff;
  }
  return dec.decode(out);
}

/**
 * Instantiates a zero-import MoonBit WasmGC `moon-cel` engine.
 * @param {BufferSource | URL | string} [wasmSource] Optional Wasm bytes or URL (defaults to bundled `moon_cel_gc.wasm`).
 */
export async function createCelEngine(wasmSource) {
  let bytes;
  if (wasmSource instanceof ArrayBuffer || ArrayBuffer.isView(wasmSource)) {
    bytes = wasmSource;
  } else {
    const url = wasmSource ? new URL(wasmSource, import.meta.url) : new URL('./moon_cel_gc.wasm', import.meta.url);
    if (url.protocol === 'file:' && typeof process !== 'undefined' && process.versions?.node) {
      const { readFile } = await import('node:fs/promises');
      bytes = await readFile(url);
    } else {
      const res = await fetch(url);
      if (!res.ok) throw new Error(`Failed to fetch moon-cel Wasm binary: ${res.status}`);
      bytes = await res.arrayBuffer();
    }
  }
  const mod = await WebAssembly.compile(bytes);
  const inst = await WebAssembly.instantiate(mod, {});
  const exp = inst.exports;

  return {
    wasmBytes: bytes.byteLength,
    importsCount: WebAssembly.Module.imports(mod).length,

    /**
     * Compiles a CEL expression once into an in-Wasm handle for fast repeated evaluations.
     */
    compile(expr) {
      pushUtf8(exp, String(expr));
      const handle = exp.cel_compile_handle();
      const meta = JSON.parse(readUtf8(exp));
      if (handle < 0 || !meta.ok) {
        throw new Error(meta.error || 'CEL compilation failed');
      }
      return {
        handle,
        staticType: meta.static_type,
        minCost: meta.min_cost,
        maxCost: meta.max_cost,
        foldedNodes: meta.folded_nodes,
        optimizedExpr: meta.optimized_expr,

        eval(ctx = {}, maxCost = 1_000_000) {
          pushUtf8(exp, JSON.stringify({ ctx, unknowns: [] }));
          exp.cel_eval_handle(handle, maxCost | 0);
          return JSON.parse(readUtf8(exp));
        },

        evalPartial(ctx = {}, unknowns = [], maxCost = 1_000_000) {
          pushUtf8(exp, JSON.stringify({ ctx, unknowns }));
          exp.cel_eval_handle(handle, maxCost | 0);
          return JSON.parse(readUtf8(exp));
        },
      };
    },

    /** One-shot compile + evaluate + static/optimization inspection. */
    evalPlayground(expr, ctx = {}, unknownsCsv = '', maxCost = 1_000_000) {
      pushUtf8(
        exp,
        JSON.stringify({
          expr: String(expr),
          ctx: typeof ctx === 'string' ? ctx : JSON.stringify(ctx),
          unknowns: Array.isArray(unknownsCsv) ? unknownsCsv.join(',') : String(unknownsCsv || ''),
        }),
      );
      exp.cel_eval_playground(maxCost | 0);
      return JSON.parse(readUtf8(exp));
    },

    /** Evaluates the cached 4-policy AI Agent MCP guardrail suite inside WasmGC. */
    evalGuardrailSuite(ctx = {}, unknowns = []) {
      pushUtf8(
        exp,
        JSON.stringify({
          ctx: typeof ctx === 'string' ? ctx : JSON.stringify(ctx),
          unknowns: Array.isArray(unknowns) ? unknowns.join(',') : String(unknowns || ''),
        }),
      );
      exp.cel_eval_guardrail();
      return JSON.parse(readUtf8(exp));
    },

    /** Runs built-in deterministic Arena benchmark workload (0..4). */
    arenaRun(workloadId, iters = 100) {
      return exp.arena_run(workloadId | 0, iters | 0);
    },
  };
}
