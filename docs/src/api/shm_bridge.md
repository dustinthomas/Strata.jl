# Shared-Memory Bridge

Zero-copy cross-process shared-memory IPC ([`ShmSpec`](@ref), [`ShmLayout`](@ref), [`ShmBridge`](@ref)) connecting `--trim=safe` UIs with stock-Julia worker processes.

```@autodocs
Modules = [Strata]
Private = false
Pages = ["src/shm_protocol.jl", "src/shm_bridge.jl"]
```
