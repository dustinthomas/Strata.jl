using Test
using Strata

# Pkg.test sets JULIA_LOAD_PATH to the test env and drops stdlib. The stock
# worker imports LinearAlgebra, which stays out of the root project.
if !isdefined(@__MODULE__, :_wb_stdlib_env)
    _wb_stdlib_env(body::Function) = withenv("JULIA_LOAD_PATH" => nothing) do
        return body()
    end
end

@testset "Shm worker stays on the wave when low-order RK is missing" begin
    # No worker-env Manifest. A stub loads DifferentialEquations and refuses
    # OrdinaryDiffEqLowOrderRK, which is the only path that hits the rk guard.
    # STRATA_SHM_WORKER_SRC is set only for mutation runs.
    worker_src = get(ENV, "STRATA_SHM_WORKER_SRC", abspath(joinpath(@__DIR__, "..", "examples", "shm_worker.jl")))
    code = """
    include($(repr(worker_src)))
    module StubDE end
    # Same signatures as the worker so these replace the included methods.
    # An untyped method would not override `_wb_require_pkg!(::ShmBridge, ::String)`.
    function _wb_env_on_path!()::Bool
        return true
    end
    function _wb_require_pkg!(::ShmBridge, name::String)::Any
        return name == "DifferentialEquations" ? StubDE : nothing
    end
    function _wb_probe_missing_rk()
        load_false = false
        de_unset = false
        rk_unset = false
        select_wave = false
        log_has_hint = false
        script_error = ""
        try
            st = wb_new_state()
            spec = ShmSpec(; n_scalars = 8, n_series = 2, series_len = 32, tex_w = 8, tex_h = 8, log_cap_bytes = 8192, cmd_ring_cap = 8)
            host, bridge = shm_create_inmemory(spec)
            loaded = wb_load_de!(st, bridge)
            load_false = loaded == false
            # The package handle lives in de_mod. There is no st.de field.
            de_unset = st.de_mod === nothing
            rk_unset = st.rk_mod === nothing
            chosen = wb_select_sim!(st, bridge, WB_SIM_LORENZ)
            select_wave = chosen == WB_SIM_WAVE
            lb = LogBuffer(128)
            shm_drain_logs!(host, lb)
            hint = false
            for i in 1:log_line_count(lb)
                if occursin("examples/shm_worker_env", log_get_line(lb, i))
                    hint = true
                end
            end
            log_has_hint = hint
        catch e
            buf = IOBuffer()
            showerror(buf, e)
            script_error = String(take!(buf))
        end
        println("load_false=", load_false)
        println("de_unset=", de_unset)
        println("rk_unset=", rk_unset)
        println("select_wave=", select_wave)
        println("log_has_hint=", log_has_hint)
        isempty(script_error) || println("script_error=", script_error)
        return nothing
    end
    _wb_probe_missing_rk()
    """
    # Repo root, absolute. Pkg.test runs this file with cwd test/, so `--project=.`
    # would be the Test-only project and `using Strata` would fail in the child.
    cmd = `$(Base.julia_cmd()) --startup-file=no --project=$(abspath(joinpath(@__DIR__, ".."))) -e $code`
    out = IOBuffer()
    err = IOBuffer()
    # Child includes the stock worker, which imports LinearAlgebra from stdlib.
    p = _wb_stdlib_env() do
        run(pipeline(ignorestatus(cmd); stdout=out, stderr=err))
    end
    s = String(take!(out))
    se = String(take!(err))
    @info "shm worker missing low-order RK" stdout=s stderr=se
    @test success(p)
    @test occursin("load_false=true", s)
    @test occursin("de_unset=true", s)
    @test occursin("rk_unset=true", s)
    @test occursin("select_wave=true", s)
    @test occursin("log_has_hint=true", s)
    @test !occursin("script_error=", s)
end

@testset "Shm worker solvers step on the instantiated env" begin
    env = abspath(joinpath(@__DIR__, "..", "examples", "shm_worker_env"))
    manifest = joinpath(env, "Manifest.toml")
    if !isfile(manifest)
        @test_skip "examples/shm_worker_env is not instantiated"
    elseif !occursin("OrdinaryDiffEqLowOrderRK", read(manifest, String))
        @test_skip "examples/shm_worker_env Manifest has no OrdinaryDiffEqLowOrderRK; instantiate the env"
    else
        # STRATA_SHM_WORKER_SRC is set only for mutation runs.
        # The scratch worker must sit beside shm_worker_env so wb_load_de! finds the Manifest.
        worker_src = get(ENV, "STRATA_SHM_WORKER_SRC", abspath(joinpath(@__DIR__, "..", "examples", "shm_worker.jl")))
        code = """
        include($(repr(worker_src)))
        using OrdinaryDiffEqLowOrderRK
        function _wb_probe_solvers()
            rk_mod_ok = false
            lorenz_steps_ok = false
            gs_steps_ok = false
            lorenz_alg_ok = false
            gs_alg_ok = false
            log_clean = false
            script_error = ""
            try
                st = wb_new_state()
                if st.de_mod !== nothing || st.rk_mod !== nothing
                    script_error = "mods were preset"
                else
                    spec = ShmSpec(; n_scalars = 8, n_series = 2, series_len = 32, tex_w = 8, tex_h = 8, log_cap_bytes = 8192, cmd_ring_cap = 8)
                    host, bridge = shm_create_inmemory(spec)
                    sel = wb_select_sim!(st, bridge, WB_SIM_LORENZ)
                    rk_mod_ok = sel == WB_SIM_LORENZ && st.rk_mod === OrdinaryDiffEqLowOrderRK
                    if rk_mod_ok
                        lok = true
                        for _ in 1:2
                            energy = Base.invokelatest(wb_step_active!, st, bridge)
                            lok = lok && isfinite(energy) && st.sim == WB_SIM_LORENZ
                        end
                        lok = lok && st.lz_integ !== nothing && all(isfinite, st.lz_integ.u)
                        lorenz_steps_ok = lok
                        lorenz_alg_ok = st.lz_integ !== nothing && st.lz_integ.alg isa OrdinaryDiffEqLowOrderRK.RK4
                        selg = wb_select_sim!(st, bridge, WB_SIM_GS)
                        if selg == WB_SIM_GS
                            gok = true
                            for _ in 1:2
                                energy = Base.invokelatest(wb_step_active!, st, bridge)
                                gok = gok && isfinite(energy) && st.sim == WB_SIM_GS
                            end
                            gok = gok && st.gs_integ !== nothing && all(isfinite, st.gs_integ.u)
                            gs_steps_ok = gok
                            gs_alg_ok = st.gs_integ !== nothing && st.gs_integ.alg isa OrdinaryDiffEqLowOrderRK.Euler
                        end
                        lb = LogBuffer(128)
                        shm_drain_logs!(host, lb)
                        log_clean = true
                        for i in 1:log_line_count(lb)
                            line = log_get_line(lb, i)
                            if occursin("error:", line) || occursin("failed a step", line)
                                log_clean = false
                            end
                        end
                    end
                    if st.de_mod !== nothing
                        println("de-version ", pkgversion(st.de_mod))
                    end
                    if st.rk_mod !== nothing
                        println("low-version ", pkgversion(st.rk_mod))
                    end
                end
            catch e
                buf = IOBuffer()
                showerror(buf, e)
                script_error = String(take!(buf))
            end
            println("rk_mod_ok=", rk_mod_ok)
            println("lorenz_steps_ok=", lorenz_steps_ok)
            println("gs_steps_ok=", gs_steps_ok)
            println("lorenz_alg_ok=", lorenz_alg_ok)
            println("gs_alg_ok=", gs_alg_ok)
            println("log_clean=", log_clean)
            isempty(script_error) || println("script_error=", script_error)
            return nothing
        end
        _wb_probe_solvers()
        """
        cmd = `$(Base.julia_cmd()) --startup-file=no --project=$env -e $code`
        out = IOBuffer()
        err = IOBuffer()
        # Child includes the stock worker, which imports LinearAlgebra from stdlib.
        p = _wb_stdlib_env() do
            run(pipeline(ignorestatus(cmd); stdout=out, stderr=err))
        end
        s = String(take!(out))
        se = String(take!(err))
        @info "shm worker solver subprocess" stdout=s stderr=se
        @test success(p)
        @test occursin("rk_mod_ok=true", s)
        @test occursin("lorenz_steps_ok=true", s)
        @test occursin("gs_steps_ok=true", s)
        @test occursin("lorenz_alg_ok=true", s)
        @test occursin("gs_alg_ok=true", s)
        @test occursin("log_clean=true", s)
        @test !occursin("script_error=", s)
    end
end
