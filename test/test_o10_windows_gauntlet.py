import hashlib
import json
import os
import re
import subprocess
import tempfile
import unittest
from pathlib import Path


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


class TestO10WindowsGauntlet(unittest.TestCase):
    def test_windows_gauntlet_ps51_static_validation(self):
        src = WIN_GAUNTLET_PS1.read_text(encoding="utf-8")
        _validate_ps51_script(src)
        self.assertIn("[switch]$TrimCarryOver", src)
        self.assertIn("[switch]$ParallelDocs", src)
        self.assertIn("$gatesPassed -eq 9", src)

    def test_proposal_patch_applies_cleanly_and_validates(self):
        self.assertTrue(PROPOSAL_DIR.joinpath("PROPOSAL.md").is_file())
        self.assertTrue(PATCH_FILE.is_file())
        with tempfile.TemporaryDirectory() as td:
            target_dir = Path(td) / "scripts"
            target_dir.mkdir(parents=True)
            patched_ps1 = target_dir / "windows_gauntlet.ps1"
            patched_ps1.write_text(WIN_GAUNTLET_PS1.read_text(encoding="utf-8"), encoding="utf-8")
            res = subprocess.run(
                ["patch", "-p1", "-i", str(PATCH_FILE)],
                cwd=td,
                capture_output=True,
                text=True,
                timeout=15,
            )
            self.assertEqual(res.returncode, 0, res.stdout + "\n" + res.stderr)
            _validate_ps51_script(patched_ps1.read_text(encoding="utf-8"))
            self.assertIn("$TrimJobs", patched_ps1.read_text(encoding="utf-8"))

    def test_trim_build_helper_zero_imports_and_sha256_vectors(self):
        vectors = [
            b"",
            b"abc",
            b"a" * 55,
            b"a" * 56,
            b"a" * 64,
            bytes((i * 37) % 256 for i in range(200)),
        ]
        expected = [hashlib.sha256(v).hexdigest() for v in vectors]

        jl_code = f"""
        src = read({json.dumps(str(HELPER_JL))}, String)
        ast = Meta.parseall(src; filename = "trim_build_helper.jl")
        function has_import(ex)
            ex isa Expr || return false
            (ex.head === :using || ex.head === :import) && return true
            return any(has_import, ex.args)
        end
        @assert !has_import(ast) "trim_build_helper.jl must remain 100% zero-import!"
        include({json.dumps(str(HELPER_JL))})
        vecs = {json.dumps([list(v) for v in vectors])}
        exps = {json.dumps(expected)}
        for (v, e) in zip(vecs, exps)
            got = _sha256_bytes(UInt8.(v))
            @assert got == e "SHA-256 mismatch: got=$got expected=$e"
        end
        println("SHA256_OK")
        """
        res = subprocess.run(
            ["julia", "--startup-file=no", "-e", jl_code],
            capture_output=True,
            text=True,
            timeout=30,
        )
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertIn("SHA256_OK", res.stdout)

    def test_trim_carryover_fingerprint_hit_and_invalidation(self):
        with tempfile.TemporaryDirectory() as td:
            jl_code = f"""
            include({json.dumps(str(HELPER_JL))})
            root = {json.dumps(td)}
            mkpath(joinpath(root, "src"))
            mkpath(joinpath(root, "examples"))
            mkpath(joinpath(root, "scripts"))
            mkpath(joinpath(root, "build"))

            write(joinpath(root, "Project.toml"), "name = \\"Demo\\"\\n")
            write(joinpath(root, "src", "Demo.jl"), "module Demo\\nend\\n")
            write(joinpath(root, "examples", "app.jl"), "println(1)\\n")
            bs = joinpath(root, "scripts", "build_app.jl")
            write(bs, "build_trimmed_exe(\\"app\\", (\\"examples\\", \\"app.jl\\"), \\"app\\")\\n")
            jc = joinpath(root, "juliac.jl")
            write(jc, "# juliac stub\\n")
            out_bin = joinpath(root, "build", "app.exe")
            write(out_bin, "FAKE_EXE_BYTES_v1")

            fp1 = _trim_build_fingerprint(root, ("examples", "app.jl"), "app"; build_script = bs, juliac_path = jc, julia_version = "1.12.7", julia_commit = "abc")
            _write_trim_stamp(_trim_stamp_path(out_bin), fp1, _sha256_file(out_bin), "1.12.7")
            @assert _try_trim_carryover(out_bin, fp1) "Expected carry-over HIT on byte-identical tree"

            # 1-byte change in src/ invalidates
            write(joinpath(root, "src", "Demo.jl"), "module Demo\\nx=1\\nend\\n")
            fp_src = _trim_build_fingerprint(root, ("examples", "app.jl"), "app"; build_script = bs, juliac_path = jc, julia_version = "1.12.7", julia_commit = "abc")
            @assert fp_src != fp1
            @assert !_try_trim_carryover(out_bin, fp_src)
            write(joinpath(root, "src", "Demo.jl"), "module Demo\\nend\\n")

            # 1-byte change in examples/ invalidates
            write(joinpath(root, "examples", "app.jl"), "println(2)\\n")
            fp_ex = _trim_build_fingerprint(root, ("examples", "app.jl"), "app"; build_script = bs, juliac_path = jc, julia_version = "1.12.7", julia_commit = "abc")
            @assert !_try_trim_carryover(out_bin, fp_ex)
            write(joinpath(root, "examples", "app.jl"), "println(1)\\n")

            # Julia version change invalidates
            fp_jv = _trim_build_fingerprint(root, ("examples", "app.jl"), "app"; build_script = bs, juliac_path = jc, julia_version = "1.12.8", julia_commit = "abc")
            @assert !_try_trim_carryover(out_bin, fp_jv)

            # Build script change invalidates
            write(bs, "# modified\\n")
            fp_bs = _trim_build_fingerprint(root, ("examples", "app.jl"), "app"; build_script = bs, juliac_path = jc, julia_version = "1.12.7", julia_commit = "abc")
            @assert !_try_trim_carryover(out_bin, fp_bs)

            # Binary tampering invalidates even with original fp1
            write(out_bin, "TAMPERED_EXE_BYTES")
            @assert !_try_trim_carryover(out_bin, fp1)

            println("CARRYOVER_OK")
            """
            res = subprocess.run(
                ["julia", "--startup-file=no", "-e", jl_code],
                capture_output=True,
                text=True,
                timeout=30,
            )
            self.assertEqual(res.returncode, 0, res.stderr)
            self.assertIn("CARRYOVER_OK", res.stdout)


if __name__ == "__main__":
    unittest.main()
