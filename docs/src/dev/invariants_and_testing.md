```@meta
CurrentModule = Strata
```

# [Invariants & Testing](@id dev_invariants)

## Four Hard Invariants

1. **Concrete `isbits` Types:** Coordinates are `Float32`, colors are packed ARGB8888 `UInt32`; primitives, [`GlyphMetric`](@ref), [`Vertex`](@ref), [`BatchCmd`](@ref), [`LayoutNode`](@ref), and 36-byte [`DrawCommand`](@ref) structs remain `isbits`.
2. **Zero Steady-State Allocations (`@allocated == 0`):** `step_demo!`, `begin_frame!`, `end_frame!`, `tessellate!`, `execute!`, and `render_demo!` allocate `0` bytes per frame.
3. **Zero Dynamic Dispatch (`code_typed`):** Hot paths are statically dispatched with concrete return types and zero `jl_apply_generic` calls.
4. **Zero Dependencies & `--trim=safe`:** Root `Project.toml` has no `[deps]`, and all 8 apps compile cleanly with `juliac --experimental --trim=safe`.

## Verification Gates

| Command | Gate |
| :--- | :--- |
| `julia --startup-file=no --project=. -e 'using Pkg; Pkg.test()'` | Standard Julia `Pkg.test()` runner |
| `./run.sh test` | Unit, `isbits`, layout, `code_typed` dispatch, Dependency Rule, Spec/Slice parity |
| `./run.sh app` | 13/13 Golden Visual Regression + headless CPU `0 B/frame` |
| `./run.sh visual-check` | Render 13 CPU & OpenGL 3.3 Core PNG snapshots (`--cpu-only` for headless CI) |
| `./run.sh docs` | `Documenter.jl` (`checkdocs = :exports`, `doctest = true`, `warnonly = false`) |
| `./run.sh crap` | Per-method CRAP score (`Core CRAP <= 30`) |
| `./run.sh mutate <src/file.jl>` | Scoped AST mutation testing |
| `./run.sh trim` .. `./run.sh shm-lab-trim` | Standalone `--trim=safe` binary builds + headless smoke checks |
| `./run.sh distro-test` | Docker verification across 6 Linux distros + cross-distro binary portability |

## Verified Linux Distributions

All 6 major Linux distributions are verified in Docker (`./run.sh distro-test all`) across `LIBSDL2`/`LIBFREETYPE` + TrueType SDF fonts, `Pkg.test()`, `./run.sh test`, `./run.sh app`, `Xvfb` Mesa `llvmpipe` OpenGL 3.3 Core (`./run.sh visual-check`), `--trim=safe` AOT builds, live `DevClient` attach, and cross-distro Rocky Linux 9 (`glibc 2.34`) portable binary execution:

| Distro | Image | `glibc` |
| :--- | :--- | :---: |
| **Rocky Linux 9** | `rockylinux:9` | `2.34` |
| **Debian 12 (Bookworm)** | `debian:12` | `2.36` |
| **Ubuntu 24.04 LTS** | `ubuntu:24.04` | `2.39` |
| **Fedora 41** | `fedora:41` | `2.40` |
| **Arch Linux** | `archlinux:latest` | `2.44` |
| **openSUSE Tumbleweed** | `opensuse/tumbleweed:latest` | `2.44` |
