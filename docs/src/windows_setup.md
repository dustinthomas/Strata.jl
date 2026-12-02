```@meta
CurrentModule = Strata
```

# Windows Setup

On Windows x64 (`LLP64`), [`load_sdf_font`](@ref) loads FreeType dynamically via Win32 `LoadLibraryExW` (using UTF-16LE wide paths, so Unicode paths are supported). Without `STRATA_LIBFREETYPE` set or `freetype.dll` / `libfreetype-6.dll` placed next to the running executable, SDF font loading fails with an `ErrorException`.

## `STRATA_LIBFREETYPE` and DLL Resolution Order

1. **`STRATA_LIBFREETYPE` set (non-empty):**
   - Must be an **absolute path** to the FreeType DLL—either drive-qualified (`C:\deps\freetype-2.13.3\freetype.dll` or `D:/deps/freetype.dll`) or UNC / extended-length (`\\server\share\freetype.dll`, `\\?\C:\deps\freetype.dll`).
   - Relative paths (`freetype.dll`, `.\freetype.dll`, `..\freetype.dll`, `sub\freetype.dll`), drive-relative paths (`C:freetype.dll`), and rooted paths without a drive (`\freetype.dll`) are rejected.
   - When `STRATA_LIBFREETYPE` is set, Strata does **not** fall back to the executable directory.
2. **`STRATA_LIBFREETYPE` unset or empty:**
   - Strata searches **only** the directory containing the running executable (`GetModuleFileNameW(NULL, ...)`) for:
     1. `freetype.dll`
     2. `libfreetype-6.dll`
     in that exact order.
   - Under stock Julia, the executable directory is Julia's `bin\` folder (next to `julia.exe`), so setting `STRATA_LIBFREETYPE` is usually cleaner during development. Placing `freetype.dll` next to your `.exe` is ideal when distributing standalone `juliac --trim=safe` binaries.
3. **Never searches CWD or `PATH`:**
   - The current working directory (CWD) and the `PATH` environment variable are **never** searched.
4. **Export verification & cleanup:**
   - Strata verifies all 7 required FreeType C exports (`FT_Init_FreeType`, `FT_Done_FreeType`, `FT_New_Face`, `FT_Done_Face`, `FT_Set_Pixel_Sizes`, `FT_Load_Char`, `FT_Render_Glyph`) via `GetProcAddress` and calls `FreeLibrary` if any export is missing.
5. **Linux and macOS:**
   - `STRATA_LIBFREETYPE` is completely ignored on Linux and macOS (the Windows loader is compiled out on non-Windows platforms). Linux always uses the system `libfreetype.so.6` and macOS always uses `libfreetype.6.dylib`.

### Setting `STRATA_LIBFREETYPE`

**PowerShell:**

```powershell
$env:STRATA_LIBFREETYPE = "C:\deps\freetype-2.13.3\freetype.dll"
```

**Command Prompt (`cmd.exe`):**

```cmd
set STRATA_LIBFREETYPE=C:\deps\freetype-2.13.3\freetype.dll
```

## Where to Get `freetype.dll` (Tested with FreeType `2.13.3` and `2.15.0`)

FreeType does not ship official Windows binaries. Strata's Windows x64 (`LLP64`) struct offset table is **tested with FreeType `2.13.3` and `2.15.0`** (the public struct layout Strata uses is identical in `2.14` and `2.15` headers, and both `v2.13.3` and `v2.15.0` community builds load cleanly on Windows x64):

- **Standalone community build (Recommended):** [`ubawurinna/freetype-windows-binaries` (`v2.13.3`)](https://github.com/ubawurinna/freetype-windows-binaries/releases/tag/v2.13.3) — in `v2.13.3`, the 64-bit DLL is `release dll\win64\freetype.dll` (not `win32`; later releases, e.g. `v2.15.0`, renamed it to `release dll\x64\`). This provides a self-contained x64 DLL with no extra third-party runtime DLLs to co-locate. It requires the **Microsoft Visual C++ 2015-2022 Redistributable (x64)**, which installs into Windows system folders (not next to `freetype.dll`).
  - Published SHA-256 (`release dll\win64\freetype.dll` in `v2.13.3`): `48267DF7F4619AB4B12A8EE75D513C4C378A30BFEC5C48CBABCB678B72F8F697`
  - Verify in PowerShell:
    ```powershell
    (Get-FileHash .\freetype.dll -Algorithm SHA256).Hash
    ```
  - Picking the 32-bit `win32` DLL fails `LoadLibraryExW` with Windows error `193` (`ERROR_BAD_EXE_FORMAT`); Strata does not print the Win32 error code and instead surfaces it as `Could not load FreeType library from STRATA_LIBFREETYPE: <value>` (or `Could not load FreeType library: set STRATA_LIBFREETYPE to an absolute DLL path or place freetype.dll / libfreetype-6.dll next to the executable` when `STRATA_LIBFREETYPE` is unset).
- **vcpkg:** `vcpkg install freetype:x64-windows` (produces `freetype.dll` plus its dependency DLLs).
- **MSYS2 (MinGW-w64):** `pacman -S mingw-w64-x86_64-freetype` (installs `libfreetype-6.dll` and its dependency DLLs under `C:\msys64\mingw64\bin\`).

## Dependency DLL Co-location (`LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR`)

Package-manager builds (such as vcpkg and MSYS2) typically link dynamically against runtime DLLs including **zlib**, **libpng**, **bzip2**, **brotli**, and (depending on build configuration) **harfbuzz**.

Because Strata loads the FreeType DLL with `LoadLibraryExW(..., LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_DEFAULT_DIRS)`, Windows resolves dependency DLLs from **the same folder as `freetype.dll` (or `libfreetype-6.dll`)** and standard system directories—not from `PATH` or CWD. Every required dependency DLL must sit in the same folder as `freetype.dll` / `libfreetype-6.dll`, or Windows will fail the load ("module not found") and Strata will throw the load error below.

## Error Messages

On an SDF cache miss, [`load_sdf_font`](@ref) throws one of the following `ErrorException` messages verbatim when FreeType cannot be loaded on Windows:

- **Relative or non-absolute `STRATA_LIBFREETYPE`:**
  ```text
  STRATA_LIBFREETYPE must be an absolute path, got: <value>
  ```
- **`STRATA_LIBFREETYPE` points to a missing file, a DLL missing co-located dependency DLLs (`zlib`, `libpng`, `bzip2`, `brotli`, `harfbuzz`), a 32-bit `win32` DLL (which fails `LoadLibraryExW` with Windows error `193` / `ERROR_BAD_EXE_FORMAT`, surfaced without the Win32 code), or a DLL missing any of the 7 required FreeType exports:**
  ```text
  Could not load FreeType library from STRATA_LIBFREETYPE: <value>
  ```
- **`STRATA_LIBFREETYPE` is unset (or empty) and neither `freetype.dll` nor `libfreetype-6.dll` can be loaded from the executable directory (including if a 32-bit `win32` DLL fails with Windows error `193` / `ERROR_BAD_EXE_FORMAT`, surfaced without the Win32 code):**
  ```text
  Could not load FreeType library: set STRATA_LIBFREETYPE to an absolute DLL path or place freetype.dll / libfreetype-6.dll next to the executable
  ```
