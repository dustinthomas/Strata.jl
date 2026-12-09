```@meta
CurrentModule = Strata
```

# gRPC Streaming with ShmBridge & `juliac --trim=safe`

This tutorial walks through pairing an external **gRPC server-streaming** data source with a standalone `juliac --trim=safe` Strata viewer over [`ShmBridge`](@ref) shared memory at **`0 B/frame`** steady-state allocations.

> **Optional Rust example:** The gRPC sidecar and client live in [`examples/grpc_shm_viewer/rust/`](https://github.com/dustinthomas/Strata.jl/tree/master/examples/grpc_shm_viewer/rust) as an **optional** standalone Cargo workspace. Strata.jl itself, `Pkg.test()`, CI, and `juliac --trim=safe` have **zero** Rust dependencies.

---

## 1. Architecture Overview

```text
+--------------------+     gRPC Stream      +---------------------+     ShmBridge (mmap)     +-------------------------+
|    grpc-sidecar    | -------------------> |   grpc-shm-client   | =======================> |   strata_grpc_viewer    |
|  127.0.0.1:50061   |  SubscribeFrames     |    (SHM_WORKER)     |   /strata_grpc_example   |  (SHM_HOST, --trim)     |
|  FrameStream RPC   |  FrameChunk protobuf |  shm_open + mmap    |   triple-buffered slots  |  shm_create + 0 B/frame |
+--------------------+                      +---------------------+                          +-------------------------+
```

- **Viewer (`examples/grpc_shm_viewer/viewer.jl`) — [`SHM_HOST`](@ref)**: Compiled ahead of time with `juliac --experimental --trim=safe`. Calls [`shm_create`](@ref) on startup to unlink any stale region, allocate and initialize the shared-memory file, and poll frames via `poll_grpc_frame!` at `0 B/frame`.
- **Client (`examples/grpc_shm_viewer/rust/crates/shm-client/`) — [`SHM_WORKER`](@ref)**: Subscribes to the gRPC stream, opens the existing region (equivalent to [`shm_attach`](@ref)), validates the header and [`ShmSpec`](@ref), writes each frame into the current write slot, and publishes atomically.
- **Sidecar (`examples/grpc_shm_viewer/rust/crates/sidecar/`)**: A `tonic` gRPC server streaming synthetic `FrameChunk` messages (`xs`, `ys`, and a `128x128` `ARGB8888` texture).

---

## 2. Shared-Memory Layout & `ShmSpec`

The viewer configures [`ShmSpec`](@ref) in `examples/grpc_shm_viewer/viewer.jl`:
- `n_scalars = 4` (`frame_seq`, `sim_time`, `point_count`, `y0`)
- `n_series = 1`, `series_len = 256` (`Float64` X and Y arrays)
- `tex_w = 128`, `tex_h = 128` (`UInt32` packed `ARGB8888` pixels)
- `log_cap_bytes = 256`, `cmd_ring_cap = 8` (minimum power-of-two ring sizes; `table_rows = 0`, `table_cols = 0`, `rpc_slots = 0`)

Any external worker attaching to a Strata [`ShmBridge`](@ref) region must mirror `src/shm_protocol.jl` and `src/shm_bridge.jl` exactly (native little-endian):

### Fixed 320-Byte Header (`SHM_HEADER_BYTES = 320`)

| Byte Offset | Type | Constant (`src/shm_protocol.jl`) | Purpose |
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

### 64-Byte-Aligned Slot Layout (`compute_shm_layout`)

Every section is rounded up to a 64-byte cache-line boundary:

```text
[320B Header] -> [cmd_ring] -> [log_ring] -> [Slot 1] -> [Slot 2] -> [Slot 3] -> [optional table/rpc]
```

Each of the 3 slots contains:
- `meta_rel = 0`: [`ShmSlotMeta`](@ref) (32 B: `sim_time::Float64`, `step_count::Int64`, `series_valid_len::Int32`, `tex_valid::Int32`, `flags::UInt64`)
- `scalars_rel`: `n_scalars * 8` bytes (`Float64`)
- `xs_rel`: `series_len * 8` bytes (`Float64`)
- `ys_rel`: `n_series * align64(series_len * 8)` bytes (`Float64`)
- `tex_rel`: `tex_w * tex_h * 4` bytes (`UInt32` packed `ARGB8888`)

### Wait-Free Triple-Buffer State (`SHM_OFF_TRIPLE_STATE`)

`TRIPLE_STATE` packs three fields into one `UInt64`:
- **Bit `63`**: dirty flag (`_SHM_DIRTY_BIT = 0x8000_0000_0000_0000`)
- **Bits `62..2`**: 61-bit monotonic sequence (`_SHM_SEQ_MASK = 0x1fff_ffff_ffff_ffff`)
- **Bits `1..0`**: 0-based slot index (`0`, `1`, or `2`)

The host initializes `TRIPLE_STATE = 1` (middle = slot 2, worker write = slot 1 / index `0`, host read = slot 3 / index `2`).
- **Worker publish**: Write slot payload + [`ShmSlotMeta`](@ref), then atomically swap `TRIPLE_STATE` with `DIRTY | (next_seq << 2) | write_idx0` and take `(old_val & 3)` as the next `write_idx0`.
- **Host acquire**: Atomically load `TRIPLE_STATE`; if dirty bit is set, atomically swap `(cons_seq << 2) | read_idx0` and take `(old_val & 3)` as the new `read_idx0`.

---

## 3. Annotated Code Walkthrough

### Protobuf Contract (`examples/grpc_shm_viewer/rust/proto/frame_stream.proto:1-24`)

The client passes its `ShmSpec` dimensions (`point_count`, `tex_w`, `tex_h`) in `SubscribeRequest` so the sidecar streams matching frames:

```@raw html
<!-- excerpt: examples/grpc_shm_viewer/rust/proto/frame_stream.proto:1-24 -->
```
```proto
syntax = "proto3";

package strata.grpcdoc.v1;

service FrameStream {
  rpc SubscribeFrames(SubscribeRequest) returns (stream FrameChunk);
}

message SubscribeRequest {
  uint32 target_fps = 1;
  uint32 point_count = 2;
  uint32 tex_w = 3;
  uint32 tex_h = 4;
}

message FrameChunk {
  uint64 frame_seq = 1;
  double sim_time = 2;
  repeated double xs = 3;
  repeated double ys = 4;
  uint32 tex_w = 5;
  uint32 tex_h = 6;
  bytes tex_argb = 7;
}
```

### Sidecar Streaming Handler (`examples/grpc_shm_viewer/rust/crates/sidecar/src/main.rs:24-58`)

`subscribe_frames` spawns a `tokio` task pacing synthetic frames on an interval timer with `MissedTickBehavior::Skip` and forwarding them over a bounded `mpsc` channel:

```@raw html
<!-- excerpt: examples/grpc_shm_viewer/rust/crates/sidecar/src/main.rs:24-58 -->
```
```rust
    async fn subscribe_frames(
        &self,
        request: Request<SubscribeRequest>,
    ) -> Result<Response<Self::SubscribeFramesStream>, Status> {
        let req = request.into_inner();
        let fps = req.target_fps.clamp(1, 240);
        let point_count = req.point_count.clamp(16, 256) as usize;
        let tex_w: u32 = if req.tex_w == 0 { 128 } else { req.tex_w.clamp(16, 512) };
        let tex_h: u32 = if req.tex_h == 0 { 128 } else { req.tex_h.clamp(16, 512) };

        let (tx, rx) = mpsc::channel::<Result<FrameChunk, Status>>(4);
        tokio::spawn(async move {
            let period = Duration::from_secs_f64(1.0 / f64::from(fps));
            let t0 = Instant::now();
            let mut seq: u64 = 1;
            let mut interval = tokio::time::interval(period);
            interval.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);

            loop {
                interval.tick().await;
                let sim_time = t0.elapsed().as_secs_f64();
                let chunk = build_synthetic_frame(seq, sim_time, point_count, tex_w, tex_h);
                if tx.send(Ok(chunk)).await.is_err() {
                    break;
                }
                seq = seq.wrapping_add(1);
            }
        });

        let stream = tonic::codegen::tokio_stream::StreamExt::map(
            UnboundedLikeReceiver(rx),
            |item| item,
        );
        Ok(Response::new(Box::pin(stream)))
    }
```

### Client Attach, Write & Publish (`examples/grpc_shm_viewer/rust/crates/shm-client/src/main.rs:45-73` & `shm.rs:351-384`)

The client attaches to the existing region, connects to gRPC, writes each `FrameChunk` into its active write slot, atomically swaps `SHM_OFF_TRIPLE_STATE`, and stamps `SHM_STATUS_READY` (and `SHM_STATUS_STOPPED` on clean exit):

```@raw html
<!-- excerpt: examples/grpc_shm_viewer/rust/crates/shm-client/src/main.rs:45-73 -->
```
```rust
    worker.heartbeat(SHM_STATUS_READY);

    let mut client = FrameStreamClient::connect(endpoint.clone()).await?;
    let req = SubscribeRequest {
        target_fps,
        point_count: worker.spec.series_len as u32,
        tex_w: worker.spec.tex_w as u32,
        tex_h: worker.spec.tex_h as u32,
    };
    let mut stream = client.subscribe_frames(req).await?.into_inner();
    eprintln!("grpc-shm-client connected to {endpoint}, publishing to {shm_name}");

    while let Some(chunk) = stream.message().await? {
        worker.write_frame(
            chunk.frame_seq,
            chunk.sim_time,
            &chunk.xs,
            &chunk.ys,
            chunk.tex_w,
            chunk.tex_h,
            &chunk.tex_argb,
        );
        worker.publish();
        worker.heartbeat(SHM_STATUS_READY);
    }

    worker.heartbeat(SHM_STATUS_STOPPED);
    Ok(())
}
```

Inside `ShmWorker` (`examples/grpc_shm_viewer/rust/crates/shm-client/src/shm.rs:351-384`), `write_frame` checks texture dimensions before copying bytes and stamps `ShmSlotMeta`, while `publish` and `heartbeat` update atomics:

```@raw html
<!-- excerpt: examples/grpc_shm_viewer/rust/crates/shm-client/src/shm.rs:351-384 -->
```
```rust
        let meta = ShmSlotMeta {
            sim_time,
            step_count: frame_seq as i64,
            series_valid_len: valid as i32,
            tex_valid,
            flags: 0,
        };
        unsafe {
            std::ptr::write(base_slot.add(self.layout.meta_rel) as *mut ShmSlotMeta, meta);
        }
    }

    pub fn publish(&mut self) -> u64 {
        let next_seq = (self.prod_seq + 1) & SHM_SEQ_MASK;
        self.prod_seq = next_seq;
        let new_val = SHM_DIRTY_BIT | (next_seq << 2) | (self.write_idx as u64);
        let state_atomic = unsafe { &*(self.base.as_ptr().add(SHM_OFF_TRIPLE_STATE) as *const AtomicU64) };
        let old_val = state_atomic.swap(new_val, Ordering::SeqCst);
        self.write_idx = (old_val & SHM_IDX_MASK) as usize;
        next_seq
    }

    pub fn heartbeat(&self, status: u64) {
        let pid = unsafe { libc::getpid() } as u64;
        let now = mono_ns();
        unsafe {
            (&*(self.base.as_ptr().add(SHM_OFF_WORKER_PID) as *const AtomicU64))
                .store(pid, Ordering::Release);
            (&*(self.base.as_ptr().add(SHM_OFF_WORKER_STATUS) as *const AtomicU64))
                .store(status, Ordering::Release);
            (&*(self.base.as_ptr().add(SHM_OFF_WORKER_HB_NS) as *const AtomicU64))
                .store(now, Ordering::Release);
        }
    }
```

### Zero-Allocation Frame Reader (`examples/grpc_shm_viewer/frame_reader.jl:12-44`)

`poll_grpc_frame!` stamps [`shm_host_heartbeat!`](@ref), acquires any dirty slot via [`shm_acquire!`](@ref), reads [`shm_reader_meta`](@ref), and tracks sequence gaps in `GrpcFrameStats` with `0 B` allocation:

```@raw html
<!-- excerpt: examples/grpc_shm_viewer/frame_reader.jl:12-44 -->
```
```julia
mutable struct GrpcFrameStats
    frames_received::Int64
    frames_dropped::Int64
    last_seq::Int64
    last_sim_time::Float64
    last_valid_len::Int32
    last_tex_valid::Int32
end

GrpcFrameStats() = GrpcFrameStats(Int64(0), Int64(0), Int64(-1), 0.0, Int32(0), Int32(0))

"""
    poll_grpc_frame!(host::ShmBridge, stats::GrpcFrameStats) -> Bool

Stamp host heartbeat, atomically acquire any newly published [`ShmBridge`](@ref) slot, and update
`stats` including sequence-gap drop counts (`0 B` allocation). Returns `true` if a new frame was acquired.
"""
@inline function poll_grpc_frame!(host::ShmBridge, stats::GrpcFrameStats)::Bool
    host.is_open || return false
    shm_host_heartbeat!(host)
    shm_acquire!(host) || return false
    meta = shm_reader_meta(host)
    stats.frames_received += Int64(1)
    seq = meta.step_count
    if stats.last_seq >= Int64(0) && seq > stats.last_seq + Int64(1)
        stats.frames_dropped += (seq - stats.last_seq - Int64(1))
    end
    stats.last_seq = seq
    stats.last_sim_time = meta.sim_time
    stats.last_valid_len = meta.series_valid_len
    stats.last_tex_valid = meta.tex_valid
    return true
end
```

### Viewer Step & Render (`examples/grpc_shm_viewer/viewer.jl:86-156`)

The step function polls `ShmBridge` and worker health; the frame builder guards `ui_image!` and `ui_plot!` on `frames_received > 0` and updates a preallocated 1-element `Vector{PlotSeriesView}` with `last_valid_len`:

```@raw html
<!-- excerpt: examples/grpc_shm_viewer/viewer.jl:86-156 -->
```
```julia
function step_grpc_viewer!(app::GrpcViewerAppState, input::InputState,
                           dt::Float32, w::Float32, h::Float32)::Nothing
    app.host.is_open || return nothing
    if app.headless_pace_us > UInt32(0)
        Strata._shm_sleep_us(app.headless_pace_us)
    end
    poll_grpc_frame!(app.host, app.stats)
    app.worker_status = shm_worker_status(app.host)
    app.worker_alive = shm_worker_alive(app.host; timeout_ms = 2500.0)
    return nothing
end

function build_grpc_viewer_frame!(list::DrawList, app::GrpcViewerAppState, ui::UIContext,
                                  w::Float32, h::Float32, metrics::AppMetrics)::Nothing
    app.render_frames += Int64(1)
    reset!(list)
    th = ui.theme

    sc = shm_reader_scalars(app.host)
    point_count = length(sc) >= 3 ? Float32(@inbounds sc[3]) : Float32(app.stats.last_valid_len)

    begin_frame!(ui, Rect(0.0f0, 0.0f0, w, h), 0.016f0)
    begin_vstack!(ui; gap = 8.0f0, padding = Edges(10.0f0), weight = 1.0f0)

    # Top bar
    begin_menu_bar!(ui)
    ui_label!(ui, "Strata gRPC + ShmBridge Viewer"; size_px = 14.0f0, color = th.text, bold = true)
    ui_spacer!(ui; weight = 1.0f0)
    ui_app_metrics!(ui, metrics; size_px = 13.0f0)
    end_menu_bar!(ui)

    # Split body: left telemetry + right visualizers
    begin_split!(ui, widget_id("gv_split"); vertical = false, default_ratio = 0.26f0, min_px = 230.0f0, weight = 1.0f0)

    begin_panel!(ui, "gRPC -> ShmBridge Telemetry"; weight = 1.0f0, padding = Edges(10.0f0), gap = 8.0f0)
    w_lbl, w_st = _gv_status_badge(app.worker_status, app.worker_alive)
    ui_led!(ui, w_lbl, w_st)
    ui_metric!(ui, "Client PID:", Float32(shm_worker_pid(app.host)); is_int = true, size_px = 13.0f0, value_color = th.accent_hover)
    ui_metric!(ui, "Frames Rx:", Float32(app.stats.frames_received); is_int = true, size_px = 13.0f0, value_color = th.success)
    ui_metric!(ui, "Dropped:", Float32(app.stats.frames_dropped); is_int = true, size_px = 13.0f0, value_color = th.warning)
    ui_metric!(ui, "Last Seq:", Float32(max(app.stats.last_seq, Int64(0))); is_int = true, size_px = 13.0f0, value_color = th.text)
    ui_metric!(ui, "Sim Time (s):", Float32(app.stats.last_sim_time); size_px = 13.0f0, value_color = th.text)
    ui_metric!(ui, "Points:", point_count; is_int = true, size_px = 13.0f0, value_color = th.accent_hover)
    ui_spacer!(ui; weight = 1.0f0)
    end_container!(ui)

    split_second!(ui)
    begin_hstack!(ui; gap = 8.0f0, weight = 1.0f0)
    begin_panel!(ui, "Synthetic Field (128x128 ARGB8888)"; weight = 0.45f0, padding = Edges(8.0f0))
    if app.stats.frames_received > Int64(0) && app.stats.last_tex_valid > Int32(0)
        ui_image!(ui, widget_id("gv_tex"), shm_reader_texture(app.host); weight = 1.0f0)
    else
        ui_label!(ui, "Waiting for texture frame..."; size_px = 13.0f0, color = th.text_muted)
        ui_spacer!(ui; weight = 1.0f0)
    end
    end_container!(ui)

    begin_panel!(ui, "Streamed Waveform (Float64)"; weight = 0.55f0, padding = Edges(8.0f0))
    if app.stats.frames_received > Int64(0) && app.stats.last_valid_len > Int32(0)
        pv = @inbounds shm_reader_plot_views(app.host)[1]
        @inbounds app.plot_views[1] = PlotSeriesView(
            pv.xs, pv.ys, pv.color, pv.fillto, pv.stroke_w, pv.point_r,
            pv.label, pv.colors, pv.y_axis, pv.start_idx, app.stats.last_valid_len, pv.y_err,
        )
        ui_plot!(ui, widget_id("gv_plot"), app.plot_state, app.plot_views, app.plot_cfg; weight = 1.0f0)
    else
        ui_label!(ui, "Waiting for waveform frame..."; size_px = 13.0f0, color = th.text_muted)
        ui_spacer!(ui; weight = 1.0f0)
    end
    end_container!(ui)
    end_container!(ui)
```

---

## 4. Why It Is Trim-Safe & `0 B/frame`

- **Concrete types everywhere**: `GrpcFrameStats` and `GrpcViewerAppState` have strictly concrete field types (`Int64`, `Float64`, `Int32`, `UInt64`, `UInt32`, `ShmBridge`, `Vector{PlotSeriesView}`), so Julia's `juliac --experimental --trim=safe` compiler eliminates all dynamic dispatch (`apply_generic = false`).
- **Preallocated `PlotSeriesView` wrapper**: Rather than allocating a new `Vector{PlotSeriesView}` or interpolating strings on every frame, `build_grpc_viewer_frame!` mutates element `1` of `app.plot_views` with an `isbits`-friendly `PlotSeriesView` struct and uses `ui_metric!` / `ui_led!`.
- **No `Task` or `sleep()` in the render loop**: Headless bounded pacing uses `Strata._shm_sleep_us`, avoiding Julia scheduler `Task` allocations that `--trim=safe` forbids.
- **How `test/test_grpc_shm_example.jl` proves `0 B/frame`**: It creates an in-memory pair via [`shm_create_inmemory`](@ref), warms up `poll_grpc_frame!`, and measures `@allocated poll_grpc_frame!(host, stats)` inside a function barrier (`_test_grpc_poll_alloc`) on **both** the active-frame branch (when a new frame is acquired) and the idle-poll branch (when no new frame is available), asserting `0` bytes in both cases.

---

## 5. Building

### 1. Build the Trimmed Strata Viewer

```bash
julia --startup-file=no --project=. scripts/build_grpc_shm_trimmed.jl
```

`scripts/trim_build_helper.jl` creates an isolated temporary project with `LocalPreferences.toml` (`[Strata] lib_source = "system"`), develops the local repo, and compiles `examples/grpc_shm_viewer/viewer.jl` with `juliac --experimental --trim=safe` into `build/strata_grpc_viewer` (~5.2 MiB).

### 2. Build the Optional Rust Sidecar & Client

Requires a Rust toolchain (`cargo`) and `protoc` (e.g. `/usr/bin/protoc`):

```bash
cargo build --release --manifest-path examples/grpc_shm_viewer/rust/Cargo.toml
```

> **Note (`cargo` not on `PATH`):** On some machines the `rustup` shim is missing or broken while a toolchain is already installed. Prepend the toolchain's `bin` directory directly:
> ```bash
> export PATH="$HOME/.rustup/toolchains/<toolchain>/bin:$PATH"
> ```

---

## 6. Running (Start Order Matters)

Run each command in its own terminal from the repository root, in this exact order:

1. **Sidecar server** (gRPC producer):
   ```bash
   ./examples/grpc_shm_viewer/rust/target/release/grpc-sidecar --listen 127.0.0.1:50061
   ```
   Expected terminal output:
   ```text
   grpc-sidecar listening on 127.0.0.1:50061
   ```
2. **Strata viewer** ([`SHM_HOST`](@ref) — unlinks any stale region and creates `/strata_grpc_example`):
   ```bash
   ./build/strata_grpc_viewer --shm=/strata_grpc_example
   ```
   The window displays a left telemetry sidebar (status LED, Client PID, Frames Rx, Dropped, Last Seq, Sim Time, Points) alongside the live `128x128` `ARGB8888` field texture and `Float64` waveform plot.
3. **gRPC-to-SHM client** ([`SHM_WORKER`](@ref) — opens the existing region):
   ```bash
   ./examples/grpc_shm_viewer/rust/target/release/grpc-shm-client \
     --endpoint http://127.0.0.1:50061 --shm /strata_grpc_example
   ```
   Expected terminal output:
   ```text
   grpc-shm-client connected to http://127.0.0.1:50061, publishing to /strata_grpc_example
   ```

> **Restart rule:** Until a reattach fix lands in Strata, if **either** the viewer or the sidecar/client restarts, **restart the viewer first and then `grpc-shm-client`** (in `sidecar -> viewer -> client` order). Because [`shm_create`](@ref) unlinks and recreates the region (reinitializing `TRIPLE_STATE = 1`), restarting only `grpc-shm-client` against a running viewer resets the client's `write_idx` out of sync with the triple buffer, and a client started before the viewer stays mapped to the deleted region.

### Headless Bounded Smoke Mode

For CI or loopback verification without a display, pass `--headless --backend=cpu` with `--seconds=S` (the bounded multi-process smoke flag; `--frames=N` sets the UI render-frame count directly):

```bash
./build/strata_grpc_viewer --headless --backend=cpu --seconds=2.5 --shm=/strata_grpc_example
```

Sample output captured from a 2.5 s loopback run:

```text
commands_per_frame=652
max_frame_alloc_bytes=0
rss_mib=55.742
frames_received=177
frames_dropped=0
mean_fps=57.63
render_fps=82.05
```

---

## 7. Build Your Own: Julia-Only `ShmBridge` Worker

You do not need Rust or gRPC to feed the trimmed viewer. A stock-Julia worker can attach to the viewer's region using [`shm_attach`](@ref), populate the zero-copy slot buffers ([`shm_writer_scalars`](@ref), [`shm_writer_xs`](@ref), [`shm_writer_ys`](@ref), [`shm_writer_texture`](@ref)), stamp [`shm_writer_set_meta!`](@ref), and publish with [`shm_publish!`](@ref) and [`shm_worker_heartbeat!`](@ref):

```@raw html
<!-- excerpt: examples/grpc_shm_viewer/julia_worker_example.jl:4-52 -->
```
```julia
using Strata

function publish_julia_worker_frame!(worker::ShmBridge, frame_seq::Int64, sim_time::Float64)::UInt64
    sc = shm_writer_scalars(worker)
    xs = shm_writer_xs(worker)
    ys = shm_writer_ys(worker, 1)
    tex = shm_writer_texture(worker)

    n_pts = min(length(xs), length(ys))
    phase = 2.4 * sim_time
    @inbounds for i in 1:n_pts
        x = 10.0 * Float64(i - 1) / Float64(max(n_pts - 1, 1))
        xs[i] = x
        ys[i] = sin(1.3 * x + phase) * 0.7 + cos(3.1 * x - 1.5 * phase) * 0.3
    end
    length(sc) >= 1 && (@inbounds sc[1] = Float64(frame_seq))
    length(sc) >= 2 && (@inbounds sc[2] = sim_time)
    length(sc) >= 3 && (@inbounds sc[3] = Float64(n_pts))
    length(sc) >= 4 && (@inbounds sc[4] = n_pts > 0 ? @inbounds(ys[1]) : 0.0)

    w = Int(tex.width)
    h = Int(tex.height)
    @inbounds for py in 0:(h - 1), px in 0:(w - 1)
        t = clamp(0.5 + 0.25 * sin(9.0 * px / w + phase) + 0.25 * cos(9.0 * py / h - 0.8 * phase), 0.0, 1.0)
        r = UInt32(round(30.0 + 200.0 * t))
        g = UInt32(round(80.0 + 140.0 * max(1.0 - abs(t - 0.5) * 2.0, 0.0)))
        b = UInt32(round(220.0 - 150.0 * t))
        tex.pixels[py * w + px + 1] = (UInt32(0xff) << 24) | (r << 16) | (g << 8) | b
    end

    shm_writer_set_meta!(worker, sim_time, frame_seq, Int32(n_pts), Int32(1))
    seq = shm_publish!(worker)
    shm_worker_heartbeat!(worker, SHM_STATUS_READY)
    return seq
end

function run_julia_worker(shm_name::String = "/strata_grpc_example"; n_frames::Int = 180)
    worker = shm_attach(shm_name)
    try
        shm_worker_heartbeat!(worker, SHM_STATUS_READY)
        for k in 1:n_frames
            publish_julia_worker_frame!(worker, Int64(k), Float64(k) / 60.0)
            sleep(1.0 / 60.0)
        end
        shm_worker_heartbeat!(worker, SHM_STATUS_STOPPED)
    finally
        shm_close!(worker)
    end
end
```

### Adapting `ShmSpec` & Proto to Real Data

- **Choosing [`ShmSpec`](@ref) sizes**: Set `series_len` to your maximum point count per frame (e.g. `1024` or `4096`) and `n_series` to the number of channels sharing `xs`. Keep `tex_w` and `tex_h` matched to your actual image dimensions; `write_frame` sets `tex_valid = 0` whenever dimensions mismatch.
- **Adapting the proto**: Replace the synthetic arrays in `FrameChunk` with your domain payload (e.g., sensor channels, timestamp, or compressed/raw tile) and map each field into `scalars`, `xs`/`ys`, or `tex_argb` inside `write_frame`.

---

## 8. Troubleshooting & Platform Notes

- **Viewer stuck waiting (`WAITING` / `Frames Rx: 0`)**:
  - Verify start order (`sidecar` -> `viewer` -> `client`). If the viewer or sidecar was restarted, restart **viewer then `grpc-shm-client`**.
  - Check that both `--shm` arguments match (e.g. `/strata_grpc_example`).
- **Stale region in `/dev/shm`**:
  - Normally [`shm_create`](@ref) unlinks any prior region owned by your user. If a stale file owned by you persists after a crash, remove only that specific entry: `rm -f /dev/shm/strata_grpc_example`.
- **Port already in use (`Address already in use`)**:
  - Pass an unused port to both the sidecar and client: `--listen 127.0.0.1:50071` and `--endpoint http://127.0.0.1:50071`.
- **`cargo` not found / `protoc` missing**:
  - Install `protobuf-compiler` (`protoc`) via your OS package manager, and if the `rustup` shim is missing, prepend `$HOME/.rustup/toolchains/<toolchain>/bin` to `PATH`.
- **Windows vs POSIX support**:
  - Strata's Julia [`ShmBridge`](@ref) supports both **POSIX** (`shm_open`/`mmap`/`shm_unlink` on Linux/macOS with `/name`) and **Windows** (`CreateFileMappingA`/`MapViewOfFile` with `Local\name` and owner-only SDDL). The optional Rust `shm-client` in `examples/grpc_shm_viewer/rust/` is POSIX-only (Linux/macOS).
- **macOS monotonic clock caveat**:
  - The Rust client timestamps `SHM_OFF_WORKER_HB_NS` using `CLOCK_MONOTONIC`, whereas Julia's `time_ns()` (`uv_hrtime`) uses `mach_absolute_time()`. On Linux they share the same clock, but on macOS `CLOCK_MONOTONIC` keeps advancing across system sleep while `mach_absolute_time` pauses, so `worker_hb_ns` can sit ahead of `now_ns`. Because `shm_is_alive` (`src/shm_protocol.jl:405-408`) returns `true` whenever `now_ns <= worker_hb_ns`, a dead or stalled worker can appear alive immediately after wake.
