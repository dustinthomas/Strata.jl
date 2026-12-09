# Shared-memory worker environment

Optional Julia project for the stock-Julia ShmWorkbench worker (`examples/shm_worker.jl`). Instantiate it to run Lorenz, Gray-Scott, or the spectrum simulation. Strata's own `Project.toml` depends only on `SDL2_jll` and `FreeType2_jll` (with `Revise` as an optional weakdep). Lorenz and Gray-Scott take `RK4` and `Euler` from OrdinaryDiffEqLowOrderRK so DifferentialEquations 7 and 8 both step.

FFTW.jl binds libfftw, which is GPL. Strata is Apache-2.0. libfftw is loaded only from this optional example environment.
