#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

JULIA_BIN="$(command -v julia || true)"
if [[ -z "$JULIA_BIN" ]]; then
    echo "Error: julia not found on PATH" >&2
    exit 1
fi
JULIA_ROOT="$(cd "$(dirname "$(readlink -f "$JULIA_BIN")")/.." && pwd)"
echo "Using host Julia toolchain: $JULIA_ROOT ($($JULIA_BIN --version))"

run_docker() {
    if docker info >/dev/null 2>&1; then
        docker "$@"
    else
        local quoted=""
        local arg
        for arg in "$@"; do
            printf -v quoted '%s %q' "$quoted" "$arg"
        done
        newgrp docker <<< "docker$quoted"
    fi
}

TARGETS=()
if [[ "$#" -eq 0 || "$1" == "all" ]]; then
    TARGETS=(rocky debian ubuntu fedora arch opensuse)
else
    TARGETS=("$@")
fi

mkdir -p build/distro_logs build/distro_portable
PORTABLE_DIR="$ROOT/build/distro_portable"

build_distro_image() {
    local d="$1"
    local tag="strata-distro:$d"
    local df=""
    case "$d" in
        rocky)
            df='FROM rockylinux:9
RUN dnf -y install dnf-plugins-core epel-release && \
    dnf config-manager --set-enabled crb && \
    dnf -y install SDL2-devel freetype-devel dejavu-sans-fonts dejavu-sans-mono-fonts gcc gcc-c++ xorg-x11-server-Xvfb mesa-dri-drivers mesa-libGL tar gzip && \
    dnf clean all'
            ;;
        debian)
            df='FROM debian:12
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends libsdl2-dev libfreetype6-dev fonts-dejavu-core gcc xvfb xauth libgl1-mesa-dri libgl1 tar gzip ca-certificates && rm -rf /var/lib/apt/lists/*'
            ;;
        ubuntu)
            df='FROM ubuntu:24.04
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends libsdl2-dev libfreetype6-dev fonts-dejavu-core gcc xvfb xauth libgl1-mesa-dri libgl1 tar gzip ca-certificates && rm -rf /var/lib/apt/lists/*'
            ;;
        fedora)
            df='FROM fedora:41
RUN dnf -y install SDL2-devel freetype-devel dejavu-sans-fonts dejavu-sans-mono-fonts gcc xorg-x11-server-Xvfb mesa-dri-drivers mesa-libGL tar gzip && dnf clean all'
            ;;
        arch)
            df='FROM archlinux:latest
RUN pacman -Syu --noconfirm --needed sdl2 freetype2 ttf-dejavu gcc xorg-server-xvfb xorg-xauth mesa tar gzip && pacman -Scc --noconfirm'
            ;;
        opensuse)
            df='FROM opensuse/tumbleweed:latest
RUN zypper --non-interactive install --no-recommends SDL2-devel freetype2-devel dejavu-fonts gcc xvfb-run xorg-x11-server xauth Mesa-dri Mesa-libGL1 tar gzip && zypper clean --all'
            ;;
        *)
            echo "Unknown distro: $d (valid: rocky, debian, ubuntu, fedora, arch, opensuse)" >&2
            return 1
            ;;
    esac
    local df_path="build/distro_logs/${d}.Dockerfile"
    printf '%s\n' "$df" > "$df_path"
    echo ">>> Building/updating base image $tag..."
    run_docker build -t "$tag" -f "$df_path" "build/distro_logs"
}

declare -A RESULTS
FAILED=0

for d in "${TARGETS[@]}"; do
    log="build/distro_logs/${d}.log"
    echo "================================================================"
    echo "=== Distro Matrix: $d (log -> $log) ==="
    echo "================================================================"
    if ! build_distro_image "$d" >"$log" 2>&1; then
        RESULTS["$d"]="IMAGE_FAIL"
        FAILED=1
        echo "[$d] IMAGE BUILD FAILED (see $log)"
        continue
    fi

    extra_env=(-e "EXPORT_PORTABLE=0")
    extra_mounts=()
    if [[ "$d" == "rocky" ]]; then
        extra_env=(-e "EXPORT_PORTABLE=1")
        extra_mounts=(-v "$PORTABLE_DIR:/portable_out")
    elif [[ -x "$PORTABLE_DIR/strata_hmi" ]]; then
        extra_mounts=(-v "$PORTABLE_DIR:/portable_in:ro")
    fi

    if run_docker run --rm --shm-size=256m \
        -v "$ROOT:/src:ro" \
        -v "$JULIA_ROOT:/opt/julia:ro" \
        "${extra_mounts[@]}" \
        "${extra_env[@]}" \
        "strata-distro:$d" \
        bash /src/docker/verify_in_container.sh >>"$log" 2>&1; then
        RESULTS["$d"]="PASS"
        echo "[$d] PASS"
    else
        RESULTS["$d"]="FAIL"
        FAILED=1
        echo "[$d] FAIL (see $log)"
    fi
done

echo ""
echo "=== Linux Distro Matrix Summary ==="
for d in "${TARGETS[@]}"; do
    printf "  %-10s : %s\n" "$d" "${RESULTS[$d]}"
done
exit "$FAILED"
