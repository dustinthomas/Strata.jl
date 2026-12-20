#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

usage() {
    cat <<'EOF'
Usage: ./run.sh <subcommand> [args...]

Subcommands:
  check-fast, check-affected, check-full, check-integration  Local Linux verification (see --help)
  test            Run full unit, invariant, dependency-rule, and dispatch suite
  test-png-bounds Run test/test_png_decode.jl with --check-bounds=yes
  prepush [args]  Run fast additive pre-push sanity checks (never replaces a gate)
  app             Run golden visual regression + headless CPU zero-alloc checks
  e2e-ui          Run deterministic multi-frame synthetic InputState E2E UI replay (CPU + GL)
  visual-check    Render headless CPU & OpenGL 3.3 Core UI snapshots into build/ui_snapshots/
  visual-matrix   Check responsive layout and CPU, tiled CPU and GL rendering (--cpu-only, --snapshots)
  distro-test     Run Docker verification across Linux distros (all|rocky|debian|ubuntu|fedora|arch|opensuse)
  docs            Build and verify Documenter.jl HTML documentation in docs/build/
  docs-assets     Generate reproducible PNG screenshots and MP4 clips for the User Manual
  gallery-assets  Generate scripted MP4 + WebP assets for the Showcase Gallery
  trim            Build juliac --trim=safe standalone binary and smoke-check it
  crap [args...]  Compute per-method CRAP scores (CC + LCOV coverage; Core <= 30)
  mutate [args..] Run scoped AST mutation testing on a pure-logic src/ file
  sysimage        Build PackageCompiler.jl sysimage in scripts/sysimage_env
  bench           Run AOT vs Stock Julia TTFF & throughput benchmark
  bench-backends  Run CPU vs Tiled CPU vs OpenGL 3.3 GPU backend benchmark
  demo [args...]  Launch interactive demo (uses build/strata_demo if built)
  gallery [args]  Launch the interactive Widget & M11–M12 Gallery (uses build/strata_gallery if built)
  gallery-trim    Build juliac --trim=safe standalone Widget Gallery binary and smoke-check it
  fab [args]      Launch Equipment Status and Active Lots (--dark for dark mode)
  fab-trim        Verify standalone virtual tables on CPU, tiled CPU and GL
  meridian [args] Launch the responsive solar production showcase
  meridian-trim   Build and verify the standalone Meridian UI on CPU, tiled CPU and GL
  showcase [args] Launch the Complete Platform Showcase (M1–M13, uses build/strata_showcase if built)
  showcase-trim   Build juliac --trim=safe standalone Complete Platform Showcase and smoke-check it
  rga [args...]   Launch the RGA Spectrum Analyzer (uses build/strata_rga if built)
  rga-trim        Build juliac --trim=safe standalone RGA binary and smoke-check it
  vacuum [args..] Launch the Live Vacuum Telemetry Monitor (uses build/strata_vacuum if built)
  vacuum-trim     Build juliac --trim=safe standalone Vacuum Monitor binary and smoke-check it
  vtools [args..] Launch the Vacuum Units & Gauge Utility (uses build/strata_vtools if built)
  vtools-trim     Build juliac --trim=safe standalone Vacuum Tools binary and smoke-check it
  plife [args..]  Launch the ParticleLife 2D Simulation (uses build/strata_plife if built)
  plife-trim      Build juliac --trim=safe standalone ParticleLife binary and smoke-check it
  starship [args] Launch the Glassmorphism Starship Console (uses build/strata_starship if built)
  starship-trim   Build juliac --trim=safe standalone Starship Console binary and smoke-check it
  hmi [args...]   Launch the Vacuum & Thermal Process HMI (uses build/strata_hmi if built)
  hmi-trim        Build juliac --trim=safe standalone Process HMI binary and smoke-check it
  element-viewer  Launch the Periodic Table Element Viewer
  studio [args..] Launch Strata Studio / Inspector (uses build/strata_studio if built)
  studio-trim     Build juliac --trim=safe standalone Studio binary and smoke-check it
  shm-lab [args]  Launch ShmWorkbench (trimmed UI + stock-Julia worker; uses build/strata_shm_workbench if built)
  shm-lab-trim    Build juliac --trim=safe standalone ShmWorkbench binary and smoke-check 2-process IPC
  shm-sysimage    Build precompiled PackageCompiler.jl sysimage for the ShmWorkbench stock-Julia worker
  package <app>   Package a --trim=safe app + runtime libs into a portable bundle in build/dist/
  help            Show this help message
EOF
}

_STRATA_TMP_BASE=""
_STRATA_TMP_PREFIX=""
_STRATA_TMP_DIR=""

safe_temp_dir() {
    local cand="${TMPDIR:-}"
    while [[ "$cand" == */ ]]; do
        cand="${cand%/}"
    done
    if [[ -n "$cand" && "$cand" == /* && "/$cand/" != */../* && ! -L "$cand" && -d "$cand" && -w "$cand" ]]; then
        printf '%s\n' "$cand"
        return 0
    fi
    if [[ ! -L "/tmp" || -d "/tmp" ]] && [[ -d "/tmp" && -w "/tmp" ]]; then
        printf '/tmp\n'
        return 0
    fi
    echo "ERROR: no valid writable temporary directory" >&2
    return 1
}

_cleanup_strata_tmp() {
    if [[ -n "${_STRATA_TMP_DIR:-}" && -n "${_STRATA_TMP_BASE:-}" && -n "${_STRATA_TMP_PREFIX:-}" ]]; then
        case "$_STRATA_TMP_DIR" in
            "$_STRATA_TMP_BASE/${_STRATA_TMP_PREFIX}."*)
                if [[ -d "$_STRATA_TMP_DIR" && ! -L "$_STRATA_TMP_DIR" ]]; then
                    rm -rf -- "$_STRATA_TMP_DIR"
                fi
                ;;
        esac
    fi
    _STRATA_TMP_DIR=""
}

run_in_clean_tmp() {
    local prefix="$1"
    shift
    _STRATA_TMP_BASE="$(safe_temp_dir)"
    _STRATA_TMP_PREFIX="$prefix"
    _STRATA_TMP_DIR="$(mktemp -d -- "$_STRATA_TMP_BASE/${prefix}.XXXXXX")"
    trap '_cleanup_strata_tmp' EXIT
    trap '_cleanup_strata_tmp; exit 130' INT
    trap '_cleanup_strata_tmp; exit 143' TERM
    trap '_cleanup_strata_tmp; exit 129' HUP
    local rc=0
    TMPDIR="$_STRATA_TMP_DIR" TMP="$_STRATA_TMP_DIR" TEMP="$_STRATA_TMP_DIR" "$@" || rc=$?
    _cleanup_strata_tmp
    trap - EXIT INT TERM HUP
    return "$rc"
}

check_zero_alloc_headless() {
    local label="$1"
    shift
    local out
    out="$("$@")"
    printf '%s\n' "$out"
    if ! printf '%s\n' "$out" | grep -q '^max_frame_alloc_bytes=0$'; then
        echo "ERROR: $label failed zero-allocation gate (expected max_frame_alloc_bytes=0)" >&2
        return 1
    fi
}

check_live_headless() {
    local label="$1"
    local min_delta="$2"
    local require_moved="$3"
    shift 3
    local out
    out="$("$@")"
    printf '%s\n' "$out"
    if ! printf '%s\n' "$out" | grep -q '^max_frame_alloc_bytes=0$'; then
        echo "ERROR: $label failed zero-allocation gate (expected max_frame_alloc_bytes=0)" >&2
        return 1
    fi
    local delta
    delta="$(printf '%s\n' "$out" | sed -n 's/^sim_steps_delta=//p' | tail -n1)"
    if [[ -z "$delta" || "$delta" -lt "$min_delta" ]]; then
        echo "ERROR: $label failed live progression gate (expected sim_steps_delta >= $min_delta, got '${delta:-none}')" >&2
        return 1
    fi
    if [[ "$require_moved" -eq 1 ]]; then
        if ! printf '%s\n' "$out" | grep -q '^particles_moved=1$'; then
            echo "ERROR: $label failed particle motion gate (expected particles_moved=1)" >&2
            return 1
        fi
    fi
}

# Session is the 4th whitespace field after the last ") " in /proc/<pid>/stat.
# comm may contain ")" and spaces, so the split cannot stop at the first ") ".
# A session leader is session == pid. `set --` is not function-local.
strata_stat_session_is_leader() {
    local stat_line="$1"
    local pid="$2"
    local rest
    rest="${stat_line##*) }"
    (
        set -- $rest
        [ "$4" = "$pid" ]
    )
}

check_dark_mode_setsid_cleanup() {
    if ! command -v setsid >/dev/null 2>&1; then
        echo "ERROR: setsid is required on Linux to verify dark_mode_probe timeout cleanup" >&2
        return 1
    fi
    local dm_td="$TMPDIR"
    local dm_pidfile="$dm_td/setsid_gc.pid"
    local dm_alivefile="$dm_td/setsid_gc.alive"
    local dm_parser="$dm_td/strata_stat_session_is_leader.sh"
    declare -f strata_stat_session_is_leader > "$dm_parser" || return 1
    cat > "$dm_td/gsettings" <<'EOF' || return 1
#!/bin/sh
setsid /bin/sh -c '
    parser="$1"
    pidf="$2"
    alivef="$3"
    . "$parser" || exit 1
    pid="$$"
    if [ -n "${STRATA_TEST_PAREN_COMM:-}" ]; then
        printf '\''x) 1 2 3'\'' > "/proc/$pid/comm" || exit 1
    fi
    read -r stat_line < "/proc/$pid/stat" || exit 1
    strata_stat_session_is_leader "$stat_line" "$pid" || exit 1
    printf "%s\n" "$pid" > "$pidf"
    printf "alive\n" > "$alivef"
    exec sleep 10
' _ "$STRATA_TEST_PARSER" "$STRATA_TEST_GCPID_FILE" "$STRATA_TEST_GCALIVE_FILE" >/dev/null 2>&1 &
wait
EOF
    chmod +x "$dm_td/gsettings" || return 1
    local dm_setsid
    dm_setsid="$(PATH="$dm_td:$PATH" STRATA_THEME= GTK_THEME= \
        STRATA_TEST_GCPID_FILE="$dm_pidfile" \
        STRATA_TEST_GCALIVE_FILE="$dm_alivefile" \
        STRATA_TEST_PARSER="$dm_parser" \
        ./build/strata_dark_mode_probe --timeout-200)" || return 1
    local dm_gc_pid
    dm_gc_pid="$(cat "$dm_pidfile" 2>/dev/null || true)"
    local dm_gc_alive
    dm_gc_alive="$(cat "$dm_alivefile" 2>/dev/null || true)"
    local dm_gc_dead=0
    if [[ -n "$dm_gc_pid" && "$dm_gc_pid" =~ ^[1-9][0-9]*$ && "$dm_gc_pid" -gt 1 ]]; then
        local dm_st
        for _ in $(seq 1 40); do
            if ! kill -0 "$dm_gc_pid" 2>/dev/null; then
                dm_gc_dead=1
                break
            fi
            if [[ -r "/proc/$dm_gc_pid/stat" ]]; then
                dm_st="$(sed -n 's/.*) \([A-Za-z]\).*/\1/p' "/proc/$dm_gc_pid/stat" 2>/dev/null || true)"
                if [[ "$dm_st" == "Z" || "$dm_st" == "X" ]]; then
                    dm_gc_dead=1
                    break
                fi
            else
                dm_gc_dead=1
                break
            fi
            sleep 0.01
        done
        if [[ "$dm_gc_dead" -ne 1 ]]; then
            kill -9 "$dm_gc_pid" 2>/dev/null || true
        fi
    fi
    if [[ "$dm_setsid" != "dark_mode=0" || "$dm_gc_alive" != "alive" || -z "$dm_gc_pid" || ! "$dm_gc_pid" =~ ^[1-9][0-9]*$ || "$dm_gc_pid" -le 1 || "$dm_gc_dead" -ne 1 ]]; then
        echo "ERROR: trimmed dark_mode probe failed setsid timeout cleanup (out='$dm_setsid' pid='$dm_gc_pid' alive='${dm_gc_alive:-none}' dead=$dm_gc_dead)" >&2
        return 1
    fi
    printf 'dark_mode_probe_setsid: out=%s pid=%s alive=%s dead=%s\n' "$dm_setsid" "$dm_gc_pid" "$dm_gc_alive" "$dm_gc_dead"
}

cmd="${1:-help}"
case "$cmd" in
    check-fast|check-affected|check-full|check-integration)
        shift
        exec python3 scripts/verify.py "${cmd#check-}" "$@"
        ;;
    test)
        if [[ -z "${STRATA_TEST_JOBS:-}" || "${STRATA_TEST_JOBS}" == "1" ]]; then
            julia --startup-file=no --project=. test/runtests.jl
        elif [[ "${STRATA_TEST_JOBS}" =~ ^[2-9][0-9]*$ || "${STRATA_TEST_JOBS}" =~ ^1[0-9]+$ ]]; then
            julia --startup-file=no --project=. test/jobs_runner.jl
        else
            echo "ERROR: Invalid STRATA_TEST_JOBS='${STRATA_TEST_JOBS}': expected positive integer >= 1" >&2
            exit 2
        fi
        ;;
    test-png-bounds)
        julia --startup-file=no --check-bounds=yes --project=. test/test_png_decode.jl
        ;;
    prepush)
        shift
        julia --startup-file=no --project=. scripts/prepush_check.jl "$@"
        ;;
    app)
        julia --startup-file=no --project=. test/visual_regression.jl
        check_zero_alloc_headless "scene=1 cpu" \
            julia --startup-file=no --project=. examples/demo.jl --headless --backend=cpu --scene=1 --frames=30
        check_zero_alloc_headless "scene=4 cpu" \
            julia --startup-file=no --project=. examples/demo.jl --headless --backend=cpu --scene=4 --frames=20
        ;;
    trim)
        run_in_clean_tmp strata_trim_run julia --startup-file=no --project=. scripts/build_trimmed.jl
        check_zero_alloc_headless "trimmed binary scene=1 cpu" \
            ./build/strata_demo --headless --backend=cpu --scene=1 --frames=10
        ./build/strata_demo --trim-probe
        run_in_clean_tmp strata_trim_run julia --startup-file=no --project=. scripts/build_dark_mode_probe.jl
        dm_dark="$(STRATA_THEME=dark GTK_THEME= ./build/strata_dark_mode_probe)"
        dm_light="$(STRATA_THEME=light GTK_THEME=Adwaita-dark ./build/strata_dark_mode_probe)"
        dm_gtk="$(STRATA_THEME= GTK_THEME=Adwaita-dark ./build/strata_dark_mode_probe)"
        dm_default="$(STRATA_THEME= GTK_THEME= ./build/strata_dark_mode_probe)"
        dm_t0="$(STRATA_THEME= GTK_THEME= ./build/strata_dark_mode_probe --timeout-zero)"
        dm_t200="$(STRATA_THEME= GTK_THEME= ./build/strata_dark_mode_probe --timeout-200)"
        printf 'dark_mode_probe: dark=%s light=%s gtk=%s default=%s t0=%s t200=%s\n' \
            "$dm_dark" "$dm_light" "$dm_gtk" "$dm_default" "$dm_t0" "$dm_t200"
        if [[ "$dm_dark" != "dark_mode=1" || "$dm_light" != "dark_mode=0" || "$dm_gtk" != "dark_mode=1" ]]; then
            echo "ERROR: trimmed dark_mode probe failed env precedence check" >&2
            exit 1
        fi
        if [[ "$dm_default" != "dark_mode=0" && "$dm_default" != "dark_mode=1" ]]; then
            echo "ERROR: trimmed dark_mode probe failed default probe check (got '$dm_default')" >&2
            exit 1
        fi
        if [[ "$dm_t0" != "dark_mode=0" ]]; then
            echo "ERROR: trimmed dark_mode probe failed timeout_ms=0 check (got '$dm_t0')" >&2
            exit 1
        fi
        if [[ "$dm_t200" != "dark_mode=0" && "$dm_t200" != "dark_mode=1" ]]; then
            echo "ERROR: trimmed dark_mode probe failed timeout_ms=200 check (got '$dm_t200')" >&2
            exit 1
        fi
        if [[ "$(uname -s)" == Linux ]]; then
            run_in_clean_tmp strata_dm_setsid check_dark_mode_setsid_cleanup
        fi
        run_in_clean_tmp strata_trim_run julia --startup-file=no --project=. scripts/build_png_probe_trimmed.jl
        run_in_clean_tmp strata_png_probe ./build/strata_png_probe
        ;;
    crap)
        shift
        julia --startup-file=no --project=. scripts/crap_score.jl --strict-core "$@"
        ;;
    mutate)
        shift
        julia --startup-file=no --project=. tools/mutate/mutate.jl "$@"
        ;;
    sysimage)
        julia --startup-file=no scripts/build_sysimage.jl
        ;;
    shm-sysimage)
        shift
        julia --startup-file=no --project=. scripts/build_shm_worker_sysimage.jl "$@"
        ;;
    bench)
        julia --startup-file=no --project=. scripts/benchmark.jl
        ;;
    bench-backends)
        julia --startup-file=no --project=. scripts/bench_backends.jl
        ;;
    demo)
        shift
        if [[ -x "./build/strata_demo" ]]; then
            exec ./build/strata_demo "$@"
        else
            exec julia --startup-file=no --project=. examples/demo.jl "$@"
        fi
        ;;
    gallery-trim)
        run_in_clean_tmp strata_trim_run julia --startup-file=no --project=. scripts/build_gallery_trimmed.jl
        check_zero_alloc_headless "trimmed gallery cpu" \
            ./build/strata_gallery --headless --backend=cpu --frames=20
        check_zero_alloc_headless "trimmed gallery gl" \
            ./build/strata_gallery --headless --backend=gl --frames=20
        ;;
    gallery)
        shift
        if [[ -x "./build/strata_gallery" ]]; then
            exec ./build/strata_gallery --backend=gl --idle-wait "$@"
        else
            exec julia --startup-file=no --project=. examples/widget_gallery.jl --backend=gl --idle-wait "$@"
        fi
        ;;
    fab)
        shift
        if [[ -x "./build/strata_fab" ]]; then
            exec ./build/strata_fab "$@"
        fi
        exec julia --startup-file=no --project=. examples/fab.jl "$@"
        ;;
    fab-trim)
        julia --startup-file=no --project=. scripts/build_fab_trimmed.jl
        for backend in cpu tiled gl; do
            check_zero_alloc_headless "trimmed Fab operations $backend" \
                ./build/strata_fab --headless --backend="$backend" --frames=20
        done
        ;;
    meridian)
        shift
        if [[ -x "./build/strata_meridian" ]]; then
            exec ./build/strata_meridian "$@"
        fi
        exec julia --startup-file=no --project=. examples/meridian.jl "$@"
        ;;
    meridian-trim)
        julia --startup-file=no --project=. scripts/build_meridian_trimmed.jl
        for backend in cpu tiled gl; do
            check_zero_alloc_headless "trimmed Meridian $backend" \
                ./build/strata_meridian --headless --backend="$backend" --frames=20
        done
        ;;
    showcase-trim)
        julia --startup-file=no --project=. scripts/build_showcase_trimmed.jl
        check_zero_alloc_headless "trimmed showcase cpu" \
            ./build/strata_showcase --headless --backend=cpu --frames=20
        check_zero_alloc_headless "trimmed showcase gl" \
            ./build/strata_showcase --headless --backend=gl --frames=20
        ;;
    showcase)
        shift
        if [[ -x "./build/strata_showcase" ]]; then
            exec ./build/strata_showcase --backend=gl --idle-wait "$@"
        else
            exec julia --startup-file=no --project=. examples/showcase.jl --backend=gl --idle-wait "$@"
        fi
        ;;
    rga-trim)
        run_in_clean_tmp strata_trim_run julia --startup-file=no --project=. scripts/build_rga_trimmed.jl
        check_zero_alloc_headless "trimmed rga cpu" \
            ./build/strata_rga --headless --backend=cpu --frames=20
        check_zero_alloc_headless "trimmed rga gl" \
            ./build/strata_rga --headless --backend=gl --frames=20
        ;;
    rga)
        shift
        if [[ -x "./build/strata_rga" ]]; then
            exec ./build/strata_rga --backend=gl --idle-wait "$@"
        else
            exec julia --startup-file=no --project=. examples/rga_viewer.jl --backend=gl --idle-wait "$@"
        fi
        ;;
    vacuum-trim)
        run_in_clean_tmp strata_trim_run julia --startup-file=no --project=. scripts/build_vacuum_trimmed.jl
        check_live_headless "trimmed vacuum cpu" 20 0 \
            ./build/strata_vacuum --headless --backend=cpu --frames=20
        check_live_headless "trimmed vacuum gl" 20 0 \
            ./build/strata_vacuum --headless --backend=gl --frames=20
        ;;
    vacuum)
        shift
        if [[ -x "./build/strata_vacuum" ]]; then
            exec ./build/strata_vacuum --backend=gl "$@"
        else
            exec julia --startup-file=no --project=. examples/vacuum_monitor.jl --backend=gl "$@"
        fi
        ;;
    vtools-trim)
        run_in_clean_tmp strata_trim_run julia --startup-file=no --project=. scripts/build_vtools_trimmed.jl
        check_zero_alloc_headless "trimmed vtools cpu" \
            ./build/strata_vtools --headless --backend=cpu --frames=20
        check_zero_alloc_headless "trimmed vtools gl" \
            ./build/strata_vtools --headless --backend=gl --frames=20
        ;;
    vtools)
        shift
        if [[ -x "./build/strata_vtools" ]]; then
            exec ./build/strata_vtools --backend=gl --idle-wait "$@"
        else
            exec julia --startup-file=no --project=. examples/vacuum_tools.jl --backend=gl --idle-wait "$@"
        fi
        ;;
    plife-trim)
        run_in_clean_tmp strata_trim_run julia --startup-file=no --project=. scripts/build_plife_trimmed.jl
        check_live_headless "trimmed plife cpu" 20 1 \
            ./build/strata_plife --headless --backend=cpu --frames=20
        check_live_headless "trimmed plife gl" 20 1 \
            ./build/strata_plife --headless --backend=gl --frames=20
        ;;
    plife)
        shift
        if [[ -x "./build/strata_plife" ]]; then
            exec ./build/strata_plife --backend=gl "$@"
        else
            exec julia --startup-file=no --project=. examples/particle_life.jl --backend=gl "$@"
        fi
        ;;
    starship-trim)
        run_in_clean_tmp strata_trim_run julia --startup-file=no --project=. scripts/build_starship_trimmed.jl
        check_live_headless "trimmed starship cpu" 20 0 \
            ./build/strata_starship --headless --backend=cpu --frames=20
        check_live_headless "trimmed starship gl" 20 0 \
            ./build/strata_starship --headless --backend=gl --frames=20
        ;;
    starship)
        shift
        if [[ -x "./build/strata_starship" ]]; then
            exec ./build/strata_starship --backend=gl "$@"
        else
            exec julia --startup-file=no --project=. examples/starship_console.jl --backend=gl "$@"
        fi
        ;;
    hmi-trim)
        run_in_clean_tmp strata_trim_run julia --startup-file=no --project=. scripts/build_hmi_trimmed.jl
        check_live_headless "trimmed hmi cpu" 20 0 \
            ./build/strata_hmi --headless --backend=cpu --frames=20
        check_live_headless "trimmed hmi gl" 20 0 \
            ./build/strata_hmi --headless --backend=gl --frames=20
        ;;
    hmi)
        shift
        if [[ -x "./build/strata_hmi" ]]; then
            exec ./build/strata_hmi --backend=gl "$@"
        else
            exec julia --startup-file=no --project=. examples/process_hmi.jl --backend=gl "$@"
        fi
        ;;
    element-viewer)
        shift
        exec julia --startup-file=no --project=. examples/element_viewer.jl --backend=gl "$@"
        ;;
    studio-trim)
        run_in_clean_tmp strata_trim_run julia --startup-file=no --project=. scripts/build_studio_trimmed.jl
        check_zero_alloc_headless "trimmed studio cpu" \
            ./build/strata_studio --headless --backend=cpu --frames=20
        check_zero_alloc_headless "trimmed studio gl" \
            ./build/strata_studio --headless --backend=gl --frames=20
        ;;
    studio)
        shift
        if [[ -x "./build/strata_studio" ]]; then
            exec ./build/strata_studio --backend=gl --idle-wait "$@"
        else
            exec julia --startup-file=no --project=. examples/studio_inspector.jl --backend=gl --idle-wait "$@"
        fi
        ;;
    shm-lab-trim)
        run_in_clean_tmp strata_trim_run julia --startup-file=no --project=. scripts/build_shm_trimmed.jl
        check_zero_alloc_headless "trimmed shm-lab cpu" \
            ./build/strata_shm_workbench --headless --backend=cpu --frames=20
        check_zero_alloc_headless "trimmed shm-lab gl" \
            ./build/strata_shm_workbench --headless --backend=gl --frames=20
        out_2p="$(./build/strata_shm_workbench --headless --with-worker --backend=cpu --frames=20)"
        printf '%s\n' "$out_2p"
        if ! printf '%s\n' "$out_2p" | grep -q '^max_frame_alloc_bytes=0$'; then
            echo "ERROR: trimmed shm-lab 2-process failed zero-allocation gate" >&2
            exit 1
        fi
        rx="$(printf '%s\n' "$out_2p" | sed -n 's/^worker_frames_received=//p' | tail -n1)"
        if [[ -z "$rx" || "$rx" -lt 2 ]]; then
            echo "ERROR: trimmed shm-lab 2-process failed worker IPC gate (worker_frames_received='${rx:-none}')" >&2
            exit 1
        fi
        # UI only: the dropdown is selected, no stock-Julia worker is spawned.
        check_zero_alloc_headless "trimmed shm-lab sim=lorenz" \
            ./build/strata_shm_workbench --headless --backend=cpu --frames=20 --sim=lorenz
        check_zero_alloc_headless "trimmed shm-lab sim=gray-scott" \
            ./build/strata_shm_workbench --headless --backend=cpu --frames=20 --sim=gray-scott
        check_zero_alloc_headless "trimmed shm-lab sim=spectrum" \
            ./build/strata_shm_workbench --headless --backend=cpu --frames=20 --sim=spectrum
        ;;
    shm-lab)
        shift
        if [[ -x "./build/strata_shm_workbench" ]]; then
            exec ./build/strata_shm_workbench --backend=gl "$@"
        else
            exec julia --startup-file=no --project=. examples/shm_workbench.jl --backend=gl "$@"
        fi
        ;;
    visual-matrix)
        shift
        julia --startup-file=no --project=. scripts/ui_visual_matrix.jl "$@"
        ;;
    visual-check)
        shift
        julia --startup-file=no --project=. scripts/capture_ui_snapshots.jl "$@"
        ;;
    e2e-ui)
        shift
        julia --startup-file=no --project=. scripts/e2e_ui_replay.jl "$@"
        ;;
    distro-test)
        shift
        exec bash scripts/docker_distro_matrix.sh "$@"
        ;;
    docs)
        shift
        julia --startup-file=no --project=docs -e '
            using Pkg
            Pkg.develop(PackageSpec(path = pwd()))
            Pkg.instantiate()
        '
        julia --startup-file=no --project=docs docs/make.jl "$@"
        ;;
    docs-assets)
        shift
        julia --startup-file=no --project=. docs/generate_assets.jl "$@"
        ;;
    gallery-assets)
        shift
        julia --startup-file=no --project=. docs/gallery/record.jl "$@"
        ;;
    package)
        shift
        julia --startup-file=no --project=. scripts/package_app.jl "$@"
        ;;
    help|-h|--help)
        usage
        ;;
    *)
        echo "Unknown subcommand: $cmd" >&2
        usage >&2
        exit 2
        ;;
esac
