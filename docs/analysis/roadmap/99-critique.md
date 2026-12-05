# Hostile Self-Review & Pass 3 Revisions (`99-critique.md`)

> This document records the Pass 3 hostile critique of the Pass 1 designs and Pass 2 PR split, the concrete conflicts found against merged PRs (`#26`, `#31`, `#32`, `#33` at `origin/master` `377b162`), open PRs (`#24`, `#29`, `#30`, `#34`, `#35`, `#37`), and `O1–O10`, and every revision made to the final Foundation plan (including the Linux + Windows-only scope update).

---

## 1. Pass 2 -> Pass 3 Revisions (What Changed and Why)

| # | Flaw in Initial Draft | Pass 3 Revision |
|---|---|---|
| 1 | **F3b combined Tier-1 bitmap goldens + Tier-2 vendored TTF goldens (~450k+ tok)** and assumed checking a TTF binary into git without approval. | Split into **F3b** (12 Tier-1 bit-exact `empty_sdf_atlas()` widget goldens, `~350k` tok) + optional/deferred **F3c** (Tier-2 TTF goldens, deferred per Dec 4, 2026 decision). |
| 2 | **F4b combined wire spec + C/C++ header + Rust module + dual 2-process conformance tests (~480k+ tok)**, exceeding the 400k-token PR budget. | Split into **F4b** (spec + C11/C++17 header + ABI/C++ interop tests, `~320k` tok) + **F4c** (zero-dep Rust wire module + Rust interop test, `~250k` tok). |
| 3 | **F1 included live-edit error recovery**, which would block F1 on PR `#24` (`feat/live-edit-139`), AND proposed sleeping in C `SDL_WaitEventTimeout` for error backoff. | Split out **F1b** (after `#24`). Fixed backoff design: sleeping inside `SDL_WaitEventTimeout` on thread 1 would freeze the REPL `@async` scheduler! F1b must use `timedwait(..., pollint = 0.005)` waking on `Revise.revision_queue` or `stop_live!`. |
| 4 | **F1 put its tests in `test/test_app_shell.jl`**, directly colliding with open PR `#30` (`+125` lines in `test/test_app_shell.jl`). | Moved all F1 tests into a dedicated **`test/test_frame_pacing.jl`** (`0` overlap with `#30`). |
| 5 | **F4b/F4c originally preceded F4a**, meaning the wire spec and C++/Rust headers would omit `SHM_OFF_HOST_READ_SLOT = 104` and immediately need a breaking/patching follow-up. | Reordered **F4a BEFORE F4b/F4c** so offset `104` is part of the initial spec, C/C++ header, Rust module, and 2-process conformance tests. |
| 6 | **`_frame_wait_ms` ignored `elapsed_ms`**, causing timed `ui_request_frame_after!(ui, 16)` calls to drift to `16 + render_ms` (~21 ms). | Added `elapsed_ms` subtraction to both `!vsync` `16 ms` pacing and `redraw_ms > 0` timed wakeups. |
| 7 | **Compressed PNG writer was originally placed in `src/png_export.jl`**, unnecessarily touching an Adapter file and risking `--trim=safe` / `test_png_*` churn. | Moved the compact fixed-Huffman + RLE/LZ77 PNG writer into `test/golden_harness.jl` (`src/png_export.jl` stays untouched). |
| 8 | **Rust bindings originally assumed `Cargo.toml` + crates**, which fails in offline CI/airgapped sandboxes. | Specified zero-dependency `bindings/rust/strata_shm.rs` compiling directly with `rustc` (`core::sync::atomic` + `extern "C"`). |
| 9 | **Scope change (Addendum 1): macOS deferred until Mac hardware is available.** Earlier `F2a` + `F2b` split carried macOS `src/` and `test_shm_bridge.jl` portability edits that overlapped `#24`, `#26`, and `#30`. | Collapsed `F2a` + `F2b` into a single Windows CI PR **`F2`** (`~205k` tok) touching **zero `src/` files** and zero `test_shm_bridge.jl` lines. |

---

## 2. Conflict Matrix: Foundation PRs vs Merged (`#26`, `#31`, `#32`, `#33`) & Open PRs (`#24`, `#29`, `#30`, `#34`, `#35`, `#37`) and `O1–O10`

| PR / Optimization | Overlapping Files | Affected Foundation PRs | Exact Conflict & Mitigation |
|---|---|---|---|
| **PR `#24`** (`feat/live-edit-139`, open) | `src/app_shell.jl`, `docs/src/api/app_shell_io_and_settings.md`, `test/runtests.jl` | **F1, F1b** | **F1** edits `_run_app_interactive_wm!` (`app_shell.jl:538-587`); `#24` appends `run_live!` after line `618` (disjoint lines, clean rebase). **F1b** directly extends `#24`'s `_live_one_frame!` / `_live_task!` -> **must land after `#24`**. |
| **PR `#26`** (`feat/shm-workbench-sims`, **landed** `a07e975`) | `src/shm_bridge.jl`, `test/test_shm_bridge.jl`, `run.sh`, `run.ps1`, `test/runtests.jl` | **F2, F4a, F3b** | Already on `master`. `#26` edited `shm_spawn_worker` (`src/shm_bridge.jl:1103-1148`) and added `shm-lab-trim` flags; **F4a** edits `_shm_build_bridge`, `_shm_init_header!`, `shm_acquire!`, `shm_attach` (`:168, 178, 506, 633`) — disjoint lines. **F2** updates `run.ps1` (`Resolve-JuliaCmd`) cleanly on top of `#26`. |
| **PR `#29`** (`perf/o8-dev-loop`, open) | `run.sh`, `scripts/prepush_check.jl` | **F3b** | `run.sh` case statement (`prepush` vs `update-golden-widgets`) — trivial 2-line rebase. |
| **PR `#30`** (`test/crap-quick-wins`, open) | `test/test_app_shell.jl` (`+125`), `test/test_m12_shm_v2.jl` (`+13`) | **F1, F4a** | **F1** avoided `test/test_app_shell.jl` completely by using `test/test_frame_pacing.jl`. **F4a** appends restart tests to `test/test_shm_bridge.jl` / `test/test_m12_shm_v2.jl` (disjoint). |
| **PR `#31`** (`perf/o5-dedupe-full-suite`, **landed** `ae640d7`) | `.github/workflows/ci.yml`, `.github/workflows/cross-platform.yml` | **F2, F3b** | Already on `master`. **F2** rewrites `.github/workflows/cross-platform.yml` directly on top of the deduped CI structure. |
| **PR `#32`** (`perf/o7-shard-ci`, **landed** `cc357e8`) | `.github/workflows/ci.yml`, `test/runtests.jl`, `test/test_ci_sharding.jl` | **F1, F2, F3a, F4b** | Already on `master`. **Critical O7 shard-completeness rule (active now):** `test/test_ci_sharding.jl` asserts that the union of `STRATA_TEST_SHARD` shards equals all files `include`d in `test/runtests.jl`. Any Foundation PR adding a new `test_*.jl` (`F1`, `F3a`, `F4b`) **must** add its file to a shard in `test/runtests.jl`. |
| **PR `#33`** (O6, **landed** `377b162`, current `origin/master`) | `test/test_shm_example.jl`, `test/test_shm_example_{unit,supervision,solvers}.jl`, `test/test_mutate_and_shm_shards.jl`, `tools/mutate/mutate.jl` | **F4a** | Already on `master`. Split `test_shm_example.jl` into shards and hardened `tools/mutate/mutate.jl`; disjoint from `F4a`. |
| **PR `#34`** (O9, open) | `test/runtests.jl`, `run.sh`, `run.ps1` | **F1, F2, F3a, F4b** | Opt-in `STRATA_TEST_JOBS` local multi-worker test runner (stacked on `#32`); trivial rebase for new `test_*.jl` shard entries. |
| **PR `#35`** (O4, open) | `scripts/setup_windows_deps.ps1`, `run.ps1`, `scripts/windows_gauntlet.ps1` | **F2** | Caches Windows deps and worker sysimage; **F2**'s `-WithMesa` and `Resolve-JuliaCmd` must reconcile with `#35`'s caching layout. |
| **PR `#37`** (O10, open) | `scripts/windows_gauntlet.ps1`, `run.ps1` | **F2** | Parallel Windows gauntlet jobs with gauntlet checks ported to Julia; **F2**'s `Resolve-JuliaCmd` and `cross-platform.yml` `app-and-trim` job must align with `#37`. |
| **`O1–O10`** (testing pipeline) | `run.sh`, `run.ps1`, `scripts/windows_gauntlet.ps1`, `scripts/crap_score.jl` | **F2, F3b** | `O4` (`#35`) caches Windows deps & worker sysimage (`F2` aligns via `actions/cache`). `O6` (`#33`, landed `377b162`) sharded `test_shm_example.jl`. `O9` (`#34`) adds the `STRATA_TEST_JOBS` local multi-worker test runner. `O10` (`#37`) parallelizes Windows gauntlet jobs and ports gauntlet checks to Julia. |

---

## 3. Remaining Weaknesses & Unverified Assumptions

1. **`idle-throttle-research.md` missing:** Any specific numeric constant or edge case from that note could not be cross-checked; `_frame_wait_ms` exposes its thresholds as keyword arguments so they are trivial to adjust.
2. **Windows `windows-latest` Mesa3D `opengl32.dll` + `juliac --trim=safe`** are **unverified** on GitHub's hosted Windows image (though `juliac` works on a local Windows machine).
3. **Tier-1 `empty_sdf_atlas()` blindness:** `F3b` tests layout and rasterization deterministically, not FreeType SDF font metrics/clipping; only optional `F3c` (or `visual-check`) covers real TTF rendering.
4. **C/C++ and Rust 2-process interop (`F4b`, `F4c`)** on Windows `QueryPerformanceCounter` vs `uv_hrtime()` clock-base parity is **unverified** until `F2` + `F4b`/`F4c` execute on `windows-latest`.
5. **Wayland:** `SDL_WINDOWEVENT_MINIMIZED` / `HIDDEN` delivery across Wayland compositors is **unverified**.
