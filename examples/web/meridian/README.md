# Meridian for the browser

The browser runs the [desktop dashboard](../../meridian/dashboard.jl) through WasmGC and WebGL 2. It shares the Julia compiler environment with the science examples, the font atlas loader and renderer with Element Viewer, and the CSS-to-drawable conversion with Orbital Studio.

## Rebuild from the repository root

Use Julia 1.12 with system FreeType and Node.js 22 or later.

```sh
julia --project=examples/web/science -e 'using Pkg; Pkg.instantiate()'
julia -O0 --project=examples/web/science examples/web/meridian/build.jl
node examples/web/meridian/bundle.mjs
node examples/web/meridian/smoke.mjs
```

The bundler writes the gallery assets to `docs/src/assets/demos/meridian/` and an offline copy to `build/web/meridian/Meridian.html`. Run `./run.sh docs` and serve `docs/build` over HTTP to check the embedded app. Try changing sites and dates, toggling the forecast and switching density. Resize below 980 CSS pixels and scroll down to the site list.

To regenerate the recording and poster with FFmpeg, run

```sh
julia --project=. -e 'include("docs/gallery/record.jl"); record_meridian!()'
```
