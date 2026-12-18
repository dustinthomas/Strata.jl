# [Live Orbital Studio (WebAssembly)](@id demo_orbital_studio)

Explore the drawing APIs in Strata 1.3 through four views of a simulated spacecraft dashboard. The Julia app runs in your browser using WebAssembly with garbage collection (WasmGC) and WebGL 2.

Select a tab or click the dashboard and press **1–4**. For a closer look at the text and motion controls, open the studio in a new tab.

```@raw html
<a class="sg-gallery-cta" href="../../assets/demos/orbital_studio/index.html" target="_blank" rel="noopener">Open Orbital Studio &rarr;</a>
<div class="sg-wasm-frame-wrap" style="aspect-ratio: 1680 / 1020; min-height: 0;">
  <iframe class="sg-wasm-frame" src="../../assets/demos/orbital_studio/index.html"
          title="Interactive Orbital Studio dashboard" loading="lazy"></iframe>
</div>
```

| Key | View | What to try |
| --- | --- | --- |
| 1 | Overview | Compare the baselines of the large readings and their smaller units. Follow the ship around the transfer ring. |
| 2 | Surfaces | Compare the same panel at four elevations. Look through the glass panels to see the effect of backdrop blur. |
| 3 | Vector | Follow the animated Bézier curves and inspect the radar sweep drawn with `VectorPath`. |
| 4 | Motion | Toggle Guidance Lock, switch from Coast to Burn and press Replay to compare easing curves. Hover over the cards and hold the mouse button down. |

For a recording and the Julia frame code, see [Orbital Studio in the Showcase Gallery](../../gallery/orbital-studio.md). The recording uses the CPU renderer, which substitutes a tint for WebGL backdrop blur.

## Run locally

Use the checkout that includes this example and instantiate the project with Julia 1.12. The example uses icons and `text_baseline_at_center` added after the 1.3.0 tag. Run the desktop version with OpenGL.

```sh
julia --project=. examples/orbital_studio.jl
```

To rebuild the browser app, follow the [web build instructions](https://github.com/dustinthomas/Strata.jl/tree/master/examples/web/orbital_studio).
