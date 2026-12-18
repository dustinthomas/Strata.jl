# Orbital Studio for WebGL 2

The desktop example, browser app and gallery recorder share [the same four Julia views](../../orbital_studio). The [desktop entry point](../../orbital_studio.jl) uses SDL. The browser host shares Element Viewer’s resize and pixel density handling. Layout and pointer coordinates use CSS pixels on large displays. Smaller embeds fit the 1680 × 1020 composition into the available space. WebGL draws directly at the displayed size times the browser pixel ratio, capped at 4× and 8192 pixels per edge. Rendering uses Strata’s WebGL 2 executor and the precomputed font atlas from the Element Viewer build tools.

## Rebuild

Use Julia 1.12, system FreeType and Node.js 22 or later. From the repository root, run

```sh
julia --project=examples/web/orbital_studio -e 'using Pkg; Pkg.instantiate()'
julia -O0 --project=examples/web/orbital_studio examples/web/orbital_studio/build.jl
node examples/web/orbital_studio/bundle.mjs
node examples/web/orbital_studio/smoke.mjs
```

Open `build/web/orbital_studio/Orbital-Studio.html` directly in a browser with WasmGC and WebGL 2. The single file embeds the module, shaders and atlas for offline use.

The bundler also refreshes the checked-in assets under `docs/src/assets/demos/orbital_studio/`. Run `./run.sh docs` and serve `docs/build` over HTTP to test the embedded version. Click the app and press 1–4 or select a tab, then try the switches and Replay control in Motion.

To update just this gallery recording with FFmpeg installed, run

```sh
julia --project=. -e 'include("docs/gallery/record.jl"); record_orbital_studio!(_gallery_atlas())'
```
