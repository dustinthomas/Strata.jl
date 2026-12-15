# Shared-Memory Bridge

Zero-copy cross-process shared-memory IPC ([`ShmSpec`](@ref), [`ShmLayout`](@ref), [`ShmBridge`](@ref)) connecting `--trim=safe` UIs with stock-Julia worker processes.

Wire names ([`SHM_MAGIC`](@ref), [`ShmLayout`](@ref), [`ShmCommand`](@ref), [`compute_shm_layout`](@ref)) are exported from [`Strata.Shm`](@ref) and remain available as `Strata.name`. `SHM_VERSION` stays exported from `Strata`.

```@docs
Strata.Shm
```

```@autodocs
Modules = [Strata]
Private = false
Pages = ["src/shm_protocol.jl", "src/shm_bridge.jl"]
```
