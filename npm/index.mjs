/**
 * @xinorigin/moon-cel — Zero-dependency Google CEL engine powered by 0-import MoonBit WasmGC.
 * Works in Node.js 22+, Deno, Bun, Browsers, and Cloudflare Workers.
 */

import { MAX_WASM_INPUT_BYTES, createCelEngine as createEdgeCelEngine } from './edge.mjs';

export { MAX_WASM_INPUT_BYTES };

/**
 * Instantiates a zero-import MoonBit WasmGC `moon-cel` engine.
 * In Node.js, local `file:` URLs and filesystem paths are loaded via `node:fs/promises`;
 * all other runtimes and sources delegate directly to `./edge.mjs`.
 * @param {BufferSource | WebAssembly.Module | Response | URL | string} [wasmSource] Optional Wasm bytes, pre-compiled WebAssembly.Module (e.g. Cloudflare Workers), fetch Response, URL, or path (defaults to bundled `moon_cel_gc.wasm`).
 */
export async function createCelEngine(wasmSource) {
  if (
    (typeof WebAssembly !== 'undefined' && wasmSource instanceof WebAssembly.Module) ||
    wasmSource instanceof ArrayBuffer ||
    ArrayBuffer.isView(wasmSource) ||
    (typeof Response !== 'undefined' && wasmSource instanceof Response)
  ) {
    return createEdgeCelEngine(wasmSource);
  }

  const isNode = typeof process !== 'undefined' && Boolean(process.versions?.node);
  if (isNode) {
    if (wasmSource === undefined || wasmSource === null) {
      const url = new URL('./moon_cel_gc.wasm', import.meta.url);
      const { readFile } = await import('node:fs/promises');
      const bytes = await readFile(url);
      return createEdgeCelEngine(bytes);
    }
    if (
      wasmSource !== null &&
      typeof wasmSource === 'object' &&
      typeof wasmSource.href === 'string' &&
      typeof wasmSource.protocol === 'string'
    ) {
      if (wasmSource.protocol === 'file:') {
        const { readFile } = await import('node:fs/promises');
        const bytes = await readFile(wasmSource instanceof URL ? wasmSource : new URL(wasmSource.href));
        return createEdgeCelEngine(bytes);
      }
      return createEdgeCelEngine(wasmSource);
    }
    if (typeof wasmSource === 'string' && !/^https?:\/\//i.test(wasmSource)) {
      if (wasmSource === '') {
        throw new TypeError('wasmSource path cannot be empty');
      }
      const { readFile } = await import('node:fs/promises');
      if (wasmSource.startsWith('file:')) {
        const bytes = await readFile(new URL(wasmSource));
        return createEdgeCelEngine(bytes);
      }
      const { resolve } = await import('node:path');
      const target = resolve(process.cwd(), wasmSource);
      const bytes = await readFile(target);
      return createEdgeCelEngine(bytes);
    }
  }

  return createEdgeCelEngine(wasmSource);
}
