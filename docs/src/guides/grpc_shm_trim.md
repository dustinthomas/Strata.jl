```@meta
CurrentModule = Strata
```

# gRPC Streaming with ShmBridge & `juliac --trim=safe`

This guide shows how to pair an external **gRPC server-streaming** data source with a standalone `juliac --trim=safe` Strata viewer over [`ShmBridge`](@ref) shared memory at **`0 B/frame`** steady-state allocations.

> **Optional Rust example:** The gRPC sidecar and client live in [`examples/grpc_shm_viewer/rust/`](https://github.com/dustinthomas/Strata.jl/tree/master/examples/grpc_shm_viewer/rust) as an **optional** standalone Cargo workspace. Strata.jl itself, `Pkg.test()`, CI, and `juliac --trim=safe` have **zero** Rust dependencies.

---

## Architecture

```
+----------------+   gRPC stream    +-------------------+   ShmBridge (mmap)   +----------------------+
|  grpc-sidecar  | ---------------> |  grpc-shm-client  | ===================> | strata_grpc_viewer   |
| (FrameStream)  |  127.0.0.1:50061 |   (SHM_WORKER)    |  /strata_grpc_example| (SHM_HOST, --trim)   |
+----------------+                  +-------------------+                      +----------------------+
```

1. **Sidecar (`grpc-sidecar`)**: Streams synthetic waveform points (`xs`, `ys`) and a `128x128` `ARGB8888` texture over a `tonic` server-streaming RPC (`FrameStream/SubscribeFrames`).
2. **Client (`grpc-shm-client`)**: Subscribes to the gRPC stream, attaches to an **existing** Strata shared-memory region as `SHM_WORKER`, writes each frame into the current write slot, and publishes atomically.
3. **Viewer (`examples/grpc_shm_viewer/viewer.jl`)**: Compiles with `juliac --experimental --trim=safe` to `build/strata_grpc_viewer`, creates the shared-memory region as `SHM_HOST` via [`shm_create`](@ref), polls frames in `examples/grpc_shm_viewer/frame_reader.jl` with `0 B/frame`, and renders the live plot and texture.

---

## ShmBridge Protocol Contract

Any external worker attaching to a Strata `ShmBridge` region must mirror `src/shm_protocol.jl` and `src/shm_bridge.jl` exactly (native little-endian on x86_64/arm64):

### 1. Fixed 320-Byte Header (`SHM_HEADER_BYTES = 320`)

| Byte Offset | Type | Field | Notes |
| ---: | :--- | :--- | :--- |
| `0` | `UInt64` (atomic) | `SHM_OFF_MAGIC` | `0x5347465853484d31` (`"SGFXSHM1"`) |
| `8` | `UInt64` | `SHM_OFF_VERSION` | `1` (`SHM_VERSION`) |
| `16` | `UInt64` | `SHM_OFF_TOTAL_BYTES` | Total mapped region size in bytes |
| `64` | `UInt64` (atomic) | `SHM_OFF_TRIPLE_STATE` | Wait-free triple-buffer state word |
| `72` | `UInt64` (atomic) | `SHM_OFF_HOST_HB_NS` | Host monotonic clock (ns) |
| `80` | `UInt64` (atomic) | `SHM_OFF_WORKER_HB_NS` | Worker monotonic clock (ns) |
| `88` | `UInt64` (atomic) | `SHM_OFF_WORKER_PID` | Worker OS process ID |
| `96` | `UInt64` (atomic) | `SHM_OFF_WORKER_STATUS` | `0=BOOTING`, `1=READY`, `2=BUSY_GC`, `3=STOPPED` |
| `128` | `UInt64` (atomic) | `SHM_OFF_CMD_HEAD` | Host-to-worker command ring head |
| `136` | `UInt64` (atomic) | `SHM_OFF_CMD_TAIL` | Host-to-worker command ring tail |
| `192` | `UInt64` (atomic) | `SHM_OFF_LOG_HEAD` | Worker-to-host log ring head |
| `200` | `UInt64` (atomic) | `SHM_OFF_LOG_TAIL` | Worker-to-host log ring tail |
| `256` | `ShmSpec` (48 B) | `SHM_OFF_SPEC` | 12 `Int32` geometry fields |

### 2. Geometry & 64-Byte Alignment (`compute_shm_layout`)

`ShmSpec` packs 12 `Int32` values (`n_scalars`, `n_series`, `series_len`, `tex_w`, `tex_h`, `log_cap_bytes`, `cmd_ring_cap`, `_pad`, `table_rows`, `table_cols`, `table_cell_bytes`, `rpc_slots`). Every section is rounded up to a 64-byte cache-line boundary:

```
[320B Header] -> [cmd_ring] -> [log_ring] -> [Slot 1] -> [Slot 2] -> [Slot 3] -> [optional table/rpc]
```

Each slot contains:
- `meta_rel = 0`: `ShmSlotMeta` (32 B: `sim_time::Float64`, `step_count::Int64`, `series_valid_len::Int32`, `tex_valid::Int32`, `flags::UInt64`)
- `scalars_rel`: `n_scalars * 8` bytes (`Float64`)
- `xs_rel`: `series_len * 8` bytes (`Float64`)
- `ys_rel`: `n_series * align64(series_len * 8)` bytes (`Float64`)
- `tex_rel`: `tex_w * tex_h * 4` bytes (`UInt32` packed `ARGB8888`)

### 3. Wait-Free Triple-Buffer Protocol (`SHM_OFF_TRIPLE_STATE`)

`TRIPLE_STATE` packs three fields into one `UInt64`:
- Bit `63`: dirty flag (`0x8000_0000_0000_0000`)
- Bits `62..2`: 61-bit monotonic sequence (`_SHM_SEQ_MASK = 0x1fff_ffff_ffff_ffff`)
- Bits `1..0`: 0-based slot index (`0`, `1`, or `2`)

Host initializes `TRIPLE_STATE = 1` (middle = slot 2, worker write = slot 1 / index `0`, host read = slot 3 / index `2`).
- **Worker publish**: Write slot payload + `ShmSlotMeta`, then atomically swap `TRIPLE_STATE` with `DIRTY | (next_seq << 2) | write_idx0` and take `(old_val & 3)` as the next `write_idx0`.
- **Host acquire**: Atomically load `TRIPLE_STATE`; if dirty bit is set, atomically swap `(cons_seq << 2) | read_idx0` and take `(old_val & 3)` as the new `read_idx0`.

### Platform Support

Strata's Julia [`ShmBridge`](@ref) supports both **POSIX** (`shm_open`/`mmap`/`shm_unlink` on Linux/macOS with `/name`) and **Windows** (`CreateFileMappingA`/`MapViewOfFile` with `Local\name` and owner-only SDDL). The optional Rust `shm-client` in `examples/grpc_shm_viewer/rust/` uses POSIX `shm_open`/`mmap` (Linux/macOS).

---

## Building

### 1. Build the Trimmed Strata Viewer

```bash
julia --startup-file=no --project=. scripts/build_grpc_shm_trimmed.jl
```

This uses `scripts/trim_build_helper.jl` to create a temporary project with `lib_source = "system"` in `LocalPreferences.toml` and compiles `examples/grpc_shm_viewer/viewer.jl` with `juliac --experimental --trim=safe` into `build/strata_grpc_viewer`.

### 2. Build the Optional Rust Sidecar & Client

Requires Rust (`cargo`) and `protoc` (e.g. `/usr/bin/protoc`):

```bash
cargo build --release --manifest-path examples/grpc_shm_viewer/rust/Cargo.toml
```

---

## Running (Start Order Matters)

Run each command in its own terminal from the repository root, in this exact order:

1. **Sidecar server** (gRPC producer):
   ```bash
   ./examples/grpc_shm_viewer/rust/target/release/grpc-sidecar --listen 127.0.0.1:50061
   ```
2. **Strata viewer** (`SHM_HOST` — unlinks any stale region and creates `/strata_grpc_example`):
   ```bash
   ./build/strata_grpc_viewer --shm=/strata_grpc_example
   ```
3. **gRPC-to-SHM client** (`SHM_WORKER` — opens the existing region):
   ```bash
   ./examples/grpc_shm_viewer/rust/target/release/grpc-shm-client \
     --endpoint http://127.0.0.1:50061 --shm /strata_grpc_example
   ```

> **Restart rule:** Until a reattach fix lands in Strata, if **either** the viewer or the sidecar/client restarts, **restart the viewer first and then `grpc-shm-client`** (in `sidecar -> viewer -> client` order). Because `shm_create` unlinks and recreates the region (reinitializing `TRIPLE_STATE = 1`), restarting only `grpc-shm-client` against a running viewer resets the client's `write_idx` out of sync with the triple buffer, and a client started before the viewer stays mapped to the deleted region.

### Headless Bounded Smoke Mode

For CI or loopback verification without a display, pass `--headless --backend=cpu` with `--seconds=S` (the bounded multi-process smoke flag; `--frames=N` sets the UI render-frame count directly):

```bash
./build/strata_grpc_viewer --headless --backend=cpu --seconds=2.5 --shm=/strata_grpc_example
```

The viewer prints `frames_received=...`, `frames_dropped=...`, `mean_fps=...` (stream RX FPS), `render_fps=...`, and `max_frame_alloc_bytes=0`, then exits `0`.
