const canvas = document.querySelector('canvas');
const message = document.querySelector('#status');

async function load(name) {
  if (embedded) return Uint8Array.from(atob(embedded[name]), c => c.charCodeAt(0));
  const response = await fetch(name);
  if (!response.ok) throw Error('Could not load ' + name);
  return new Uint8Array(await response.arrayBuffer());
}

async function boot() {
  const gl = canvas.getContext('webgl2', {alpha:false, antialias:false, depth:false});
  if (!gl) throw Error('WebGL 2 unavailable');
  const [wasm, compressed] = await Promise.all([load('studio.wasm'), load('atlas.bin.gz')]);
  const stream = new Blob([compressed]).stream().pipeThrough(new DecompressionStream('gzip'));
  const bytes = new Uint8Array(await new Response(stream).arrayBuffer());
  const {instance} = await WebAssembly.instantiate(wasm, {
    dart: {stackTraceGetCurrent: () => null, print: () => {}, stringFromAsciiBytes: () => null}
  });
  const ex = instance.exports;
  ex.reserve(bytes.length);
  new Uint8Array(ex.memory.buffer).set(bytes);
  const app = ex.start(bytes.length);
  const atlasSize = ex.atlas_pixels(app);
  const atlas = new Uint8Array(ex.memory.buffer, 0, atlasSize).slice();
  const session = createSession(gl, {...shaders, atlas, validated:true});
  let x = -1, y = -1, down = 0, previous = 0;
  const actions = [];
  const size = {cssW:1680, cssH:1020};
  installDpr({cv:canvas, size, ex, st:app, invalidate() {
    x = y = -1;
    down = 0;
    actions.length = 0;
  }});
  function point(e) {
    const rect = canvas.getBoundingClientRect();
    // Match the minimum layout size in web_resize, independent of framebuffer density.
    [x, y] = bitmapPoint(e.clientX, e.clientY, rect,
                         Math.max(1680, size.cssW), Math.max(1020, size.cssH));
  }
  canvas.onpointermove = e => { if (e.isPrimary) point(e); };
  canvas.onpointerdown = e => {
    if (!e.isPrimary || e.button !== 0) return;
    canvas.focus({preventScroll:true});
    canvas.setPointerCapture(e.pointerId);
    point(e);
    down = 1;
    actions.push([x, y, 3, 0]);
  };
  canvas.onlostpointercapture = canvas.onpointercancel = canvas.onpointerup = e => {
    if (e.isPrimary) down = 0;
  };
  canvas.onpointerleave = () => { if (!down) x = y = -1; };
  window.onblur = () => { down = 0; actions.length = 0; };
  window.onkeydown = e => {
    if (!e.repeat && !e.ctrlKey && !e.altKey && !e.metaKey && /^[1-4]$/.test(e.key))
      actions.push([x, y, down, e.key.charCodeAt(0)]);
  };
  canvas.onwebglcontextlost = e => { e.preventDefault(); message.hidden = false; message.textContent = 'Restoring graphics…'; };
  canvas.onwebglcontextrestored = () => location.reload();
  function tick(now) {
    if (gl.isContextLost()) return;
    try {
      const dt = previous ? Math.min(.05, (now - previous) / 1000) : 0;
      previous = now;
      const n = actions.length ? ex.frame(app, dt, ...actions.shift()) : ex.frame(app, dt, x, y, down, 0);
      if (n < 128) throw Error('Invalid Strata frame');
      drawSession(session, new Uint8Array(ex.memory.buffer, 0, n), {present:true, readback:false});
      canvas.dataset.view = ex.view_id(app);
      message.hidden = true;
      requestAnimationFrame(tick);
    } catch (err) { problem(err); }
  }
  requestAnimationFrame(tick);
}

function problem(err) {
  console.error(err);
  message.hidden = false;
  message.textContent = 'Orbital Studio requires WebGL 2 and WasmGC. ' + err.message;
}
boot().catch(problem);
