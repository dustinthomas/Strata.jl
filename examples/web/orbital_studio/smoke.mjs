// Exercise the exact artifacts served by Documenter without a browser.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {gunzipSync} from 'node:zlib';
import {validateSgcb} from '../element_viewer/host/gl_exec.mjs';

const site = new URL('../../../docs/src/assets/demos/orbital_studio/', import.meta.url);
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
}
frame(1);
frame(2, 531, 50, 3);
frame(3, -1, -1, 0, 51);
frame(4, 823, 50, 3);
for (let i = 0; i < 24; i++) frame(4);
frame(4, 100, 220, 3);
frame(1, -1, -1, 0, 49);
console.log('Orbital Studio passed all four views');
