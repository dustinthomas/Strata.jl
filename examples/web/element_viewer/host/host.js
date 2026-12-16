// Thin JS host. It loads the wasm module and the atlas blob, queues pointer,
// wheel, key, text, and IME preedit events, and blits the RGBA framebuffer.
// The hidden textarea is only an input sink. It does not lay out, measure
// text, keep UI state, or parse JSON.
// window.FUI_PAGE is set by make_site.sh.
(async () => {
const P = window.FUI_PAGE;
const W = P.W, H = P.H;
const size = { cssW: W, cssH: H, dpr: 1, physW: W, physH: H };
const hud = document.getElementById('hud');
const cv = document.getElementById('c');
const glcv = document.getElementById('g');
const ime = document.getElementById('ime');
const qs = new URLSearchParams(location.search);
const ctx = cv.getContext('2d', { alpha: false, desynchronized: true });
const t0 = performance.now();
// BACKEND_CPU is 0 and BACKEND_GL is 2. The query string itself is never
// copied into the page, a shader, or eval.
const DRAW_CPU = 0;
const DRAW_GL = 2;
const want = parseBackend(qs.get('backend'));
const glPage = P.gl === true && typeof createSession === 'function';
function loadShaders() {
  const names = ['main.vert.glsl', 'main.frag.glsl', 'kawase.vert.glsl', 'kawase.frag.glsl'];
  return Promise.all(names.map((name) => fetch('gl/' + name).then((r) => {
    if (!r.ok) throw new Error('shader');
    return r.text();
  }))).then((texts) => ({
    vert: texts[0], frag: texts[1], kawaseVert: texts[2], kawaseFrag: texts[3],
  })).catch(() => null);
}
async function loadAtlas(name) {
  if (!name) return new ArrayBuffer(0);
  if (typeof DecompressionStream === 'function') {
    try {
      const gz = await fetch(name + '.gz');
      if (gz.ok) {
        const packed = await gz.arrayBuffer();
        const stream = new Blob([packed]).stream().pipeThrough(new DecompressionStream('gzip'));
        return await new Response(stream).arrayBuffer();
      }
    } catch (_) {}
  }
  const raw = await fetch(name);
  if (!raw.ok) throw new Error('atlas');
  return raw.arrayBuffer();
}
const atlasP = loadAtlas(P.atlas);
const shaderP = (want === 'gl' && glPage) ? loadShaders() : Promise.resolve(null);
const [wasmBuf, atlasBuf, shaders] = await Promise.all([
  fetch(P.wasm).then(r => r.arrayBuffer()),
  atlasP,
  shaderP,
]);
let ex = null;
let st = null;
const fui = Object.assign(
  createFuiImports({
    memory: () => ex.memory.buffer,
    base: () => (ex && ex.web_fetch_base && st) ? ex.web_fetch_base(st) : 0,
    exports: () => ex,
    storage: window.localStorage,
  }),
  createPrefsBridge({
    memory: () => ex.memory.buffer,
    storage: window.localStorage,
  }),
  createDownloadBridge({
    memory: () => ex.memory.buffer,
    doc: document,
  }),
);
const { instance } = await WebAssembly.instantiate(wasmBuf, {
  dart: {
    stackTraceGetCurrent: () => null,
    print: () => {},
    stringFromAsciiBytes: () => null,
  },
  fui,
});
const raw = instance.exports;
ex = new Proxy(raw, { get: (t, k) => typeof k === 'string' && k.startsWith('web_') && !(k in t) ? t[P.prefix + k.slice(4)] : t[k] });
ex.web_reserve(Math.max(atlasBuf.byteLength, W * H * 4 + 4 + 24 * 16));
new Uint8Array(ex.memory.buffer).set(new Uint8Array(atlasBuf), 0);
st = ex.web_new(W, H, atlasBuf.byteLength);
if (ex.web_use_host) ex.web_use_host(st);
const apiBase = window.FUI_API_BASE || '';
if (ex.web_set_base_clear && apiBase) {
  ex.web_set_base_clear(st);
  for (let i = 0; i < apiBase.length; i++) ex.web_set_base_byte(st, apiBase.charCodeAt(i) & 255);
}
if (P.title) document.title = P.title;
if (typeof installRouteSync === 'function') installRouteSync(ex, st, qs, () => kick(true));
window.__setDensity = (code) => {
  if (typeof ex.web_set_density !== 'function') return 0;
  const n = ex.web_set_density(st, code | 0) | 0;
  kick(true);
  return n;
};
window.__readDensity = () => (typeof ex.web_density === 'function' ? (ex.web_density(st) | 0) : -1);
const tInit = performance.now();
if (!qs.has('hud')) hud.textContent = '';
cv.width = W; cv.height = H;
if (glcv) { glcv.width = W; glcv.height = H; }
const cacheOff = qs.has('nocache');
if (cacheOff) ex.web_set_cache(st, 0);
if (qs.has('nodirty')) ex.web_set_dirty(st, 0);
const idleMode = parseIdle(qs.get('idle'));
if (typeof ex.web_set_idle === 'function') ex.web_set_idle(st, idleMode);

let buf = null, img = null, view = null;
let last = performance.now(), firstPaint = 0, frames = 0;
let winStart = performance.now(), winFrames = 0, winMs = 0, fps = 0, avgMs = 0;
let painting = false, rafId = 0, lastPresent = 0;
let resizeMark = false;
let draw = 'cpu';
let session = null;
let lost = false;
let fallbackWhy = '';
let falling = false;
let atlasReady = false;
let animAcc = 0;
let follow = false;
let redraws = 0;
let animSteps = 0;
let animTime = 0;
const q = [];
const MOVE_GAP = 8;
// Particles and the LIVE pulse stay on in full mode. This is the full-rate clock.
// ?idle=slow steps it at 10 Hz. ?idle=pause holds it. Interaction uses elapsed.
const IDLE_ANIM_HZ = 60;

let imgW = 0, imgH = 0;
function bindMem() {
  const w = size.physW | 0;
  const h = size.physH | 0;
  if (ex.memory.buffer === buf && img && imgW === w && imgH === h) return;
  buf = ex.memory.buffer;
  imgW = w;
  imgH = h;
  img = new ImageData(new Uint8ClampedArray(buf, 0, w * h * 4), w, h);
  view = new DataView(buf);
}
// queuePointer is inlined from pointer_queue.mjs by make_site.sh.
function queueWheel(dy) {
  const lastEv = q[q.length - 1];
  if (lastEv && lastEv.k === 'w') { lastEv.dy += dy; return; }
  q.push({ k: 'w', dy });
}
function flush() {
  for (let i = 0; i < q.length; i++) {
    const e = q[i];
    if (e.k === 'p') ex.web_push_pointer(st, e.x, e.y, e.d, e.c);
    else if (e.k === 'w') ex.web_push_wheel(st, e.dy);
    else if (e.k === 'key') ex.web_push_key(st, e.code);
    else if (e.k === 'keymod') {
      if (typeof ex.web_push_key_mod === 'function') ex.web_push_key_mod(st, e.code, e.mods | 0);
      else ex.web_push_key(st, e.code);
    } else if (e.k === 'utf8') {
      const b = e.b;
      if (typeof ex.web_push_utf8 === 'function') {
        ex.web_push_utf8(st, b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], e.n | 0);
      } else {
        for (let k = 0; k < e.n; k++) ex.web_push_text(st, b[k]);
      }
    } else if (e.k === 'edit') {
      const b = e.b;
      if (typeof ex.web_push_edit === 'function') {
        ex.web_push_edit(st, b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], e.n | 0, e.caret | 0, e.sel | 0);
      }
    } else ex.web_push_text(st, e.ch);
  }
  q.length = 0;
}
function present() {
  bindMem();
  const base = (size.physW | 0) * (size.physH | 0) * 4;
  const count = view.getInt32(base, true);
  if (count === 0) { ctx.putImageData(img, 0, 0, 0, 0, 1, 1); return; }
  if (count < 0) { ctx.putImageData(img, 0, 0); return; }
  for (let i = 0; i < count; i++) {
    const o = base + 4 + i * 16;
    const x = view.getInt32(o, true);
    const y = view.getInt32(o + 4, true);
    const w = view.getInt32(o + 8, true);
    const h = view.getInt32(o + 12, true);
    if (w > 0 && h > 0) ctx.putImageData(img, 0, 0, x, y, w, h);
  }
}
function showGl(on) {
  if (glcv) glcv.style.visibility = on ? 'visible' : 'hidden';
}
function shaderPackOk(pack) {
  if (!pack) return false;
  const parts = [pack.vert, pack.frag, pack.kawaseVert, pack.kawaseFrag];
  for (let i = 0; i < parts.length; i++) {
    const src = parts[i];
    if (typeof src !== 'string' || !src.startsWith('#version 300 es')) return false;
  }
  return true;
}
function fallbackCpu(why) {
  if (falling || draw !== 'gl') return;
  falling = true;
  draw = 'cpu';
  session = null;
  lost = true;
  atlasReady = false;
  fallbackWhy = why;
  showGl(false);
  try {
    if (ex.web_set_draw) ex.web_set_draw(st, DRAW_CPU);
    ex.web_frame(st, 0);
    ex.web_present(st);
    present();
  } catch (e) {
    window.__err = String(e && e.message ? e.message : e);
  }
  if (window.__fui) {
    window.__fui.backend = 'cpu';
    window.__fui.draw = DRAW_CPU;
    window.__fui.fallback = why;
  }
  falling = false;
}
function startGl(pack) {
  if (!glcv || !shaderPackOk(pack)) return false;
  if (typeof ex.web_export !== 'function' || typeof ex.web_atlas_len !== 'function') return false;
  try {
    glcv.width = size.physW;
    glcv.height = size.physH;
    const gl = glcv.getContext('webgl2', {
      alpha: false,
      antialias: false,
      depth: false,
      stencil: false,
      premultipliedAlpha: false,
      preserveDrawingBuffer: true,
    });
    if (!gl) return false;
    glcv.__fuiGl = gl;
    session = createSession(gl, {
      validated: true,
      atlas: new Uint8Array(0),
      textures: [],
      vert: pack.vert,
      frag: pack.frag,
      kawaseVert: pack.kawaseVert,
      kawaseFrag: pack.kawaseFrag,
    });
    atlasReady = false;
    glcv.addEventListener('webglcontextlost', (ev) => {
      ev.preventDefault();
      lost = true;
      if (!painting) fallbackCpu('lost');
    });
    return true;
  } catch (e) {
    session = null;
    return false;
  }
}
function presentGl() {
  if (!session) {
    fallbackCpu('nowebgl');
    return;
  }
  if (lost || session.gl.isContextLost()) {
    fallbackCpu('lost');
    return;
  }
  let sgcb = null;
  try {
    const n = ex.web_export(st) | 0;
    const pn = atlasReady ? 0 : (ex.web_atlas_len(st) | 0);
    const mem = ex.memory.buffer;
    if (n < 128 || pn < 0 || n + pn > 32 * 1024 * 1024 || mem.byteLength < n + pn) {
      fallbackCpu('empty');
      return;
    }
    sgcb = new Uint8Array(n);
    sgcb.set(new Uint8Array(mem, 0, n));
    if (!atlasReady) {
      if (pn < 1) {
        fallbackCpu('empty');
        return;
      }
      const pix = new Uint8Array(pn);
      pix.set(new Uint8Array(mem, n, pn));
      session.assets.atlas = pix;
      atlasReady = true;
    }
  } catch (e) {
    fallbackCpu('export');
    return;
  }
  if (!sgcb) {
    fallbackCpu('empty');
    return;
  }
  try {
    drawSession(session, sgcb, { readback: false, present: true });
    if (lost) {
      fallbackCpu('lost');
      return;
    }
    showGl(true);
  } catch (e) {
    fallbackCpu('draw');
  }
}
function frame(now) {
  if (painting) return;
  painting = true;
  if (rafId) { cancelAnimationFrame(rafId); rafId = 0; }
  const elapsed = Math.min(Math.max(0, (now - last) / 1000), 0.1);
  last = now;
  const hadInput = q.length > 0;
  const a = performance.now();
  flush();
  setHostClock(ex, st, Date.now());
  const interacting = hadInput || follow;
  const stepped = stepIdle(idleMode, elapsed, animAcc, interacting, IDLE_ANIM_HZ);
  animAcc = stepped.acc;
  const dt = stepped.dt;
  if (dt > 0) {
    animSteps += 1;
    animTime += dt;
  }
  ex.web_frame(st, dt);
  if (typeof placeIme === 'function' && ime) {
    const on = typeof ex.web_caret_on === 'function' ? (ex.web_caret_on(st) | 0) === 1 : false;
    placeIme(ime, cv, size, {
      on,
      x: typeof ex.web_caret_x === 'function' ? ex.web_caret_x(st) : 0,
      y: typeof ex.web_caret_y === 'function' ? ex.web_caret_y(st) : 0,
      w: typeof ex.web_caret_w === 'function' ? ex.web_caret_w(st) : 0,
      h: typeof ex.web_caret_h === 'function' ? ex.web_caret_h(st) : 0,
    });
  }
  if (typeof ex.web_drawer === 'function') follow = drawerSettling(ex.web_drawer(st));
  if (typeof noteRoute === 'function') noteRoute(ex, st);
  const b = performance.now();
  // CPU still frames leave web_changed at 0 and skip the canvas copy.
  // Full GL marks every frame changed. Slow and pause hold a still GL frame.
  const changed = typeof ex.web_changed !== 'function' || ex.web_changed(st) !== 0;
  if (changed) {
    redraws += 1;
    if (draw === 'gl') presentGl();
    else {
      ex.web_present(st);
      present();
    }
  }
  const c = performance.now();
  const ms = c - a;
  window.__frameWork = ms;
  if (resizeMark) {
    window.__resizeFrameMs = ms;
    window.__resizeCssW = size.cssW;
    window.__resizeCssH = size.cssH;
    window.__resizePhase = { wasm: b - a, present: c - b };
    resizeMark = false;
  }
  window.__phase = { wasm: b - a, present: c - b };
  frames++; winFrames++; winMs += ms;
  if (!firstPaint) firstPaint = performance.now() - t0;
  if (now - winStart >= 1000) {
    fps = winFrames * 1000 / (now - winStart); avgMs = winMs / winFrames;
    winStart = now; winFrames = 0; winMs = 0;
    if (ex.web_fps && footerTicks(idleMode, interacting)) ex.web_fps(st, Math.round(fps));
    if (qs.has('hud')) {
      const badge = typeof ex.web_badge === 'function' ? ex.web_badge(st) : -1;
      const sample = badge === 0 ? ' | SEED data' : '';
      hud.textContent = 'Julia->WasmGC | wasm ' + (wasmBuf.byteLength / 1048576).toFixed(2) +
        ' MB, atlas ' + (atlasBuf.byteLength / 1048576).toFixed(2) + ' MB | load ' + (tInit - t0).toFixed(0) +
        ' ms, first paint ' + firstPaint.toFixed(0) + ' ms | frame ' + avgMs.toFixed(1) + ' ms, ' +
        fps.toFixed(0) + ' fps | ' + draw +
        (cacheOff ? ' (layer cache OFF)' : '') + sample;
    }
  }
  if (window.__captureFrames) {
    const log = window.__frameLog || (window.__frameLog = []);
    if (log.length < 900) log.push(ms);
  }
  const numExport = (name) => {
    const fn = ex[name];
    return typeof fn === 'function' ? fn(st) : 0;
  };
  window.__fui = {
    frames, lastMs: ms, avgMs, fps, firstPaint,
    selected: numExport('web_selected'),
    visible: numExport('web_visible'),
    mode: numExport('web_mode'),
    overflow: typeof ex.web_ring_drop === 'function' ? ex.web_ring_drop(st) : -1,
    phase: typeof ex.web_phase === 'function' ? ex.web_phase(st) : -1,
    badge: typeof ex.web_badge === 'function' ? ex.web_badge(st) : -1,
    route: typeof ex.web_route_now === 'function' ? ex.web_route_now(st) : -1,
    scroll: numExport('web_scroll'),
    drawer: numExport('web_drawer'),
    stat: numExport('web_stat'),
    dept: numExport('web_dept'),
    hover: numExport('web_row_hover'),
    backend: draw,
    draw: numExport('web_draw'),
    fallback: fallbackWhy,
    cssW: size.cssW, cssH: size.cssH, dpr: size.dpr,
    physW: size.physW, physH: size.physH,
    idle: idleMode,
    redraws,
    animSteps,
  };
  window.__redraws = redraws;
  window.__animSteps = animSteps;
  window.__animTime = animTime;
  lastPresent = c;
  painting = false;
  if (q.length) kick(false);
  else rafId = requestAnimationFrame(frame);
}
function kick(urgent) {
  if (painting) return;
  const now = performance.now();
  if (!urgent && now - lastPresent < MOVE_GAP) {
    if (!rafId) rafId = requestAnimationFrame(frame);
    return;
  }
  frame(now);
}
function pos(e) {
  return bitmapPoint(e.clientX, e.clientY, cv.getBoundingClientRect(), size.physW, size.physH);
}
function readExportText(lenFn, byteFn) {
  if (typeof lenFn !== 'function' || typeof byteFn !== 'function') return '';
  const n = lenFn(st) | 0;
  if (n <= 0) return '';
  const bytes = new Uint8Array(n);
  for (let i = 1; i <= n; i++) bytes[i - 1] = byteFn(st, i) & 255;
  return new TextDecoder('utf-8', { fatal: false }).decode(bytes);
}
window.__readSearch = () => {
  if (!ex.web_search_len) return null;
  return readExportText(ex.web_search_len, ex.web_search_byte);
};
window.__readClip = () => readExportText(ex.web_clip_len, ex.web_clip_byte);
window.__readIme = () => (typeof ex.web_ime_len === 'function' ? (ex.web_ime_len(st) | 0) : -1);
window.__imeBox = () => {
  if (!ime || !ime.getBoundingClientRect) return null;
  const r = ime.getBoundingClientRect();
  return { x: r.x, y: r.y, w: r.width, h: r.height };
};
window.__caret = () => ({
  on: typeof ex.web_caret_on === 'function' ? (ex.web_caret_on(st) | 0) : 0,
  x: typeof ex.web_caret_x === 'function' ? ex.web_caret_x(st) : 0,
  y: typeof ex.web_caret_y === 'function' ? ex.web_caret_y(st) : 0,
  w: typeof ex.web_caret_w === 'function' ? ex.web_caret_w(st) : 0,
  h: typeof ex.web_caret_h === 'function' ? ex.web_caret_h(st) : 0,
});
window.__readHover = () => ex.web_row_hover ? ex.web_row_hover(st) : null;
window.__readUser = () => {
  if (!ex.web_user_len) return null;
  const n = ex.web_user_len(st);
  let s = '';
  for (let i = 1; i <= n; i++) s += String.fromCharCode(ex.web_user_byte(st, i) & 255);
  return s;
};
window.__searchPoint = () => {
  if (!ex.web_search_x) return { x: -1, y: -1 };
  return { x: ex.web_search_x(st), y: ex.web_search_y(st) };
};
window.__readRow = () => {
  if (typeof ex.web_row_len !== 'function' || typeof ex.web_row_byte !== 'function') return null;
  const n = ex.web_row_len(st);
  let s = '';
  for (let i = 1; i <= n; i++) s += String.fromCharCode(ex.web_row_byte(st, i) & 255);
  return s;
};
window.__point = (kind, a) => {
  const n = (a == null) ? 0 : (a | 0);
  const pair = (xn, yn) => {
    const xfn = ex[xn];
    const yfn = ex[yn];
    if (typeof xfn !== 'function' || typeof yfn !== 'function') return { x: -1, y: -1 };
    return { x: xfn(st, n), y: yfn(st, n) };
  };
  if (kind === 'field') return pair('web_field_x', 'web_field_y');
  if (kind === 'dock') return pair('web_dock_x', 'web_dock_y');
  if (kind === 'hist') return pair('web_hist_x', 'web_hist_y');
  if (kind === 'logout') {
    if (typeof ex.web_logout_x !== 'function') return { x: -1, y: -1 };
    return { x: ex.web_logout_x(st), y: ex.web_logout_y(st) };
  }
  return { x: -1, y: -1 };
};
// Queue printable characters without starting a frame. __kick drains them
// in one web_frame, which is how a burst stays inside a single frame.
window.__burstText = (s) => {
  let n = 0;
  for (let i = 0; i < s.length; i++) {
    const c = s.charCodeAt(i);
    if (c >= 0x20 && c <= 0x7e) { q.push({ k: 'text', ch: c }); n++; }
  }
  return n;
};
window.__kick = () => { kick(true); return window.__fui ? window.__fui.frames : 0; };
window.__sample = (id) => {
  const c = document.getElementById(id === 'g' ? 'g' : 'c');
  if (!c) return null;
  const x = (c.width / 2) | 0;
  const y = (c.height / 2) | 0;
  if (id === 'g') {
    const gl = c.__fuiGl;
    if (!gl || gl.isContextLost()) return null;
    const p = new Uint8Array(4);
    gl.readPixels(x, y, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, p);
    return [p[0], p[1], p[2], p[3]];
  }
  const p = ctx.getImageData(x, y, 1, 1).data;
  return [p[0], p[1], p[2], p[3]];
};
if (typeof installDpr === 'function') {
  installDpr({
    cv, glcv, ex, st, size,
    painting: () => painting,
    invalidate() { buf = null; img = null; view = null; imgW = 0; imgH = 0; },
    kick,
    noteResize() { resizeMark = true; },
  });
}
if (want === 'gl' && glPage && ex.web_set_draw && ex.web_export) {
  if (startGl(shaders)) draw = 'gl';
  else fallbackWhy = shaderPackOk(shaders) ? 'nowebgl' : 'shaders';
}
if (ex.web_set_draw) ex.web_set_draw(st, draw === 'gl' ? DRAW_GL : DRAW_CPU);
cv.addEventListener('mousemove', e => {
  const [x, y] = pos(e);
  queuePointer(q, x, y, e.buttons & 1, 0);
  kick(false);
});
cv.addEventListener('mousedown', e => {
  const [x, y] = pos(e);
  queuePointer(q, x, y, 1, 1);
  e.preventDefault();
  if (ime) ime.focus({ preventScroll: true });
  kick(true);
});
cv.addEventListener('mouseup', e => {
  const [x, y] = pos(e);
  queuePointer(q, x, y, 1, 0);
  queuePointer(q, x, y, 0, 0);
  kick(true);
});
cv.addEventListener('wheel', e => {
  queueWheel(-Math.sign(e.deltaY) * Math.min(3, Math.abs(e.deltaY) / 50 + 0.5));
  e.preventDefault();
  kick(true);
}, { passive: false });
const KEYS = { ' ': 32, Tab: 9, Enter: 13, Backspace: 8, Delete: 127, Escape: 27, ArrowRight: 1073741903, ArrowLeft: 1073741904, ArrowDown: 1073741905, ArrowUp: 1073741906, Home: 1073741898, End: 1073741901 };
function writeClipBytes(text) {
  if (typeof ex.web_clip_begin !== 'function' || typeof ex.web_clip_push !== 'function') return;
  ex.web_clip_begin(st);
  const bytes = new TextEncoder().encode(text || '');
  for (let i = 0; i < bytes.length; i++) ex.web_clip_push(st, bytes[i]);
}
function publishClip() {
  const text = readExportText(ex.web_clip_len, ex.web_clip_byte);
  if (navigator.clipboard && navigator.clipboard.writeText) {
    navigator.clipboard.writeText(text).catch(() => {});
  }
}
if (ime && typeof bindIme === 'function') {
  bindIme(ime, {
    text: (s) => queueUtf8(q, s),
    edit: (s, caret, sel) => queueEdit(q, s, caret, sel),
    kick: () => kick(true),
  });
  ime.focus({ preventScroll: true });
}
window.addEventListener('keydown', e => {
  if (e.isComposing || e.keyCode === 229) return;
  const meta = e.ctrlKey || e.metaKey;
  if (meta && !e.altKey && e.key && e.key.length === 1) {
    const k = e.key.toLowerCase();
    if (k === 'a' || k === 'c' || k === 'x' || k === 'v') {
      e.preventDefault();
      if (k === 'v') {
        const paste = (text) => {
          writeClipBytes(text || '');
          q.push({ k: 'keymod', code: KEY_V, mods: modsOf(e) });
          kick(true);
        };
        if (navigator.clipboard && navigator.clipboard.readText) {
          navigator.clipboard.readText().then(paste).catch(() => paste(''));
        } else paste('');
        return;
      }
      const code = k === 'a' ? KEY_A : (k === 'c' ? KEY_C : KEY_X);
      q.push({ k: 'keymod', code, mods: modsOf(e) });
      kick(true);
      if (k === 'c' || k === 'x') publishClip();
      return;
    }
  }
  if (KEYS[e.key] !== undefined) {
    q.push({ k: 'keymod', code: KEYS[e.key], mods: typeof modsOf === 'function' ? modsOf(e) : 0 });
    e.preventDefault();
    kick(true);
    return;
  }
  // The textarea owns printable text through beforeinput/input.
  if (e.target === ime) return;
  if (e.key.length === 1 && !meta) {
    const c = e.key.charCodeAt(0);
    if (c >= 0x20 && c <= 0x7e) { q.push({ k: 'text', ch: c }); e.preventDefault(); kick(true); }
  }
});
if (!ime) cv.focus();
requestAnimationFrame(frame);
})().catch(e => { document.getElementById('hud').textContent = 'ERROR ' + e; window.__err = String(e) + ' ' + (e && e.stack); });
