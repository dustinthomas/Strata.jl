# O10 Windows gauntlet: the trimmed-binary carry-over in scripts/trim_build_helper.jl, the
# -TrimCarryOver and -ParallelDocs switches in scripts/windows_gauntlet.ps1, and the -TrimJobs
# proposal patch in docs/analysis/proposals/o10-windows-gauntlet-parallel/. Runs inside
# test/runtests.jl and standalone:
#   julia --startup-file=no --project=. test/test_o10_windows_gauntlet.jl
#
# Subprocesses use Base.julia_cmd() (never a `julia` found on PATH) and every Julia snippet
# runs from a file with its inputs in ARGS, never inline. build_trimmed_exe runs for real with
# a stub juliac.jl. windows_gauntlet.ps1, as committed and with the proposal patch applied, is
# executed under PowerShell in a fixture tree whose run.ps1, setup script and `julia` are stubs;
# without PowerShell those checks are visible @test_skip entries. Subprocesses have a generous
# process limit and the stubs wait for each other with a bounded poll; neither is a timing
# assertion.

using Test

const _O10_ROOT = normpath(joinpath(@__DIR__, ".."))
const _O10_HELPER = joinpath(_O10_ROOT, "scripts", "trim_build_helper.jl")
const _O10_GAUNTLET = joinpath(_O10_ROOT, "scripts", "windows_gauntlet.ps1")
const _O10_PROPOSAL_DIR = joinpath(_O10_ROOT, "docs", "analysis", "proposals", "o10-windows-gauntlet-parallel")
const _O10_PATCH = joinpath(_O10_PROPOSAL_DIR, "patches", "windows_gauntlet_parallel_trim.ps1.patch")
const _O10_PROC_LIMIT_S = 600.0
const _O10_BARRIER_S = 120
const _O10_PATHSEP = Sys.iswindows() ? ";" : ":"
const _O10_TRIM_CMDS = ["trim", "gallery-trim", "rga-trim", "vacuum-trim", "vtools-trim",
                        "plife-trim", "hmi-trim", "studio-trim", "shm-lab-trim"]
# The [4/9] example suites, as the `julia` stub logs them.
const _O10_EXAMPLE_CALLS = [
    "JULIA +1.12 --startup-file=no --project=. test/test_rga_example.jl",
    "JULIA +1.12 -t 4 --startup-file=no --project=. test/test_vacuum_example.jl",
    "JULIA +1.12 --startup-file=no --project=. test/test_vtools_example.jl",
    "JULIA +1.12 -t 4 --startup-file=no --project=. test/test_plife_example.jl",
    "JULIA +1.12 --startup-file=no --project=. test/test_hmi_example.jl",
    "JULIA +1.12 --startup-file=no --project=. test/test_studio_example.jl",
    "JULIA +1.12 --startup-file=no --project=. test/test_shm_example.jl",
]

# SHA-256 of the payloads below, computed independently with Python's hashlib.
const _O10_SHA_PAYLOADS = Vector{UInt8}[
    UInt8[], Vector{UInt8}("abc"), fill(UInt8('a'), 55), fill(UInt8('b'), 56), fill(UInt8('c'), 63),
    fill(UInt8('d'), 64), fill(UInt8('e'), 65), repeat(collect(UInt8, 0:255), 5),
]
const _O10_SHA_EXPECTED = [
    "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
    "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
    "9f4390f8d30c2dd92ec9f095b65e2b9ae9b0a925a5258e241c9f1e910f734318",
    "a5fc6e203a4c2b657d0d153885932414b2ffc6a93f0f8bf8b3183315e5a7212c",
    "93378fdea13e1d912d953fedf1155adf0c184626216bf333f9b4f50b704bff63",
    "d91323a5298f3b9f814db29efaa271f24fbdccedfdd062491b8abc8e07b7fb69",
    "4b0e2b2fdafc493130f0127810aa9247ea86a90c619146202db454d273b695a9",
    "d414b085826eb06778483ba35564dc849e643359f69ed9747878ba6e54985bed",
]

# Reference SHA-256 (FIPS 180-4) used as the test oracle, independent of the implementation in
# scripts/trim_build_helper.jl; checked against the hashlib digests above.
const _O10_SHA_K = UInt32[
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
]

function _o10_ref_sha256(data::AbstractVector{UInt8})::String
    msg = Vector{UInt8}(data)
    bitlen = UInt64(length(msg)) * 8
    push!(msg, 0x80)
    append!(msg, zeros(UInt8, mod(56 - length(msg), 64)))
    append!(msg, reverse(reinterpret(UInt8, [bitlen])))
    h = UInt32[0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]
    w = zeros(UInt32, 64)
    for blk in 1:64:length(msg)
        for t in 1:16
            o = blk + 4 * (t - 1)
            w[t] = (UInt32(msg[o]) << 24) | (UInt32(msg[o + 1]) << 16) | (UInt32(msg[o + 2]) << 8) | UInt32(msg[o + 3])
        end
        for t in 17:64
            s0 = bitrotate(w[t - 15], -7) ⊻ bitrotate(w[t - 15], -18) ⊻ (w[t - 15] >> 3)
            s1 = bitrotate(w[t - 2], -17) ⊻ bitrotate(w[t - 2], -19) ⊻ (w[t - 2] >> 10)
            w[t] = w[t - 16] + s0 + w[t - 7] + s1
        end
        a, b, c, d, e, f, g, hh = h
        for t in 1:64
            S1 = bitrotate(e, -6) ⊻ bitrotate(e, -11) ⊻ bitrotate(e, -25)
            t1 = hh + S1 + ((e & f) ⊻ (~e & g)) + _O10_SHA_K[t] + w[t]
            S0 = bitrotate(a, -2) ⊻ bitrotate(a, -13) ⊻ bitrotate(a, -22)
            t2 = S0 + ((a & b) ⊻ (a & c) ⊻ (b & c))
            hh, g, f, e, d, c, b, a = g, f, e, d + t1, c, b, a, t1 + t2
        end
        h .+= (a, b, c, d, e, f, g, hh)
    end
    return join(string.(h; base = 16, pad = 8))
end

_o10_sha(x::AbstractString) = _o10_ref_sha256(Vector{UInt8}(x))
_o10_sha(x::AbstractVector{UInt8}) = _o10_ref_sha256(x)

# --- Julia snippets (each runs from a file; inputs arrive in ARGS) ---

# Parses ARGS[1], reports parse errors and `using`/`import` nodes, then includes it and prints
# the SHA-256 it computes for each file in ARGS[2:end].
const _O10_HELPER_PROBE = raw"""
function _o10_has_parse_error(e)
    e isa Expr || return false
    (e.head === :error || e.head === :incomplete) && return true
    return any(_o10_has_parse_error, e.args)
end
function _o10_has_import(ex)
    ex isa Expr || return false
    (ex.head === :using || ex.head === :import) && return true
    return any(_o10_has_import, ex.args)
end
src = read(ARGS[1], String)
ast = Meta.parseall(src; filename = "trim_build_helper.jl")
println("PARSE_ERROR=", _o10_has_parse_error(ast))
println("HAS_IMPORT=", _o10_has_import(ast))
include(ARGS[1])
for f in ARGS[2:end]
    println("SHA=", _sha256_bytes(read(f)))
end
"""

# Drives the carry-over helpers against a tree the test has written under ARGS[2]. Every
# scenario edits the tree, prints the fingerprint it gets and whether the stamp written for the
# unmodified tree still counts as a carry-over hit, then reverts.
const _O10_CARRYOVER = raw"""
include(ARGS[1])
root = ARGS[2]
helper_copy = ARGS[3]
entry = ("examples", "app.jl")
bs = joinpath(root, "scripts", "build_app.jl")
jc = joinpath(root, "juliac.jl")
out_bin = joinpath(root, "build", "app.exe")
stamp = _trim_stamp_path(out_bin)

fpf(; e = entry, name = "app", b = bs, j = jc, v = "1.12.7", c = "abc") =
    _trim_build_fingerprint(root, e, name; build_script = b, juliac_path = j, julia_version = v, julia_commit = c)
report(name, fp) = println("SCENARIO ", name, " fp=", fp, " accepted=", _try_trim_carryover(out_bin, fp) ? 1 : 0)

base_fp = fpf()
_write_trim_stamp(stamp, base_fp, _sha256_file(out_bin), "1.12.7")
report("base", base_fp)

function edit(f, name, path, text)
    old = isfile(path) ? read(path) : nothing
    mkpath(dirname(path))
    write(path, text)
    try
        report(name, f())
    finally
        old === nothing ? rm(path; force = true) : write(path, old)
    end
end

edit(fpf, "project", joinpath(root, "Project.toml"), "name = Other\n")
edit(fpf, "src_edit", joinpath(root, "src", "Demo.jl"), "module Demo\nx = 1\nend\n")
edit(fpf, "src_new", joinpath(root, "src", "More.jl"), "more = 1\n")
edit(fpf, "src_nested", joinpath(root, "src", "sub", "deeper", "Deeper.jl"), "deep = 1\n")
edit(fpf, "src_nested_edit", joinpath(root, "src", "sub", "deeper", "Deep.jl"), "deep = 1\n")
edit(fpf, "src_hidden", joinpath(root, "src", ".hidden.jl"), "hidden = 1\n")
edit(fpf, "src_cov", joinpath(root, "src", "Demo.jl.cov"), "cov\n")
edit(fpf, "src_lcov", joinpath(root, "src", "Demo.lcov"), "lcov\n")
edit(fpf, "ex_edit", joinpath(root, "examples", "app.jl"), "println(2)\n")
edit(fpf, "ex_new", joinpath(root, "examples", "other.jl"), "println(3)\n")
edit(fpf, "ex_hidden", joinpath(root, "examples", ".hid"), "x\n")
edit(fpf, "build_script", bs, "# modified\n")
edit(fpf, "juliac", jc, "# juliac stub 2\n")
report("entry", fpf(e = ("examples", "other.jl")))
report("entry_outside", fpf(e = ("extra_entry.jl",)))
edit(() -> fpf(e = ("extra_entry.jl",)), "entry_outside_edit", joinpath(root, "extra_entry.jl"), "outside = 2\n")
report("out_name", fpf(name = "app2"))
report("julia_version", fpf(v = "1.12.8"))
report("julia_commit", fpf(c = "abd"))
report("no_build_script", fpf(b = joinpath(root, "scripts", "missing.jl")))
report("no_juliac", fpf(j = ""))

# The helper file itself is a fingerprint input: include an edited copy of it.
ma = Module(:HelperA)
Base.include(ma, helper_copy)
fp_a = Base.invokelatest(ma._trim_build_fingerprint, root, entry, "app"; build_script = bs, juliac_path = jc, julia_version = "1.12.7", julia_commit = "abc")
old_helper = read(helper_copy)
write(helper_copy, old_helper, "\n# edited\n")
mb = Module(:HelperB)
Base.include(mb, helper_copy)
fp_b = Base.invokelatest(mb._trim_build_fingerprint, root, entry, "app"; build_script = bs, juliac_path = jc, julia_version = "1.12.7", julia_commit = "abc")
write(helper_copy, old_helper)
println("HELPER_A fp=", fp_a)
println("HELPER_B fp=", fp_b)

# The stamp is read back as written, and is rejected when it or the binary is not valid.
println("STAMP_HEX=", bytes2hex(read(stamp)))
println("TMP_LEFT=", count(f -> occursin(".tmp.", f), readdir(dirname(stamp))))
println("HIT_BASE=", _try_trim_carryover(out_bin, base_fp) ? 1 : 0)
bin_ok = read(out_bin)
write(out_bin, "TAMPERED_EXE_BYTES")
println("HIT_TAMPERED=", _try_trim_carryover(out_bin, base_fp) ? 1 : 0)
write(out_bin, bin_ok)
write(stamp, "schema=2\nfingerprint=", base_fp, "\nbinary_sha256=", _sha256_file(out_bin), "\n")
println("HIT_SCHEMA2=", _try_trim_carryover(out_bin, base_fp) ? 1 : 0)
write(stamp, "schema=1\nfingerprint=", base_fp, "\n")
println("HIT_NO_BINSHA=", _try_trim_carryover(out_bin, base_fp) ? 1 : 0)
write(stamp, "schema=1\nfingerprint=", base_fp, "\nbinary_sha256=\n")
println("HIT_EMPTY_BINSHA=", _try_trim_carryover(out_bin, base_fp) ? 1 : 0)
write(stamp, "schema=1\nbinary_sha256=", _sha256_file(out_bin), "\n")
println("HIT_NO_FP=", _try_trim_carryover(out_bin, base_fp) ? 1 : 0)
_write_trim_stamp(stamp, base_fp, _sha256_file(out_bin), "1.12.7")
println("HIT_REWRITTEN=", _try_trim_carryover(out_bin, base_fp) ? 1 : 0)
rm(stamp)
println("HIT_NO_STAMP=", _try_trim_carryover(out_bin, base_fp) ? 1 : 0)
_write_trim_stamp(stamp, base_fp, _sha256_file(out_bin), "1.12.7")
rm(out_bin)
println("HIT_NO_BINARY=", _try_trim_carryover(out_bin, base_fp) ? 1 : 0)
println("DONE")
"""

const _O10_SYMLINK = raw"""
include(ARGS[1])
out_bin = ARGS[2]
real = ARGS[3]
fp = "f" ^ 64
_write_trim_stamp(_trim_stamp_path(real), fp, _sha256_file(real), "1.12.7")
println("HIT_REAL=", _try_trim_carryover(real, fp) ? 1 : 0)
cp(_trim_stamp_path(real), _trim_stamp_path(out_bin))
println("HIT_SYMLINK=", _try_trim_carryover(out_bin, fp) ? 1 : 0)
# A symlinked file under src/ is not a fingerprint input.
tree = ARGS[4]
mkpath(joinpath(tree, "src"))
write(joinpath(tree, "Project.toml"), "name = T\n")
write(joinpath(tree, "src", "a.jl"), "a = 1\n")
fp_plain = _trim_build_fingerprint(tree, ("src", "a.jl"), "t"; julia_version = "1", julia_commit = "c")
symlink(joinpath(tree, "src", "a.jl"), joinpath(tree, "src", "l.jl"))
fp_link = _trim_build_fingerprint(tree, ("src", "a.jl"), "t"; julia_version = "1", julia_commit = "c")
println("FP_EQUAL=", fp_plain == fp_link ? 1 : 0)
println("DONE")
"""

# Runs the real build_trimmed_exe with Sys.BINDIR pointed at ARGS[2], whose
# ../share/julia/juliac/juliac.jl is a stub, while the build command still launches the real
# Julia. Each step prints what juliac did and the stamp and binary left behind.
const _O10_BUILD_DRIVER = raw"""
include(ARGS[1])
const REAL_JULIA_CMD = Base.julia_cmd()
Base.Sys.eval(:(BINDIR = $(ARGS[2])))
@eval Base julia_cmd() = $REAL_JULIA_CMD
root = ARGS[3]
bs = ARGS[4]
jlog = ENV["O10_JULIAC_LOG"]
demo = joinpath(root, "src", "Demo.jl")
demo0 = read(demo)
out_expected = joinpath(root, "build", Sys.iswindows() ? "app.exe" : "app")
stamp = _trim_stamp_path(out_expected)
ncalls() = isfile(jlog) ? countlines(jlog) : 0
function step(name; carry = nothing, fail = false)
    carry === nothing ? delete!(ENV, "STRATA_TRIM_CARRYOVER") : (ENV["STRATA_TRIM_CARRYOVER"] = carry)
    fail ? (ENV["O10_JULIAC_FAIL"] = "1") : delete!(ENV, "O10_JULIAC_FAIL")
    before = ncalls()
    println("BEGIN ", name)
    ret = try
        build_trimmed_exe("app", ("examples", "app.jl"), "app"; root = root, build_script = bs)
    catch e
        "EXCEPTION:" * string(nameof(typeof(e)))
    end
    println("STEP ", name, " ret=", ret, " juliac_runs=", ncalls() - before,
            " stamp=", isfile(stamp) ? bytes2hex(read(stamp)) : "none",
            " bin=", isfile(out_expected) ? bytes2hex(read(out_expected)) : "none")
end
println("OUT=", out_expected)
step("fresh"; carry = "1")
step("hit"; carry = "1")
step("off")
step("off_zero"; carry = "0")
step("truthy"; carry = "true")
write(demo, "module Demo\nx = 2\nend\n")
step("src_changed"; carry = "1")
write(demo, demo0)
step("reverted"; carry = "1")
step("hit2"; carry = "1")
write(out_expected, "TAMPERED")
step("tampered"; carry = "1")
write(demo, "module Demo\nx = 2\nend\n")
step("fail"; carry = "1", fail = true)
write(demo, demo0)
step("after_fail"; carry = "1")
step("hit3"; carry = "1")
println("DONE")
"""

# Stand-in for juliac.jl: logs its arguments and temp dir, then writes "EXE:" plus the entry
# file as the binary, or (O10_JULIAC_FAIL=1) a partial binary and exits 1.
const _O10_JULIAC_STUB = raw"""
i = findfirst(==("--output-exe"), ARGS)
out = ARGS[i + 1]
open(ENV["O10_JULIAC_LOG"], "a") do io
    println(io, join(ARGS, '\x1f'), '\x1e', get(ENV, Sys.iswindows() ? "TEMP" : "TMPDIR", ""))
end
if get(ENV, "O10_JULIAC_FAIL", "") == "1"
    write(out, "PARTIAL")
    exit(1)
end
write(out, "EXE:", read(ARGS[end]))
"""

const _O10_PS_PARSE = raw"""
param([string]$Path)
$tokens = $null
$errs = $null
[void][System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errs)
if ($errs.Count -gt 0) {
    foreach ($e in $errs) { Write-Output ("PARSE_ERROR: " + $e.Message) }
} else {
    Write-Output "PARSE_OK"
}
exit 0
"""

# Stand-in for run.ps1. Logs "RUN <args> carry=<STRATA_TRIM_CARRYOVER>" and "END <cmd> rc=<rc>"
# to calls.log, and writes start-<cmd>/done-<cmd> markers holding its PID.
#   O10_WAITS="cmd=marker;..."  wait (bounded) for a marker before finishing; exit 98 if absent
#   O10_TRIM_BATCH=N            a trim target waits until every target of its N-sized batch started
#   O10_STUB_FAIL="cmd:rc"      exit rc for that command
#   O10_STDERR_FOR="cmd;..."    also write a line to stderr (only for commands run via Start-Process)
#   O10_DOCS_CHILD=1            `docs` starts a child process (the julia build under the run.ps1
#                               wrapper) that outlives it unless the whole tree is stopped;
#                               its PID goes to the child-docs marker
const _O10_STUB_RUN_PS1 = raw"""
$cmd = ""
if ($args.Count -gt 0) { $cmd = [string]$args[0] }
$dir = $env:O10_STUB_DIR
$carry = "<unset>"
if ($null -ne $env:STRATA_TRIM_CARRYOVER) { $carry = $env:STRATA_TRIM_CARRYOVER }
$limit = [int]$env:O10_BARRIER_S
function Add-StubLog([string]$line) {
    $path = Join-Path $dir "calls.log"
    for ($k = 0; $k -lt 400; $k++) {
        try {
            # FileShare.None takes an exclusive lock, so concurrent stubs never interleave or lose lines.
            $fs = [System.IO.File]::Open($path, [System.IO.FileMode]::Append, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
            try {
                $bytes = [System.Text.Encoding]::UTF8.GetBytes($line + "`n")
                $fs.Write($bytes, 0, $bytes.Length)
            } finally { $fs.Dispose() }
            return
        } catch { Start-Sleep -Milliseconds 25 }
    }
    exit 97
}
function Set-StubMarker([string]$name) { [System.IO.File]::WriteAllText((Join-Path $dir $name), [string]$PID) }
function Wait-StubMarker([string]$name) {
    for ($k = 0; $k -lt ($limit * 10); $k++) {
        if (Test-Path -LiteralPath (Join-Path $dir $name)) { return $true }
        Start-Sleep -Milliseconds 100
    }
    return $false
}
Add-StubLog ("RUN " + ($args -join " ") + " carry=" + $carry)
Set-StubMarker ("start-" + $cmd)
if ($cmd -eq "docs" -and $env:O10_DOCS_CHILD) {
    # Inherits this process's redirected stdout, like the julia build under the real wrapper.
    $kid = Start-Process -FilePath (Get-Process -Id $PID).Path -NoNewWindow -PassThru `
        -ArgumentList @("-NoProfile", "-NonInteractive", "-Command", "Start-Sleep -Seconds $limit")
    $null = $kid.Handle
    [System.IO.File]::WriteAllText((Join-Path $dir "child-docs"), [string]$kid.Id)
}
if ($env:O10_WAITS) {
    foreach ($pair in ($env:O10_WAITS -split ";")) {
        $kv = $pair -split "=", 2
        if ($kv[0] -eq $cmd) {
            if (-not (Wait-StubMarker $kv[1])) { Add-StubLog ("BARRIER_TIMEOUT " + $cmd); exit 98 }
        }
    }
}
if ($env:O10_TRIM_BATCH) {
    $targets = @("trim", "gallery-trim", "rga-trim", "vacuum-trim", "vtools-trim", "plife-trim", "hmi-trim", "studio-trim", "shm-lab-trim")
    $idx = [array]::IndexOf($targets, $cmd)
    if ($idx -ge 0) {
        $n = [int]$env:O10_TRIM_BATCH
        $b0 = [int]([Math]::Floor($idx / $n) * $n)
        $b1 = [Math]::Min($b0 + $n - 1, $targets.Count - 1)
        for ($j = $b0; $j -le $b1; $j++) {
            if (-not (Wait-StubMarker ("start-" + $targets[$j]))) { Add-StubLog ("BARRIER_TIMEOUT " + $cmd); exit 98 }
        }
    }
}
Write-Output ("STUB-OUT " + $cmd)
if ($env:O10_STDERR_FOR -and (($env:O10_STDERR_FOR -split ";") -contains $cmd)) {
    [Console]::Error.WriteLine("STUB-ERR " + $cmd)
}
$rc = 0
if ($env:O10_STUB_FAIL) {
    $f = $env:O10_STUB_FAIL -split ":", 2
    if ($f[0] -eq $cmd) { $rc = [int]$f[1] }
}
Add-StubLog ("END " + $cmd + " rc=" + $rc)
Set-StubMarker ("done-" + $cmd)
exit $rc
"""

# Stand-in for taskkill. Logs its arguments to taskkill.log, then behaves like the real one for
# `/PID <pid> [/T] [/F]`: without /F it fails (a windowless process can only be stopped forcefully),
# without /T it stops only <pid>, with /T it also stops every descendant. O10_TASKKILL_FAIL makes it
# fail without stopping anything. On Windows the .cmd twin forwards to the real taskkill.exe.
const _O10_STUB_TASKKILL_SH = raw"""
#!/bin/sh
echo "$*" >> "$O10_STUB_DIR/taskkill.log"
if [ -n "$O10_TASKKILL_FAIL" ]; then echo "ERROR: stub taskkill failure" >&2; exit 1; fi
pid=""; tree=0; force=0
while [ $# -gt 0 ]; do
    case "$1" in
        /PID|/pid) pid="$2"; shift ;;
        /T|/t) tree=1 ;;
        /F|/f) force=1 ;;
    esac
    shift
done
[ -n "$pid" ] || exit 128
if [ "$force" != 1 ]; then echo "ERROR: The process with PID $pid could not be terminated." >&2; exit 1; fi
kids() { for c in $(pgrep -P "$1" 2>/dev/null); do kids "$c"; echo "$c"; done; }
list="$pid"
if [ "$tree" = 1 ]; then list="$(kids "$pid") $pid"; fi
for p in $list; do kill -9 "$p" 2>/dev/null; done
exit 0
"""
const _O10_STUB_TASKKILL_CMD = raw"""
@echo off
>>"%O10_STUB_DIR%\taskkill.log" echo %*
if not "%O10_TASKKILL_FAIL%"=="" exit /b 1
"%SystemRoot%\System32\taskkill.exe" %*
exit /b %ERRORLEVEL%
"""

const _O10_STUB_SETUP_PS1 = raw"""
[System.IO.File]::AppendAllText((Join-Path $env:O10_STUB_DIR "calls.log"), "SETUP`n")
exit 0
"""

# Stand-in for `julia` in [4/9]: logs its arguments; exits 4 when its last argument equals
# O10_JULIA_FAIL.
const _O10_STUB_JULIA_SH = raw"""
#!/bin/sh
printf 'JULIA %s\n' "$*" >> "$O10_STUB_DIR/calls.log"
last=""
for a in "$@"; do last="$a"; done
if [ -n "$O10_JULIA_FAIL" ] && [ "$last" = "$O10_JULIA_FAIL" ]; then exit 4; fi
exit 0
"""
const _O10_STUB_JULIA_CMD = raw"""
@echo off
>>"%O10_STUB_DIR%\calls.log" echo JULIA %*
if "%O10_JULIA_FAIL%"=="" exit /b 0
set "O10LAST="
for %%a in (%*) do set "O10LAST=%%~a"
if "%O10LAST%"=="%O10_JULIA_FAIL%" exit /b 4
exit /b 0
"""

# --- process helpers ---

struct _O10Result
    rc::Int
    out::String
    err::String
end

# Runs `cmd` with ENV plus `env` (a value of `nothing` deletes the variable).
# A child still running after the process limit is killed and reported as rc=-9.
function _o10_run(cmd::Cmd; env::AbstractDict = Dict{String, Union{Nothing, String}}(),
                  dir::AbstractString = "")::_O10Result
    full = Dict{String, String}(ENV)
    delete!(full, "JULIA_PROJECT")  # children choose their project explicitly
    for (k, v) in env
        v === nothing ? delete!(full, k) : (full[k] = v)
    end
    c = setenv(ignorestatus(cmd), full)
    isempty(dir) || (c = Cmd(c; dir = dir))
    mktempdir() do td
        outf = joinpath(td, "stdout.txt")
        errf = joinpath(td, "stderr.txt")
        p = run(pipeline(c; stdout = outf, stderr = errf); wait = false)
        timer = Timer(_O10_PROC_LIMIT_S) do _
            process_running(p) && kill(p)
        end
        wait(p)
        close(timer)
        rc = p.termsignal != 0 ? -9 : p.exitcode
        return _O10Result(rc, replace(read(outf, String), "\r\n" => "\n"), replace(read(errf, String), "\r\n" => "\n"))
    end
end

_o10_julia(args...) = `$(Base.julia_cmd()) --startup-file=no $(collect(String, args))`

function _o10_snippet(td::AbstractString, name::AbstractString, code::AbstractString, args::Vector{String};
                      env::AbstractDict = Dict{String, Union{Nothing, String}}())::_O10Result
    path = joinpath(td, name)
    write(path, code)
    r = _o10_run(_o10_julia(path, args...); env = env)
    snippet_parse_error = r.rc != 0 && (occursin("ParseError", r.err) || occursin("syntax:", r.err))
    @test !snippet_parse_error
    @test r.rc == 0
    r.rc == 0 || @info "snippet $(name) failed" r.out r.err
    return r
end

# KEY=VALUE lines of a snippet's stdout (the last value wins).
function _o10_kv(out::AbstractString)::Dict{String, String}
    d = Dict{String, String}()
    for line in split(out, '\n')
        i = findfirst('=', line)
        i === nothing && continue
        k = line[1:prevind(line, i)]
        occursin(' ', k) && continue
        d[String(k)] = String(line[nextind(line, i):end])
    end
    return d
end

# True when any string literal in `path` (Julia source) contains one of `banned` as a
# whitespace-separated token; covers plain strings and `...` command literals.
function _o10_inline_code_tokens(path::AbstractString, banned::Set{String})::Vector{String}
    found = String[]
    walk(x) = nothing
    walk(x::AbstractString) = for tok in split(x)
        String(tok) in banned && push!(found, String(tok))
    end
    walk(ex::Expr) = foreach(walk, ex.args)
    walk(Meta.parseall(read(path, String); filename = path))
    return found
end

# Returns any `ignorestatus(pipeline(...))` or `pipeline(...) |> ignorestatus` calls in `src`:
# Julia defines `ignorestatus(::Cmd)` but not `ignorestatus(::Base.CmdRedirect)`.
function _o10_bad_ignorestatus_calls(src::AbstractString; filename::AbstractString = "<string>")::Vector{String}
    found = String[]
    is_fn(x, sym::Symbol) = x === sym || (x isa Expr && x.head === :. && length(x.args) == 2 && x.args[2] === QuoteNode(sym))
    is_pipe_call(x) = x isa Expr && x.head === :call && !isempty(x.args) && is_fn(x.args[1], :pipeline)
    walk(x) = nothing
    function walk(ex::Expr)
        if ex.head === :call && length(ex.args) >= 2 && is_fn(ex.args[1], :ignorestatus)
            for arg in ex.args[2:end]
                is_pipe_call(arg) && push!(found, sprint(show, ex))
            end
        elseif ex.head === :call && length(ex.args) == 3 && ex.args[1] === :|>
            if is_fn(ex.args[3], :ignorestatus) && is_pipe_call(ex.args[2])
                push!(found, sprint(show, ex))
            end
        end
        foreach(walk, ex.args)
    end
    walk(Meta.parseall(src; filename = filename))
    return found
end

# --- fingerprint oracle: the documented layout, rebuilt independently of the helper ---

function _o10_tree_inputs(root::AbstractString, sub::AbstractString)::Vector{Tuple{String, String}}
    out = Tuple{String, String}[]
    base = joinpath(root, sub)
    isdir(base) || return out
    function visit(dir, rel)
        for name in readdir(dir)
            full = joinpath(dir, name)
            r = isempty(rel) ? name : rel * "/" * name
            if islink(full)
                continue
            elseif isdir(full)
                visit(full, r)
            elseif isfile(full) && !startswith(name, ".") && !endswith(name, ".cov") && !endswith(name, ".lcov")
                push!(out, (sub * "/" * r, full))
            end
        end
    end
    visit(base, "")
    return out
end

function _o10_expected_fp(root::AbstractString; helper::AbstractString, build_script::AbstractString,
                          juliac::AbstractString, entry::AbstractString = "examples/app.jl",
                          out_name::AbstractString = "app", version::AbstractString = "1.12.7",
                          commit::AbstractString = "abc")::String
    lines = ["schema=1", "julia_version=$(version)", "julia_commit=$(commit)", "arch=$(Sys.ARCH)",
             "kernel=$(Sys.KERNEL)", "word_size=$(Sys.WORD_SIZE)", "out_name=$(out_name)",
             "entry=$(entry)", "flags=--experimental --trim=safe"]
    inputs = [("Project.toml", joinpath(root, "Project.toml"))]
    append!(inputs, _o10_tree_inputs(root, "src"))
    append!(inputs, _o10_tree_inputs(root, "examples"))
    push!(inputs, ("__helper__/trim_build_helper.jl", helper))
    push!(inputs, ("__build_script__/" * basename(build_script), build_script))
    push!(inputs, ("__juliac__/juliac.jl", juliac))
    for (label, p) in sort(inputs; by = first)
        data = read(p)
        push!(lines, "$(label)|$(length(data))|$(_o10_sha(data))")
    end
    return _o10_sha(join(lines, "\n") * "\n")
end

_o10_stamp_text(fp, bin, version) = "schema=1\nfingerprint=$(fp)\nbinary_sha256=$(_o10_sha(bin))\njulia_version=$(version)\n"

function _o10_write_tree(root::AbstractString)
    for d in ("src", "examples", "scripts", "build")
        mkpath(joinpath(root, d))
    end
    write(joinpath(root, "Project.toml"), "name = Demo\n")
    write(joinpath(root, "src", "Demo.jl"), "module Demo\nend\n")
    # Two directory levels, so labels built from a nested path need their separators normalised.
    mkpath(joinpath(root, "src", "sub", "deeper"))
    write(joinpath(root, "src", "sub", "deeper", "Deep.jl"), "deep = 0\n")
    mkpath(joinpath(root, "examples", "ui", "panels"))
    write(joinpath(root, "examples", "ui", "panels", "extra.jl"), "extra = 0\n")
    write(joinpath(root, "examples", "app.jl"), "println(1)\n")
    write(joinpath(root, "scripts", "build_app.jl"), "build_trimmed_exe(app)\n")
    write(joinpath(root, "juliac.jl"), "# juliac stub\n")
    write(joinpath(root, "extra_entry.jl"), "outside = 1\n")
    write(joinpath(root, "build", "app.exe"), "FAKE_EXE_BYTES_v1")
end

# --- PowerShell 5.1 static checks: a minimal lexer that strips strings and comments ---

function _o10_ps_strip(src::AbstractString)::Tuple{String, Vector{String}}
    cs = collect(src)
    n = length(cs)
    out = IOBuffer()
    probs = String[]
    i = 1
    while i <= n
        ch = cs[i]
        if ch == '<' && i < n && cs[i + 1] == '#'
            j = i + 2
            while j < n && !(cs[j] == '#' && cs[j + 1] == '>')
                j += 1
            end
            if j >= n
                push!(probs, "unterminated <# #> block comment")
                break
            end
            i = j + 2
            print(out, ' ')
        elseif ch == '#'
            while i <= n && cs[i] != '\n'
                i += 1
            end
        elseif ch == '\''
            i += 1
            closed = false
            while i <= n
                if cs[i] == '\''
                    if i < n && cs[i + 1] == '\''
                        i += 2
                        continue
                    end
                    i += 1
                    closed = true
                    break
                end
                i += 1
            end
            closed || (push!(probs, "unterminated single-quoted string"); break)
            print(out, " STR ")
        elseif ch == '"'
            i += 1
            closed = false
            while i <= n
                if cs[i] == '`' && i < n
                    i += 2
                    continue
                end
                if cs[i] == '"'
                    i += 1
                    closed = true
                    break
                end
                i += 1
            end
            closed || (push!(probs, "unterminated double-quoted string"); break)
            print(out, " STR ")
        else
            print(out, ch)
            i += 1
        end
    end
    return String(take!(out)), probs
end

function _o10_ps51_problems(src::AbstractString)::Vector{String}
    stripped, probs = _o10_ps_strip(src)
    pairs = Dict(')' => '(', '}' => '{', ']' => '[')
    stack = Char[]
    balanced = true
    for ch in stripped
        if ch in ('(', '{', '[')
            push!(stack, ch)
        elseif ch in (')', '}', ']')
            if isempty(stack) || stack[end] != pairs[ch]
                push!(probs, "unbalanced delimiter $(ch)")
                balanced = false
                break
            end
            pop!(stack)
        end
    end
    balanced && !isempty(stack) && push!(probs, "unclosed delimiter(s) $(String(stack))")
    for tok in ("??", "&&", "||")
        occursin(tok, stripped) && push!(probs, "PowerShell 7-only operator $(tok)")
    end
    occursin(r"(?i)-Parallel\b", stripped) && push!(probs, "PowerShell 7-only ForEach-Object -Parallel")
    for g in 1:9
        occursin("[$(g)/9]", src) || push!(probs, "missing gate [$(g)/9]")
    end
    for cmd in _O10_TRIM_CMDS
        occursin("\"$(cmd)\"", src) || push!(probs, "missing trim target $(cmd)")
    end
    return probs
end

# --- Process-cleanup structure check (kills mutant R2F and the plain-Kill() mutants) ----------
# After a gate fails, the gauntlet stops a still-running background process and then must wait
# for it. Kill() throws for a process that is already exiting, so a WaitForExit() inside the same
# try as Kill() is skipped exactly when it matters, and PowerShell keeps the redirected log open
# (Remove-Item then silently leaves it behind). That race cannot be driven reliably, so this
# parses the try/if blocks of the comment- and string-stripped script. CRLF, indentation and
# line breaks do not matter. Each Kill() must sit in its own try, inside an
# `if (... .HasExited)` block. That block must first run `taskkill /PID <proc>.Id /T /F` in a
# try of its own, because Kill() alone stops only the run.ps1 wrapper and not the julia build
# under it. The very next statement after the block must be a try that
# holds nothing but WaitForExit() on the same process object.

# Text that introduces the `{` at index `o`: `try`, `finally`, `if(<condition>)`, ...
function _o10_ps_header(cs::Vector{Char}, o::Int)::String
    j = o - 1
    while j >= 1 && isspace(cs[j])
        j -= 1
    end
    j < 1 && return ""
    cond = ""
    if cs[j] == ')'
        depth = 0
        k = j
        while k >= 1
            cs[k] == ')' && (depth += 1)
            if cs[k] == '('
                depth -= 1
                depth == 0 && break
            end
            k -= 1
        end
        k < 1 && return ""
        cond = String(cs[k + 1:j - 1])
        j = k - 1
        while j >= 1 && isspace(cs[j])
            j -= 1
        end
    end
    s = j
    while s >= 1 && (isletter(cs[s]) || cs[s] == '_')
        s -= 1
    end
    word = lowercase(String(cs[s + 1:j]))
    return isempty(cond) ? word : word * "(" * cond * ")"
end

# Problems with the Kill()/WaitForExit() structure of `src`; `kills` is how many Kill() calls
# it must contain (so that the check cannot pass by finding nothing).
function _o10_ps_cleanup_problems(src::AbstractString; kills::Int)::Vector{String}
    stripped, probs = _o10_ps_strip(src)
    probs = copy(probs)
    cs = [isascii(c) ? c : '?' for c in stripped]
    text = String(cs)
    # (open, close, header) for every {...} block, innermost last-opened first by `open`.
    blocks = NamedTuple{(:open, :close, :header), Tuple{Int, Int, String}}[]
    stack = Int[]
    for (i, ch) in enumerate(cs)
        if ch == '{'
            push!(stack, i)
        elseif ch == '}' && !isempty(stack)
            o = pop!(stack)
            push!(blocks, (open = o, close = i, header = _o10_ps_header(cs, o)))
        end
    end
    body(b) = String(cs[b.open + 1:b.close - 1])
    enclosing(pos) = sort(filter(b -> b.open < pos < b.close, blocks); by = b -> b.open, rev = true)
    kill_ms = collect(eachmatch(r"([\w$.]+?)\s*\.\s*Kill\s*\(", text))
    length(kill_ms) == kills || push!(probs, "expected $(kills) Kill() call(s), found $(length(kill_ms))")
    for m in kill_ms
        recv = replace(m.captures[1], r"\s+" => "")
        pos = m.offset
        encl = enclosing(pos)
        tries = filter(b -> b.header == "try", encl)
        if isempty(tries)
            push!(probs, "$(recv).Kill() is not inside a try block")
        elseif occursin(r"\.\s*WaitForExit\s*\(", body(first(tries)))
            push!(probs, "$(recv).WaitForExit() is in the same try block as $(recv).Kill()")
        end
        hxs = filter(b -> occursin(r"^if\(.*\.\s*HasExited\b", b.header), encl)
        if isempty(hxs)
            push!(probs, "$(recv).Kill() is not inside an `if (... .HasExited)` block")
            continue
        end
        hx = first(hxs)
        # The whole tree must go: `taskkill /PID <proc>.Id /T /F`, guarded by its own try (no
        # WaitForExit() in it) and before Kill(), which stays as the fallback. Kill() alone stops
        # only the run.ps1 wrapper, not the julia build under it, and that keeps the log open.
        hxbody = String(cs[hx.open + 1:hx.close - 1])
        tk_ok = false
        for tm in eachmatch(r"\btaskkill(?:\.exe)?\b([^\n|;}]*)", hxbody)
            args = tm.captures[1]
            tpos = hx.open + tm.offset
            tpos < pos || continue
            occursin(Regex("(?i)/PID\\s+\\Q$(recv)\\E\\s*\\.\\s*Id\\b"), args) || continue
            occursin(r"(?i)(?<![\w/])/T\b", args) && occursin(r"(?i)(?<![\w/])/F\b", args) || continue
            ttries = filter(b -> b.header == "try", enclosing(tpos))
            if isempty(ttries)
                push!(probs, "taskkill for $(recv) is not inside a try block")
            else
                if occursin(r"\.\s*WaitForExit\s*\(", body(first(ttries)))
                    push!(probs, "$(recv).WaitForExit() is in the same try block as taskkill")
                end
                if !isempty(tries) && first(ttries) == first(tries)
                    push!(probs, "$(recv).Kill() is in the same try block as taskkill")
                end
            end
            tk_ok = true
        end
        tk_ok || push!(probs, "no `taskkill /PID $(recv).Id /T /F` before $(recv).Kill() in the HasExited block")
        parents = filter(b -> b.open < hx.open && hx.close < b.close, blocks)
        parent = isempty(parents) ? nothing : first(sort(parents; by = b -> b.open, rev = true))
        limit = parent === nothing ? length(cs) + 1 : parent.close
        # Blocks that start after the HasExited block, directly inside the same parent.
        later = sort(filter(b -> hx.close < b.open < limit && (
                    let e = enclosing(b.open)
                        (parent === nothing ? isempty(e) : (!isempty(e) && first(e) == parent))
                    end), blocks); by = b -> b.open)
        nxt = findfirst(b -> b.header == "try", later)
        if nxt === nothing
            push!(probs, "no try block with $(recv).WaitForExit() follows the HasExited block of $(recv).Kill()")
            continue
        end
        t = later[nxt]
        # Nothing but whitespace/`;`/`catch {...}` may sit between the HasExited block and that try.
        gap = String(cs[hx.close + 1:t.open - 1])
        occursin(r"^\s*try\s*$", gap) || push!(probs, "statement(s) between the HasExited block and the WaitForExit try block: $(strip(gap))")
        wm = match(r"^\s*([\w$.]+?)\s*\.\s*WaitForExit\s*\(\s*\)\s*;?\s*$", body(t))
        if wm === nothing
            push!(probs, "the try block after the HasExited block does not contain just $(recv).WaitForExit()")
        elseif replace(wm.captures[1], r"\s+" => "") != recv
            push!(probs, "the WaitForExit() try block waits on $(wm.captures[1]), not $(recv)")
        end
    end
    return probs
end

# Applies the proposal patch to an LF copy of windows_gauntlet.ps1 in `td` with `git apply`
# (or `patch -p1`). Returns the patched text, or `nothing` when neither tool exists.
function _o10_apply_patch(td::AbstractString)
    mkpath(joinpath(td, "scripts"))
    target = joinpath(td, "scripts", "windows_gauntlet.ps1")
    write(target, replace(read(_O10_GAUNTLET, String), "\r\n" => "\n"))
    patchf = joinpath(td, "o10.patch")
    write(patchf, replace(read(_O10_PATCH, String), "\r\n" => "\n"))
    git = Sys.which("git")
    tool = Sys.which("patch")
    cmd = git !== nothing ? `$git apply --verbose $patchf` : tool !== nothing ? `$tool -p1 -i $patchf` : nothing
    cmd === nothing && return nothing
    r = _o10_run(cmd; dir = td)
    @test r.rc == 0
    r.rc == 0 || @info "proposal patch did not apply" r.out r.err
    return r.rc == 0 ? read(target, String) : ""
end

function _o10_ps_parses(shell::AbstractString, td::AbstractString, ps1::AbstractString)::Bool
    snippet = joinpath(td, "parse_check.ps1")
    write(snippet, _O10_PS_PARSE)
    r = _o10_run(`$shell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $snippet $ps1`;
                 env = Dict{String, Union{Nothing, String}}("XDG_CACHE_HOME" => mkpath(joinpath(td, "xdg"))))
    lines = split(strip(r.out), '\n')
    ok = r.rc == 0 && strip(lines[end]) == "PARSE_OK"
    ok || @info "PowerShell parse failed" shell ps1 r.out r.err
    return ok
end

# --- windows_gauntlet.ps1 execution in a fixture tree ---

function _o10_pid_alive(pid::Integer)::Bool
    pid > 0 || return false
    if Sys.iswindows()
        h = ccall((:OpenProcess, "kernel32"), stdcall, Ptr{Cvoid}, (UInt32, Cint, UInt32), 0x1000, 0, UInt32(pid))
        h == C_NULL && return false
        code = Ref{UInt32}(0)
        ok = ccall((:GetExitCodeProcess, "kernel32"), stdcall, Cint, (Ptr{Cvoid}, Ref{UInt32}), h, code)
        ccall((:CloseHandle, "kernel32"), stdcall, Cint, (Ptr{Cvoid},), h)
        return ok != 0 && code[] == 259  # STILL_ACTIVE
    end
    ccall(:kill, Cint, (Cint, Cint), pid, 0) == 0 || return false
    stat = "/proc/$(pid)/stat"
    if isfile(stat)
        s = try read(stat, String) catch; "" end
        j = findlast(')', s)
        j !== nothing && j + 2 <= lastindex(s) && s[j + 2] == 'Z' && return false
    end
    return true
end

# Polls (bounded) until `pid` has exited; true when it did.
function _o10_wait_exit(pid::Integer)::Bool
    for _ in 1:(_O10_BARRIER_S * 5)
        _o10_pid_alive(pid) || return true
        sleep(0.2)
    end
    return !_o10_pid_alive(pid)
end

# Apply ignorestatus to the Cmd before pipeline(...): Base.CmdRedirect has no ignorestatus method.
_o10_quiet_ignorestatus(cmd::Cmd) = pipeline(ignorestatus(cmd); stdout = devnull, stderr = devnull)
_o10_win_kill_cmd(pid::Integer) = _o10_quiet_ignorestatus(`taskkill /PID $pid /F`)

# Stops a stray process the test itself started (so a failing assertion cannot leak a sleeper).
function _o10_kill_pid(pid::Integer)
    pid > 0 || return
    if Sys.iswindows()
        run(_o10_win_kill_cmd(pid))
    else
        ccall(:kill, Cint, (Cint, Cint), pid, 9)
    end
    return
end

struct _O10Gauntlet
    rc::Int
    out::String
    err::String
    log::Vector{String}
    leftover_tmp::Vector{String}
    docs_pid::Int
    child_pid::Int
    taskkill::Vector{String}
end

# `release = (line, marker)`: once the gauntlet has logged `line`, wait a moment and then write the
# `marker` file a stub is blocked on. The pause only widens the window in which the gauntlet must
# itself wait for that stub; no assertion depends on its length.
function _o10_gauntlet(shell::AbstractString, base::AbstractString, name::AbstractString,
                       ps1_text::AbstractString, args::Vector{String};
                       env::AbstractDict = Dict{String, Union{Nothing, String}}(),
                       release::Union{Nothing, Tuple{String, String}} = nothing)::_O10Gauntlet
    d = joinpath(base, name)
    root, logd, tmp, stub = joinpath(d, "g"), joinpath(d, "log"), joinpath(d, "tmp"), joinpath(d, "stub")
    foreach(mkpath, (joinpath(root, "scripts"), logd, tmp, stub, joinpath(d, "xdg")))
    write(joinpath(root, "scripts", "windows_gauntlet.ps1"), ps1_text)
    write(joinpath(root, "scripts", "setup_windows_deps.ps1"), _O10_STUB_SETUP_PS1)
    write(joinpath(root, "run.ps1"), _O10_STUB_RUN_PS1)
    if Sys.iswindows()
        write(joinpath(stub, "julia.cmd"), replace(_O10_STUB_JULIA_CMD, "\n" => "\r\n"))
        write(joinpath(stub, "taskkill.cmd"), replace(_O10_STUB_TASKKILL_CMD, "\n" => "\r\n"))
    else
        write(joinpath(stub, "julia"), _O10_STUB_JULIA_SH)
        # windows_gauntlet.ps1 starts its children with `powershell`.
        write(joinpath(stub, "powershell"), "#!/bin/sh\nexec '$(shell)' \"\$@\"\n")
        write(joinpath(stub, "taskkill"), _O10_STUB_TASKKILL_SH)
        chmod(joinpath(stub, "julia"), 0o755)
        chmod(joinpath(stub, "taskkill"), 0o755)
        chmod(joinpath(stub, "powershell"), 0o755)
    end
    e = Dict{String, Union{Nothing, String}}(
        "PATH" => stub * _O10_PATHSEP * get(ENV, "PATH", ""),
        "O10_STUB_DIR" => logd, "O10_BARRIER_S" => string(_O10_BARRIER_S),
        "TMPDIR" => tmp, "TMP" => tmp, "TEMP" => tmp, "XDG_CACHE_HOME" => joinpath(d, "xdg"),
        "STRATA_TRIM_CARRYOVER" => nothing, "STRATA_LIBFREETYPE" => nothing,
        "O10_WAITS" => nothing, "O10_TRIM_BATCH" => nothing, "O10_STUB_FAIL" => nothing,
        "O10_STDERR_FOR" => nothing, "O10_JULIA_FAIL" => nothing,
        "O10_DOCS_CHILD" => nothing, "O10_TASKKILL_FAIL" => nothing,
    )
    merge!(e, env)
    logf = joinpath(logd, "calls.log")
    releaser = nothing
    if release !== nothing
        releaser = @async begin
            try
                for _ in 1:(_O10_BARRIER_S * 5)
                    # The stubs append under an exclusive lock, so a read can fail; just poll again.
                    lines = try
                        isfile(logf) ? readlines(logf) : String[]
                    catch
                        String[]
                    end
                    if any(l -> rstrip(l, '\r') == release[1], lines)
                        sleep(1.5)
                        break
                    end
                    sleep(0.2)
                end
            finally
                write(joinpath(logd, release[2]), "released")  # also on timeout, so nothing waits for the bound
            end
        end
    end
    r = _o10_run(`$shell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $(joinpath(root, "scripts", "windows_gauntlet.ps1")) $args`;
                 env = e, dir = root)
    releaser === nothing || wait(releaser)
    lines = isfile(logf) ? [String(rstrip(l, '\r')) for l in readlines(logf)] : String[]
    leftover = filter(f -> startswith(f, "tmp") && endswith(lowercase(f), ".tmp"), readdir(tmp))
    pidf = joinpath(logd, "start-docs")
    pid = isfile(pidf) ? something(tryparse(Int, strip(read(pidf, String))), 0) : 0
    if r.rc == -9 || any(startswith("BARRIER_TIMEOUT"), lines)
        @info "gauntlet run $(name) under $(shell)" r.rc r.out r.err lines
    end
    childf = joinpath(logd, "child-docs")
    child = isfile(childf) ? something(tryparse(Int, strip(read(childf, String))), 0) : 0
    tkf = joinpath(logd, "taskkill.log")
    tkl = isfile(tkf) ? [String(strip(l)) for l in readlines(tkf)] : String[]
    return _O10Gauntlet(r.rc, r.out, r.err, lines, leftover, pid, child, tkl)
end

# The calls.log a sequential gauntlet run writes. `carry` gives STRATA_TRIM_CARRYOVER before,
# during and after [8/9]; `trims` the trim targets in their order.
function _o10_seq_log(; docs::Bool = true, cpu::Bool = false, before::String = "<unset>",
                      during::String = before, after::String = before)::Vector{String}
    ev = ["SETUP"]
    call(c, carry) = push!(ev, "RUN $(c) carry=$(carry)", "END $(first(split(c))) rc=0")
    call("pkg-test", before)
    docs && call("docs", before)
    append!(ev, _O10_EXAMPLE_CALLS)
    call("app", before)
    call("visual-check --cpu-only", before)
    call(cpu ? "e2e-ui --cpu-only" : "e2e-ui", before)
    for t in _O10_TRIM_CMDS
        call(t, during)
    end
    call("crap", after)
    return ev
end

# `seq` up to and including the END line of `cmd`, with that line's rc replaced.
function _o10_until(seq::Vector{String}, cmd::String, rc::Int)::Vector{String}
    k = findfirst(==("END $(cmd) rc=0"), seq)
    return vcat(seq[1:(k - 1)], ["END $(cmd) rc=$(rc)"])
end

_o10_is_docs(l::AbstractString) = startswith(l, "RUN docs ") || startswith(l, "END docs ")

const _O10_ALL_PASSED = "ALL WINDOWS GAUNTLET GATES PASSED."
const _O10_CPU_ONLY = "WINDOWS GAUNTLET CPU-ONLY SUBSET PASSED"

_o10_index(out::AbstractString, s::AbstractString) = (r = findfirst(s, out); r === nothing ? 0 : first(r))

function _o10_gauntlet_behaviour(shell::AbstractString, patched::Union{Nothing, String})
    ps1 = replace(read(_O10_GAUNTLET, String), "\r\n" => "\n")
    E(pairs...) = Dict{String, Union{Nothing, String}}(pairs...)
    mktempdir() do base
        @testset "default: every gate in order, no carry-over" begin
            g = _o10_gauntlet(shell, base, "default", ps1, String[])
            @test g.rc == 0
            @test g.log == _o10_seq_log()
            @test occursin(_O10_ALL_PASSED, g.out)
            @test !occursin(_O10_CPU_ONLY, g.out)
            @test !occursin("deferred to run in parallel", g.out)
        end

        @testset "-TrimCarryOver -CpuOnly: carry-over only for [8/9], previous value restored" begin
            g = _o10_gauntlet(shell, base, "carry_prev", ps1, ["-TrimCarryOver", "-CpuOnly"];
                              env = E("STRATA_TRIM_CARRYOVER" => "prev"))
            @test g.rc == 0
            @test g.log == _o10_seq_log(; cpu = true, before = "prev", during = "1", after = "prev")
            @test occursin(_O10_CPU_ONLY, g.out)
            @test !occursin(_O10_ALL_PASSED, g.out)
        end

        @testset "-ParallelDocs -TrimCarryOver: docs overlaps [5/9]-[7/9] and counts as a gate" begin
            # docs only finishes once e2e-ui has finished, so a sequential docs gate cannot pass.
            g = _o10_gauntlet(shell, base, "parallel", ps1, ["-ParallelDocs", "-TrimCarryOver"];
                              env = E("O10_WAITS" => "docs=done-e2e-ui", "O10_STDERR_FOR" => "docs"))
            @test g.rc == 0
            @test filter(!_o10_is_docs, g.log) == _o10_seq_log(; docs = false, during = "1")
            @test filter(_o10_is_docs, g.log) == ["RUN docs carry=<unset>", "END docs rc=0"]
            run_docs = findfirst(==("RUN docs carry=<unset>"), g.log)
            last_example = findfirst(==(_O10_EXAMPLE_CALLS[end]), g.log)
            end_e2e = findfirst(==("END e2e-ui rc=0"), g.log)
            end_docs = findfirst(==("END docs rc=0"), g.log)
            @test run_docs !== nothing && last_example !== nothing && run_docs > last_example
            @test end_docs !== nothing && end_e2e !== nothing && end_docs > end_e2e
            @test occursin("=== [3/9] Documenter.jl Documentation (deferred to run in parallel with [5/9]-[7/9]) ===", g.out)
            @test occursin("=== [3/9] Documenter.jl Documentation (started in background) ===", g.out)
            k_result = _o10_index(g.out, "=== [3/9] Documenter.jl Documentation (parallel result) ===")
            @test k_result > _o10_index(g.out, "=== [7/9] E2E UI Replay ===") > 0
            @test _o10_index(g.out, "STUB-OUT docs") > k_result
            @test _o10_index(g.out, "STUB-ERR docs") > k_result
            @test occursin(_O10_ALL_PASSED, g.out)
            @test g.leftover_tmp == String[]
        end

        @testset "-ParallelDocs: the result waits for a docs build that is still running" begin
            # docs stays blocked until the gauntlet has finished [7/9], so it is still running when
            # the gauntlet collects its result; only waiting for it yields its output and exit code.
            g = _o10_gauntlet(shell, base, "parallel_slow_docs", ps1, ["-ParallelDocs"];
                              env = E("O10_WAITS" => "docs=release-docs", "O10_STDERR_FOR" => "docs"),
                              release = ("END e2e-ui rc=0", "release-docs"))
            @test g.rc == 0
            @test filter(_o10_is_docs, g.log) == ["RUN docs carry=<unset>", "END docs rc=0"]
            k_result = _o10_index(g.out, "=== [3/9] Documenter.jl Documentation (parallel result) ===")
            @test k_result > 0
            @test _o10_index(g.out, "STUB-OUT docs") > k_result
            @test _o10_index(g.out, "STUB-ERR docs") > k_result
            @test occursin(_O10_ALL_PASSED, g.out)
            @test g.leftover_tmp == String[]
        end

        @testset "-ParallelDocs: a failing docs build fails the gauntlet with its exit code" begin
            g = _o10_gauntlet(shell, base, "parallel_docs_fail", ps1, ["-ParallelDocs"];
                              env = E("O10_WAITS" => "docs=done-e2e-ui", "O10_STUB_FAIL" => "docs:7",
                                      "O10_STDERR_FOR" => "docs"))
            @test g.rc == 7
            @test filter(!_o10_is_docs, g.log) == _o10_seq_log(; docs = false)[1:findfirst(==("END e2e-ui rc=0"), _o10_seq_log(; docs = false))]
            @test filter(_o10_is_docs, g.log) == ["RUN docs carry=<unset>", "END docs rc=7"]
            @test occursin("STUB-OUT docs", g.out)
            @test !occursin(_O10_ALL_PASSED, g.out) && !occursin(_O10_CPU_ONLY, g.out)
            @test g.leftover_tmp == String[]
        end

        @testset "-ParallelDocs: a failing foreground gate stops the whole background docs tree" begin
            # app waits until docs has started; docs would wait (bounded) for a marker that never comes.
            # docs also starts a child that outlives the run.ps1 wrapper, like the julia docs build:
            # Kill() on the wrapper alone leaves it running with the redirected log open.
            g = _o10_gauntlet(shell, base, "parallel_app_fail", ps1, ["-ParallelDocs"];
                              env = E("O10_WAITS" => "app=start-docs;docs=done-never", "O10_STUB_FAIL" => "app:5",
                                      "O10_DOCS_CHILD" => "1"))
            try
                @test g.rc == 5
                @test g.docs_pid > 0
                @test g.child_pid > 0
                @test _o10_wait_exit(g.docs_pid)
                @test _o10_wait_exit(g.child_pid)  # the child of the wrapper is stopped too
                @test any(l -> occursin(r"(?i)/PID\s+\d+", l) && occursin(r"(?i)/T\b", l) && occursin(r"(?i)/F\b", l), g.taskkill)
                @test !any(startswith("RUN visual-check"), g.log)
                @test "RUN docs carry=<unset>" in g.log
                @test !any(startswith("END docs"), g.log)
                @test !("BARRIER_TIMEOUT docs" in g.log)  # stopped by the gauntlet, not by its own bound
                @test g.leftover_tmp == String[]
            finally
                _o10_kill_pid(g.child_pid)
            end
        end

        @testset "-ParallelDocs: Kill() still stops the docs wrapper when taskkill fails" begin
            g = _o10_gauntlet(shell, base, "parallel_app_fail_taskkill_fails", ps1, ["-ParallelDocs"];
                              env = E("O10_WAITS" => "app=start-docs;docs=done-never", "O10_STUB_FAIL" => "app:5",
                                      "O10_TASKKILL_FAIL" => "1"))
            @test g.rc == 5
            @test g.docs_pid > 0
            @test !isempty(g.taskkill)  # taskkill was tried first
            @test _o10_wait_exit(g.docs_pid)
            @test !("BARRIER_TIMEOUT docs" in g.log)
            @test g.leftover_tmp == String[]
        end

        @testset "-ParallelDocs: a gate failing after docs finished still removes the docs logs" begin
            # app fails only once docs is done, so the cleanup meets an already-exited docs process.
            g = _o10_gauntlet(shell, base, "parallel_app_fail_after_docs", ps1, ["-ParallelDocs"];
                              env = E("O10_WAITS" => "app=done-docs", "O10_STUB_FAIL" => "app:5"))
            @test g.rc == 5
            @test filter(_o10_is_docs, g.log) == ["RUN docs carry=<unset>", "END docs rc=0"]
            @test !any(startswith("RUN visual-check"), g.log)
            @test g.leftover_tmp == String[]
        end

        @testset "a failing trim target stops [8/9] with its exit code" begin
            g = _o10_gauntlet(shell, base, "trim_fail", ps1, ["-TrimCarryOver"];
                              env = E("O10_STUB_FAIL" => "vtools-trim:3"))
            @test g.rc == 3
            @test g.log == _o10_until(_o10_seq_log(; during = "1"), "vtools-trim", 3)
        end

        @testset "a failing sequential docs build fails the gauntlet" begin
            g = _o10_gauntlet(shell, base, "docs_fail", ps1, String[]; env = E("O10_STUB_FAIL" => "docs:7"))
            @test g.rc == 7
            @test g.log == _o10_until(_o10_seq_log(), "docs", 7)
        end

        @testset "a failing example suite fails the gauntlet" begin
            g = _o10_gauntlet(shell, base, "example_fail", ps1, String[];
                              env = E("O10_JULIA_FAIL" => "test/test_studio_example.jl"))
            @test g.rc == 4
            seq = _o10_seq_log()
            @test g.log == seq[1:findfirst(==(_O10_EXAMPLE_CALLS[6]), seq)]
        end

        if patched === nothing
            @test_skip "patched windows_gauntlet.ps1 (-TrimJobs) execution (needs git or patch)" == ""
        elseif isempty(patched)
            @test !isempty(patched)  # the proposal patch did not apply, so it cannot be executed
        else
            @testset "patched -TrimJobs 3: trims run in batches of 3, all with carry-over" begin
                g = _o10_gauntlet(shell, base, "trimjobs", patched, ["-TrimJobs", "3", "-TrimCarryOver"];
                                  env = E("O10_TRIM_BATCH" => "3", "O10_STDERR_FOR" => join(_O10_TRIM_CMDS, ";")))
                @test g.rc == 0
                is_trim(l) = any(t -> startswith(l, "RUN $(t) ") || startswith(l, "END $(t) "), _O10_TRIM_CMDS)
                seq = _o10_seq_log(; during = "1")
                @test filter(!is_trim, g.log) == filter(!is_trim, seq)
                tl = filter(is_trim, g.log)
                @test length(tl) == 18
                for b in 0:2
                    batch = _O10_TRIM_CMDS[(3b + 1):(3b + 3)]
                    chunk = tl[(6b + 1):min(6b + 6, length(tl))]
                    @test sort(filter(startswith("RUN "), chunk)) == sort(["RUN $(t) carry=1" for t in batch])
                    @test sort(filter(startswith("END "), chunk)) == sort(["END $(t) rc=0" for t in batch])
                end
                @test something(findfirst(==("RUN crap carry=<unset>"), g.log), 0) > something(findlast(is_trim, g.log), typemax(Int))
                for t in _O10_TRIM_CMDS
                    @test occursin("--- run.ps1 $(t) (parallel worker) ---", g.out)
                    k = _o10_index(g.out, "--- output: run.ps1 $(t) (exit=0) ---")
                    @test k > 0
                    @test _o10_index(g.out, "STUB-OUT $(t)") > k
                    @test _o10_index(g.out, "STUB-ERR $(t)") > k
                end
                @test occursin(_O10_ALL_PASSED, g.out)
                @test g.leftover_tmp == String[]
            end

            @testset "patched -TrimJobs 3: a failing target fails the gauntlet after its batch" begin
                g = _o10_gauntlet(shell, base, "trimjobs_fail", patched, ["-TrimJobs", "3"];
                                  # vacuum-trim fails only after its batch-mates finished, so the cleanup
                                  # meets already-exited workers.
                                  env = E("O10_TRIM_BATCH" => "3", "O10_STUB_FAIL" => "vacuum-trim:6",
                                          "O10_WAITS" => "vacuum-trim=done-vtools-trim;vacuum-trim=done-plife-trim"))
                @test g.rc == 6
                @test "END vtools-trim rc=0" in g.log && "END plife-trim rc=0" in g.log
                runs = filter(l -> startswith(l, "RUN ") && any(t -> startswith(l, "RUN $(t) "), _O10_TRIM_CMDS), g.log)
                @test sort(runs) == sort(["RUN $(t) carry=<unset>" for t in _O10_TRIM_CMDS[1:6]])
                @test !any(startswith("RUN crap"), g.log)
                @test occursin("--- output: run.ps1 vacuum-trim (exit=6) ---", g.out)
                @test g.leftover_tmp == String[]
            end

            @testset "patched -TrimJobs 3: a failing target stops its still-running batch-mates" begin
                # vtools-trim and plife-trim block on a marker that never comes, so they are still
                # running when vacuum-trim fails; the gauntlet has to stop them and clean up.
                g = _o10_gauntlet(shell, base, "trimjobs_fail_running", patched, ["-TrimJobs", "3"];
                                  env = E("O10_TRIM_BATCH" => "3", "O10_STUB_FAIL" => "vacuum-trim:6",
                                          "O10_WAITS" => "vtools-trim=done-never;plife-trim=done-never"))
                @test g.rc == 6
                @test "RUN vtools-trim carry=<unset>" in g.log && "RUN plife-trim carry=<unset>" in g.log
                @test !any(l -> startswith(l, "END vtools-trim") || startswith(l, "END plife-trim"), g.log)
                @test !any(startswith("BARRIER_TIMEOUT"), g.log)  # stopped by the gauntlet, not by their own bound
                @test !any(startswith("RUN crap"), g.log)
                @test g.leftover_tmp == String[]
            end

            @testset "patched, default -TrimJobs: trims stay sequential" begin
                g = _o10_gauntlet(shell, base, "trimjobs_default", patched, ["-TrimCarryOver"])
                @test g.rc == 0
                @test g.log == _o10_seq_log(; during = "1")
                @test !occursin("(parallel worker)", g.out)
                @test occursin(_O10_ALL_PASSED, g.out)
            end
        end
    end
end

@testset "O10 Windows gauntlet" begin
    patched_ref = Ref{Union{Nothing, String}}(nothing)

    @testset "SHA-256 oracle matches hashlib" begin
        @test [_o10_ref_sha256(p) for p in _O10_SHA_PAYLOADS] == _O10_SHA_EXPECTED
    end

    @testset "trim_build_helper.jl parses, has zero imports, and hashes correctly" begin
        mktempdir() do td
            vectors = vcat(_O10_SHA_PAYLOADS, [UInt8[(i * 37) % 256 for i in 0:199], UInt8[(i * 11) % 256 for i in 0:999]])
            files = String[]
            for (i, v) in enumerate(vectors)
                f = joinpath(td, "vec_$(i).bin")
                write(f, v)
                push!(files, f)
            end
            r = _o10_snippet(td, "helper_probe.jl", _O10_HELPER_PROBE, vcat([_O10_HELPER], files))
            kv = _o10_kv(r.out)
            @test get(kv, "PARSE_ERROR", "") == "false"
            @test get(kv, "HAS_IMPORT", "") == "false"
            shas = [String(strip(l[5:end])) for l in split(r.out, '\n') if startswith(l, "SHA=")]
            @test shas == [_o10_ref_sha256(v) for v in vectors]
            @test first(shas, length(_O10_SHA_EXPECTED)) == _O10_SHA_EXPECTED
        end
    end

    @testset "carry-over fingerprint: hit and invalidation" begin
        mktempdir() do td
            root = joinpath(td, "tree")
            _o10_write_tree(root)
            helper_copy = joinpath(td, "trim_build_helper_copy.jl")
            cp(_O10_HELPER, helper_copy)
            r = _o10_snippet(td, "carryover.jl", _O10_CARRYOVER, [_O10_HELPER, root, helper_copy])
            out = r.out
            kv = _o10_kv(out)
            @test occursin("\nDONE\n", "\n" * out)
            scen = Dict{String, Tuple{String, String}}()
            for line in split(out, '\n')
                m = match(r"^SCENARIO (\S+) fp=([0-9a-f]+) accepted=([01])$", rstrip(line))
                m === nothing || (scen[m.captures[1]] = (m.captures[2], m.captures[3]))
            end
            invalidating = ["project", "src_edit", "src_new", "src_nested", "src_nested_edit", "ex_edit", "ex_new",
                            "build_script", "juliac", "entry", "entry_outside", "entry_outside_edit", "out_name",
                            "julia_version", "julia_commit", "no_build_script", "no_juliac"]
            ignored = ["src_hidden", "src_cov", "src_lcov", "ex_hidden"]
            @test sort(collect(keys(scen))) == sort(vcat(["base"], invalidating, ignored))
            base_fp, base_hit = get(scen, "base", ("", ""))
            @test base_hit == "1"
            @test base_fp == _o10_expected_fp(root; helper = helper_copy, build_script = joinpath(root, "scripts", "build_app.jl"),
                                               juliac = joinpath(root, "juliac.jl"))
            seen = Set([base_fp])
            for name in invalidating
                fp, hit = get(scen, name, ("", ""))
                @test !(fp in seen)
                push!(seen, fp)
                @test hit == "0"
            end
            for name in ignored
                fp, hit = get(scen, name, ("", ""))
                @test fp == base_fp
                @test hit == "1"
            end
            fp_a = match(r"(?m)^HELPER_A fp=([0-9a-f]+)$", out)
            fp_b = match(r"(?m)^HELPER_B fp=([0-9a-f]+)$", out)
            @test fp_a !== nothing && fp_b !== nothing
            if fp_a !== nothing && fp_b !== nothing
                @test fp_a.captures[1] == base_fp
                @test fp_b.captures[1] != base_fp  # editing trim_build_helper.jl changes the fingerprint
            end
            stamp_hex = get(kv, "STAMP_HEX", "")
            @test stamp_hex == bytes2hex(Vector{UInt8}(_o10_stamp_text(base_fp, "FAKE_EXE_BYTES_v1", "1.12.7")))
            @test get(kv, "TMP_LEFT", "") == "0"
            @test get(kv, "HIT_BASE", "") == "1"
            for key in ("HIT_TAMPERED", "HIT_SCHEMA2", "HIT_NO_BINSHA", "HIT_EMPTY_BINSHA", "HIT_NO_FP",
                        "HIT_NO_STAMP", "HIT_NO_BINARY")
                @test get(kv, key, "") == "0"
            end
            @test get(kv, "HIT_REWRITTEN", "") == "1"
        end
    end

    @testset "carry-over rejects symlinks" begin
        mktempdir() do td
            real = joinpath(td, "real.exe")
            write(real, "FAKE_EXE_BYTES_v1")
            link = joinpath(td, "link.exe")
            can_link = try
                symlink(real, link)
                true
            catch e
                @info "cannot create a symlink here: symlink checks skipped" exception = e
                false
            end
            if !can_link
                @test_skip "carry-over symlink checks (needs permission to create symlinks)" == ""
            else
                r = _o10_snippet(td, "symlink.jl", _O10_SYMLINK, [_O10_HELPER, link, real, joinpath(td, "tree")])
                kv = _o10_kv(r.out)
                @test get(kv, "HIT_REAL", "") == "1"
                @test get(kv, "HIT_SYMLINK", "") == "0"
                @test get(kv, "FP_EQUAL", "") == "1"  # a symlinked file under src/ is not a fingerprint input
            end
        end
    end

    @testset "build_trimmed_exe carry-over (real helper, stub juliac)" begin
        mktempdir() do td
            root = joinpath(td, "tree")
            _o10_write_tree(root)
            rm(joinpath(root, "build", "app.exe"))
            bs = joinpath(root, "scripts", "build_app.jl")
            bindir = mkpath(joinpath(td, "fakejulia", "bin"))
            juliac = joinpath(mkpath(joinpath(td, "fakejulia", "share", "julia", "juliac")), "juliac.jl")
            write(juliac, _O10_JULIAC_STUB)
            tmp = mkpath(joinpath(td, "tmp"))
            jlog = joinpath(td, "juliac.log")
            env = Dict{String, Union{Nothing, String}}("O10_JULIAC_LOG" => jlog, "TMPDIR" => tmp, "TMP" => tmp,
                                                        "TEMP" => tmp, "STRATA_TRIM_CARRYOVER" => nothing)
            r = _o10_snippet(td, "build_driver.jl", _O10_BUILD_DRIVER, [_O10_HELPER, bindir, root, bs]; env = env)
            out = r.out
            @test occursin("\nDONE\n", "\n" * out)
            out_bin = joinpath(root, "build", Sys.iswindows() ? "app.exe" : "app")
            @test get(_o10_kv(out), "OUT", "") == out_bin
            # Text printed between BEGIN <step> and its STEP line, and the STEP fields.
            steps = Dict{String, Dict{String, String}}()
            seg = Dict{String, String}()
            cur = ""
            buf = IOBuffer()
            for line in split(out, '\n')
                if startswith(line, "BEGIN ")
                    cur = String(line[7:end])
                    buf = IOBuffer()
                elseif startswith(line, "STEP ")
                    m = match(r"^STEP (\S+) ret=(.*) juliac_runs=(\S+) stamp=(\S+) bin=(\S+)$", rstrip(line))
                    if m !== nothing
                        name = String(m.captures[1])
                        steps[name] = Dict(
                            "ret" => String(m.captures[2]),
                            "juliac_runs" => String(m.captures[3]),
                            "stamp" => String(m.captures[4]),
                            "bin" => String(m.captures[5]),
                        )
                        seg[name] = String(take!(buf))
                    end
                elseif !isempty(cur)
                    println(buf, line)
                end
            end
            ver = string(VERSION)
            com = string(Base.GIT_VERSION_INFO.commit)
            fp_of(r) = _o10_expected_fp(r; helper = _O10_HELPER, build_script = bs, juliac = juliac, version = ver, commit = com)
            fp_base = fp_of(root)
            demo = joinpath(root, "src", "Demo.jl")
            demo0 = read(demo)
            write(demo, "module Demo\nx = 2\nend\n")
            fp_edit = fp_of(root)
            write(demo, demo0)
            @test fp_edit != fp_base
            exe = "EXE:" * read(joinpath(root, "examples", "app.jl"), String)
            hexs(s) = bytes2hex(Vector{UInt8}(s))
            stamp_base = hexs(_o10_stamp_text(fp_base, exe, ver))
            stamp_edit = hexs(_o10_stamp_text(fp_edit, exe, ver))
            built(n, st) = (get(steps, n, Dict{String, String}()), st)
            expect = [
                # step          juliac runs  stamp after      binary after
                ("fresh",       "1",         stamp_base,      hexs(exe)),
                ("hit",         "0",         stamp_base,      hexs(exe)),
                ("off",         "1",         stamp_base,      hexs(exe)),
                ("off_zero",    "1",         stamp_base,      hexs(exe)),
                ("truthy",      "1",         stamp_base,      hexs(exe)),
                ("src_changed", "1",         stamp_edit,      hexs(exe)),
                ("reverted",    "1",         stamp_base,      hexs(exe)),
                ("hit2",        "0",         stamp_base,      hexs(exe)),
                ("tampered",    "1",         stamp_base,      hexs(exe)),
                ("fail",        "1",         "none",          hexs("PARTIAL")),
                ("after_fail",  "1",         stamp_base,      hexs(exe)),
                ("hit3",        "0",         stamp_base,      hexs(exe)),
            ]
            for (name, runs, st, bin) in expect
                s = get(steps, name, Dict{String, String}())
                @test get(s, "juliac_runs", "") == runs
                @test get(s, "stamp", "") == st
                @test get(s, "bin", "") == bin
                if name == "fail"
                    @test get(s, "ret", "") == "EXCEPTION:ProcessFailedException"
                else
                    @test get(s, "ret", "") == out_bin
                end
                is_hit = runs == "0"
                @test occursin("Carry-over HIT", get(seg, name, "")) == is_hit
                @test occursin("Building app with Julia", get(seg, name, "")) == !is_hit
            end
            # Every juliac call got the documented command line and an isolated temp dir.
            calls = isfile(jlog) ? readlines(jlog) : String[]
            @test length(calls) == 9
            entry = joinpath(root, "examples", "app.jl")
            for c in calls
                parts = split(c, '\x1e'; limit = 2)
                a, t = length(parts) == 2 ? (parts[1], parts[2]) : (c, "")
                @test split(a, '\x1f') == ["--output-exe", out_bin, "--experimental", "--trim=safe", "--verbose", entry]
                @test normpath(dirname(t)) == normpath(tmp)
                @test startswith(basename(t), "strata_trim_")
            end
            @test filter(startswith("strata_trim_"), readdir(tmp)) == String[]
        end
    end

    @testset "Julia subprocesses never take inline code" begin
        # Inline `julia -e "<code>"` breaks under quote-fragile Windows launchers.
        banned = Set(["-" * "e", "--" * "eval", "-" * "E", "--" * "print"])
        @test _o10_inline_code_tokens(@__FILE__, banned) == String[]
    end

    @testset "_o10_kill_pid command wraps Cmd with ignorestatus before pipeline" begin
        @test _o10_bad_ignorestatus_calls(read(@__FILE__, String); filename = @__FILE__) == String[]
        @test !isempty(_o10_bad_ignorestatus_calls("run(ignorestatus(pipeline(`taskkill /PID 1 /F`; stdout = devnull, stderr = devnull)))"))
        @test !isempty(_o10_bad_ignorestatus_calls("run(pipeline(`taskkill /PID 1 /F`; stdout = devnull) |> ignorestatus)"))
        @test isempty(_o10_bad_ignorestatus_calls("run(pipeline(ignorestatus(`taskkill /PID 1 /F`); stdout = devnull, stderr = devnull))"))
        win_cmd = try
            _o10_win_kill_cmd(12345)
        catch e
            e
        end
        @test win_cmd isa Base.CmdRedirect
        mktempdir() do td
            fail_jl = joinpath(td, "exit1.jl")
            write(fail_jl, "println(\"out\"); println(stderr, \"err\"); exit(1)\n")
            proc = try
                run(_o10_quiet_ignorestatus(_o10_julia(fail_jl)))
            catch e
                e
            end
            @test proc isa Base.Process
            @test proc isa Base.Process && proc.exitcode == 1
        end
    end

    @testset "windows_gauntlet.ps1 static PowerShell 5.1 validation" begin
        src = read(_O10_GAUNTLET, String)
        @test _o10_ps51_problems(src) == String[]
        @test occursin("[switch]\$TrimCarryOver", src)
        @test occursin("[switch]\$ParallelDocs", src)
        @test occursin("\$gatesPassed -eq 9", src)
        @test !occursin(r"\"-File\"\s*,\s*\$runPs1\b", src)
        # The lexer itself catches what it is meant to catch.
        @test !isempty(_o10_ps51_problems(replace(src, "if (-not \$ParallelDocs) {" => "if (-not \$ParallelDocs) ")))
        @test !isempty(_o10_ps51_problems(src * "\n\$x = \$a ?? \$b\n"))
        @test !isempty(_o10_ps51_problems(src * "\n\$x = \"open\n"))
        @test isempty(_o10_ps51_problems(src * "\n# a && b ?? c in a comment\n\$s = 'a || b'\n"))
    end

    @testset "windows_gauntlet.ps1 kills the docs build tree and waits for it in its own try block" begin
        src = read(_O10_GAUNTLET, String)
        @test _o10_ps_cleanup_problems(src; kills = 1) == String[]
        @test _o10_ps_cleanup_problems(replace(src, "\r\n" => "\n", "\n" => "\r\n"); kills = 1) == String[]
        kill_try = "try { \$docsProc.Kill() } catch {}"
        wait_try = "try { \$docsProc.WaitForExit() } catch {}"
        tk_try = "try { & taskkill /PID \$docsProc.Id /T /F | Out-Null } catch {}"
        @test occursin(kill_try, src) && occursin(wait_try, src) && occursin(tk_try, src)
        # Reformatting (CRLF, indentation, line breaks) does not change the verdict.
        spread = replace(src,
            kill_try => "try\n{\n   \$docsProc . Kill ( )\n}\ncatch {}",
            wait_try => "try   {\r\n\t\$docsProc.WaitForExit( )  ;\r\n}   catch {}")
        @test spread != src
        @test _o10_ps_cleanup_problems(replace(spread, "\n" => "\r\n"); kills = 1) == String[]
        # Mutants: each must be reported.
        same_try = "try { \$docsProc.Kill(); \$docsProc.WaitForExit() } catch {}"
        mutants = [
            "R2F: Kill and WaitForExit in one try, separate wait removed" =>
                replace(src, kill_try => same_try, wait_try => ""),
            "Kill and WaitForExit in one try, separate wait kept" =>
                replace(src, kill_try => same_try),
            "Kill and WaitForExit in one multi-line try" =>
                replace(src, kill_try => "try {\r\n\$docsProc.Kill()\r\n\$docsProc.WaitForExit()\r\n} catch {}", wait_try => ""),
            "separate wait removed" => replace(src, wait_try => ""),
            "separate wait only in a comment" => replace(src, wait_try => "# \$docsProc.WaitForExit()"),
            "separate wait only in a string" => replace(src, wait_try => "Write-Host '\$docsProc.WaitForExit()'"),
            "separate wait moved inside the HasExited block" =>
                replace(src, kill_try => kill_try * "; " * wait_try, wait_try => ""),
            "wait without a try block" => replace(src, wait_try => "\$docsProc.WaitForExit()"),
            "wait on another object" => replace(src, wait_try => "try { \$docsOut.WaitForExit() } catch {}"),
            "extra statement before the wait" => replace(src, wait_try => "Start-Sleep 1; " * wait_try),
            "kill outside the HasExited block" =>
                replace(src, "if (-not \$docsProc.HasExited) {" => "if (\$true) {"),
            "plain Kill(): taskkill removed" => replace(src, tk_try => ""),
            "taskkill without /T" => replace(src, "taskkill /PID \$docsProc.Id /T /F" => "taskkill /PID \$docsProc.Id /F"),
            "taskkill without /F" => replace(src, "taskkill /PID \$docsProc.Id /T /F" => "taskkill /PID \$docsProc.Id /T"),
            "taskkill on another pid" => replace(src, "taskkill /PID \$docsProc.Id /T /F" => "taskkill /PID \$PID /T /F"),
            "taskkill only in a comment" => replace(src, tk_try => "# & taskkill /PID \$docsProc.Id /T /F"),
            "taskkill only in a string" => replace(src, tk_try => "Write-Host '& taskkill /PID \$docsProc.Id /T /F'"),
            "taskkill after Kill()" => replace(src, tk_try => "", kill_try => kill_try * "\n" * tk_try),
            "taskkill without a try block" => replace(src, tk_try => "& taskkill /PID \$docsProc.Id /T /F | Out-Null"),
            "taskkill in the same try as WaitForExit" =>
                replace(src, tk_try => "try { & taskkill /PID \$docsProc.Id /T /F | Out-Null; \$docsProc.WaitForExit() } catch {}"),
            "taskkill in the same try as Kill()" =>
                replace(src, tk_try => "try { & taskkill /PID \$docsProc.Id /T /F | Out-Null; \$docsProc.Kill() } catch {}", kill_try => ""),
        ]
        for (label, m) in mutants
            @test m != src
            @test !isempty(_o10_ps_cleanup_problems(m; kills = 1))
            @test !isempty(_o10_ps_cleanup_problems(replace(m, "\n" => "\r\n"); kills = 1))
        end
    end

    @testset "proposal patch applies cleanly and validates" begin
        @test isfile(joinpath(_O10_PROPOSAL_DIR, "PROPOSAL.md"))
        @test isfile(_O10_PATCH)
        mktempdir() do td
            patched = _o10_apply_patch(td)
            if patched === nothing
                @test_skip "proposal patch application (needs git or patch)" == ""
            else
                @test _o10_ps51_problems(patched) == String[]
                @test occursin(r"\[int\]\$TrimJobs\s*=\s*1\b", patched)
                @test !occursin(r"\"-File\"\s*,\s*\$runPs1\b", patched)
                # The docs build's cleanup (script) and each batch item's cleanup (patch) both wait
                # in their own try block after the HasExited block, never in Kill()'s try.
                @test _o10_ps_cleanup_problems(patched; kills = 2) == String[]
                @test _o10_ps_cleanup_problems(replace(patched, "\n" => "\r\n"); kills = 2) == String[]
                p_kill = "try { \$item.Proc.Kill() } catch {}"
                p_wait = "try { \$item.Proc.WaitForExit() } catch {}"
                p_tk = "try { & taskkill /PID \$item.Proc.Id /T /F | Out-Null } catch {}"
                @test occursin(p_kill, patched) && occursin(p_wait, patched) && occursin(p_tk, patched)
                for (label, m) in [
                        "patch: plain Kill(), taskkill removed" => replace(patched, p_tk => ""),
                        "patch: taskkill without /T" => replace(patched, "taskkill /PID \$item.Proc.Id /T /F" => "taskkill /PID \$item.Proc.Id /F"),
                        "patch: taskkill without /F" => replace(patched, "taskkill /PID \$item.Proc.Id /T /F" => "taskkill /PID \$item.Proc.Id /T"),
                        "patch: taskkill on the wrong object" => replace(patched, "taskkill /PID \$item.Proc.Id /T /F" => "taskkill /PID \$proc.Id /T /F"),
                        "patch: taskkill after Kill()" => replace(patched, p_tk => "", p_kill => p_kill * "\n" * p_tk),
                    ]
                    @test m != patched
                    @test !isempty(_o10_ps_cleanup_problems(m; kills = 2))
                end
                @test !isempty(_o10_ps_cleanup_problems(
                    replace(patched, p_kill => "try { \$item.Proc.Kill(); \$item.Proc.WaitForExit() } catch {}", p_wait => ""); kills = 2))
                @test !isempty(_o10_ps_cleanup_problems(
                    replace(patched, p_kill => "try { \$item.Proc.Kill(); \$item.Proc.WaitForExit() } catch {}"); kills = 2))
                patched_ref[] = patched
            end
        end
    end

    @testset "windows_gauntlet.ps1 under PowerShell" begin
        pwsh = Sys.which("pwsh")
        winps = Sys.iswindows() ? Sys.which("powershell") : nothing
        shells = Tuple{String, Union{Nothing, String}}[("pwsh", pwsh), ("Windows PowerShell", winps)]
        for (label, shell) in shells
            if shell === nothing
                why = label == "pwsh" ? "needs PowerShell 7" : "Windows only"
                @info "$(label) not available: its windows_gauntlet.ps1 parse and execution checks skipped"
                @test_skip "windows_gauntlet.ps1 under $(label) ($(why))" == ""
                continue
            end
            @testset "$(label)" begin
                mktempdir() do td
                    @test _o10_ps_parses(shell, td, _O10_GAUNTLET)
                    if patched_ref[] !== nothing
                        pf = joinpath(td, "patched_windows_gauntlet.ps1")
                        write(pf, patched_ref[])
                        @test _o10_ps_parses(shell, td, pf)
                    end
                end
                _o10_gauntlet_behaviour(shell, patched_ref[])
            end
        end
    end
end
