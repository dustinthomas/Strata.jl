# Strata Foundation Roadmap Overview (`00-foundation-overview.md`)

> **Base inspected:** Local read-only `master` `04c1306` (`Release 0.2.0 (#25)`), cross-checked against merged PRs `#26` (`a07e975`), `#31` (O5, `ae640d7`), `#32` (O7, `cc357e8`), `#33` (O6, `377b162`), `#37` (O10, `cc25cb8`), `#34` (O9, `7e34fee`), `#35` (O4, `fe5fde7`, current `origin/master`), and open PRs `#24`, `#29`, `#30`.
>
> **Scope (Linux + Windows only; macOS deferred):** Foundation group — `(a)` visibility-aware frame pacing + `ui_request_frame!` / `ui_request_frame_after!(ms)`, `(b)` Linux + Windows CI, `(c)` per-widget golden-image tests with diff images, `(d)` `ShmBridge` wire-format spec + C++/Rust headers, plus the two optional add-ons: live-edit frame-error backoff (`#24`) and worker-restart-at-slot-0 fix.
>
> **Locked decision:** `Mirage.jl` is **not** a dependency and we do **not** copy its code; we borrow only the live-loop error-recovery/backoff idea (`10-frame-pacing.md`).

---

## 1. Per-Item Design Documents

- [10-frame-pacing.md](10-frame-pacing.md) — Item `(a)` + optional live-edit error backoff (**PR F1**, **PR F1b**)
- [20-cross-os-ci.md](20-cross-os-ci.md) — Item `(b)` Linux + Windows CI (**PR F2**)
- [30-golden-image-tests.md](30-golden-image-tests.md) — Item `(c)` per-widget golden-image tests + diff artifacts (**PR F3a**, **PR F3b**, optional **PR F3c**)
- [40-shmbridge-wire-spec.md](40-shmbridge-wire-spec.md) — Item `(d)` `ShmBridge` wire spec + C++/Rust headers + worker-restart slot-0 fix (**PR F4a**, **PR F4b**, **PR F4c**)
- [99-critique.md](99-critique.md) — Hostile self-review, conflict matrix vs merged `#26`/`#31`/`#32`/`#33`/`#37`/`#34`/`#35` + open `#24`/`#29`/`#30` & `O1–O10`, and Pass 3 revisions

---

## 2. Token-Budget Sizing Method (`<= 400k` Tokens per PR)

Each PR is sized so a single coding or review agent fits comfortably within **~400k tokens** of context:
1. **Static footprint (`tok_static`):** `(lines_read + lines_written_or_edited) × 12 tok/line` (code) or `× 14 tok/line` (prose/markdown).
2. **Working-context multiplier (`5.5×`):** Accounts for `AGENTS.md` / `REVIEW.md` / `.agents/` harness (~35k base), diffs, tool outputs, test runs, mutant-kill verification, and code-review iterations:
   `Est_Context_Tokens ≈ 35,000 + 5.5 × tok_static`.
3. Any Pass 2 PR that exceeded ~400k tokens (`F3b` with TTFs, `F4b` with C++ & Rust combined) was split in Pass 3 (`99-critique.md`).

---

## 3. Ordered PR List & Size Estimates

| Order | PR ID | Title / Scope | Depends On | Core? (CRAP) | `CHANGELOG.md`? | Static Read+Write (lines / tok) | Est. Context (tok) | Primary Files |
|---|---|---|---|---|---|---|---|---|
| 1 | **F4a** | Race-proof worker-restart slot-0 fix (`SHM_OFF_HOST_READ_SLOT = 104`, `_shm_recover_worker_slot`, `shm_attach` recovery) | None (`#26` landed `a07e975`) | Yes (`shm_protocol.jl`) | Yes (`Fixed`) | ~2,600 L / ~31k tok | **~205k** | `src/shm_protocol.jl`, `src/shm_bridge.jl`, `test/test_shm_bridge.jl`, `test/test_m12_shm_v2.jl` |
| 2 | **F3a** | Golden-image diff engine & compact DEFLATE PNG writer (`test/golden_harness.jl` + mutant tests) | None (register in `test/runtests.jl` & `_O7_EXPECTED_RUNTEST_FILES` in `test/test_ci_sharding.jl` from O7 `#32`, landed `cc357e8`) | No | No | ~1,650 L / ~20k tok | **~145k** | `test/golden_harness.jl`, `test/test_golden_harness.jl`, `test/runtests.jl`, `test/test_ci_sharding.jl` |
| 3 | **F1** | Visibility-aware frame pacing + `ui_request_frame!` / `ui_request_frame_after!(ms)` | None (easy rebase with `#24`) | Yes (`types.jl`, `layout_engine.jl`, `ui_containers.jl`, `ui_dev.jl`) | Yes (`Added`/`Fixed`) | ~4,200 L / ~50k tok | **~310k** | `src/types.jl`, `src/layout_engine.jl`, `src/ui_containers.jl`, `src/ui_dev.jl`, `src/Strata.jl`, `src/sdl_events.jl`, `src/multi_window.jl`, `src/app_shell.jl`, `examples/studio_inspector.jl`, `test/test_frame_pacing.jl`, `test/runtests.jl`, `test/test_ci_sharding.jl`, `docs/src/api/layout_and_state.md` |
| 4 | **F4b** | Normative `ShmBridge` v1 wire-format spec (Linux + Windows) + C11/C++17 header + ABI & C++ 2-process conformance | **F4a** | No | Yes (`Added`) | ~4,000 L / ~52k tok | **~320k** | `docs/specs/shm-wire-format-v1.md`, `docs/src/guides/shm_wire_format.md`, `docs/make.jl`, `bindings/c/strata_shm.h`, `test/test_shm_wire_abi.jl`, `test/runtests.jl`, `test/test_ci_sharding.jl` |
| 5 | **F3b** | 12 Tier-1 bit-exact per-widget golden scenes + PNG baselines + CI diff upload | **F3a** | No | No | ~4,500 L / ~57k tok | **~350k** | `test/widget_golden_regression.jl`, `test/golden/widgets/*.png`, `run.sh`, `run.ps1`, `docs/src/dev/invariants_and_testing.md`, `.github/workflows/ci.yml` |
| 6 | **F2** | Linux + Windows CI (informational `windows-latest` in `cross-platform.yml`, `Resolve-JuliaCmd`, `-WithMesa` + `SDL_OPENGL_LIBRARY`, sharded `Pkg.test()`, `app`, `e2e-ui --cpu-only`, `trim`/`gallery-trim`/`shm-lab-trim` on PR & 9-target trim matrix on `push`/`workflow_dispatch`) | `#31` (`ae640d7`, `workflow_dispatch`-only `cross-platform.yml` on `ubuntu-latest`), `#32` (`cc357e8`, `ci.yml` sharding) — prerequisites on `master` | No | No | ~2,500 L / ~31k tok | **~205k** | `.github/workflows/cross-platform.yml`, `run.ps1`, `scripts/setup_windows_deps.ps1`, `scripts/windows_gauntlet.ps1`, `test/test_run_ps1_julia_bin_path.jl`, `docs/src/windows_setup.md` |
| 7 | **F4c** | Zero-dependency Rust wire module (`bindings/rust/strata_shm.rs`) + Rust 2-process conformance | **F4b** (benefits from **F2** for Windows clock check) | No | Yes (`Added`) | ~3,000 L / ~39k tok | **~250k** | `bindings/rust/strata_shm.rs`, `test/test_shm_wire_abi.jl` |
| Opt | **F1b** | Live-edit frame-error backoff (`_live_error_backoff_ms`) & `seen_err` 64-entry cap | **F1**, `#24` | No | Yes (`Fixed`) | ~1,400 L / ~17k tok | **~130k** | `src/app_shell.jl`, `ext/StrataReviseExt.jl`, `test/test_live_edit.jl` |
| Opt | **F3c** | Tier-2 pinned-TTF SDF typography/markdown/editor goldens (optional/deferred; vendored TTF deferred per Decisions) | **F3b** | No | No | ~1,800 L / ~22k tok | **~155k** | `test/assets/*.ttf`, `test/widget_golden_regression.jl`, `test/golden/widgets/*.png` |

---

## 4. Dependency & Parallelism Graph

```mermaid
flowchart LR
    subgraph PRGates ["PR Gates (Merged & Open)"]
        PR24["PR #24 (live-edit, open)"]
        PR26["PR #26 (shm-sims, landed a07e975)"]
        PR31["PR #31 (O5 CI, landed ae640d7)"]
        PR32["PR #32 (O7 shards, landed cc357e8)"]
        PR33["PR #33 (O6 shm shards, landed 377b162)"]
        PR37["PR #37 (O10 Win gauntlet, landed cc25cb8)"]
        PR34["PR #34 (O9 test jobs, landed 7e34fee)"]
        PR35["PR #35 (O4 Win deps/sysimage cache, landed fe5fde7)"]
    end

    subgraph Wave1 ["Wave 1 (Start Immediately in Parallel)"]
        F4a["F4a: Shm Restart Slot-0 Fix"]
        F3a["F3a: Golden Diff Harness"]
        F1["F1: Frame Pacing + API"]
    end

    subgraph Wave2 ["Wave 2"]
        F2["F2: Windows CI Matrix"]
        F4b["F4b: Shm Spec + C/C++ Header"]
        F3b["F3b: 12 Widget Goldens"]
        F1b["F1b (Opt): Live Error Backoff"]
    end

    subgraph Wave3 ["Wave 3"]
        F4c["F4c: Rust Shm Module"]
        F3c["F3c (Opt): Tier-2 TTF Goldens"]
    end

    PR26 -. "easy rebase" .-> F4a
    PR31 --> F2
    PR32 --> F2
    F4a --> F4b
    F3a --> F3b
    PR24 --> F1b
    F1 --> F1b
    F4b --> F4c
    F2 -. "tests Win clock base" .-> F4c
    F3b --> F3c
```

---

## 5. Deferred Until Mac Hardware

By scope decision, **macOS is not supported yet** and receives zero design/CI effort in Foundation. The following items are deferred until Mac hardware is available:
- macOS CI (`macos-latest` runners in `.github/workflows/cross-platform.yml` and `release.yml`).
- macOS rendering backend work (MoltenVK/Metal path, OpenGL 4.1 ceiling).
- macOS golden-image baselines and ARM64 `Float32` rasterizer verification.
- macOS `ShmBridge` verification (`mach_absolute_time` clock-base parity, 31-byte `PSHMNAMLEN` name limits).
- Pre-existing macOS source findings spotted during code reading (recorded as a future checklist only, no work planned now):
  - `src/app_shell.jl:124` (`app_sample_rss_mib!` returns `0.0f0` on non-Linux/non-Windows, failing `test/test_app_shell.jl:51`).
  - `src/shm_bridge.jl:238, 249, 391` (`shm_open` variadic `(Cstring, Cint, Cuint...)` ABI on Apple Silicon), `test/test_m12_shm_v2.jl:310` (hardcoded Linux `Cint(66)`), and `test/test_shm_bridge.jl:431, 461, 485, 509` (>31-byte shm names).
  - `src/gl_backend.jl:742-747` (missing `SDL_GL_CONTEXT_FORWARD_COMPATIBLE_FLAG`), `run.sh:90` (`mktemp -d --`), and `DYLD_FALLBACK_LIBRARY_PATH` for Homebrew dylibs.

---

## 6. Decisions (Accepted Dec 4, 2026)

All five Foundation recommendations are **ACCEPTED** as proposed (in addition to the locked `Mirage.jl` non-dependency and Linux + Windows-only scope decisions):

1. **Golden fonts (`F3b` / `F3c`):** Start with **Tier 1** (`empty_sdf_atlas()` 5×7 bitmap font, zero binary font in git, Linux + Windows bit-exact) in `F3b`; vendored TTF goldens (`F3c`) stay **optional/deferred**.
2. **Windows headless GL in CI (`F2`):** Stage a SHA-256-pinned Mesa3D `opengl32.dll` (llvmpipe, `mmozeiko/build-mesa` `26.3.1`) in `scripts/setup_windows_deps.ps1 -WithMesa` (cached via `actions/cache`). `cross-platform.yml` runs `windows-latest` as an informational check (`continue-on-error: true`, not a merge gate) and still passes `--cpu-only` for `visual-check` and `e2e-ui`.
3. **Idle redraw pacing (`F1`):** Keep `focused_idle_ms = 100 ms` (preserving text-caret blink) and `unfocused_idle_ms = hidden_wait_ms = 250 ms`.
4. **Wire-format header paths (`F4b` / `F4c`):** Place the C11/C++17 header at `bindings/c/strata_shm.h` and the zero-dependency Rust wire module at `bindings/rust/strata_shm.rs`.
5. **Live-edit error backoff (`F1b`):** Land `F1b` as a separate follow-up PR after PR `#24` merges.

---

## 7. Remaining Open Questions

None blocking Wave 1 or Wave 2 execution. Only empirical runtime checks remain until the first live Windows CI run (`F2`):
- Confirm Mesa3D `opengl32.dll` + 4× MSAA fallback (`src/gl_backend.jl:754-762`), hosted `windows-latest` `juliac --trim=safe` linking, and Windows `QueryPerformanceCounter` vs `uv_hrtime()` monotonic clock-base parity (`40-shmbridge-wire-spec.md`).
- Operational scheduling choice only: whether `F1` lands immediately in Wave 1 or right after `#24` merges (disjoint lines in `src/app_shell.jl`, clean rebase either way).
