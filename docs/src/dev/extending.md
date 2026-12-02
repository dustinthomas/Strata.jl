```@meta
CurrentModule = Strata
```

# [Extending Strata](@id dev_extending)

## Adding a New 2D Primitive

1. Define an `isbits` `struct MyPrim <: AbstractPrimitive` in `src/types.jl` using `Float32` coordinates.
2. Add a [`CmdKind`](@ref) tag (or reuse an existing [`DrawCommand`](@ref) encoding) and implement `draw!(list::DrawList, p::MyPrim, s::Fill|Stroke)` in `src/drawlist.jl`.
3. Implement `rasterize!(fb::Framebuffer, ...)` in `src/rasterizer.jl`, `_cmd_y_bounds` in `src/tiled_rasterizer.jl`, and triangle tessellation in `tessellate!` (`src/gl_backend.jl`).
4. Add `isbits`, pixel-parity, and `assert_zero_dynamic_dispatch` tests in `test/runtests.jl`.

## Adding a New Immediate-Mode Widget

1. Keep widget logic in Core (`src/ui_widgets.jl` or `src/ui_controls.jl`) with zero I/O, zero `ccall`, and zero `Framebuffer`.
2. Add a [`NodeKind`](@ref) if it requires custom drawing in `src/layout_engine.jl`, or compose existing containers/leaves (`begin_hstack!`, `ui_rect!`, `ui_label!`, `ui_button!`).
3. Store any cross-frame state in [`WidgetStateStore`](@ref) or a preallocated mutable state struct (no per-frame `Vector` or `String` allocations).
4. Export the new symbol in `src/Strata.jl`, add a standard Julia docstring in its defining file, and verify `missing_docs=0` and `./run.sh docs`.

## Adding a New `IOPollEndpoint` Transport

Implement non-blocking open/poll/read/write helpers in `src/io_poll.jl` using OS socket/descriptor primitives (`Platform` helpers in `src/platform.jl`) without `Threads.@spawn` or `sleep()`.
