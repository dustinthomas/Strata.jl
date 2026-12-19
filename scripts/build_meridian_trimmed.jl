include(joinpath(@__DIR__, "trim_build_helper.jl"))
build_trimmed_exe("Meridian solar production", ("examples", "meridian.jl"), "strata_meridian")
