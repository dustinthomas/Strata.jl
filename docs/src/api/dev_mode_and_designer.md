# Dev Mode & Visual Designer

Engineer Dev Mode ([`DevState`](@ref), [`dev_knob!`](@ref), [`dev_command!`](@ref)), Visual UI Builder ([`DesignScene`](@ref), `SGUI1` serialization, Julia codegen, [`dev_slot!`](@ref)), and live loopback TCP attach ([`DevCodec`](@ref), [`DevServer`](@ref), [`DevClient`](@ref)).

[`dev_knob!`](@ref) and [`dev_command!`](@ref) are exported from `Strata`. The other names on this page are exported from [`Strata.Dev`](@ref) and remain available as `Strata.name`.

```@docs
Strata.Dev
```

```@autodocs
Modules = [Strata]
Private = false
Pages = ["src/dev_state.jl", "src/ui_dev.jl", "src/ui_designer.jl", "src/sgui_format.jl", "src/sgui_codegen.jl", "src/dev_protocol.jl", "src/dev_bridge.jl"]
```
