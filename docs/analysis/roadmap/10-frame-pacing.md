# Foundation (a): Visibility-Aware Frame Pacing, `ui_request_frame!`, and Live-Edit Error Backoff

> **Design input note:** `idle-throttle-research.md` is not present in this checkout. This design is derived directly from reading `Strata.jl` (`master` `04c1306` / `Release 0.2.0 (#25)`) and open PR `#24` (`feat/live-edit-139`).
>
> **Scope:** Foundation item `(a)` — visibility-aware frame pacing + `ui_request_frame!` / `ui_request_frame_after!(ms)` (**PR F1**), plus the optional add-on for frame-error backoff and `seen_err` bounding in the live-edit loop (**PR F1b**, after PR `#24` merges).

---

## 1. Current State in Source

### 1.1 Interactive Event Loop & `--idle-wait` Stutter (`src/app_shell.jl`)
- `src/app_shell.jl:538-541`:
  ```julia
  base_wait = cfg.idle_wait ? Int32(100) : Int32(0)
  ui_needs_redraw(mw.ui) && (base_wait = min(base_wait, Int32(16)))
  wait_ms = use_srv ? dev_server_wait_cap_ms(srv, base_wait) : base_wait
  wm_poll_events!(wm; timeout_ms = wait_ms)
  ```
- **Stutter defect:** When `cfg.idle_wait == true` and `ui_needs_redraw(mw.ui)` is `true` (active hover/toggle/scroll/spinner/toast animation), `SDL_WaitEventTimeout(..., 16)` sleeps `16 ms` **plus** frame render/present time (~2–5 ms) whenever no SDL input event arrives. That yields ~45–55 Hz instead of smooth 60 Hz vsync pacing.
- **No visibility awareness:** `run_app!` does not know whether windows are hidden or minimized. It still wakes at `100 ms` (or `0 ms` for live apps) and calls `wm_present_window!(wm, pidx, mw.ui.theme.bg)` (`src/app_shell.jl:574`) every iteration.
- **Live apps forced to spin:** `examples/shm_workbench.jl:30`, `examples/vacuum_monitor.jl:24`, `examples/rga_viewer.jl:20`, `examples/process_hmi.jl:33`, `examples/particle_life.jl:19`, and `examples/vacuum_tools.jl:14` set `idle_wait = false` (`wait_ms = 0`), burning CPU/GPU even when minimized or idle between telemetry updates.
- **Custom multi-window loop:** `examples/studio_inspector.jl:57-61` hardcodes `timeout_ms = cfg.idle_wait ? Int32(100) : Int32(0)` (or `16 ms` when `dev_client` is connected) and ignores `ui_needs_redraw`. (`examples/demo.jl:221, 263` also has a custom interactive loop with `100`/`250`/`16` ms.)
- **DevServer cap:** `src/dev_bridge.jl:92-96` (`dev_server_wait_cap_ms`) caps `base_wait_ms` to `8 ms` when a client is connected and `16 ms` while listening.

### 1.2 Redraw Signaling (`src/ui_containers.jl`, `src/layout_engine.jl`)
- `src/layout_engine.jl:662`: `UIContext` has a single boolean `animating::Bool` (default `false` at `:692`).
- `src/ui_containers.jl:177`: `ui_needs_redraw(ui::UIContext)::Bool = ui.animating` (exported at `src/Strata.jl:95`).
- `src/ui_containers.jl:260`: `begin_frame!` resets `ui.animating = false`.
- Internal setters: hover/active easing (`src/ui_containers.jl:682`, `src/ui_widgets.jl:495`), inertial scroll (`src/ui_containers.jl:830`), tooltip dwell (`src/ui_widgets.jl:1110`), spinner (`src/ui_widgets.jl:1610`), and toasts (`src/ui_chrome.jl:101`).
- **Missing public API:** User code (live plots, timers, `ShmBridge` polling, custom `ui_canvas!` animations) has no public `ui_request_frame!` or `ui_request_frame_after!(ms)` seam.

### 1.3 SDL2 Window Events & `InputState` (`src/sdl_events.jl`, `src/sdl.jl`, `src/types.jl`, `src/ui_dev.jl`)
- `src/sdl_events.jl:11-13, 104-124` and `src/sdl.jl:23-26`: `_decode_window_event!` decodes only `MOVED` (4), `RESIZED` (5), `SIZE_CHANGED` (6), `FOCUS_GAINED` (12), `FOCUS_LOST` (13), `CLOSE` (14), and `DISPLAY_CHANGED` (18).
- **Missing SDL2 window events:** `SHOWN` (1), `HIDDEN` (2), `EXPOSED` (3), `MINIMIZED` (7), `MAXIMIZED` (8), `RESTORED` (9).
- `src/types.jl:605-645`: `InputState` has `window_focused::Bool` (`:631`, default `true` at `:643`, sticky across `reset_frame_input!` at `:653-667`), but no visibility, minimized, or exposed flags. No external positional constructors for `InputState` or `UIContext` exist outside `src/types.jl:636` and `src/layout_engine.jl:676`.
- `src/ui_dev.jl:44-66`: `_dev_sync_masked_input!` forwards `window_focused` (`:64`) to the masked `InputState`; it must also forward the new visibility flags.

### 1.4 Live-Edit Loop in Open PR `#24` (`feat/live-edit-139`)
- By inspection of PR `#24` (`src/app_shell.jl`, `src/live_edit.jl`, `ext/StrataReviseExt.jl`):
  - `_live_one_frame!` wraps `before_frame!`, `invokelatest(call)`, and `wm_present_window!` in `try/catch`, rethrowing `InterruptException`, calling `_live_report_error!(h, e)` (which deduplicates via `seen_err::Set{String}`), and skipping presentation on error so the last good frame stays visible.
  - `_live_task!` clears `empty!(h.seen_err)` when a frame succeeds (`kind == Int32(0)`).
  - **Missing in `#24`:**
    1. `_live_poll_timeout_ms()` always returns `Int32(0)`. When user code throws on every frame, `_live_task!` spins at 100% of one CPU core until the file is fixed.
    2. `seen_err::Set{String}` is unbounded if an error message includes a changing value (e.g., timestamp or frame counter).

---

## 2. Proposed Design

### 2.1 Core State & Public API (PR F1)
All Core additions stay in `src/types.jl`, `src/layout_engine.jl`, `src/ui_containers.jl`, `src/ui_dev.jl`, and `src/Strata.jl` (zero FFI, zero I/O, `0 B/frame`, Core `CRAP <= 30`):

1. **`InputState` (`src/types.jl:605-667`):**
   - Add three `Bool` fields after `window_focused`:
     - `window_visible::Bool` (default `true`, sticky across `reset_frame_input!`)
     - `window_minimized::Bool` (default `false`, sticky across `reset_frame_input!`)
     - `window_exposed::Bool` (default `false`, cleared to `false` in `reset_frame_input!`)
   - Forward all three in `_dev_sync_masked_input!` (`src/ui_dev.jl:44-66`).

2. **`UIContext` (`src/layout_engine.jl:634-696`):**
   - Add two fields after `animating::Bool`:
     - `redraw_requested::Bool` (default `false`, reset to `false` in `begin_frame!`)
     - `redraw_after_ms::Int32` (default `Int32(-1)`, meaning "no timed request"; reset to `Int32(-1)` in `begin_frame!`)

3. **Exported Public API (`src/ui_containers.jl`, `src/Strata.jl`):**
   ```julia
   ui_request_frame!(ui::UIContext)::Nothing
   ui_request_frame_after!(ui::UIContext, delay_ms::Int32)::Nothing
   ui_request_frame_after!(ui::UIContext, delay_ms::Int)::Nothing
   ui_request_frame_after!(ui::UIContext, delay_ms::Float32)::Nothing
   ui_request_frame_after!(ui::UIContext, delay_ms::Float64)::Nothing
   ui_redraw_wait_ms(ui::UIContext)::Int32
   ```
   - `ui_request_frame!(ui)`: sets `ui.redraw_requested = true` and `ui.redraw_after_ms = Int32(0)`.
   - `ui_request_frame_after!(ui, delay_ms)`:
     - Concrete typed overloads (`Int32`, `Int`, `Float32`, `Float64`) for `--trim=safe` static dispatch.
     - Float overloads: if `isnan(delay_ms)` or `delay_ms == Inf` (or `isinf(delay_ms) && delay_ms > 0`), return `nothing` (ignore invalid/infinite delay). Negative `-Inf` or `<= 0` triggers `ui_request_frame!(ui)`.
     - `delay_ms <= 0`: calls `ui_request_frame!(ui)`.
     - Positive finite: clamps to `1..86_400_000` ms (`Int32`) without `InexactError` overflow, then sets:
       `ui.redraw_after_ms = ui.redraw_after_ms < Int32(0) ? ms32 : min(ui.redraw_after_ms, ms32)`.
       (Calling `ui_request_frame_after!(ui, 50)` followed by `ui_request_frame_after!(ui, 10)` keeps `10`.)
   - `ui_redraw_wait_ms(ui)`: returns `Int32(0)` if `ui.animating || ui.redraw_requested`, else `ui.redraw_after_ms` (`Int32(-1)` if none).
   - `ui_needs_redraw(ui)` (`src/ui_containers.jl:177`): updated to `ui.animating || ui.redraw_requested || ui.redraw_after_ms == Int32(0)` so existing callers remain 100% compatible.

### 2.2 SDL2 Window Visibility Decoding (`src/sdl_events.jl`)
Add constants matching `<SDL2/SDL_video.h>` `SDL_WindowEventID`:
- `SDL_WINDOWEVENT_SHOWN     = UInt8(1)`
- `SDL_WINDOWEVENT_HIDDEN    = UInt8(2)`
- `SDL_WINDOWEVENT_EXPOSED   = UInt8(3)`
- `SDL_WINDOWEVENT_MINIMIZED = UInt8(7)`
- `SDL_WINDOWEVENT_MAXIMIZED = UInt8(8)`
- `SDL_WINDOWEVENT_RESTORED  = UInt8(9)`

Note: `SDL_WINDOWEVENT_FOCUS_GAINED`, `FOCUS_LOST`, and `CLOSE` are unexported internal constants in `src/sdl_events.jl:11-13`, while `SDL_WINDOWEVENT_DISPLAY_CHANGED` is exported at `src/Strata.jl:45`. Keep the 6 new constants unexported in `src/sdl_events.jl` (accessible as `Strata.SDL_WINDOWEVENT_*` in tests) to avoid polluting the public namespace.

In `_decode_window_event!` (`src/sdl_events.jl:104-124`):
- `SHOWN`: `input.window_visible = true; input.window_exposed = true`
- `HIDDEN`: `input.window_visible = false`
- `EXPOSED`: `input.window_exposed = true`
- `MINIMIZED`: `input.window_minimized = true`
- `MAXIMIZED`: `input.window_minimized = false; input.window_exposed = true`
- `RESTORED`: `input.window_minimized = false; input.window_visible = true; input.window_exposed = true`

### 2.3 Pure Frame-Pacing Policy (`src/app_shell.jl`, `src/multi_window.jl`)
Define a pure, allocation-free, statically dispatched helper `_frame_wait_ms`:

```julia
function _frame_wait_ms(;
    idle_wait::Bool,
    visible::Bool,
    minimized::Bool,
    focused::Bool,
    exposed::Bool,
    redraw_ms::Int32,
    elapsed_ms::Int32 = Int32(0),
    dev_cap_ms::Int32 = Int32(-1),
    vsync::Bool = true,
    hidden_wait_ms::Int32 = Int32(250),
    unfocused_idle_ms::Int32 = Int32(250),
    focused_idle_ms::Int32 = Int32(100),
    novsync_pace_ms::Int32 = Int32(16),
)::Int32
```

**Deterministic Truth Table:**

| Priority | Condition | Base `wait_ms` | Notes |
|---|---|---|---|
| 1 | `!visible \|\| minimized` | `hidden_wait_ms` (`250`) | Overrides `!idle_wait` and `redraw_ms == 0`; UI stops spinning when minimized/hidden. |
| 2 | `exposed` | `Int32(0)` | Immediate repaint on damage/restore. |
| 3 | `!idle_wait` (and visible, not minimized) | `Int32(0)` | Continuous / uncapped mode. |
| 4 | `redraw_ms == Int32(0)` and `vsync` | `Int32(0)` | **Fixes `--idle-wait` stutter**: let vsync pace at full refresh rate instead of sleeping `16 ms + render_ms`. |
| 5 | `redraw_ms == Int32(0)` and `!vsync` | `max(novsync_pace_ms - max(elapsed_ms, Int32(0)), Int32(0))` | Targets ~60 Hz without spinning CPU when vsync is off. |
| 6 | `redraw_ms > Int32(0)` | `min(max(redraw_ms - max(elapsed_ms, Int32(0)), Int32(0)), idle_cap)` | `idle_cap = focused ? focused_idle_ms : unfocused_idle_ms`. |
| 7 | `redraw_ms < Int32(0)` (idle) | `focused ? focused_idle_ms : unfocused_idle_ms` | `100 ms` focused (keeps caret blink crisp), `250 ms` unfocused. |
| Final | `dev_cap_ms >= Int32(0)` | `min(base, dev_cap_ms)` | Applied after all rules so `DevServer` stays responsive even when hidden. |

**Interactive Loop Behavior (`_run_app_interactive_wm!` in `src/app_shell.jl:537-587`):**
1. Add `_wm_visibility_summary(wm::WindowManager)` in `src/multi_window.jl` returning `(any_visible::Bool, all_minimized::Bool, any_focused::Bool, any_exposed::Bool, min_redraw_ms::Int32)` across all open windows (`0 B` allocation).
2. Track `frame_work_ms::Int32` (measured from `tr0` to post-present) and `dev_cap = use_srv ? dev_server_wait_cap_ms(srv, Int32(100)) : Int32(-1)` (or a direct `dev_server_cap_ms(srv)` returning `-1` when inactive).
3. Compute `wait_ms = _frame_wait_ms(...)` and call `wm_poll_events!(wm; timeout_ms = wait_ms)`.
4. **Skip presentation when hidden/minimized:** If `!any_visible || all_minimized`, still run `dev_server_poll!`, `step_fn` (so heartbeats/IPC/timers stay alive at 4 Hz), and `_app_handle_capture!` if `srv.capture_requested`, **but skip `render_fn` / `wm_present_window!`** unless `srv.capture_requested` is set.
5. Also wire `_wm_visibility_summary` + `_frame_wait_ms` into `examples/studio_inspector.jl:57-61` (its multi-window loop currently ignores `ui_needs_redraw`).

### 2.4 Optional Add-on: Live-Edit Frame-Error Backoff & `seen_err` Cap (PR F1b, after PR `#24`)
Borrowing Mirage.jl's live-loop resilience idea (without copying any Mirage code):
- PR `#24` already catches frame errors, deduplicates via `seen_err`, keeps the previous frame on screen, and clears `seen_err` on recovery.
- **Two surgical additions in `src/app_shell.jl` + `ext/StrataReviseExt.jl`:**
  1. Pure `_live_error_backoff_ms(consec_errors::Int32)::Int32`: `0 -> 0`, `1 -> 50`, `2 -> 100`, `>= 3 -> 200`.
  2. Cap `seen_err` at `_LIVE_MAX_SEEN_ERR = 64`; when full, emit one `"[run_live!] error log cap reached; suppressing further distinct errors until a frame succeeds"` message and stop inserting until `empty!(h.seen_err)` on a good frame.
  3. **Scheduler-safe wait:** Because `_live_task!` runs `@async` on thread 1 alongside the REPL (`src/app_shell.jl:746, 833` in PR `#24`), it **must not** sleep inside C `SDL_WaitEventTimeout` for backoff. Instead, use `timedwait(() -> h.stop[] || wake_pred(h), backoff_ms / 1000.0; pollint = 0.005)` where `StrataReviseExt` passes `wake_pred = _ -> !isempty(Revise.revision_queue)`, waking immediately on a new Revise edit or `stop_live!`.

---

## 3. Risks & Unknowns

| Risk / Unknown | Impact | Mitigation / Status |
|---|---|---|
| **SDL2 lacks true occlusion events** | A visible window completely covered by another OS window is not reported as hidden by SDL2 (`SDL_EVENT_WINDOW_OCCLUDED` requires SDL3). | Covered windows that lose focus drop to `unfocused_idle_ms` (`250 ms`). Document SDL3 as the future fix for full occlusion. |
| **Windows minimize `0×0` resize** | Some Windows drivers emit `SDL_WINDOWEVENT_RESIZED(0, 0)` alongside `MINIMIZED`. | `src/sdl_events.jl:109` already guards `w > 0 && h > 0`; skipping `wm_present_window!` when `all_minimized` avoids DWM `SwapBuffers` stalls. |
| **Wayland `MINIMIZED` / `HIDDEN` delivery** | Some Wayland compositors omit `MINIMIZED` or defer `HIDDEN`. | Unverified without a live Wayland compositor; safe fallback is `focused == false` (`250 ms`). |
| **Custom loop in `examples/demo.jl`** | `examples/demo.jl:221, 263` uses its own loop instead of `run_app!`. | Leave `demo.jl` untouched in F1 to keep diff small; can adopt `_frame_wait_ms` separately. |
| **Missing `idle-throttle-research.md`** | Cannot cross-check whether that note proposed additional thresholds or CLI flags. | Thresholds (`100`/`250`/`250`/`16` ms) are explicit keyword defaults on `_frame_wait_ms` and easy to tune. |

---

## 4. Test Plan & Mutant Killers (No-Cheating-Tests Discipline)

Create standalone **`test/test_frame_pacing.jl`** (added to `_RUNTEST_FILES_PART1`/`_RUNTEST_FILES_PART2` in `test/runtests.jl` and `_O7_EXPECTED_RUNTEST_FILES` in `test/test_ci_sharding.jl` from landed PR `#32`, `cc357e8`). Keeping it separate from `test/test_app_shell.jl` avoids merge conflicts with PR `#30`.

- **Zero wall-clock timing asserts:** All tests drive pure `_frame_wait_ms`, synthetic 56-byte SDL2 event buffers, and `UIContext` with synthetic `elapsed_ms`.
- **Steady-state allocation & static dispatch proofs:**
  - `@allocated == 0` for `ui_request_frame!`, `ui_request_frame_after!` (`Int32`/`Int`/`Float32`/`Float64`), `ui_redraw_wait_ms`, `decode_sdl_event!`, `_frame_wait_ms`, and `_wm_visibility_summary`.
  - `assert_zero_dynamic_dispatch` for all new functions.

### Mutant-Killer Matrix (Every Killer Asserts via `Test Failed`, 0 `Error During Test`)

| ID | Mutant | Exact Killing Assertion |
|---|---|---|
| `FP-M1` | `ui_request_frame_after!(ui, NaN)` treats `NaN` as `<= 0` and requests immediate frame | `@test ui_redraw_wait_ms(ui) == Int32(-1)` after `ui_request_frame_after!(ui, NaN)` |
| `FP-M2` | `ui_request_frame_after!(ui, Inf)` clamps to `86_400_000` instead of ignoring `+Inf` | `@test ui_redraw_wait_ms(ui) == Int32(-1)` after `ui_request_frame_after!(ui, Inf)` |
| `FP-M3` | `ui_request_frame_after!(ui, 0.0f0)` or `-5` ignored instead of immediate | `@test ui_redraw_wait_ms(ui) == Int32(0) && ui_needs_redraw(ui)` |
| `FP-M4` | `ui_request_frame_after!(ui, 50); ui_request_frame_after!(ui, 10)` overwrites with `max` or last-wins (`10` then `50` -> `50`) | Test both orders `(50, 10)` and `(10, 50)` -> both assert `ui_redraw_wait_ms(ui) == Int32(10)` |
| `FP-M5` | `begin_frame!` forgets to reset `redraw_requested` or `redraw_after_ms` | Request frame in frame 1, call `begin_frame!` for frame 2 -> `@test !ui_needs_redraw(ui) && ui_redraw_wait_ms(ui) == Int32(-1)` |
| `FP-M6` | `_decode_window_event!` swaps `SHOWN`/`HIDDEN` or omits `MINIMIZED`/`RESTORED`/`MAXIMIZED`/`EXPOSED` | Synthetic event buffer per enum ID asserting exact `window_visible`, `window_minimized`, `window_exposed` transitions |
| `FP-M7` | `reset_frame_input!` clears `window_visible` or `window_minimized`, or forgets to clear `window_exposed` | Set `visible=false, minimized=true, exposed=true`, call `reset_frame_input!` -> assert `visible==false, minimized==true, exposed==false` |
| `FP-M8` | `_dev_sync_masked_input!` drops forwarding of `window_visible` or `window_minimized` | Sync masked input from non-default `InputState` -> assert masked fields match |
| `FP-M9` | `_frame_wait_ms` ignores `minimized` when `!idle_wait` or `redraw_ms == 0` | `@test _frame_wait_ms(idle_wait=false, visible=true, minimized=true, ..., redraw_ms=Int32(0)) == Int32(250)` |
| `FP-M10` | `_frame_wait_ms` returns `16` instead of `0` when `vsync=true && redraw_ms==0` | `@test _frame_wait_ms(idle_wait=true, visible=true, minimized=false, focused=true, exposed=false, redraw_ms=Int32(0), vsync=true) == Int32(0)` |
| `FP-M11` | `_frame_wait_ms` ignores `elapsed_ms` when `vsync=false` or `redraw_ms > 0` | With `elapsed_ms=Int32(5)`, assert `redraw_ms=Int32(0), vsync=false` -> `11`, and `redraw_ms=Int32(20)` -> `15` |
| `FP-M12` | `_frame_wait_ms` ignores `dev_cap_ms` or treats `dev_cap_ms == -1` as `0` | Test `dev_cap_ms=Int32(-1)` leaves `250`, and `dev_cap_ms=Int32(8)` caps `250` -> `8` |
| `FP-M13` | (PR F1b) `_live_error_backoff_ms` returns `0` or misses cap at `200`, or `seen_err` exceeds `64` | Assert `0->0, 1->50, 2->100, 3->200, 10->200` and `length(h.seen_err) == 64` after 70 distinct errors |

---

## 5. Windows, `--trim=safe`, Core CRAP, and Docs/CHANGELOG Impact

- **Windows:** Eliminates minimized DWM `SwapBuffers` stalls; zero new Win32 FFI.
- **`--trim=safe`:** All new functions use concrete types and typed overloads; zero closures or `Any` containers.
- **Core CRAP:** Touches Core files (`src/types.jl`, `src/layout_engine.jl`, `src/ui_containers.jl`, `src/ui_dev.jl`). Keep each new helper small (`CC <= 6`) with 100% line coverage in `test/test_frame_pacing.jl` so Core `CRAP <= 30` is preserved with large margin.
- **Clean Architecture:** All Core changes are pure state/math (`test/runtests.jl:404-425`); SDL event decoding and `_frame_wait_ms` stay in Platform Shell (`src/sdl_events.jl`, `src/app_shell.jl`, `src/multi_window.jl`).
- **Docs (`docs/make.jl` `checkdocs = :exports`):** Document `ui_request_frame!`, `ui_request_frame_after!`, and `ui_redraw_wait_ms` in `docs/src/api/layout_and_state.md`.
- **`CHANGELOG.md`:** User-facing `Added` / `Fixed` bullets for `ui_request_frame!`, `ui_request_frame_after!`, visibility-aware idle throttling, and fixing `--idle-wait` animation stutter (and for F1b: live-edit error-loop CPU backoff).
