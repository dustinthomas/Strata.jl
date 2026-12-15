# ShmBridge Protocol & Slot/Ring Layout for Element Viewer Electron Beam Mode.
#
# ============================================================================
# DESIGN NOTE: ShmBridge Slot/Ring Layout & Message Format
# ============================================================================
# 1. Roles & Lifecycle
#    - Host (trimmed viewer `examples/element_viewer_beam.jl`, `SHM_HOST`) creates
#      the `ShmBridge` region via `shm_create(name, beam_shm_spec())` and
#      spawns the untrimmed stock-Julia worker (`worker/beam_worker.jl`,
#      `SHM_WORKER`), which attaches via `shm_attach(name)`.
#    - Both sides exchange heartbeats (`shm_host_heartbeat!` every viewer frame,
#      `shm_worker_heartbeat!` in the worker loop and during `NeXLCore` load via
#      `Timer(0.4)`). The viewer considers the worker alive when
#      `shm_worker_alive(host; timeout_ms = 2500.0)` is true.
#    - When no worker is attached yet, Electron Beam mode displays
#      "Starting NeXLCore worker..." and falls back to the native Kanaya-Okayama
#      range (`beam_kanaya_okayama_um`). When a previously seen worker's heartbeat
#      is stale or its supervised PID dies, it drops to the fallback with
#      "Worker stalled or offline" / `WORKER STALLED / GONE`. The viewer never blocks.
#
# 2. Host -> Worker Command Ring (`ShmCmdKind`, 64-byte `ShmCommand`)
#    - `SHM_CMD_SET_PARAM` with `param_id = BEAM_PARAM_TARGET (1)`:
#        * `arg_i64`   = `(Int64(gen) << 16) | Int64(z)` (packed target generation + Z)
#        * `arg_f64`   = `energy_kev` (Float64, keV)
#        * `arg_f64_2` = `density_g_cm3` (Float64, g/cm^3 at 298.15 K)
#      Worker resets its trajectory accumulator for `(z, energy_kev, gen)`.
#    - `SHM_CMD_SET_PARAM` with `param_id = BEAM_PARAM_PAUSE (2)`:
#        * `arg_i64`   = `1` (paused) or `0` (running)
#    - `SHM_CMD_RESET`: restarts current target from `n_sim = 0`.
#    - `SHM_CMD_SHUTDOWN`: worker sets `SHM_STATUS_STOPPED` and exits cleanly.
#
# 3. Worker -> Host Triple-Buffered Snapshot (`ShmSpec`)
#    - `n_scalars = 16`, `n_series = 3`, `series_len = 8192`, `tex_w = tex_h = 1`,
#      `log_cap_bytes = 8192`, `cmd_ring_cap = 64`.
#    - Scalars (`Float64[1..16]`):
#        1: Z                2: E_kev            3: gen (command generation echoed)
#        4: n_sim            5: n_bse            6: eta (n_bse / n_sim)
#        7: max_depth_um     8: mean_depth_um    9: r_ko_um (worker KO reference)
#       10: n_tracks        11: n_points        12: gc_pct (worker GC time %)
#       13: alloc_mbs       14: steps_per_s     15: rss_mib
#       16: batch_done (1.0 when target_n reached, else 0.0)
#    - Series (`series_valid_len = n_points <= 8192`):
#      Tracks 1..150 are packed sequentially (each decimated to <= 50 vertices
#      so `150 * 50 = 7500 <= 8192`):
#        * `xs[i]`    = lateral position `x` in micrometers (`um`)
#        * `ys[1][i]` = depth `z` in micrometers (`um`; `z >= 0` in bulk, `z < 0` BSE exit)
#        * `ys[2][i]` = normalized energy `E / E_0` in `[0.0, 1.0]`
#        * `ys[3][i]` = signed 1-based track index (`+k` absorbed, `-k` backscattered);
#                       viewer draws a segment `(i-1) -> i` iff `ys[3][i] == ys[3][i-1]`.
#    - Zero-copy ingestion: viewer calls `shm_acquire!(host)` once per frame
#      and reads directly from `shm_reader_scalars(host)`, `shm_reader_xs(host)`,
#      and `shm_reader_ys(host)` with 0 bytes allocated per frame.
# ============================================================================

const BEAM_SHM_N_SCALARS  = 16
const BEAM_SHM_N_SERIES   = 3
const BEAM_SHM_SERIES_LEN = 8192
const BEAM_SHM_TEX_DIM    = 1
const BEAM_SHM_LOG_BYTES  = 8192
const BEAM_SHM_CMD_CAP    = 64

const BEAM_MAX_TRACKS     = 150
const BEAM_MAX_TRACK_PTS  = 50

const BEAM_PARAM_TARGET   = Int32(1)
const BEAM_PARAM_PAUSE    = Int32(2)

const BEAM_SC_Z             = 1
const BEAM_SC_E_KEV         = 2
const BEAM_SC_GEN           = 3
const BEAM_SC_N_SIM         = 4
const BEAM_SC_N_BSE         = 5
const BEAM_SC_ETA           = 6
const BEAM_SC_MAX_DEPTH_UM  = 7
const BEAM_SC_MEAN_DEPTH_UM = 8
const BEAM_SC_R_KO_UM       = 9
const BEAM_SC_N_TRACKS      = 10
const BEAM_SC_N_POINTS      = 11
const BEAM_SC_GC_PCT        = 12
const BEAM_SC_ALLOC_MBS     = 13
const BEAM_SC_STEPS_PER_S   = 14
const BEAM_SC_RSS_MIB       = 15
const BEAM_SC_BATCH_DONE    = 16

@inline function beam_shm_spec()::ShmSpec
    return ShmSpec(;
        n_scalars     = BEAM_SHM_N_SCALARS,
        n_series      = BEAM_SHM_N_SERIES,
        series_len    = BEAM_SHM_SERIES_LEN,
        tex_w         = BEAM_SHM_TEX_DIM,
        tex_h         = BEAM_SHM_TEX_DIM,
        log_cap_bytes = BEAM_SHM_LOG_BYTES,
        cmd_ring_cap  = BEAM_SHM_CMD_CAP,
    )
end

@inline function beam_pack_target(z::Int32, gen::Int32)::Int64
    return (Int64(gen) << 16) | (Int64(z) & Int64(0xffff))
end

@inline function beam_unpack_target(packed::Int64)::Tuple{Int32, Int32}
    z = Int32(packed & Int64(0xffff))
    gen = Int32(packed >> 16)
    return (z, gen)
end

@inline function beam_cmd_set_target(z::Int32, gen::Int32, energy_kev::Float64, density_g_cm3::Float64)::ShmCommand
    return ShmCommand(
        SHM_CMD_SET_PARAM;
        param_id  = BEAM_PARAM_TARGET,
        arg_i64   = beam_pack_target(z, gen),
        arg_f64   = energy_kev,
        arg_f64_2 = density_g_cm3,
    )
end

@inline function beam_cmd_set_pause(paused::Bool)::ShmCommand
    return ShmCommand(
        SHM_CMD_SET_PARAM;
        param_id = BEAM_PARAM_PAUSE,
        arg_i64  = paused ? Int64(1) : Int64(0),
    )
end

struct BeamSnapshotStats
    z::Int32
    energy_kev::Float64
    gen::Int32
    n_sim::Int32
    n_bse::Int32
    eta::Float64
    max_depth_um::Float64
    mean_depth_um::Float64
    r_ko_um::Float64
    n_tracks::Int32
    n_points::Int32
    gc_pct::Float64
    alloc_mbs::Float64
    steps_per_s::Float64
    rss_mib::Float64
    batch_done::Bool
end

@inline function BeamSnapshotStats()::BeamSnapshotStats
    return BeamSnapshotStats(
        Int32(0), 0.0, Int32(0), Int32(0), Int32(0),
        0.0, 0.0, 0.0, 0.0, Int32(0), Int32(0),
        0.0, 0.0, 0.0, 0.0, false,
    )
end

function beam_read_stats(b::ShmBridge)::BeamSnapshotStats
    sc = shm_reader_scalars(b)
    length(sc) < BEAM_SC_BATCH_DONE && return BeamSnapshotStats()
    @inbounds begin
        z          = unsafe_trunc(Int32, round(sc[BEAM_SC_Z]))
        e_kev      = sc[BEAM_SC_E_KEV]
        gen        = unsafe_trunc(Int32, round(sc[BEAM_SC_GEN]))
        n_sim      = unsafe_trunc(Int32, round(sc[BEAM_SC_N_SIM]))
        n_bse      = unsafe_trunc(Int32, round(sc[BEAM_SC_N_BSE]))
        eta        = sc[BEAM_SC_ETA]
        max_d      = sc[BEAM_SC_MAX_DEPTH_UM]
        mean_d     = sc[BEAM_SC_MEAN_DEPTH_UM]
        r_ko       = sc[BEAM_SC_R_KO_UM]
        n_tracks   = unsafe_trunc(Int32, round(sc[BEAM_SC_N_TRACKS]))
        n_points   = clamp(unsafe_trunc(Int32, round(sc[BEAM_SC_N_POINTS])), Int32(0), Int32(BEAM_SHM_SERIES_LEN))
        gc_pct     = sc[BEAM_SC_GC_PCT]
        alloc_mbs  = sc[BEAM_SC_ALLOC_MBS]
        steps_s    = sc[BEAM_SC_STEPS_PER_S]
        rss_mib    = sc[BEAM_SC_RSS_MIB]
        done       = sc[BEAM_SC_BATCH_DONE] >= 0.5
    end
    return BeamSnapshotStats(z, e_kev, gen, n_sim, n_bse, eta, max_d, mean_d, r_ko,
                             n_tracks, n_points, gc_pct, alloc_mbs, steps_s, rss_mib, done)
end

function beam_write_stats!(b::ShmBridge, st::BeamSnapshotStats)::Nothing
    sc = shm_writer_scalars(b)
    length(sc) < BEAM_SC_BATCH_DONE && return nothing
    @inbounds begin
        sc[BEAM_SC_Z]             = Float64(st.z)
        sc[BEAM_SC_E_KEV]         = st.energy_kev
        sc[BEAM_SC_GEN]           = Float64(st.gen)
        sc[BEAM_SC_N_SIM]         = Float64(st.n_sim)
        sc[BEAM_SC_N_BSE]         = Float64(st.n_bse)
        sc[BEAM_SC_ETA]           = st.eta
        sc[BEAM_SC_MAX_DEPTH_UM]  = st.max_depth_um
        sc[BEAM_SC_MEAN_DEPTH_UM] = st.mean_depth_um
        sc[BEAM_SC_R_KO_UM]       = st.r_ko_um
        sc[BEAM_SC_N_TRACKS]      = Float64(st.n_tracks)
        sc[BEAM_SC_N_POINTS]      = Float64(st.n_points)
        sc[BEAM_SC_GC_PCT]        = st.gc_pct
        sc[BEAM_SC_ALLOC_MBS]     = st.alloc_mbs
        sc[BEAM_SC_STEPS_PER_S]   = st.steps_per_s
        sc[BEAM_SC_RSS_MIB]       = st.rss_mib
        sc[BEAM_SC_BATCH_DONE]    = st.batch_done ? 1.0 : 0.0
    end
    return nothing
end
