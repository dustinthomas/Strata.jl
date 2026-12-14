# Sysinfo shim. Wasm has no filesystem. Strata S2 is not on this master, so
# the overlay returns 0. performance.memory is the other spec-allowed source
# and is not sampled: it is not RSS, and a live heap figure would move any
# painter that starts reading this sample. Native execution keeps the original
# method.

WasmTarget.@wasm_overlay function Strata.app_sample_rss_mib!(buf::Vector{UInt8})::Float32
    return 0.0f0
end
