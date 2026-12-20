# Layout & State

Flat 2-pass layout engine ([`UIContext`](@ref), [`LayoutBuffer`](@ref)), retained [`WidgetStateStore`](@ref), [`Theme`](@ref), [`OverlayQueue`](@ref), containers ([`begin_hstack!`](@ref), [`begin_vstack!`](@ref), [`begin_grid!`](@ref), [`begin_form!`](@ref), [`begin_scroll!`](@ref), [`begin_split!`](@ref), [`begin_modal!`](@ref), [`DockSpace`](@ref)), and glassmorphism panels ([`GlassStyle`](@ref), [`glass_style`](@ref), [`begin_glass_panel!`](@ref), [`ui_glass_panel!`](@ref), `NODE_GLASS_PANEL`; see [Glassmorphism](@ref guide_glassmorphism)).

```@autodocs
Modules = [Strata]
Private = false
Pages = ["src/ui_state.jl", "src/ui_overlays.jl", "src/layout_engine.jl", "src/ui_containers.jl", "src/ui_accessibility.jl", "src/ui_glass.jl"]
```
