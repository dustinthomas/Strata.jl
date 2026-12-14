// Browser history for hash routes. Julia owns the route; this file only
// calls pushState, replaceState, back, and forward. A popstate or hashchange
// is queued as input so the next frame applies it.

let mirror = { idx: 0, len: 0, hash: '', ready: false, slots: [] };

export function resetRouteMirror() {
  mirror = { idx: 0, len: 0, hash: '', ready: false, slots: [] };
}

export function normalizeHash(raw) {
  if (raw == null) return '';
  const text = String(raw);
  if (text.length > 256) return '';
  let s = text.charAt(0) === '#' ? text.slice(1) : text;
  if (!s) return '';
  if (s.charAt(0) !== '/') s = '/' + s;
  for (let i = 0; i < s.length; i++) {
    const c = s.charCodeAt(i);
    if (c < 0x21 || c > 0x7e || s.charAt(i) === '\\' || s.charAt(i) === '@') return '';
  }
  return '#' + s;
}

// An explicit hash wins. The old ?page=equipment query becomes #/equipment.
// A hash Julia would reject becomes #/not-found instead of the equipment query.
export function initialHash(search, hash) {
  const text = hash || '';
  if (text && text !== '#') {
    return normalizeHash(text) || '#/not-found';
  }
  if (search && search.get('page') === 'equipment') return '#/equipment';
  return '';
}

// `slots[index]` is the hash last published at that navigator index.
// history.forward() is only the stored hash. A new route after Back has the
// same index step and length, and pushState drops the browser's forward tail.
export function planHistory(prev, next, locationHash, quiet) {
  if (quiet) return 'none';
  const loc = locationHash || '';
  if (prev.ready && next.idx === prev.idx && next.len === prev.len && next.hash === prev.hash) return 'none';
  if (prev.ready && next.idx === prev.idx - 1 && next.len === prev.len) {
    return loc === next.hash ? 'none' : 'back';
  }
  const stored = prev.slots ? prev.slots[next.idx] : undefined;
  if (prev.ready && next.idx === prev.idx + 1 && next.len === prev.len && stored === next.hash) {
    return loc === next.hash ? 'none' : 'forward';
  }
  if (!next.hash) return 'none';
  if (loc === next.hash) return 'none';
  return prev.ready ? 'push' : 'replace';
}

function remember(next) {
  if (!mirror.slots) mirror.slots = [];
  if (next.idx >= 0) mirror.slots[next.idx] = next.hash;
  const keep = (next.len | 0) + 1;
  if (keep >= 1 && mirror.slots.length > keep) mirror.slots.length = keep;
}

function readJuliaHash(ex, st) {
  const n = ex.web_hash_len(st) | 0;
  if (n < 0 || n > 256) return '';
  let s = '';
  for (let i = 1; i <= n; i++) {
    const b = ex.web_hash_byte(st, i);
    if ((b | 0) < 0) return '';
    s += String.fromCharCode(b & 255);
  }
  return s;
}

function pushHash(ex, st, hash) {
  if (typeof ex.web_push_route_byte !== 'function' || typeof ex.web_push_route !== 'function') return false;
  ex.web_push_route_byte(st, -1);
  for (let i = 0; i < hash.length; i++) {
    const c = hash.charCodeAt(i);
    if (c > 255 || ex.web_push_route_byte(st, c) <= 0) return false;
  }
  return ex.web_push_route(st) === 1;
}

export function noteRoute(ex, st, hist, loc) {
  if (!ex || typeof ex.web_hash_len !== 'function' || typeof ex.web_hist_index !== 'function') return 'skip';
  const pageHist = hist || history;
  const pageLoc = loc || location;
  const quiet = typeof ex.web_route_quiet === 'function' && (ex.web_route_quiet(st) | 0) === 1;
  const next = {
    idx: ex.web_hist_index(st) | 0,
    len: ex.web_hist_len(st) | 0,
    hash: readJuliaHash(ex, st) || '',
  };
  const action = planHistory(mirror, next, normalizeHash(pageLoc.hash), quiet);
  mirror.idx = next.idx;
  mirror.len = next.len;
  mirror.hash = next.hash;
  mirror.ready = true;
  remember(next);
  if (action === 'back') pageHist.back();
  else if (action === 'forward') pageHist.forward();
  else if (action === 'push') pageHist.pushState({ fui: 1 }, '', next.hash);
  else if (action === 'replace') pageHist.replaceState({ fui: 1 }, '', next.hash);
  return action;
}

export function installRouteSync(ex, st, search, kick) {
  if (!ex || typeof ex.web_push_route !== 'function') return;
  const hash = initialHash(search, location.hash || '');
  if (hash) {
    pushHash(ex, st, hash);
    if (location.hash !== hash) history.replaceState({ fui: 1 }, '', hash);
    mirror.ready = true;
    mirror.hash = hash;
  }
  const onHist = () => {
    const raw = location.hash || '';
    let h = normalizeHash(raw);
    if (!h) {
      if (!raw || raw === '#') return;
      h = '#/not-found';
    }
    if (h === mirror.hash) return;
    if (!pushHash(ex, st, h)) return;
    mirror.hash = h;
    if (typeof kick === 'function') kick();
  };
  window.addEventListener('popstate', onHist);
  window.addEventListener('hashchange', onHist);
}
