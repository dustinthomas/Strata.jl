# [Pelagic • Sonar survey](@id demo_pelagic)

Steer a survey through three synthetic seafloors. The map shows depth from above. The profile below cuts west to east through the vessel or your pinned sounding. Follow the yellow line down to read the same point in both views.

```@raw html
<a class="sg-gallery-cta" href="../../assets/demos/pelagic/index.html" target="_blank" rel="noopener">Open Pelagic in a new tab &rarr;</a>
<div class="sg-wasm-frame-wrap" style="aspect-ratio: 1320 / 820; min-height: 0;">
  <iframe class="sg-wasm-frame" src="../../assets/demos/pelagic/index.html" title="Pelagic interactive sonar survey" loading="lazy"></iframe>
</div>
```

## Map a crater

1. Under **Survey → Survey area**, choose **Caldera Bank**. Under **Survey → Route**, choose **Ring survey**.
2. Select **Sonar → Beam width → Wide**. Watch the footprint move across the rim. The beam is a visual aid. The depth readout samples a single point.
3. Click inside the crater to pin a sounding. Open **Stations → Save sounding → Station A**.
4. Change to **Twin Shoals**, then use **Stations → Return to → Station A**. The survey returns to your saved location and restores the crater profile.
5. Use **Layers** to switch palettes, toggle the grid or hide the 25 m contours. Select **Follow vessel** to resume tracking.

The four station slots last until you reload. Click the canvas before using keyboard shortcuts. Press **1–3** for survey areas, **Space** to pause, **S** to cycle speeds, **R** to restart the pass or **Esc** to release a pin when menus are closed.

## How it works

Julia generates a 600 × 288 relief texture and shades slopes from neighboring depth samples. The moving route, survey vessel and cross-section use separate drawing commands. A menu change only rebuilds the texture when the region or shading changes. The map is synthetic and has no navigation use.

The browser runs the Julia application through WasmGC and WebGL 2. See the [recording and Julia drawing code](../../gallery/pelagic.md) or run the desktop version from an instantiated checkout.

```sh
julia --project=. examples/pelagic.jl
```
