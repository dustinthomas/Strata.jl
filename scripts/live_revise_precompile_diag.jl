# Time a cold precompile of the live-edit child project.
#
# ./run.sh test does not run this file. It does not kill the process at 600s:
# the printed seconds are the measurement, including a total above 600.
#
#   julia --startup-file=no scripts/live_revise_precompile_diag.jl
#
# The inner process gets a fresh depot. STRATA_LIBFREETYPE and PATH are left
# as they are in the caller, so this matches the official Windows env apart
# from that depot. A fresh depot has to download Revise.

const _DIAG_INNER = get(ENV, "STRATA_REVISE_DIAG_INNER", "") == "1"

function _diag_say(line::AbstractString)::Nothing
    println(line)
    flush(stdout)
    return nothing
end

if !_DIAG_INNER
    root = normpath(joinpath(@__DIR__, ".."))
    td = mktempdir()
    depot = joinpath(td, "depot")
    env = joinpath(td, "env")
    mkdir(depot)
    mkdir(env)
    cp(joinpath(root, "test", "Project.toml"), joinpath(env, "Project.toml"))
    sep = Sys.iswindows() ? ';' : ':'
    load_path = join(["@", "@stdlib"], sep)
    cmd = `$(Base.julia_cmd()) --startup-file=no --project=$(env) $(@__FILE__)`
    _diag_say("diag_phase spawning fresh depot")
    withenv(
        "JULIA_DEPOT_PATH" => depot,
        "JULIA_LOAD_PATH" => load_path,
        "STRATA_REVISE_DIAG_INNER" => "1",
        "STRATA_REVISE_DIAG_ROOT" => root,
    ) do
        run(cmd)
    end
else
    import Pkg
    root = get(ENV, "STRATA_REVISE_DIAG_ROOT", normpath(joinpath(@__DIR__, "..")))
    t0 = time()
    _diag_say("diag_phase before_instantiate")
    Pkg.develop(path = root)
    Pkg.instantiate()
    _diag_say("instantiate_s=" * string(round(time() - t0; digits = 3)))
    t1 = time()
    _diag_say("diag_phase before_precompile")
    Pkg.precompile()
    _diag_say("precompile_s=" * string(round(time() - t1; digits = 3)))
    t2 = time()
    _diag_say("diag_phase before_using_revise")
    using Revise
    _diag_say("using_revise_s=" * string(round(time() - t2; digits = 3)))
    _diag_say("total_s=" * string(round(time() - t0; digits = 3)))
end
