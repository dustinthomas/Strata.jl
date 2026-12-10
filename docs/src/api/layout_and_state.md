# Layout & State

Flat 2-pass layout engine ([`UIContext`](@ref), [`LayoutBuffer`](@ref)), retained [`WidgetStateStore`](@ref), [`Theme`](@ref), [`OverlayQueue`](@ref), containers (`HStack`, `VStack`, `Grid`, `Form`, `Scroll`, `Split`, `Modal`, `DockSpace`), and glassmorphism panels ([`GlassStyle`](@ref), [`glass_style`](@ref), [`begin_glass_panel!`](@ref), [`ui_glass_panel!`](@ref), [`NODE_GLASS_PANEL`](@ref); see [Glassmorphism](@ref guide_glassmorphism)).

```@autodocs
Modules = [Strata]
Private = false
Pages = ["src/ui_state.jl", "src/ui_overlays.jl", "src/layout_engine.jl", "src/ui_containers.jl", "src/ui_glass.jl"]
```
