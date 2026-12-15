```@meta
CurrentModule = Strata
```

# Windows Setup

## `Pkg.add("Strata")` Users (Default JLL Mode)

On Windows x64 (`LLP64`), Strata loads FreeType 2 and SDL2 automatically through `FreeType2_jll` and `SDL2_jll`. No manual DLL staging, `STRATA_LIBFREETYPE` environment variable, or `LocalPreferences.toml` override is required. For visible OpenGL windows, Strata automatically enables per-monitor-v2 Windows DPI scaling (`SDL_WINDOWS_DPI_SCALING`) so UI and text stay sharp on 125%/150%+ displays.

**Optional custom FreeType or SDL2 builds.** Only to use a custom local build instead of the JLL artifacts, set `libfreetype_path` / `libsdl2_path` with `Preferences` and **restart Julia**:

```julia
using Pkg
Pkg.activate(".")   # project-specific environment
Pkg.add("Preferences")
using Preferences, Strata
# Placeholders: replace with the absolute paths of your own DLLs.
set_preferences!(Strata.FreeType2_jll, "libfreetype_path" => raw"C:\path\to\your\freetype.dll"; force = true)
set_preferences!(Strata.SDL2_jll, "libsdl2_path" => raw"C:\path\to\your\SDL2.dll"; force = true)
```

The DLL paths are **placeholders**; do not copy them verbatim unless those files exist. An override that points at a nonexistent DLL fails when `FreeType2_jll` or `SDL2_jll` initializes (`InitError: could not load library "..."`) and breaks precompilation of Strata and of other packages that use these JLLs (such as `Fontconfig_jll`, `HarfBuzz_jll`, `Cairo_jll`, `libass_jll`, and `FFMPEG_jll`). `set_preferences!` writes `LocalPreferences.toml` into the active environment, which is the shared default environment (`%USERPROFILE%\.julia\environments\v1.x` on Windows) unless you activate a project, so set custom overrides in a project-specific environment (`julia --project=.` or `Pkg.activate(...)`).

**Restoring the bundled JLL DLLs.** `using Strata` fails while a broken override is in place, so edit the file directly:

1. Open `LocalPreferences.toml` in the environment where the override was saved: `%USERPROFILE%\.julia\environments\v1.x\LocalPreferences.toml` for the shared default environment, or the file next to `Project.toml` for a project-specific environment.
2. Delete the `libfreetype_path` line under `[FreeType2_jll]` and the `libsdl2_path` line under `[SDL2_jll]`, or delete the file if it contains only these overrides.
3. **Restart Julia**, then run `using Strata` or `Pkg.precompile()`.

## Standalone `--trim=safe` Executables (`STRATA_LIBFREETYPE` & `build\win-deps`, Trim-Only)

Standalone `juliac --trim=safe` `.exe` builds compile with `lib_source = "system"` (no JLLs loaded) and load `freetype.dll` via Win32 `LoadLibraryExW` (`LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_DEFAULT_DIRS`):

1. **`STRATA_LIBFREETYPE` set (non-empty):** must be an absolute path (drive-qualified or UNC); never falls back to the executable directory or searches CWD/`PATH`.
2. **`STRATA_LIBFREETYPE` unset or empty:** searches only the directory containing the running `.exe` (`GetModuleFileNameW`) for `freetype.dll`, then `libfreetype-6.dll`.
3. **`SDL2.dll` lookup:** standalone trimmed executables load `SDL2.dll` via standard Win32 DLL resolution (place `SDL2.dll` next to the `.exe` or on `PATH`).
4. `.\run.ps1 setup-deps` stages `SDL2.dll` and `freetype.dll` into `build\win-deps` and sets `STRATA_LIBFREETYPE` (with `build\win-deps` on `PATH`) for local trimmed `.exe` runs.
5. **Distributing Windows demos:** For self-contained Windows executables that do not require Julia or `build\win-deps`, use `.\run.ps1 build-apps` (powered by `PackageCompiler.create_app`); see [Standalone Windows Demo Executables](@ref windows_demos). On Linux and macOS (macOS has so far been tested only in CI on GitHub-hosted runners, not on real Mac hardware; real Mac hardware testing is coming), `scripts/package_app.jl` packages `--trim=safe` bundles. To run a locally built trimmed `build\*.exe` on another Windows machine, ship `SDL2.dll`, `freetype.dll` (next to the `.exe` or via `STRATA_LIBFREETYPE`), Julia 1.12's runtime DLLs (from `Sys.BINDIR`), and system fonts or `assets/fonts/` beside or one directory above the `.exe`.

## Windows CI

Windows CI ([`.github/workflows/windows.yml`](https://github.com/dustinthomas/Strata.jl/blob/master/.github/workflows/windows.yml), `windows-latest`) runs `Pkg.test()` (`windows-tests`), golden visual regression (`test/visual_regression.jl`), and headless CPU `examples/demo.jl` zero-allocation checks (`windows-app`). A failing Windows job fails the Windows CI workflow. Locally, run `.\run.ps1 gauntlet`.

## Tested FreeType Versions

Strata's Windows x64 (`LLP64`) struct offset table is **tested with FreeType `2.13.3` and `2.15.0`** (the public struct layout Strata uses is identical in `2.14` and `2.15` headers). `load_sdf_font` verifies that the loaded FreeType library reports major version `2` and throws an `ErrorException` otherwise.
