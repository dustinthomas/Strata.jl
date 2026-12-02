# Minimal juliac --experimental --trim=safe probe that directly calls
# platform_is_dark_mode() both with and without the timeout_ms keyword argument.
using Strata

function (@main)(args::Vector{String})::Cint
    dark = if length(args) >= 1 && args[1] == "--timeout-zero"
        platform_is_dark_mode(; timeout_ms = 0)
    elseif length(args) >= 1 && args[1] == "--timeout-200"
        platform_is_dark_mode(; timeout_ms = 200)
    else
        platform_is_dark_mode()
    end
    ccall(:puts, Cint, (Cstring,), dark ? "dark_mode=1" : "dark_mode=0")
    return Cint(0)
end
