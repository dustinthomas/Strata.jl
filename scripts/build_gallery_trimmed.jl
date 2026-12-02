# Build a standalone native Interactive Widget Gallery executable using Julia 1.12's `juliac --trim=safe`.
# Usage: julia --project=. scripts/build_gallery_trimmed.jl

include(joinpath(@__DIR__, "trim_build_helper.jl"))
build_trimmed_exe("trimmed standalone Widget Gallery binary", ("examples", "widget_gallery.jl"), "strata_gallery")
