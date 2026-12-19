// This module also runs from a browser when hosted beside the three test files.
const node = typeof window === 'undefined';
const read = node
  ? async name => (await import('node:fs/promises')).readFile((await import('node:path')).join(process.argv[2], name))
  : async name => new Uint8Array(await (await fetch(name)).arrayBuffer());

const [wasm, blob, expected] = await Promise.all(['probe.wasm', 'probe.bin', 'reference.argb'].map(read));
const mod = await WebAssembly.compile(wasm);
const dart = { stackTraceGetCurrent: () => null, print: () => {}, stringFromAsciiBytes: () => null };
for (const entry of WebAssembly.Module.imports(mod)) {
  if (entry.module !== 'dart' || !Object.hasOwn(dart, entry.name)) throw Error('Unexpected import ' + entry.name);
}
const { exports: ex } = await WebAssembly.instantiate(mod, { dart });
ex.web_reserve(Math.max(blob.length, expected.length));
for (let pass = 0; pass < 2; pass++) {
  new Uint8Array(ex.memory.buffer).set(blob);
  const length = ex.probe(blob.length);
  if (length !== expected.length || length === 0) throw Error('Invalid framebuffer length ' + length);
  const pixels = new Uint8Array(ex.memory.buffer, 0, length);
  const mismatch = pixels.findIndex((value, i) => value !== expected[i]);
  if (mismatch !== -1) throw Error('Atlas rendering differs at byte ' + mismatch);
}
console.log('ATLAS_RUNTIME_OK', expected.length, 'bytes');
if (!node) document.body.textContent = 'ATLAS_RUNTIME_OK';
