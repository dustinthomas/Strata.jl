// Prefs-only localStorage bridge. The key is fixed here so Julia cannot
// ask for `token` or `user`. make_site.sh inlines `export function` only.
const PREF_KEY = 'fui-prefs';
const PREF_MAX = 256;

export function classifyPref(value, cap) {
  if (value == null) return -1;
  const text = String(value);
  const limit = cap | 0;
  if (limit < 0) return -1;
  if (text.length > limit) return -2;
  for (let i = 0; i < text.length; i++) {
    if (text.charCodeAt(i) > 255) return -3;
  }
  return text.length;
}

export function createPrefsBridge(opts) {
  const memory = opts.memory;
  const storage = opts.storage;

  function fui_prefs(op, ptr, len) {
    try {
      if (!storage || typeof storage.getItem !== 'function') return -1;
      const o = op | 0;
      const n = len | 0;
      const p = ptr | 0;
      if (o === 3) {
        storage.removeItem(PREF_KEY);
        return 0;
      }
      if (o === 2) {
        if (n < 0 || n > PREF_MAX) return -2;
        if (p < 0) return -1;
        const mem = memory();
        if (!mem || p + n > mem.byteLength) return -1;
        const bytes = new Uint8Array(mem, p, n);
        let text = '';
        for (let i = 0; i < n; i++) text += String.fromCharCode(bytes[i]);
        storage.setItem(PREF_KEY, text);
        return n;
      }
      if (o !== 1) return -1;
      const value = storage.getItem(PREF_KEY);
      const cls = classifyPref(value, n);
      if (cls < 0) return cls;
      const mem = memory();
      if (!mem || p < 0 || p + cls > mem.byteLength) return -1;
      const out = new Uint8Array(mem, p, cls);
      const text = String(value);
      for (let i = 0; i < cls; i++) out[i] = text.charCodeAt(i) & 255;
      return cls;
    } catch (err) {
      return -1;
    }
  }

  return { fui_prefs };
}
