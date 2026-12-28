# A full site-inspection dashboard in Julia with zero web stack

![Meridian solar production dashboard (bare-metal 1280×800 capture)](assets/manual/meridian-baremetal.png)

**▶ [Run the live Meridian solar dashboard in your browser (WebAssembly, zero install)](https://dustinthomas.github.io/Strata.jl/dev/demos/meridian/)**

The link opens the Meridian solar production dashboard compiled from Julia to WebAssembly (WasmGC + WebGL 2) and served as static files. It needs no install and no JavaScript framework or HTML/CSS UI code (a thin JavaScript host owns the canvas and forwards input): the same Julia source (`examples/meridian/dashboard.jl`) runs on the desktop. The docs state that the browser path requires Chrome or Edge, because it depends on WasmGC. A companion native inspection form for the same three sites (`examples/meridian_inspection.jl`) is documented on the [Meridian site inspection page](https://dustinthomas.github.io/Strata.jl/dev/demos/meridian/inspection/).

This page compares **Strata.jl** against **Blazor WASM** (.NET 9, in-browser on the Meridian dashboard) and four desktop/cross-platform UI frameworks: **Dear ImGui** (C++), **egui** (Rust), **Qt 6** (QML), and **Flutter** (Dart). Every timing and size below was measured on identical hardware per workload. Where a framework was not measured, the cell says so. No number here is estimated.

## Measured results

### Browser head-to-head: Strata WASM vs. Blazor WASM (Meridian dashboard)

Both apps implement the same Meridian solar production dashboard and were benchmarked on identical local `127.0.0.1` HTTP servers (`Cache-Control: no-store`, CDP cache disabled, Brotli `.br` / gzip-9 compression), across 5 fresh cold browser processes per app, running a 12-second interactive workload followed by a 1-second settle (0 console/page errors).

**Hosts:**
- **`dustyolbones` (bare-metal headline, Dec 19, 2026):** AMD Ryzen 9 5950X (16c/32t), 62.7 GiB RAM, NVIDIA RTX 3090, Omarchy (`Linux 7.3.6-17-omarchy x86_64`), `.NET SDK 9.0.321` (Release), `Chromium 159.0.8154.58`, `1280×800` (`dpr=1`).
- **`grok-bot-vm-380052420` (VM data point):** Intel Xeon (8 vCPU), 15.63 GB RAM, `Linux 6.12.115+ x64`, `.NET SDK 9.0.321` (Release), `Google Chrome 157.0.8103.78`, `1440×900` (`dpr=1`).

| Metric (median of 5 cold runs) | Strata WASM (`dustyolbones`) | Blazor WASM (`dustyolbones`) | Ratio (`dustyolbones`) | Strata WASM (`grok-bot-vm`) | Blazor WASM (`grok-bot-vm`) | Ratio (`grok-bot-vm`) |
|---|---:|---:|---:|---:|---:|---:|
| First Paint / FCP (ms, min–max) | 32 (28–32) | **28** (28–68) | 0.88× | **348** (312–356) | 380 (368–408) | 1.09× |
| Time to Interactive (ms, min–max) | **145.1** (141.2–147.1) | 454.7 (449.3–465.8) | **3.13×** | **449.8** (414.7–455.8) | 602.6 (582.0–631.8) | **1.34×** |
| Wire Bytes (CDP) | **551 KiB** (564,188 B) | 2.05 MiB (2,150,288 B) | **3.81×** | **552 KiB** (564,952 B) | 2.11 MiB (2,216,654 B) | **3.92×** |
| Decoded Bytes | **1.19 MiB** (1,244,802 B) | 6.39 MiB (6,701,669 B) | **5.38×** | **1.19 MiB** (1,244,802 B) | 6.57 MiB (6,891,723 B) | **5.54×** |
| Cold-Load Requests | **3** | 39 | **13.0×** | **3** | 42 | **14.0×** |
| WASM Linear Memory (flat) | **2.25 MiB** (2,359,296 B) | 46.13 MiB (48,365,568 B) | **20.5×** | **2.25 MiB** (2,359,296 B) | 55.38 MiB (58,064,896 B) | **24.6×** |
| JS Heap Used (12s + 1s settle) | 9.44 MiB (8.13–11.93) | **6.73 MiB** (6.73–6.76) | 0.71× | 7.81 MiB (6.65–10.13) | **3.80 MiB** (3.80–3.80) | 0.49× |
| JS Heap Total | 24.09 MiB (23.84–24.09) | **8.89 MiB** (8.64–8.89) | 0.37× | 21.02 MiB (20.77–22.52) | **5.00 MiB** (5.00–5.50) | 0.24× |
| Renderer `VmRSS` | **183.7 MiB** (188,144 kB) | 217.2 MiB (222,400 kB) | **1.18×** | **246.7 MiB** (252,636 kB) | 247.3 MiB (253,268 kB) | 1.00× |
| Renderer Peak `VmHWM` | **183.7 MiB** (188,144 kB) | 217.2 MiB (222,400 kB) | **1.18×** | 250.9 MiB (256,896 kB) | **247.7 MiB** (253,600 kB) | 0.99× |
| DOM Nodes | **11** | 202 | **18.4×** | **38** | 666 | **17.5×** |

**What the Blazor vs. Strata numbers show:**
- **Blazor wins on ecosystem and hiring pool; Strata wins on memory ceiling, determinism, and frame budget.**
- On bare metal (`dustyolbones`), Blazor paints its initial HTML shell slightly earlier (28 ms vs. 32 ms FCP), but Strata reaches Time to Interactive **3.13× faster** (145.1 ms vs. 454.7 ms) over **3.81× fewer wire bytes** (551 KiB in 3 requests vs. 2.05 MiB in 39 requests).
- Strata holds a flat **2.25 MiB** of WASM linear memory on both hosts versus Blazor's **46.13–55.38 MiB** (**20.5×–24.6×** smaller). Conversely, Blazor's V8 JS heap is smaller (6.73 MiB vs. 9.44 MiB on bare metal) because Blazor hosts the .NET runtime and managed heap inside WASM linear memory, whereas Strata's WasmGC objects live in V8's managed heap alongside a minimal 11-node DOM.
- On the Meridian static payload itself: `meridian.wasm` is 776,432 B raw (138,502 B gzipped), plus `atlas.bin.gz` (404,085 B prebaked SDF font atlas).

---

### Desktop head-to-head: Strata.jl vs. Dear ImGui, egui, and Qt 6 (`vsync=false`)

**Workload.** A 12-card glassmorphism "Equipment Status" panel at 1440×960. It has a gradient backdrop with three translucent orbs, six clickable SEMI E10 status chips with live counts, a department dropdown, a search box, 12 cards with status and criticality pills, and live countdown timers. The Strata.jl and Qt versions are the apps from an earlier Strata-vs-Qt comparison. The Dear ImGui and egui versions were ported to match the same data, filters, timers and layout. Screenshots of all four are in `shots/`.

The same workload was measured on two hosts, shown one after the other below, in the same way as the browser section above:
- **`dustyolbones` (bare-metal headline, Dec 28, 2026):** AMD Ryzen 9 5950X (16c/32t), 62 GiB RAM, NVIDIA GeForce RTX 3090 (driver 620.85.02, OpenGL 3.3), Omarchy (`Linux 7.3.6-17-omarchy x86_64`), Julia 1.12.7, Strata `1.7.x` `master` `0c454da`. Real GPU rendering.
- **`grok-bot-vm` (software-OpenGL VM data point, Dec 19, 2026):** 8 vCPU Intel Xeon (KVM), no GPU, Mesa `llvmpipe`, Strata `1.5.0` `ea48e4d`.

#### Bare-metal headline: `dustyolbones` (Dec 28, 2026, Strata `1.7.x` `0c454da`)

**Host.** Bare-metal `dustyolbones`: AMD Ryzen 9 5950X (16c/32t), 62 GiB RAM, NVIDIA GeForce RTX 3090/PCIe/SSE2, NVIDIA driver 620.85.02 (OpenGL 3.3.0), Omarchy (`Linux 7.3.6-17-omarchy x86_64`), Julia 1.12.7. Unlike the VM below, every OpenGL path renders on a real GPU.

**Display and vsync setup.** The desktop session is Wayland (Hyprland). The SDL apps (Strata GL, Strata CPU, Dear ImGui) ran through Xwayland with `SDL_VIDEODRIVER=x11`, and Qt ran through Xwayland with `QT_QPA_PLATFORM=xcb`, so Qt was not capped at the 59.95 Hz Wayland refresh. An earlier pass with Qt on its default `wayland;xcb` platform measured a 16.651 ms Qt median, which is that refresh cap. egui ran uncapped on its default Wayland backend. Vsync is off everywhere (`__GL_SYNC_TO_VBLANK=0`; the GL probe reported `swap_interval=0`).

**Versions.**

| Framework | Version / build |
|---|---|
| Strata.jl | `master` `0c454da` (`1.7.x`, after the 1.7.0 release and PR #210), `Project.toml` version 1.7.0, `juliac --experimental --trim=safe`, `lib_source = "system"` |
| Qt 6 QML | Qt 6.12.1 (Arch `qt6-base`/`qt6-declarative` 6.12.1-1), Release |
| Dear ImGui | 1.93.2 WIP (`4ae4a14`), SDL2 + OpenGL3 backend |
| egui | egui/eframe 0.33.3, glow backend, `vsync: false` (rustc 1.100.1) |
| Flutter | Not measured |

**Protocol.** The same as the VM run: TTFF is the median of 15 runs after 2 warm-ups; frame time is the median of 5 runs of 120 frames each, using frames 3–120; peak RSS is the median of 3 runs of 120 frames. Three full passes were run, and pass 3 is reported.

| Metric | Strata.jl GL (`--trim=safe`) | Strata.jl CPU (`--trim=safe`) | Dear ImGui (C++) | egui (Rust) | Qt 6 QML |
|---|---:|---:|---:|---:|---:|
| TTFF, process wall (ms) | 198.25 | **51.92** | 183.32 | 115.48 | 304.36 |
| TTFF, from `main()` (ms) | 143.40 | **23.06** | 137.45 | 83.06 ¹ | 210.39 |
| Frame time median (ms) | 0.305 | 14.225 | **0.213** | 0.299 | 5.552 |
| Frame time p95 (ms) | 0.933 | 15.019 | 1.099 | **0.905** | 5.986 |
| Peak RSS, 120 frames (MiB) | 153.30 | **58.01** | 97.24 | 123.18 | 182.70 |
| Steady-state Julia allocations | **0 B/frame** | **0 B/frame** | not measured | not measured | not measured |

¹ egui's in-process TTFF stops at the end of the first `update()`, before painting and presenting, as in the VM run.

**Strata CPU across versions (same host, same protocol).**

| Strata build (`--trim=safe`) | CPU frame median (ms) | CPU frame p95 (ms) | CPU TTFF, process wall (ms) | CPU peak RSS (MiB) | GL frame median (ms) |
|---|---:|---:|---:|---:|---:|
| `v1.5.0` (`0de1a98`) | 22.531 | 23.569 | 65.18 | 57.66 | 0.316 |
| `v1.7.0` (`d659066`) | 22.181 | 22.535 | 64.76 | 57.14 | 0.328 |
| `master` `0c454da` (`1.7.x`) | **14.225** | **15.019** | **51.92** | 58.01 | 0.305 |

After the hot-path optimizations in PR #210, `master` `0c454da` renders the CPU frame **1.58× faster than `v1.5.0`** and **1.56× faster than `v1.7.0`**, which puts pure software rendering of this 1440×960 panel comfortably above 60 FPS. Strata GL frame time is essentially unchanged across the three builds (0.305–0.328 ms).

What the bare-metal numbers show:

- **Frame time:** on a real GPU, Strata GL (0.305 ms median) is effectively tied with egui (0.299 ms) and beats Dear ImGui on p95 (0.933 ms vs. 1.099 ms), while Dear ImGui has the lowest median (0.213 ms). Strata GL is **18.2× faster than Qt 6 QML** (5.552 ms), even though Strata's 12 cards use real Dual Kawase backdrop blur and the ImGui and egui ports draw translucent tinted cards without backdrop blur. The Dual Kawase blur that cost Strata GL on software OpenGL costs fractions of a millisecond on the RTX 3090.
- **Startup:** the Strata CPU backend still starts fastest (51.92 ms process wall, 23.06 ms from `main()`). egui (115.48 ms) starts faster than Dear ImGui (183.32 ms) and Strata GL (198.25 ms). Qt is slowest (304.36 ms).
- **Memory:** the Strata CPU backend uses the least memory (58.01 MiB). Strata GL (153.30 MiB) is above Dear ImGui (97.24 MiB) and egui (123.18 MiB) and below Qt (182.70 MiB).
- **Allocations:** Strata reports 0 B of Julia allocation per steady frame on both backends.

**Caveats.** Other Julia jobs were active on `dustyolbones` during the run. To work around the Arch font layout, the Dear ImGui and egui harnesses loaded DejaVu Sans (regular and bold) from scratch copies under `/tmp/strata-desktop-bench/fonts/dejavu/`, while Strata and Qt used the host's default system fonts (Strata's Linux font search picks Adwaita Sans first; the fontconfig `sans-serif` default is Liberation Sans). Binary and bundle sizes were not re-measured on this host; the size tables below are from the VM run.

#### Software-OpenGL VM data point: `grok-bot-vm` (Dec 19, 2026, Strata `1.5.0`)

**Host.** Shared Linux VM (`grok-bot-vm`): 8 vCPU Intel Xeon (KVM), Debian 13, Julia 1.12.7. **There is no GPU.** Every OpenGL path renders through Mesa `llvmpipe` (software OpenGL 4.5, Mesa 25.0.7) on one Xvfb display. Frame times therefore measure CPU rasterization cost, not GPU performance. The box is shared, so background load adds noise. Two full passes were run, and pass 2 is reported. An earlier, discarded pass 2 attempt overlapped a stray CPU-bound process. Its Strata GL median was 41.5 ms, with two runs near 22 ms.

**Versions.**

| Framework | Version / build |
|---|---|
| Strata.jl | `master` `ea48e4d` (2026-12-19), `Project.toml` version **1.5.0**, `juliac --experimental --trim=safe`, `lib_source = "system"` |
| Qt 6 QML | Qt 6.8.2 (Debian), Release, QML compiled ahead of time, basic render loop, `setSwapInterval(0)` |
| Dear ImGui | 1.93.2 WIP (`4ae4a14`, 2026-12-18), SDL2 + OpenGL3 backend, `g++ -O3 -DNDEBUG`, `SDL_GL_SetSwapInterval(0)` |
| egui | egui/eframe 0.33.3, glow backend, `cargo build --release`, `vsync: false` |
| Flutter, PySide6, Python ImGui bindings | Not installed on this host, **not measured** |

#### Startup, frame time, memory

Time to first frame (TTFF) is the median of 15 runs after 2 warm-up runs. "Process wall" runs from process spawn to exit after rendering one frame. "From `main()`" is timed inside each app, up to the end of its first frame. Frame time is the median of 5 runs of 120 frames each, using frames 3–120. Vsync is off everywhere.

| Metric | Strata.jl GL (`--trim=safe`) | Strata.jl CPU (`--trim=safe`) | Dear ImGui (C++) | egui (Rust) | Qt 6 QML |
|---|---:|---:|---:|---:|---:|
| TTFF, process wall (ms) | 182.1 | **66.7** | 114.2 | 102.8 | 388.5 |
| TTFF, from `main()` (ms) | 136.3 | **34.5** | 98.0 | 58.5 ¹ | 325.5 |
| Frame time median (ms) | 18.18 | 29.50 | 11.85 | **9.29** | 21.24 |
| Frame time p95 (ms) | 20.31 | 30.34 | 14.45 | **10.33** | 23.09 |
| Peak RSS, 120 frames (MiB) | 183.7 | **57.2** | 122.9 | 122.2 | 251.2 |
| Steady-state Julia allocations | **0 B/frame** | **0 B/frame** | not measured | not measured | not measured |
| App/UI LOC (non-blank, non-comment) | **179** (1 file) | same | 217 ² | 279 ² | 285 (4 files) |

¹ egui's in-process TTFF stops at the end of the first `update()`, before painting and presenting. The other apps include present. Its process-wall figure is comparable.
² Counted over the whole source file, including the benchmark harness that lives in the same file. The harness is a few dozen lines, so these figures slightly overstate the app code. The Strata and Qt counts exclude their separate harness files (83 and 92 lines).

What the numbers show:

- **Frame time:** egui and Dear ImGui are faster per frame than Strata GL on this workload: 9.3 ms and 11.9 ms against 18.2 ms. Strata's cards use real backdrop blur (Dual Kawase) on GL. The ImGui and egui ports draw translucent tinted cards with shadows but no backdrop blur, so the pixel work is not identical. Strata GL is faster than Qt QML (21.2 ms).
- **Startup:** the Strata CPU backend starts fastest (67 ms process wall). Among GL/OpenGL paths, egui (103 ms) and Dear ImGui (114 ms) start faster than Strata GL (182 ms). Qt is slowest (389 ms).
- **Memory:** the Strata CPU backend uses the least memory (57 MiB). Strata GL (184 MiB) sits between Dear ImGui/egui (about 122 MiB) and Qt (251 MiB). `llvmpipe` accounts for a large share of RSS in every GL app.
- **Allocations:** Strata reports 0 B of Julia allocation per steady frame on both backends, in every run. The other frameworks' per-frame allocations were not instrumented.

#### Binary and bundle size (`grok-bot-vm`, Strata `1.5.0`)

"Must ship" means every shared object the process actually loads, plus the executable. It excludes base-system libraries that any Linux desktop already has: glibc, X11/xcb, and the GL/Mesa driver stack. The same rule is applied to every app, using `LD_DEBUG=files`. Qt also counts the non-library files of each loaded QML module.

| Size | Strata.jl GL | Dear ImGui | egui | Qt 6 QML |
|---|---:|---:|---:|---:|
| Bare executable (MiB) | 5.85 | 1.09 | 10.21 (statically linked) | **0.20** |
| Must-ship runtime, dev install (MiB) | 184.9 | 16.9 | **13.4** | 110.0 |
| Must-ship runtime, `tar.xz` (MiB) | 41.6 | 7.4 | **3.6** | 29.8 |

**Strata's trim and bundle story, in detail:**

| Strata.jl Linux bundle | Uncompressed | `tar.xz` | Under 300 MiB? |
|---|---:|---:|---|
| `scripts/package_app.jl` output (simulated for this binary, same copy rules) | 614.1 MiB | 95.0 MiB | **No** |
| Hand-assembled bundle of every Julia library the process maps | 277.3 MiB | 60.1 MiB | Yes, uncompressed |

- `juliac --trim=safe` removes unused Julia code, and the executable itself is 5.85 MiB. The bundle is large because of runtime libraries.
- The current `scripts/package_app.jl` copies all of `lib/julia/` except LLVM, codegen and clang. That includes `sys.so` (299.6 MiB), which a trimmed executable does not need. It also copies symlinked libraries as separate full copies (`follow_symlinks=true`), for example three copies of `libopenblas64_`.
- The hand-assembled bundle keeps only mapped libraries and is 277.3 MiB. That figure **includes** Julia's `libLLVM.so.18.1jl` (105.5 MiB) and `libjulia-codegen` (77.4 MiB). Both are mapped at runtime, and removing LLVM makes the binary fail with `libLLVM.so.18.1jl: cannot open shared object file`. It still contains OpenBLAS (34.2 MiB), gfortran (9.6 MiB) and libstdc++ (20.4 MiB), which are candidates for further trimming.
- The earlier Strata-vs-Qt comparison quoted 97.6 MiB for a lean Strata bundle. That method counted `libLLVM` as a base-system library, which understates what has to ship. The table above does not do that.
- Peak RSS from the hand-assembled bundle was 184.5 MiB (GL) and 57.6 MiB (CPU), the same as the dev install.

So the sub-300 MiB target is met by a hand-assembled Linux bundle (277 MiB) but **not** by the current packaging script (614 MiB). Dear ImGui (16.9 MiB) and egui (13.4 MiB) ship far less.

## Architecture and platform comparison

| Dimension | Strata.jl | Blazor WASM | Dear ImGui | egui | Qt 6 | Flutter |
|---|---|---|---|---|---|---|
| Language | Julia | C# (.NET 9) | C++ (C, Python and other bindings exist) | Rust | C++ with QML/JS; PySide/PyQt for Python | Dart |
| UI model | Immediate-mode: app re-describes widgets each frame; Strata keeps widget state | Retained component tree (Razor / DOM diffing) | Immediate-mode | Immediate-mode | Retained scene graph (Qt Quick) or retained widgets (Qt Widgets) | Retained widget tree, rebuilt declaratively |
| Memory management | Julia GC; 0 B/frame steady state avoids GC during rendering | .NET GC inside WASM linear memory (46–55 MiB) | Manual/RAII, no GC | Ownership/borrow checker, no GC | Manual/RAII in C++; QML objects owned by JS engine / QObject tree | Dart GC |
| Memory safety of app code | Julia is bounds-checked and GC-managed (`unsafe_*`/`ccall` not needed in app code) | Managed C# (safe unless `unsafe`) | Undefined behavior possible (use-after-free, overflow) | Memory-safe unless `unsafe` is used | Undefined behavior possible in C++ | Dart is memory-safe |
| WebAssembly | Yes: WasmGC via `WasmTarget.jl`, Chrome/Edge only per docs. Meridian runs live | Primary target (.NET runtime on WASM + DOM) | Yes, via Emscripten (official example) | Yes, first-class web target (`eframe` web) | Qt for WebAssembly | Flutter web (JS or Wasm) |
| Mobile | Not a target | Via browser / MAUI Blazor Hybrid | Used in games/tools; no official mobile toolkit | Possible via eframe; not a primary target | Qt for Android/iOS | Primary strength (Android/iOS) |

The non-measured competitor rows summarize each project's documented positioning.

### GC behavior during rendering

Strata runs on Julia's garbage collector. Its rendering path is written to avoid allocating in steady state, and the benchmark harness measured **0 B/frame** on both backends in every run. With nothing allocated, steady frames do not trigger GC pauses. Startup and interaction (for example, typing into the search box) can still allocate. Dear ImGui and egui have no GC. Blazor WASM runs the .NET GC inside its 46–55 MiB linear memory heap. Qt QML uses a JS engine with GC for QML/JS code, and Flutter uses the Dart GC.

### Domain logic

Strata apps are ordinary Julia programs. UI code can call Julia numerical and data code directly in the same process and the same language. The Meridian dashboard computes its solar series, daily energy, peak power and capacity factor in Julia next to the UI code.

**SQL:** Strata.jl has no SQL feature. A search of `master` (`ea48e4d`) and every remote branch found none. The only `sql` matches are byte sequences inside binary media files. This page therefore makes no SQL claim. Database access would come from Julia packages, and whether those survive `--trim=safe` has not been verified here.

**Meridian scope:** Meridian is a demo. Its data is *simulated*: a week of five-minute readings for three fictional sites. The inspection form is a sample that keeps edits in memory. It shows the UI style and the Wasm pipeline, not a deployed enterprise system.

## Where each competitor is ahead

- **Blazor WASM:** massive .NET ecosystem, enterprise tooling, hiring pool, and standard HTML/CSS/DOM interoperability across all browsers.
- **Dear ImGui:** smaller desktop must-ship footprint (16.9 MiB vs 184.9 MiB on the dev install), the lowest bare-metal GL frame median on this workload (0.213 ms vs. Strata GL's 0.305 ms on `dustyolbones`; also faster on the `llvmpipe` VM), and a very widely used C++ ecosystem for tools and games.
- **egui:** on bare metal (`dustyolbones`) effectively tied with Strata GL on frame time (0.299 ms median and 0.905 ms p95, vs. Strata GL's 0.305 ms and 0.933 ms) and faster to start than Strata GL; fastest desktop frames on the `llvmpipe` VM (9.29 ms median). Smallest desktop must-ship footprint (13.4 MiB, `tar.xz` 3.6 MiB), Rust's compile-time memory safety, and a first-class web target.
- **Qt 6:** smallest executable (0.20 MiB), and a mature platform with accessibility, input methods, internationalization, designers and long-term support. Its QML model suits large retained UI teams.
- **Flutter:** mobile and web reach from one Dart codebase, plus a large widget and package ecosystem. Not measured here.
- **Strata.jl:** wins on memory ceiling (2.25 MiB flat WASM linear memory vs. Blazor's 46–55 MiB; 58 MiB CPU desktop RSS on bare metal), determinism (0 B/frame steady-state allocations), fast browser TTI (145 ms bare-metal vs. Blazor's 455 ms) and CPU-backend startup (52 ms bare-metal), bare-metal GL frames tied with egui (0.305 ms vs. 0.299 ms) and 18.2× faster than Qt 6 QML (5.552 ms), fewest lines for the equipment panel (179), and one Julia codebase for both UI and numerical logic across desktop and WasmGC.

## Reproducing

Sources, scripts and raw JSON (on the benchmark machines):

- Desktop (`grok-bot-vm`): `strata_app/`, `imgui_app/`, `egui_app/`, `/workspace/qt-vs-strata-bench/qt_app`, `scripts/bench_runtime.py`, `scripts/footprint_cmp.py`, `scripts/bundles.py`, `scripts/sizes.py`, `results.json`
- Desktop bare-metal (`dustyolbones`): `/tmp/strata-desktop-bench/`, containing `strata-comparison-matrix/` (`strata_app/`, `imgui_app/`, `egui_app/`), `qt-vs-strata-bench/qt_app`, `bench_runtime.py`, the pass results `results-pass1-x11.json`, `results-pass2-x11.json` and `results-pass3-x11.json` (pass 3 reported), `results-qt-xcb.json`, and the earlier-version runs `results-v1.5.0.json` and `results-v1.7.0.json` (built from `Strata-v1.5.0/` and `Strata-v1.7.0/`)
- Blazor WASM vs. Strata WASM (bare-metal `dustyolbones`): `/workspace/blazor-meridian-benchmark-dustyolbones/blazor-results.json`
- Blazor WASM vs. Strata WASM (VM `grok-bot-vm-380052420`): `/workspace/blazor-meridian-benchmark/blazor-results.json`
