// Exercise the exact artifacts served by Documenter without a browser.
import {execFileSync} from 'node:child_process';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {gunzipSync} from 'node:zlib';
import {validateSgcb} from '../element_viewer/host/gl_exec.mjs';

const site = new URL('../../../docs/src/assets/demos/orbital_studio/', import.meta.url);
const page = readFileSync(new URL('index.html', site), 'utf8');
const script = page.split('<script type="module">')[1].split('</script>')[0];
execFileSync(process.execPath, ['--input-type=module', '--check'], {input:script});
const atlas = gunzipSync(readFileSync(new URL('atlas.bin.gz', site)));
const wasm = readFileSync(new URL('studio.wasm', site));
const {instance} = await WebAssembly.instantiate(wasm, {
  dart: {stackTraceGetCurrent: () => null, print: () => {}, stringFromAsciiBytes: () => null}
});
const ex = instance.exports;
ex.reserve(atlas.length);
new Uint8Array(ex.memory.buffer).set(atlas);
const app = ex.start(atlas.length);
assert.ok(ex.atlas_pixels(app) > 0);

function frame(view, x = -1, y = -1, flags = 0, key = 0) {
  const n = ex.frame(app, 1/30, x, y, flags, key);
  const commands = validateSgcb(new Uint8Array(ex.memory.buffer, 0, n));
  assert.ok(commands.vertexCount > 0);
  assert.equal(ex.view_id(app), view);
  return commands;
}
frame(1);
frame(2, 531, 50, 3);
frame(3, -1, -1, 0, 51);
frame(4, 823, 50, 3);
for (let i = 0; i < 24; i++) frame(4);
frame(4, 100, 220, 3);
frame(1, -1, -1, 0, 49);
for (const scale of [1, 1.25, 1.5, 1.6, 2, 1]) {
  for (const [w, h] of [[1120, 680], [2240, 1360]]) {
    const dw = Math.round(w * scale), dh = Math.round(h * scale);
    assert.equal(ex.web_resize(app, w, h, scale), (dw << 16) | dh);
    const f = frame(2, 531, 50, 3);
    assert.deepEqual([f.viewportW, f.viewportH, f.drawableW, f.drawableH],
                     [Math.max(1680, w), Math.max(1020, h), dw, dh]);
    frame(1, -1, -1, 0, 49);
  }
}
assert.equal(ex.web_resize(app, 0, 680, 1), 0);
assert.equal(ex.web_resize(app, 1120, 680, NaN), 0);
assert.equal(frame(1).drawableW, 2240);
console.log('Orbital Studio passed all four views');
