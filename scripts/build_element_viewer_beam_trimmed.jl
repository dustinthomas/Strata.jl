# Build a standalone native Element Viewer Beam executable using Julia 1.12's `juliac --trim=safe`.
# Usage: julia --project=. scripts/build_element_viewer_beam_trimmed.jl

include(joinpath(@__DIR__, "trim_build_helper.jl"))
build_trimmed_exe("trimmed standalone Element Viewer Beam binary", ("examples", "element_viewer_beam.jl"), "strata_element_viewer_beam")
