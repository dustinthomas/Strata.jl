# Live science gallery

[Flux](../../flux.jl) and [Pelagic](../../pelagic.jl) use the same Julia
model and drawing code on desktop and in a WebGL 2 browser. Each example
has one fixed-size field texture. The canvas fits the available space at a 66∶41 aspect ratio. WebGL renders the labels and geometry at the display’s pixel density. Pointer input stays in the 1320 × 820 simulation grid. The host uploads pixel data when its version
changes, then executes the validated Strata draw list. The browser needs
WebAssembly garbage collection and WebGL 2.

## Rebuild

Use Julia 1.12, system FreeType and Node.js 22 or later from the repository root.

```sh
julia --project=examples/web/science -e 'using Pkg; Pkg.instantiate()'
for demo in flux pelagic; do
    julia -O0 --project=examples/web/science examples/web/science/build.jl "$demo"
    node examples/web/science/bundle.mjs "$demo"
done
node examples/web/science/smoke.mjs
```

The bundler refreshes the checked-in assets in `docs/src/assets/demos/` and
writes self-contained pages at `build/web/flux/flux.html` and
`build/web/pelagic/pelagic.html`. Run `./run.sh docs` to test the embedded
pages. To refresh just these recordings with FFmpeg installed, run

```sh
julia --project=. -e 'include("docs/gallery/record.jl"); a=_gallery_atlas(); record_pelagic!(a); record_flux!(a)'
```
