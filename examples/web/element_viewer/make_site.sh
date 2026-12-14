#!/usr/bin/env bash
# Inline the host into build/web/element_viewer/index.html and write atlas .gz/.br sidecars.
set -euo pipefail
cd "$(dirname "$0")"
root="$(cd ../../.. && pwd)"
out="${EV_WEB_OUT:-$root/build/web/element_viewer}"
mkdir -p "$out"
python3 - <<PY
from pathlib import Path
root = Path("$out")
t = Path("host/index.template.html").read_text()

def inline(name):
    text = Path(name).read_text()
    return text.replace("export function ", "function ").replace("export const ", "const ")

pq = inline("host/pointer_queue.mjs")
fb = inline("host/fetch_bridge.mjs")
ck = inline("host/clock.mjs")
idl = inline("host/idle.mjs")
be = inline("host/backend.mjs")
rs = inline("host/route_sync.mjs")
st = inline("host/storage.mjs")
dl = inline("host/download.mjs")
gl = inline("host/gl_exec.mjs")
dp = inline("host/dpr.mjs")
im = inline("host/ime.mjs")
h = pq + "\n" + fb + "\n" + ck + "\n" + idl + "\n" + be + "\n" + rs + "\n" + dp + "\n" + st + "\n" + dl + "\n" + im + "\n" + Path("host/host.js").read_text()
cfg = '{wasm:"element_viewer.wasm", atlas:"ev_atlas.bin", W:1440, H:900, prefix:"ev_", title:"Strata — Periodic Table Element Viewer", gl:true}'
body = gl + "\n" + h
page = t.replace("/*HOST_JS*/", "window.FUI_PAGE = " + cfg + ";" + chr(10) + body)
(root / "index.html").write_text(page)
print("dist/web/index.html written")
PY
bin="$out/ev_atlas.bin"
[[ -f "$bin" ]] || { echo "error: ev atlas blob missing" >&2; exit 1; }
ATLAS_BIN="$bin" node --input-type=module - <<'JS'
import fs from 'fs';
import zlib from 'zlib';
const bin = process.env.ATLAS_BIN;
const raw = fs.readFileSync(bin);
const gz = zlib.gzipSync(raw, { level: 9 });
const br = zlib.brotliCompressSync(raw, {
  params: { [zlib.constants.BROTLI_PARAM_QUALITY]: 11 },
});
fs.writeFileSync(bin + '.gz', gz);
fs.writeFileSync(bin + '.br', br);
const cap = 600 * 1024;
console.log('atlas_gzip=' + gz.length);
console.log('atlas_brotli=' + br.length);
if (gz.length > cap || br.length > cap) {
  console.error('atlas compressed size exceeds 600KB');
  process.exit(1);
}
JS
