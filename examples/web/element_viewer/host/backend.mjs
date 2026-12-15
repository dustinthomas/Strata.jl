// Query text is data. Only these two exact strings select a backend.
// A missing value, a different spelling, or a hostile string is the CPU default.
// The result is never written into the page and never passed to eval.

export function parseBackend(value) {
  if (value === 'cpu' || value === 'gl') return value;
  return 'cpu';
}
