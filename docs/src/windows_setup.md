```@meta
CurrentModule = Strata
```

# Windows Setup

## `Pkg.add("Strata")` Users (Default JLL Mode)

On Windows x64 (`LLP64`), Strata loads FreeType 2 and SDL2 automatically through `FreeType2_jll` and `SDL2_jll`. No manual DLL staging or `STRATA_LIBFREETYPE` environment variable is required.

To use a custom local build of FreeType or SDL2 instead of the JLL artifacts, configure `LocalPreferences.toml` via `Preferences.jl`:

```julia
using Preferences
set_preferences!("LocalPreferences.toml", "FreeType2_jll", "libfreetype_path" => raw"C:\deps\freetype-2.13.3\freetype.dll")
set_preferences!("LocalPreferences.toml", "SDL2_jll", "libsdl2_path" => raw"C:\deps\SDL2\SDL2.dll")
```

## Standalone `--trim=safe` Executables (`STRATA_LIBFREETYPE` & `build\win-deps`, Trim-Only)

Standalone `juliac --trim=safe` `.exe` builds compile with `lib_source = "system"` (no JLLs loaded) and load `freetype.dll` via Win32 `LoadLibraryExW` (`LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_DEFAULT_DIRS`):

1. **`STRATA_LIBFREETYPE` set (non-empty):** must be an absolute path (drive-qualified or UNC); never falls back to the executable directory or searches CWD/`PATH`.
2. **`STRATA_LIBFREETYPE` unset or empty:** searches only the directory containing the running `.exe` (`GetModuleFileNameW`) for `freetype.dll`, then `libfreetype-6.dll`.
3. `.\run.ps1 setup-deps` stages `SDL2.dll` and `freetype.dll` into `build\win-deps` and sets `STRATA_LIBFREETYPE` for local trimmed `.exe` runs.

## Tested FreeType Versions

Strata's Windows x64 (`LLP64`) struct offset table is **tested with FreeType `2.13.3` and `2.15.0`** (the public struct layout Strata uses is identical in `2.14` and `2.15` headers). `load_sdf_font` verifies that the loaded FreeType library reports major version `2` and throws an `ErrorException` otherwise.
