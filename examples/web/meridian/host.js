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
  const [wasm, compressed] = await Promise.all([load('meridian.wasm'), load('atlas.bin.gz')]);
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
  const size = {cssW:1440, cssH:900};
  const actions = [];
  let x = -1, y = -1, down = 0, wheel = 0, touch = null;
  let scheduled = false, remaining = 0;
  function redraw() {
    remaining = 45; // Let hover transitions and scroll smoothing settle.
    if (!scheduled) requestAnimationFrame(tick);
    scheduled = true;
  }
  function reset() {
    x = y = -1;
    down = wheel = 0;
    touch = null;
    actions.length = 0;
    redraw();
  }
  installDpr({cv:canvas, size, ex, st:app, invalidate:reset});
  function point(e) {
    [x, y] = bitmapPoint(e.clientX, e.clientY, canvas.getBoundingClientRect(),
                         Math.max(360, size.cssW), Math.max(320, size.cssH));
    redraw();
  }
  canvas.onpointermove = e => {
    if (!e.isPrimary) return;
    if (touch) {
      const delta = e.clientY - touch.last;
      touch.last = e.clientY;
      if (Math.abs(e.clientY - touch.start) > 6) touch.scrolling = true;
      if (touch.scrolling) wheel += delta / 36;
      redraw();
    } else point(e);
  };
  canvas.onpointerdown = e => {
    if (!e.isPrimary || e.button !== 0) return;
    canvas.focus({preventScroll:true});
    canvas.setPointerCapture(e.pointerId);
    point(e);
    if (e.pointerType === 'touch') {
      touch = {start:e.clientY, last:e.clientY, scrolling:false};
    } else {
      down = 1;
      actions.push([x,y,3,0]);
    }
  };
  canvas.onpointerup = e => {
    if (!e.isPrimary) return;
    if (touch && !touch.scrolling) actions.push([x,y,3,0]);
    touch = null;
    down = 0;
    redraw();
  };
  canvas.onpointercancel = reset;
  canvas.onlostpointercapture = () => { touch = null; down = 0; redraw(); };
  canvas.onpointerleave = () => { if (!down && !touch) { x = y = -1; redraw(); } };
  window.onblur = reset;
  canvas.addEventListener('wheel', e => {
    if (e.ctrlKey) return;
    point(e);
    wheel -= e.deltaY * (e.deltaMode === 1 ? 1 : e.deltaMode === 2 ? size.cssH/36 : 1/36);
    e.preventDefault();
  }, {passive:false});
  canvas.onkeydown = e => {
    if (e.ctrlKey || e.metaKey || e.altKey) return;
    const key = {Enter:13, ' ':32, Escape:27, ArrowUp:1073741906, ArrowDown:1073741905,
                 ArrowLeft:1073741904, ArrowRight:1073741903, Tab:9}[e.key];
    if (!key) return;
    if (key === 27) canvas.blur();
    e.preventDefault();
    actions.push([x,y,down | (e.shiftKey ? 4 : 0),key]);
    redraw();
  };
  canvas.onwebglcontextlost = e => { e.preventDefault(); message.hidden = false; message.textContent = 'Restoring graphics…'; };
  canvas.onwebglcontextrestored = () => location.reload();
  function tick() {
    if (gl.isContextLost()) return;
    try {
      const n = ex.frame(app, wheel, ...(actions.shift() || [x,y,down,0]));
      wheel = 0;
      if (n < 128) throw Error('Invalid Strata frame');
      drawSession(session, new Uint8Array(ex.memory.buffer, 0, n), {present:true,readback:false});
      canvas.dataset.site = ex.site(app);
      canvas.dataset.day = ex.day(app);
      canvas.dataset.dark = ex.dark(app);
      canvas.dataset.forecast = ex.forecast(app);
      canvas.dataset.density = ex.density(app);
      message.hidden = true;
      scheduled = --remaining > 0 || actions.length > 0;
      if (scheduled) requestAnimationFrame(tick);
    } catch (err) { problem(err); }
  }
  redraw();
}

function problem(err) {
  console.error(err);
  message.hidden = false;
  message.textContent = 'Meridian requires WebGL 2 and WasmGC. ' + err.message;
}
boot().catch(problem);
