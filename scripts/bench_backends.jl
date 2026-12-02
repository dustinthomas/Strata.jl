# Head-to-head CPU vs. Multithreaded Tiled CPU vs. OpenGL 3.3 GPU scaling benchmark
# on the EXACT SAME DrawList + SDFFontAtlas!
# Usage: julia --startup-file=no --project=. scripts/bench_backends.jl

const ROOT = normpath(joinpath(@__DIR__, ".."))
const ENTRY = joinpath(ROOT, "examples", "demo.jl")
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

function run_kv(cmd::Cmd)
    out = read(cmd, String)
    return parse_kv(out)
end

function main()
    println("=== Strata CPU vs. Tiled CPU vs. OpenGL 3.3 GPU Scaling Benchmark (1280x720) ===\n")

    workloads = [
        ("Layout + SDF UI (Scene 4)", `--scene=4 --frames=40`),
        ("Stress 1,500 prims",        `--scene=2 --count=1500 --frames=30`),
        ("Stress 5,000 prims",        `--scene=2 --count=5000 --frames=25`),
        ("Stress 15,000 prims",       `--scene=2 --count=15000 --frames=15`),
    ]

    println("| Workload | CPU 1T (ms / FPS) | Tiled CPU (-t auto) (ms / FPS) | OpenGL 3.3 GPU (ms / FPS) | GPU Draw Calls / Tris | Alloc (B) |")
    println("|----------|------------------:|-------------------------------:|--------------------------:|----------------------:|----------:|")

    for (name, wargs) in workloads
        cpu = run_kv(`$JULIA --startup-file=no --project=$ROOT $ENTRY --headless --backend=cpu $wargs`)
        tiled = run_kv(`$JULIA -t auto --startup-file=no --project=$ROOT $ENTRY --headless --backend=tiled $wargs`)
        gl = run_kv(`$JULIA --startup-file=no --project=$ROOT $ENTRY --headless --backend=gl $wargs`)

        c_str = "$(get(cpu,"p50_ms","?")) ms / $(get(cpu,"fps_p50","?"))"
        t_str = "$(get(tiled,"p50_ms","?")) ms / $(get(tiled,"fps_p50","?")) ($(get(tiled,"threads","?"))T)"
        g_str = "$(get(gl,"p50_ms","?")) ms / $(get(gl,"fps_p50","?"))"
        gd_str = "$(get(gl,"gpu_draw_calls","?")) / $(get(gl,"gpu_triangles","?"))"
        al = "$(get(cpu,"max_frame_alloc_bytes","?")) / $(get(gl,"max_frame_alloc_bytes","?"))"
        println("| $name | $c_str | $t_str | $g_str | $gd_str | $al |")
    end

    if isfile(TRIMMED)
        println("\n--- Trimmed Binary (`./build/strata_demo`) End-to-End Check ---")
        for (label, bflag) in [("CPU 1T", "--backend=cpu"), ("OpenGL 3.3 GPU", "--backend=gl")]
            t0 = time_ns()
            kv = run_kv(`$TRIMMED --headless $bflag --scene=4 --frames=20`)
            wall = round((time_ns() - t0) * 1e-6; digits = 1)
            println("  $label (Scene 4 Layout + SDF): wall=$(wall)ms, p50=$(get(kv,"p50_ms","?"))ms ($(get(kv,"fps_p50","?")) FPS), alloc=$(get(kv,"max_frame_alloc_bytes","?"))B")
        end
    end
end

main()
