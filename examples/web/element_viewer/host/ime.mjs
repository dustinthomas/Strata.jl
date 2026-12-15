// Hidden textarea sink. Committed UTF-8 and IME preedit become ring events.
// The visible caret, underline, and text stay on the Strata canvas.
// make_site.sh strips the export keyword when it inlines this file.

export const MOD_SHIFT = 0x0003;
export const MOD_CTRL = 0x00c0;
export const MOD_ALT = 0x0300;
export const KEY_A = 97;
export const KEY_C = 99;
export const KEY_V = 118;
export const KEY_X = 120;

export function modsOf(e) {
  let m = 0;
  if (e && e.shiftKey) m |= MOD_SHIFT;
  if (e && (e.ctrlKey || e.metaKey)) m |= MOD_CTRL;
  if (e && e.altKey) m |= MOD_ALT;
  return m;
}

// Split UTF-8 on codepoint boundaries, at most 8 bytes each.
export function chunkUtf8(bytes) {
  const out = [];
  const n = bytes ? bytes.length : 0;
  let i = 0;
  while (i < n) {
    let j = i + 8;
    if (j > n) j = n;
    while (j > i && j < n && (bytes[j] & 0xc0) === 0x80) j--;
    if (j === i) j = Math.min(i + 1, n);
    const b = [0, 0, 0, 0, 0, 0, 0, 0];
    const len = j - i;
    for (let k = 0; k < len; k++) b[k] = bytes[i + k];
    out.push({ b, n: len });
    i = j;
  }
  return out;
}

export function utf8Offset(text, utf16Index) {
  if (!text || utf16Index <= 0) return 0;
  const end = utf16Index >= text.length ? text.length : utf16Index;
  return new TextEncoder().encode(text.slice(0, end)).length;
}

export function queueUtf8(q, text) {
  const bytes = new TextEncoder().encode(text || '');
  const chunks = chunkUtf8(bytes);
  for (let i = 0; i < chunks.length; i++) {
    const c = chunks[i];
    q.push({ k: 'utf8', b: c.b, n: c.n });
  }
  return bytes.length;
}

export function queueEdit(q, text, caret, sel) {
  const bytes = new TextEncoder().encode(text || '');
  const c = caret > 0 ? (caret | 0) : 0;
  const s = sel > 0 ? (sel | 0) : 0;
  if (bytes.length === 0) {
    q.push({ k: 'edit', b: [0, 0, 0, 0, 0, 0, 0, 0], n: 0, caret: 0, sel: 0 });
    return 0;
  }
  const chunks = chunkUtf8(bytes);
  for (let i = 0; i < chunks.length; i++) {
    const part = chunks[i];
    q.push({ k: 'edit', b: part.b, n: part.n, caret: c, sel: s });
  }
  return bytes.length;
}

// selectionStart is a UTF-16 index. When the textarea does not hold the
// composition string (a synthetic event), the caret sits at the end.
export function compositionRange(value, data, start, end) {
  const text = data || '';
  const held = value || '';
  if (text.length > 0 && held === text) {
    const a = start > 0 ? start : 0;
    const b = end > 0 ? end : 0;
    const c0 = Math.min(a, b);
    const c1 = Math.max(a, b);
    const caret = utf8Offset(text, c0);
    return { caret, sel: utf8Offset(text, c1) - caret };
  }
  return { caret: utf8Offset(text, text.length), sel: 0 };
}

export function placeIme(ta, cv, size, caret) {
  if (!ta || !cv || !cv.getBoundingClientRect) return;
  const box = cv.getBoundingClientRect();
  const cssW = size && size.cssW > 0 ? size.cssW : 1;
  const cssH = size && size.cssH > 0 ? size.cssH : 1;
  const sx = box.width / cssW;
  const sy = box.height / cssH;
  let x = 0;
  let y = 0;
  let w = 2;
  let h = 16;
  if (caret && caret.on) {
    x = (caret.x || 0) * sx;
    y = (caret.y || 0) * sy;
    w = Math.max((caret.w || 0) * sx, 2);
    h = Math.max((caret.h || 0) * sy, 2);
  }
  ta.style.left = (box.left + x) + 'px';
  ta.style.top = (box.top + y) + 'px';
  ta.style.width = w + 'px';
  ta.style.height = h + 'px';
}

// bus.text(string), bus.edit(string, caretByte, selByte), bus.kick().
// A commit from compositionend suppresses the input event that follows it.
export function bindIme(ta, bus) {
  let composing = false;
  let skipCommit = false;
  function suppressCommit() {
    skipCommit = true;
    queueMicrotask(() => {
      skipCommit = false;
      ta.value = '';
    });
  }
  ta.addEventListener('compositionstart', () => {
    composing = true;
    bus.kick();
  });
  ta.addEventListener('compositionupdate', (e) => {
    composing = true;
    const data = (e && e.data) || '';
    const range = compositionRange(ta.value, data, ta.selectionStart, ta.selectionEnd);
    bus.edit(data, range.caret, range.sel);
    bus.kick();
  });
  ta.addEventListener('compositionend', (e) => {
    composing = false;
    const data = (e && e.data) || '';
    bus.edit('', 0, 0);
    if (data) bus.text(data);
    suppressCommit();
    ta.value = '';
    bus.kick();
  });
  ta.addEventListener('beforeinput', (e) => {
    if (!e || composing || e.isComposing || skipCommit) return;
    const t = e.inputType;
    if (t !== 'insertText' && t !== 'insertFromPaste' && t !== 'insertReplacementText') return;
    if (typeof e.data !== 'string' || e.data.length === 0) return;
    bus.text(e.data);
    suppressCommit();
    if (e.cancelable && e.preventDefault) e.preventDefault();
    bus.kick();
  });
  ta.addEventListener('input', () => {
    if (composing || skipCommit) return;
    if (!ta.value) return;
    bus.text(ta.value);
    ta.value = '';
    bus.kick();
  });
}
