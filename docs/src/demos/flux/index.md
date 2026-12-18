# [Flux • Battery thermal lab](@id demo_flux)

What happens to the hottest cell when the rest of the pack is cooling? Compare individual cell peaks with the pack mean on a rolling 24-second chart.

```@raw html
<a class="sg-gallery-cta" href="../../assets/demos/flux/index.html" target="_blank" rel="noopener">Open Flux in a new tab &rarr;</a>
<div class="sg-wasm-frame-wrap" style="aspect-ratio: 1320 / 820; min-height: 0;">
  <iframe class="sg-wasm-frame" src="../../assets/demos/flux/index.html" title="Flux interactive thermal lab" loading="lazy"></iframe>
</div>
```

## Run a cooling experiment

1. Select **A5**, choose **Inject fault**, then switch **1×** to **3×**. Watch the selected trace rise above the pack mean.
2. Select a neighboring cell. The fault stays on A5. The probe shows the neighbor’s history.
3. Select **Cool down**. Load falls to 28% and the fan goes to 100%. The extra heating remains until you select **Clear fault**.
4. Pause and click the palette name. Inferno, Viridis and Plasma show the same samples. The scale saturates at 82 °C while the numbers keep reporting higher temperatures.

Drag either control to set your own conditions. Click the canvas before using the arrow keys to move the probe, **Space** to pause, **S** to switch speed or **R** to reset.

## How it works

A finite-difference model advances a 276 × 108 grid at 20 steps per simulated second. Each cell has a load-dependent heat source. The fault multiplies one source by 2.65. Cooling depends on fan setting and temperature above a 22 °C ambient. The trace starts with 24 seconds of simulated warmup.

Cell labels report the maximum in each region. The pack mean includes every sample. This illustrative model and its 70 °C highlight do not establish battery operating limits.

The browser runs the Julia application through WasmGC and WebGL 2. See the [recording and Julia drawing code](../../gallery/flux.md) or run the desktop version from an instantiated checkout.

```sh
julia --project=. examples/flux.jl
```
