// Unix seconds for TokenMem expiry. The wasm clock stays 0 until the host
// writes it, and a 0 clock never treats a real exp as expired.
export function setHostClock(ex, st, nowMs) {
  if (!ex || !ex.web_set_clock) return false;
  const ms = Number(nowMs);
  if (!Number.isFinite(ms) || ms < 0) return false;
  const sec = Math.floor(ms / 1000);
  ex.web_set_clock(st, BigInt(sec));
  return true;
}
