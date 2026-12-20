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
  const [wasm, compressed] = await Promise.all([load('app.wasm'), load('atlas.bin.gz')]);
  const stream = new Blob([compressed]).stream().pipeThrough(new DecompressionStream('gzip'));
  const bytes = new Uint8Array(await new Response(stream).arrayBuffer());
  const {instance} = await WebAssembly.instantiate(wasm, {
    dart: {stackTraceGetCurrent: () => null, print: () => {}, stringFromAsciiBytes: () => null}
  });
  const ex = instance.exports;
  ex.reserve(bytes.length);
  new Uint8Array(ex.memory.buffer).set(bytes);
  const app = ex.start(bytes.length);
  const size = ex.atlas_pixels(app);
  const atlas = new Uint8Array(ex.memory.buffer, 0, size).slice();
  const session = createSession(gl, {...shaders, atlas, validated:true});
  let x = -1, y = -1, down = 0, previous = 0;
  const actions = [];
  let version = -1;
  installDpr({cv:canvas, size:{cssW:1320, cssH:820}, ex, st:app, invalidate() {
    x = y = -1;
    down = 0;
    actions.length = 0;
  }});
  function point(e) {
    const rect = canvas.getBoundingClientRect();
    [x, y] = bitmapPoint(e.clientX, e.clientY, rect, 1320, 820);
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
    const key = {' ':32,Escape:27,Enter:13,ArrowLeft:1073741904,ArrowRight:1073741903,
      ArrowUp:1073741906,ArrowDown:1073741905,s:115,r:114,1:49,2:50,3:51}[e.key];
    if (key && !e.ctrlKey && !e.altKey && !e.metaKey) {
      e.preventDefault();
      if (!e.repeat || e.key.startsWith('Arrow')) actions.push([x,y,down,key]);
    }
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
      const commands = new Uint8Array(ex.memory.buffer, 0, n);
      const current = ex.version(app);
      if (current !== version) {
        // The module reuses its command buffer for pixel transfer.
        const saved = commands.slice();
        const frame = validateSgcb(saved);
        if (frame.texCount !== 1) throw Error('Expected one field');
        const w = frame.view.getInt32(frame.texOff+20,true);
        const h = frame.view.getInt32(frame.texOff+24,true);
        if (ex.texture(app) !== w*h) throw Error('Invalid field dimensions');
        const pixels = new Uint8Array(ex.memory.buffer,0,w*h*4);
        if (version === -1) {
          session.assets.textures = [{slot:1,w,h,argb:pixels}];
        } else {
          gl.activeTexture(gl.TEXTURE1);
          gl.bindTexture(gl.TEXTURE_2D,session.images[1]);
          gl.texSubImage2D(gl.TEXTURE_2D,0,0,0,w,h,gl.RGBA,gl.UNSIGNED_BYTE,swizzleBgra(pixels,w,h));
        }
        drawSession(session,saved,{present:true,readback:false});
        version = current;
      } else {
        drawSession(session,commands,{present:true,readback:false});
      }
      canvas.dataset.selected = ex.selected(app);
      canvas.dataset.version = version;
      message.hidden = true;
      requestAnimationFrame(tick);
    } catch (err) { problem(err); }
  }
  requestAnimationFrame(tick);
}

function problem(err) {
  console.error(err);
  message.hidden = false;
  message.textContent = 'This demo requires WebGL 2 and WasmGC. ' + err.message;
}
boot().catch(problem);
