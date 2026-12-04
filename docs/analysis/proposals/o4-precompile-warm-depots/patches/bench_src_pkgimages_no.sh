#!/usr/bin/env bash
# Ready-to-run 1-minute A/B benchmark for UIT (run ONLY during an idle stall-free slot).
# Measures default pkgimages vs --pkgimages=no on one src/platform.jl mutant (#23).
set -euo pipefail
GATE_DIR=${1:-/workspace/strata-stress/pr23-07f3142}
MUT_ID=${2:-N4_write_advance_one}
J=${JULIA:-/home/box/.local/bin/julia}
TD=$(mktemp -d)
trap 'rm -rf "$TD"' EXIT

for mode in default nopkgimg; do
  T="$TD/$mode/tree"; H="$TD/$mode/home"; D="$TD/$mode/depot"
  mkdir -p "$T" "$H/.cache" "$H/tmp" "$D"
  cp -a "$GATE_DIR/trees/run/Project.toml" "$GATE_DIR/trees/run/src" "$GATE_DIR/trees/run/test" "$T/"
  cp "$GATE_DIR/mutants/files/$MUT_ID/platform.jl" "$T/src/platform.jl"
  FLAGS=()
  [ "$mode" = nopkgimg ] && FLAGS=(--pkgimages=no)
  t0=$(date +%s.%N)
  HOME="$H" XDG_CACHE_HOME="$H/.cache" TMPDIR="$H/tmp" JULIA_DEPOT_PATH="$D:$GATE_DIR/depots/main" \
    "$J" --startup-file=no "${FLAGS[@]}" --project="$T" "$T/test/test_m12_dnd_window.jl" \
    > "$TD/$mode.log" 2>&1 || true
  t1=$(date +%s.%N)
  elapsed=$(python3 -c "print(f'{float($t1)-float($t0):.2f}')")
  tf=$(grep -c "Test Failed" "$TD/$mode.log" || true)
  echo "mode=$mode elapsed_s=$elapsed test_failed_lines=$tf"
done
