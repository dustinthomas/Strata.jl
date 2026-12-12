```@meta
CurrentModule = Strata
```

# [Standalone Windows Demo Executables](@id windows_demos)

Strata ships standalone Windows x64 (`windows-x86_64`) demo executables built with `PackageCompiler.create_app`. They bundle the Julia runtime, `SDL2_jll`, `FreeType2_jll`, and fallback fonts (`assets/fonts/`) in one self-contained directory so you can run the demos on Windows **without installing Julia** and **without running `.\run.ps1 setup-deps`** (`build\win-deps`).

## Downloading and Running a Release Bundle

1. Open the [Strata.jl Releases](https://github.com/dustinthomas/Strata.jl/releases) page and download `strata-demos-windows-x86_64.zip`.
2. Right-click the `.zip` file, choose **Extract All...**, and extract it to a folder (for example, `C:\StrataDemos\`).
3. Open `strata-demos-windows-x86_64\bin\` and double-click any `.exe`, or launch it from PowerShell / Command Prompt:

```powershell
cd C:\StrataDemos\strata-demos-windows-x86_64
.\bin\strata_gallery.exe
```

| Executable | Application |
| :--- | :--- |
| `bin\strata_gallery.exe` | Interactive Widget Gallery |
| `bin\strata_studio.exe` | Strata Studio / Inspector |
| `bin\strata_hmi.exe` | Vacuum & Thermal Process HMI |
| `bin\strata_demo.exe` | Core Strata Demo |
| `bin\strata_rga.exe` | RGA Spectrum Analyzer |
| `bin\strata_vacuum.exe` | Live Vacuum Telemetry Monitor |
| `bin\strata_vtools.exe` | Vacuum Units & Gauge Utility |
| `bin\strata_plife.exe` | ParticleLife 2D Simulation |

### Common CLI Flags

- `--backend=gl`: OpenGL 3.3 Core GPU backend (default for most demos).
- `--backend=cpu`: Pure-Julia CPU software rasterizer (useful on machines without OpenGL 3.3 drivers).
- `--help`: Print application-specific options.

> [!NOTE]
> Unsigned executables downloaded from the internet may trigger a Windows SmartScreen prompt on first launch; choose **More info → Run anyway** if you trust the release.

## Building Locally on Windows

To build the standalone apps from a local Strata checkout on Windows (requires Julia `1.12+`):

```powershell
# Build all 8 demos into build\apps\strata-demos-windows-x86_64\ and zip to build\dist\strata-demos-windows-x86_64.zip
.\run.ps1 build-apps

# Build a single demo (for example, gallery)
.\run.ps1 build-apps gallery

# Build each demo into its own separate bundle and zip
.\run.ps1 build-apps all --separate
```

### How `build-apps` Relates to `*-trim`

- **`.\run.ps1 build-apps` (`PackageCompiler.create_app`)** is for **end-user distribution**. It uses an isolated build-only project (`scripts/apps/Project.toml`) so `PackageCompiler` is never added to Strata's own `Project.toml`, bundles `SDL2_jll` and `FreeType2_jll` artifacts plus `assets/fonts/`, and emits a self-contained `.zip` archive. Expect ~10–20 minutes per bundle and a few hundred MB of output.
- **`.\run.ps1 trim` / `*-trim` (`juliac --experimental --trim=safe`)** remains the **correctness and static-compilation gate**, producing minimal ~3–4 MiB binaries verified for zero dynamic dispatch and `0 B/frame` allocations.
