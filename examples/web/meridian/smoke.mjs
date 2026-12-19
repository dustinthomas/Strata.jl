// Exercise the exact artifacts served by Documenter without a browser.
import {execFileSync} from 'node:child_process';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {gunzipSync} from 'node:zlib';
import {validateSgcb} from '../element_viewer/host/gl_exec.mjs';

const site = new URL('../../../docs/src/assets/demos/meridian/', import.meta.url);
const page = readFileSync(new URL('index.html', site), 'utf8');
const script = page.split('<script type="module">')[1].split('</script>')[0];
execFileSync(process.execPath, ['--input-type=module', '--check'], {input:script});
const atlas = gunzipSync(readFileSync(new URL('atlas.bin.gz', site)));
const wasm = readFileSync(new URL('meridian.wasm', site));
const {instance} = await WebAssembly.instantiate(wasm, {
  dart: {stackTraceGetCurrent: () => null, print: () => {}, stringFromAsciiBytes: () => null}
});
const ex = instance.exports;
ex.reserve(atlas.length);
new Uint8Array(ex.memory.buffer).set(atlas);
const app = ex.start(atlas.length);
assert.ok(ex.atlas_pixels(app) > 0);

function frame(x=-1, y=-1, flags=0, key=0, wheel=0) {
  const n = ex.frame(app, wheel, x, y, flags, key);
  const commands = validateSgcb(new Uint8Array(ex.memory.buffer, 0, n));
  assert.ok(commands.vertexCount > 0);
  return commands;
}
function click(x, y) {
  frame(x, y, 3);
  frame(x, y);
}
frame();
frame();
assert.equal(ex.site(app), 1);
assert.equal(ex.day(app), 7);
click(1150, 586);
assert.equal(ex.site(app), 3);
click(1010, 121);
assert.equal(ex.day(app), 4);
click(950, 359);
assert.equal(ex.forecast(app), 0);
click(1390, 34);
assert.equal(ex.dark(app), 1);
click(1290, 36);
frame(-1, -1, 0, 1073741905);
frame(-1, -1, 0, 13);
assert.equal(ex.density(app), 2);
for (const scale of [1, 1.25, 1.5, 1.6, 2, 1]) {
  for (const [w, h, themeX] of [[480,800,450],[1440,900,1390],[2560,1440,2195]]) {
    const dw = Math.round(w * scale), dh = Math.round(h * scale);
    assert.equal(ex.web_resize(app, w, h, scale), (dw << 16) | dh);
    const f = frame();
    assert.deepEqual([f.viewportW, f.viewportH, f.drawableW, f.drawableH], [w,h,dw,dh]);
    frame();
    const before = ex.dark(app);
    click(themeX, 36);
    assert.equal(ex.dark(app), 1 - before);
    assert.equal(ex.site(app), 3);
    assert.equal(ex.day(app), 4);
  }
}
assert.equal(ex.web_resize(app, 0, 900, 1), 0);
assert.equal(ex.web_resize(app, 480, 800, NaN), 0);
// The site list moves below the chart and requires scrolling in a narrow window.
ex.web_resize(app, 480, 800, 1);
frame();
frame();
frame(200, 600, 0, 0, -40);
for (let i = 0; i < 60; i++) frame(200, 600);
click(100, 523);
assert.equal(ex.site(app), 2);
console.log('Meridian passed site, day, forecast, theme, density and HiDPI checks');
