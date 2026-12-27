```@meta
CurrentModule = Strata
```

# AOT Compilation (`--trim=safe`) & SHM Worker Bridge

Strata compiles to standalone `~3–4 MiB` native binaries via Julia `1.12+` `juliac --experimental --trim=safe`. When your application also needs arbitrary stock-Julia packages (DataFrames, DifferentialEquations, ML, HTTP), pair a trimmed Strata frontend ([`SHM_HOST`](@ref)) with a stock-Julia worker ([`SHM_WORKER`](@ref)) over OS shared memory (POSIX `/dev/shm` and Windows) ([`ShmBridge`](@ref)).

---

## 1. Building Trimmed Native Binaries

**Concept:** Keep all frame-loop code concrete, `isbits`, and statically dispatched (no `Any` containers, no runtime `eval`, no external Julia package dependencies beyond `SDL2_jll`/`FreeType2_jll`, and zero JLLs loaded in `lib_source = "system"` trim builds). Build and verify any of the 10 native binaries:

```bash
./run.sh trim          # Core Strata demo (~3-4 MiB native binary)
./run.sh gallery-trim  # Interactive Widget & Milestone 11 Gallery
./run.sh showcase-trim # Complete Platform Showcase
./run.sh rga-trim      # RGA Spectrum Analyzer
./run.sh vacuum-trim   # Vacuum Telemetry Monitor
./run.sh vtools-trim   # Vacuum Units & Gauge Utility
./run.sh plife-trim    # ParticleLife 2D Simulation
./run.sh hmi-trim      # Vacuum & Thermal Process HMI
./run.sh studio-trim   # Strata Studio IDE + Designer
./run.sh shm-lab-trim  # SHM Dual-Process Workbench
```

**Key Takeaways:**
- Every Core type (`DrawCommand`, `PlotSeriesView`, `WidgetID`, `Theme`) is `isbits` or backed by preallocated typed buffers so `juliac --trim=safe` tree-shakes unused runtime code cleanly.

### Downstream JuliaC bundles on macOS

On macOS, add the following table to the application's `Project.toml` so
JuliaC and AppBundler use the same compile-time preference. For a local
build only, put `lib_source = "bundled"` under `[Strata]` in
`LocalPreferences.toml` instead. Other platforms keep their default JLL path.

```toml
[preferences.Strata]
lib_source = "bundled"
```

With Xcode Command Line Tools installed, build the instantiated app project.

```bash
juliac --output-exe my_app --bundle build --experimental --trim=safe .
```

JuliaC bundles SDL2, FreeType and Bzip2. During a trimmed macOS build,
Strata records the FreeType and Bzip2 artifact hashes from the resolved JLL
packages. At startup it opens Bzip2 before FreeType from the relocated depot.
This avoids compiling the lazy Bzip2 initializer. SDL2 uses its normal JLL
wrapper. Keep the entire bundle together and leave `JULIA_DEPOT_PATH` unset
when checking relocation. No post-build staging hook is required.

To test this path from the Strata checkout with `juliac` on your path, run
`./scripts/check_macos_juliac.sh`. It builds a small app, moves the bundle
and checks the library paths reported by the macOS dynamic loader.

#### Optional system-library packaging

For applications that explicitly need system mode, in a temporary copy of your app
project, set `lib_source = "system"` under `[Strata]` in `LocalPreferences.toml`
and compile with `juliac --output-exe my_app --bundle build --experimental --trim=safe .`.
JuliaC stores artifacts under hashed directories. System mode loads SDL2 and
FreeType by filename, so stage the libraries in the bundle's `lib` directory
before signing or distributing the application.

Run this packaging script with `julia --project=. package.jl` from the instantiated
app project on the target Mac with Xcode Command Line Tools installed.

```julia
scripts = joinpath(dirname(dirname(Base.find_package("Strata"))), "scripts")
include(joinpath(scripts, "StrataBuild.jl"))
StrataBuild.bundle_native_dependencies!("build")
run(`build/bin/my_app --headless --backend=cpu --frames=5`)
```

Use a fresh bundle with `bin/` and `lib/` directories. The helper uses the
project manifest to discover JLL libraries, follows non-system dependencies
with `otool`, rewrites references relative to the loading library, and ad hoc
signs the staged copies. It assumes the JuliaC executable searches
`@executable_path/../lib`. Keep the helper out of the compiled application.

### Packaging & GitHub Release Bundles

On Linux and macOS (note: macOS has so far been tested only in CI on GitHub-hosted runners, not on real Mac hardware; real Mac hardware testing is coming), `./run.sh package <app>` (`scripts/package_app.jl`) packages a `--trim=safe` binary, its Julia runtime libraries (`lib/` and `lib/julia/`), bundled `assets/fonts/`, and a top-level launcher script setting `LD_LIBRARY_PATH` / `DYLD_LIBRARY_PATH` into `build/dist/<bin>-<os>-<arch>.tar.gz` (excluding host driver/system libraries such as `libSDL2`, `libfreetype`, `libGL`, `libX11`, and `libwayland`).

On a `v*` tag push, [`.github/workflows/release.yml`](https://github.com/dustinthomas/Strata.jl/blob/master/.github/workflows/release.yml) builds Linux `x86_64` `--trim=safe` archives (`strata_demo-linux-x86_64.tar.gz`, `strata_gallery-linux-x86_64.tar.gz`, `strata_studio-linux-x86_64.tar.gz`, and `strata_hmi-linux-x86_64.tar.gz`) and the Windows standalone demo bundle (`strata-demos-windows-x86_64.zip` via `scripts/build_apps.jl`). Extracting and running `./<bin_name>` on another Linux machine requires host `libSDL2-2.0.so.0`, `libfreetype.so.6`, OpenGL 3.3 for `BACKEND_GL` (or `--backend=cpu`), and a compatible `glibc` (`JULIA_CPU_TARGET` is not overridden by the build scripts). On Windows, see [Standalone Windows Demo Executables](@ref windows_demos) for `.\run.ps1 build-apps` and [Windows Setup](../windows_setup.md) for manual trimmed `.exe` DLL staging.

---

## 2. Dual-Process SHM Worker Architecture

**Concept:** A trimmed Strata UI (`SHM_HOST`) spawns or attaches to a stock-Julia worker (`SHM_WORKER`) via [`shm_spawn_worker`](@ref) and [`ShmBridge`](@ref) over a lock-free shared-memory ring buffer ([`ShmCommand`](@ref), [`shm_send_cmd!`](@ref), [`shm_poll_cmd!`](@ref), [`shm_push_log!`](@ref), [`shm_drain_logs!`](@ref)). Even if the stock-Julia worker pauses for a 500 ms GC cycle, the UI stays locked at 60 FPS with `0 B/frame`.

```julia
# Host side (trimmed binary):
# - Reads zero-copy 2D field & 1D waveform slices from ShmBridge
# - Sends slider/button commands via shm_send_cmd!
# - Drains worker logs via shm_drain_logs!

begin_dock_space!(ui, widget_id("shm_dock"), ds; weight = 1.0f0)
    # Left pane: Worker Controls (Frequency, Damping, Amplitude, Pause/Reset, GC Stall button)
    # Top-center: 2D PDE Field via ui_heatmap! (zero-copy Texture2D)
    # Top-right: Wave Cross-Section via ui_plot! (zero-copy Plot v3)
    # Bottom: Worker Log Stream via ui_text_area! + LogBuffer
end_dock_space!(ui)
```

![SHM Workbench Architecture & UI](../assets/manual/guide_shm_workbench.png)

![Live 60 FPS SHM Workbench Video](../assets/manual/shm_workbench_live.mp4)

**Key Takeaways:**
- Commands travel `UI -> Worker` through [`shm_send_cmd!`](@ref) / [`shm_poll_cmd!`](@ref); telemetry, 2D fields, and logs travel `Worker -> UI` without serialization overhead.
- Run `./run.sh shm-lab` to launch the interactive dual-process workbench locally.
- Use `./run.sh shm-sysimage` to build a precompiled Model 2 worker sysimage (`--check-only` to validate without `PackageCompiler`).
- `ShmBridge v2` adds `shm_publish_table!`/`shm_reader_table_cell`, async RPC (`shm_send_rpc!`, `shm_rpc_progress`, `shm_rpc_cancel!`), and worker crash supervision (`shm_check_and_restart!`).
- When supervising via [`ShmWorkerProcess`](@ref) and [`shm_check_and_restart!`](@ref), POSIX commands run under `/bin/sh -c` (shell-quote paths/arguments, and use `exec <program> ...` so `wp.pid` tracks the worker rather than a subshell; compound commands track the subshell PID). Log lines are capped at 512 bytes, log truncation/rotation resets `log_offset`, and consecutive restarts use exponential backoff (`backoff_base_s` .. `backoff_max_s`) with budget reset after `reset_window_s`.

---

## 3. Switching simulations

The workbench **Simulation** dropdown sends the existing [`SHM_CMD_SET_PARAM`](@ref) command with `param_id = 4`. `arg_f64` is the simulation id. The trimmed host does not load the solver packages. The stock-Julia worker (`examples/shm_worker.jl`) reads that command from the same ring the sliders already use. The wave field stays the default (`0`).

| id | Simulation | Package | Heatmap | Plot |
| --- | --- | --- | --- | --- |
| 0 | Two-source wave | none (built in) | Interference field | Cross-section of both sources |
| 1 | Lorenz attractor | DifferentialEquations.jl | Visit density in the x-z plane | Recent phase curves, x against z and y |
| 2 | Gray-Scott reaction-diffusion | DifferentialEquations.jl | `v` field | Center-row `u` and `v` |
| 3 | Live spectrum | FFTW.jl | Scrolling spectrogram | Magnitude (dB) and a decaying peak hold |

FFTW is the third simulation because it is a real numerical library with no ODE solver, and a spectrum is already a heatmap plus a line plot. Agents.jl or Graphs.jl would need an extra mapping onto those two views and a larger dependency tree.

FFTW.jl binds libfftw, which is GPL. Strata is Apache-2.0. libfftw is loaded only from the optional example environment, `examples/shm_worker_env`.

Sliders keep the same three command ids (`1`, `2`, `3`). Their labels and ranges follow the active simulation: frequency / damping / amplitude, then σ / ρ / β, feed / kill / diffusion, and tone / ratio / chirp.

### Run each simulation

Install the worker environment once. It is a separate project. Strata's own `Project.toml` declares only `SDL2_jll` and `FreeType2_jll` (and trimmed binaries load zero JLLs).

```bash
julia --project=examples/shm_worker_env -e 'using Pkg; Pkg.instantiate()'
./run.sh shm-lab
```

Pick **Wave**, **Lorenz**, **Gray-Scott**, or **Spectrum** in the dropdown. The first time you pick Lorenz or Gray-Scott, the worker compiles DifferentialEquations. The first time you pick Spectrum, it compiles FFTW. The UI keeps drawing; the worker heartbeat continues during that compile. Later switches reuse the loaded packages. If that environment is not instantiated, or the package fails to load, the worker stays on the wave and the dropdown follows it. The status line then says to instantiate `examples/shm_worker_env`. A step that fails after the package has loaded also returns to the wave, and the status line names that error instead of the instantiate hint. Lorenz and Gray-Scott take `RK4` and `Euler` from `OrdinaryDiffEqLowOrderRK`. Lorenz then integrates 12 000 RK4 steps, and Gray-Scott 32 000 Euler steps, before the first painted frame, so the heatmap opens on the attractor and the worm field. The spectrum PNG is one full 128-row waterfall.

Headless runs of the trimmed binary can select a simulation without the mouse. Give a heavy simulation a long `--sim-timeout-s` so the first compile can finish, and `--min-steps` so the worker has time to fill the picture before exit. `--dump` must be an absolute path made of letters, digits, `/`, `.`, `_`, and `-`. The worker writes one heatmap PNG.

```bash
./run.sh shm-lab-trim   # builds build/strata_shm_workbench, checks the wave IPC path, and checks 0 B/frame for each simulation dropdown
./build/strata_shm_workbench --headless --with-worker --backend=cpu --frames=30 --sim=wave
./build/strata_shm_workbench --headless --with-worker --backend=cpu --frames=20 \
    --sim=lorenz --sim-timeout-s=900 --min-steps=300 --dump=/tmp/shm-lorenz.png
./build/strata_shm_workbench --headless --with-worker --backend=cpu --frames=20 \
    --sim=gray-scott --sim-timeout-s=900 --min-steps=200 --dump=/tmp/shm-gray-scott.png
./build/strata_shm_workbench --headless --with-worker --backend=cpu --frames=20 \
    --sim=spectrum --sim-timeout-s=900 --min-steps=128 --dump=/tmp/shm-spectrum.png
```

Interactive equivalents are `./run.sh shm-lab --sim=lorenz`, `--sim=gray-scott`, and `--sim=spectrum`. Names `wave`, `lorenz`, `gray-scott`, and `spectrum` match ids `0` through `3`.

### First-run compile time

Measured on an AMD Ryzen 9 5950X, 62 GiB RAM, Linux, Julia 1.12.7, after `Pkg.instantiate()` had already downloaded and precompiled the worker environment. The clock is the first `using` plus one integrator step (Lorenz, RK4) or one planned real FFT, in a fresh process whose project is `examples/shm_worker_env`. A second process is the warm figure.

| Package | Cold | Warm |
| --- | --- | --- |
| DifferentialEquations.jl | 10.7 s | 10.1 s |
| FFTW.jl | 0.23 s | 0.23 s |

The workbench spawns `--project=examples/shm_worker_env` when that directory contains a `Manifest.toml`, so the first dropdown switch reuses this cache. With no Manifest it spawns `--project=.` and stays on the wave. Requiring the same packages from Strata's root project precompiles them a second time: DifferentialEquations took 606 s on this machine before it could take a step.

Those numbers are this machine only. A laptop will take longer. The trimmed UI's frame loop is not part of that compile.

### Sysimage

`./run.sh shm-sysimage` precompiles the Strata wave worker. `--check-only` validates the workload without PackageCompiler. That image does not include DifferentialEquations or FFTW.

To skip the heavy first switch as well, build a sysimage from the worker environment and start the worker under it yourself. Attach the trimmed UI with `--no-spawn`:

```bash
julia --project=examples/shm_worker_env -e 'using Pkg; Pkg.add("PackageCompiler")'
julia --project=examples/shm_worker_env -e 'using PackageCompiler; create_sysimage([:Strata, :DifferentialEquations, :OrdinaryDiffEqLowOrderRK, :FFTW]; sysimage_path="build/shm_worker_sims.so", project="examples/shm_worker_env")'
julia --sysimage=build/shm_worker_sims.so --project=examples/shm_worker_env \
    examples/shm_worker.jl --shm=/strata_demo
./run.sh shm-lab --no-spawn --shm=/strata_demo
```

The host binary stays the `--trim=safe` build. Only the worker process loads the sysimage.
