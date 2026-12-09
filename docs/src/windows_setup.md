```@meta
CurrentModule = Strata
```

# Windows Setup

## `Pkg.add("Strata")` Users (Default JLL Mode)

On Windows x64 (`LLP64`), Strata loads FreeType 2 and SDL2 automatically through `FreeType2_jll` and `SDL2_jll`. No manual DLL staging or `STRATA_LIBFREETYPE` environment variable is required.

To use a custom local build of FreeType or SDL2 instead of the JLL artifacts, install `Preferences`, call `set_preferences!` on `FreeType2_jll` / `SDL2_jll`, and **restart Julia** for the compile-time preferences to take effect:

```julia
using Pkg
Pkg.add("Preferences")
using Preferences, Strata
set_preferences!(Strata.FreeType2_jll, "libfreetype_path" => raw"C:\deps\freetype-2.13.3\freetype.dll"; force = true)
set_preferences!(Strata.SDL2_jll, "libsdl2_path" => raw"C:\deps\SDL2\SDL2.dll"; force = true)
# Restart Julia after setting these preferences.
```

## Standalone `--trim=safe` Executables (`STRATA_LIBFREETYPE` & `build\win-deps`, Trim-Only)

Standalone `juliac --trim=safe` `.exe` builds compile with `lib_source = "system"` (no JLLs loaded) and load `freetype.dll` via Win32 `LoadLibraryExW` (`LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_DEFAULT_DIRS`):

1. **`STRATA_LIBFREETYPE` set (non-empty):** must be an absolute path (drive-qualified or UNC); never falls back to the executable directory or searches CWD/`PATH`.
2. **`STRATA_LIBFREETYPE` unset or empty:** searches only the directory containing the running `.exe` (`GetModuleFileNameW`) for `freetype.dll`, then `libfreetype-6.dll`.
3. **`SDL2.dll` lookup:** standalone trimmed executables load `SDL2.dll` via standard Win32 DLL resolution (place `SDL2.dll` next to the `.exe` or on `PATH`).
4. `.\run.ps1 setup-deps` stages `SDL2.dll` and `freetype.dll` into `build\win-deps` and sets `STRATA_LIBFREETYPE` (with `build\win-deps` on `PATH`) for local trimmed `.exe` runs.

## Tested FreeType Versions

Strata's Windows x64 (`LLP64`) struct offset table is **tested with FreeType `2.13.3` and `2.15.0`** (the public struct layout Strata uses is identical in `2.14` and `2.15` headers). `load_sdf_font` verifies that the loaded FreeType library reports major version `2` and throws an `ErrorException` otherwise.

## Windows CI (`.github/workflows/cross-platform.yml`, Informational Only)

GitHub Actions runs a `windows-latest` matrix in `.github/workflows/cross-platform.yml` (`windows-unit-tests` × 3 shards and `windows-app-and-trim`). Both jobs set `continue-on-error: true` and are **informational only** — GitHub Actions is never a merge gate, and testing on real Windows machines remains the gate.

For headless or VM Windows environments without a hardware OpenGL 3.3+ GPU, pass `-WithMesa` to stage a SHA-256-pinned Mesa3D `llvmpipe` `opengl32.dll` (`mmozeiko/build-mesa` `26.3.1`, archive SHA-256 `08145a3717e0c1be0d97b74b53070f14eb39cb2f7de22f84fe20d1a581299c12`, `opengl32.dll` SHA-256 `7b3235a70bf390d6b15cd3877fa63d3bd303117f162a329ce48f7af5068a4b3b`) into `build\win-deps`, and set `SDL_OPENGL_LIBRARY` to the **full absolute path** of `build\win-deps\opengl32.dll` so SDL loads the staged `llvmpipe` DLL instead of `System32\opengl32.dll`:

```powershell
.\scripts\setup_windows_deps.ps1 -WithMesa
$env:SDL_OPENGL_LIBRARY = (Resolve-Path ".\build\win-deps\opengl32.dll").Path
```

`.github/workflows/cross-platform.yml` exports `SDL_OPENGL_LIBRARY` to `GITHUB_ENV` for both `windows-unit-tests` and `windows-app-and-trim`.
