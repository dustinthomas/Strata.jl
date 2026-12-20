// Exercise the exact artifacts served by Documenter without a browser.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {gunzipSync} from 'node:zlib';
import {validateSgcb} from '../element_viewer/host/gl_exec.mjs';

async function check(name) {
  const site = new URL('../../../docs/src/assets/demos/' + name + '/', import.meta.url);
  const atlas = gunzipSync(readFileSync(new URL('atlas.bin.gz', site)));
  const wasm = readFileSync(new URL('app.wasm', site));
  const {instance} = await WebAssembly.instantiate(wasm, {
    dart: {stackTraceGetCurrent: () => null, print: () => {}, stringFromAsciiBytes: () => null}
  });
  const ex = instance.exports;
  ex.reserve(atlas.length);
  new Uint8Array(ex.memory.buffer).set(atlas);
  const app = ex.start(atlas.length);
  assert.ok(ex.atlas_pixels(app) > 0);

  function frame(x = -1, y = -1, flags = 0, key = 0) {
    const n = ex.frame(app, 1/30, x, y, flags, key);
    const commands = validateSgcb(new Uint8Array(ex.memory.buffer, 0, n));
    assert.ok(commands.vertexCount > 0);
    assert.equal(commands.texCount, 1);
    return ex.version(app);
  }
  for (const [w,h,dpr] of [[660,410,1],[1056,656,1.25],[1320,820,1.5],[1980,1230,2]]) {
    const dw = Math.round(w*dpr), dh = Math.round(h*dpr);
    assert.equal(ex.web_resize(app,w,h,dpr), (dw << 16) | dh);
    const n = ex.frame(app,0,-1,-1,0,0);
    const f = validateSgcb(new Uint8Array(ex.memory.buffer,0,n));
    assert.deepEqual([f.viewportW,f.viewportH,f.drawableW,f.drawableH], [1320,820,dw,dh]);
  }
  assert.equal(ex.web_resize(app,0,820,1),0);
  assert.equal(ex.web_resize(app,1320,820,NaN),0);
  const initial = frame();
  if (name === 'pelagic') {
    assert.equal(ex.texture(app), 600 * 288);
    assert.equal(frame(), initial);
    frame(40, 20, 3);
    frame(60, 55, 3);
    frame(60, 55);
    assert.ok(frame(280, 87, 3) > initial);
    assert.equal(ex.selected(app), 2);
    frame(500, 300, 3);
    frame(-1, -1, 0, 51);
    assert.equal(ex.selected(app), 3);
  } else {
    assert.equal(ex.texture(app), 276 * 108);
    frame(645, 210, 3);
    assert.equal(ex.selected(app), 5);
    frame(1050, 416, 3);
    const paused = frame(1040, 40, 3);
    assert.equal(frame(), paused);
    assert.ok(frame(785, 126, 3) > paused);
  }
  console.log(name, 'passed');
}
await check('flux');
await check('pelagic');
