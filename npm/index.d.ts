export interface EvalResult {
  ok: boolean;
  value_display?: string;
  value_json?: unknown;
  cost_used?: number;
  steps?: number;
  residual?: string;
  error: string;
}

/**
 * Structural source types. They keep these declarations usable in a Node-only TypeScript
 * project that loads neither the DOM lib nor `@types/node`:
 *
 * - `ArrayBuffer | ArrayBufferView` covers raw Wasm bytes (Buffer, Uint8Array, ...);
 * - `CelWasmModule` resolves to the real `WebAssembly.Module` instance type when the
 *   consumer's lib declares `WebAssembly`, and to `never` otherwise, so it never degrades
 *   into "any object";
 * - `CelWasmResponse` is duck-typed and the runtime accepts exactly that shape (any object
 *   with a callable `arrayBuffer()`), not only `Response` instances;
 * - `CelWasmUrl` only needs `href`/`protocol` (Node `file:` URLs are read from disk).
 */
export type CelWasmBytes = ArrayBuffer | ArrayBufferView;
export type CelWasmModule = typeof globalThis extends {
  WebAssembly: { Module: { prototype: infer ModuleInstance } };
}
  ? ModuleInstance
  : never;
export interface CelWasmResponse {
  arrayBuffer(): Promise<ArrayBuffer | ArrayBufferView>;
}
export interface CelWasmUrl {
  readonly href: string;
  readonly protocol: string;
}
export type CelWasmSource =
  | CelWasmBytes
  | CelWasmModule
  | CelWasmResponse
  | CelWasmUrl
  | string;

export interface PlaygroundResult extends EvalResult {
  static_type?: string;
  min_cost?: number;
  max_cost?: number;
  folded_nodes?: number;
  eliminated_branches?: number;
  optimized_expr?: string;
}

export interface GuardrailPolicyResult {
  id: string;
  title: string;
  expr: string;
  status: 'ALLOW' | 'DENY' | 'PENDING' | 'ERROR';
  cost_used?: number;
  max_static_cost?: number;
  waiting_for?: string[];
  residual?: string;
  error?: string;
}

export interface GuardrailSuiteResult {
  ok: boolean;
  verdict?: 'APPROVED' | 'BLOCKED' | 'REQUIRE_HUMAN_APPROVAL';
  policies?: GuardrailPolicyResult[];
  error?: string;
}

export interface CompiledProgram {
  readonly handle: number;
  readonly staticType: string;
  readonly minCost: number;
  readonly maxCost: number;
  readonly foldedNodes: number;
  readonly optimizedExpr: string;
  eval(ctx?: Record<string, unknown> | string, maxCost?: number): EvalResult;
  evalPartial(
    ctx?: Record<string, unknown> | string,
    unknowns?: string[] | string,
    maxCost?: number,
  ): EvalResult;
  free(): boolean;
}

export interface CelEngine {
  readonly wasmBytes: number | null;
  readonly importsCount: number;
  compile(expr: string): CompiledProgram;
  evalPlayground(
    expr: string,
    ctx?: Record<string, unknown> | string,
    unknowns?: string | string[],
    maxCost?: number,
  ): PlaygroundResult;
  evalGuardrailSuite(
    ctx?: Record<string, unknown> | string,
    unknowns?: string | string[],
  ): GuardrailSuiteResult;
  arenaRun(workloadId: number, iters?: number): number;
}

export const MAX_WASM_INPUT_BYTES: number;

export function createCelEngine(
  wasmSource?: CelWasmSource,
): Promise<CelEngine>;
