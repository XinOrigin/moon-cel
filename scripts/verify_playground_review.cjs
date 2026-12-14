// Optional browser smoke for this release; Playwright is not a runtime dependency.
const { chromium } = require('playwright');
const { createServer } = require('node:http');
const { readFile } = require('node:fs/promises');
const { resolve, join, dirname } = require('node:path');
const { createHash } = require('node:crypto');
const { execFileSync } = require('node:child_process');
const assert = require('node:assert/strict');

const docs = resolve(process.argv[2] || './docs');
const version = 'v0.2.5 · TZDB 2026f';
const expected = [7, 8, 21, 7, 30];
const preset = '#pgPresets button[data-preset="historical-tz"]';
const sha256 = data => createHash('sha256').update(data).digest('hex');
const { readFileSync: readFileSyncCjs } = require('node:fs');
// Digests come from the files themselves so a rebuilt artifact cannot hide behind a
// stale constant; the SRI cross-check lives in scripts/verify_pages_assets.py.
const publishedFiles = Object.fromEntries(
  [
    ['moon_cel_arena_gc.wasm', 'application/wasm'],
    ['moon_cel_arena_wasm.wasm', 'application/wasm'],
    ['moon_cel_web.js', 'text/javascript'],
  ].map(([file, mime]) => [file, [mime, sha256(readFileSyncCjs(join(docs, file)))] ])
);
let oldWasm;
if (process.env.OLD_WASM_PATH) {
  oldWasm = require('node:fs').readFileSync(process.env.OLD_WASM_PATH);
} else {
  const rev = process.env.OLD_WASM_REV || 'v0.2.2';
  try {
    oldWasm = execFileSync('git', ['show', rev + ':docs/moon_cel_arena_gc.wasm'], {
      cwd: dirname(docs), maxBuffer: 8 * 1024 * 1024, stdio: ['ignore', 'pipe', 'ignore'],
    });
    if (rev === 'v0.2.2') {
      assert.equal(sha256(oldWasm), '28b8b2651b598348bb16684a0ab379f7fa9cdd3b590d099251379eb60536b196',
        'tamper fixture must actually be the v0.2.2 Wasm build (set OLD_WASM_PATH or OLD_WASM_REV)');
    }
  } catch (err) {
    if (process.env.OLD_WASM_REV) throw err;
    // Shallow CI clones may omit tag v0.2.2; synthesize a distinct Wasm tamper candidate in memory.
    oldWasm = Buffer.from(readFileSyncCjs(join(docs, 'moon_cel_arena_gc.wasm')));
    oldWasm[oldWasm.length - 1] ^= 0xff;
    assert.notEqual(sha256(oldWasm), publishedFiles['moon_cel_arena_gc.wasm'][1]);
  }
}

const server = createServer(async (req, res) => {
  const p = new URL(req.url, 'http://localhost').pathname;
  const file = p === '/' ? 'index.html' : p.slice(1);
  const mime = file === 'index.html' ? 'text/html' : publishedFiles[file]?.[0];
  if (!mime) return void res.writeHead(404).end();
  try {
    const data = await readFile(join(docs, file));
    res.writeHead(200, { 'Content-Type': mime, 'Cache-Control': 'no-store' }).end(data);
  } catch (err) {
    res.writeHead(500).end(String(err));
  }
});

const engine = page => page.locator('#engineSelect');
const get = async (page, selector) => (await page.locator(selector).textContent()).trim();

async function clickHistorical(page, backend, timingPattern) {
  await engine(page).selectOption(backend);
  await page.locator(preset).click();
  const expr = await page.locator('#pgExpr').inputValue();
  assert.match(expr, /America\/New_York/);
  assert.match(expr, /2006-03-20/);
  assert.equal(await page.locator('#pgRunBtn').isEnabled(), true, backend + ' run should be enabled');
  await page.locator('#pgRunBtn').click();
  assert.equal(await get(page, '#pgStatus'), 'OK');
  const timing = await get(page, '#pgTiming');
  assert.match(timing, timingPattern, backend + ' selection must execute in the named engine');
  assert.deepEqual(JSON.parse(await get(page, '#pgResult')), expected);
  assert.equal(await get(page, '#verPill'), version);
  console.log(JSON.stringify({backend, timing, version, expected}));
}

async function clickRe2Preset(page) {
  await page.locator('#pgPresets button[data-preset="re2-unicode"]').click();
  await page.locator('#pgRunBtn').click();
  assert.equal(await get(page, '#pgStatus'), 'OK');
  assert.equal(JSON.parse(await get(page, '#pgResult')), true);
}
async function main() {
  await new Promise(r => server.listen(0, '127.0.0.1', r));
  const url = 'http://127.0.0.1:' + server.address().port + '/';
  const browser = await chromium.launch({
    ...(process.env.CHROMIUM_EXECUTABLE ? {executablePath: process.env.CHROMIUM_EXECUTABLE} : {}),
    args: ['--disable-dev-shm-usage'],
  });
  try {
    const clean = await browser.newPage();
    const errors = [];
    clean.on('pageerror', err => errors.push(String(err)));
    const transfers = Promise.all(Object.entries(publishedFiles).map(async ([file, [, hash]]) => {
      const response = await clean.waitForResponse(resp => new URL(resp.url()).pathname === '/' + file);
      assert.equal(response.status(), 200);
      assert.equal(sha256(await response.body()), hash, file + ' served content must match pinned candidate');
    }));
    await clean.goto(url, {waitUntil:'networkidle'});
    await transfers;
    await clean.waitForFunction(() => document.querySelector('#activeEnginePill').textContent.includes('WasmGC (0 imports)'));
    assert.equal(await engine(clean).inputValue(), 'wasm-gc');
    await clickHistorical(clean, 'wasm-gc', /^WasmGC/);
    await clickRe2Preset(clean);
    await clickHistorical(clean, 'wasm', /^Wasm 1\.0/);
    await clickHistorical(clean, 'js', /^MoonBit JS/);
    assert.deepEqual(errors, []);
    await clean.close();

    const broken = await browser.newPage();
    const tamperFixture = '/moon_cel_arena_gc.wasm';
    let injected = 0;
    const tamper = async route => {
      injected++;
      await route.fulfill({
        status: 200,
        contentType: 'application/wasm',
        body: oldWasm,
      });
    };
    await broken.route(url.slice(0,-1) + tamperFixture + '*', tamper);
    await broken.goto(url, {waitUntil:'networkidle'});
    await broken.waitForFunction(() => document.querySelector('#activeEnginePill').textContent.includes('unavailable (no automatic fallback)'));
    assert.equal(injected, 1, 'browser must fetch the tampered candidate file exactly once');
    assert.equal(await engine(broken).inputValue(), 'wasm-gc');
    assert.equal(await broken.locator('#pgRunBtn').isEnabled(), false);
    await broken.locator(preset).click();
    assert.equal(await get(broken, '#pgResult'), '-');
    assert.equal(await get(broken, '#pgTiming'), 'Not executed');
    assert.equal(await engine(broken).inputValue(), 'wasm-gc');
    assert.match(await get(broken, '#activeEnginePill'), /unavailable \(no automatic fallback\)/);
    console.log('old WasmGC hash was rejected; dropdown did not change and result stayed empty');
    await clickHistorical(broken, 'js', /^MoonBit JS/);
    await broken.close();

    const wrongJs = await browser.newPage();
    await wrongJs.route(url + 'moon_cel_web.js', route => route.fulfill({
      status: 200,
      contentType: 'text/javascript',
      body: 'window.MoonCelWeb = {libraryVersion: () => "0.2.5"};',
    }));
    await wrongJs.goto(url, {waitUntil:'networkidle'});
    await clickHistorical(wrongJs, 'wasm-gc', /^WasmGC/);
    await engine(wrongJs).selectOption('js');
    assert.match(await get(wrongJs, '#activeEnginePill'), /unavailable/);
    assert.equal(await wrongJs.locator('#pgRunBtn').isEnabled(), false);
    assert.equal(await get(wrongJs, '#pgTiming'), 'Not executed');
    await wrongJs.close();
    console.log('wrong JS hash was rejected; independent WasmGC still worked');
  } finally {
    await browser.close();
  }
}

main().catch(err => {console.error(err); process.exitCode = 1;}).finally(() => server.close());
