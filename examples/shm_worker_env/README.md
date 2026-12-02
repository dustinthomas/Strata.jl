# Shared-memory worker environment

Optional Julia project for the stock-Julia ShmWorkbench worker (`examples/shm_worker.jl`). Instantiate it to run Lorenz, Gray-Scott, or the spectrum simulation. Strata's own package has no package dependencies.

FFTW.jl binds libfftw, which is GPL. Strata is Apache-2.0. libfftw is loaded only from this optional example environment.
