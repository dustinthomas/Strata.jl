// JS fetch bridge. Copies bytes. Does not parse JSON or build Authorization.
// Layout numbers come from web_fetch_const so the buffer stays Julia-owned.
export function createFuiImports(opts) {
  const controllers = new Map();
  const storage = opts.storage;
  const doFetch = opts.fetchImpl || globalThis.fetch.bind(globalThis);
  let lay = null;

  function layout() {
    if (lay) return lay;
    const c = opts.exports().web_fetch_const;
    lay = {
      bodyCap: c(1), recCap: c(2), stride: c(3), ctrl: c(4), scratch: c(5),
      fSlot: c(6), fId: c(7), fStatus: c(8), fLen: c(9), fOff: c(10),
    };
    return lay;
  }

  function mem() {
    return opts.memory();
  }

  function readStr(ptr, len) {
    if (!len || len < 0) return '';
    const u8 = new Uint8Array(mem(), ptr, len);
    let s = '';
    for (let i = 0; i < u8.length; i++) s += String.fromCharCode(u8[i]);
    return s;
  }

  function readBytes(ptr, len) {
    if (!len || len < 0) return new Uint8Array(0);
    return new Uint8Array(new Uint8Array(mem(), ptr, len));
  }

  function headersFrom(text) {
    const headers = new Headers();
    const lines = text.split('\n');
    for (let i = 0; i < lines.length; i++) {
      const line = lines[i].replace(/\r$/, '');
      if (!line) continue;
      const cut = line.indexOf(':');
      if (cut <= 0) continue;
      const name = line.slice(0, cut).trim();
      const value = line.slice(cut + 1).trim();
      if (name) headers.set(name, value);
    }
    return headers;
  }

  // len -1 is a network failure. A body past the cap is bodyCap + 1 (or -2
  // when that sum does not fit in an i32). Those bytes are not copied.
  function capSignal(cap) {
    if (cap >= 0x7fffffff) return -2;
    return cap + 1;
  }

  function writeCompletion(slot, id, status, bytes, fail, overCap) {
    const L = layout();
    const base = opts.base();
    if (!base || base <= 0) return;
    const buffer = mem();
    const view = new DataView(buffer);
    const u8 = new Uint8Array(buffer);
    let nready = view.getInt32(base, true);
    if (nready < 0 || nready >= L.recCap) return;
    const bodyAt = base + L.ctrl + L.recCap * L.stride + L.scratch;
    let bump = view.getInt32(base + 4, true);
    if (bump < 0 || bump > L.bodyCap) bump = L.bodyCap;
    const tooBig = !!overCap || (!fail && bytes.length > L.bodyCap);
    let len = fail ? -1 : bytes.length;
    let off = 0;
    if (tooBig) {
      len = capSignal(L.bodyCap);
      status = 0;
    } else if (!fail && bump + len > L.bodyCap) {
      len = -1;
      status = 0;
    }
    if (!tooBig && len > 0) {
      u8.set(bytes.subarray(0, len), bodyAt + bump);
      off = bump;
      bump += len;
      view.setInt32(base + 4, bump, true);
    }
    const rec = base + L.ctrl + nready * L.stride;
    view.setInt32(rec + L.fSlot, slot, true);
    view.setInt32(rec + L.fId, id, true);
    view.setInt32(rec + L.fStatus, status, true);
    view.setInt32(rec + L.fLen, len, true);
    view.setInt32(rec + L.fOff, off, true);
    view.setInt32(base, nready + 1, true);
  }

  async function readCapped(res, ctrl, cap) {
    const empty = new Uint8Array(0);
    const body = res.body;
    if (!body || typeof body.getReader !== 'function') {
      try { ctrl.abort(); } catch (err) { /* already settled */ }
      return { overflow: false, fail: true, bytes: empty };
    }
    const reader = body.getReader();
    const parts = [];
    let total = 0;
    try {
      while (true) {
        const step = await reader.read();
        if (step.done) break;
        const value = step.value;
        const n = value ? value.byteLength : 0;
        if (n === 0) continue;
        if (total > cap || n > cap - total) {
          try { await reader.cancel(); } catch (err) { /* stream already closed */ }
          try { ctrl.abort(); } catch (err) { /* already aborted */ }
          return { overflow: true, fail: false, bytes: empty };
        }
        parts.push(value);
        total += n;
      }
    } catch (err) {
      try { ctrl.abort(); } catch (abortErr) { /* already aborted */ }
      return { overflow: false, fail: true, bytes: empty };
    }
    const out = new Uint8Array(total);
    let off = 0;
    for (let i = 0; i < parts.length; i++) {
      out.set(parts[i], off);
      off += parts[i].byteLength;
    }
    return { overflow: false, fail: false, bytes: out };
  }

  function fui_fetch(slot, id, method, urlPtr, urlLen, bodyPtr, bodyLen, hdrPtr, hdrLen) {
    let url = '';
    let body = new Uint8Array(0);
    let headerText = '';
    try {
      url = readStr(urlPtr, urlLen);
      body = bodyLen > 0 ? readBytes(bodyPtr, bodyLen) : new Uint8Array(0);
      headerText = hdrLen > 0 ? readStr(hdrPtr, hdrLen) : '';
    } catch (err) {
      writeCompletion(slot, id, 0, new Uint8Array(0), true);
      return 0;
    }
    const ctrl = new AbortController();
    controllers.set(slot, ctrl);
    const init = {
      method: method === 2 ? 'POST' : 'GET',
      headers: headersFrom(headerText),
      signal: ctrl.signal,
    };
    if (method === 2 && body.length > 0) init.body = body;
    doFetch(url, init).then(async (res) => {
      const got = await readCapped(res, ctrl, layout().bodyCap);
      if (got.overflow) {
        writeCompletion(slot, id, 0, got.bytes, false, true);
      } else if (got.fail) {
        writeCompletion(slot, id, 0, got.bytes, true, false);
      } else {
        writeCompletion(slot, id, res.status | 0, got.bytes, false, false);
      }
    }).catch(() => {
      writeCompletion(slot, id, 0, new Uint8Array(0), true, false);
    }).finally(() => {
      if (controllers.get(slot) === ctrl) controllers.delete(slot);
    });
    return 0;
  }

  function fui_abort(slot) {
    const ctrl = controllers.get(slot);
    if (!ctrl) return 0;
    controllers.delete(slot);
    ctrl.abort();
    return 0;
  }

  function keyOf(ptr, len) {
    const key = readStr(ptr, len);
    if (key !== 'token' && key !== 'user') return '';
    return key;
  }

  function fui_storage(op, keyPtr, keyLen, valPtr, valLen) {
    try {
      const key = keyOf(keyPtr, keyLen);
      if (!key || !storage) return -1;
      if (op === 3) {
        storage.removeItem(key);
        return 0;
      }
      if (op === 2) {
        if (valLen < 0) return -1;
        storage.setItem(key, readStr(valPtr, valLen));
        return valLen;
      }
      if (op !== 1) return -1;
      const value = storage.getItem(key);
      if (value == null) return -1;
      const cap = valLen | 0;
      if (cap < 0) return -1;
      // -2 matches Julia STOR_OVERSIZE. Do not copy a value that does not fit.
      if (value.length > cap) return -2;
      const bytes = new Uint8Array(value.length);
      for (let i = 0; i < value.length; i++) bytes[i] = value.charCodeAt(i) & 255;
      new Uint8Array(mem(), valPtr, value.length).set(bytes);
      return value.length;
    } catch (err) {
      return -1;
    }
  }

  return { fui_fetch, fui_abort, fui_storage };
}
