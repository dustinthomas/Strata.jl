# Experimental GPU fields

Start with the [thermal and membrane workbenches](WORKBENCH.md) to compare two solvers using the same view.

See [the concurrent heat solver](HANDOFF.md) for a bounded display handoff.

See [the CPU snapshot example](GRID.md) for grid coordinates and ownership. It runs without a graphics context.

Try [accelerated palette and range changes](SCALAR.md) on desktop GL or WebGL 2.

Run from the repository root with Julia 1.12, an instantiated Strata environment, a desktop session and OpenGL 3.3.

```sh
julia --project=. examples/gpu_fields/check.jl
```

Open the PNGs in `build/fields-2`. The membrane has three horizontal and two vertical lobes. The orbit fixture tests a line hidden by a planet. Both draw into a Strata image before UI rendering. The script compares the pixels with CPU-generated images, switches the texture slot, resizes, tries an invalid shader and repeats in a fresh context. Captures happen outside the timed loop.

After 20 warmup frames the script prints the grid size, method, median and p95 milliseconds for 60 frames synchronized with GL completion. The methods compare CPU coloring plus image upload, GPU coloring of resident values, a fresh grid upload plus GPU coloring, and reuse of a finished image. All include drawing the UI. The generated values are finite and normalized to ±1. The same grid is deliberately uploaded on every streamed frame to isolate transfer cost.

See [Planet rims, route glow and occlusion](RIM.md) for a comparison of cached textures, layered strokes, CPU compositing and a fragment pass.

## Adapter boundaries

This example uses private GLBackend functions. Keep the backend current on the calling thread. Close each pass before destroying that backend. The adapter owns the program, framebuffer, vertex array and optional scalar input. Strata owns the destination texture. Each draw finds the image by object identity in the current list because slot order can change. A scalar grid uses Julia's first index as the horizontal axis. Row one appears at the top.

Call the pass immediately before the normal Strata draw. The pass assumes Strata's GL state and opaque output. It restores the default framebuffer and viewport. The UI pass rebinds its program and textures. No readback is needed for rendering. On fallback, regenerate the CPU image and mark it dirty so the backend replaces the rendered pixels. Device recreation requires a fresh pass and a new upload.

This feasibility test assumes supported texture dimensions, a single context and valid input. Production support would need allocation failure handling, explicit device generations and a policy for nonfinite samples. No public interface or new command layout is introduced.
