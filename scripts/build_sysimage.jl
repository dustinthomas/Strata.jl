# Build a PackageCompiler.jl sysimage for Strata.
# Uses an isolated build environment in scripts/sysimage_env so the main
# Strata Project.toml declares only SDL2_jll + FreeType2_jll runtime binaries (no other package dependencies).
# Usage: julia scripts/build_sysimage.jl

using Pkg
include(joinpath(@__DIR__, "trim_build_helper.jl"))

const ROOT = normpath(joinpath(@__DIR__, ".."))
const BUILD_DIR = joinpath(ROOT, "build")
const ENV_DIR = joinpath(@__DIR__, "sysimage_env")
mkpath(BUILD_DIR)
mkpath(ENV_DIR)

Pkg.activate(ENV_DIR)
if Base.find_package("PackageCompiler") === nothing
    println("Installing PackageCompiler into isolated env: $ENV_DIR ...")
    Pkg.add("PackageCompiler")
end

using PackageCompiler

const OUT_SYSIMAGE = joinpath(BUILD_DIR, "strata_sysimage.so")
const WORKLOAD = joinpath(@__DIR__, "precompile_workload.jl")

println("Building PackageCompiler sysimage...")
println("  project : $ROOT")
println("  workload: $WORKLOAD")
println("  output  : $OUT_SYSIMAGE")

t0 = time()
with_clean_tempdir(; prefix = "strata_sysimg_") do workdir
    withenv("TMPDIR" => workdir, "TMP" => workdir, "TEMP" => workdir) do
        create_sysimage(
            [:Strata];
            project = ROOT,
            sysimage_path = OUT_SYSIMAGE,
            precompile_execution_file = WORKLOAD,
        )
    end
end
dt = round(time() - t0; digits = 2)
sz_mb = round(filesize(OUT_SYSIMAGE) / (1024 * 1024); digits = 2)
println("\nDone in $(dt)s -> $OUT_SYSIMAGE ($(sz_mb) MiB)")
