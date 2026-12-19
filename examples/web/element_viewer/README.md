# Element Viewer Web Target (WasmGC)

Compiles Strata's Periodic Table Element Viewer (`examples/element_viewer/element_viewer_app.jl`) to WebAssembly (WasmGC) using Julia 1.12 and `WasmTarget.jl =0.8.1`, with both a CPU framebuffer blit path and a WebGL2 executor (`host/gl_exec.mjs`) using Strata's `GPU_SHADER_ES300` shaders.

## Build & Verify

Instantiate the isolated web environment (never inside the root `Strata.jl` project):

```bash
julia --startup-file=no --project=examples/web/element_viewer -e 'using Pkg; Pkg.instantiate()'
```

Bake the precompiled SDF glyph atlas (`ev_atlas.bin`), emit GLSL ES 3.00 shaders, compile `element_viewer.wasm`, and run `test/check_wasm.mjs`:

```bash
julia --startup-file=no --project=examples/web/element_viewer examples/web/element_viewer/build.jl
```

Bundle the HTML host (`build/web/element_viewer/index.html`) and compressed atlas sidecars (`ev_atlas.bin.gz`, `ev_atlas.bin.br`):

```bash
bash examples/web/element_viewer/make_site.sh
```

Run the Node.js WasmGC smoke test:

```bash
node examples/web/element_viewer/test/smoke_node.mjs
```

Verify the shared atlas API against native text rendering in Node.js.
The probe writes its own files in the build directory. To repeat it in a
browser, copy `test/atlas_runtime.mjs` beside `probe.wasm`, `probe.bin` and
`reference.argb` and load it from a module script on the same HTTP server.
Success prints `ATLAS_RUNTIME_OK`.

```bash
julia --project=examples/web/element_viewer examples/web/element_viewer/test/atlas_runtime.jl
```

Serve locally over HTTP (Chrome/Edge required for WasmGC; `file://` is not supported):

```bash
python3 -m http.server 8780 --bind 127.0.0.1 --directory build/web/element_viewer
```

Open `http://127.0.0.1:8780/?backend=gl` (WebGL2) or `http://127.0.0.1:8780/` (CPU).

## Provenance

The JS host modules under `host/` and the web shims under `src/shims/` were adapted from Dustin's `FUI-Desktop` web target.
