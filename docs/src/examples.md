```@meta
CurrentModule = Strata
```

# Examples Gallery

Strata includes **11 complete reference applications** under `examples/`, each compiling cleanly under `juliac --experimental --trim=safe` and running at `0 B/frame` steady-state allocations, plus the `0 B/frame` **Periodic Table Element Viewer** (`./run.sh element-viewer`).

> **Video + Synced Code:** Explore interactive recordings paired with their exact source functions in the **[Showcase Gallery](@ref showcase_gallery)**, starting with the featured **Periodic Table Element Viewer**.

---

## 1. Core Demo (`./run.sh demo`)

Showcases immediate-mode layout, virtualized `10,000`-row scroll lists, live telemetry plots, stress rendering, and themes.

<div class="sg-grid-2">

![Core Demo Screenshot](assets/manual/app_demo.png)

![Core Demo Live Video](assets/manual/app_demo_live.mp4)

</div>

---

## 2. RGA Spectrum Analyzer (`./run.sh rga`)

Residual Gas Analyzer mass-spectrometry tool with Log10 bar plots, `N2`/`O2`/`Ar` peak markers, air-ratio indicators, and vacuum regime gauges.

![RGA Spectrum Analyzer](assets/manual/app_rga.png)

---

## 3. Vacuum Telemetry Monitor (`./run.sh vacuum`)

Real-time chamber/foreline pressure monitor with Log10/Linear toggle, alarm thresholds, and live event logging.

![Vacuum Telemetry Monitor](assets/manual/app_vacuum.png)

---

## 4. Vacuum Units & Gauge Utility (`./run.sh vtools`)

Interactive vacuum unit converter (`Torr`, `mbar`, `Pa`, `atm`, `psi`, `mTorr`) with sortable table and regime scale plot.

![Vacuum Units & Gauge Utility](assets/manual/app_vtools.png)

---

## 5. ParticleLife 2D Simulation (`./run.sh plife`)

Interactive 6-species particle-physics sandbox powered by a `0 B/step` uniform spatial grid (`PLIFE_MAX_N = 2400`), fading trail ring buffers, named presets (`Symbiosis`, `Chains`, `Clusters`, `Snakes`, `Chaos`, `Reset`, `Randomize`), click-and-drag `6x6` attraction/repulsion matrix editor, spatial density heatmap, and live kinetic energy plot.

<div class="sg-grid-2">

![ParticleLife 2D Screenshot](assets/manual/app_plife.png)

![ParticleLife 2D Live Video](assets/manual/app_plife_live.mp4)

</div>

---

## 6. Vacuum & Thermal Process HMI (`./run.sh hmi`)

Industrial P&ID schematic with interactive valves, rotary gauges, interlock annunciators, and linked Dual-Y + Log10 `C1`/`C2` cursor plots.

<div class="sg-grid-2">

![Vacuum & Thermal HMI Screenshot](assets/manual/app_hmi.png)

![Vacuum & Thermal HMI Live Video](assets/manual/app_hmi_live.mp4)

</div>

---

## 7. Strata Studio (`./run.sh studio`)

All-in-one IDE, visual `.sgui` Designer, HSV Theme Inspector, and Remote Live Attach client.

![Strata Studio](assets/manual/app_studio.png)

---

## 8. SHM Dual-Process Workbench (`./run.sh shm-lab`)

Trimmed Strata frontend paired with a stock-Julia worker over zero-copy shared memory (POSIX and Windows; 2D heatmap + `Plot v3` + `LogRing`, with a 4-simulation menu: Wave, Lorenz, Gray-Scott, and Spectrum).

![SHM Dual-Process Workbench](assets/manual/app_shm_lab.png)

---

## 9. Interactive Widget Gallery (`./run.sh gallery`)

Four-tab interactive showcase of all Milestone 11 desktop widgets (`ui_knob!`, `ui_range_slider!`, `ui_radio_group!`, `begin_popover!`, `ui_badge!`, `ui_separator!`, `ui_text_wrapped!`, `begin_disabled!`), Plot v4 (`PLOT_AREA`, `PLOT_STEP`, `y ± σ` error bands, clickable legend), resizable tables, 2D `ScrollArea`, `EditHistory` Undo/Redo + Find, theme presets, and live `ui_app_metrics!` telemetry.

![Interactive Widget Gallery](assets/manual/app_gallery.png)

---

## 10. Complete Platform Showcase (`./run.sh showcase`)

Six-tab flagship of Milestones 1–13 plus `SpriteQuad`: controls, live plots and heatmaps, tables and trees, a canvas with sprites, and the desktop shell. The `./run.sh showcase` launcher adds `--backend=gl --idle-wait`, `./run.sh showcase-trim` builds `build/strata_showcase`, and `./run.sh package showcase` writes a portable bundle under `build/dist/` (`showcase`, `showcase-trim`, and `package` are `./run.sh`/POSIX-only; on Windows, run `examples/showcase.jl` or `scripts/build_showcase_trimmed.jl` directly via `julia`).

---

## 11. Glassmorphism Starship Console (`./run.sh starship`)

Sci-fi bridge console showcasing the public [`GlassStyle`](@ref) API (`begin_glass_panel!`, Dual Kawase backdrop blur on OpenGL 3.3, translucent tint fallback on CPU) over an animated parallax starfield, drifting nebula wisps, and an orbiting ringed planet. Includes warp and thruster controls, budget-constrained Shields/Reactor/Weapons/Engines power allocation, tactical radar sweep with contacts, scrolling subspace waveforms, and Green/Yellow/Red alert-state lighting (`./run.sh starship-trim` builds `build/strata_starship`).

## Meridian solar production

[Try Meridian in your browser](@ref demo_meridian) or [watch the walkthrough and view its source](gallery/meridian.md).

Run `./run.sh meridian` for a responsive operations dashboard with simulated
solar generation. Compare three sites across a week, inspect five-minute
samples, and switch between four UI densities and two themes. The same
application runs with `julia --project=. examples/meridian.jl`.
