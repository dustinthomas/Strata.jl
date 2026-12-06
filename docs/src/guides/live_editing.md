```@meta
CurrentModule = Strata
```

# [Live editing from the REPL](@id live_editing)

Edit UI code and see the running window update, without restarting Julia and without building a trimmed binary.

`./run.sh demo` and the `juliac --trim=safe` binary are not live paths. They start with `--startup-file=no` and never load [Revise](https://github.com/timholy/Revise.jl). Use stock `julia`.

Revise is optional. Strata does not depend on it. The trimmed build does not load it, and [`run_app!`](@ref) stays at `0 B/frame`.

## Workflow

1. Start stock Julia in the Strata project (`julia --project=.`). Do not pass `--startup-file=no`.
2. Load Revise before or with Strata: `using Revise, Strata`.
3. Load the file you will edit with `Revise.includet("myapp.jl")`, not `include`.
4. Start the window with [`run_live!`](@ref). It returns a [`LiveHandle`](@ref) and runs the frame loop as an `@async` task on the calling thread, so the REPL stays usable. The loop polls events with a `0` ms timeout and yields once per frame.
5. Save the file. The next frame calls `Revise.revise()` when Revise's queue is non-empty, then runs your step and render functions with `Base.invokelatest`.
6. Stop by closing the window, pressing Ctrl-C, or calling [`stop_live!`](@ref). `wait(handle)` blocks until the loop exits. After it returns, the window and SDL handles are freed and no task is left running. You can call `run_live!` again in the same session.

```text
julia> using Revise, Strata
julia> Revise.includet("myapp.jl")
julia> handle = run_live!(MyState(), render!; config = AppConfig(; title = "Live", width = 960, height = 600))
julia> wait(handle)          # blocking alternative; the REPL is busy until the window closes
julia> stop_live!(handle)    # or stop from another prompt while the loop is running
```

An error in the edited code is printed to stderr once per distinct error until a frame succeeds. A success clears that memory, so the same error is printed again if it comes back. The failed frame is skipped, the previous frame stays on screen, and the window keeps running. Fix the code and save again. Rendering resumes. There is no error overlay. Calling `run_live!` before Revise is loaded raises `MethodError` and hints to `using Revise`.

[`run_app!`](@ref) does not do this. A running `run_app!` loop will not show a method you redefine, and it does not yield back to the REPL.
