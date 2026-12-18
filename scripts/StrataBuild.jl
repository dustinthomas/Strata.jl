"""Build-time utilities for downstream applications. Load only from packaging scripts."""
module StrataBuild

include("trim_build_helper.jl")

"""
    bundle_native_dependencies!(bundle; project=dirname(Base.active_project()))

Stage SDL2, FreeType and their resolved non-system dependencies in an existing
macOS JuliaC bundle. Return the staged filenames. Run after JuliaC and before
distribution signing. The executable must already search its sibling ../lib.
"""
function bundle_native_dependencies!(bundle::AbstractString;
                                     project::AbstractString = dirname(Base.active_project()))
    Sys.isapple() || throw(ArgumentError("JuliaC native library staging requires macOS"))
    root = abspath(project)
    isfile(joinpath(root, "Project.toml")) || throw(ArgumentError("Missing Project.toml in $root"))
    dir = abspath(bundle)
    for subdir in ("bin", "lib")
        path = joinpath(dir, subdir)
        isdir(path) && !islink(path) || throw(ArgumentError("Expected a JuliaC bundle directory at $path"))
    end
    return _macos_ensure_trim_dylibs!(root, dir)
end

end
