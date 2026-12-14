// Idle animation clock for ?idle=full|slow|pause.
// full is the host's named 60 Hz clock. slow steps at 10 Hz while idle.
// pause does not step until interaction. Any other query value is full.
// The codes match targets/web/src/idle.jl. Interaction is raw elapsed.

const IDLE_FULL = 0;
const IDLE_SLOW = 1;
const IDLE_PAUSE = 2;
const IDLE_SLOW_HZ = 10;

export function parseIdle(value) {
  if (value === 'slow') return IDLE_SLOW;
  if (value === 'pause') return IDLE_PAUSE;
  return IDLE_FULL;
}

export function stepIdle(mode, elapsed, acc, interacting, fullHz) {
  const e = Number(elapsed);
  const safe = Number.isFinite(e) && e > 0 ? e : 0;
  if (interacting) return { dt: safe, acc: 0 };
  if (mode === IDLE_PAUSE) return { dt: 0, acc: 0 };
  const hz = mode === IDLE_SLOW ? IDLE_SLOW_HZ : (Number(fullHz) > 0 ? Number(fullHz) : 60);
  let next = Number(acc);
  if (!Number.isFinite(next) || next < 0) next = 0;
  next += safe;
  const step = 1 / hz;
  if (!(next >= step)) return { dt: 0, acc: next };
  const n = Math.floor(next / step);
  const dt = n * step;
  return { dt, acc: next - dt };
}

// A glass drawer lerp is still interaction. 0 and 1 are settled.
export function drawerSettling(drawer) {
  const d = Number(drawer);
  return d > 0.002 && d < 0.998;
}

// Pause holds the glass footer FPS text. A new integer would present.
// Interaction publishes it again. Full and slow always publish.
export function footerTicks(mode, interacting) {
  return !!interacting || mode !== IDLE_PAUSE;
}
