# Untrimmed Stock-Julia NeXLCore Monte Carlo Worker for Element Viewer Electron Beam Mode.
#
# Credits & Physics Reference:
#   - Uses NIST NeXLCore.jl (https://github.com/usnistgov/NeXLCore.jl, Unlicense)
#     by Nicholas Ritchie (National Institute of Standards and Technology).
#   - Elastic scattering & energy loss:
#       * Z <= 92: `Liljequist1989` (screened Rutherford + 92 Dierckx splines) +
#         `JoyLuo` (`Berger1982` mean ionization potential).
#       * 92 < Z <= 100: `ScreenedRutherford` + `JoyLuo` (`Berger1982`).
#       * Z > 100: `ScreenedRutherford` + `JoyLuo` (`Sternheimer1964`).
#
# Usage:
#   julia --startup-file=no --project=examples/element_viewer_beam/worker \
#       examples/element_viewer_beam/worker/beam_worker.jl --shm=/strata_beam [--parent-pid=1234]

using Strata
using Strata.Shm

include(joinpath(@__DIR__, "..", "beam_elements.jl"))
include(joinpath(@__DIR__, "..", "beam_protocol.jl"))

const BEAM_DEFAULT_TARGET_N   = Int32(1000)
const BEAM_DEFAULT_BATCH_SIZE = Int32(25)
const BEAM_MIN_ENERGY_EV      = 50.0
const BEAM_PARENT_CHECK_EVERY = Int64(16)

mutable struct BeamWorkerState
    z::Int32
    energy_kev::Float64
    density_g_cm3::Float64
    gen::Int32
    paused::Bool
    target_n::Int32
    batch_size::Int32
    n_sim::Int32
    n_bse::Int32
    sum_max_depth_um::Float64
    max_depth_um::Float64
    r_ko_um::Float64
    n_tracks::Int32
    n_points::Int32
    track_x_um::Vector{Float64}
    track_z_um::Vector{Float64}
    track_e_norm::Vector{Float64}
    track_id::Vector{Float64}
    # Scratch buffers for a single electron trajectory
    cur_x_um::Vector{Float64}
    cur_z_um::Vector{Float64}
    cur_e_norm::Vector{Float64}
    # Cached NeXLCore module + sample geometry
    nexl_mod::Any
    cached_z::Int32
    cached_density::Float64
    cached_r_ko_cm::Float64
    cached_reg::Any
    cached_mat::Any
    # GC & throughput telemetry
    step_i::Int64
    total_scatter_steps::Int64
    prev_ns::UInt64
    prev_gc_ns::UInt64
    prev_alloc_bytes::Int64
    prev_scatter_steps::Int64
    gc_pct::Float64
    alloc_mbs::Float64
    steps_per_s::Float64
    rss_mib::Float64
end

function BeamWorkerState(; target_n::Int32 = BEAM_DEFAULT_TARGET_N,
                         batch_size::Int32 = BEAM_DEFAULT_BATCH_SIZE)::BeamWorkerState
    d = BEAM_ELEMENT_DATA[29] # Default Cu (Z=29)
    e_kev = 20.0
    r_ko = beam_kanaya_okayama_um(d, e_kev)
    return BeamWorkerState(
        d.number, e_kev, d.density_g_cm3, Int32(0), false,
        target_n, batch_size,
        Int32(0), Int32(0), 0.0, 0.0, r_ko,
        Int32(0), Int32(0),
        zeros(Float64, BEAM_SHM_SERIES_LEN),
        zeros(Float64, BEAM_SHM_SERIES_LEN),
        zeros(Float64, BEAM_SHM_SERIES_LEN),
        zeros(Float64, BEAM_SHM_SERIES_LEN),
        Float64[], Float64[], Float64[],
        nothing, Int32(0), 0.0, 0.0, nothing, nothing,
        Int64(0), Int64(0), time_ns(), UInt64(Base.gc_num().total_time), Int64(Base.gc_num().total_allocd), Int64(0),
        0.0, 0.0, 0.0, 0.0,
    )
end

function _bw_load_nexl!(st::BeamWorkerState, b::ShmBridge)::Any
    st.nexl_mod !== nothing && return st.nexl_mod
    timer = Timer(0.4) do _
        try
            shm_worker_heartbeat!(b, SHM_STATUS_READY)
        catch
        end
    end
    try
        id = Base.identify_package("NeXLCore")
        id === nothing && error("NeXLCore not found in worker environment")
        mod = Base.require(id)
        st.nexl_mod = mod
        return mod
    finally
        close(timer)
    end
end

function _bw_reset_accumulators!(st::BeamWorkerState, z::Int32, energy_kev::Float64,
                                 density_g_cm3::Float64, gen::Int32)::Nothing
    zc = clamp(z, Int32(1), Int32(118))
    ed = BEAM_ELEMENT_DATA[Int(zc)]
    rho = (isfinite(density_g_cm3) && density_g_cm3 > 0.0) ? density_g_cm3 : ed.density_g_cm3
    ek = clamp(energy_kev, 0.5, 50.0)
    st.z = zc
    st.energy_kev = ek
    st.density_g_cm3 = rho
    st.gen = gen
    st.n_sim = Int32(0)
    st.n_bse = Int32(0)
    st.sum_max_depth_um = 0.0
    st.max_depth_um = 0.0
    st.r_ko_um = beam_kanaya_okayama_um(zc, ed.atomic_mass, rho, ek)
    st.n_tracks = Int32(0)
    st.n_points = Int32(0)
    return nothing
end

function _bw_ensure_region!(st::BeamWorkerState, nexl)::Tuple{Any, Any}
    r_ko_cm = max(st.r_ko_um * 1.0e-4, 1.0e-4)
    if st.cached_reg !== nothing && st.cached_z == st.z &&
       abs(st.cached_density - st.density_g_cm3) <= 1.0e-12 &&
       r_ko_cm <= st.cached_r_ko_cm
        return (st.cached_reg, st.cached_mat)
    end
    ed = BEAM_ELEMENT_DATA[Int(st.z)]
    elm = Base.invokelatest(() -> nexl.elements[Int(st.z)])
    mat = Base.invokelatest(() -> nexl.Material(
        string("Z", st.z),
        Dict(elm => 1.0),
        Dict(elm => ed.atomic_mass),
        Dict{Symbol, Any}(:Density => st.density_g_cm3),
    ))
    box_cm = max(0.2, 4.0 * r_ko_cm)
    ch_cm = max(100.0, 20.0 * r_ko_cm)
    reg = Base.invokelatest(() -> begin
        ch = nexl.chamber(ch_cm)
        nexl.Region(
            nexl.RectangularShape([-box_cm, -box_cm, 0.0], [2.0 * box_cm, 2.0 * box_cm, box_cm]),
            mat,
            ch,
            "Bulk",
        )
        ch
    end)
    st.cached_z = st.z
    st.cached_density = st.density_g_cm3
    st.cached_r_ko_cm = r_ko_cm
    st.cached_reg = reg
    st.cached_mat = mat
    return (reg, mat)
end

function _bw_run_one_electron!(st::BeamWorkerState, nexl, reg, mat)::Nothing
    e0_ev = st.energy_kev * 1000.0
    z_int = Int(st.z)
    empty!(st.cur_x_um)
    empty!(st.cur_z_um)
    empty!(st.cur_e_norm)
    push!(st.cur_x_um, 0.0)
    push!(st.cur_z_um, 0.0)
    push!(st.cur_e_norm, 1.0)

    max_z_um = 0.0
    bse = false
    entered_bulk = false
    n_steps = Int64(0)

    Base.invokelatest(() -> begin
        p0 = nexl.Electron(nexl.Position(0.0, 0.0, -2.0e-6), nexl.Position(0.0, 0.0, -1.0e-6), e0_ev)
        scf = if z_int <= 92
            (pc, m) -> nexl.transport(pc, m, nexl.Liljequist1989, nexl.JoyLuo)
        elseif z_int <= 100
            (pc, m) -> nexl.transport(pc, m, nexl.ScreenedRutherford, nexl.JoyLuo)
        else
            (pc, m) -> begin
                (lam, th, ph) = rand(nexl.ScreenedRutherford, m, pc.energy)
                de = lam * nexl.dEds(nexl.JoyLuo, pc.energy, m, nexl.Sternheimer1964)
                return (lam, th, ph, de)
            end
        end
        term = (pc, _reg) -> (pc.energy < BEAM_MIN_ENERGY_EV || (entered_bulk && nexl.position(pc)[3] < 0.0) || n_steps >= 4096)
        nexl.trajectory(p0, reg, scf, term) do pc, prevr
            n_steps += Int64(1)
            prevr === reg && return
            entered_bulk = true
            pos = nexl.position(pc)
            x_um = pos[1] * 1.0e4
            z_um = pos[3] * 1.0e4
            en = clamp(nexl.energy(pc) / e0_ev, 0.0, 1.0)
            push!(st.cur_x_um, x_um)
            push!(st.cur_z_um, z_um)
            push!(st.cur_e_norm, en)
            if z_um > max_z_um
                max_z_um = z_um
            end
            if z_um < 0.0
                bse = true
            end
        end
    end)

    st.n_sim += Int32(1)
    st.total_scatter_steps += n_steps
    if bse
        st.n_bse += Int32(1)
    end
    st.sum_max_depth_um += max_z_um
    if max_z_um > st.max_depth_um
        st.max_depth_um = max_z_um
    end

    # Pack up to BEAM_MAX_TRACKS into series buffers (decimated to <= BEAM_MAX_TRACK_PTS)
    if st.n_tracks < Int32(BEAM_MAX_TRACKS)
        m = length(st.cur_x_um)
        room = BEAM_SHM_SERIES_LEN - Int(st.n_points)
        if m >= 2 && room >= 2
            keep = min(m, BEAM_MAX_TRACK_PTS, room)
            tid = bse ? -Float64(st.n_tracks + Int32(1)) : Float64(st.n_tracks + Int32(1))
            base = Int(st.n_points)
            if keep == m
                @inbounds for j in 1:m
                    st.track_x_um[base + j]   = st.cur_x_um[j]
                    st.track_z_um[base + j]   = st.cur_z_um[j]
                    st.track_e_norm[base + j] = st.cur_e_norm[j]
                    st.track_id[base + j]     = tid
                end
            else
                @inbounds for j in 1:keep
                    src = j == keep ? m : (1 + div((j - 1) * (m - 1), keep - 1))
                    st.track_x_um[base + j]   = st.cur_x_um[src]
                    st.track_z_um[base + j]   = st.cur_z_um[src]
                    st.track_e_norm[base + j] = st.cur_e_norm[src]
                    st.track_id[base + j]     = tid
                end
            end
            st.n_tracks += Int32(1)
            st.n_points += Int32(keep)
        end
    end
    return nothing
end

function _bw_publish!(st::BeamWorkerState, b::ShmBridge)::Nothing
    npts = Int(st.n_points)
    xs = shm_writer_xs(b)
    ys1 = shm_writer_ys(b, 1)
    ys2 = shm_writer_ys(b, 2)
    ys3 = shm_writer_ys(b, 3)
    @inbounds for i in 1:npts
        xs[i]  = st.track_x_um[i]
        ys1[i] = st.track_z_um[i]
        ys2[i] = st.track_e_norm[i]
        ys3[i] = st.track_id[i]
    end
    eta = st.n_sim > Int32(0) ? Float64(st.n_bse) / Float64(st.n_sim) : 0.0
    mean_d = st.n_sim > Int32(0) ? st.sum_max_depth_um / Float64(st.n_sim) : 0.0
    snap = BeamSnapshotStats(
        st.z, st.energy_kev, st.gen,
        st.n_sim, st.n_bse, eta,
        st.max_depth_um, mean_d, st.r_ko_um,
        st.n_tracks, st.n_points,
        st.gc_pct, st.alloc_mbs, st.steps_per_s, st.rss_mib,
        st.n_sim >= st.target_n,
    )
    beam_write_stats!(b, snap)
    shm_writer_set_meta!(b, Float64(st.n_sim), st.step_i, st.n_points, Int32(0))
    shm_publish!(b)
    return nothing
end

function _bw_update_gc_stats!(st::BeamWorkerState, statm_buf::Vector{UInt8})::Nothing
    now_ns = time_ns()
    dt_ns = now_ns - st.prev_ns
    dt_ns < UInt64(250_000_000) && return nothing
    gnum = Base.gc_num()
    d_gc_ns = UInt64(gnum.total_time) - st.prev_gc_ns
    d_alloc = Int64(gnum.total_allocd) - st.prev_alloc_bytes
    d_steps = st.total_scatter_steps - st.prev_scatter_steps
    dt_s = Float64(dt_ns) * 1.0e-9
    st.gc_pct = clamp(100.0 * Float64(d_gc_ns) / Float64(dt_ns), 0.0, 100.0)
    st.alloc_mbs = max(0.0, Float64(d_alloc) / (1048576.0 * dt_s))
    st.steps_per_s = max(0.0, Float64(d_steps) / dt_s)
    st.rss_mib = Float64(app_sample_rss_mib!(statm_buf))
    st.prev_ns = now_ns
    st.prev_gc_ns = UInt64(gnum.total_time)
    st.prev_alloc_bytes = Int64(gnum.total_allocd)
    st.prev_scatter_steps = st.total_scatter_steps
    return nothing
end

function _bw_parse_args(args::Vector{String})
    shm_name = ""
    parent_pid = Int32(0)
    max_steps = Int64(0)
    target_n = BEAM_DEFAULT_TARGET_N
    batch_size = BEAM_DEFAULT_BATCH_SIZE
    for a in args
        if startswith(a, "--shm=")
            shm_name = String(SubString(a, 7))
        elseif startswith(a, "--parent-pid=")
            v = tryparse(Int32, SubString(a, 14))
            v !== nothing && (parent_pid = v)
        elseif startswith(a, "--max-steps=")
            v = tryparse(Int64, SubString(a, 13))
            v !== nothing && (max_steps = max(v, Int64(0)))
        elseif startswith(a, "--target-n=")
            v = tryparse(Int32, SubString(a, 12))
            v !== nothing && (target_n = clamp(v, Int32(10), Int32(50_000)))
        elseif startswith(a, "--batch-size=")
            v = tryparse(Int32, SubString(a, 14))
            v !== nothing && (batch_size = clamp(v, Int32(1), Int32(500)))
        end
    end
    return (shm_name, parent_pid, max_steps, target_n, batch_size)
end

function run_beam_worker!(shm_name::String; parent_pid::Int32 = Int32(0),
                          max_steps::Int64 = Int64(0),
                          target_n::Int32 = BEAM_DEFAULT_TARGET_N,
                          batch_size::Int32 = BEAM_DEFAULT_BATCH_SIZE)::Cint
    isempty(shm_name) && error("--shm=<name> is required")
    b = shm_attach(shm_name)
    st = BeamWorkerState(; target_n = target_n, batch_size = batch_size)
    statm_buf = zeros(UInt8, 64)
    try
        shm_worker_heartbeat!(b, SHM_STATUS_BOOTING)
        shm_push_log!(b, "Beam worker attached (pid=$(getpid()), loading NeXLCore...)")
        nexl = _bw_load_nexl!(st, b)
        st.prev_ns = time_ns()
        st.prev_gc_ns = UInt64(Base.gc_num().total_time)
        st.prev_alloc_bytes = Int64(Base.gc_num().total_allocd)
        st.rss_mib = Float64(app_sample_rss_mib!(statm_buf))
        shm_worker_heartbeat!(b, SHM_STATUS_READY)
        shm_push_log!(b, "NeXLCore ready (Liljequist1989 + JoyLuo)")

        running = true
        tick = Int64(0)
        while running
            if parent_pid > Int32(0) && (tick % BEAM_PARENT_CHECK_EVERY == Int64(0))
                if !Strata._shm_pid_alive(parent_pid)
                    running = false
                    break
                end
            end
            tick += Int64(1)

            did_reset = false
            while true
                ok, cmd = shm_poll_cmd!(b)
                ok || break
                if cmd.kind == SHM_CMD_SHUTDOWN
                    running = false
                    break
                elseif cmd.kind == SHM_CMD_RESET
                    _bw_reset_accumulators!(st, st.z, st.energy_kev, st.density_g_cm3, st.gen)
                    did_reset = true
                elseif cmd.kind == SHM_CMD_SET_PARAM
                    if cmd.param_id == BEAM_PARAM_TARGET
                        z, gen = beam_unpack_target(cmd.arg_i64)
                        _bw_reset_accumulators!(st, z, cmd.arg_f64, cmd.arg_f64_2, gen)
                        did_reset = true
                    elseif cmd.param_id == BEAM_PARAM_PAUSE
                        st.paused = cmd.arg_i64 != Int64(0)
                    end
                end
            end
            running || break
            if did_reset && st.paused
                _bw_publish!(st, b)
            end

            if !st.paused && st.n_sim < st.target_n
                reg, mat = _bw_ensure_region!(st, nexl)
                todo = min(st.batch_size, st.target_n - st.n_sim)
                for _ in 1:todo
                    _bw_run_one_electron!(st, nexl, reg, mat)
                    shm_worker_heartbeat!(b, SHM_STATUS_READY)
                    if parent_pid > Int32(0) && !Strata._shm_pid_alive(parent_pid)
                        running = false
                        break
                    end
                end
                running || break
                st.step_i += Int64(1)
                _bw_update_gc_stats!(st, statm_buf)
                _bw_publish!(st, b)
            else
                Strata._shm_sleep_us(UInt32(16_000))
            end

            shm_worker_heartbeat!(b, SHM_STATUS_READY)
            if max_steps > Int64(0) && st.step_i >= max_steps
                running = false
                break
            end
        end
        shm_worker_heartbeat!(b, SHM_STATUS_STOPPED)
    finally
        shm_close!(b)
    end
    return Cint(0)
end

if abspath(PROGRAM_FILE) == @__FILE__
    name, ppid, msteps, tn, bs = _bw_parse_args(ARGS)
    run_beam_worker!(name; parent_pid = ppid, max_steps = msteps, target_n = tn, batch_size = bs)
end
