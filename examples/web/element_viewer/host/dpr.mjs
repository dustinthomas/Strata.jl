// DPR and resize for the web host. make_site.sh inlines this ahead of host.js.
// The canvas CSS box is the logical page. The bitmap is that box times DPR.
// Pointers are bitmap pixels. Julia divides them back to logical units.

export function readDpr(value) {
  const d = Number(value);
  if (!Number.isFinite(d) || d <= 0) return 0;
  return d;
}

// The lower non-negative sample wins. A missing sample does not count.
export function betterFrameMs(samples) {
  let best = null;
  for (const n of samples) {
    if (typeof n !== 'number' || !Number.isFinite(n) || n < 0) continue;
    if (best === null || n < best) best = n;
  }
  return best;
}

export function unpackPhys(packed) {
  const p = packed | 0;
  if (p <= 0) return null;
  return { w: (p >>> 16) & 0xffff, h: p & 0xffff };
}

export function bitmapPoint(clientX, clientY, rect, bitmapW, bitmapH) {
  if (!rect || !(rect.width > 0) || !(rect.height > 0)) return [0, 0];
  if (!(bitmapW > 0) || !(bitmapH > 0)) return [0, 0];
  const x = clientX - rect.left;
  const y = clientY - rect.top;
  if (!Number.isFinite(x) || !Number.isFinite(y)) return [0, 0];
  return [x * (bitmapW / rect.width), y * (bitmapH / rect.height)];
}

export function installDpr(host) {
  const size = host.size;
  let applying = false;
  let queued = false;
  function measure() {
    const r = host.cv.getBoundingClientRect();
    let cssW = Math.round(r.width);
    let cssH = Math.round(r.height);
    if (!(cssW > 0) || !(cssH > 0)) {
      cssW = size.cssW;
      cssH = size.cssH;
    }
    return { cssW, cssH, dpr: readDpr(window.devicePixelRatio) };
  }
  function apply(kick) {
    if (applying) return;
    if (host.painting && host.painting()) {
      if (!queued) {
        queued = true;
        requestAnimationFrame(() => { queued = false; apply(true); });
      }
      return;
    }
    const fn = host.ex && host.ex.web_resize;
    if (typeof fn !== 'function') return;
    const m = measure();
    if (!(m.dpr > 0) || !(m.cssW > 0) || !(m.cssH > 0)) return;
    applying = true;
    try {
      const phys = unpackPhys(fn(host.st, m.cssW | 0, m.cssH | 0, m.dpr) | 0);
      if (!phys) return;
      const changed = phys.w !== size.physW || phys.h !== size.physH ||
        m.cssW !== size.cssW || m.cssH !== size.cssH || m.dpr !== size.dpr;
      size.cssW = m.cssW;
      size.cssH = m.cssH;
      size.dpr = m.dpr;
      size.physW = phys.w;
      size.physH = phys.h;
      const cv = host.cv;
      if (cv.width !== phys.w) cv.width = phys.w;
      if (cv.height !== phys.h) cv.height = phys.h;
      const glcv = host.glcv;
      if (glcv) {
        if (glcv.width !== phys.w) glcv.width = phys.w;
        if (glcv.height !== phys.h) glcv.height = phys.h;
      }
      if (!changed) return;
      if (host.invalidate) host.invalidate();
      if (kick && host.noteResize) host.noteResize();
      if (kick && host.kick) host.kick(true);
    } finally {
      applying = false;
    }
  }
  function armResolution() {
    if (typeof window.matchMedia !== 'function') return;
    const q = window.matchMedia('(resolution: ' + window.devicePixelRatio + 'dppx)');
    const on = () => {
      q.removeEventListener('change', on);
      apply(true);
      armResolution();
    };
    q.addEventListener('change', on);
  }
  if (typeof ResizeObserver === 'function') {
    const ro = new ResizeObserver(() => apply(true));
    ro.observe(host.cv);
  } else {
    window.addEventListener('resize', () => apply(true));
  }
  // Chrome does not fire a resolution media query for every devicePixelRatio
  // change. This check stays off the frame and ignores a stable ratio.
  setInterval(() => {
    const dpr = readDpr(window.devicePixelRatio);
    if (dpr > 0 && dpr !== size.dpr) apply(true);
  }, 50);
  armResolution();
  apply(false);
}
