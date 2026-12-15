using Test

const _STRATA_LIVE_INNER = get(ENV, "STRATA_LIVE_EDIT_INNER", "") == "1"

# Flushed on both streams. A redirected stdout is block-buffered, so a child
# that hangs leaves an empty log unless each phase is flushed immediately.
function _live_mark!(phase::AbstractString)::Nothing
    line = "live_phase " * string(round(time(); digits = 3)) * " " * phase
    println(stdout, line)
    flush(stdout)
    println(stderr, line)
    flush(stderr)
    return nothing
end

function _live_path_head()::String
    raw = get(ENV, "PATH", get(ENV, "Path", ""))
    sep = Sys.iswindows() ? ';' : ':'
    parts = split(raw, sep; keepempty = false)
    n = min(3, length(parts))
    return n == 0 ? "" : join(@view(parts[1:n]), sep)
end

if _STRATA_LIVE_INNER
    _live_mark!("child_start")
    active = something(Base.active_project(), "")
    _live_mark!("env depot=" * get(ENV, "JULIA_DEPOT_PATH", "") *
                " project=" * get(ENV, "JULIA_PROJECT", "") *
                " active=" * active *
                " load_path=" * get(ENV, "JULIA_LOAD_PATH", "") *
                " path_head=" * _live_path_head())
    _live_mark!("before_using_revise")
end

function _load_revise!()::Bool
    try
        Base.require(Base.PkgId(Base.UUID("295af30f-e4ad-537b-8983-00126c2a3abe"), "Revise"))
        return true
    catch
        return false
    end
end

# Child: load Revise before Strata so the extension method is present on import.
# Parent: this short-circuits, so the main Pkg.test process never loads Revise.
const _REVISE_EARLY = _STRATA_LIVE_INNER && _load_revise!()

if _STRATA_LIVE_INNER
    _live_mark!("after_using_revise loaded=" * string(_REVISE_EARLY))
    _live_mark!("before_precompile")
    try
        import Pkg
        Pkg.precompile()
        _live_mark!("after_precompile")
    catch e
        _live_mark!("precompile_error " * sprint(showerror, e))
        rethrow()
    end
end

using Strata

if _STRATA_LIVE_INNER
    _live_mark!("after_using_strata")
end

module LiveEditProbe139
    swatch() = 0xFFFF0000
    boom() = nothing
end

function _live_center_px(fb::Framebuffer)::UInt32
    x = Int(fb.width) ÷ 2
    y = Int(fb.height) ÷ 2
    return fb.pixels[y * Int(fb.width) + x + 1]
end

function _live_nsubs(hay::String, needle::String)::Int
    n = 0
    i = firstindex(hay)
    while true
        r = findnext(needle, hay, i)
        r === nothing && return n
        n += 1
        i = nextind(hay, last(r))
    end
end

function _live_cfg(; headless::Bool = true, frames::Int = 4, idle_wait::Bool = false)::AppConfig
    return AppConfig(;
        title = "Strata Live",
        width = 64,
        height = 48,
        backend = BACKEND_CPU,
        vsync = false,
        idle_wait = idle_wait,
        headless = headless,
        frames = frames,
    )
end

# Includet live loops stop at this many frames. A loop that never yields
# hits the cap and fails the frame assert instead of hanging.
_live_frame_cap()::Int = 200_000

function _live_open_capped(render_fn, cap::Int)
    return run_live!(nothing, render_fn; config = _live_cfg(; frames = cap))
end

function _live_includet_handle(render_fn)
    return _live_open_capped(render_fn, _live_frame_cap())
end

function _live_pump!(h::LiveHandle, nframes::Int)::Nothing
    target = h.frame[] + nframes
    spins = 0
    while h.frame[] < target && spins < 1_000_000
        yield()
        spins += 1
    end
    @test h.frame[] >= target
    return nothing
end

# Hang bound for a live task. Not a speed limit: a task that does not finish
# fails the assert and is stopped, so the child exits before the parent kill.
const _LIVE_TASK_WAIT_S = 30.0

# After the first frame has compiled, a cap-3 loop must finish inside this
# bound. `typemax` would wait out the task and hide a loop that ignores the cap.
const _LIVE_CAP_STOP_S = 2.0

function _live_cap_stop_expired(elapsed_s::Float64)::Bool
    return elapsed_s >= _LIVE_CAP_STOP_S
end

# `launch_s` is when the wait was asked for. `frame1_s` is the first frame.
# A frame that has not happened is any `frame1_s` before `launch_s`.
# The bound starts at the frame, so a long compile before it is not a stop.
function _live_cap_stop_due(launch_s::Float64, frame1_s::Float64, now_s::Float64)::Bool
    frame1_s >= launch_s || return false
    return _live_cap_stop_expired(now_s - frame1_s)
end

function _live_stop_after_first_frame!(h::LiveHandle)::Bool
    launch_s = time()
    saw_frame = timedwait(() -> h.frame[] >= 1, 30.0; pollint = 0.01) === :ok
    frame1_s = time()
    saw_frame && _live_mark!("first_frame")
    # No frame: the bound has not started, so this is not a finished cap run.
    saw_frame || return false
    # The helper is the wait. `now_s` is read each poll, so the 2s bound
    # starts at the first frame rather than at launch.
    while !istaskdone(h.task)
        now_s = time()
        _live_cap_stop_due(launch_s, frame1_s, now_s) && return false
        sleep(0.01)
    end
    return true
end

function _live_await!(h::LiveHandle; timeout_s::Float64 = _LIVE_TASK_WAIT_S)::Bool
    done = timedwait(() -> istaskdone(h.task), timeout_s; pollint = 0.05) === :ok
    done || stop_live!(h)
    return done
end

# A task that yields until `stop_live!` asks it to exit. `cleaned` flips then.
function _live_stuck_handle()::LiveHandle
    h = LiveHandle(AppMetrics())
    h.cleaned[] = false
    stop = h.stop
    cleaned = h.cleaned
    h.task = @async begin
        while !stop[]
            yield()
        end
        cleaned[] = true
        nothing
    end
    return h
end

# `@` and `@stdlib`, joined with the host path-list separator (`;` on Windows).
_live_load_path()::String = join(["@", "@stdlib"], Sys.iswindows() ? ';' : ':')

# `setenv(cmd, pair)` replaces the process environment. `addenv` keeps PATH
# and, on Windows, SYSTEMROOT, and only overrides the load path.
function _live_app_cmd(cmd::Cmd)::Cmd
    return addenv(cmd, "JULIA_LOAD_PATH" => _live_load_path())
end

# One launch path for the headless apps and the load-path probe.
function _live_run_cmd(cmd::Cmd)::Tuple{Base.Process, String}
    p, exited, out_txt, err_txt = _live_run_captured(_live_app_cmd(cmd); timeout_s = 180.0)
    txt = _live_combine_streams(out_txt, err_txt)
    if !exited
        txt = isempty(txt) ? "[live_run_cmd timed out after 180.0s]" : txt * "\n[live_run_cmd timed out after 180.0s]"
    end
    return (p, txt)
end

# Copy a child pipe to disk as bytes arrive. `write` to a file is buffered, so
# each chunk is flushed: a kill at the parent deadline still leaves the tail.
function _live_copy_pipe!(pipe::Pipe, path::String)::Nothing
    # `eof` blocks until bytes arrive or the child closes the pipe. Flush each
    # chunk so the file holds the last marker even if the parent then kills it.
    reader = pipe.out
    open(path, "w") do io
        try
            while !eof(reader)
                bytes = readavailable(reader)
                isempty(bytes) && continue
                write(io, bytes)
                flush(io)
            end
        catch e
            println(io, "live_phase ", round(time(); digits = 3), " drain_error ", sprint(showerror, e))
            flush(io)
            rethrow()
        end
    end
    return nothing
end

# stdin is `devnull` so the child cannot block on an inherited console handle.
# stdout and stderr are separate pipes, read at the same time. One shared file
# opened twice (`O_TRUNC`) drops output on Windows, and an unread pipe fills
# and stalls the child. The 600s deadline stays in the caller.
function _live_open_captured(cmd::Cmd, out_path::String, err_path::String)
    out_pipe = Pipe()
    err_pipe = Pipe()
    cmd_run = Sys.isunix() ? Cmd(cmd; detach = true) : cmd
    p = run(pipeline(ignorestatus(cmd_run), stdin = devnull, stdout = out_pipe, stderr = err_pipe); wait = false)
    close(out_pipe.in)
    close(err_pipe.in)
    out_task = @async _live_copy_pipe!(out_pipe, out_path)
    err_task = @async _live_copy_pipe!(err_pipe, err_path)
    return (p, out_task, err_task)
end

function _live_combine_streams(out_txt::AbstractString, err_txt::AbstractString)::String
    if isempty(out_txt)
        return String(err_txt)
    elseif isempty(err_txt)
        return String(out_txt)
    else
        return endswith(out_txt, '\n') ? (out_txt * err_txt) : (out_txt * "\n" * err_txt)
    end
end

function _live_kill_proc_tree!(p, pid::Int)::Nothing
    if Sys.iswindows()
        if pid > 0
            try
                run(pipeline(ignorestatus(`taskkill /F /T /PID $pid`); stdin = devnull, stdout = devnull, stderr = devnull); wait = true)
            catch
            end
        end
        try
            kill(p, Base.SIGKILL)
        catch
        end
    else
        if pid > 1
            try
                ccall(:kill, Cint, (Cint, Cint), -pid, 9)
            catch
            end
        end
        try
            kill(p, Base.SIGKILL)
        catch
        end
    end
    return nothing
end

function _live_wait_or_kill!(p, timeout_s::Float64; pollint::Float64 = 0.05, reap_s::Float64 = 15.0)::Bool
    pid = try
        Int(getpid(p))
    catch
        0
    end
    exited = timedwait(() -> !process_running(p), timeout_s; pollint = pollint) === :ok
    if !exited
        _live_kill_proc_tree!(p, pid)
        timedwait(() -> !process_running(p), reap_s; pollint = 0.05)
    end
    return exited
end

function _live_run_captured(cmd::Cmd; timeout_s::Float64 = 180.0, pollint::Float64 = 0.05)
    mktempdir() do td
        out_path = joinpath(td, "out.txt")
        err_path = joinpath(td, "err.txt")
        p, out_task, err_task = _live_open_captured(cmd, out_path, err_path)
        exited = _live_wait_or_kill!(p, timeout_s; pollint = pollint)
        timedwait(() -> istaskdone(out_task) && istaskdone(err_task), 10.0)
        out_txt = isfile(out_path) ? read(out_path, String) : ""
        err_txt = isfile(err_path) ? read(err_path, String) : ""
        return (p, exited, out_txt, err_txt)
    end
end

function _live_last_phase(txt::AbstractString)::String
    last = "(none)"
    for line in eachline(IOBuffer(txt))
        occursin("live_phase ", line) && (last = line)
    end
    return last
end

function _live_tail(txt::AbstractString, n::Int = 40)::String
    lines = split(txt, '\n'; keepempty = true)
    start = max(1, length(lines) - n + 1)
    return join(lines[start:end], '\n')
end

# Cache and temp dirs for the Revise e2e child. JULIA_DEPOT_PATH stays the
# parent's depot list so instantiate can see the installed Revise.
function _live_child_env(scratch::String)::Vector{Pair{String,String}}
    sep = Sys.iswindows() ? ';' : ':'
    env = Pair{String,String}[
        "XDG_CACHE_HOME" => scratch,
        "HOME" => scratch,
        "TMPDIR" => scratch,
        "TEMP" => scratch,
        "TMP" => scratch,
        "JULIA_DEPOT_PATH" => join(DEPOT_PATH, sep),
        "JULIA_LOAD_PATH" => _live_load_path(),
    ]
    if Sys.iswindows()
        push!(env, "LOCALAPPDATA" => scratch, "USERPROFILE" => scratch)
    end
    return env
end

# True only when `msg` is Pkg's own text that Revise cannot be resolved or loaded.
# `ProcessFailedException` does not carry that text; it only names the command.
function _revise_genuinely_unavailable(msg::AbstractString)::Bool
    # Match per line, on Pkg's own wording that names Revise as the package
    # that failed. A `+ Revise` status line or a depot path elsewhere in the
    # log must not turn an unrelated failure into a skip.
    for line in eachline(IOBuffer(msg))
        (occursin(r"^\s*\* Revise \(not found in project, manifest or registry\)", line) ||
         occursin(r"Unsatisfiable requirements detected for package Revise \[", line) ||
         occursin(r"expected package `Revise \[[0-9a-f]{8}", line) ||
         occursin(r"package `Revise \[[0-9a-f-]+\]` not found in the manifest", line)) && return true
    end
    return false
end

# `:skip` only for a trimmed image, or Windows when the child stderr shows
# Revise itself cannot be resolved. Every other setup failure is `:fail`.
function _live_child_setup_action(err, stderr_txt::AbstractString; windows::Bool, trim::Bool)::Symbol
    err isa Exception || return :fail
    if trim
        return :skip
    end
    if windows && _revise_genuinely_unavailable(stderr_txt)
        return :skip
    end
    return :fail
end

# Window-close decision. `:fail` is a failed assert on Linux when SDL cannot
# open a window and `STRATA_TEST_NO_WINDOW` is not set. Other platforms skip.
function _live_window_action(os::Symbol, sdl_ok::Bool, opt_out::Bool)::Symbol
    sdl_ok && return :run
    if os === :linux && !opt_out
        return :fail
    end
    return :skip
end

_live_host_os()::Symbol = Sys.islinux() ? :linux : Sys.iswindows() ? :windows : :macos

# Call-site wiring for the two decisions above, asserted in the meta-tests:
# the host OS, `STRATA_TEST_NO_WINDOW`, the setup log text, `Sys.iswindows()`.
function _live_window_action_here(sdl_ok::Bool)::Symbol
    return _live_window_action(_live_host_os(), sdl_ok, get(ENV, "STRATA_TEST_NO_WINDOW", "") == "1")
end
function _live_child_setup_action_here(err, setup_log::AbstractString)::Symbol
    setup_txt = isfile(setup_log) ? read(setup_log, String) : ""
    return _live_child_setup_action(err, setup_txt; windows = Sys.iswindows(),
                                    trim = Base.JLOptions().trim != 0)
end

# Run a Julia child that exits 1 after writing `stderr_text`. Returns the
# `ProcessFailedException` and the captured stderr (not `showerror`).
function _live_capture_failed_process(stderr_text::String)::Tuple{Any,String}
    mktempdir() do td
        script = joinpath(td, "fail.jl")
        out_path = joinpath(td, "stdout.txt")
        err_path = joinpath(td, "stderr.txt")
        # The failure text lives in the script, not on the command line, so
        # `showerror` of ProcessFailedException does not contain it.
        write(script, "println(stderr, $(repr(stderr_text)))\nexit(1)\n")
        cmd = `$(Base.julia_cmd()) --startup-file=no $(script)`
        p, out_task, err_task = _live_open_captured(cmd, out_path, err_path)
        exited = _live_wait_or_kill!(p, 60.0; pollint = 0.05)
        timedwait(() -> istaskdone(out_task) && istaskdone(err_task), 10.0)
        err_txt = isfile(err_path) ? read(err_path, String) : ""
        err = (exited && success(p)) ? nothing : ProcessFailedException(Base.Process[p])
        return (err, err_txt)
    end
end

# A child that exits non-zero, skips, or omits the e2e marker is a failure.
function _live_child_outcome(exitcode::Int, output::AbstractString)::Symbol
    if exitcode == 0 && occursin("revise_e2e_ran=1", output) && !occursin("revise_load_skipped", output)
        return :pass
    end
    return :fail
end

# The first `length(argtypes)` SSA values after the calling-convention
# QuoteNode are the ccall arguments. Later SSA values are GC roots.
# A missing or reshaped foreigncall yields an empty list, so `@test ==`
# is a Test Failed rather than an error.
function _live_trace_origin(ci, v, seen::Set{Int})
    if v isa Core.SlotNumber
        id = v.id
        return 1 <= id <= length(ci.slotnames) ? ci.slotnames[id] : nothing
    elseif v isa Core.SSAValue
        v.id in seen && return nothing
        push!(seen, v.id)
        1 <= v.id <= length(ci.code) || return nothing
        return _live_trace_origin(ci, ci.code[v.id], seen)
    elseif v isa String || v isa Symbol
        return v
    elseif v isa QuoteNode
        return _live_trace_origin(ci, v.value, seen)
    elseif v isa Expr && (v.head === :call || v.head === :(=)) && !isempty(v.args)
        return _live_trace_origin(ci, v.args[end], seen)
    end
    return nothing
end

function _live_foreign_args(ci, sym::Symbol)
    try
        ci isa Core.CodeInfo || return Vector{Any}[]
        found = Vector{Any}[]
        for ex in ci.code
            fc = ex isa Expr && ex.head === :(=) && length(ex.args) >= 2 ? ex.args[2] : ex
            fc isa Expr && fc.head === :foreigncall && length(fc.args) >= 3 || continue
            # Julia 1.12 lowers ccall((:sym, lib), ...) to Expr(:call, Core.tuple, QuoteNode(:sym), lib)
            # or QuoteNode((:sym, lib)); Julia 1.13 lowers it to Expr(:tuple, QuoteNode(:sym), lib).
            # Require a 2-element (sym, lib) target so symbol and library stay paired.
            t = fc.args[1]
            t = t isa QuoteNode ? t.value : t
            raw = if t isa Expr && t.head === :call && length(t.args) == 3 &&
                     (t.args[1] === Core.tuple || t.args[1] == GlobalRef(Core, :tuple))
                t.args[2]
            elseif t isa Expr && t.head === :tuple && length(t.args) == 2
                t.args[1]
            elseif t isa Tuple && length(t) == 2
                t[1]
            else
                continue
            end
            got = raw isa QuoteNode ? raw.value : raw
            got === sym || continue
            nargs = fc.args[3] isa Core.SimpleVector ? length(fc.args[3]) : 0
            ssas = Core.SSAValue[]
            seen_conv = false
            for a in fc.args[5:end]
                if a isa QuoteNode
                    seen_conv = true
                    continue
                end
                seen_conv && a isa Core.SSAValue && push!(ssas, a)
            end
            if length(ssas) < nargs
                push!(found, Any[])
                continue
            end
            push!(found, Any[_live_trace_origin(ci, ssas[k], Set{Int}()) for k in 1:nargs])
        end
        return found
    catch
        return Vector{Any}[]
    end
end

# Slot names of the `_live_cap_stop_due(launch, frame1, now)` call.
# A throw or a missing call is an empty list, so `@test ==` fails instead of erroring.
function _live_cap_stop_call_slots(ci)::Vector{Symbol}
    try
        ci isa Core.CodeInfo || return Symbol[]
        for ex in ci.code
            call = ex isa Expr && ex.head === :(=) && length(ex.args) >= 2 ? ex.args[2] : ex
            call isa Expr && call.head === :call && length(call.args) >= 4 || continue
            callee = call.args[1]
            cname = _live_trace_origin(ci, callee, Set{Int}())
            if cname === nothing && callee isa Core.SSAValue &&
                    1 <= callee.id <= length(ci.code) && ci.code[callee.id] isa GlobalRef
                cname = ci.code[callee.id].name
            end
            cname === :_live_cap_stop_due || continue
            names = Symbol[]
            for a in call.args[2:4]
                origin = _live_trace_origin(ci, a, Set{Int}())
                origin isa Symbol || return Symbol[]
                push!(names, origin)
            end
            return names
        end
        return Symbol[]
    catch
        return Symbol[]
    end
end

# Windows-only. A throw is a failed assert, not an error in the testset.
function _live_sdl_hint(name::String)::Tuple{Any,String}
    try
        got = GC.@preserve name begin
            p = Strata.@_sdl_ccall(:SDL_GetHint, Ptr{UInt8}, (Cstring,), name)
            p == C_NULL ? "" : unsafe_string(p)
        end
        return (nothing, got)
    catch err
        return (err, "")
    end
end

function _live_quiet_window_probe_code()::String
    return """
    using Strata
    function _hint(name::String)
        GC.@preserve name begin
            p = Strata.@_sdl_ccall(:SDL_GetHint, Ptr{UInt8}, (Cstring,), name)
            return p == C_NULL ? "" : unsafe_string(p)
        end
    end
    Strata._sdl_arm_quiet_window!()
    println("env_driver=", get(ENV, "SDL_VIDEODRIVER", ""))
    name = Strata._sdl_quiet_env()[1]
    crt_driver = GC.@preserve name begin
        p = ccall((:getenv, "msvcrt.dll"), Ptr{UInt8}, (Ptr{UInt8},), pointer(name))
        p == C_NULL ? "" : unsafe_string(p)
    end
    println("crt_driver=", crt_driver)
    println("hint_driver=", _hint("SDL_VIDEODRIVER"))
    println("hint_render=", _hint("SDL_RENDER_DRIVER"))
    println("hint_dpi=", _hint("SDL_WINDOWS_DPI_AWARENESS"))
    rc = Strata.@_sdl_ccall(:SDL_Init, Cint, (UInt32,), Strata.SDL_INIT_VIDEO)
    driver_p = Strata.@_sdl_ccall(:SDL_GetCurrentVideoDriver, Ptr{UInt8}, ())
    driver = driver_p == C_NULL ? "" : unsafe_string(driver_p)
    Strata.@_sdl_ccall(:SDL_Quit, Cvoid, ())
    println("sdl_init_rc=", rc)
    println("sdl_driver=", driver)
    """
end

function _live_quiet_window_probe_ok(out_txt::AbstractString)::Bool
    lines = Set(split(out_txt, r"\r?\n"))
    expected = (
        "env_driver=dummy",
        "crt_driver=dummy",
        "hint_driver=dummy",
        "hint_render=software",
        "hint_dpi=unaware",
        "sdl_init_rc=0",
        "sdl_driver=dummy",
    )
    return all(in(lines), expected)
end

if !_STRATA_LIVE_INNER
    @testset "a stuck live task fails the await bound" begin
        @test _LIVE_TASK_WAIT_S == 30.0
        @test _LIVE_TASK_WAIT_S != typemax(Float64)
        wrapper = string(code_lowered(_live_await!, (LiveHandle,))[1])
        @test occursin("_LIVE_TASK_WAIT_S", wrapper)
        @test !occursin("typemax", wrapper)
        body = ""
        for n in names(Main; all = true)
            sname = string(n)
            startswith(sname, "#_live_await!#") || continue
            fn = getfield(Main, n)
            fn isa Function || continue
            body = string(code_lowered(fn)[1])
            break
        end
        @test occursin("timedwait", body)
        @test !occursin("Main.wait", body)
        h = _live_stuck_handle()
        finished = Ref(false)
        value = Ref(true)
        @async begin
            try
                value[] = _live_await!(h; timeout_s = 0.5)
            catch
                value[] = true
            end
            finished[] = true
        end
        # The guard is a hang bound. The good path returns in about half a second.
        guard = timedwait(() -> finished[], 3.0; pollint = 0.05) === :ok
        stopped_by_await = h.stop[]
        if !guard
            h.stop[] = true
            timedwait(() -> finished[], 2.0; pollint = 0.05)
        end
        @test guard
        @test value[] === false
        @test stopped_by_await
        @test h.cleaned[]
        @test istaskdone(h.task)
    end

    @testset "Base.wait(h::LiveHandle) propagates failure and handles InterruptException" begin
        h_ok = LiveHandle(AppMetrics())
        h_ok.task = @async nothing
        @test wait(h_ok) === h_ok
        @test istaskdone(h_ok.task)

        h_fail = LiveHandle(AppMetrics())
        h_fail.task = @async error("live_wait_boom")
        fail_done = timedwait(() -> istaskdone(h_fail.task), 5.0; pollint = 0.01) === :ok
        @test fail_done
        @test istaskdone(h_fail.task)
        @test istaskfailed(h_fail.task)
        @test_throws TaskFailedException wait(h_fail)

        h_int = _live_stuck_handle()
        entered = Ref(false)
        wait_err = Ref{Any}(nothing)
        waiter = @async begin
            entered[] = true
            try
                wait(h_int)
            catch e
                wait_err[] = e
            end
        end
        saw_entered = timedwait(() -> entered[], 5.0; pollint = 0.01) === :ok
        @test saw_entered
        sleep(0.02)
        schedule(waiter, InterruptException(); error = true)
        done = timedwait(() -> istaskdone(waiter), 5.0; pollint = 0.01) === :ok
        if !done
            h_int.stop[] = true
            timedwait(() -> istaskdone(waiter), 2.0; pollint = 0.01)
        end
        @test done
        @test wait_err[] isa InterruptException
        @test h_int.stop[]
        @test h_int.cleaned[]
        @test istaskdone(h_int.task)
    end

    @testset "the includet frame cap is 200_000" begin
        @test _live_frame_cap() == 200_000
        @test _live_frame_cap() != typemax(Int)
        launched = string(code_lowered(_live_includet_handle, (Any,))[1])
        @test occursin("_live_frame_cap", launched)
        @test !occursin("typemax", launched)
    end

    @testset "the post-frame cap stop bound is 2 seconds" begin
        @test _LIVE_CAP_STOP_S == 2.0
        @test _LIVE_CAP_STOP_S != typemax(Float64)
        @test isfinite(_LIVE_CAP_STOP_S)
        # At the bound the wait is over. One float earlier it is not.
        @test _live_cap_stop_expired(2.0)
        @test !_live_cap_stop_expired(prevfloat(2.0))
        # Ten seconds of compile, checked at the first frame, is not the stop.
        @test !_live_cap_stop_due(0.0, 10.0, 10.0)
        @test !_live_cap_stop_due(100.0, 130.0, 130.0)
        # One bound after that frame is the stop. One float earlier is not.
        @test _live_cap_stop_due(0.0, 10.0, 12.0)
        @test !_live_cap_stop_due(0.0, 10.0, prevfloat(12.0))
        # No frame yet, however long the launch has been running.
        @test !_live_cap_stop_due(0.0, -1.0, 100.0)
        body = string(code_lowered(_live_stop_after_first_frame!, (LiveHandle,))[1])
        expired_body = string(code_lowered(_live_cap_stop_expired, (Float64,))[1])
        # The constant lives only in the expiry helper. The stop loop calls
        # `_live_cap_stop_due`, which calls that helper. Pinning the constant
        # on the stop body would miss a loop that ignores the helper.
        @test occursin("_LIVE_CAP_STOP_S", expired_body)
        @test !occursin("_LIVE_CAP_STOP_S", body)
        @test occursin("_live_cap_stop_due", body)
        @test !occursin("typemax", body)
        @test _live_cap_stop_call_slots(code_lowered(_live_stop_after_first_frame!, (LiveHandle,))[1]) ==
            [:launch_s, :frame1_s, :now_s]
    end

    # A loop that already produced a frame and then never exits must fail
    # the stop. 15s only interrupts a bound that no longer returns; the
    # asserts are the return and the false result, not a measured duration.
    @testset "a never-ending task fails the post-frame stop" begin
        h = _live_stuck_handle()
        h.frame[] = 1
        returned = Ref(false)
        outcome = Ref{Union{Nothing,Bool}}(nothing)
        waiter = @async begin
            outcome[] = _live_stop_after_first_frame!(h)
            returned[] = true
        end
        saw = timedwait(() -> returned[], 15.0; pollint = 0.05) === :ok
        saw || schedule(waiter, InterruptException(); error = true)
        h.stop[] = true
        timedwait(() -> istaskdone(h.task), 2.0; pollint = 0.05)
        timedwait(() -> istaskdone(waiter), 2.0; pollint = 0.05)
        @test saw
        @test outcome[] === false
    end

    # The assert is the return value, not a measured duration. A loop that
    # treats a finished task as the stop returns false here.
    @testset "a task that ends after the first frame passes the stop" begin
        h = LiveHandle(AppMetrics())
        h.frame[] = 1
        h.task = @async begin
            sleep(0.2)
            nothing
        end
        @test _live_stop_after_first_frame!(h) === true
        @test istaskdone(h.task)
    end

    # A long gap before the first frame is not the 2s bound. The task still
    # gets the full bound after that frame, so this returns true.
    @testset "a late first frame still has the full stop bound" begin
        h = LiveHandle(AppMetrics())
        h.task = @async begin
            sleep(2.5)
            h.frame[] = 1
            sleep(0.5)
            nothing
        end
        @test _live_stop_after_first_frame!(h) === true
        @test istaskdone(h.task)
    end

    @testset "unsat and expected-package arms each name Revise" begin
        # Each positive row matches exactly one arm. Negatives name another
        # package, or mention Revise only as a status line or a depot path.
        rows = (
            ("Unsatisfiable requirements detected for package Revise [295af30f]:", true),
            ("Unsatisfiable requirements detected for package Foo [295af30f]:", false),
            ("   [295af30f] + Revise v3.18.0\nUnsatisfiable requirements detected for package Foo [aaaaaaaa]:", false),
            ("ERROR: expected package `Revise [295af30f]` to exist at path `/tmp/no-such-revise`", true),
            ("ERROR: expected package `Foo [295af30f]` to exist at path `/tmp/no-such-revise`", false),
            ("   [295af30f] + Revise v3.18.0\nERROR: expected package `Strata [7a3e8b12]` to exist at path `/depot/packages/Revise/xxxxxxxx/src/Revise.jl`", false),
        )
        for (msg, expected) in rows
            @test _revise_genuinely_unavailable(msg) == expected
        end
    end

    @testset "run_live! method is only on the Revise extension" begin
        @test isempty(methods(run_live!))
        @test :Revise ∉ nameof.(values(Base.loaded_modules))
        err = try
            run_live!(nothing, identity)
            nothing
        catch e
            e
        end
        @test err isa MethodError
        @test occursin("using Revise", sprint(showerror, err))
    end

    @testset "a failed child is not reported as a skip" begin
        revise_txt = "ERROR: The following package names could not be resolved:\n * Revise (not found in project, manifest or registry)"
        err, txt = _live_capture_failed_process(revise_txt)
        @test err isa ProcessFailedException
        @test !_revise_genuinely_unavailable(sprint(showerror, err))
        @test _revise_genuinely_unavailable(txt)
        @test _live_child_setup_action(err, sprint(showerror, err); windows = true, trim = false) === :fail
        @test _live_child_setup_action(err, txt; windows = true, trim = false) === :skip
        @test _live_child_setup_action(err, txt; windows = false, trim = false) === :fail
        manifest_txt = "ERROR: package `Revise [295af30f-e4ad-537b-8983-00126c2a3abe]` not found in the manifest, run `Pkg.resolve()` and retry."
        err_m, txt_m = _live_capture_failed_process(manifest_txt)
        @test err_m isa ProcessFailedException
        @test _live_child_setup_action(err_m, txt_m; windows = true, trim = false) === :skip
        path_txt = "ERROR: expected package `Strata` to exist at path `/no/such`"
        err_p, txt_p = _live_capture_failed_process(path_txt)
        @test _live_child_setup_action(err_p, txt_p; windows = true, trim = false) === :fail
        @test _live_child_setup_action(err_p, txt_p; windows = false, trim = false) === :fail
        @test _live_child_setup_action(err_p, sprint(showerror, err_p); windows = true, trim = false) === :fail
        @test _live_child_setup_action(err_p, txt_p; windows = false, trim = true) === :skip
        # An unrelated failure whose log mentions Revise elsewhere still fails.
        other_txt = "    Updating `Manifest.toml`\n  [295af30f] + Revise v3.18.0\nERROR: The following package names could not be resolved:\n * Foo (not found in project, manifest or registry)"
        err_o, txt_o = _live_capture_failed_process(other_txt)
        @test occursin("Revise", txt_o)
        @test _live_child_setup_action(err_o, txt_o; windows = true, trim = false) === :fail
        path_rev = "ERROR: expected package `Strata` to exist at path `/no/such`\n  @ /depot/packages/Revise/x/src/Revise.jl:1 not found in the manifest"
        err_r, txt_r = _live_capture_failed_process(path_rev)
        @test _live_child_setup_action(err_r, txt_r; windows = true, trim = false) === :fail
        @test _live_child_outcome(1, "revise_load_skipped: child failed") === :fail
        @test _live_child_outcome(0, "revise_e2e_ran=1\nlive_path_steady_alloc_bytes=0") === :pass
        @test _live_child_outcome(0, "revise_load_skipped: x\nrevise_e2e_ran=1") === :fail
        child = `$(Base.julia_cmd()) --startup-file=no -e "exit(1)"`
        p, exited, _, _ = _live_run_captured(child; timeout_s = 60.0)
        @test exited
        @test _live_child_outcome(p.exitcode, "revise_load_skipped: forced child failure") === :fail
    end

    @testset "window close skips only with an explicit opt-out" begin
        # os, sdl_ok, opt_out, expected
        cases = (
            (:linux, true, false, :run),
            (:linux, true, true, :run),
            (:linux, false, false, :fail),
            (:linux, false, true, :skip),
            (:windows, true, false, :run),
            (:windows, true, true, :run),
            (:windows, false, false, :skip),
            (:windows, false, true, :skip),
            (:macos, true, false, :run),
            (:macos, true, true, :run),
            (:macos, false, false, :skip),
            (:macos, false, true, :skip),
        )
        for (os, sdl_ok, opt_out, expected) in cases
            @test _live_window_action(os, sdl_ok, opt_out) === expected
        end
    end

    @testset "call sites pass the host OS, the opt-out env, and the setup log" begin
        host = _live_host_os()
        @test host === (Sys.islinux() ? :linux : Sys.iswindows() ? :windows : :macos)
        for v in (nothing, "", "0", "1")
            withenv("STRATA_TEST_NO_WINDOW" => v) do
                @test _live_window_action_here(true) === :run
                @test _live_window_action_here(false) === ((host === :linux && v != "1") ? :fail : :skip)
            end
        end
        revise_txt = "ERROR: The following package names could not be resolved:\n * Revise (not found in project, manifest or registry)"
        err, txt = _live_capture_failed_process(revise_txt)
        mktempdir() do td
            log = joinpath(td, "setup.log")
            write(log, txt)
            @test _live_child_setup_action_here(err, log) === (Sys.iswindows() ? :skip : :fail)
            @test _live_child_setup_action_here(err, joinpath(td, "missing.log")) === :fail
        end
    end

    @testset "JULIA_LOAD_PATH uses the host path separator" begin
        sep = Sys.iswindows() ? ';' : ':'
        other = Sys.iswindows() ? ':' : ';'
        @test _live_load_path() == join(["@", "@stdlib"], sep)
        @test split(_live_load_path(), sep) == ["@", "@stdlib"]
        # A hard-coded ';' fails on Linux. A hard-coded ':' fails on Windows.
        @test _live_load_path() != join(["@", "@stdlib"], other)
        env = _live_child_env(mktempdir())
        hits = [p.second for p in env if p.first == "JULIA_LOAD_PATH"]
        @test hits == [_live_load_path()]
        launched = _live_app_cmd(`true`)
        @test launched.env !== nothing
        load = String[]
        has_path = false
        for entry in launched.env
            k, v = split(String(entry), '='; limit = 2)
            if k == "JULIA_LOAD_PATH"
                push!(load, v)
            elseif k == "PATH" || k == "Path"
                has_path = true
            end
        end
        @test load == [_live_load_path()]
        @test has_path
        # The child env, `_live_app_cmd`, and the app launcher must call the
        # helper. On Linux a hard-coded colon-separated load path equals the
        # helper, so compare the IR. The launcher is also run below with the
        # parent load path set to a sentinel.
        @test occursin("_live_load_path", string(code_lowered(_live_child_env, (String,))[1]))
        @test occursin("_live_load_path", string(code_lowered(_live_app_cmd, (Cmd,))[1]))
        @test occursin("_live_app_cmd", string(code_lowered(_live_run_cmd, (Cmd,))[1]))
        julia = joinpath(Sys.BINDIR, Base.julia_exename())
        probe = `$(julia) --startup-file=no -e "println(get(ENV, \"JULIA_LOAD_PATH\", \"\"))"`
        p_probe, txt_probe = withenv("JULIA_LOAD_PATH" => "sentinel-load-path") do
            _live_run_cmd(probe)
        end
        @test p_probe.exitcode == 0
        @test success(p_probe)
        @test chomp(txt_probe) == _live_load_path()
        src = read(@__FILE__, String)
        @test !occursin("\"@:" * "@stdlib\"", src)
        @test !occursin("\"@;" * "@stdlib\"", src)
    end

    @testset "child stdout and stderr are drained together" begin
        mktempdir() do td
            out_path = joinpath(td, "out.txt")
            err_path = joinpath(td, "err.txt")
            # More than a Windows pipe buffer on each stream. An unread pipe
            # would stall this child; the deadline below would then fail.
            ex = "write(stdout, \"o\"^100000); println(stdout, \"live_phase 1 stdout_done\"); flush(stdout); write(stderr, \"e\"^100000); println(stderr, \"live_phase 1 stderr_done\"); flush(stderr)"
            cmd = `$(Base.julia_cmd()) --startup-file=no -e $(ex)`
            p, out_task, err_task = _live_open_captured(cmd, out_path, err_path)
            exited = _live_wait_or_kill!(p, 30.0; pollint = 0.05)
            timedwait(() -> istaskdone(out_task) && istaskdone(err_task), 10.0)
            out_txt = isfile(out_path) ? read(out_path, String) : ""
            err_txt = isfile(err_path) ? read(err_path, String) : ""
            @test exited
            @test occursin("stdout_done", out_txt)
            @test occursin("stderr_done", err_txt)
            @test occursin("stderr_done", _live_last_phase(out_txt * "\n" * err_txt))
            @test length(out_txt) > 100_000
            @test length(err_txt) > 100_000
        end
    end

    @testset "subprocess helpers use tree kill, bounded waits, and separate streams" begin
        kill_body = string(code_lowered(_live_kill_proc_tree!, (Any, Int))[1])
        @test occursin("taskkill", kill_body)
        @test occursin("/F", kill_body)
        @test occursin("/T", kill_body)
        @test occursin("/PID", kill_body)
        @test occursin(":kill", kill_body)

        sleep_cmd = `$(Base.julia_cmd()) --startup-file=no -e "sleep(60)"`
        mktempdir() do td
            out_path = joinpath(td, "sleep.out")
            err_path = joinpath(td, "sleep.err")
            p, out_task, err_task = _live_open_captured(sleep_cmd, out_path, err_path)
            exited = _live_wait_or_kill!(p, 0.2; pollint = 0.02, reap_s = 15.0)
            timedwait(() -> istaskdone(out_task) && istaskdone(err_task), 5.0)
            @test !exited
            @test !process_running(p)
        end

        src = read(@__FILE__, String)
        @test !occursin("stdout = logf, " * "stderr = logf", src)
        @test !occursin("stdout = setup_log, " * "stderr = setup_log", src)
    end

    @testset "a background window is quiet only on Windows" begin
        withenv("STRATA_SDL_HIDDEN" => "1", "SDL_VIDEODRIVER" => "dummy") do
            @test Strata._sdl_quiet_window() == Sys.iswindows()
        end
        withenv("STRATA_SDL_HIDDEN" => "1", "SDL_VIDEODRIVER" => nothing) do
            @test Strata._sdl_quiet_window() == Sys.iswindows()
        end
        withenv("STRATA_SDL_HIDDEN" => nothing, "SDL_VIDEODRIVER" => "dummy") do
            @test Strata._sdl_quiet_window() == Sys.iswindows()
        end
        withenv("STRATA_SDL_HIDDEN" => nothing, "SDL_VIDEODRIVER" => nothing) do
            @test Strata._sdl_quiet_window() == false
        end
    end

    @testset "non-quiet windows stay shown, accelerated, and start text input" begin
        shown = Strata.SDL_WINDOW_SHOWN | Strata.SDL_WINDOW_RESIZABLE | Strata.SDL_WINDOW_ALLOW_HIGHDPI
        hidden = Strata.SDL_WINDOW_HIDDEN | Strata.SDL_WINDOW_RESIZABLE | Strata.SDL_WINDOW_ALLOW_HIGHDPI
        @test Strata._sdl_window_flags(false) == shown
        @test Strata._sdl_window_flags(true) == hidden
        @test Strata._sdl_window_flags(false) & Strata.SDL_WINDOW_SHOWN != 0
        @test Strata._sdl_window_flags(true) & Strata.SDL_WINDOW_SHOWN == 0
        @test Strata._sdl_renderer_flags(false, true) == (Strata.SDL_RENDERER_ACCELERATED | Strata.SDL_RENDERER_PRESENTVSYNC)
        @test Strata._sdl_renderer_flags(false, false) == Strata.SDL_RENDERER_ACCELERATED
        @test Strata._sdl_renderer_flags(true, true) == Strata.SDL_RENDERER_SOFTWARE
        @test Strata._sdl_renderer_flags(true, false) == Strata.SDL_RENDERER_SOFTWARE
        @test Strata._sdl_wants_text_input(false)
        @test !Strata._sdl_wants_text_input(true)
        @test Strata._sdl_renderer_fallback_flags() == UInt32(0)
        @test Strata._sdl_renderer_fallback_flags() != Strata.SDL_RENDERER_SOFTWARE
        # The (String,Int,Int) method is the keyword wrapper. The body is
        # the generated #sdl_create_window# function, same as the await test.
        body = ""
        for n in names(Strata; all = true)
            sname = string(n)
            startswith(sname, "#sdl_create_window#") || continue
            fn = getfield(Strata, n)
            fn isa Function || continue
            body = string(code_lowered(fn)[1])
            break
        end
        @test occursin("_sdl_window_flags", body)
        @test occursin("_sdl_renderer_flags", body)
        @test occursin("_sdl_wants_text_input", body)
        @test occursin("_sdl_renderer_fallback_flags", body)
        @test occursin("_sdl_arm_quiet_window!", body)
        # The phase text is "before_sdl_init_video", not the SDL_Init symbol.
        arm_at = findfirst("_sdl_arm_quiet_window!", body)
        init_at = findfirst("SDL_Init", body)
        @test arm_at !== nothing && init_at !== nothing && last(arm_at) < first(init_at)
    end

    # Name, value, and both return codes are pure, so every OS runs them.
    # The lowered Windows helper names each call and its argument order, so a
    # wide-string ccall or a swapped pointer pair fails here. The process
    # check is Windows-only.
    @testset "quiet window env name, value, and return codes" begin
        @test Strata._sdl_quiet_env() == ("SDL_VIDEODRIVER", "dummy")
        @test Strata._sdl_env_rc_ok(Int32(1), Cint(0))
        @test !Strata._sdl_env_rc_ok(Int32(0), Cint(0))
        @test !Strata._sdl_env_rc_ok(Int32(1), Cint(1))
        @test !Strata._sdl_env_rc_ok(Int32(0), Cint(1))
        @test try Strata._sdl_require_env_rc!(Int32(1), Cint(0)); true catch; false end
        @test_throws ErrorException Strata._sdl_require_env_rc!(Int32(0), Cint(0))
        @test_throws ErrorException Strata._sdl_require_env_rc!(Int32(1), Cint(1))
        @test_throws ErrorException Strata._sdl_require_env_rc!(Int32(0), Cint(1))
        ci = code_lowered(Strata._sdl_win_arm_quiet_window!, ())[1]
        body = string(ci)
        @test occursin("_sdl_quiet_env", body)
        @test occursin("_sdl_require_env_rc!", body)
        # The symbol and its library stay in one foreigncall tuple.
        @test occursin(":SetEnvironmentVariableA, \"kernel32.dll\"", body)
        @test occursin(":_putenv_s, \"msvcrt.dll\"", body)
        @test count("SDL_SetHint", body) == 3
        @test occursin("SDL_RENDER_DRIVER", body)
        @test occursin("\"software\"", body)
        @test occursin("SDL_WINDOWS_DPI_AWARENESS", body)
        @test occursin("\"unaware\"", body)
        render_at = findfirst("SDL_RENDER_DRIVER", body)
        soft_at = findfirst("\"software\"", body)
        dpi_at = findfirst("SDL_WINDOWS_DPI_AWARENESS", body)
        unaware_at = findfirst("\"unaware\"", body)
        @test render_at !== nothing && soft_at !== nothing &&
              dpi_at !== nothing && unaware_at !== nothing &&
              last(render_at) < first(soft_at) < last(dpi_at) < first(unaware_at)
        @test !occursin("Cwstring", body)
        @test !occursin("transcode", body)
        # try/catch lowers to `enter`, `:leave`, and `:pop_exception`.
        # The word "catch" is not in that print.
        @test !occursin("EnterNode", body)
        @test !occursin(":enter", body)
        @test !occursin(" enter ", body)
        @test !occursin(":pop_exception", body)
        @test !occursin(":leave", body)
        if occursin("SetEnvironmentVariableA", body)
            pre = body[1:first(findfirst("SetEnvironmentVariableA", body))]
            name_at = findlast("= name", pre)
            val_at = findlast("= val", pre)
            @test name_at !== nothing && val_at !== nothing && last(name_at) < last(val_at)
        end
        # pointer(name) then pointer(val), and each hint is name then value.
        # The text check above only sees loads before the first env ccall.
        @test _live_foreign_args(ci, :SetEnvironmentVariableA) == [[:name, :val]]
        @test _live_foreign_args(ci, :_putenv_s) == [[:name, :val]]
        @test _live_foreign_args(ci, :SDL_SetHint) == [
            [:name, :val],
            ["SDL_RENDER_DRIVER", "software"],
            ["SDL_WINDOWS_DPI_AWARENESS", "unaware"],
        ]
        @test _live_quiet_window_probe_ok("""
        env_driver=dummy
        crt_driver=dummy
        hint_driver=dummy
        hint_render=software
        hint_dpi=unaware
        sdl_init_rc=0
        sdl_driver=dummy
        """)
        @test !_live_quiet_window_probe_ok("env_driver=dummy\ncrt_driver=x\n")
        @test occursin("Strata." * "_sdl_arm_quiet_window!()", _live_quiet_window_probe_code())
        src = read(@__FILE__, String)
        non_comment = join(filter(l -> !startswith(lstrip(l), '#'), split(src, '\n')), '\n')
        @test _live_nsubs(non_comment, "Strata." * "_sdl_arm_quiet_window!()") <= 1
        if Sys.iswindows()
            root = normpath(joinpath(@__DIR__, ".."))
            before_env = get(ENV, "SDL_VIDEODRIVER", nothing)
            before_hints = Dict(
                name => _live_sdl_hint(name)
                for name in ("SDL_VIDEODRIVER", "SDL_RENDER_DRIVER", "SDL_WINDOWS_DPI_AWARENESS")
            )
            cmd = `$(Base.julia_cmd()) --startup-file=no --project=$(root) -e $(_live_quiet_window_probe_code())`
            p, exited, out_txt, _ = _live_run_captured(cmd; timeout_s = 180.0, pollint = 0.05)
            @test exited
            @test success(p)
            @test _live_quiet_window_probe_ok(out_txt)
            @test get(ENV, "SDL_VIDEODRIVER", nothing) == before_env
            for name in ("SDL_VIDEODRIVER", "SDL_RENDER_DRIVER", "SDL_WINDOWS_DPI_AWARENESS")
                @test _live_sdl_hint(name) == before_hints[name]
            end
            if before_env === nothing
                @test _live_sdl_hint("SDL_VIDEODRIVER")[2] != "dummy"
                @test _live_sdl_hint("SDL_RENDER_DRIVER")[2] != "software"
            end
        else
            @test_skip "Windows quiet-window env is asserted on Windows; this host compiles that branch out"
        end
    end

    # Both fds, with the phase flag on. A throw is a failed assert.
    # The Windows CRT check is a visible @test_skip on every other OS:
    # `@static if Sys.iswindows()` removes that branch from this image, so a
    # mutant that puts `ccall(:write, ...)` back on Windows is equivalent here
    # and dies on Windows at the `_write` / `msvcrt` asserts below.
    @testset "phase writes reach fds 1 and 2" begin
        threw = false
        try
            Strata._sdl_write_fd!(Cint(1), "live_fd1_direct\n")
            Strata._sdl_write_fd!(Cint(2), "live_fd2_direct\n")
            withenv("STRATA_LIVE_PHASE" => "1") do
                Strata._sdl_phase_enable!()
                Strata._sdl_phase!("write_fd_probe")
            end
        catch
            threw = true
        finally
            Strata._SDL_PHASE_ON[] = false
        end
        @test !threw
        @test Strata._SDL_PHASE_ON[] == false
        body = string(code_lowered(Strata._sdl_write_fd!, (Cint, String))[1])
        if Sys.iswindows()
            @test occursin("_write", body)
            @test occursin("msvcrt", body)
            @test !occursin(":write", body)
        else
            @test occursin(":write", body)
            @test_skip "Windows msvcrt _write is asserted on Windows; this host keeps the POSIX write"
        end
    end

    # The bytes have to show up on a child pipe, not only avoid a throw.
    # On Windows this is the msvcrt fd table. On other hosts it is POSIX write.
    @testset "a phase line arrives on the child pipes" begin
        root = normpath(joinpath(@__DIR__, ".."))
        code = "using Strata\n" *
               "ENV[\"STRATA_LIVE_PHASE\"] = \"1\"\n" *
               "Strata._sdl_phase_enable!()\n" *
               "Strata._sdl_phase!(\"write_fd_probe\")\n" *
               "Strata._sdl_write_fd!(Cint(1), \"live_fd1_probe\\n\")\n" *
               "Strata._sdl_write_fd!(Cint(2), \"live_fd2_probe\\n\")\n"
        cmd = `$(Base.julia_cmd()) --startup-file=no --project=$(root) -e $(code)`
        mktempdir() do td
            out_path = joinpath(td, "out.txt")
            err_path = joinpath(td, "err.txt")
            p, out_task, err_task = _live_open_captured(cmd, out_path, err_path)
            # Hang bound, not a speed limit. A stuck child fails `@test exited`.
            exited = _live_wait_or_kill!(p, 180.0; pollint = 0.05)
            timedwait(() -> istaskdone(out_task) && istaskdone(err_task), 10.0)
            out_txt = isfile(out_path) ? read(out_path, String) : ""
            err_txt = isfile(err_path) ? read(err_path, String) : ""
            @test exited
            @test p.exitcode == 0
            @test occursin("live_phase ", out_txt)
            @test occursin("write_fd_probe", out_txt)
            @test occursin("live_phase ", err_txt)
            @test occursin("write_fd_probe", err_txt)
            # A short or long write still contains the probe as a substring.
            # The whole line does not, and a byte past the string is a NUL.
            # msvcrt text mode may insert `\r` before `\n`.
            @test "live_fd1_probe" in split(out_txt, r"\r?\n")
            @test "live_fd2_probe" in split(err_txt, r"\r?\n")
            @test !occursin('\0', out_txt)
            @test !occursin('\0', err_txt)
        end
    end
end

# Only the inner child runs the live body. The parent always spawns that child.
const _RUN_LIVE_BODY = _STRATA_LIVE_INNER && _REVISE_EARLY

if _RUN_LIVE_BODY
    _live_mark!("before_using_revise_stmt")
    using Revise
    _live_mark!("after_using_revise_stmt")
    const _LIVE_RED = rgba(255, 0, 0).argb
    const _LIVE_GREEN = rgba(0, 255, 0).argb

    _set_swatch!(argb::UInt32) = Core.eval(LiveEditProbe139, :(swatch() = $argb))
    _set_boom_clear!() = Core.eval(LiveEditProbe139, :(boom() = nothing))
    _set_boom!(msg::String) = Core.eval(LiveEditProbe139, :(boom() = error($msg)))

    mutable struct LiveProbeState
        n::Int32
        colors::Vector{UInt32}
        at_schedule::Int32
        at_next::Int32
    end
    LiveProbeState() = LiveProbeState(Int32(0), zeros(UInt32, 24), Int32(-1), Int32(-1))

    function live_probe_render!(list::DrawList, st::LiveProbeState, ui::UIContext,
                                w::Float32, h::Float32, metrics::AppMetrics)::Nothing
        st.n += Int32(1)
        c = LiveEditProbe139.swatch()
        i = Int(st.n)
        if 1 <= i <= length(st.colors)
            st.colors[i] = c
        end
        if st.n == Int32(5)
            Core.eval(LiveEditProbe139, :(swatch() = 0xFF00FF00))
        end
        reset!(list)
        draw!(list, Rect(0.0f0, 0.0f0, w, h), Fill(ColorRGBA(c)))
        return nothing
    end

    const _LIVE_TICK = Ref(0)

    function live_yield_render!(list::DrawList, st::LiveProbeState, ui::UIContext,
                                w::Float32, h::Float32, metrics::AppMetrics)::Nothing
        st.n += Int32(1)
        if st.n == Int32(4)
            @async (_LIVE_TICK[] += 1)
            st.at_schedule = Int32(_LIVE_TICK[])
        elseif st.n == Int32(5)
            st.at_next = Int32(_LIVE_TICK[])
        end
        reset!(list)
        draw!(list, Rect(0.0f0, 0.0f0, w, h), Fill(ColorRGBA(_LIVE_RED)))
        return nothing
    end

    function live_flat_render!(list::DrawList, st, ui::UIContext,
                               w::Float32, h::Float32, metrics::AppMetrics)::Nothing
        reset!(list)
        draw!(list, Rect(0.0f0, 0.0f0, w, h), Fill(ColorRGBA(_LIVE_RED)))
        return nothing
    end

    function live_err_render!(list::DrawList, st::LiveProbeState, ui::UIContext,
                              w::Float32, h::Float32, metrics::AppMetrics)::Nothing
        st.n += Int32(1)
        LiveEditProbe139.boom()
        c = LiveEditProbe139.swatch()
        reset!(list)
        draw!(list, Rect(0.0f0, 0.0f0, w, h), Fill(ColorRGBA(c)))
        return nothing
    end

    function live_interrupt_render!(list::DrawList, st::LiveProbeState, ui::UIContext,
                                    w::Float32, h::Float32, metrics::AppMetrics)::Nothing
        st.n += Int32(1)
        st.n == Int32(3) && throw(InterruptException())
        reset!(list)
        draw!(list, Rect(0.0f0, 0.0f0, w, h), Fill(ColorRGBA(_LIVE_RED)))
        return nothing
    end

    const _LIVE_IN_SLEEP = Ref(false)
    const _LIVE_SLEPT = Ref(false)

    function live_sleep_render!(list::DrawList, st::LiveProbeState, ui::UIContext,
                                w::Float32, h::Float32, metrics::AppMetrics)::Nothing
        if !_LIVE_SLEPT[]
            _LIVE_IN_SLEEP[] = true
            sleep(0.4)
            _LIVE_SLEPT[] = true
        end
        reset!(list)
        draw!(list, Rect(0.0f0, 0.0f0, w, h), Fill(ColorRGBA(_LIVE_RED)))
        return nothing
    end

    function live_close_render!(list::DrawList, st::LiveProbeState, ui::UIContext,
                                w::Float32, h::Float32, metrics::AppMetrics)::Nothing
        st.n += Int32(1)
        st.n >= Int32(2) && (ui.input.close_requested = true)
        reset!(list)
        draw!(list, Rect(0.0f0, 0.0f0, w, h), Fill(ColorRGBA(_LIVE_RED)))
        return nothing
    end

    @testset "REPL live editing" begin
        @test _LIVE_RED == 0xFFFF0000
        @test _LIVE_GREEN == 0xFF00FF00
        @test !isempty(methods(run_live!))

        @testset "a small frame cap ends the live task" begin
            cap = 3
            h = _live_open_capped(live_flat_render!, cap)
            # First-frame compile is not part of the stop bound. A loop that
            # ignores the cap still fails the 2s wait after the first frame.
            done = _live_stop_after_first_frame!(h)
            @test done
            @test h.frame[] == cap
            done || stop_live!(h)
        end

        @testset "default path keeps the old world age" begin
            _set_swatch!(_LIVE_RED)
            st = LiveProbeState()
            m = AppMetrics()
            rc = run_app!(st, live_probe_render!;
                          config = _live_cfg(; frames = 6),
                          print_stats = false,
                          metrics = m)
            @test rc == Cint(0)
            @test st.n == Int32(8) # 2 warmup + 6 measured
            @test m.alloc_bytes == Int32(0)
            for i in 1:8
                @test st.colors[i] == _LIVE_RED
            end
        end

        @testset "live path sees a redefinition on the next frame" begin
            _set_swatch!(_LIVE_RED)
            st = LiveProbeState()
            h = run_live!(st, live_probe_render!; config = _live_cfg(; frames = 8))
            @test _live_await!(h)
            @test istaskdone(h.task)
            @test !istaskfailed(h.task)
            @test h.task.sticky
            @test h.ran_on[] == Threads.threadid()
            @test h.cleaned[]
            @test h.wm_open[] == 0
            @test h.poll_timeout_ms == Int32(0)
            @test st.n == Int32(8)
            @test st.colors[5] == _LIVE_RED
            @test st.colors[6] == _LIVE_GREEN
            @test st.colors[8] == _LIVE_GREEN
            @test _live_center_px(h.fb) == _LIVE_GREEN
        end

        @testset "errors are skipped, deduped, and recovered" begin
            _set_swatch!(_LIVE_RED)
            _set_boom_clear!()
            st = LiveProbeState()
            h = run_live!(st, live_err_render!; config = _live_cfg(; frames = 40))
            _live_pump!(h, 2)
            @test _live_center_px(h.fb) == _LIVE_RED
            f0 = h.frame[]
            old_err = stderr
            rd, wr = redirect_stderr()
            text = ""
            try
                _set_boom!("boom-139-a")
                _live_pump!(h, 3)
                @test h.frame[] >= f0 + 3
                @test _live_center_px(h.fb) == _LIVE_RED
                _set_boom!("boom-139-b")
                f1 = h.frame[]
                _live_pump!(h, 3)
                @test h.frame[] >= f1 + 3
                _set_boom_clear!()
                _set_swatch!(_LIVE_GREEN)
                f2 = h.frame[]
                _live_pump!(h, 2)
                @test h.frame[] >= f2 + 2
                @test _live_center_px(h.fb) == _LIVE_GREEN
                _set_swatch!(_LIVE_RED)
                _set_boom!("boom-139-a")
                f3 = h.frame[]
                _live_pump!(h, 2)
                @test h.frame[] >= f3 + 2
            finally
                redirect_stderr(old_err)
                close(wr)
                text = String(read(rd))
                close(rd)
            end
            @test _live_nsubs(text, "boom-139-a") == 2
            @test _live_nsubs(text, "boom-139-b") == 1
            @test !istaskfailed(h.task)
            stop_live!(h)
            @test istaskdone(h.task)
            @test h.cleaned[]
            @test h.wm_open[] == 0
        end

        @testset "the live loop yields to another task" begin
            _LIVE_TICK[] = 0
            st = LiveProbeState()
            h = run_live!(st, live_yield_render!; config = _live_cfg(; frames = 8))
            @test _live_await!(h)
            @test st.at_schedule == Int32(0)
            @test st.at_next == Int32(1)
            @test istaskdone(h.task)
        end

        @testset "0 ms poll even when idle_wait is set" begin
            h = run_live!(nothing, live_flat_render!; config = _live_cfg(; frames = 3, idle_wait = true))
            @test _live_await!(h)
            @test h.poll_timeout_ms == Int32(0)
            # Value `wm_poll_events!` stored before its headless return.
            @test h.observed_poll_ms == Int32(0)
            # Steady live frame is 0 bytes. The latest-world call is one
            # `invokelatest` of a callable built before the loop.
            @test h.steady_alloc[] == 0
            println("live_path_steady_alloc_bytes=", h.steady_alloc[])
            @test istaskdone(h.task)
            @test h.cleaned[]
        end

        @testset "stop_live! waits out a sleep in the frame" begin
            _LIVE_IN_SLEEP[] = false
            _LIVE_SLEPT[] = false
            st = LiveProbeState()
            h = run_live!(st, live_sleep_render!; config = _live_cfg(; frames = 2_000))
            spins = 0
            while !_LIVE_IN_SLEEP[] && spins < 1_000_000
                yield()
                spins += 1
            end
            @test _LIVE_IN_SLEEP[]
            stop_live!(h)
            @test istaskdone(h.task)
            @test _LIVE_SLEPT[]
            @test !istaskfailed(h.task)
            @test h.cleaned[]
        end

        @testset "stop, interrupt, and a second run leave no task" begin
            st = LiveProbeState()
            h = run_live!(st, live_flat_render!; config = _live_cfg(; frames = 2_000))
            _live_pump!(h, 3)
            stop_live!(h)
            @test istaskdone(h.task)
            @test !istaskfailed(h.task)
            @test 3 <= h.frame[] < 500
            @test h.cleaned[]
            @test h.wm_open[] == 0

            st2 = LiveProbeState()
            h2 = run_live!(st2, live_interrupt_render!; config = _live_cfg(; frames = 30))
            @test _live_await!(h2)
            @test istaskdone(h2.task)
            @test !istaskfailed(h2.task)
            @test h2.cleaned[]
            @test h2.wm_open[] == 0
            @test st2.n == Int32(3)

            st3 = LiveProbeState()
            h3 = run_live!(st3, live_flat_render!; config = _live_cfg(; frames = 2))
            @test _live_await!(h3)
            @test istaskdone(h3.task)
            @test h3.cleaned[]
            @test h3.frame[] == 2
        end

        @testset "wait(::LiveHandle) returns handle after frame-capped completion" begin
            h = run_live!(nothing, live_flat_render!; config = _live_cfg(; frames = 4))
            @test wait(h) === h
            @test h.frame[] == 4
            @test istaskdone(h.task)
            @test !istaskfailed(h.task)
            @test h.cleaned[]
        end

        @testset "window close ends the interactive loop" begin
            _live_mark!("before_window")
            ENV["SDL_VIDEODRIVER"] = get(ENV, "SDL_VIDEODRIVER", "dummy")
            ENV["STRATA_SDL_HIDDEN"] = "1"
            st = LiveProbeState()
            h = run_live!(st, live_close_render!; config = _live_cfg(; headless = false, frames = 5_000, idle_wait = true))
            done = _live_await!(h)
            err = nothing
            if done && istaskfailed(h.task)
                try
                    wait(h.task)
                catch e
                    err = e
                end
            end
            @test done
            msg = err === nothing ? "" : sprint(showerror, err)
            window_missing = err !== nothing && (occursin("SDL_CreateWindow failed", msg) ||
                                                 occursin("SDL_Init failed", msg) ||
                                                 occursin("SDL_CreateRenderer failed", msg) ||
                                                 occursin("SDL_CreateTexture failed", msg))
            os = _live_host_os()
            action = _live_window_action_here(!window_missing)
            if action === :fail
                # Failed assert, not `error`. The pair shows the SDL message.
                @test (action, msg) == (:run, "")
            elseif action === :skip && os === :linux
                @test_skip "STRATA_TEST_NO_WINDOW=1: SDL window is not available ($(msg)); interactive close was not exercised"
            elseif action === :skip
                @test_skip "SDL window is not available ($(msg)); interactive close was not exercised"
            else
                @test err === nothing
                @test istaskdone(h.task)
                @test !istaskfailed(h.task)
                @test 2 <= h.frame[] < 30
                @test h.poll_timeout_ms == Int32(0)
                @test h.observed_poll_ms == Int32(0)
                @test h.cleaned[]
                @test h.wm_open[] == 0
            end
        end

        @testset "Revise includet edits the next frame" begin
            mktempdir() do td
                path = joinpath(td, "live_user_139.jl")
                function write_user(argb::UInt32)
                    write(path, """
                    function strata_live_user_swatch_139()
                        return 0x$(string(argb, base = 16, pad = 8))
                    end
                    function strata_live_user_render_139!(list, st, ui, w, h, metrics)
                        c = strata_live_user_swatch_139()
                        Strata.reset!(list)
                        Strata.draw!(list, Strata.Rect(0.0f0, 0.0f0, w, h), Strata.Fill(Strata.ColorRGBA(c)))
                        return nothing
                    end
                    """)
                    return nothing
                end
                write_user(_LIVE_RED)
                _live_mark!("before_includet")
                Revise.includet(path)
                _live_mark!("after_includet")
                render_fn = Core.eval(Main, :strata_live_user_render_139!)
                # The cap is `_live_frame_cap`. A loop that never yields hits it
                # and fails the frame assert below instead of hanging.
                h = _live_includet_handle(render_fn)
                _live_pump!(h, 2)
                @test _live_center_px(h.fb) == _LIVE_RED
                h.queue_was_nonempty[] = false
                h.last_queue_n[] = 0
                calls0 = h.revise_calls[]
                f0 = h.frame[]
                write_user(_LIVE_GREEN)
                deadline = time_ns() + 3_000_000_000
                while h.last_queue_n[] == 0 && time_ns() < deadline
                    yield()
                end
                @test h.last_queue_n[] > 0
                @test h.revise_calls[] > calls0
                while h.frame[] < f0 + 2 && time_ns() < deadline
                    yield()
                end
                @test _live_center_px(h.fb) == _LIVE_GREEN
                stop_live!(h)
                @test istaskdone(h.task)
                @test h.frame[] < _live_frame_cap()
                @test h.cleaned[]
            end
        end
    end
    _live_mark!("revise_e2e_ran")
    println("revise_e2e_ran=1")
elseif _STRATA_LIVE_INNER
    @testset "Revise loads for the live-editing tests" begin
        if Sys.iswindows()
            @test_skip "revise_load_skipped: Revise could not be loaded"
        else
            error("revise_load_skipped: Revise failed to load on a platform that must run the live-editing e2e")
        end
    end
else
    @testset "live editing child process" begin
        root = normpath(joinpath(@__DIR__, ".."))
        script = joinpath(@__DIR__, "test_live_edit.jl")
        mktempdir() do td
            env = joinpath(td, "env")
            scratch = joinpath(td, "scratch")
            mkdir(env)
            mkdir(scratch)
            cp(joinpath(@__DIR__, "Project.toml"), joinpath(env, "Project.toml"))
            setup_ex = "using Pkg; Pkg.develop(path=$(repr(root))); Pkg.instantiate()"
            setup = `$(Base.julia_cmd()) --startup-file=no --project=$(env) -e $(setup_ex)`
            setup_out = joinpath(td, "setup.stdout")
            setup_err = joinpath(td, "setup.stderr")
            setup_log = joinpath(td, "setup.log")
            setup_p, setup_out_task, setup_err_task = withenv(_live_child_env(scratch)...) do
                _live_open_captured(setup, setup_out, setup_err)
            end
            setup_exited = _live_wait_or_kill!(setup_p, 300.0; pollint = 0.2)
            timedwait(() -> istaskdone(setup_out_task) && istaskdone(setup_err_task), 10.0)
            setup_out_txt = isfile(setup_out) ? read(setup_out, String) : ""
            setup_err_txt = isfile(setup_err) ? read(setup_err, String) : ""
            setup_txt = _live_combine_streams(setup_out_txt, setup_err_txt)
            if !setup_exited
                setup_txt = isempty(setup_txt) ? "[setup timed out after 300.0s]" : setup_txt * "\n[setup timed out after 300.0s]"
            end
            write(setup_log, setup_txt)
            if !(setup_exited && success(setup_p))
                err = ProcessFailedException(Base.Process[setup_p])
                action = _live_child_setup_action_here(err, setup_log)
                if action === :skip
                    why = Base.JLOptions().trim != 0 ? "trimmed image" : "Windows cannot resolve or load Revise"
                    @test_skip "revise_load_skipped: $why ($setup_txt)"
                    return
                end
                # Failed assert, not a skip. The evaluated pair shows the child stderr.
                @test (action, setup_txt) == (:skip, setup_txt)
                return
            end
            cmd = `$(Base.julia_cmd()) --startup-file=no --project=$(env) $(script)`
            out_path = joinpath(td, "child.stdout")
            err_path = joinpath(td, "child.stderr")
            child_env = _live_child_env(scratch)
            push!(child_env, "STRATA_LIVE_EDIT_INNER" => "1")
            push!(child_env, "STRATA_LIVE_PHASE" => "1")
            p, out_task, err_task = withenv(child_env...) do
                _live_open_captured(cmd, out_path, err_path)
            end
            # Bounded: a hung child is killed and fails the asserts below.
            # 600s is not raised. The tails and the last flushed phase say where it stopped.
            exited = _live_wait_or_kill!(p, 600.0; pollint = 0.5)
            timedwait(() -> istaskdone(out_task) && istaskdone(err_task), 10.0)
            out_txt = isfile(out_path) ? read(out_path, String) : ""
            err_txt = isfile(err_path) ? read(err_path, String) : ""
            txt = out_txt * "\n" * err_txt
            if !exited
                println("live_child_stdout_bytes=", length(out_txt))
                println("live_child_stdout_tail:\n", _live_tail(out_txt))
                println("live_child_stderr_bytes=", length(err_txt))
                println("live_child_stderr_tail:\n", _live_tail(err_txt))
                println("live_child_last_phase: ", _live_last_phase(txt))
            end
            print(txt)
            @test exited
            # A child failure or a missing e2e marker fails on every OS.
            # Windows included: when Revise resolves, the child must run and
            # print the marker. The only skip is the setup action above.
            @test _live_child_outcome(p.exitcode, txt) === :pass
            @test occursin("revise_e2e_ran=1", txt)
            @test !occursin("revise_load_skipped", txt)
            @test occursin("live_path_steady_alloc_bytes=", txt)
        end
        @test :Revise ∉ nameof.(values(Base.loaded_modules))
        @test isempty(methods(run_live!))
    end
end

if !_STRATA_LIVE_INNER
    @testset "live mode off: 10 headless CPU apps stay at 0 B/frame" begin
        @test :Revise ∉ nameof.(values(Base.loaded_modules))
        @test isempty(methods(run_live!))
        root = normpath(joinpath(@__DIR__, ".."))
        julia = joinpath(Sys.BINDIR, Base.julia_exename())
        apps = (
            "examples/demo.jl",
            "examples/widget_gallery.jl",
            "examples/showcase.jl",
            "examples/rga_viewer.jl",
            "examples/vacuum_monitor.jl",
            "examples/vacuum_tools.jl",
            "examples/particle_life.jl",
            "examples/process_hmi.jl",
            "examples/studio_inspector.jl",
            "examples/shm_workbench.jl",
        )
        @test length(apps) == 10
        # Parent load path is a sentinel. Children must still see the helper's
        # value, which only happens when the loop goes through `_live_run_cmd`.
        withenv("JULIA_LOAD_PATH" => "sentinel-load-path") do
            for rel in apps
                cmd = `$(julia) --startup-file=no --project=$(root) $(joinpath(root, rel)) --headless --backend=cpu --frames=2`
                p, txt = _live_run_cmd(cmd)
                println(rel, " exit=", p.exitcode)
                @test p.exitcode == 0
                @test success(p)
                @test occursin(r"(?m)^max_frame_alloc_bytes=0$", txt)
            end
        end
    end
end
