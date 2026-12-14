// Blob download and window.print. Julia owns the bytes. This module only
// checks the name and starts the browser save. make_site.sh inlines
// `export function` only.
const BODY_CAP = 8 * 1024 * 1024;

export function safeDownloadName(name) {
  if (typeof name !== 'string') return '';
  const n = name.length;
  if (n < 1 || n > 64) return '';
  if (name.charCodeAt(0) === 46) return '';
  let dot = false;
  let prevDot = false;
  for (let i = 0; i < n; i++) {
    const c = name.charCodeAt(i);
    const ok = (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) ||
      c === 46 || c === 95 || c === 45;
    if (!ok) return '';
    if (c === 46) {
      if (prevDot) return '';
      dot = true;
      prevDot = true;
    } else {
      prevDot = false;
    }
  }
  return dot ? name : '';
}

export function planDelivery(kind, name, len) {
  const k = kind | 0;
  if (k !== 1 && k !== 2) return null;
  if (typeof name !== 'string' || name.indexOf('/') >= 0 || name.indexOf('\\') >= 0) return null;
  const safe = safeDownloadName(name);
  if (!safe) return null;
  if (typeof len !== 'number' || !Number.isFinite(len)) return null;
  const n = len | 0;
  if (n < 0 || n > BODY_CAP || n !== len) return null;
  let type = 'application/octet-stream';
  const lower = safe.toLowerCase();
  if (lower.endsWith('.pdf')) type = 'application/pdf';
  else if (lower.endsWith('.csv') || lower.endsWith('.zpl')) type = 'text/plain';
  return { kind: k, name: safe, len: n, type, print: k === 2 };
}

function readName(mem, ptr, len) {
  const n = len | 0;
  const p = ptr | 0;
  if (n < 0 || p < 0 || p + n > mem.byteLength) return '';
  const bytes = new Uint8Array(mem, p, n);
  let text = '';
  for (let i = 0; i < n; i++) text += String.fromCharCode(bytes[i]);
  return text;
}

export function createDownloadBridge(opts) {
  const memory = opts.memory;
  const doc = opts.doc;
  const root = opts.root || (typeof window !== 'undefined' ? window : undefined);

  function fui_download(kind, ptr, len, namePtr, nameLen) {
    try {
      const mem = memory();
      if (!mem) return 0;
      const name = readName(mem, namePtr, nameLen);
      const plan = planDelivery(kind, name, len | 0);
      if (!plan) return 0;
      const start = ptr | 0;
      const n = plan.len;
      if (start < 0 || start + n > mem.byteLength) return 0;
      const copy = new Uint8Array(n);
      if (n > 0) copy.set(new Uint8Array(mem, start, n));
      if (root) {
        if (!Array.isArray(root.__downloads)) root.__downloads = [];
        root.__downloads.push({ name: plan.name, size: n, type: plan.type, print: plan.print });
      }
      if (doc && typeof URL !== 'undefined' && typeof URL.createObjectURL === 'function') {
        const blob = new Blob([copy], { type: plan.type });
        const url = URL.createObjectURL(blob);
        const a = doc.createElement('a');
        a.href = url;
        a.download = plan.name;
        a.rel = 'noopener';
        if (doc.body) doc.body.appendChild(a);
        a.click();
        if (a.parentNode) a.parentNode.removeChild(a);
        setTimeout(() => {
          try { URL.revokeObjectURL(url); } catch (err) { /* leave the page up */ }
        }, 1000);
      }
      if (plan.print) {
        try {
          const win = doc && doc.defaultView ? doc.defaultView : root;
          if (win && typeof win.print === 'function') win.print();
        } catch (err) { /* a blocked dialog still leaves the file saved */ }
      }
      return n;
    } catch (err) {
      return 0;
    }
  }

  return { fui_download };
}
