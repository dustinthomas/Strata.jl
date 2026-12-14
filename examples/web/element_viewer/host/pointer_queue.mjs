// Pointer coalescing for the glass host. make_site.sh inlines this ahead of
// host.js. A mouseup must not replace a queued drag: the slider reads the
// value only while the button is still down.

export function queuePointer(q, x, y, down, clicked) {
  const lastEv = q[q.length - 1];
  if (clicked === 0 && lastEv && lastEv.k === 'p' && lastEv.c === 0 && lastEv.d === down) {
    lastEv.x = x;
    lastEv.y = y;
    return;
  }
  q.push({ k: 'p', x, y, d: down, c: clicked });
}
