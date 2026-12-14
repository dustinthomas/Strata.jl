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

## Controls

- **Click any element** in the 18-column periodic table to inspect its atomic properties, phase diagram state, and Saha ionization fraction.
- **Temperature slider / presets** (`0 K`, `293.15 K`, `1000 K`, `5000 K`, `12000 K`): scrub or click presets to watch elements transition between solid lattice, flowing liquid, gas, and plasma.
- **Keyboard:** `Left` / `Right` steps temperature (`±25 K`, hold `Shift` for `±250 K`), `Home` / `End` jumps to `0 K` / `15000 K`, and `Space` pauses/resumes particle animation.

## Fallback Recording (Non-WasmGC Browsers)

If your browser does not support WasmGC or WebGL2, here is the recorded native capture of the same application:

```@raw html
<video autoplay loop muted playsinline controls preload="metadata" class="sg-gallery-video" width="2160" height="1350" style="aspect-ratio: 2160 / 1350;" poster="../../assets/gallery/element_viewer.webp">
  <source src="../../assets/gallery/element_viewer.mp4" type="video/mp4" />
</video>
```
