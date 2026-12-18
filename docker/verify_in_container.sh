#!/usr/bin/env bash
set -euo pipefail

export PATH="/opt/julia/bin:$PATH"
export JULIA_DEPOT_PATH="/tmp/julia_depot"
mkdir -p "$JULIA_DEPOT_PATH"

rm -rf /work
mkdir -p /work
tar -C /src \
    --exclude='./build' \
    --exclude='./.git' \
    --exclude='./docs/build' \
    --exclude='./scripts/sysimage_env' \
    -cf - . | tar -C /work -xf -
cd /work

echo "================================================================"
grep -E '^(PRETTY_NAME|VERSION_ID)=' /etc/os-release || true
ldd --version | head -n 1 || true
julia --version
echo "================================================================"

# Tumbleweed removed libnsl.so.1, required by libasyncns_jll 0.8.0+0.
# Use the distro's libasyncns ABI in this container's isolated depot only.
if grep -Eq '^ID="?opensuse-tumbleweed"?$' /etc/os-release; then
    echo "Tumbleweed compatibility check using system libasyncns0"
    test -r /usr/lib64/libasyncns.so.0
    mkdir -p "$JULIA_DEPOT_PATH"/{artifacts,asyncns/lib}
    ln -sf /usr/lib64/libasyncns.so.0 "$JULIA_DEPOT_PATH/asyncns/lib/libasyncns.so"
    cat > "$JULIA_DEPOT_PATH/artifacts/Overrides.toml" <<EOF
[ed080073-db63-57db-a029-74e11ae80737]
libasyncns = "$JULIA_DEPOT_PATH/asyncns"
EOF
fi

# The container starts with an empty depot. Resolve the JLLs before loading Strata.
julia --startup-file=no --project=. -e 'using Pkg; Pkg.instantiate()'

echo "[Stage 1] Checking LIBSDL2, LIBFREETYPE & TrueType SDF font discovery..."
julia --startup-file=no --project=. -e '
using Libdl, Strata
h_sdl = Libdl.dlopen(Strata.LIBSDL2)
h_ft  = Libdl.dlopen(Strata.LIBFREETYPE)
reg   = default_system_font_path()
bold  = default_system_bold_font_path()
mono  = default_system_mono_font_path()
println("  LIBSDL2     = ", Strata.LIBSDL2, " (ok)")
println("  LIBFREETYPE = ", Strata.LIBFREETYPE, " (ok)")
println("  reg_font    = ", reg)
println("  bold_font   = ", bold)
println("  mono_font   = ", mono)
@assert !isempty(reg)  "No regular TrueType font found!"
@assert !isempty(bold) "No bold TrueType font found!"
@assert !isempty(mono) "No mono TrueType font found!"
Libdl.dlclose(h_sdl)
Libdl.dlclose(h_ft)
'

echo "[Stage 2] Running Pkg.test() & ./run.sh test..."
export LIBGL_ALWAYS_SOFTWARE=1
export MESA_GL_VERSION_OVERRIDE=3.3
export GALLIUM_DRIVER=llvmpipe
julia --startup-file=no --project=. -e 'using Pkg; Pkg.test()'
./run.sh test

echo "[Stage 3] Running ./run.sh app + Xvfb Mesa llvmpipe OpenGL 3.3 visual-check..."
./run.sh app
LIBGL_ALWAYS_SOFTWARE=1 MESA_GL_VERSION_OVERRIDE=3.3 GALLIUM_DRIVER=llvmpipe \
    xvfb-run -a -s "-screen 0 1280x800x24" ./run.sh visual-check

echo "[Stage 4] Building & smoke-testing --trim=safe binaries + live DevClient attach..."
./run.sh trim
./run.sh hmi-trim
./run.sh studio-trim
./run.sh shm-lab-trim

julia --startup-file=no --project=. -e '
using Strata, Test
let
    out_io = Pipe()
    cmd = pipeline(`./build/strata_hmi --headless --backend=cpu --dev-port=auto --frames=250`; stdout = out_io)
    proc = run(cmd; wait = false)
    close(out_io.in)
    port = UInt16(0); tok = UInt64(0); got_tok = false
    t0 = time()
    while time() - t0 < 10.0 && !eof(out_io)
        ln = readline(out_io)
        if startswith(ln, "dev_port=")
            port = UInt16(parse(Int, ln[10:end]))
        elseif startswith(ln, "dev_token=")
            tok = parse(UInt64, ln[11:end]); got_tok = true
            port > UInt16(0) && break
        end
    end
    @test port > UInt16(0) && got_tok
    cli = DevClient()
    @test dev_client_connect!(cli, "127.0.0.1", port; token = tok)
    for _ in 1:60
        dev_client_poll!(cli); cli.authenticated && break
        ccall(:usleep, Cint, (UInt32,), UInt32(5000))
    end
    @test cli.authenticated
    dev_client_req_tree!(cli)
    for _ in 1:60
        dev_client_poll!(cli); cli.tree_count > Int32(0) && break
        ccall(:usleep, Cint, (UInt32,), UInt32(5000))
    end
    n0 = cli.tree_count
    @test n0 >= Int32(10)
    inj = DesignScene("distro_inject")
    design_add_node!(inj, Int32(1), DW_BUTTON, "b1", "Injected"; w = 140.0f0, h = 30.0f0)
    acks0 = cli.ack_count
    @test dev_client_sync_scene!(cli, inj)
    for _ in 1:60
        dev_client_poll!(cli); cli.ack_count > acks0 && break
        ccall(:usleep, Cint, (UInt32,), UInt32(5000))
    end
    @test cli.ack_count > acks0
    ccall(:usleep, Cint, (UInt32,), UInt32(40000))
    cli.tree_count = Int32(0)
    dev_client_req_tree!(cli)
    for _ in 1:60
        dev_client_poll!(cli); cli.tree_count > Int32(0) && break
        ccall(:usleep, Cint, (UInt32,), UInt32(5000))
    end
    @test cli.tree_count > n0
    dev_client_disconnect!(cli)
    wait(proc)
    rest = read(out_io, String)
    @test success(proc)
    @test occursin("max_frame_alloc_bytes=0", rest)
    println("  Live DevClient + dev_slot! PASS: nodes ", n0, " -> ", cli.tree_count)
end
'

if [[ "${EXPORT_PORTABLE:-0}" == "1" && -d /portable_out ]]; then
    echo "[Stage 5] Exporting portable binaries to /portable_out..."
    cp build/strata_demo build/strata_hmi build/strata_studio /portable_out/
fi

if [[ -x /portable_in/strata_hmi && -x /portable_in/strata_demo ]]; then
    echo "[Stage 5] Testing portable Rocky-9 binaries on $(grep '^PRETTY_NAME=' /etc/os-release | cut -d= -f2-)..."
    /portable_in/strata_hmi --headless --backend=cpu --frames=10 | grep -q '^max_frame_alloc_bytes=0$'
    LIBGL_ALWAYS_SOFTWARE=1 MESA_GL_VERSION_OVERRIDE=3.3 GALLIUM_DRIVER=llvmpipe \
        xvfb-run -a -s "-screen 0 1280x800x24" \
        /portable_in/strata_demo --headless --backend=gl --scene=4 --frames=5 | grep -q '^max_frame_alloc_bytes=0$'
    echo "  Cross-distro portable binary CPU + GL3 PASS!"
fi

echo "=== ALL STAGES PASSED ==="
