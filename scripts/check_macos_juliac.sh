#!/usr/bin/env bash
# Exercise the ordinary downstream JuliaC path without a system-library preference.
set -euo pipefail
[[ "$(uname -s)" == Darwin ]] || { echo "Run this check on macOS" >&2; exit 1; }
root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cd "$work"
mkdir -p probe/src
cat >probe/Project.toml <<'PROJECT'
name = "BundleProbe"
uuid = "e319071a-bafd-4fc5-80b9-f01edb3cc6cb"

[deps]
Bzip2_jll = "6e34b625-4abd-537c-b88f-471c36dfa7a0"

[compat]
Bzip2_jll = "1.0.10"

[preferences.Strata]
lib_source = "bundled"
PROJECT
cat >probe/src/BundleProbe.jl <<'JULIA'
module BundleProbe
using Strata
function (@main)(args::Vector{String})::Cint
    Strata._TRIM_MAC_FREETYPE || return 1
    lib = Ref{Ptr{Cvoid}}(C_NULL)
    Strata._ft_init(Strata._FT_NULL_PROCS, lib) == 0 || return 2
    return Strata._ft_done(Strata._FT_NULL_PROCS, lib[])
end
end
JULIA
julia --startup-file=no --project=probe -e 'using Pkg; Pkg.develop(path=ARGS[1]); Pkg.status()' "$root"
juliac --output-exe probe_app --bundle bundle --experimental --trim=safe probe
mv bundle "Moved App"
unset JULIA_DEPOT_PATH
mkdir home
HOME="$PWD/home" DYLD_PRINT_LIBRARIES=1 "Moved App/bin/probe_app" 2>loaded.log || {
    cat loaded.log >&2
    exit 1
}
for lib in libSDL2 libfreetype libbz2; do
    grep -E "Moved App/share/julia/artifacts/[0-9a-f]+/lib/${lib}[^/]*[.]dylib" loaded.log
done
