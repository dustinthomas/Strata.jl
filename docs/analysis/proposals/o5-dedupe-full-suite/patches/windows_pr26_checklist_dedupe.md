# Deduplicated Windows Laptop PR #26 Gate Checklist

1. **Pre-run:** `git fetch`, detached worktree, `PROCS_LEFT=none`, SDF cache SHA-256 snapshot, `.\run.ps1 setup-deps`.
2. **Instantiate `examples/shm_worker_env` once** (`68.4 s` warm / `1,248.5 s` cold).
3. **Run `Pkg.test()` ONCE with worker env instantiated** (`1,282.2 s` warm): verifies all 55 test files (`108,213 pass / 14 broken`), `Win32` named-pipe serial/watchdog/baud tests, and `Shm worker solvers step on the instantiated env` (`8/8`).
4. **Verify `@test_skip` at `test_shm_example.jl:913` WITHOUT re-running 54 untouched test files:**
   - Remove `examples/shm_worker_env/Manifest.toml` temporarily (or run in a copy) and run **only `test/test_shm_example.jl`** once (`~30 s` estimate vs `1,261.1 s` full `Pkg.test off`). Confirms `Broken=1` (`examples/shm_worker_env is not instantiated`), saving **`~1,231 s` (`20.5 min`)**.
   - Restore `Manifest.toml`.
5. **Parent-pid supervision & host-kill:**
   - Run manual host-kill harness (`3.6–5.3 s`).
   - Once **O6** splits `test_shm_example.jl` into `_unit.jl`, `_solvers.jl`, and `_supervision.jl`, run `test_shm_example_supervision.jl` x3 (`~34 s` estimate) instead of re-running the `74 s` DE/FFTW solver testset 3 extra times (`315.8 s`), saving **`~282 s` (`4.7 min`)**. (Until O6 lands, keep 3x `test_shm_example.jl` when flake-checking `:1155`.)
6. **Remaining gates unchanged:** `shm-lab-trim`, `4 sims`, `docs`, `app`, `e2e-ui`, `trim`, and post/final SDF & leak checks.
