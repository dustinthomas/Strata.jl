# O10 Proposal: Parallel `juliac --trim=safe` Worker Pool (`-TrimJobs`) on Windows Laptop

> **Status:** Proposal + patch for the Windows laptop agent (not merged directly into `scripts/windows_gauntlet.ps1` because `pwsh`/Windows is unavailable on this Linux host for live execution).

## 1. What Is Already Implemented on `perf/o10-windows-gauntlet-parallel`
1. **Verified byte-identical trimmed binary carry-over (`scripts/trim_build_helper.jl`):**
   - Pure-Julia, zero-import SHA-256 fingerprint over `Project.toml`, `src/**`, `examples/**`, entrypoint, `trim_build_helper.jl`, build script, `juliac.jl`, Julia `VERSION`/`commit`, and target OS/arch.
   - Writes an atomic `.trim-stamp` alongside the built executable in `build/`.
   - When `STRATA_TRIM_CARRYOVER=1` (or `-TrimCarryOver` in `scripts/windows_gauntlet.ps1`), `build_trimmed_exe` skips `juliac` compilation **only** when the input fingerprint matches `.trim-stamp` AND the on-disk binary's SHA-256 matches `binary_sha256`.
   - Every downstream smoke, zero-alloc, live, and IPC gate in `run.ps1` still executes.
2. **Conservative opt-in flags in `scripts/windows_gauntlet.ps1`:**
   - `-ParallelDocs`: runs `[3/9] docs` in parallel with `[5/9]`–`[7/9]` (`app`, `visual-check`, `e2e-ui`) using Windows PowerShell 5.1-compatible `Start-Process`.
   - `-TrimCarryOver`: sets `STRATA_TRIM_CARRYOVER=1` for `[8/9]`.

## 2. What Is Deferred to This Proposal Patch (`patches/windows_gauntlet_parallel_trim.ps1.patch`)
- **2-worker parallel `trim` pool (`-TrimJobs 2`):** Runs pairs of `run.ps1 <trimCmd>` processes concurrently via `Start-Process` with per-target stdout/stderr temp logs and strict exit-code propagation.
  - Safe by design because each target outputs a distinct `.exe` in `build/` and `scripts/trim_build_helper.jl` isolates `TEMP`/`TMP` per process via `run_in_clean_tmpdir`.
  - Deferred to a proposal patch so the Windows laptop agent can validate `-TrimJobs 2` under real Windows PowerShell 5.1 / 7 without risking silent CI/Windows breakage from an unexecuted Linux edit.

## 3. How to Apply & Verify on the Windows Laptop
```powershell
git apply docs/analysis/proposals/o10-windows-gauntlet-parallel/patches/windows_gauntlet_parallel_trim.ps1.patch
.\scripts\windows_gauntlet.ps1 -ParallelDocs -TrimCarryOver -TrimJobs 2
```

## 4. Estimated Savings (from `windows-pr26-gate-excerpt.txt`)
- **Test-only re-gates with `-TrimCarryOver`:** Skips rebuilding unchanged `trim` (`62.8 s`), `shm-lab-trim` (`43.1 s`), and the other 7 `*-trim` apps (saving **`~4–7 min`** across all 9 binaries while keeping every smoke/zero-alloc/IPC gate).
- **Full runs with `-ParallelDocs -TrimJobs 2`:** Overlaps `docs` (`88.4 s`) behind `app`+`visual-check`+`e2e-ui` and halves 9-target `trim` wall time (**`~3–5 min`** saved).
