```@meta
CurrentModule = Strata
```

# [Compiling to WebAssembly](@id guide_wasm)

Strata applications compile directly to **WebAssembly (WasmGC)** using Julia `1.12+` and `WasmTarget.jl`—with no Emscripten, no `wasm-bindgen`, and no C/C++ glue toolchain. The compiled `.wasm` module runs in Chrome and Edge on top of a thin JavaScript host that owns the `<canvas>`, forwards input events, and either blits the CPU framebuffer or replays Strata's exported GPU command buffer on WebGL2.

> **Try it live:** Open the [Live Element Viewer (WebAssembly)](@ref demo_element_viewer) running in-browser inside these docs.

---

## 1. Toolchain & Project Isolation

WebAssembly builds require `WasmTarget.jl` pinned to `=0.8.1` on Julia `1.12`. Because Strata's root `Project.toml` permits only `SDL2_jll` and `FreeType2_jll` as runtime dependencies, **never** add `WasmTarget` to the root project or instantiate it there.

Instead, keep a dedicated web target environment (see [`examples/web/element_viewer/`](https://github.com/dustinthomas/Strata.jl/blob/master/examples/web/element_viewer/)):

`Project.toml`:

```toml
name = "ElementViewerWeb"
uuid = "8f4b2c10-9a3e-4d7f-b612-3e9c8a71d001"

[deps]
Strata = "7a3e8b12-4c91-4d5a-9b21-1f8e4a6d3c01"
WasmTarget = "9f3a1415-1112-405b-ae89-c61daf9872bd"

[sources]
Strata = {path = "../../.."}

[compat]
Strata = "1"
WasmTarget = "=0.8.1"
julia = "1.12"
```

`LocalPreferences.toml`:

```toml
[Strata]
lib_source = "system"
```

Setting `lib_source = "system"` prevents `SDL2_jll` and `FreeType2_jll` from being loaded into the compiled target. Always instantiate inside the web project directory:

```bash
julia --startup-file=no --project=examples/web/element_viewer -e 'using Pkg; Pkg.instantiate()'
```

---

## 2. Application Structure & Host Architecture

A Strata web target pairs a Julia wrapper module with a thin JavaScript host (`examples/web/element_viewer/host/`):

1. **Concrete state & `WasmTarget.Entry` exports:**
   Define a state struct holding the app state, [`UIContext`](@ref), [`DrawList`](@ref), [`Framebuffer`](@ref), [`InputState`](@ref), [`SDFFontAtlas`](@ref), [`LayerCache`](@ref), and [`GpuExportBuffer`](@ref). Register exported lifecycle, input, step/render, and present functions with `WasmTarget.Entry(fn, argtypes)`:

   ```julia
   const E = ElementViewerWeb.EVState
   entries = [
       WasmTarget.Entry(ElementViewerWeb.ev_new, (Int32, Int32, Int32)),
       WasmTarget.Entry(ElementViewerWeb.ev_frame, (E, Float32)),
       WasmTarget.Entry(ElementViewerWeb.ev_push_pointer, (E, Float32, Float32, Int32, Int32)),
       WasmTarget.Entry(ElementViewerWeb.ev_push_wheel, (E, Float32)),
       WasmTarget.Entry(ElementViewerWeb.ev_push_key, (E, Int32)),
       WasmTarget.Entry(ElementViewerWeb.ev_push_text, (E, Int32)),
       WasmTarget.Entry(ElementViewerWeb.ev_present, (E,)),
       WasmTarget.Entry(ElementViewerWeb.ev_export, (E,)),
   ]
   ```

2. **Two rendering paths (`CPU` vs `WebGL2`):**
   - **CPU framebuffer path (default):** Julia rasterizes into `Framebuffer` (with [`LayerCache`](@ref) dirty-rect tracking), swaps ARGB8888 to RGBA8888 into Wasm linear memory (`WasmTarget.linear_mem_store_i32!`), and `host.js` blits dirty rectangles onto a 2D `<canvas>` via `ctx.putImageData`.
   - **WebGL2 path (`?backend=gl`):** Julia exports the frame's `SGCB` v1.0 binary command buffer via [`gpu_export_frame!`](@ref) into linear memory (`ev_export`), and `gl_exec.mjs` replays it on a WebGL2 `<canvas>` using portable GLSL ES 3.00 shaders emitted at build time via [`gpu_shader_source`](@ref)`(kind, GPU_SHADER_ES300)`. See [GPU Command-Buffer Export & Portable Shaders](@ref guide_gpu_command_export) for the wire format and shader pipeline. If WebGL2 context creation fails or is lost, `host.js` falls back to CPU rasterization automatically.

3. **Prebaked SDF glyph atlas:**
   FreeType (`libfreetype`) does not run inside WasmGC. At build time, `src/shims/fonts.jl` calls [`bake_atlas`](@ref) on the host to prepare an SDF glyph atlas (`ev_atlas.bin`: Latin-1, app punctuation, all string literals in the app, and `U+25A1` `□`). At startup in the browser, `host.js` copies the atlas blob into linear memory and `atlas_from_linear` decodes the web format and calls [`load_atlas`](@ref) without touching FreeType. A `WasmTarget.@wasm_overlay` on `Strata._page_dynamic_glyph!` substitutes the prebaked `U+25A1` (`□`) metric for any codepoint outside the baked charset so FreeType symbols never enter the `.wasm` binary.

4. **Text & IME input:**
   `host/ime.mjs` binds a hidden `<textarea>` input sink that captures `beforeinput`, `input`, and `compositionstart`/`compositionupdate`/`compositionend` events and queues UTF-8 bytes and IME preedit events into the host input queue, forwarded to Wasm via `ev_push_text` (or optional `web_push_utf8` / `web_push_edit` exports if a target defines them).

---

## 3. Build, Test, and Serve Commands

From the repository root:

```bash
# 1. Instantiate the isolated web project (once)
julia --startup-file=no --project=examples/web/element_viewer -e 'using Pkg; Pkg.instantiate()'

# 2. Bake ev_atlas.bin, emit ES300 shaders, compile element_viewer.wasm, and run check_wasm.mjs
julia --startup-file=no --project=examples/web/element_viewer examples/web/element_viewer/build.jl

# 3. Bundle index.html (with inlined JS host) and write ev_atlas.bin.gz / ev_atlas.bin.br
bash examples/web/element_viewer/make_site.sh

# 4. Run the Node.js WasmGC smoke test (instantiates wasm, renders frame, tests keyboard input)
node examples/web/element_viewer/test/smoke_node.mjs
```

Set `EV_OPT=O3` (default `O2`) to trade longer compile time for smaller/faster WasmGC output. `WasmTarget 0.8.1` accepts `O2`, `O3`, `Os`, and `Oz`.

### Browser & Hosting Requirements

- **Browser support:** **Chrome or Edge only** (requires WasmGC support; Safari/Firefox WasmGC or WebGL2 behaviors are untested for Strata's web host).
- **Serve over HTTP, never `file://`:** `fetch()` for `.wasm`, `.glsl`, and the atlas requires an HTTP origin:

  ```bash
  python3 -m http.server 8780 --bind 127.0.0.1 --directory build/web/element_viewer
  ```

  Then open `http://127.0.0.1:8780/?backend=gl` (WebGL2) or `http://127.0.0.1:8780/` (CPU).
- **Content Security Policy (CSP):** If your server sets a `script-src` CSP header, it must allow `'wasm-unsafe-eval'` for `WebAssembly.instantiate` to succeed.
- **Static hosting & atlas compression:** Plain static hosts (including GitHub Pages and `python3 -m http.server`) do **not** serve `.br` files with `Content-Encoding: br`. To stay self-contained without custom server headers, `host/host.js` fetches `ev_atlas.bin.gz` and decompresses it in-browser using `DecompressionStream('gzip')`, falling back to raw `ev_atlas.bin` only if `DecompressionStream` is unavailable or fails.

---

## 4. Constraints for Wasm-Compiled Paths

WasmGC compilation enforces the same static-compilation discipline as `juliac --trim=safe`, plus a few target-specific rules:

- **No dynamic dispatch or reflection:** No `eval`, `invokelatest`, `Meta.parse*`, `jl_apply_generic` calls, or iteration over abstract containers (`Vector{Any}`) on compiled paths.
- **`--trim=safe` clean:** Every path reachable from `WasmTarget.Entry` must pass `--trim=safe` type/reachability hygiene.
- **`isbits` state & `Float32` coordinates:** Keep primitives, draw commands, and vertex structs `isbits` with `Float32` coordinates and packed `UInt32` ARGB8888 colors.
- **Zero steady-state allocations (`0 B/frame`):** Preallocate [`DrawList`](@ref), [`Framebuffer`](@ref), [`LayerCache`](@ref), and [`GpuExportBuffer`](@ref) once in `ev_new`.
- **Never resize a Strata atlas `const`:** Atlas pixel buffers and metric tables are sized once at initialization; never `resize!` or `empty!` a module-level atlas constant.

---

## 5. Worked Example: Periodic Table Element Viewer

The bundled Element Viewer (`examples/element_viewer/element_viewer_app.jl` + `examples/web/element_viewer/`) demonstrates a full interactive Strata application compiled to WasmGC.

### Measured Artifacts & Parity

| Metric | Value | Notes |
| :--- | :--- | :--- |
| `element_viewer.wasm` (raw / brotli) | `365,775` B (`~366 KB`) / `72,157` B (`~72 KB`) | `WasmTarget` `O2` |
| `ev_atlas.bin` (raw / brotli / gzip) | `1,629,956` B (`~1.6 MB`) / `258,126` B (`~258 KB`) / `404,092` B (`~395 KiB`, `397,854` B in initial artifact) | Prebaked SDF atlas (`1` file, gzipped in-browser) |
| Total brotli payload (`wasm + atlas`) | `330,283` B (`~330 KB`) | Checked by `test/check_wasm.mjs` |
| `WasmTarget` `O2` compile time | `~228 s` | Single-invocation `WasmTarget.compile` |
| Draw commands per frame | `4,034` | `ev_frame` at `1440×900` |
| Native-vs-Wasm 1-frame pixel parity | `0 / 1,296,000` differing pixels | Bit-exact CPU raster at `1440×900` |

### What Broke & How It Was Fixed

Compiling `examples/element_viewer/element_viewer_app.jl` under `WasmTarget` surfaced four small issues—three in the app code (now upstreamed into `examples/element_viewer/element_viewer_app.jl`) and one platform shim:

1. **Fractional power `x^1.5` in `ev_ionized_fraction`:**
   `Base.:^(::Float64, ::Float64)` pulls in generic `pow` / domain-error throw paths that `WasmTarget` rejects.
   *Fix:* Replace `(base)^1.5` with `base_val * sqrt(base_val)`.

2. **Keyword `round(...; digits = 2)` in `ev_set_temperature!`:**
   `round(x; digits = 2)` dispatches through keyword-argument rounding machinery (`_round_invstep` / `10.0^digits`).
   *Fix:* Replace `round(clamp(kelvin, 0.0, EV_MAX_TEMP); digits = 2)` with `round(clamp(kelvin, 0.0, EV_MAX_TEMP) * 100.0) * 0.01`.

3. **Runtime `10.0^decimals` in `_ev_fmt_fixed`:**
   Integer power `10.0^decimals` pulls in generic exponentiation helpers.
   *Fix:* Replace with an explicit branch for the small fixed decimal counts used by the UI: `scale = decimals == 2 ? 100.0 : (decimals == 1 ? 10.0 : 1.0)`.

4. **OS process RSS sampling (`Strata.app_sample_rss_mib!`):**
   WasmGC has no `/proc/self/statm` filesystem.
   *Fix:* Provide a target-local `WasmTarget.@wasm_overlay` in `examples/web/element_viewer/src/shims/sysinfo.jl` returning `0.0f0` in Wasm while leaving native execution untouched:

   ```julia
   WasmTarget.@wasm_overlay function Strata.app_sample_rss_mib!(buf::Vector{UInt8})::Float32
       return 0.0f0
   end
   ```

---

### Check native and WasmGC text rendering

Run the standalone atlas test from the repository root after instantiating
the web environment. It bakes a fresh font, compiles the actual web decoder
and renderer, and compares all framebuffer bytes against a native FreeType
reference in Node. It also checks a missing character, two consecutive loads,
and the module's import list.

```bash
julia --project=examples/web/element_viewer examples/web/element_viewer/test/atlas_runtime.jl
```

## 6. Known Limitations & Issue Status

### Open Web Issues

- **#78 — Sysinfo seam:** `Strata.app_sample_rss_mib!` requires a target-local `@wasm_overlay` because Strata does not yet expose a platform-agnostic sysinfo hook.
- **#81 — Wasm-safe single-thread tiled rasterizer:** Web builds currently use the single-threaded CPU rasterizer or WebGL2 command export rather than the multi-threaded tiled rasterizer.
- **#82 — DPR & resize without reallocating the atlas:** HiDPI resize handling (`host/dpr.mjs` + `src/dpr.jl`) is wired at the target level; dynamic atlas reallocation on resize is avoided.
- **#85 — CI `WasmTarget` smoke test:** CI does not yet run `WasmTarget.compile` or `smoke_node.mjs` automatically on every PR.

### Closed & Included in `v1.0.1`

- **#79, #80** — Layer-cache preconditions and standalone cache verification.
- **#83** — UTF-8 and IME preedit input support (`InputState` UTF-8 / composition fields).
- **#84** — `SGCB` v1.0 GPU command-buffer export and portable GLSL ES 3.00 shaders (`gpu_export_frame!`, `gpu_shader_source`).
