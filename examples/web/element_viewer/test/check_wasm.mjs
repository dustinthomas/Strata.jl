// Fail the web build on an import outside the bridge allowlist, or on a size
// budget miss. Writes dist/web/sizes.md for the CI job summary.
import fs from 'fs';
import path from 'path';
import zlib from 'zlib';

// dart.print and dart.stringFromAsciiBytes are WasmTarget standalone
// embedder imports. Strata 1.0 references them from host-string and
// console paths. Frames do not call them. Instantiation still requires
// the host to provide every import the module names.
const allow = new Set([
  'dart.stackTraceGetCurrent',
  'dart.print',
  'dart.stringFromAsciiBytes',
  'fui.fui_fetch',
  'fui.fui_abort',
  'fui.fui_storage',
  'fui.fui_prefs',
  'fui.fui_download',
]);
const rawMax = 6 * 1024 * 1024;
const compMax = 1_500_000;
const brotli = (buf) => zlib.brotliCompressSync(buf, {
  params: { [zlib.constants.BROTLI_PARAM_QUALITY]: 11 },
});

const pairs = [];
for (let i = 2; i < process.argv.length; i += 2) {
  const atlasArg = process.argv[i + 1];
  pairs.push([process.argv[i], !atlasArg || atlasArg === '-' ? null : atlasArg]);
}
if (pairs.length === 0) {
  console.error('usage: check_wasm.mjs <wasm> <atlas|-> [wasm atlas|-> ...]');
  process.exit(1);
}

let bad = 0;
const rows = [];
pairs.forEach(([wasmPath, atlasPath], idx) => {
  const wasm = fs.readFileSync(wasmPath);
  const atlas = atlasPath ? fs.readFileSync(atlasPath) : Buffer.alloc(0);
  const mod = new WebAssembly.Module(wasm);
  const imports = WebAssembly.Module.imports(mod);
  const label = path.basename(wasmPath);
  if (imports.length === 0) {
    console.error(label + ' has no imports; dart.stackTraceGetCurrent is required');
    bad = 1;
  }
  for (const im of imports) {
    const key = im.module + '.' + im.name;
    console.log(label + ' import ' + key);
    if (!allow.has(key)) {
      console.error('wasm import not on the bridge allowlist: ' + key);
      bad = 1;
    }
  }
  const wasmBr = brotli(wasm).length;
  const atlasBr = brotli(atlas).length;
  const atlasGz = atlasPath ? zlib.gzipSync(atlas, { level: 9 }).length : 0;
  const total = wasmBr + atlasBr;
  const ftBanned = [
    'FT_Get_Char_Index',
    'FT_Init_FreeType',
    'FT_Done_FreeType',
    'FT_New_Memory_Face',
    'FT_Load_Char',
    'FT_Render_Glyph',
    'libfreetype',
  ];
  for (const name of ftBanned) {
    if (wasm.includes(Buffer.from(name))) {
      console.error(label + ' contains FreeType symbol ' + name);
      bad = 1;
    }
  }
  const prefix = idx === 0 ? '' : label.replace(/\.wasm$/, '') + '_';
  console.log(prefix + 'raw_wasm=' + wasm.length);
  console.log(prefix + 'brotli_wasm=' + wasmBr);
  console.log(prefix + 'raw_atlas=' + atlas.length);
  console.log(prefix + 'gzip_atlas=' + atlasGz);
  console.log(prefix + 'brotli_atlas=' + atlasBr);
  const atlasCap = 600 * 1024;
  if (atlasPath && (atlasGz > atlasCap || atlasBr > atlasCap)) {
    console.error(label + ' compressed atlas exceeds 600KB');
    bad = 1;
  }
  console.log(prefix + 'brotli_total=' + total);
  if (wasm.length > rawMax) {
    console.error(label + ' raw wasm exceeds 6 MiB');
    bad = 1;
  }
  if (total > compMax) {
    console.error(label + ' brotli wasm+atlas exceeds 1.5 MB');
    bad = 1;
  }
  rows.push('| ' + label + ' | ' + wasm.length + ' | ' + wasmBr + ' |');
  if (atlasPath) rows.push('| ' + path.basename(atlasPath) + ' | ' + atlas.length + ' | ' + atlasBr + ' |');
  rows.push('| ' + label + ' total |  | ' + total + ' |');
});

const md = [
  '### Web build sizes',
  '',
  '| Artifact | Raw bytes | Brotli bytes |',
  '| --- | ---: | ---: |',
  ...rows,
  '',
  'Budgets: raw wasm <= ' + rawMax + ', brotli wasm+atlas <= ' + compMax + ' for each module, gzip and brotli atlas each <= 600KB.',
  '',
].join('\n');
fs.writeFileSync(path.join(path.dirname(pairs[0][0]), 'sizes.md'), md);
process.exit(bad);
