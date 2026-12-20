include(joinpath(@__DIR__, "trim_build_helper.jl"))
build_trimmed_exe("Fab operations", ("examples", "fab.jl"), "strata_fab")
