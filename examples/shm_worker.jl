# Stock-Julia background worker for the ShmWorkbench.
# Streams a live Texture2D heatmap, two Float64 series, scalars, and logs into
# the trimmed Strata UI. The default simulation is the built-in wave field.
# SHM_CMD_SET_PARAM param_id 4 selects another simulation:
#   0 wave, 1 Lorenz (DifferentialEquations), 2 Gray-Scott (DifferentialEquations),
#   3 spectrum (FFTW). Packages load from examples/shm_worker_env on first use.
#
# Usage:
#   julia --startup-file=no --project=. examples/shm_worker.jl --shm=/strata_wb [--max-steps=0] [--dump=/tmp/field.png]
# After examples/shm_worker_env is instantiated, the workbench spawns this
# script with --project=examples/shm_worker_env so the solver cache is reused.
# With no Manifest, --project=. keeps the built-in wave on the 12s smoke path.

using Strata
using Strata.Shm
import LinearAlgebra

const WB_SIM_WAVE = Int32(0)
const WB_SIM_LORENZ = Int32(1)
const WB_SIM_GS = Int32(2)
const WB_SIM_SPECTRUM = Int32(3)
const WB_PARAM_SIM = Int32(4)

# Knob bounds and defaults, indexed by sim * 3 + slot (slot is 1..3).
const WB_LO = (0.2, 0.0, 0.1, 1.0, 10.0, 0.5, 0.01, 0.03, 0.05, 2.0, 1.0, 0.0)
const WB_HI = (12.0, 0.5, 3.0, 20.0, 48.0, 4.0, 0.08, 0.07, 0.22, 40.0, 6.0, 2.0)
const WB_DEF = (2.5, 0.08, 1.0, 10.0, 28.0, 2.667, 0.054, 0.062, 0.16, 12.0, 2.5, 0.35)
# Unpublished prefix before the first painted frame. Lorenz at t=120 is the
# butterfly; Gray-Scott at 32_000 Euler steps is the worm field. Shorter
# prefixes still show the initial transient.
const WB_LORENZ_BURN = 12000
const WB_GS_BURN = 32000

function wb_resolve_sim(requested::Int32, heavy_ok::Bool)::Int32
    if requested < Int32(0)
        return Int32(-1)
    end
    if requested > WB_SIM_SPECTRUM
        return Int32(-1)
    end
    if requested == WB_SIM_WAVE
        return WB_SIM_WAVE
    end
    if heavy_ok
        return requested
    end
    return Int32(-1)
end

function wb_param_index(sim::Int32, slot::Int32)::Int
    if sim == WB_SIM_WAVE
        slot == Int32(1) && return 1
        slot == Int32(2) && return 2
        slot == Int32(3) && return 3
    elseif sim == WB_SIM_LORENZ
        slot == Int32(1) && return 4
        slot == Int32(2) && return 5
        slot == Int32(3) && return 6
    elseif sim == WB_SIM_GS
        slot == Int32(1) && return 7
        slot == Int32(2) && return 8
        slot == Int32(3) && return 9
    elseif sim == WB_SIM_SPECTRUM
        slot == Int32(1) && return 10
        slot == Int32(2) && return 11
        slot == Int32(3) && return 12
    end
    return 0
end

function wb_clamp_param(sim::Int32, slot::Int32, value::Float64)::Float64
    idx = wb_param_index(sim, slot)
    idx == 0 && return value
    return clamp(value, WB_LO[idx], WB_HI[idx])
end

function wb_sim_name(sim::Int32)::String
    sim == WB_SIM_LORENZ && return "Lorenz"
    sim == WB_SIM_GS && return "Gray-Scott"
    sim == WB_SIM_SPECTRUM && return "Spectrum"
    return "Wave"
end

function wb_sim_from_f64(x::Float64)::Int32
    isfinite(x) || return Int32(-1)
    # `round(Int, x)` throws InexactError when `x` is outside `typemax(Int)`.
    # Values that round into -128..128 are kept; everything else is rejected.
    x > 128.5 && return Int32(-1)
    x < -128.5 && return Int32(-1)
    r = round(Int, x)
    r < -128 && return Int32(-1)
    r > 128 && return Int32(-1)
    return Int32(r)
end

mutable struct WbSimState
    sim::Int32
    freq::Float64
    damping::Float64
    amp::Float64
    paused::Bool
    sim_t::Float64
    step_i::Int64
    gc_count::Int64
    de_mod::Any
    fftw_mod::Any
    lz_ready::Bool
    lz_integ::Any
    lz_p::Vector{Float64}
    trail_x::Vector{Float64}
    trail_y::Vector{Float64}
    trail_z::Vector{Float64}
    trail_n::Int
    dens::Vector{Float64}
    gs_ready::Bool
    gs_integ::Any
    gs_p::Vector{Float64}
    gs_n::Int
    fft_ready::Bool
    fft_sig::Vector{Float64}
    fft_spec::Vector{ComplexF64}
    fft_plan::Any
    fft_hist::Vector{Float64}
    fft_peak::Vector{Float64}
    fft_row::Int
    tone_t::Float64
    lz_burned::Bool
    gs_burned::Bool
    dumped::Bool
    warned_heavy::Bool
    rk_mod::Any
end

function wb_new_state()::WbSimState
    return WbSimState(
        WB_SIM_WAVE, 2.5, 0.08, 1.0, false, 0.0, Int64(0), Int64(0),
        nothing, nothing,
        false, nothing, Float64[10.0, 28.0, 2.667],
        Float64[], Float64[], Float64[], 0, Float64[],
        false, nothing, Float64[64.0, 0.16, 0.08, 0.054, 0.062], 0,
        false, Float64[], ComplexF64[], nothing, Float64[], Float64[], 0, 0.0,
        false, false, false, false,
        nothing,
    )
end

function wb_apply_sim_defaults!(st::WbSimState, sim::Int32)::Nothing
    i1 = wb_param_index(sim, Int32(1))
    i2 = wb_param_index(sim, Int32(2))
    i3 = wb_param_index(sim, Int32(3))
    i1 == 0 && return nothing
    st.freq = WB_DEF[i1]
    st.damping = WB_DEF[i2]
    st.amp = WB_DEF[i3]
    return nothing
end

function _wb_env_dir()::String
    return normpath(joinpath(@__DIR__, "shm_worker_env"))
end

function _wb_env_on_path!()::Bool
    env = _wb_env_dir()
    isfile(joinpath(env, "Manifest.toml")) || return false
    env in LOAD_PATH && return true
    push!(LOAD_PATH, env)
    return true
end

function _wb_heartbeat_while!(body::Function, b::ShmBridge)
    timer = Timer(0.4) do _
        try
            shm_worker_heartbeat!(b, SHM_STATUS_READY)
        catch
        end
    end
    try
        return body()
    finally
        close(timer)
    end
end

function _wb_require_pkg!(b::ShmBridge, name::String)::Any
    # `identify_package(name)` walks LOAD_PATH. The worker env is pushed there
    # first; Julia 1.12 has no `identify_package(env, name)` method.
    _wb_env_on_path!()
    id = Base.identify_package(name)
    id === nothing && return nothing
    try
        return _wb_heartbeat_while!(b) do
            return Base.require(id)
        end
    catch e
        shm_push_log!(b, name * " failed to load: " * _wb_err_snip(e))
        return nothing
    end
end

function wb_load_de!(st::WbSimState, b::ShmBridge)::Bool
    st.de_mod !== nothing && return true
    _wb_env_on_path!() || return false
    mod = _wb_require_pkg!(b, "DifferentialEquations")
    mod === nothing && return false
    # DifferentialEquations 8 no longer re-exports RK4 or Euler. Both majors
    # still ship them from OrdinaryDiffEqLowOrderRK.
    rk = _wb_require_pkg!(b, "OrdinaryDiffEqLowOrderRK")
    rk === nothing && return false
    st.de_mod = mod
    st.rk_mod = rk
    return true
end

function wb_load_fftw!(st::WbSimState, b::ShmBridge)::Bool
    st.fftw_mod !== nothing && return true
    _wb_env_on_path!() || return false
    mod = _wb_require_pkg!(b, "FFTW")
    mod === nothing && return false
    st.fftw_mod = mod
    return true
end

function wb_heavy_ready!(st::WbSimState, b::ShmBridge, sim::Int32)::Bool
    if sim == WB_SIM_LORENZ || sim == WB_SIM_GS
        return wb_load_de!(st, b)
    elseif sim == WB_SIM_SPECTRUM
        return wb_load_fftw!(st, b)
    end
    return true
end

function wb_push_knobs!(st::WbSimState)::Nothing
    if st.sim == WB_SIM_LORENZ && !isempty(st.lz_p)
        st.lz_p[1] = st.freq
        st.lz_p[2] = st.damping
        st.lz_p[3] = st.amp
    elseif st.sim == WB_SIM_GS && length(st.gs_p) >= 5
        st.gs_p[2] = st.amp
        st.gs_p[3] = 0.5 * st.amp
        st.gs_p[4] = st.freq
        st.gs_p[5] = st.damping
    end
    return nothing
end

function wb_clear_visual!(st::WbSimState)::Nothing
    st.lz_ready = false
    st.lz_integ = nothing
    st.trail_n = 0
    empty!(st.dens)
    st.gs_ready = false
    st.gs_integ = nothing
    st.gs_n = 0
    st.fft_ready = false
    st.fft_plan = nothing
    st.fft_row = 0
    st.tone_t = 0.0
    st.lz_burned = false
    st.gs_burned = false
    empty!(st.fft_hist)
    empty!(st.fft_peak)
    return nothing
end

function wb_select_sim!(st::WbSimState, b::ShmBridge, requested::Int32; allow_load::Bool = true)::Int32
    heavy_ok = true
    if requested != WB_SIM_WAVE && requested >= Int32(0) && requested <= WB_SIM_SPECTRUM
        heavy_ok = allow_load && wb_heavy_ready!(st, b, requested)
    end
    chosen = wb_resolve_sim(requested, heavy_ok)
    if chosen < Int32(0)
        if !st.warned_heavy
            st.warned_heavy = true
            shm_push_log!(b, "Sim unavailable. Instantiate examples/shm_worker_env and stay on the wave.")
        end
        return st.sim
    end
    if chosen != st.sim
        st.sim = chosen
        st.step_i = Int64(0)
        st.sim_t = 0.0
        st.dumped = false
        wb_apply_sim_defaults!(st, chosen)
        wb_clear_visual!(st)
        wb_push_knobs!(st)
        shm_push_log!(b, "Switched to " * wb_sim_name(chosen))
    end
    return st.sim
end

function wb_assign_knob!(st::WbSimState, slot::Int32, value::Float64)::Bool
    slot == Int32(1) || slot == Int32(2) || slot == Int32(3) || return false
    clamped = wb_clamp_param(st.sim, slot, value)
    if slot == Int32(1)
        st.freq = clamped
    elseif slot == Int32(2)
        st.damping = clamped
    else
        st.amp = clamped
    end
    wb_push_knobs!(st)
    return true
end

function wb_handle_cmd!(st::WbSimState, b::ShmBridge, cmd::ShmCommand; allow_load::Bool = true)::Symbol
    if cmd.kind == SHM_CMD_SET_PARAM
        if cmd.param_id == WB_PARAM_SIM
            before = st.sim
            after = wb_select_sim!(st, b, wb_sim_from_f64(cmd.arg_f64); allow_load = allow_load)
            return after == before ? :sim_same : :sim
        end
        if wb_assign_knob!(st, cmd.param_id, cmd.arg_f64)
            shm_push_log!(b, "Param $(cmd.param_id) -> $(round(cmd.arg_f64; digits = 3))")
            return :param
        end
        return :ignore
    elseif cmd.kind == SHM_CMD_ACTION
        st.paused = !st.paused
        shm_push_log!(b, st.paused ? "Worker simulation paused" : "Worker simulation resumed")
        return :pause
    elseif cmd.kind == SHM_CMD_RESET
        st.sim_t = 0.0
        wb_clear_visual!(st)
        shm_push_log!(b, "Field reset to t=0.0")
        return :reset
    elseif cmd.kind == SHM_CMD_TRIGGER_GC
        return :gc
    elseif cmd.kind == SHM_CMD_SHUTDOWN
        shm_push_log!(b, "Worker received SHM_CMD_SHUTDOWN")
        return :shutdown
    end
    return :ignore
end

function wb_lorenz_rhs!(du, u, p, t)::Nothing
    σ = p[1]
    ρ = p[2]
    β = p[3]
    du[1] = σ * (u[2] - u[1])
    du[2] = u[1] * (ρ - u[3]) - u[2]
    du[3] = u[1] * u[2] - β * u[3]
    return nothing
end

function wb_gs_rhs!(du, u, p, t)::Nothing
    n = Int(p[1])
    n < 2 && return nothing
    N = n * n
    length(u) < (2 * N) && return nothing
    Du = p[2]
    Dv = p[3]
    F = p[4]
    k = p[5]
    @inbounds for j in 1:n
        jm = j == 1 ? n : (j - 1)
        jp = j == n ? 1 : (j + 1)
        for i in 1:n
            im = i == 1 ? n : (i - 1)
            ip = i == n ? 1 : (i + 1)
            idx = (j - 1) * n + i
            uc = u[idx]
            vc = u[N + idx]
            lap_u = u[(j - 1) * n + im] + u[(j - 1) * n + ip] + u[(jm - 1) * n + i] + u[(jp - 1) * n + i] - 4.0 * uc
            lap_v = u[N + (j - 1) * n + im] + u[N + (j - 1) * n + ip] + u[N + (jm - 1) * n + i] + u[N + (jp - 1) * n + i] - 4.0 * vc
            uvv = uc * vc * vc
            du[idx] = Du * lap_u - uvv + F * (1.0 - uc)
            du[N + idx] = Dv * lap_v + uvv - (F + k) * vc
        end
    end
    return nothing
end

function _wb_paint!(pix::Vector{UInt32}, tw::Int, th::Int, value_at::Function, cmap)::Nothing
    @inbounds for iy in 1:th
        for ix in 1:tw
            u = value_at(ix, iy)
            pix[(iy - 1) * tw + ix] = colormap_sample(cmap, u).argb
        end
    end
    return nothing
end

function wb_step_wave!(st::WbSimState, b::ShmBridge)::Float64
    freq = st.freq
    damping = st.damping
    amp = st.amp
    st.sim_t += 0.03
    sim_t = st.sim_t
    tw = Int(b.spec.tex_w)
    th = Int(b.spec.tex_h)
    slen = Int(b.spec.series_len)
    xs = shm_writer_xs(b)
    y1 = shm_writer_ys(b, 1)
    y2 = shm_writer_ys(b, 2)
    pix = shm_writer_texture(b).pixels
    energy = 0.0
    @inbounds for iy in 1:th
        ny = (Float64(iy - 1) / Float64(max(th - 1, 1))) * 2.0 - 1.0
        for ix in 1:tw
            nx = (Float64(ix - 1) / Float64(max(tw - 1, 1))) * 2.0 - 1.0
            r1 = sqrt((nx + 0.35)^2 + ny^2)
            r2 = sqrt((nx - 0.35)^2 + ny^2)
            v1 = sin(r1 * freq * 6.0 - sim_t * 3.0) * exp(-damping * r1 * 4.0)
            v2 = cos(r2 * freq * 5.0 - sim_t * 2.4) * exp(-damping * r2 * 4.0)
            val = amp * 0.5 * (v1 + v2)
            energy += val * val
            u = Float32(clamp(0.5 + 0.5 * val, 0.0, 1.0))
            pix[(iy - 1) * tw + ix] = colormap_sample(CMAP_VIRIDIS, u).argb
        end
    end
    @inbounds for i in 1:slen
        xnorm = Float64(i - 1) / Float64(max(slen - 1, 1))
        xs[i] = xnorm * 2.0 - 1.0
        r1 = sqrt((xs[i] + 0.35)^2)
        r2 = sqrt((xs[i] - 0.35)^2)
        y1[i] = amp * sin(r1 * freq * 6.0 - sim_t * 3.0) * exp(-damping * r1 * 4.0)
        y2[i] = amp * cos(r2 * freq * 5.0 - sim_t * 2.4) * exp(-damping * r2 * 4.0)
    end
    return energy / Float64(max(tw * th, 1))
end

function _wb_ensure_trail!(st::WbSimState, n::Int)::Nothing
    length(st.trail_x) == n && return nothing
    resize!(st.trail_x, n)
    resize!(st.trail_y, n)
    resize!(st.trail_z, n)
    fill!(st.trail_x, 0.0)
    fill!(st.trail_y, 0.0)
    fill!(st.trail_z, 0.0)
    st.trail_n = 0
    return nothing
end

function _wb_trail_push!(st::WbSimState, x::Float64, y::Float64, z::Float64)::Nothing
    n = length(st.trail_x)
    n == 0 && return nothing
    if st.trail_n < n
        st.trail_n += 1
        st.trail_x[st.trail_n] = x
        st.trail_y[st.trail_n] = y
        st.trail_z[st.trail_n] = z
        @inbounds for i in (st.trail_n + 1):n
            st.trail_x[i] = x
            st.trail_y[i] = y
            st.trail_z[i] = z
        end
        return nothing
    end
    @inbounds for i in 1:(n - 1)
        st.trail_x[i] = st.trail_x[i + 1]
        st.trail_y[i] = st.trail_y[i + 1]
        st.trail_z[i] = st.trail_z[i + 1]
    end
    st.trail_x[n] = x
    st.trail_y[n] = y
    st.trail_z[n] = z
    return nothing
end

function _wb_splat_xz!(dens::Vector{Float64}, tw::Int, th::Int, x::Float64, z::Float64)::Nothing
    fx = (x + 22.0) / 44.0
    fz = (z - 2.0) / 50.0
    ix = clamp(round(Int, fx * Float64(tw - 1)) + 1, 1, tw)
    iy = clamp(round(Int, (1.0 - fz) * Float64(th - 1)) + 1, 1, th)
    @inbounds for dj in -1:1, di in -1:1
        x2 = ix + di
        y2 = iy + dj
        (x2 < 1 || x2 > tw || y2 < 1 || y2 > th) && continue
        dens[(y2 - 1) * tw + x2] += (di == 0 && dj == 0) ? 1.0 : 0.4
    end
    return nothing
end

function wb_de_solver(de, rk, name::Symbol)
    if rk !== nothing && isdefined(rk, name)
        return getproperty(rk, name)
    end
    if de !== nothing && isdefined(de, name)
        return getproperty(de, name)
    end
    throw(UndefVarError(name))
end

function wb_ensure_lorenz!(st::WbSimState)::Bool
    st.lz_ready && st.lz_integ !== nothing && return true
    de = st.de_mod
    de === nothing && return false
    st.lz_p[1] = st.freq
    st.lz_p[2] = st.damping
    st.lz_p[3] = st.amp
    u0 = [1.0, 1.0, 1.0]
    prob = de.ODEProblem(wb_lorenz_rhs!, u0, (0.0, 1.0e9), st.lz_p)
    alg = wb_de_solver(de, st.rk_mod, :RK4)
    st.lz_integ = de.init(prob, alg(); dt = 0.01, adaptive = false, save_everystep = false, save_on = false)
    st.lz_ready = true
    st.trail_n = 0
    return true
end

function wb_step_lorenz!(st::WbSimState, b::ShmBridge)::Float64
    try
        return _wb_step_lorenz!(st, b)
    catch e
        st.lz_ready = false
        st.lz_integ = nothing
        shm_push_log!(b, "Lorenz error: " * _wb_err_snip(e))
        return NaN
    end
end

function _wb_err_snip(e)::String
    buf = IOBuffer()
    showerror(buf, e)
    s = String(take!(buf))
    return length(s) <= 160 ? s : first(s, 160)
end

function _wb_lorenz_take!(st::WbSimState, b::ShmBridge, de, integ, tw::Int, th::Int, nsteps::Int, trail::Bool)::Bool
    for i in 1:nsteps
        de.step!(integ)
        x = integ.u[1]
        y = integ.u[2]
        z = integ.u[3]
        if !(isfinite(x) && isfinite(y) && isfinite(z))
            st.lz_ready = false
            st.lz_integ = nothing
            return false
        end
        _wb_splat_xz!(st.dens, tw, th, x, z)
        trail && _wb_trail_push!(st, x, y, z)
        i % 2000 == 0 && shm_worker_heartbeat!(b, SHM_STATUS_READY)
    end
    return true
end

function _wb_step_lorenz!(st::WbSimState, b::ShmBridge)::Float64
    wb_ensure_lorenz!(st) || return NaN
    de = st.de_mod
    integ = st.lz_integ
    tw = Int(b.spec.tex_w)
    th = Int(b.spec.tex_h)
    slen = Int(b.spec.series_len)
    if length(st.dens) != tw * th
        st.dens = zeros(Float64, tw * th)
    end
    _wb_ensure_trail!(st, slen)
    if !st.lz_burned
        warm = max(WB_LORENZ_BURN - slen, 0)
        _wb_lorenz_take!(st, b, de, integ, tw, th, warm, false) || return NaN
        _wb_lorenz_take!(st, b, de, integ, tw, th, slen, true) || return NaN
        st.lz_burned = true
    else
        @inbounds for i in eachindex(st.dens)
            st.dens[i] *= 0.998
        end
        _wb_lorenz_take!(st, b, de, integ, tw, th, 2, true) || return NaN
    end
    st.sim_t = Float64(integ.t)
    xs = shm_writer_xs(b)
    y1 = shm_writer_ys(b, 1)
    y2 = shm_writer_ys(b, 2)
    @inbounds for i in 1:slen
        xs[i] = st.trail_x[i]
        y1[i] = st.trail_z[i]
        y2[i] = st.trail_y[i]
    end
    pix = shm_writer_texture(b).pixels
    dens = st.dens
    @inbounds for iy in 1:th
        for ix in 1:tw
            v = dens[(iy - 1) * tw + ix]
            u = Float32(clamp(log1p(v) / log1p(18.0), 0.0, 1.0))
            pix[(iy - 1) * tw + ix] = colormap_sample(CMAP_INFERNO, u).argb
        end
    end
    x = integ.u[1]
    y = integ.u[2]
    z = integ.u[3]
    return abs(x) + abs(y) + abs(z)
end

function _wb_gs_seed!(u0::Vector{Float64}, n::Int)::Nothing
    N = n * n
    half = max(n ÷ 9, 2)
    c = n ÷ 2
    @inbounds for j in 1:n, i in 1:n
        idx = (j - 1) * n + i
        u = 1.0
        v = 0.0
        if abs(i - c) <= half && abs(j - c) <= half
            u = 0.50
            v = 0.25
        end
        u += 0.02 * sin(0.65 * Float64(i)) * cos(0.41 * Float64(j))
        u0[idx] = u
        u0[N + idx] = v
    end
    return nothing
end

function wb_ensure_gs!(st::WbSimState, n::Int)::Bool
    st.gs_ready && st.gs_integ !== nothing && st.gs_n == n && return true
    de = st.de_mod
    de === nothing && return false
    N = n * n
    u0 = Vector{Float64}(undef, 2 * N)
    _wb_gs_seed!(u0, n)
    st.gs_p[1] = Float64(n)
    st.gs_p[2] = st.amp
    st.gs_p[3] = 0.5 * st.amp
    st.gs_p[4] = st.freq
    st.gs_p[5] = st.damping
    prob = de.ODEProblem(wb_gs_rhs!, u0, (0.0, 1.0e12), st.gs_p)
    alg = wb_de_solver(de, st.rk_mod, :Euler)
    st.gs_integ = de.init(prob, alg(); dt = 1.0, adaptive = false, save_everystep = false, save_on = false)
    st.gs_n = n
    st.gs_ready = true
    return true
end

function wb_step_gs!(st::WbSimState, b::ShmBridge)::Float64
    try
        return _wb_step_gs!(st, b)
    catch e
        st.gs_ready = false
        st.gs_integ = nothing
        shm_push_log!(b, "Gray-Scott error: " * _wb_err_snip(e))
        return NaN
    end
end

function _wb_step_gs!(st::WbSimState, b::ShmBridge)::Float64
    tw = Int(b.spec.tex_w)
    th = Int(b.spec.tex_h)
    n = clamp(min(tw, th), 8, 64)
    wb_ensure_gs!(st, n) || return NaN
    de = st.de_mod
    integ = st.gs_integ
    if !st.gs_burned
        for i in 1:WB_GS_BURN
            de.step!(integ)
            i % 2000 == 0 && shm_worker_heartbeat!(b, SHM_STATUS_READY)
        end
        if !all(isfinite, integ.u)
            st.gs_ready = false
            st.gs_integ = nothing
            return NaN
        end
        st.gs_burned = true
    end
    for _ in 1:10
        de.step!(integ)
    end
    u = integ.u
    if !all(isfinite, u)
        st.gs_ready = false
        st.gs_integ = nothing
        return NaN
    end
    st.sim_t = Float64(integ.t)
    N = n * n
    pix = shm_writer_texture(b).pixels
    @inbounds for iy in 1:th
        j = clamp(1 + (iy - 1) * n ÷ max(th, 1), 1, n)
        for ix in 1:tw
            i = clamp(1 + (ix - 1) * n ÷ max(tw, 1), 1, n)
            v = u[N + (j - 1) * n + i]
            t = Float32(clamp(v / 0.35, 0.0, 1.0))
            pix[(iy - 1) * tw + ix] = colormap_sample(CMAP_PLASMA, t).argb
        end
    end
    slen = Int(b.spec.series_len)
    xs = shm_writer_xs(b)
    y1 = shm_writer_ys(b, 1)
    y2 = shm_writer_ys(b, 2)
    row = max(n ÷ 2, 1)
    mean_v = 0.0
    @inbounds for i in 1:slen
        col = clamp(1 + (i - 1) * (n - 1) ÷ max(slen - 1, 1), 1, n)
        idx = (row - 1) * n + col
        xs[i] = (Float64(i - 1) / Float64(max(slen - 1, 1))) * 2.0 - 1.0
        y1[i] = u[idx]
        y2[i] = u[N + idx]
        mean_v += y2[i]
    end
    return mean_v / Float64(max(slen, 1))
end

function _wb_fill_tone!(sig::Vector{Float64}, t0::Float64, tone::Float64, ratio::Float64, chirp::Float64)::Nothing
    n = length(sig)
    sr = 256.0
    @inbounds for i in 1:n
        tt = t0 + Float64(i - 1) / sr
        wobble = tone * (1.35 + 0.55 * sin((0.15 + chirp) * tt))
        sig[i] = sin(2π * tone * tt) + 0.70 * sin(2π * tone * ratio * tt) + 0.45 * sin(2π * wobble * tt)
    end
    return nothing
end

function wb_ensure_fft!(st::WbSimState, nfft::Int)::Bool
    st.fft_ready && st.fft_plan !== nothing && length(st.fft_sig) == nfft && return true
    ff = st.fftw_mod
    ff === nothing && return false
    sig = zeros(Float64, nfft)
    st.fft_sig = sig
    st.fft_spec = Vector{ComplexF64}(undef, nfft ÷ 2 + 1)
    st.fft_plan = ff.plan_rfft(sig; flags = ff.ESTIMATE)
    st.fft_ready = true
    st.fft_row = 0
    empty!(st.fft_hist)
    return true
end

function wb_step_spectrum!(st::WbSimState, b::ShmBridge)::Float64
    try
        return _wb_step_spectrum!(st, b)
    catch e
        st.fft_ready = false
        st.fft_plan = nothing
        shm_push_log!(b, "Spectrum error: " * _wb_err_snip(e))
        return NaN
    end
end

function _wb_step_spectrum!(st::WbSimState, b::ShmBridge)::Float64
    tw = Int(b.spec.tex_w)
    th = Int(b.spec.tex_h)
    slen = Int(b.spec.series_len)
    nfft = slen >= 32 ? slen : 64
    wb_ensure_fft!(st, nfft) || return NaN
    st.tone_t += 0.08
    st.sim_t = st.tone_t
    _wb_fill_tone!(st.fft_sig, st.tone_t, st.freq, st.damping, st.amp)
    LinearAlgebra.mul!(st.fft_spec, st.fft_plan, st.fft_sig)
    spec = st.fft_spec
    nb = length(spec)
    if length(st.fft_hist) != tw * th
        st.fft_hist = fill(-6.0, tw * th)
        st.fft_row = 0
    end
    if length(st.fft_peak) != slen
        st.fft_peak = fill(-160.0, slen)
    end
    st.fft_row = st.fft_row >= th ? 1 : (st.fft_row + 1)
    row = st.fft_row
    hist = st.fft_hist
    @inbounds for ix in 1:tw
        bin = clamp(1 + (ix - 1) * (nb - 1) ÷ max(tw - 1, 1), 1, nb)
        db = log10(abs(spec[bin]) + 1.0e-8)
        hist[(row - 1) * tw + ix] = db
    end
    pix = shm_writer_texture(b).pixels
    @inbounds for iy in 1:th
        src = row - (th - iy)
        while src < 1
            src += th
        end
        for ix in 1:tw
            db = hist[(src - 1) * tw + ix]
            u = Float32(clamp((db + 2.5) / 5.5, 0.0, 1.0))
            pix[(iy - 1) * tw + ix] = colormap_sample(CMAP_INFERNO, u).argb
        end
    end
    xs = shm_writer_xs(b)
    y1 = shm_writer_ys(b, 1)
    y2 = shm_writer_ys(b, 2)
    peak = 0.0
    @inbounds for i in 1:slen
        bin = clamp(1 + (i - 1) * (nb - 1) ÷ max(slen - 1, 1), 1, nb)
        db = 20.0 * log10(abs(spec[bin]) + 1.0e-8)
        xs[i] = Float64(i - 1) / Float64(max(slen - 1, 1))
        y1[i] = db
        held = max(db, st.fft_peak[i] - 0.35)
        st.fft_peak[i] = held
        y2[i] = held
        abs(spec[bin]) > peak && (peak = abs(spec[bin]))
    end
    return peak
end

function wb_step_active!(st::WbSimState, b::ShmBridge)::Float64
    energy = NaN
    if st.sim == WB_SIM_LORENZ
        energy = wb_step_lorenz!(st, b)
    elseif st.sim == WB_SIM_GS
        energy = wb_step_gs!(st, b)
    elseif st.sim == WB_SIM_SPECTRUM
        energy = wb_step_spectrum!(st, b)
    end
    if isfinite(energy)
        return energy
    end
    if st.sim != WB_SIM_WAVE
        shm_push_log!(b, "Sim " * wb_sim_name(st.sim) * " failed a step. Returning to the wave.")
        st.sim = WB_SIM_WAVE
        wb_apply_sim_defaults!(st, WB_SIM_WAVE)
    end
    return wb_step_wave!(st, b)
end

function wb_write_scalars!(b::ShmBridge, st::WbSimState, energy::Float64, hz::Float64, rss::Float64)::Nothing
    sc = shm_writer_scalars(b)
    @inbounds begin
        sc[1] = st.freq
        sc[2] = st.damping
        sc[3] = st.amp
        sc[4] = energy
        sc[5] = hz
        sc[6] = Float64(st.gc_count)
    end
    length(sc) >= 7 && (@inbounds sc[7] = rss)
    length(sc) >= 8 && (@inbounds sc[8] = Float64(st.sim))
    return nothing
end

function wb_dump_after(sim::Int32)::Int64
    sim == WB_SIM_LORENZ && return Int64(300)
    sim == WB_SIM_GS && return Int64(200)
    sim == WB_SIM_SPECTRUM && return Int64(128)
    return Int64(8)
end

function wb_maybe_dump!(st::WbSimState, b::ShmBridge, path::String)::Nothing
    isempty(path) && return nothing
    st.dumped && return nothing
    st.step_i < wb_dump_after(st.sim) && return nothing
    tex = shm_writer_texture(b)
    tw = Int(b.spec.tex_w)
    th = Int(b.spec.tex_h)
    if export_png(path, tex.pixels, tw, th)
        st.dumped = true
        shm_push_log!(b, "Wrote " * wb_sim_name(st.sim) * " heatmap to " * path)
    end
    return nothing
end

function _parse_worker_args(args::Vector{String})
    shm_name = ""
    max_steps = Int64(0)
    dump_path = ""
    parent_pid = Int32(0)
    for a in args
        if startswith(a, "--shm=")
            shm_name = String(SubString(a, 7))
        elseif startswith(a, "--max-steps=")
            v = tryparse(Int64, SubString(a, 13))
            v !== nothing && (max_steps = max(v, Int64(0)))
        elseif startswith(a, "--dump=")
            dump_path = String(SubString(a, 8))
        elseif startswith(a, "--parent-pid=")
            v = tryparse(Int32, SubString(a, 14))
            v !== nothing && (parent_pid = v)
        end
    end
    return (shm_name, max_steps, dump_path, parent_pid)
end

# `0` means unsupervised. Otherwise the host pid is checked every this many steps.
const WB_PARENT_CHECK_EVERY = Int64(32)

function wb_parent_expired(parent_pid::Int32, step_i::Int64)::Bool
    parent_pid > Int32(0) || return false
    step_i % WB_PARENT_CHECK_EVERY == Int64(0) || return false
    return !Strata._shm_pid_alive(parent_pid)
end

function run_shm_worker!(shm_name::String; max_steps::Int64 = Int64(0), dump_path::String = "", parent_pid::Int32 = Int32(0))::Cint
    isempty(shm_name) && error("--shm=<name> is required")
    b = shm_attach(shm_name)
    try
        shm_worker_heartbeat!(b, SHM_STATUS_READY)
        shm_push_log!(b, "Worker attached (pid=$(getpid()), parent=$(parent_pid), grid=$(b.spec.tex_w)x$(b.spec.tex_h))")
        st = wb_new_state()
        running = true
        t_last = time_ns()
        hz_est = 60.0
        statm_buf = zeros(UInt8, 64)
        worker_rss_mib = Float64(app_sample_rss_mib!(statm_buf))
        rss_acc = 0.0
        slen = Int(b.spec.series_len)
        # Counts loop turns, not published steps, so a paused worker still notices a dead host.
        parent_tick = Int64(0)

        while running
            if wb_parent_expired(parent_pid, parent_tick)
                shm_push_log!(b, "Parent pid $(parent_pid) is gone. Worker exiting.")
                running = false
                break
            end
            parent_tick += Int64(1)
            while true
                ok, cmd = shm_poll_cmd!(b)
                ok || break
                tag = wb_handle_cmd!(st, b, cmd; allow_load = true)
                if tag == :gc
                    st.gc_count += Int64(1)
                    shm_worker_heartbeat!(b, SHM_STATUS_BUSY_GC)
                    shm_push_log!(b, "Worker GC/heavy compute stall (500ms) — UI stays 60+ FPS!")
                    GC.gc(true)
                    Strata._shm_sleep_us(UInt32(500_000))
                    shm_worker_heartbeat!(b, SHM_STATUS_READY)
                    shm_push_log!(b, "Worker recovered from GC stall (#$(st.gc_count))")
                elseif tag == :shutdown
                    running = false
                    break
                end
            end
            running || break

            if !st.paused
                st.step_i += Int64(1)
                # `Base.require` of DifferentialEquations/FFTW defines methods in a
                # newer world age than this loop. `invokelatest` makes those methods
                # visible for the rest of the process, including every later step.
                energy = Base.invokelatest(wb_step_active!, st, b)
                t_now = time_ns()
                dt_s = max(Float64(t_now - t_last) * 1.0e-9, 1.0e-4)
                t_last = t_now
                hz_est = hz_est * 0.9 + (1.0 / dt_s) * 0.1
                rss_acc += dt_s
                if rss_acc >= 0.5
                    worker_rss_mib = Float64(app_sample_rss_mib!(statm_buf))
                    rss_acc = 0.0
                end
                wb_write_scalars!(b, st, energy, hz_est, worker_rss_mib)
                shm_writer_set_meta!(b, st.sim_t, st.step_i, Int32(slen), Int32(1))
                shm_publish!(b)
                wb_maybe_dump!(st, b, dump_path)
            end

            shm_worker_heartbeat!(b, SHM_STATUS_READY)
            if max_steps > Int64(0) && st.step_i >= max_steps
                running = false
                break
            end
            Strata._shm_sleep_us(UInt32(16_000))
        end
        shm_worker_heartbeat!(b, SHM_STATUS_STOPPED)
    finally
        shm_close!(b)
    end
    return Cint(0)
end

if abspath(PROGRAM_FILE) == @__FILE__
    name, msteps, dump, parent_pid = _parse_worker_args(ARGS)
    run_shm_worker!(name; max_steps = msteps, dump_path = dump, parent_pid = parent_pid)
end
