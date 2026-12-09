```@meta
CurrentModule = Strata
```

# Windows Setup

On Windows x64 (`LLP64`), Strata loads FreeType 2 and SDL2 automatically through `FreeType2_jll` and `SDL2_jll`. No manual DLL staging or `STRATA_LIBFREETYPE` environment variable is required.

## Custom FreeType / SDL2 Builds (`Preferences.jl` Override)

To use a custom local build of FreeType or SDL2 instead of the JLL artifacts, configure `LocalPreferences.toml` via `Preferences.jl`:

```julia
using Preferences
set_preferences!("LocalPreferences.toml", "FreeType2_jll", "libfreetype_path" => raw"C:\deps\freetype-2.13.3\freetype.dll")
set_preferences!("LocalPreferences.toml", "SDL2_jll", "libsdl2_path" => raw"C:\deps\SDL2\SDL2.dll")
```

This replaces the former `STRATA_LIBFREETYPE` environment variable and `LoadLibraryExW` executable-directory search.

## Tested FreeType Versions

Strata's Windows x64 (`LLP64`) struct offset table is **tested with FreeType `2.13.3` and `2.15.0`** (the public struct layout Strata uses is identical in `2.14` and `2.15` headers). `load_sdf_font` verifies that the loaded FreeType library reports major version `2` and throws an `ErrorException` otherwise.
