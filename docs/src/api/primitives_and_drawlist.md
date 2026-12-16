# Primitives & DrawList

Core `isbits` geometry, colors, styles, [`DrawList`](@ref), [`SnapshotBridge`](@ref), composite [`draw!`](@ref) widgets, and glassmorphism primitives ([`GlassStyle`](@ref), [`draw_glass!`](@ref), [`GradientFill`](@ref), [`GradientStroke`](@ref), [`DropShadow`](@ref), [`GlowRect`](@ref), [`BackdropBlur`](@ref), [`RoundedClip`](@ref), [`set_rounded_clip!`](@ref); see [Glassmorphism](@ref guide_glassmorphism)).

`draw!` appends primitives. [`push_cmd!`](@ref) and [`push_texture!`](@ref) append raw draw-list slots. [`reset!`](@ref) is only [`DrawList`](@ref). [`clear!`](@ref) is only [`Framebuffer`](@ref). The `push_`, `reset!`, and `clear!` prefixes name layers. They are not synonyms to rename into each other.

```@autodocs
Modules = [Strata]
Private = false
Pages = ["src/types.jl", "src/drawlist.jl", "src/snapshot.jl", "src/widgets.jl"]
```
