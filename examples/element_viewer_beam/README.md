# Strata Element Viewer — Electron Beam Variant

Native 2-process variant of Strata's Periodic Table Element Viewer (`examples/element_viewer/`), pairing a `0 B/frame` `--trim=safe` Strata UI with an untrimmed stock-Julia [`NeXLCore.jl`](https://github.com/usnistgov/NeXLCore.jl) Monte Carlo worker over `ShmBridge`.

The original Element Viewer (`examples/element_viewer/`, `examples/element_viewer.jl`, and `examples/web/element_viewer/`) is untouched so its WasmGC build stays independent.

## Setup (Worker Environment)

Instantiate the isolated worker environment once (`NeXLCore` + `CRlibm` require `make` and `gcc`):

```bash
julia --startup-file=no --project=examples/element_viewer_beam/worker -e 'using Pkg; Pkg.add("NeXLCore"); Pkg.instantiate()'
```

## Launch Commands

### 1. Run Viewer (auto-spawns the NeXLCore worker)
```bash
julia --startup-file=no --project=. examples/element_viewer_beam.jl --backend=gl --tab=beam
```

Useful flags:
- `--tab=beam` / `--tab=table`: start on Electron Beam or Periodic Table tab
- `--element=29`: initial element atomic number `Z` (default `29`, Cu)
- `--kev=20.0`: initial beam energy in keV (`1.0..30.0`)
- `--no-spawn`: do not auto-spawn the worker (shows Kanaya–Okayama fallback)
- `--with-worker`: in `--headless` mode, spawn the worker and wait for live frames before running
- `--worker-timeout-s=25`: max seconds `--with-worker` waits for the first live worker frame
- `--shm=/name`: create (as host) or attach (with `--attach`) to a named shared-memory region
- `--attach`: attach to an existing `--shm=/name` region instead of creating it (falls back to no-worker UI if missing)

On startup on Linux, the viewer unlinks stale `/dev/shm/strata_evb_<pid>` segments whose owner PID is dead, and automatically respawns a crashed spawned worker (up to 4 retries with exponential backoff).

### 2. Run Viewer + Worker Standalone (two terminals, matching `--shm=` name)
```bash
# Terminal 1 (host viewer creates /strata_evb_custom without auto-spawning):
julia --startup-file=no --project=. examples/element_viewer_beam.jl --backend=gl --tab=beam --no-spawn --shm=/strata_evb_custom

# Terminal 2 (worker attaches to /strata_evb_custom):
julia --startup-file=no --project=examples/element_viewer_beam/worker \
    examples/element_viewer_beam/worker/beam_worker.jl --shm=/strata_evb_custom
```

### 3. Build & Smoke-Test Trimmed Binary (`juliac --trim=safe`)
```bash
julia --startup-file=no --project=. scripts/build_element_viewer_beam_trimmed.jl
./build/strata_element_viewer_beam --headless --backend=cpu --frames=20 --tab=beam
```

### 4. Physics Validation & E2E Benchmark
```bash
# Worker-side NeXLCore validation (C, Al, Cu, Au @ 20 keV + Air 20 keV)
julia --startup-file=no --project=examples/element_viewer_beam/worker \
    examples/element_viewer_beam/worker/validate_worker.jl

# 2-process E2E frame-time, 0 B/frame, and worker-GC benchmark
julia --startup-file=no --project=. examples/element_viewer_beam/bench_e2e.jl
```

## ShmBridge Protocol Layout

Defined in `beam_protocol.jl` (`beam_shm_spec()`):
- **Host → Worker (`ShmCommand` ring, cap 64):**
  - `SHM_CMD_SET_PARAM` (`param_id = 1`): `arg_i64 = (gen << 16) | Z`, `arg_f64 = energy_kev`, `arg_f64_2 = density_g_cm3`
  - `SHM_CMD_SET_PARAM` (`param_id = 2`): pause (`1`) / resume (`0`)
  - `SHM_CMD_RESET`, `SHM_CMD_SHUTDOWN`
- **Worker → Host (triple-buffered `ShmBridge`, 16 `Float64` scalars + 3 `Float64` series × 8192):**
  - Scalars `1..16`: `Z`, `E_kev`, `gen`, `n_sim`, `n_bse`, `eta`, `max_depth_um`, `mean_depth_um`, `r_ko_um`, `n_tracks`, `n_points`, `gc_pct`, `alloc_mbs`, `steps_per_s`, `rss_mib`, `batch_done`
  - Series (`n_points <= 8192`, up to 150 tracks × 50 vertices): `xs = x_um`, `ys[1] = z_um`, `ys[2] = e_norm (E/E0)`, `ys[3] = signed track_id (+ absorbed, - BSE)`
- **Graceful Fallback:** When no worker is attached yet, Electron Beam mode displays `"Starting NeXLCore worker..."` and the native `0 B/frame` Kanaya–Okayama range (`R_KO`) fallback. If a previously connected worker stalls or dies (`shm_worker_alive` false or supervised PID mismatch), it drops back to the `R_KO` fallback with `WORKER STALLED / GONE` until a respawned worker publishes. The viewer never blocks.

## Credits & References

- **Monte Carlo physics:** NIST [`NeXLCore.jl`](https://github.com/usnistgov/NeXLCore.jl) (Unlicense) by Nicholas Ritchie (`Liljequist1989` elastic scattering + `JoyLuo` Bethe energy loss).
- **Atomic masses:** IUPAC / CIAAW *Standard Atomic Weights of the Elements 2021* (Prohaska et al., *Pure Appl. Chem.* 94(5), 573–600, 2022) and AME2020 longest-lived isotope mass numbers.
- **Densities (298.15 K, 1 atm):** NIST Chemistry WebBook / CRC Handbook (graphite for C; 298 K 1 atm gas densities for gases; theoretical predictions flagged `density_estimated = true` for At, Fr, Fm–Lr, and `Z >= 104`).
- **Air benchmark reference:** CASINO v2.48 walkthrough (~6.25 mm for 20 keV electrons in air); `validate_worker.jl` models dry air (`N 0.7553 / O 0.2318 / Ar 0.0128 / C 0.0001` by mass, density `0.001204 g/cm^3`).

## Known Limits

- `NeXLCore.Liljequist1989` spline tables cover `Z = 1..92` and `Berger1982` mean ionization potential covers `Z = 1..100`; the worker falls back to `ScreenedRutherford` for `Z > 92` and `Sternheimer1964` for `Z > 100`.
- Pure-element targets use standard-state 298.15 K density regardless of the Periodic Table tab's temperature slider.
- Superheavy elements (`Z >= 104`) use theoretical density predictions and display a `SUPERHEAVY` warning banner.
- `beam_app.jl` includes `../element_viewer/element_viewer_app.jl` at top level, so loading both `element_viewer.jl` and `element_viewer_beam.jl` in the same Julia process would redefine `ElementViewer` constants; run them in separate processes.
