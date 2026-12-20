```@meta
CurrentModule = Strata
```

# [Live Element Viewer (WebAssembly)](@id demo_element_viewer)

Strata's **Periodic Table Element Viewer** compiled from Julia `1.12` to **WebAssembly (WasmGC)** via `WasmTarget.jl`, rendering live in your browser over WebGL2 (with automatic CPU framebuffer fallback).

> **Browser requirement:** Requires **Chrome** or **Edge** (WasmGC support). Must be served over HTTP(S), not `file://`. See [Compiling to WebAssembly](@ref guide_wasm) for build instructions, constraints, and architecture details.

```@raw html
<p>
  <a class="sg-gallery-cta" href="../../assets/demos/element_viewer/index.html?backend=gl" target="_blank" rel="noopener">Open full screen &rarr;</a>
</p>
<div class="sg-wasm-frame-wrap">
  <iframe
    class="sg-wasm-frame"
    src="../../assets/demos/element_viewer/index.html?backend=gl"
    title="Strata Periodic Table Element Viewer (WebAssembly)"
    loading="eager"
    allowfullscreen>
  </iframe>
</div>
```

The table fits smaller windows and stays centered at up to 1920 × 1200 CSS pixels on larger displays. Both renderers follow the display density when you move between monitors.

## Controls

- **Click any element** in the 118-element periodic table (18 columns, with Lanthanides `57–71` and Actinides `89–103` below) to inspect its name, atomic number (`Z`), category, current phase at 1 atm (`Solid`, `Liquid`, `Gas`, or `Plasma`), melting/sublimation and boiling points, first ionization energy, and (for Gas/Plasma) Saha ionization percentage (`>= 10%` shown as Plasma).
- **Temperature slider / presets:** the slider spans `0 K` to `30,000 K` (piecewise-scaled around `6,500 K`), and the 5 presets are `77 K Liquid N2` (`77.36 K`), `298 K Room Temp` (`298.15 K`), `1811 K Iron Melts` (`1811 K`), `5772 K Solar` (`5772 K`), and `25000 K Plasma` (`25,000 K`).
- **Keyboard & Pause button:** `Left` / `Right` steps temperature by `±25 K` (hold `Shift` for `±250 K`), `Home` / `End` jumps to `0 K` / `30,000 K`, and `Space` (or the **Pause Motion** / **Resume Motion** button) pauses/resumes particle animation.

## Fallback Recording (Non-WasmGC Browsers)

If your browser does not support WasmGC or WebGL2, here is the recorded native capture of the same application:

```@raw html
<video autoplay loop muted playsinline controls preload="metadata" class="sg-gallery-video" width="2160" height="1350" style="aspect-ratio: 2160 / 1350;" poster="../../assets/gallery/element_viewer.webp">
  <source src="../../assets/gallery/element_viewer.mp4" type="video/mp4" />
</video>
```
