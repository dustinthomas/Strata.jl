#!/usr/bin/env bash
# Isolated compatibility run only. Tumbleweed has no libnsl.so.1, which the
# stock libasyncns_jll 0.8.0+0 artifact needs. Build Yggdrasil's exact source
# against this container's libc. Leave the package and the host unchanged.
set -euo pipefail
: "${JULIA_DEPOT_PATH:?}"
tmp=$(mktemp -d)
cd "$tmp"
curl -fLsS --retry 3 https://deb.debian.org/debian/pool/main/liba/libasyncns/libasyncns_0.8.orig.tar.gz -o asyncns.tar.gz
echo '4f1a66e746cbe54ff3c2fbada5843df4fbbbe7481d80be003e8d11161935ab74  asyncns.tar.gz' | sha256sum -c -
tar -xzf asyncns.tar.gz
cd libasyncns-0.8
./configure --prefix="$tmp/prefix" --libdir="$tmp/prefix/lib"
make -j2
make install
test -f "$tmp/prefix/lib/libasyncns.so"
mkdir -p "$JULIA_DEPOT_PATH/artifacts"
cat > "$JULIA_DEPOT_PATH/artifacts/Overrides.toml" <<TOML
[ed080073-db63-57db-a029-74e11ae80737]
libasyncns = "$tmp/prefix"
TOML
