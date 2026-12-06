# App Shell, I/O & Settings

Application lifecycle ([`AppConfig`](@ref), [`run_app!`](@ref), [`run_live!`](@ref), [`stop_live!`](@ref), [`LiveHandle`](@ref), [`AppMetrics`](@ref)), trim-safe INI [`SettingsStore`](@ref), non-blocking [`IOPollEndpoint`](@ref) (TCP/UDP/Serial), and built-in [`Strata.DemoState`](@ref) scenes.

```@docs
Strata.DemoState
run_live!
```

```@autodocs
Modules = [Strata]
Private = false
Pages = ["src/settings.jl", "src/io_poll.jl", "src/app_shell.jl", "src/demo_scenes.jl"]
```
