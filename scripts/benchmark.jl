# Head-to-head benchmark comparing:
#   1. Stock Julia (pkgimage precompiled)
#   2. PackageCompiler.jl sysimage
#   3. Julia 1.12 `juliac --trim=safe` standalone native executable
# Measures end-to-end wall-clock Time-To-First-Frame (TTFF), steady-state frame
# times (p50/p99/max), and per-frame heap allocations across scenes.

const ROOT = normpath(joinpath(@__DIR__, ".."))
const ENTRY = joinpath(ROOT, "examples", "demo.jl")
const SYSIMAGE = joinpath(ROOT, "build", "strata_sysimage.so")
const TRIMMED = joinpath(ROOT, "build", "strata_demo")
const JULIA = Base.julia_cmd()

function parse_kv(output::String)
    d = Dict{String, String}()
    for line in split(output, '\n')
        parts = split(strip(line), '='; limit = 2)
        if length(parts) == 2
            d[String(parts[1])] = String(parts[2])
        end
    end
    return d
end

function run_timed(cmd::Cmd; runs::Int = 3)
    wall_ms = Float64[]
    last_out = ""
    for _ in 1:runs
        t0 = time_ns()
        last_out = read(cmd, String)
        t1 = time_ns()
        push!(wall_ms, (t1 - t0) * 1e-6)
    end
    sort!(wall_ms)
    return (median_wall_ms = wall_ms[cld(runs, 2)], kv = parse_kv(last_out))
end

function main_bench()
    println("=== Strata AOT & Throughput Benchmark ===\n")

    targets = Tuple{String, Cmd}[]
    push!(targets, ("Stock Julia (pkgimage)", `$JULIA --startup-file=no --project=$ROOT $ENTRY`))
    if isfile(SYSIMAGE)
        push!(targets, ("PackageCompiler sysimage", `$JULIA --startup-file=no --project=$ROOT -J $SYSIMAGE $ENTRY`))
    else
        println("[skip] Sysimage not built yet ($SYSIMAGE)")
    end
    if isfile(TRIMMED)
        push!(targets, ("juliac --trim=safe binary", `$TRIMMED`))
    else
        println("[skip] Trimmed binary not built yet ($TRIMMED)")
    end

    println("\n--- 1. End-to-End Time-To-First-Frame (TTFF, 1280x720 UI Scene, --frames=1) ---")
    println("| Mode | Wall TTFF (ms) | In-Process 1st Frame (ms) | Alloc/Frame (B) |")
    println("|------|---------------:|--------------------------:|----------------:|")
    for (label, base_cmd) in targets
        cmd = `$base_cmd --headless --scene=1 --frames=1 --width=1280 --height=720`
        res = run_timed(cmd; runs = 3)
        ip = get(res.kv, "in_process_first_frame_ms", "?")
        al = get(res.kv, "max_frame_alloc_bytes", "?")
        println("| $label | $(round(res.median_wall_ms; digits=1)) | $ip | $al |")
    end

    println("\n--- 2. Steady-State Render Throughput (1280x720, 60 frames) ---")
    println("| Mode | Scene | Cmds/Frame | p50 (ms) | p99 (ms) | Max (ms) | FPS (p50) | Alloc/Frame (B) |")
    println("|------|-------|-----------:|---------:|---------:|---------:|----------:|----------------:|")
    workloads = [
        ("UI Showcase", `--headless --scene=1 --frames=60 --width=1280 --height=720`),
        ("Stress 1500", `--headless --scene=2 --count=1500 --frames=60 --width=1280 --height=720`),
        ("Stress 3000", `--headless --scene=2 --count=3000 --frames=60 --width=1280 --height=720`),
    ]
    for (label, base_cmd) in targets
        for (wname, wargs) in workloads
            res = run_timed(`$base_cmd $wargs`; runs = 1)
            kv = res.kv
            println("| $label | $wname | $(get(kv,"commands_per_frame","?")) | $(get(kv,"p50_ms","?")) | $(get(kv,"p99_ms","?")) | $(get(kv,"max_ms","?")) | $(get(kv,"fps_p50","?")) | $(get(kv,"max_frame_alloc_bytes","?")) |")
        end
    end
end

main_bench()
