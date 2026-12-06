# Foundation (d): ShmBridge Wire-Format Spec, C++/Rust Headers, and Worker-Restart Slot-0 Fix

> **Scope:** Foundation item `(d)` — normative `ShmBridge` wire-format specification + C11/C++17 header (**PR F4b**) and zero-dependency Rust wire module (**PR F4c**), preceded by the **worker-restart-at-slot-0 fix** (**PR F4a**) so the spec and headers are accurate from day 1.

---

## 1. Current State in Source

### 1.1 Protocol Constants & Structs (`src/shm_protocol.jl`)
- `SHM_MAGIC = UInt64(0x5347465853484d31)` (`"SGFXSHM1"`), `SHM_VERSION = UInt32(1)` (`src/shm_protocol.jl:4-5`, stored as `UInt64` at header offset `8` in `src/shm_bridge.jl:181`).
- **320-byte cache-line-aligned header (`src/shm_protocol.jl:17-30`):**
  - `0`: `magic::UInt64` (written **last** with release store in `_shm_init_header!`, `src/shm_bridge.jl:185`)
  - `8`: `version::UInt64` (`1`)
  - `16`: `total_bytes::UInt64`
  - `24..63`: reserved zero padding (`40 B`)
  - `64`: `triple_state::UInt64` (bit 63 = dirty, bits `2..62` = sequence, bits `0..1` = 0-based middle slot `0..2`)
  - `72`: `host_hb_ns::UInt64`
  - `80`: `worker_hb_ns::UInt64`
  - `88`: `worker_pid::UInt64`
  - `96`: `worker_status::UInt64` (`0` booting, `1` ready, `2` busy_gc, `3` stopped)
  - `104..127`: reserved zero padding (`24 B`) — **currently unused**
  - `128`: `cmd_head::UInt64` (host-written)
  - `136`: `cmd_tail::UInt64` (worker-written)
  - `192`: `log_head::UInt64` (worker-written)
  - `200`: `log_tail::UInt64` (host-written)
  - `256..303`: `ShmSpec` (`12 × Int32 = 48 B`, `src/shm_protocol.jl:103-116`)
  - `304..319`: trailing header padding (`16 B`)
- **Wire structs (`src/shm_protocol.jl`):**
  - `ShmCmdKind::UInt16` (`:32-39`): `NONE=0, SET_PARAM=1, ACTION=2, TRIGGER_GC=3, RESET=4, SHUTDOWN=5`.
  - `ShmCommand` (`:75-86`, `64 B`): `kind(u16), flags(u16), param_id(i32), arg_i64(i64), arg_f64(f64), arg_f64_2(f64), seq(u64), _pad1..3(3×u64)`.
  - `ShmSlotMeta` (`:211-217`, `32 B`): `sim_time(f64), step_count(i64), series_valid_len(i32), tex_valid(i32), flags(u64)`.
  - `RpcStatus::UInt8` (`:155-161`): `IDLE=0, RUNNING=1, DONE=2, FAILED=3, CANCELLED=4`.
  - **Important distinction:** `ShmRpcState` (`:179-189`, 32 B) is an **in-memory Julia return struct**, whereas the shared-memory **wire RPC slot** (`:192-204`) is **64 bytes**: host owns `0..31` (`host_seq@0`, `req_id@4`, `cmd_kind@8`, `arg0@12`, `arg1@16`, `cancel_id@20`) and worker owns `32..63` (`resp_seq@32`, `resp_req_id@36`, `status@40`, `progress@44`, `result0@48`, `result1@52`).
- **Layout (`compute_shm_layout`, `src/shm_protocol.jl:258-300`):**
  `header(320) | cmd_ring(cap×64) | log_ring(log_cap_bytes) | slot[0..2] | [table] | [rpc]`, all regions 64-byte aligned (`_shm_align64`), with overflow-checked `shm_validate_header` (`:390-398`).

### 1.2 Verification of the Worker-Restart-at-Slot-0 Bug (`src/shm_bridge.jl`)
Code reading **confirms** the hazard:
1. `_shm_build_bridge` (`src/shm_bridge.jl:168`) unconditionally initializes `write_idx = Int32(1)` (0-based slot `0`) and `prod_seq = UInt64(0)`, even when called by `shm_attach` (`:506`) on an already-active shared-memory region.
2. **State-by-state failure trace:**
   - Fresh region (`_shm_init_header!`, `:183`): `W = 0`, `M = 1` (clean), `R = 2` (`write_idx=1, read_idx=3`, `triple_state=1`).
   - Worker 1 publishes 1 frame (`shm_publish!`, `:618-626`): `W = 1`, `M = 0` (dirty), `R = 2`.
   - **Failure Case A (Worker 1 dies before host `shm_acquire!`):** Worker 2 attaches with `W = 0 == M`. Worker 2 writes into slot `0` concurrently with host `shm_acquire!` (torn frame), and when Worker 2 calls `shm_publish!`, it swaps `write_idx=0` into `M` and receives `old & 3 == 0` -> **`W == M == 0` permanently**, and slot `1` is orphaned!
   - **Failure Case B (Host calls `shm_acquire!` -> `W = 1, M = 2 (clean), R = 0`, then Worker 1 dies):** Worker 2 attaches with `W = 0 == R` and immediately overwrites the host's live read slot while the UI renders it!
   - Additionally, `prod_seq` resets to `0`, causing sequence numbers to jump backwards.
3. Note that `shm_attach` (`:507`) and `shm_check_and_restart!` (`:1653`) already call `_shm_heal_rpc_resp_seq!`, confirming worker restart on an existing region is an intended workflow that simply omitted triple-buffer slot recovery.
4. Merged PR `#26` (`a07e975`, on `master`) touches only `shm_spawn_worker` (`:1103-1148`) to append `--parent-pid=<pid>`, which is disjoint from `shm_protocol.jl` and the attach/publish/acquire paths.

---

## 2. Proposed Design

### 2.1 PR F4a: Race-Proof Worker-Restart Slot Recovery
Add one atomic header field in the existing zero-padded gap of cache line 1 (`104..127`):
- **`src/shm_protocol.jl`:** `const SHM_OFF_HOST_READ_SLOT = Int64(104)`. (`SHM_VERSION` remains `1`; `0` = legacy pre-fix host, `1..3` = 1-based slot owned by host.)
- **Zero extra cache-line bounce:** Offset `104` shares cache line 1 (`64..127`) with `SHM_OFF_TRIPLE_STATE` (`64`), which `shm_acquire!` already dirties. `0 B/frame` steady-state overhead.
- **Host writes (`src/shm_bridge.jl`):**
  - `_shm_init_header!`: `_shm_atomic_store!(base, SHM_OFF_HOST_READ_SLOT, UInt64(3))`.
  - `shm_acquire!`: after swapping `SHM_OFF_TRIPLE_STATE` and updating `b.read_idx`, call `_shm_atomic_store!(b.base_ptr, SHM_OFF_HOST_READ_SLOT, UInt64(b.read_idx))`.
- **Pure Core recovery (`src/shm_protocol.jl`):**
  ```julia
  function _shm_recover_worker_slot(read_slot_1b::UInt64, triple_state::UInt64)::Tuple{Bool, Int32, UInt64}
  ```
  - `seq = (triple_state >> 2) & _SHM_SEQ_MASK`
  - If `read_slot_1b == UInt64(0)`: legacy host -> `(true, Int32(1), seq)` (cannot recover slot on pre-fix host, preserves backward compatibility).
  - If `read_slot_1b > UInt64(3)` or `(m = triple_state & UInt64(3)) > UInt64(2)`: invalid -> `(false, Int32(0), UInt64(0))`.
  - `r0 = read_slot_1b - UInt64(1)`
  - If `r0 == m`: torn observation across an in-flight `shm_acquire!` -> `(false, Int32(0), UInt64(0))` (caller retries).
  - Otherwise: `w0 = UInt64(3) - r0 - m` -> `(true, Int32(w0 + UInt64(1)), seq)`.

#### Correctness Proof Across All 6 Concurrent Interleavings
Assume the previous worker has exited (`shm_check_and_restart!` checks `!_shm_pid_alive`), so **only the host** may execute `shm_acquire!` while the new worker runs `shm_attach`. Suppose before `shm_acquire!` the host owns `r_old`, middle is `m_old` (`r_old != m_old`), and the free slot is `w_true = 3 - r_old - m_old`. During `shm_acquire!`, the host swaps `triple_state` (`m_old -> r_old`) and then stores `HOST_READ_SLOT` (`r_old -> m_old`). Because `shm_acquire!` cannot run a second time while no worker is publishing (`dirty == 0`), the unordered pair `{r, m}` is invariant and `shm_attach` can observe only:

| Interleaving | Observed `r0` | Observed `m` | `r0 == m`? | Result |
|---|---|---|---|---|
| 1. Before `shm_acquire!` | `r_old` | `m_old` | No | `3 - r_old - m_old == w_true` (exact) |
| 2. After `shm_acquire!` | `m_old` | `r_old` | No | `3 - m_old - r_old == w_true` (exact) |
| 3. Torn (new `m`, old `r`) | `r_old` | `r_old` | **Yes** | Retry loop |
| 4. Torn (old `m`, new `r`) | `m_old` | `m_old` | **Yes** | Retry loop |
| 5. `shm_acquire!` skipped (`dirty==0`) | `r_old` | `m_old` | No | `w_true` (exact) |
| 6. Legacy host (`read_slot_1b == 0`) | `0` | any `0..2` | n/a | Fallback `(true, 1, seq)` |

In `shm_attach`, spin up to `1024` iterations (`_shm_atomic_load(base, SHM_OFF_HOST_READ_SLOT)` + `_shm_atomic_load(base, SHM_OFF_TRIPLE_STATE)`) until `_shm_recover_worker_slot` returns `ok == true`, then set `b.write_idx = rec_w` and `b.prod_seq = rec_seq`.

### 2.2 PR F4b: Normative Wire Spec + C11/C++17 Header + ABI Tests
1. **Normative Spec (`docs/specs/shm-wire-format-v1.md` + Documenter guide `docs/src/guides/shm_wire_format.md` wired into `docs/make.jl`):**
   - Full byte-offset tables for: Header (`320 B`, including `HOST_READ_SLOT` at `104`), `ShmSpec` (`48 B`), `ShmCommand` (`64 B`), `ShmSlotMeta` (`32 B`), Table cell stride (`_shm_table_cell_stride`), and 64-byte RPC seqlock slots.
   - Worked concrete layout offset example (e.g., `n_scalars=8, n_series=2, series_len=64, tex_w=32, tex_h=32`).
   - Little-endian byte order, `0xAARRGGBB` pixel packing, `LogRing` (`\n`-terminated UTF-8, lines `<= 511 B` drained by host), `CmdRing` (SPSC; note that on worker restart `cmd_head`/`cmd_tail` remain in header so unconsumed commands are delivered once).
   - Explicit **Table Channel Concurrency Note**: `shm_publish_table!` / `shm_reader_table_cell!` (`src/shm_bridge.jl:1165-1215`) have no seqlock or triple-buffer; document that table writes must be synchronized via `ShmSlotMeta.flags` or RPC completion.
   - OS naming, permissions (`0600` + UID on Linux POSIX; `Local\` + owner SDDL on Windows), and monotonic clock-base requirements (`CLOCK_MONOTONIC` on Linux verified; Windows QPC unverified — macOS is deferred until Mac hardware is available).
2. **Single-Header C11 / C++17 Implementation (`bindings/c/strata_shm.h`):**
   - Dual C11 (`<stdatomic.h>`) / C++17 (`<atomic>`) `extern "C"` header with `_Static_assert` / `static_assert` on every struct size (`320`, `48`, `64`, `32`, `64`) and field `offsetof`.
   - Inline `strata_shm_compute_layout`, `strata_shm_validate_header`, wait-free triple-buffer `publish`/`acquire`/restart-slot recovery, `cmd`/`log`/`rpc` helpers, and optional POSIX/Win32 `attach` under `#ifdef STRATA_SHM_IMPLEMENTATION`.

### 2.3 PR F4c: Zero-Dependency Rust Wire Module + Conformance Test
- **`bindings/rust/strata_shm.rs`:**
  - Zero external crate dependencies (compiles with bare `rustc`, no `crates.io` network access required).
  - `#[repr(C)]` structs with `const _: () = assert!(...)` size and `core::mem::offset_of!` checks.
  - `core::sync::atomic` (`Ordering::Acquire` / `Release` / `SeqCst`) triple-buffer `publish`, `acquire`, restart-slot recovery, `cmd`, `log`, and `rpc` seqlock helpers, plus minimal `extern "C"` POSIX/Win32 attach helpers.

---

## 3. Risks & Unknowns

| Risk / Unknown | Status | Notes |
|---|---|---|
| **Monotonic clock base on Windows** | **Unverified** | Linux `clock_gettime(CLOCK_MONOTONIC)` matches Julia `time_ns()`. Windows `QueryPerformanceCounter` vs `uv_hrtime` must be verified against `shm_worker_alive` when `F2` + `F4b`/`F4c` run on `windows-latest`. (macOS is deferred.) |
| **Multi-writer SPSC violation** | Design invariant | Two concurrent workers remain undefined behavior; host must confirm previous worker exit (`!_shm_pid_alive`) before spawning replacement. |
| **Table channel tearing** | Documented | No per-cell atomic/seqlock in `ShmBridge v2`; documented honestly in spec rather than silently changing wire format. |

---

## 4. Test Plan & Mutant Killers

### 4.1 PR F4a (`test/test_shm_bridge.jl` & `test/test_m12_shm_v2.jl`)
- Pure tests for `_shm_recover_worker_slot`: all 6 valid `(r, m)` permutations, all 3 torn `(r == m)` cases, out-of-range `r > 3` / `m == 3`, legacy `r == 0`, sequence extraction and `_SHM_SEQ_MASK`.
- In-memory & 2-process restart tests: publish `1`, `2`, `3`, `7` frames (with and without intermediate `shm_acquire!`), close/kill worker 1, attach worker 2 -> assert `w2.write_idx != host.read_idx`, `w2.write_idx != middle`, `w2.prod_seq >= w1.prod_seq`, publish 10 more frames with distinct canary textures verifying zero torn reads.
- `@allocated == 0` and `assert_zero_dynamic_dispatch` on `_shm_recover_worker_slot`, `shm_acquire!`, `shm_publish!`.

| ID | Mutant | Exact Killing Assertion |
|---|---|---|
| `SR-M1` | `_shm_init_header!` omits `SHM_OFF_HOST_READ_SLOT = 3` | `@test unsafe_load(...) == 3` and restart after 1 publish without acquire recovers `write_idx == 2` |
| `SR-M2` | `shm_acquire!` omits updating `SHM_OFF_HOST_READ_SLOT` | Publish -> `shm_acquire!` (`read_idx` becomes `1`) -> restart worker 2 -> `@test w2.write_idx != host.read_idx` |
| `SR-M3` | `_shm_recover_worker_slot` omits `r0 == m` torn check | `@test !_shm_recover_worker_slot(UInt64(1), UInt64(0))[1]` (and `(2,1)`, `(3,2)`) |
| `SR-M4` | `_shm_recover_worker_slot` uses `r1` instead of `r0 = r1 - 1` | Permutations `(1,1)->invalid`, `(1,2)->w0=0 (1-based 1)`, `(3,1)->w0=1 (1-based 2)` fail |
| `SR-M5` | `shm_attach` resets `prod_seq = 0` instead of `rec_seq` | `@test w2.prod_seq == w1.prod_seq` and next `shm_publish!(w2) == w1.prod_seq + 1` |

### 4.2 PR F4b & PR F4c (`test/test_shm_wire_abi.jl`)
- **Pure Julia ABI golden-offset test** (always runs in `Pkg.test()`): verifies exact numeric offsets (`0, 8, 16, 64, 72, 80, 88, 96, 104, 128, 136, 192, 200, 256, 320`) and `compute_shm_layout` values for 3 specs.
- **Compiler conformance tests** (when `cc`/`c++` for F4b or `rustc` for F4c is on `PATH`; visible `@test_skip` otherwise): compile & run probe verifying all `static_assert`s, layout equality, and live 2-process interop (`shm_create` -> foreign worker attach -> `publish` -> `cmd` -> `log` -> worker restart via offset `104` -> `publish` -> `SHUTDOWN`).

---

## 5. Windows, `--trim=safe`, Core CRAP, and Docs/CHANGELOG Impact

- **Core CRAP:** F4a adds `_shm_recover_worker_slot` (`CC <= 6`) to `src/shm_protocol.jl` (Core) with 100% branch coverage; F4b and F4c touch zero `src/` files.
- **`--trim=safe` & Windows:** `_shm_recover_worker_slot` is pure `isbits` integer math; `shm_bridge.jl` changes use existing `_shm_atomic_load`/`_shm_atomic_store!` primitives.
- **Docs:** `docs/specs/shm-wire-format-v1.md` + `docs/src/guides/shm_wire_format.md` linked in `docs/make.jl`.
- **`CHANGELOG.md`:**
  - **PR F4a:** `Fixed` bullet for worker restart corrupting the triple buffer by resetting to slot 0.
  - **PR F4b:** `Added` bullet for `ShmBridge` wire-format specification and `bindings/c/strata_shm.h`.
  - **PR F4c:** `Added` bullet for zero-dependency Rust `bindings/rust/strata_shm.rs` module.
