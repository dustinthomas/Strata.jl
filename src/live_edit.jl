# Public seam for REPL live editing. The method is supplied by the Revise
# package extension (`ext/StrataReviseExt.jl`) and is absent unless Revise is loaded.
# This file is Core: no I/O, no FFI, no framebuffer.

"""
    run_live!(state, render_fn; config = AppConfig(), step_fn = ..., metrics = AppMetrics()) -> LiveHandle

Run a Strata frame loop on the calling thread as an `@async` task so the REPL
stays usable. The method is provided by the optional Revise extension. Load it
with stock Julia (`using Revise, Strata`); it is not part of the trimmed binary.

Each frame applies edits Revise has already queued, then calls `step_fn` and
`render_fn` through `Base.invokelatest` inside `try`/`catch`. A thrown error is
printed with `showerror` once per distinct error until a frame succeeds. A
success clears that memory, so the same error is printed again if it comes
back. The failed frame is skipped. The window stays open and the previous
frame stays on screen. Rendering resumes when the code is fixed. There is no
error overlay. Calling `run_live!` before Revise is loaded raises `MethodError`
and hints to `using Revise`.

Stop the loop by closing the window, pressing Ctrl-C (`InterruptException`),
or calling [`stop_live!`](@ref). `wait(handle)` blocks until the loop stops
(the blocking alternative to the async handle). The loop then frees the
window and SDL handles and leaves no running task, so `run_live!` can be
called again in the same session.

Event polling on this path uses a `0` ms timeout. It does not call
`SDL_WaitEventTimeout` with the interactive idle wait.

`./run.sh demo` and the trimmed binary are not live paths: they start with
`--startup-file=no` and do not load Revise. Edit a file you loaded with
`Revise.includet`.

See [Live editing from the REPL](@ref live_editing).
"""
function run_live! end

function _run_live_method_error_hint(io, exc, argtypes, kwargs)
    @nospecialize
    if exc.f === run_live!
        print(io, "\nHint: load Revise before Strata (`using Revise`) so `run_live!` is defined.")
    end
    return nothing
end

function _register_run_live_error_hint!()
    if isdefined(Base.Experimental, :register_error_hint)
        Base.Experimental.register_error_hint(_run_live_method_error_hint, MethodError)
    end
    return nothing
end
