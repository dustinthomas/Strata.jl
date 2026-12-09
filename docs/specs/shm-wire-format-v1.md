# Strata `ShmBridge` Wire-Format Specification (v1)

- **Spec Version:** `1.0`
- **Wire Protocol Version (`SHM_VERSION`):** `1`
- **Magic (`SHM_MAGIC`):** `0x5347465853484d31` (ASCII `"SGFXSHM1"` in big-endian byte order; stored as a little-endian `uint64_t`)
- **Reference Implementation:** `src/shm_protocol.jl` and `src/shm_bridge.jl`
- **C11/C++17 Header:** [`bindings/c/strata_shm.h`](../../bindings/c/strata_shm.h)

---

## 1. Versioning & Compatibility Rules

1. **Magic & Version Handshake:**
   - The host initializes the entire region to `0`, writes `spec`, `version` (`1`), `total_bytes`, `triple_state` (`1`), `host_read_slot` (`3`), and `worker_status` (`0`), and **last** writes `magic = SHM_MAGIC` with a `release` store.
   - Attaching processes read `magic` with an `acquire` load, then read `version`, `total_bytes`, and `spec`, and validate all fields before mapping the full region.
2. **Version `1` Evolution:**
   - `SHM_VERSION` remains `1` for both original v1 regions, additive v2 fields (`table_rows`, `table_cols`, `table_cell_bytes`, `rpc_slots` in `ShmSpec`), and the F4a `host_read_slot` header field at byte offset `104`.
   - Zero-initialized reserved header fields mean `0` (`host_read_slot == 0` is interpreted as a legacy pre-F4a host; `table_rows == 0`, `table_cols == 0`, `rpc_slots == 0` disable v2 sections).
3. **When `SHM_VERSION` Must Bump:**
   - Any incompatible change to existing header offsets (`0..319`), `ShmSpec` field meanings, `ShmCommand` / `ShmSlotMeta` / RPC slot layouts, `triple_state` bit packing, or section ordering requires incrementing `SHM_VERSION` (e.g., to `2`) and updating `shm_validate_header`.
   - Implementations MUST reject any region whose `magic != SHM_MAGIC` or `version != 1`.

---

## 2. Endianness, Alignment, and Region Naming

- **Endianness:** Host-native **little-endian** (x86_64/aarch64 Linux and x86_64 Windows). Big-endian hosts are unsupported / unspecified.
- **Alignment:** All top-level sections and per-slot sub-arrays are aligned to **64 bytes** via `align64(n) = (n + 63) & ~63`. Table cells are aligned to **4 bytes**.
- **Region Naming & Permissions (Linux / POSIX):**
  - Names are normalized to begin with `/` (default `"/strata_shm"` if empty).
  - Created via `shm_open(name, O_CREAT | O_EXCL | O_RDWR, 0600)` (if `EEXIST`, unlinks and retries once; fails if owned by another user) followed by `fchmod(fd, 0600)` and `ftruncate(fd, total_bytes)`.
  - Attachers open with `shm_open(name, O_RDWR, 0600)` and verify via `fstat` that `st_uid == geteuid()`, `(st_mode & 0077) == 0`, and `st_size >= required_bytes`.
- **Region Naming & Permissions (Windows):**
  - Names are normalized to `Local\<name>` (unless already prefixed with `Local\` or `Global\`; leading `/` is stripped and replaced with `Local\`; default `"Local\strata_shm"` if empty).
  - Created via `CreateFileMappingA` with `PAGE_READWRITE` (`0x04`) and an owner-only SDDL security descriptor (`D:P(A;;GA;;;<owner_sid>)`). Fails if `ERROR_ALREADY_EXISTS` (`183`).
  - Attachers open via `OpenFileMappingA` (`FILE_MAP_ALL_ACCESS`, `0x000f001f`) and verify `VirtualQuery` `RegionSize` / `NtQuerySection` size `>= required_bytes`.
- **macOS:** Unspecified / deferred.

---

## 3. Roles & Lifecycle

| Role | Value | Responsibilities |
| :--- | :--- | :--- |
| `SHM_HOST` | `0x00` | Creates/resizes/zeroes/initializes the region; reads triple-buffer slots (`shm_acquire!`); writes `host_hb_ns`, `host_read_slot`, `cmd_head`, `log_tail`, and RPC host fields (`0..31`); unlinks POSIX shm on `shm_close!`. |
| `SHM_WORKER` | `0x01` | Opens/validates/maps existing region; recovers `write_idx` & `prod_seq` (and heals odd RPC `resp_seq`); writes triple-buffer slots (`shm_publish!`); writes `worker_hb_ns`, `worker_pid`, `worker_status`, `cmd_tail`, `log_head`, and RPC worker fields (`32..63`). |

Multi-writer concurrent workers are **undefined behavior**. On worker restart, the host MUST confirm the previous worker process has exited before spawning a replacement.

**Scope Note:** Detecting a host-recreated region from an already-attached worker (automatic worker reattach) is **not** implemented and is outside this specification.

---

## 4. Header Layout (`320` Bytes)

The fixed header is `320` bytes (`SHM_HEADER_BYTES`), partitioned into five 64-byte cache-line groups:

| Offset | Size | Type | Align | Field | Writer | Atomicity / Notes |
| :---: | :---: | :--- | :---: | :--- | :--- | :--- |
| `0` | 8 | `uint64_t` | 8 | `magic` | Host | `release` store last in init; `acquire` load on attach (`0x5347465853484d31`) |
| `8` | 8 | `uint64_t` | 8 | `version` | Host | Plain store in init (`1`); read after `magic` |
| `16` | 8 | `uint64_t` | 8 | `total_bytes` | Host | Plain store in init; read after `magic` |
| `24` | 40 | `uint8_t[40]` | — | *reserved* | Host | Zero-initialized |
| `64` | 8 | `uint64_t` | 8 | `triple_state` | Both | `seq_cst` swap (`publish`/`acquire`); `acquire` load (`acquire`/recovery); `release` init (`1`) |
| `72` | 8 | `uint64_t` | 8 | `host_hb_ns` | Host | `release` store (`time_ns()`) |
| `80` | 8 | `uint64_t` | 8 | `worker_hb_ns` | Worker | `release` store (`time_ns()`); `acquire` load on host |
| `88` | 8 | `uint64_t` | 8 | `worker_pid` | Worker | `release` store (`getpid()`); `acquire` load on host |
| `96` | 8 | `uint64_t` | 8 | `worker_status` | Worker | `release` store (`ShmStatus`); `acquire` load on host |
| `104` | 8 | `uint64_t` | 8 | `host_read_slot` | Host | `release` store (`3` on init, `1..3` after `acquire`); `acquire` load on worker attach (`0` = legacy host) |
| `112` | 16 | `uint8_t[16]` | — | *reserved* | Host | Zero-initialized |
| `128` | 8 | `uint64_t` | 8 | `cmd_head` | Host | `release` store; `acquire` load |
| `136` | 8 | `uint64_t` | 8 | `cmd_tail` | Worker | `release` store; `acquire` load |
| `144` | 48 | `uint8_t[48]` | — | *reserved* | Host | Zero-initialized |
| `192` | 8 | `uint64_t` | 8 | `log_head` | Worker | `release` store; `acquire` load |
| `200` | 8 | `uint64_t` | 8 | `log_tail` | Host | `release` store; `acquire` load |
| `208` | 48 | `uint8_t[48]` | — | *reserved* | Host | Zero-initialized |
| `256` | 48 | `ShmSpec` | 4 | `spec` | Host | Plain store in init; read after `magic` |
| `304` | 16 | `uint8_t[16]` | — | *reserved* | Host | Trailing header padding, zero-initialized |

### `ShmStatus` (`uint64_t` at offset `96`)
- `0`: `SHM_STATUS_BOOTING`
- `1`: `SHM_STATUS_READY`
- `2`: `SHM_STATUS_BUSY_GC`
- `3`: `SHM_STATUS_STOPPED`

---

## 5. Wire Structs

### 5.1 `ShmSpec` (`48` Bytes at Header Offset `256`)

| Offset | Size | Type | Field | Valid Range / Constraint |
| :---: | :---: | :--- | :--- | :--- |
| `0` | 4 | `int32_t` | `n_scalars` | `1 .. 4096` (`SHM_MAX_SCALARS`) |
| `4` | 4 | `int32_t` | `n_series` | `0 .. 64` (`SHM_MAX_SERIES`) |
| `8` | 4 | `int32_t` | `series_len` | `1 .. 1,048,576` (`SHM_MAX_SERIES_LEN`) |
| `12` | 4 | `int32_t` | `tex_w` | `1 .. 4096` (`SHM_MAX_TEX_DIM`) |
| `16` | 4 | `int32_t` | `tex_h` | `1 .. 4096` (`SHM_MAX_TEX_DIM`) |
| `20` | 4 | `int32_t` | `log_cap_bytes` | Power of 2 in `256 .. 1,048,576` (`SHM_MAX_LOG_CAP_BYTES`) |
| `24` | 4 | `int32_t` | `cmd_ring_cap` | Power of 2 in `8 .. 4096` (`SHM_MAX_CMD_RING_CAP`) |
| `28` | 4 | `int32_t` | `_pad` | `0` (unspecified if non-zero) |
| `32` | 4 | `int32_t` | `table_rows` | `0 .. 4096` |
| `36` | 4 | `int32_t` | `table_cols` | `0 .. 64` |
| `40` | 4 | `int32_t` | `table_cell_bytes` | `8 .. 256` if `table_rows > 0 && table_cols > 0`; else `0 .. 256` |
| `44` | 4 | `int32_t` | `rpc_slots` | `0 .. 256` |

### 5.2 `ShmCommand` (`64` Bytes per Entry in `CmdRing`)

| Offset | Size | Type | Field | Notes |
| :---: | :---: | :--- | :--- | :--- |
| `0` | 2 | `uint16_t` | `kind` | `ShmCmdKind`: `0=NONE, 1=SET_PARAM, 2=ACTION, 3=TRIGGER_GC, 4=RESET, 5=SHUTDOWN` |
| `2` | 2 | `uint16_t` | `flags` | Command flags |
| `4` | 4 | `int32_t` | `param_id` | Parameter or action ID |
| `8` | 8 | `int64_t` | `arg_i64` | Integer argument |
| `16` | 8 | `double` | `arg_f64` | Primary float64 argument |
| `24` | 8 | `double` | `arg_f64_2` | Secondary float64 argument |
| `32` | 8 | `uint64_t` | `seq` | Monotonic 1-based host command sequence |
| `40` | 24 | `uint64_t[3]` | `_pad1.._pad3` | Zero padding |

### 5.3 `ShmSlotMeta` (`32` Bytes at Offset `0` of Each Slot)

| Offset | Size | Type | Field | Notes |
| :---: | :---: | :--- | :--- | :--- |
| `0` | 8 | `double` | `sim_time` | Simulation timestamp |
| `8` | 8 | `int64_t` | `step_count` | Simulation step count |
| `16` | 4 | `int32_t` | `series_valid_len` | Number of valid points in `xs` / `ys` |
| `20` | 4 | `int32_t` | `tex_valid` | Non-zero if texture buffer is valid |
| `24` | 8 | `uint64_t` | `flags` | User/application flags |

### 5.4 `RPC` Wire Slot (`64` Bytes per Slot in `RPC` Section)

Note: `ShmRpcState` (`32` bytes in `src/shm_protocol.jl`) is an **in-memory** return struct, **not** the shared-memory wire layout. Each wire RPC slot is `64` bytes, split into two single-writer halves:

| Offset | Size | Type | Field | Writer | Notes |
| :---: | :---: | :--- | :--- | :--- | :--- |
| `0` | 4 | `uint32_t` | `host_seq` | Host | Seqlock (`seq_cst`): odd = writing, even = published |
| `4` | 4 | `uint32_t` | `req_id` | Host | Non-zero request ID (`release` / `acquire`) |
| `8` | 4 | `uint32_t` | `cmd_kind` | Host | `uint16_t` command kind zero-extended to `uint32_t` |
| `12` | 4 | `uint32_t` | `arg0` | Host | IEEE-754 `float` bitcast to `uint32_t` |
| `16` | 4 | `uint32_t` | `arg1` | Host | IEEE-754 `float` bitcast to `uint32_t` |
| `20` | 4 | `uint32_t` | `cancel_id` | Host | Cancelled `req_id` (`release` / `acquire`) |
| `24` | 8 | `uint8_t[8]` | *reserved* | Host | Zero padding |
| `32` | 4 | `uint32_t` | `resp_seq` | Worker | Seqlock (`seq_cst`): odd = writing, even = published |
| `36` | 4 | `uint32_t` | `resp_req_id` | Worker | `req_id` answered by worker |
| `40` | 4 | `uint32_t` | `status` | Worker | `RpcStatus` (`0=IDLE, 1=RUNNING, 2=DONE, 3=FAILED, 4=CANCELLED`) |
| `44` | 4 | `uint32_t` | `progress` | Worker | IEEE-754 `float` bitcast to `uint32_t` |
| `48` | 4 | `uint32_t` | `result0` | Worker | IEEE-754 `float` bitcast to `uint32_t` |
| `52` | 4 | `uint32_t` | `result1` | Worker | IEEE-754 `float` bitcast to `uint32_t` |
| `56` | 8 | `uint8_t[8]` | *reserved* | Worker | Zero padding |

---

## 6. Region Layout & Slot Structure

Sections are laid out contiguously in memory, each starting on a 64-byte boundary:

```
[ Header (320 B) ]
[ CmdRing (cmd_ring_cap * 64 B) ]
[ LogRing (log_cap_bytes B) ]
[ Slot 0 (slot_stride B) ] [ Slot 1 (slot_stride B) ] [ Slot 2 (slot_stride B) ]
[ Table (optional: table_rows * table_cols * cell_stride B) ]
[ RPC (optional: rpc_slots * 64 B) ]
```

Exact formulas (`compute_shm_layout`):
1. `cmd_ring_offset = align64(320) = 320`
2. `cmd_ring_bytes = cmd_ring_cap * 64`
3. `log_ring_offset = align64(cmd_ring_offset + cmd_ring_bytes)`
4. `log_ring_bytes = log_cap_bytes`
5. `slots_base = align64(log_ring_offset + log_ring_bytes)`
6. Within each slot (`slot_offsets[i] = slots_base + i * slot_stride` for `i in 0..2`):
   - `meta_rel = 0` (`ShmSlotMeta`, 32 B)
   - `scalars_rel = align64(32) = 64` (`n_scalars * 8` B of `double`)
   - `xs_rel = align64(scalars_rel + n_scalars * 8)` (`series_len * 8` B of `double`)
   - `ys_stride = align64(series_len * 8)`
   - `ys_rel = align64(xs_rel + series_len * 8)` (`n_series * ys_stride` B of `double`; series `s` at `ys_rel + s * ys_stride`)
   - `tex_rel = align64(ys_rel + n_series * ys_stride)` (`tex_w * tex_h * 4` B of packed ARGB8888 `uint32_t`, row-major)
   - `slot_stride = align64(tex_rel + tex_w * tex_h * 4)`
7. `cur_end = align64(slots_base + 3 * slot_stride)`
8. If `table_rows > 0 && table_cols > 0`:
   - `cell_stride = (4 + table_cell_bytes + 3) & ~3`
   - `table_off = cur_end`
   - `table_bytes = table_rows * table_cols * cell_stride`
   - `cur_end = align64(table_off + table_bytes)`
   (Else `table_off = 0, table_bytes = 0`.)
9. If `rpc_slots > 0`:
   - `rpc_off = cur_end`
   - `rpc_bytes = rpc_slots * 64`
   - `cur_end = align64(rpc_off + rpc_bytes)`
   (Else `rpc_off = 0, rpc_bytes = 0`.)
10. `total_bytes = cur_end`.

### Worked Example
For `n_scalars=8, n_series=2, series_len=64, tex_w=32, tex_h=32, log_cap_bytes=256, cmd_ring_cap=8, table_rows=0, table_cols=0, rpc_slots=0`:
- `cmd_ring_offset = 320`, `cmd_ring_bytes = 512` (`320..831`)
- `log_ring_offset = 832`, `log_ring_bytes = 256` (`832..1087`)
- `slots_base = 1088`
- Per-slot: `meta_rel = 0`, `scalars_rel = 64` (`64 B`), `xs_rel = 128` (`512 B`), `ys_stride = 512`, `ys_rel = 640` (`1024 B`), `tex_rel = 1664` (`4096 B`), `slot_stride = 5760`
- `slot_offsets = (1088, 6848, 12608)`
- `total_bytes = 18368`

---

## 7. Triple-Buffer, Sequence Numbers & F4a Restart Recovery

### 7.1 `triple_state` Bit Layout (`uint64_t` at offset `64`)
- **Bit `63`:** `DIRTY_BIT` (`1ULL << 63`). `1` = unread frame in middle slot; `0` = clean.
- **Bits `2..62` (61 bits):** `seq & 0x1fffffffffffffff`.
  - Worker increments `prod_seq = (prod_seq + 1) & 0x1fffffffffffffff` on each `shm_publish!`.
  - Wraps modulo `2^61` (`0x2000000000000000`).
- **Bits `0..1` (2 bits):** `0`-based middle slot index (`0`, `1`, or `2`).

### 7.2 Steady-State Protocol
Julia's `ShmBridge.write_idx` / `ShmBridge.read_idx` and `strata_shm_recover_worker_slot` use **1-based** slot indices (`1..3`), whereas the `triple_state` bitfield (bits `0..1`) stores **0-based** slot indices (`0..2`, i.e., `index_1b - 1`). Below, `write_idx_1b` and `read_idx_1b` are 1-based locals (`1..3`):

- **Initial state:** `write_idx_1b = 1` (0-based `0`), `middle = 1` (`triple_state = 1`, `dirty = 0`, `seq = 0`), `read_idx_1b = 3` (0-based `2`, `host_read_slot = 3`).
- **`shm_publish!` (Worker):**
  1. Write slot data and `ShmSlotMeta` into `slot[write_idx_1b - 1]` (0-based slot `0..2`).
  2. `next_seq = (prod_seq + 1) & 0x1fffffffffffffff`; `prod_seq = next_seq`.
  3. `new_val = (1ULL << 63) | (next_seq << 2) | (write_idx_1b - 1)`.
  4. `old_val = atomic_swap_seq_cst(&triple_state, new_val)`.
  5. `write_idx_1b = (old_val & 3) + 1` (1-based `1..3`).
- **`shm_acquire!` (Host):**
  1. `cur = atomic_load_acquire(&triple_state)`. If `(cur & (1ULL << 63)) == 0`, return `false`.
  2. `cur_seq = (cur >> 2) & 0x1fffffffffffffff`.
  3. `new_val = (cur_seq << 2) | (read_idx_1b - 1)`.
  4. `old_val = atomic_swap_seq_cst(&triple_state, new_val)`.
  5. `read_idx_1b = (old_val & 3) + 1` (1-based `1..3`); `cons_seq = (old_val >> 2) & 0x1fffffffffffffff`.
  6. If `cons_seq != cur_seq` (worker published again between step 1 and step 4), CAS `triple_state` from `new_val` to `(cons_seq << 2) | (new_val & 3)` (`seq_cst` success, `monotonic`/`relaxed` failure) so `triple_state` carries the sequence of the slot the host actually acquired.
  7. `atomic_store_release(&host_read_slot, read_idx_1b)` (1-based `1..3`).

### 7.3 F4a Worker-Restart Slot Recovery (`shm_attach`)
On worker attach (assuming the prior worker has exited):
1. Spin up to `1024` iterations (sleeping `50 us` per iteration after iteration `64`):
   - `r1 = atomic_load_acquire(&host_read_slot)` (1-based `1..3`, or `0` for legacy host)
   - `ts = atomic_load_acquire(&triple_state)`
   - Fail closed immediately if `r1 > 3` or `(ts & 3) > 2`.
   - Extract `seq = (ts >> 2) & 0x1fffffffffffffff` and `m = ts & 3` (0-based `0..2`).
   - If `r1 == 0` (legacy pre-F4a host): recover `(write_idx_1b = 1, prod_seq = seq)` (0-based slot `0`).
   - Otherwise `r0 = r1 - 1` (0-based `0..2`). If `r0 == m` (torn observation across an in-flight `shm_acquire!`), retry.
   - Otherwise `w0 = 3 - r0 - m` (0-based `0..2`), `write_idx_1b = w0 + 1` (1-based `1..3`), `prod_seq = seq`.
2. If all `1024` iterations fail, fail closed (close mapping and return error).
3. Heal any odd RPC `resp_seq` (`_shm_heal_rpc_resp_seq!`): for each RPC slot, `seq_cst` load `resp_seq`; if `(rseq & 1) != 0`, `release`-store `resp_req_id = 0` and `seq_cst`-store `resp_seq = rseq + 1`.

---

## 8. Rings, Heartbeats, Table, and RPC

- **CmdRing (Host -> Worker SPSC):**
  - `cmd_head` (host) and `cmd_tail` (worker) are monotonic `uint64_t` indices.
  - Full when `(head - tail) >= cmd_ring_cap`; empty when `tail >= head`.
  - Slot index is `idx & (cmd_ring_cap - 1)`.
  - Producer stores `ShmCommand` then `release`-stores `cmd_head = head + 1`. Consumer `acquire`-loads `cmd_head`, reads `ShmCommand`, then `release`-stores `cmd_tail = tail + 1`.
  - On worker restart, `cmd_head`/`cmd_tail` remain in the header so unconsumed commands are delivered once.
- **LogRing (Worker -> Host SPSC):**
  - `log_head` (worker) and `log_tail` (host) are **unmasked** monotonic `uint64_t` byte counters; the ring byte address is `counter & (log_cap_bytes - 1)`.
  - Entries are UTF-8 bytes terminated by `'\n'`. The writer rejects empty messages or messages with `ncodeunits >= log_cap_bytes - 1`, treats the ring as full when `log_cap_bytes - (head - tail) < ncodeunits + 1`, writes bytes at `(head + i) & (log_cap_bytes - 1)` followed by `'\n'`, and `release`-stores `log_head = head + ncodeunits + 1`.
  - The reference host drain (`shm_drain_logs!`) `release`-stores `log_tail = log_head` and keeps at most `512` bytes of a line in `log_line_buf` (`src/shm_bridge.jl:173`); `512` is that host buffer size, not a wire maximum.
- **Heartbeats:**
  - `host_hb_ns` and `worker_hb_ns` are monotonic nanoseconds (`time_ns()`).
  - On Linux, `clock_gettime(CLOCK_MONOTONIC)` matches Julia's `time_ns()`. On Windows, `QueryPerformanceCounter` vs `uv_hrtime()` parity is **unverified** in CI.
  - Staleness (`shm_is_alive(hb_ns, now_ns, timeout_ns)`): returns `false` if `hb_ns == 0`; returns `true` if `now_ns <= hb_ns` (handles minor clock skew / same-tick); otherwise returns `(now_ns - hb_ns) <= timeout_ns`.
- **Table Channel (Concurrency Note):**
  - Each cell `(row, col)` (0-based `idx = row * table_cols + col`) has stride `cell_stride = (4 + table_cell_bytes + 3) & ~3`, containing `int32_t len` at offset `0` followed by `len` UTF-8 bytes (`0 <= len <= table_cell_bytes`).
  - **No seqlock or triple-buffer** protects the Table slab. Callers MUST synchronize table writes/reads externally (e.g., via `ShmSlotMeta.flags` or RPC completion).
- **RPC Seqlock Protocol:**
  - Host writes `host_seq` odd (`seq_cst`) -> `cmd_kind`, `arg0`, `arg1`, `req_id` (`release`) -> `host_seq` even (`seq_cst`).
  - Worker writes `resp_seq` odd (`seq_cst`) -> `resp_req_id`, `status`, `progress`, `result0`, `result1` (`release`) -> `resp_seq` even (`seq_cst`).
  - Readers retry up to `64` times if `seq` is odd or `s1 != s2`.

---

## 9. Note on `grpc_shm_viewer` Rust Example Client

The hand-rolled Rust client in `examples/grpc_shm_viewer/rust/crates/shm-client/src/shm.rs` (in the `grpcdoc` worktree) implements the v1 header constants, `ShmSpec`, `ShmSlotMeta`, `compute_shm_layout` (including `checked_table_cell_stride`), `publish`, and `heartbeat`. Notable differences vs. this v1 specification:
1. **Missing F4a slot recovery:** `SHM_OFF_HOST_READ_SLOT` (`104`) is not defined, and `ShmWorker::attach` hardcodes `write_idx: 0` and `prod_seq: 0` instead of recovering from `host_read_slot` and `triple_state`. Restarting that client against a live host can collide with the host's live or middle slot and reset `prod_seq`.
2. **Subset of channels:** `CmdRing`, `LogRing`, `Table` read/write, and `RPC` slot constants/helpers are omitted (the example only publishes frames and heartbeats).
