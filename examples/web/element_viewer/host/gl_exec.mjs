// WebGL2 executor for an SGCB v1.0 command buffer.
//
// Renderer only: it uploads the atlas, image slots, and SDF param table, then
// draws the batches. It does not lay out, measure text, or keep UI state.
// Rects, SDF text, analytic shadows, and Dual Kawase backdrop blur use Strata's
// ES 3.00 shaders. A batch whose blur_op is set blits the draw target into a
// five-level pyramid, runs that op's down and up passes, and samples level 0.
// An empty blit keeps uBackdropReady at 0, which is the shader's tint fallback.
// The caller must reject the buffer with gpu_validate_buffer before these bytes
// are handed over. This file still checks sizes and rejects a bad buffer before
// any GL allocation or draw.

const HEADER_BYTES = 128;
const ATLAS_BYTES = 48;
const TEXTURE_BYTES = 32;
const BATCH_BYTES = 48;
const VERTEX_BYTES = 24;
const INDEX_BYTES = 4;
const SDF_BYTES = 48;
const BLUR_BYTES = 72;
const EXT_BYTES = 16;
const MAGIC = 0x42434753;
const MAX_EDGE = 8192;
const MAX_BYTES = 32 * 1024 * 1024;
const SDF_TEX_W = 192;
const SDF_TEX_H = 64;
const SDF_ROW = 64;
const BLUR_MAX_LEVELS = 4;

function fail(why) {
  throw new Error('sgcb: ' + why);
}

function u32(view, off) {
  return view.getUint32(off, true);
}
function u16(view, off) {
  return view.getUint16(off, true);
}
function i32(view, off) {
  return view.getInt32(off, true);
}
function f32(view, off) {
  return view.getFloat32(off, true);
}

function sectionOk(off, count, stride, total) {
  if (count === 0) return off === 0 || (off >= HEADER_BYTES && (off & 7) === 0 && off <= total);
  if (off < HEADER_BYTES || (off & 7) !== 0) return false;
  const end = off + count * stride;
  return end >= off && end <= total;
}

// Structural gate. Runs before any WebGL call. gpu_validate_buffer is still
// required on the Julia side; this stops a swapped or truncated file from
// reaching texImage or drawElements.
export function validateSgcb(bytes) {
  const src = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes);
  if (src.byteLength < HEADER_BYTES || src.byteLength > MAX_BYTES) fail('length');
  const view = new DataView(src.buffer, src.byteOffset, src.byteLength);
  if (u32(view, 0) !== MAGIC) fail('magic');
  if (u16(view, 4) !== 1) fail('version');
  const headerBytes = u32(view, 8);
  const total = u32(view, 12);
  if (headerBytes < HEADER_BYTES || headerBytes > total || total > src.byteLength) fail('span');
  const viewportW = i32(view, 24);
  const viewportH = i32(view, 28);
  const drawableW = i32(view, 32);
  const drawableH = i32(view, 36);
  if (viewportW < 1 || viewportH < 1 || drawableW < 1 || drawableH < 1) fail('viewport');
  if (viewportW > MAX_EDGE || viewportH > MAX_EDGE || drawableW > MAX_EDGE || drawableH > MAX_EDGE) {
    fail('viewport cap');
  }
  const sx = f32(view, 40);
  const sy = f32(view, 44);
  if (!Number.isFinite(sx) || !Number.isFinite(sy) || sx <= 0 || sy <= 0) fail('scale');

  const vertexCount = u32(view, 48);
  const verticesOff = u32(view, 52);
  const indexCount = u32(view, 56);
  const indicesOff = u32(view, 60);
  const batchCount = u32(view, 64);
  const batchesOff = u32(view, 68);
  const sdfCount = u32(view, 72);
  const sdfOff = u32(view, 76);
  const blurCount = u32(view, 80);
  const blurOff = u32(view, 84);
  const texCount = u32(view, 88);
  const texOff = u32(view, 92);
  const atlasOff = u32(view, 96);
  const extCount = u32(view, 100);
  const extOff = u32(view, 104);
  if (vertexCount > 2 * 1024 * 1024 || indexCount > 4 * 1024 * 1024 || batchCount > 65536) fail('count');
  if (sdfCount > 4096 || blurCount > 256 || texCount > 64 || extCount > 64) fail('count');
  if (!sectionOk(verticesOff, vertexCount, VERTEX_BYTES, total)) fail('vertices');
  if (!sectionOk(indicesOff, indexCount, INDEX_BYTES, total)) fail('indices');
  if (!sectionOk(batchesOff, batchCount, BATCH_BYTES, total)) fail('batches');
  if (!sectionOk(sdfOff, sdfCount, SDF_BYTES, total)) fail('sdf');
  if (!sectionOk(blurOff, blurCount, BLUR_BYTES, total)) fail('blur');
  if (!sectionOk(texOff, texCount, TEXTURE_BYTES, total)) fail('textures');
  if (!sectionOk(extOff, extCount, EXT_BYTES, total)) fail('extensions');
  if (atlasOff !== 0 && !sectionOk(atlasOff, 1, ATLAS_BYTES, total)) fail('atlas');

  let atlas = null;
  if (atlasOff !== 0) {
    const w = i32(view, atlasOff);
    const h = i32(view, atlasOff + 4);
    const byteLength = u32(view, atlasOff + 44);
    if (w < 0 || h < 0 || w > MAX_EDGE || h > MAX_EDGE) fail('atlas size');
    if (byteLength !== 0 && byteLength !== w * h) fail('atlas bytes');
    atlas = { w, h, byteLength, flags: u32(view, atlasOff + 20) };
  }

  for (let i = 0; i < batchCount; i++) {
    const o = batchesOff + i * BATCH_BYTES;
    const indexOff = i32(view, o);
    const indexN = i32(view, o + 4);
    const rclip = i32(view, o + 24);
    const slot = u16(view, o + 28);
    const blurOp = view.getUint8(o + 30);
    if (indexOff < 0 || indexN < 0) fail('batch range');
    if (indexOff + indexN > indexCount) fail('batch range');
    if (rclip < -1 || (rclip >= 0 && rclip >= sdfCount)) fail('rclip');
    if (slot > texCount) fail('tex slot');
    if (blurOp > blurCount) fail('blur op');
  }

  for (let i = 0; i < blurCount; i++) {
    const op = readBlur(view, blurOff + i * BLUR_BYTES);
    if (!blurRecordOk(op, drawableW, drawableH)) fail('blur record');
  }

  for (let i = 0; i < extCount; i++) {
    const flags = u32(view, extOff + i * EXT_BYTES + 4);
    if ((flags & 1) !== 0) fail('required extension');
  }

  return {
    bytes: src,
    view,
    total,
    clear: u32(view, 20),
    viewportW,
    viewportH,
    drawableW,
    drawableH,
    vertexCount,
    verticesOff,
    indexCount,
    indicesOff,
    batchCount,
    batchesOff,
    sdfCount,
    sdfOff,
    blurCount,
    blurOff,
    atlas,
    texCount,
    texOff,
  };
}

function compile(gl, type, src) {
  const sh = gl.createShader(type);
  gl.shaderSource(sh, src);
  gl.compileShader(sh);
  if (!gl.getShaderParameter(sh, gl.COMPILE_STATUS)) {
    const log = gl.getShaderInfoLog(sh) || 'compile';
    gl.deleteShader(sh);
    fail(log);
  }
  return sh;
}

function link(gl, vertSrc, fragSrc) {
  const vs = compile(gl, gl.VERTEX_SHADER, vertSrc);
  const fs = compile(gl, gl.FRAGMENT_SHADER, fragSrc);
  const prog = gl.createProgram();
  gl.attachShader(prog, vs);
  gl.attachShader(prog, fs);
  gl.linkProgram(prog);
  gl.deleteShader(vs);
  gl.deleteShader(fs);
  if (!gl.getProgramParameter(prog, gl.LINK_STATUS)) {
    const log = gl.getProgramInfoLog(prog) || 'link';
    gl.deleteProgram(prog);
    fail(log);
  }
  return prog;
}

function tex2d(gl, target) {
  const tex = gl.createTexture();
  gl.bindTexture(gl.TEXTURE_2D, tex);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, target);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, target);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
  return tex;
}

function solidTex(gl, internal, format, type, filter, pixel) {
  const tex = tex2d(gl, filter);
  gl.texImage2D(gl.TEXTURE_2D, 0, internal, 1, 1, 0, format, type, pixel);
  return tex;
}

// ARGB8888 little-endian bytes are B,G,R,A. WebGL2 has no GL_BGRA.
function swizzleBgra(src, width, height) {
  const n = width * height;
  if (src.byteLength < n * 4) fail('texture pixels');
  const out = new Uint8Array(n * 4);
  for (let i = 0; i < n; i++) {
    const o = i * 4;
    out[o] = src[o + 2];
    out[o + 1] = src[o + 1];
    out[o + 2] = src[o];
    out[o + 3] = src[o + 3];
  }
  return out;
}

function uploadAtlas(gl, frame, atlasBytes) {
  gl.activeTexture(gl.TEXTURE0);
  const tex = tex2d(gl, gl.LINEAR);
  const rec = frame.atlas;
  if (!rec || rec.byteLength === 0) {
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.R8, 1, 1, 0, gl.RED, gl.UNSIGNED_BYTE, new Uint8Array([0]));
    return tex;
  }
  if (!(atlasBytes instanceof Uint8Array) || atlasBytes.byteLength !== rec.byteLength) fail('atlas pixels');
  gl.pixelStorei(gl.UNPACK_ALIGNMENT, 1);
  gl.texImage2D(gl.TEXTURE_2D, 0, gl.R8, rec.w, rec.h, 0, gl.RED, gl.UNSIGNED_BYTE, atlasBytes);
  return tex;
}

function uploadImages(gl, frame, textures) {
  const bySlot = new Map();
  const list = textures || [];
  for (let i = 0; i < list.length; i++) {
    const t = list[i];
    const slot = t.slot | 0;
    if (slot < 1 || slot > frame.texCount) fail('texture slot');
    if ((t.w | 0) < 1 || (t.h | 0) < 1 || (t.w | 0) > MAX_EDGE || (t.h | 0) > MAX_EDGE) fail('texture size');
    const argb = t.argb instanceof Uint8Array ? t.argb : new Uint8Array(t.argb);
    bySlot.set(slot, { w: t.w | 0, h: t.h | 0, rgba: swizzleBgra(argb, t.w | 0, t.h | 0) });
  }
  const ids = new Array(frame.texCount + 1);
  gl.activeTexture(gl.TEXTURE1);
  ids[0] = solidTex(gl, gl.RGBA8, gl.RGBA, gl.UNSIGNED_BYTE, gl.NEAREST, new Uint8Array([255, 255, 255, 255]));
  gl.pixelStorei(gl.UNPACK_ALIGNMENT, 4);
  for (let slot = 1; slot <= frame.texCount; slot++) {
    const recOff = frame.texOff + (slot - 1) * TEXTURE_BYTES;
    const w = i32(frame.view, recOff + 20);
    const h = i32(frame.view, recOff + 24);
    const flags = u16(frame.view, recOff + 18);
    const got = bySlot.get(slot);
    let tex;
    if ((flags & 4) !== 0 || w < 1 || h < 1 || !got) {
      tex = solidTex(gl, gl.RGBA8, gl.RGBA, gl.UNSIGNED_BYTE, gl.NEAREST, new Uint8Array([0, 0, 0, 0]));
    } else {
      if (got.w !== w || got.h !== h) fail('texture size');
      tex = tex2d(gl, gl.NEAREST);
      gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, w, h, 0, gl.RGBA, gl.UNSIGNED_BYTE, got.rgba);
    }
    ids[slot] = tex;
  }
  return ids;
}

function makeTargets(gl, w, h) {
  const samples = Math.min(4, gl.getParameter(gl.MAX_SAMPLES) | 0);
  const resolve = gl.createFramebuffer();
  const color = gl.createRenderbuffer();
  gl.bindFramebuffer(gl.FRAMEBUFFER, resolve);
  gl.bindRenderbuffer(gl.RENDERBUFFER, color);
  gl.renderbufferStorage(gl.RENDERBUFFER, gl.RGBA8, w, h);
  gl.framebufferRenderbuffer(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.RENDERBUFFER, color);
  if (gl.checkFramebufferStatus(gl.FRAMEBUFFER) !== gl.FRAMEBUFFER_COMPLETE) fail('resolve fbo');

  if (samples < 2) {
    return { draw: resolve, resolve, samples: 1 };
  }
  const draw = gl.createFramebuffer();
  const ms = gl.createRenderbuffer();
  gl.bindFramebuffer(gl.FRAMEBUFFER, draw);
  gl.bindRenderbuffer(gl.RENDERBUFFER, ms);
  gl.renderbufferStorageMultisample(gl.RENDERBUFFER, samples, gl.RGBA8, w, h);
  gl.framebufferRenderbuffer(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.RENDERBUFFER, ms);
  if (gl.checkFramebufferStatus(gl.FRAMEBUFFER) !== gl.FRAMEBUFFER_COMPLETE) fail('msaa fbo');
  return { draw, resolve, samples };
}

function readTop(gl, fbo, w, h) {
  gl.bindFramebuffer(gl.FRAMEBUFFER, fbo);
  gl.pixelStorei(gl.PACK_ALIGNMENT, 1);
  const raw = new Uint8Array(w * h * 4);
  gl.readPixels(0, 0, w, h, gl.RGBA, gl.UNSIGNED_BYTE, raw);
  const out = new Uint8Array(raw.length);
  const stride = w * 4;
  for (let y = 0; y < h; y++) {
    out.set(raw.subarray((h - 1 - y) * stride, (h - y) * stride), y * stride);
  }
  return out;
}

function readBlur(view, off) {
  return {
    x0: f32(view, off),
    y0: f32(view, off + 4),
    x1: f32(view, off + 8),
    y1: f32(view, off + 12),
    radius: f32(view, off + 16),
    offset: f32(view, off + 20),
    levels: i32(view, off + 24),
    passes: i32(view, off + 28),
    margin: i32(view, off + 32),
    reuse: i32(view, off + 36),
    px0: i32(view, off + 40),
    py0: i32(view, off + 44),
    px1: i32(view, off + 48),
    py1: i32(view, off + 52),
    bx0: i32(view, off + 56),
    by0: i32(view, off + 60),
    bx1: i32(view, off + 64),
    by1: i32(view, off + 68),
  };
}

function blurRecordOk(op, dw, dh) {
  const nums = [op.x0, op.y0, op.x1, op.y1, op.radius, op.offset];
  for (let i = 0; i < nums.length; i++) {
    if (!Number.isFinite(nums[i])) return false;
  }
  if (op.levels < 0 || op.levels > BLUR_MAX_LEVELS) return false;
  if (op.passes !== op.levels * 2) return false;
  if (op.margin < 0 || op.margin > MAX_EDGE) return false;
  if (op.reuse < 0) return false;
  if (op.offset < 0 || op.offset > 8) return false;
  const xs = [op.px0, op.px1, op.bx0, op.bx1];
  const ys = [op.py0, op.py1, op.by0, op.by1];
  for (let i = 0; i < xs.length; i++) {
    if (xs[i] < 0 || xs[i] > dw) return false;
    if (ys[i] < 0 || ys[i] > dh) return false;
  }
  if (op.px0 > op.px1 || op.py0 > op.py1) return false;
  if (op.bx0 > op.bx1 || op.by0 > op.by1) return false;
  return true;
}

function addF32(a, b) {
  return Math.fround(Math.fround(a) + Math.fround(b));
}
function mulF32(a, b) {
  return Math.fround(Math.fround(a) * Math.fround(b));
}
function divF32(a, b) {
  return Math.fround(Math.fround(a) / Math.fround(b));
}
function reachDown(offset, level) {
  return Math.ceil(mulF32(addF32(offset, 3), 1 << level));
}
function reachUp(offset, level) {
  return Math.ceil(mulF32(addF32(offset, 3), 1 << (level + 1)));
}
function clampInt(v, lo, hi) {
  return v < lo ? lo : (v > hi ? hi : v);
}

// Scissor of one pyramid level. Matches Strata _blur_level_box.
function levelBox(px0, py0, px1, py1, margin, dw, dh, lw, lh) {
  const bx0 = Math.max(px0 - margin, 0);
  const by0 = Math.max(py0 - margin, 0);
  const bx1 = Math.min(px1 + margin, dw);
  const by1 = Math.min(py1 + margin, dh);
  const sx = divF32(lw, Math.max(dw, 1));
  const sy = divF32(lh, Math.max(dh, 1));
  const x0 = clampInt(Math.floor(mulF32(bx0, sx)), 0, lw);
  const y0 = clampInt(Math.floor(mulF32(by0, sy)), 0, lh);
  const x1 = clampInt(Math.ceil(mulF32(bx1, sx)), x0, lw);
  const y1 = clampInt(Math.ceil(mulF32(by1, sy)), y0, lh);
  return [x0, y0, x1, y1];
}

function glassDims(dw, dh) {
  const ws = [Math.max(dw | 0, 1)];
  const hs = [Math.max(dh | 0, 1)];
  for (let i = 0; i < BLUR_MAX_LEVELS; i++) {
    ws.push(Math.max(Math.ceil(ws[i] / 2), 1));
    hs.push(Math.max(Math.ceil(hs[i] / 2), 1));
  }
  return { ws, hs };
}

function makePyramid(gl, dw, dh) {
  const dims = glassDims(dw, dh);
  const levels = [];
  gl.pixelStorei(gl.UNPACK_ALIGNMENT, 4);
  for (let i = 0; i < dims.ws.length; i++) {
    const w = dims.ws[i];
    const h = dims.hs[i];
    const tex = tex2d(gl, gl.LINEAR);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, w, h, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
    const fbo = gl.createFramebuffer();
    gl.bindFramebuffer(gl.FRAMEBUFFER, fbo);
    gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, tex, 0);
    if (gl.checkFramebufferStatus(gl.FRAMEBUFFER) !== gl.FRAMEBUFFER_COMPLETE) fail('kawase fbo');
    gl.viewport(0, 0, w, h);
    gl.disable(gl.SCISSOR_TEST);
    gl.clearColor(0, 0, 0, 0);
    gl.clear(gl.COLOR_BUFFER_BIT);
    levels.push({ tex, fbo, w, h });
  }
  gl.bindTexture(gl.TEXTURE_2D, null);
  gl.bindFramebuffer(gl.FRAMEBUFFER, null);
  return levels;
}

function shaderOk(src, label) {
  if (typeof src !== 'string' || src.length < 16) fail(label);
  if (!src.startsWith('#version 300 es')) fail(label + ' version');
}

// Compile once. Sized targets wait for the first frame so a scroll reuses them.
export function createSession(gl, assets) {
  if (!gl) fail('webgl2');
  if (!assets || assets.validated !== true) fail('not validated');
  shaderOk(assets.vert, 'shader source');
  shaderOk(assets.frag, 'shader source');
  shaderOk(assets.kawaseVert, 'kawase shader');
  shaderOk(assets.kawaseFrag, 'kawase shader');
  const prog = link(gl, assets.vert, assets.frag);
  const kawase = link(gl, assets.kawaseVert, assets.kawaseFrag);
  const loc = (name) => gl.getUniformLocation(prog, name);
  const vao = gl.createVertexArray();
  const vbo = gl.createBuffer();
  const ebo = gl.createBuffer();
  gl.bindVertexArray(vao);
  gl.bindBuffer(gl.ARRAY_BUFFER, vbo);
  gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, ebo);
  gl.enableVertexAttribArray(0);
  gl.vertexAttribPointer(0, 2, gl.FLOAT, false, VERTEX_BYTES, 0);
  gl.enableVertexAttribArray(1);
  gl.vertexAttribPointer(1, 2, gl.FLOAT, false, VERTEX_BYTES, 8);
  gl.enableVertexAttribArray(2);
  gl.vertexAttribPointer(2, 4, gl.UNSIGNED_BYTE, true, VERTEX_BYTES, 16);
  gl.enableVertexAttribArray(3);
  gl.vertexAttribPointer(3, 1, gl.FLOAT, false, VERTEX_BYTES, 20);
  gl.bindVertexArray(null);
  return {
    gl,
    assets,
    prog,
    kawase,
    ku: {
      src: gl.getUniformLocation(kawase, 'uSrc'),
      half: gl.getUniformLocation(kawase, 'uHalfPixel'),
      offset: gl.getUniformLocation(kawase, 'uOffset'),
      dir: gl.getUniformLocation(kawase, 'uPassDir'),
    },
    uViewport: loc('uViewport'),
    uReady: loc('uBackdropReady'),
    uClip: loc('uRClipParam'),
    vao,
    vbo,
    ebo,
    kawaseVao: gl.createVertexArray(),
    targets: null,
    pyramid: null,
    w: 0,
    h: 0,
    atlas: null,
    sdf: null,
    sdfFloats: new Float32Array(SDF_TEX_W * SDF_TEX_H * 4),
    images: null,
    imageCount: -1,
    black: null,
  };
}

function ensureTargets(session, w, h) {
  if (session.targets && session.w === w && session.h === h) return;
  const gl = session.gl;
  session.targets = makeTargets(gl, w, h);
  session.pyramid = makePyramid(gl, w, h);
  session.w = w;
  session.h = h;
}

function ensureFixedTextures(session, frame) {
  const gl = session.gl;
  if (!session.atlas) session.atlas = uploadAtlas(gl, frame, session.assets.atlas);
  if (!session.sdf) {
    gl.activeTexture(gl.TEXTURE2);
    session.sdf = tex2d(gl, gl.NEAREST);
  }
  if (!session.black) {
    gl.activeTexture(gl.TEXTURE3);
    session.black = solidTex(gl, gl.RGBA8, gl.RGBA, gl.UNSIGNED_BYTE, gl.LINEAR, new Uint8Array([0, 0, 0, 255]));
  }
  if (session.imageCount !== frame.texCount) {
    session.images = uploadImages(gl, frame, session.assets.textures);
    session.imageCount = frame.texCount;
  }
}

function uploadSdfInto(gl, tex, frame, floats) {
  gl.activeTexture(gl.TEXTURE2);
  gl.bindTexture(gl.TEXTURE_2D, tex);
  floats.fill(0);
  const n = frame.sdfCount | 0;
  if (n > 0) {
    const src = new Uint8Array(frame.bytes.buffer, frame.bytes.byteOffset + frame.sdfOff, n * SDF_BYTES);
    const packed = new Float32Array(src.buffer, src.byteOffset, n * 12);
    const cols = SDF_ROW;
    const rows = Math.min(Math.ceil(n / cols), SDF_TEX_H);
    const width = n <= cols ? n * 3 : SDF_TEX_W;
    for (let y = 0; y < rows; y++) {
      const rowFloats = width * 4;
      const from = y * rowFloats;
      const dst = y * SDF_TEX_W * 4;
      const ncopy = Math.min(rowFloats, packed.length - from);
      if (ncopy > 0) floats.set(packed.subarray(from, from + ncopy), dst);
    }
  }
  gl.pixelStorei(gl.UNPACK_ALIGNMENT, 4);
  gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA32F, SDF_TEX_W, SDF_TEX_H, 0, gl.RGBA, gl.FLOAT, floats);
}

// One Dual Kawase op. Level 0 receives the blit. N down samples then N up
// samples land back on level 0, which the main shader reads as uBackdrop.
function runBlur(gl, session, op) {
  const dw = session.w;
  const dh = session.h;
  if (op.px0 >= op.px1 || op.py0 >= op.py1) return false;
  if (op.bx0 >= op.bx1 || op.by0 >= op.by1) return false;
  const pool = session.pyramid;
  gl.disable(gl.BLEND);
  gl.disable(gl.SCISSOR_TEST);
  gl.activeTexture(gl.TEXTURE3);
  gl.bindTexture(gl.TEXTURE_2D, null);
  gl.bindFramebuffer(gl.READ_FRAMEBUFFER, session.targets.draw);
  gl.bindFramebuffer(gl.DRAW_FRAMEBUFFER, pool[0].fbo);
  gl.blitFramebuffer(op.bx0, op.by0, op.bx1, op.by1, op.bx0, op.by0, op.bx1, op.by1, gl.COLOR_BUFFER_BIT, gl.NEAREST);

  const n = Math.min(op.levels, BLUR_MAX_LEVELS);
  if (n > 0) {
    gl.useProgram(session.kawase);
    gl.bindVertexArray(session.kawaseVao);
    gl.uniform1i(session.ku.src, 3);
    gl.activeTexture(gl.TEXTURE3);
    gl.enable(gl.SCISSOR_TEST);
    let margin = op.margin;
    const offset = op.offset;
    for (let k = 0; k < n; k++) {
      margin = Math.max(margin - reachDown(offset, k), 2);
      const src = pool[k];
      const dst = pool[k + 1];
      gl.bindFramebuffer(gl.DRAW_FRAMEBUFFER, dst.fbo);
      gl.viewport(0, 0, dst.w, dst.h);
      const box = levelBox(op.px0, op.py0, op.px1, op.py1, margin, dw, dh, dst.w, dst.h);
      const bw = box[2] - box[0];
      const bh = box[3] - box[1];
      if (bw > 0 && bh > 0) {
        gl.scissor(box[0], box[1], bw, bh);
        gl.bindTexture(gl.TEXTURE_2D, src.tex);
        gl.uniform2f(session.ku.half, divF32(1, src.w), divF32(1, src.h));
        gl.uniform1f(session.ku.offset, offset);
        gl.uniform1i(session.ku.dir, 0);
        gl.drawArrays(gl.TRIANGLES, 0, 3);
      }
    }
    for (let k = n; k >= 1; k--) {
      margin = Math.max(margin - reachUp(offset, k - 1), 2);
      const src = pool[k];
      const dst = pool[k - 1];
      gl.bindFramebuffer(gl.DRAW_FRAMEBUFFER, dst.fbo);
      gl.viewport(0, 0, dst.w, dst.h);
      const box = levelBox(op.px0, op.py0, op.px1, op.py1, margin, dw, dh, dst.w, dst.h);
      const bw = box[2] - box[0];
      const bh = box[3] - box[1];
      if (bw > 0 && bh > 0) {
        gl.scissor(box[0], box[1], bw, bh);
        gl.bindTexture(gl.TEXTURE_2D, src.tex);
        gl.uniform2f(session.ku.half, divF32(0.5, src.w), divF32(0.5, src.h));
        gl.uniform1f(session.ku.offset, offset);
        gl.uniform1i(session.ku.dir, 1);
        gl.drawArrays(gl.TRIANGLES, 0, 3);
      }
    }
  }

  gl.bindFramebuffer(gl.FRAMEBUFFER, session.targets.draw);
  gl.useProgram(session.prog);
  gl.bindVertexArray(session.vao);
  gl.viewport(0, 0, dw, dh);
  gl.activeTexture(gl.TEXTURE3);
  gl.bindTexture(gl.TEXTURE_2D, pool[0].tex);
  gl.activeTexture(gl.TEXTURE2);
  gl.bindTexture(gl.TEXTURE_2D, session.sdf);
  gl.activeTexture(gl.TEXTURE0);
  gl.bindTexture(gl.TEXTURE_2D, session.atlas);
  gl.enable(gl.BLEND);
  gl.blendFunc(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA);
  gl.disable(gl.SCISSOR_TEST);
  return true;
}

// Draw one validated frame on a session. readback copies the resolved image.
// Without readback the call still gl.finish-es so a timer includes the GPU.
export function drawSession(session, bytes, opts) {
  const gl = session.gl;
  const frame = validateSgcb(bytes);
  const readback = !opts || opts.readback !== false;
  ensureTargets(session, frame.drawableW, frame.drawableH);
  ensureFixedTextures(session, frame);
  const w = frame.drawableW;
  const h = frame.drawableH;

  gl.bindVertexArray(session.vao);
  gl.bindBuffer(gl.ARRAY_BUFFER, session.vbo);
  if (frame.vertexCount > 0) {
    gl.bufferData(gl.ARRAY_BUFFER, frame.bytes.subarray(frame.verticesOff, frame.verticesOff + frame.vertexCount * VERTEX_BYTES), gl.DYNAMIC_DRAW);
  } else {
    gl.bufferData(gl.ARRAY_BUFFER, new Uint8Array(0), gl.DYNAMIC_DRAW);
  }
  gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, session.ebo);
  if (frame.indexCount > 0) {
    gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, frame.bytes.subarray(frame.indicesOff, frame.indicesOff + frame.indexCount * INDEX_BYTES), gl.DYNAMIC_DRAW);
  } else {
    gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, new Uint8Array(0), gl.DYNAMIC_DRAW);
  }
  uploadSdfInto(gl, session.sdf, frame, session.sdfFloats);

  gl.bindFramebuffer(gl.FRAMEBUFFER, session.targets.draw);
  gl.viewport(0, 0, w, h);
  gl.disable(gl.SCISSOR_TEST);
  gl.disable(gl.DEPTH_TEST);
  gl.disable(gl.CULL_FACE);
  gl.enable(gl.BLEND);
  gl.blendFunc(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA);
  const argb = frame.clear;
  gl.clearColor(((argb >>> 16) & 255) / 255, ((argb >>> 8) & 255) / 255, (argb & 255) / 255, 1);
  gl.clear(gl.COLOR_BUFFER_BIT);

  gl.useProgram(session.prog);
  gl.uniform2f(session.uViewport, frame.viewportW, frame.viewportH);
  gl.uniform1i(gl.getUniformLocation(session.prog, 'uAtlas'), 0);
  gl.uniform1i(gl.getUniformLocation(session.prog, 'uImage'), 1);
  gl.uniform1i(gl.getUniformLocation(session.prog, 'uSdfParams'), 2);
  gl.uniform1i(gl.getUniformLocation(session.prog, 'uBackdrop'), 3);
  gl.uniform1i(session.uReady, 0);
  gl.uniform1i(session.uClip, -1);
  gl.activeTexture(gl.TEXTURE0);
  gl.bindTexture(gl.TEXTURE_2D, session.atlas);
  gl.activeTexture(gl.TEXTURE2);
  gl.bindTexture(gl.TEXTURE_2D, session.sdf);
  gl.activeTexture(gl.TEXTURE3);
  gl.bindTexture(gl.TEXTURE_2D, session.black);

  let lastSlot = -1;
  let lastClip = -2;
  let skippedBlur = 0;
  let blurBatches = 0;
  const view = frame.view;
  for (let i = 0; i < frame.batchCount; i++) {
    const o = frame.batchesOff + i * BATCH_BYTES;
    const indexOff = i32(view, o);
    const indexN = i32(view, o + 4);
    if (indexN <= 0) continue;
    const flags = view.getUint8(o + 31);
    const slot = u16(view, o + 28);
    const blurOp = view.getUint8(o + 30);
    const rclip = i32(view, o + 24);
    if (slot !== lastSlot) {
      gl.activeTexture(gl.TEXTURE1);
      const img = slot === 0 ? (session.images[0] || session.images[1]) : session.images[slot];
      if (img) gl.bindTexture(gl.TEXTURE_2D, img);
      lastSlot = slot;
    }
    if (blurOp !== 0) {
      const op = readBlur(view, frame.blurOff + (blurOp - 1) * BLUR_BYTES);
      const ok = runBlur(gl, session, op);
      gl.useProgram(session.prog);
      gl.uniform1i(session.uReady, ok ? 1 : 0);
      if (!ok) {
        gl.activeTexture(gl.TEXTURE3);
        gl.bindTexture(gl.TEXTURE_2D, session.black);
        skippedBlur += 1;
      } else {
        blurBatches += 1;
      }
    }
    if (rclip !== lastClip) {
      gl.uniform1i(session.uClip, rclip);
      lastClip = rclip;
    }
    if ((flags & 1) !== 0) {
      const cw = i32(view, o + 40);
      const ch = i32(view, o + 44);
      if (cw <= 0 || ch <= 0) continue;
      gl.enable(gl.SCISSOR_TEST);
      gl.scissor(i32(view, o + 32), i32(view, o + 36), cw, ch);
    } else {
      gl.disable(gl.SCISSOR_TEST);
    }
    gl.drawElements(gl.TRIANGLES, indexN, gl.UNSIGNED_INT, indexOff * INDEX_BYTES);
  }
  gl.useProgram(session.prog);
  gl.uniform1i(session.uReady, 0);
  gl.uniform1i(session.uClip, -1);
  gl.disable(gl.SCISSOR_TEST);

  if (session.targets.draw !== session.targets.resolve) {
    gl.bindFramebuffer(gl.READ_FRAMEBUFFER, session.targets.draw);
    gl.bindFramebuffer(gl.DRAW_FRAMEBUFFER, session.targets.resolve);
    gl.blitFramebuffer(0, 0, w, h, 0, 0, w, h, gl.COLOR_BUFFER_BIT, gl.NEAREST);
  }
  // The live host shows this frame. The SSIM and scroll timers leave it off
  // so they still measure the offscreen draw only.
  if (opts && opts.present === true) {
    gl.bindFramebuffer(gl.READ_FRAMEBUFFER, session.targets.resolve);
    gl.bindFramebuffer(gl.DRAW_FRAMEBUFFER, null);
    gl.blitFramebuffer(0, 0, w, h, 0, 0, w, h, gl.COLOR_BUFFER_BIT, gl.NEAREST);
    gl.bindFramebuffer(gl.FRAMEBUFFER, null);
  }
  if (!readback) gl.finish();
  const rgba = readback ? readTop(gl, session.targets.resolve, w, h) : null;
  const glErr = gl.getError();
  if (glErr !== gl.NO_ERROR) fail('draw ' + glErr.toString(16));
  return {
    rgba,
    width: w,
    height: h,
    samples: session.targets.samples,
    skippedBlur,
    blurBatches,
  };
}

// One-shot draw. `assets.validated` must be true, which the Julia publisher
// sets only after gpu_validate_buffer returns true.
export function executeSgcb(gl, bytes, assets) {
  const session = createSession(gl, assets);
  return drawSession(session, bytes, { readback: true });
}
