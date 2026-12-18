// Smoke test for element_viewer.wasm in Node.
import assert from 'node:assert/strict';
import fs from 'fs';
import path from 'path';

const dist = process.env.EV_WEB_OUT || path.resolve(path.dirname(new URL(import.meta.url).pathname), '..', '..', '..', '..', 'build', 'web', 'element_viewer');
const wasmBuf = fs.readFileSync(path.join(dist, 'element_viewer.wasm'));
const atlasBuf = fs.readFileSync(path.join(dist, 'ev_atlas.bin'));

const { instance } = await WebAssembly.instantiate(wasmBuf, {
  dart: {
    stackTraceGetCurrent: () => null,
    print: () => {},
    stringFromAsciiBytes: () => null,
  },
  fui: {
    fui_fetch: () => 0,
    fui_abort: () => {},
    fui_storage: () => 0,
    fui_prefs: () => 0,
    fui_download: () => 0,
  },
});

const ex = instance.exports;
const W = 1440, H = 960;
ex.web_reserve(Math.max(atlasBuf.byteLength, W * H * 4 + 4 + 24 * 16));
new Uint8Array(ex.memory.buffer).set(new Uint8Array(atlasBuf), 0);

const st = ex.ev_new(W, H, atlasBuf.byteLength);
const cmds = ex.ev_frame(st, 0.016);
const npx = ex.ev_blit(st);
const fb = new Uint32Array(ex.memory.buffer, 0, npx);
const colors = new Set();
for (let i = 0; i < fb.length; i += 7) colors.add(fb[i]);

const t0 = ex.ev_temp(st);
// Press ArrowRight (1073741903) to step temperature +25 K
ex.ev_push_key(st, 1073741903);
ex.ev_frame(st, 0.016);
const t1 = ex.ev_temp(st);

// Press Space (32) to pause
ex.ev_push_key(st, 32);
ex.ev_frame(st, 0.016);
const paused = ex.ev_paused(st);

console.log({ cmds, npx, sampledColors: colors.size, t0, t1, paused });
if (cmds < 1000 || colors.size < 20 || !(t1 > t0) || paused !== 1) {
  console.error('NODE_SMOKE_FAILED');
  process.exit(1);
}
// Browser zoom can change logical dimensions while keeping the same bitmap.
assert.equal(ex.ev_set_draw(st, 2), 2);
ex.ev_set_idle(st, 2);
ex.ev_frame(st, 0);
ex.ev_frame(st, 0);
assert.equal(ex.ev_changed(st), 0);
for (const scale of [1.25, 1.5, 1.6, 2, 1]) {
  const w = W / scale, h = H / scale;
  assert.equal(ex.ev_resize(st, w, h, scale), (W << 16) | H);
  ex.ev_frame(st, 0);
  assert.equal(ex.ev_changed(st), 1, 'layout must refresh at ' + scale);
  ex.ev_frame(st, 0);
  assert.equal(ex.ev_changed(st), 0);
}
console.log('NODE_SMOKE_OK');
