import ast
import hashlib
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


# Generous subprocess limit: Julia startup can be slow on a loaded machine. This is a
# process limit, not a timing assertion.
SUBPROCESS_TIMEOUT_S = 600

ROOT = Path(__file__).resolve().parent.parent
HELPER_JL = ROOT / "scripts" / "trim_build_helper.jl"
WIN_GAUNTLET_PS1 = ROOT / "scripts" / "windows_gauntlet.ps1"
PROPOSAL_DIR = ROOT / "docs" / "analysis" / "proposals" / "o10-windows-gauntlet-parallel"
PATCH_FILE = PROPOSAL_DIR / "patches" / "windows_gauntlet_parallel_trim.ps1.patch"

EXPECTED_TRIM_CMDS = [
    "trim",
    "gallery-trim",
    "rga-trim",
    "vacuum-trim",
    "vtools-trim",
    "plife-trim",
    "hmi-trim",
    "studio-trim",
    "shm-lab-trim",
]


def _ps_strip_comments_and_strings(src: str) -> str:
    """Minimal PowerShell 5.1 lexer stripping strings & comments for delimiter/PS7 checks."""
    out = []
    i = 0
    n = len(src)
    while i < n:
        ch = src[i]
        # Block comment <# ... #>
        if ch == "<" and i + 1 < n and src[i + 1] == "#":
            end = src.find("#>", i + 2)
            if end == -1:
                raise AssertionError("Unterminated PowerShell <# ... #> block comment")
            i = end + 2
            out.append(" ")
            continue
        # Line comment # ...
        if ch == "#":
            nl = src.find("\n", i)
            i = n if nl == -1 else nl
            continue
        # Single-quoted string '...' ('' escapes ')
        if ch == "'":
            i += 1
            while i < n:
                if src[i] == "'":
                    if i + 1 < n and src[i + 1] == "'":
                        i += 2
                        continue
                    i += 1
                    break
                i += 1
            else:
                raise AssertionError("Unterminated single-quoted PowerShell string")
            out.append(" STR ")
            continue
        # Double-quoted string "..." (` escapes next char)
        if ch == '"':
            i += 1
            while i < n:
                if src[i] == "`" and i + 1 < n:
                    i += 2
                    continue
                if src[i] == '"':
                    i += 1
                    break
                i += 1
            else:
                raise AssertionError("Unterminated double-quoted PowerShell string")
            out.append(" STR ")
            continue
        out.append(ch)
        i += 1
    return "".join(out)


def _validate_ps51_script(src: str):
    stripped = _ps_strip_comments_and_strings(src)
    stack = []
    pairs = {")": "(", "}": "{", "]": "["}
    for idx, ch in enumerate(stripped):
        if ch in "({[":
            stack.append((ch, idx))
        elif ch in ")}]":
            if not stack or stack[-1][0] != pairs[ch]:
                raise AssertionError(f"Unbalanced PowerShell delimiter {ch!r} at stripped offset {idx}")
            stack.pop()
    if stack:
        raise AssertionError(f"Unclosed PowerShell delimiter(s): {stack}")

    # Reject PowerShell 7-only constructs
    for forbidden in ("??", "&&", "||"):
        if forbidden in stripped:
            raise AssertionError(f"PowerShell 7-only operator {forbidden!r} found outside strings/comments")
    if re.search(r"(?i)-Parallel\b", stripped):
        raise AssertionError("PowerShell 7-only ForEach-Object -Parallel found")

    # All 9 gates and all 9 trim targets must remain present
    for gate_idx in range(1, 10):
        assert f"[{gate_idx}/9]" in src, f"Missing gate [{gate_idx}/9]"
    for cmd in EXPECTED_TRIM_CMDS:
        assert f'"{cmd}"' in src, f"Missing trim target {cmd}"


# Julia code is never passed inline on the command line. Some Windows `julia`
# launchers (.cmd/.bat or small re-quoting wrappers) rebuild the command line
# without escaping embedded double quotes, which corrupts inline code. Each snippet
# below runs from a temporary .jl file and receives its inputs through ARGS, so only
# plain file paths cross the process boundary.

_JL_PARSE_ERROR_FN = """\
function _o10_has_parse_error(e)
    e isa Expr || return false
    (e.head === :error || e.head === :incomplete) && return true
    return any(_o10_has_parse_error, e.args)
end
"""

# Parses ARGS[1], reports parse errors and `using`/`import` nodes, then (only when it
# parsed cleanly and has no imports) includes it and prints the SHA-256 of each file in ARGS[2:end].
_HELPER_PROBE_JL = _JL_PARSE_ERROR_FN + """\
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

# Drives the carry-over helpers against a tree the test has already written under
# ARGS[2]. Every scenario edits the tree, prints the fingerprint it gets and whether the
# stamp written for the unmodified tree still counts as a carry-over hit, then reverts.
_CARRYOVER_JL = """\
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
println("ARCH=", Sys.ARCH)
println("KERNEL=", Sys.KERNEL)
println("WORD_SIZE=", Sys.WORD_SIZE)
println("HELPER_SHA=", _sha256_file(abspath(helper_copy)))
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

edit(fpf, "project", joinpath(root, "Project.toml"), "name = \\"Other\\"\\n")
edit(fpf, "src_edit", joinpath(root, "src", "Demo.jl"), "module Demo\\nx = 1\\nend\\n")
edit(fpf, "src_new", joinpath(root, "src", "More.jl"), "more = 1\\n")
edit(fpf, "src_nested", joinpath(root, "src", "sub", "deeper", "Deeper.jl"), "deep = 1\\n")
edit(fpf, "src_nested_edit", joinpath(root, "src", "sub", "deeper", "Deep.jl"), "deep = 1\\n")
edit(fpf, "src_hidden", joinpath(root, "src", ".hidden.jl"), "hidden = 1\\n")
edit(fpf, "src_cov", joinpath(root, "src", "Demo.jl.cov"), "cov\\n")
edit(fpf, "src_lcov", joinpath(root, "src", "Demo.lcov"), "lcov\\n")
edit(fpf, "ex_edit", joinpath(root, "examples", "app.jl"), "println(2)\\n")
edit(fpf, "ex_new", joinpath(root, "examples", "other.jl"), "println(3)\\n")
edit(fpf, "ex_hidden", joinpath(root, "examples", ".hid"), "x\\n")
edit(fpf, "build_script", bs, "# modified\\n")
edit(fpf, "juliac", jc, "# juliac stub 2\\n")
report("entry", fpf(e = ("examples", "other.jl")))
report("entry_outside", fpf(e = ("extra_entry.jl",)))
edit(() -> fpf(e = ("extra_entry.jl",)), "entry_outside_edit", joinpath(root, "extra_entry.jl"), "outside = 2\\n")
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
write(helper_copy, old_helper, "\\n# edited\\n")
mb = Module(:HelperB)
Base.include(mb, helper_copy)
fp_b = Base.invokelatest(mb._trim_build_fingerprint, root, entry, "app"; build_script = bs, juliac_path = jc, julia_version = "1.12.7", julia_commit = "abc")
write(helper_copy, old_helper)
println("HELPER_A fp=", fp_a)
println("HELPER_B fp=", fp_b)

# The stamp is read back as written, and is rejected when it or the binary is not valid.
println("STAMP_TEXT_BEGIN")
print(read(stamp, String))
println("STAMP_TEXT_END")
println("TMP_LEFT=", count(f -> occursin(".tmp.", f), readdir(dirname(stamp))))
println("HIT_BASE=", _try_trim_carryover(out_bin, base_fp) ? 1 : 0)
bin_ok = read(out_bin)
write(out_bin, "TAMPERED_EXE_BYTES")
println("HIT_TAMPERED=", _try_trim_carryover(out_bin, base_fp) ? 1 : 0)
write(out_bin, bin_ok)
write(stamp, "schema=2\\nfingerprint=", base_fp, "\\nbinary_sha256=", _sha256_file(out_bin), "\\n")
println("HIT_SCHEMA2=", _try_trim_carryover(out_bin, base_fp) ? 1 : 0)
write(stamp, "schema=1\\nfingerprint=", base_fp, "\\n")
println("HIT_NO_BINSHA=", _try_trim_carryover(out_bin, base_fp) ? 1 : 0)
write(stamp, "schema=1\\nfingerprint=", base_fp, "\\nbinary_sha256=\\n")
println("HIT_EMPTY_BINSHA=", _try_trim_carryover(out_bin, base_fp) ? 1 : 0)
write(stamp, "schema=1\\nbinary_sha256=", _sha256_file(out_bin), "\\n")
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

_SYMLINK_JL = """\
include(ARGS[1])
out_bin = ARGS[2]
real = ARGS[3]
fp = "f" ^ 64
_write_trim_stamp(_trim_stamp_path(real), fp, _sha256_file(real), "1.12.7")
println("HIT_REAL=", _try_trim_carryover(real, fp) ? 1 : 0)
cp(_trim_stamp_path(real), _trim_stamp_path(out_bin))
println("HIT_SYMLINK=", _try_trim_carryover(out_bin, fp) ? 1 : 0)
# A symlinked file under src/ is not a fingerprint input.
tree = mktempdir()
mkpath(joinpath(tree, "src"))
write(joinpath(tree, "Project.toml"), "name = \\"T\\"\\n")
write(joinpath(tree, "src", "a.jl"), "a = 1\\n")
fp_plain = _trim_build_fingerprint(tree, ("src", "a.jl"), "t"; julia_version = "1", julia_commit = "c")
symlink(joinpath(tree, "src", "a.jl"), joinpath(tree, "src", "l.jl"))
fp_link = _trim_build_fingerprint(tree, ("src", "a.jl"), "t"; julia_version = "1", julia_commit = "c")
println("FP_EQUAL=", fp_plain == fp_link ? 1 : 0)
println("DONE")
"""

_PS_PARSE_PS1 = """\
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


def _kv(stdout: str) -> dict:
    """KEY=VALUE lines of a snippet's stdout (the last value wins)."""
    out = {}
    for line in stdout.splitlines():
        line = line.rstrip("\r")
        if "=" in line and " " not in line.split("=", 1)[0]:
            k, v = line.split("=", 1)
            out[k] = v
    return out


def _sha(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def _julia_exe() -> str:
    # Plain "julia" on PATH: on Windows that may be a launcher shim, which is why no
    # snippet is ever passed inline.
    return "julia"


def _powershells():
    shells = []
    if shutil.which("pwsh"):
        shells.append("pwsh")
    if sys.platform == "win32" and shutil.which("powershell"):
        shells.append("powershell")
    return shells


class TestO10WindowsGauntlet(unittest.TestCase):
    def run_snippet(self, td, name: str, code: str, args):
        """Runs a Julia snippet from a file; fails (an assertion) on a non-zero exit, and says
        so separately when the snippet itself did not parse."""
        path = Path(td) / name
        path.write_text(code, encoding="utf-8", newline="\n")
        res = subprocess.run(
            [_julia_exe(), "--startup-file=no", str(path), *[str(a) for a in args]],
            capture_output=True, text=True, encoding="utf-8", errors="replace",
            timeout=SUBPROCESS_TIMEOUT_S, check=False,
        )
        if res.returncode != 0 and ("ParseError" in res.stderr or "syntax:" in res.stderr):
            self.fail(f"snippet {name} does not parse:\n{res.stderr}")
        self.assertEqual(res.returncode, 0, msg=f"{name}:\n{res.stdout}\n{res.stderr}")
        return res

    def test_windows_gauntlet_ps51_static_validation(self):
        src = WIN_GAUNTLET_PS1.read_text(encoding="utf-8")
        _validate_ps51_script(src)
        self.assertIn("[switch]$TrimCarryOver", src)
        self.assertIn("[switch]$ParallelDocs", src)
        self.assertIn("$gatesPassed -eq 9", src)

    def _assert_powershell_parses(self, shell: str, td, ps1: Path, label: str):
        res = self.run_snippet_ps(shell, td, ps1)
        self.assertEqual(res.returncode, 0, msg=f"{label}: {res.stdout}\n{res.stderr}")
        self.assertEqual(res.stdout.strip().splitlines()[-1:], ["PARSE_OK"], msg=f"{label}: {res.stdout}")

    def run_snippet_ps(self, shell: str, td, ps1: Path):
        snippet = Path(td) / "parse_check.ps1"
        snippet.write_text(_PS_PARSE_PS1, encoding="utf-8", newline="\n")
        return subprocess.run(
            [shell, "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", str(snippet), str(ps1)],
            capture_output=True, text=True, encoding="utf-8", errors="replace",
            timeout=SUBPROCESS_TIMEOUT_S, check=False,
        )

    def test_windows_gauntlet_parses_in_powershell(self):
        shells = _powershells()
        if not shells:
            self.skipTest("needs PowerShell (pwsh, or Windows PowerShell on Windows) to parse windows_gauntlet.ps1")
        with tempfile.TemporaryDirectory(prefix="o10_ps_") as td:
            for shell in shells:
                with self.subTest(shell=shell):
                    self._assert_powershell_parses(shell, td, WIN_GAUNTLET_PS1, "windows_gauntlet.ps1")

    def test_proposal_patch_applies_cleanly_and_validates(self):
        self.assertTrue(PROPOSAL_DIR.joinpath("PROPOSAL.md").is_file())
        self.assertTrue(PATCH_FILE.is_file())
        if shutil.which("patch") is None:
            self.skipTest("needs the `patch` tool to apply the proposal patch")
        with tempfile.TemporaryDirectory() as td:
            target_dir = Path(td) / "scripts"
            target_dir.mkdir(parents=True)
            patched_ps1 = target_dir / "windows_gauntlet.ps1"
            patched_ps1.write_text(WIN_GAUNTLET_PS1.read_text(encoding="utf-8"), encoding="utf-8")
            res = subprocess.run(
                ["patch", "-p1", "-i", str(PATCH_FILE)],
                cwd=td, capture_output=True, text=True, timeout=SUBPROCESS_TIMEOUT_S,
            )
            self.assertEqual(res.returncode, 0, res.stdout + "\n" + res.stderr)
            patched = patched_ps1.read_text(encoding="utf-8")
            _validate_ps51_script(patched)
            self.assertRegex(patched, r"\[int\]\$TrimJobs\s*=\s*1\b")
            for shell in _powershells():
                with self.subTest(shell=shell):
                    self._assert_powershell_parses(shell, td, patched_ps1, "patched windows_gauntlet.ps1")

    def test_julia_snippets_never_take_inline_code(self):
        # An inline `julia -e "<code>"` breaks under quote-fragile Windows launchers.
        banned = {"-" + "e", "--" + "eval", "-" + "E", "--" + "print"}
        tree = ast.parse(Path(__file__).read_text(encoding="utf-8"))
        hits = [n.lineno for n in ast.walk(tree)
                if isinstance(n, ast.Constant) and isinstance(n.value, str) and n.value in banned]
        self.assertEqual(hits, [])

    def test_trim_build_helper_parses_and_has_zero_imports_and_sha256_vectors(self):
        vectors = [
            b"",
            b"abc",
            b"a" * 55,
            b"a" * 56,
            b"a" * 63,
            b"a" * 64,
            b"a" * 65,
            bytes((i * 37) % 256 for i in range(200)),
            bytes((i * 11) % 256 for i in range(1000)),
        ]
        with tempfile.TemporaryDirectory() as td:
            files = []
            for i, v in enumerate(vectors):
                f = Path(td) / f"vec_{i}.bin"
                f.write_bytes(v)
                files.append(f)
            res = self.run_snippet(td, "helper_probe.jl", _HELPER_PROBE_JL, [HELPER_JL, *files])
        kv = _kv(res.stdout)
        self.assertEqual(kv.get("PARSE_ERROR"), "false", "trim_build_helper.jl has a parse error")
        self.assertEqual(kv.get("HAS_IMPORT"), "false", "trim_build_helper.jl must remain 100% zero-import!")
        shas = [l.split("=", 1)[1].strip() for l in res.stdout.splitlines() if l.startswith("SHA=")]
        self.assertEqual(shas, [_sha(v) for v in vectors])

    def _write_tree(self, root: Path):
        for d in ("src", "examples", "scripts", "build"):
            (root / d).mkdir(parents=True, exist_ok=True)
        (root / "Project.toml").write_bytes(b'name = "Demo"\n')
        (root / "src" / "Demo.jl").write_bytes(b"module Demo\nend\n")
        # Two directory levels, so labels built from a nested path need their separators normalised.
        (root / "src" / "sub" / "deeper").mkdir(parents=True, exist_ok=True)
        (root / "src" / "sub" / "deeper" / "Deep.jl").write_bytes(b"deep = 0\n")
        (root / "examples" / "ui" / "panels").mkdir(parents=True, exist_ok=True)
        (root / "examples" / "ui" / "panels" / "extra.jl").write_bytes(b"extra = 0\n")
        (root / "examples" / "app.jl").write_bytes(b"println(1)\n")
        (root / "scripts" / "build_app.jl").write_bytes(b'build_trimmed_exe("app", ("examples", "app.jl"), "app")\n')
        (root / "juliac.jl").write_bytes(b"# juliac stub\n")
        (root / "extra_entry.jl").write_bytes(b"outside = 1\n")
        (root / "build" / "app.exe").write_bytes(b"FAKE_EXE_BYTES_v1")

    @staticmethod
    def _expected_fingerprint(root: Path, helper: Path, kv: dict) -> str:
        """The documented fingerprint layout, rebuilt independently of the helper."""
        def tree(sub):
            out = []
            base = root / sub
            for p in sorted(base.rglob("*")):
                if p.is_file() and not p.name.startswith(".") and not p.name.endswith((".cov", ".lcov")):
                    out.append((sub + "/" + p.relative_to(base).as_posix(), p))
            return out
        lines = [
            "schema=1", "julia_version=1.12.7", "julia_commit=abc",
            f"arch={kv['ARCH']}", f"kernel={kv['KERNEL']}", f"word_size={kv['WORD_SIZE']}",
            "out_name=app", "entry=examples/app.jl", "flags=--experimental --trim=safe",
        ]
        inputs = [("Project.toml", root / "Project.toml")] + tree("src") + tree("examples")
        inputs.append(("__helper__/trim_build_helper.jl", helper))
        inputs.append(("__build_script__/build_app.jl", root / "scripts" / "build_app.jl"))
        inputs.append(("__juliac__/juliac.jl", root / "juliac.jl"))
        for label, p in sorted(inputs, key=lambda t: t[0]):
            data = p.read_bytes()
            lines.append(f"{label}|{len(data)}|{_sha(data)}")
        return _sha(("\n".join(lines) + "\n").encode("utf-8"))

    def test_trim_carryover_fingerprint_hit_and_invalidation(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td) / "tree"
            root.mkdir()
            self._write_tree(root)
            helper_copy = Path(td) / "trim_build_helper_copy.jl"
            helper_copy.write_bytes(HELPER_JL.read_bytes())
            res = self.run_snippet(td, "carryover.jl", _CARRYOVER_JL, [HELPER_JL, root, helper_copy])
            out = res.stdout.replace("\r\n", "\n")
            kv = _kv(out)
            self.assertIn("\nDONE\n", "\n" + out)

            scen = {}
            for line in out.splitlines():
                m = re.match(r"SCENARIO (\S+) fp=([0-9a-f]+) accepted=([01])$", line.rstrip())
                if m:
                    scen[m.group(1)] = (m.group(2), m.group(3))
            invalidating = [
                "project", "src_edit", "src_new", "src_nested", "src_nested_edit", "ex_edit", "ex_new", "build_script", "juliac",
                "entry", "entry_outside", "entry_outside_edit", "out_name", "julia_version", "julia_commit", "no_build_script", "no_juliac",
            ]
            ignored = ["src_hidden", "src_cov", "src_lcov", "ex_hidden"]
            self.assertEqual(sorted(scen), sorted(["base"] + invalidating + ignored))

            base_fp, base_hit = scen["base"]
            self.assertEqual(base_hit, "1", "carry-over must HIT on a byte-identical tree")
            self.assertEqual(base_fp, self._expected_fingerprint(root, helper_copy, kv))
            seen = {base_fp}
            for name in invalidating:
                fp, hit = scen[name]
                self.assertNotIn(fp, seen, msg=f"{name}: fingerprint did not change")
                seen.add(fp)
                self.assertEqual(hit, "0", msg=f"{name}: stale stamp accepted")
            for name in ignored:
                fp, hit = scen[name]
                self.assertEqual(fp, base_fp, msg=f"{name}: must not affect the fingerprint")
                self.assertEqual(hit, "1", msg=name)

            self.assertNotEqual(kv.get("HELPER_SHA"), None)
            fp_a = re.search(r"^HELPER_A fp=([0-9a-f]+)$", out, re.M)
            fp_b = re.search(r"^HELPER_B fp=([0-9a-f]+)$", out, re.M)
            self.assertTrue(fp_a and fp_b)
            self.assertEqual(fp_a.group(1), base_fp)
            self.assertNotEqual(fp_b.group(1), base_fp, msg="editing trim_build_helper.jl must change the fingerprint")

            m = re.search(r"STAMP_TEXT_BEGIN\n(.*?)STAMP_TEXT_END", out, re.S)
            self.assertIsNotNone(m)
            self.assertEqual(
                m.group(1).split("\n"),
                ["schema=1", f"fingerprint={base_fp}", f"binary_sha256={_sha(b'FAKE_EXE_BYTES_v1')}", "julia_version=1.12.7", ""],
            )
            self.assertEqual(kv.get("TMP_LEFT"), "0")
            self.assertEqual(kv.get("HIT_BASE"), "1")
            for key in ("HIT_TAMPERED", "HIT_SCHEMA2", "HIT_NO_BINSHA", "HIT_EMPTY_BINSHA", "HIT_NO_FP",
                        "HIT_NO_STAMP", "HIT_NO_BINARY"):
                self.assertEqual(kv.get(key), "0", msg=key)
            self.assertEqual(kv.get("HIT_REWRITTEN"), "1")

    def test_trim_carryover_rejects_symlinks(self):
        with tempfile.TemporaryDirectory() as td:
            real = Path(td) / "real.exe"
            real.write_bytes(b"FAKE_EXE_BYTES_v1")
            link = Path(td) / "link.exe"
            try:
                os.symlink(real, link)
            except (OSError, NotImplementedError, AttributeError) as ex:
                self.skipTest(f"cannot create a symlink here: {ex}")
            res = self.run_snippet(td, "symlink.jl", _SYMLINK_JL, [HELPER_JL, link, real])
            kv = _kv(res.stdout)
            self.assertEqual(kv.get("HIT_REAL"), "1")
            self.assertEqual(kv.get("HIT_SYMLINK"), "0")
            self.assertEqual(kv.get("FP_EQUAL"), "1", msg="a symlinked file under src/ must not be a fingerprint input")


if __name__ == "__main__":
    unittest.main()
