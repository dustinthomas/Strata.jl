# ADR-0001: Static-Dispatch `DrawList`, Zero-Allocation `isbits` Primitives, & `juliac --trim=safe` AOT

- **Status:** Accepted
- **Date:** 2026-11-21
- **Scope:** Core architecture, rendering backends, and native distribution of `StaticGfx`

## Context

Interactive GUIs and 2D games in Julia typically suffer from two runtime failure modes:
1. **Cold-start JIT latency (TTFF)** and **mid-frame compilation stutter** when functions dispatch over dynamic or abstract containers (`Vector{AbstractPrimitive}`, `Vector{AbstractWidget}`).
2. **GC pause spikes** from per-frame heap allocations inside layout, text formatting, or rendering loops.

At the same time, Julia's multiple dispatch and parametric `Tuple` types offer zero-cost extensibility if hot boundaries stay concrete and free of runtime dynamic dispatch.

## Decision

1. **Concrete `isbits` Primitives & Flat `DrawList`**:
   - Represent all coordinates in `Float32` and colors as packed ARGB8888 `UInt32` (`ColorRGBA`).
   - Keep the public API ergonomic via multiple dispatch (`draw!(list, primitive, style)`, `hit_test(shape, pt)`), while lowering immediately into a pre-allocated reusable `Vector{DrawCommand}` of 40-byte `isbits` tagged commands (`DrawList`).
2. **Static Tuple-Parametric Layout (`src/layout.jl`)**:
   - Containers (`HStack`, `VStack`, `ZStack`, `CardBox`, `FlexItem`) parameterize on concrete `Tuple` types so bottom-up `measure` and top-down `layout_emit!` specialize away at compile time with 0 heap allocations and 0 dynamic dispatch.
3. **Clean Architecture Separation & Direct System `ccall`**:
   - Isolate Core types, layout, and `DrawList` generation from adapters (`ttf_atlas.jl`, CPU `rasterizer.jl`, `tiled_rasterizer.jl`, `gl_backend.jl`) and the SDL2 platform shell (`sdl.jl`).
   - Bind directly to system `libSDL2-2.0.so.0`, `libfreetype.so.6`, and OpenGL 3.3 Core via `ccall`, keeping `Project.toml` zero-dependency and compatible with `juliac --experimental --trim=safe`.
   - Use libc stdio/file primitives (`fopen`/`fprintf`/`fwrite`/`fclose`) in trim-reachable paths where `Base.open` varargs closures violate `--trim=safe`.

## Invariants Locked

- Zero external runtime dependencies in `Project.toml`.
- Core files (`types.jl`, `font.jl`, `drawlist.jl`, `widgets.jl`, `layout.jl`) remain free of OS/windowing/FFI calls and `Framebuffer` internals (enforced in `test/runtests.jl`).
- Steady-state frame render/layout/tessellation paths allocate `0` bytes (`@allocated == 0`) and contain zero dynamic calls under `code_typed`.
- `./run.sh trim` must compile `examples/demo.jl` cleanly under `juliac --experimental --trim=safe`.

## Consequences & Measured Baselines

- **Pros:**
  - Single `DrawList` drives single-threaded CPU, multithreaded tiled CPU, and OpenGL 3.3 GPU backends identically.
  - Measured `1280×720` baseline on Linux x86_64: `~2.7 MiB` standalone trimmed binary (`build/staticgfx_demo`), `~497 ms` wall TTFF vs `~2,260 ms` stock Julia (`~1,918 ms` `PackageCompiler` sysimage), `0 B` steady-state allocations/frame, and `~590 FPS` (CPU Scene 1) / `>1,000 FPS` (GL Scene 4).
- **Trade-offs:**
  - UI trees with runtime-dynamic structure require explicit flat/homogeneous buffers or view-model snapshots rather than `Vector{Any}`.
  - Direct C ABI struct offsets in `sdl.jl` and `ttf_atlas.jl` target 64-bit Linux (x86_64) SDL2 / FreeType 2 layouts.
