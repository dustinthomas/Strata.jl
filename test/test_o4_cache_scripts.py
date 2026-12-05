#!/usr/bin/env python3
"""Lightweight tests for O4 caching scripts (sysimage_cache_key.jl, build_shm_worker_sysimage.jl, setup_windows_deps.ps1)."""

from __future__ import annotations

import ast
import hashlib
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile
import unittest


WT = pathlib.Path(__file__).resolve().parent.parent

# Generous subprocess timeouts: Julia startup can be slow on a loaded machine.
# These are process limits, not timing assertions.
JULIA_TIMEOUT_S = 600

# Julia code is never passed inline on the command line. Some Windows `julia`
# launchers (.cmd/.bat or small re-quoting wrappers) rebuild the command line
# without escaping embedded double quotes, which corrupts inline code. Each
# snippet below is written to a temporary .jl file and receives its inputs via
# ARGS, so only plain file paths cross the process boundary.

_PARSE_CHECK_JL = """\
path = ARGS[1]
ex = Meta.parseall(read(path, String); filename = path)
function _o4_has_parse_error(e)
    e isa Expr || return false
    (e.head === :error || e.head === :incomplete) && return true
    return any(_o4_has_parse_error, e.args)
end
println(_o4_has_parse_error(ex) ? "PARSE_ERROR" : "PARSE_OK")
"""

_SHA256_PROBE_JL = """\
include(ARGS[1])
println("HEADER=julia=$(VERSION)|arch=$(Sys.ARCH)|kernel=$(Sys.KERNEL)")
for p in ARGS[2:end]
    println("SHA=", _sha256_bytes(read(p)))
end
"""


def _run_julia(args: list[str]) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        ["julia", "--startup-file=no", *args],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        timeout=JULIA_TIMEOUT_S,
        check=False,
    )


def _run_julia_snippet(td: pathlib.Path, name: str, code: str, args: list[str]) -> subprocess.CompletedProcess[str]:
    snippet = td / name
    snippet.write_text(code, encoding="utf-8")
    return _run_julia([str(snippet), *args])


class TestO4CacheScripts(unittest.TestCase):
    def _assert_file_bytes(self, path: pathlib.Path, expected: bytes) -> None:
        self.assertTrue(path.is_file(), msg=f"missing file: {path}")
        self.assertEqual(path.read_bytes() if path.is_file() else None, expected)

    def test_sysimage_cache_key_deterministic_and_sensitive(self) -> None:
        key_script = str(WT / "scripts/sysimage_cache_key.jl")
        with tempfile.TemporaryDirectory(prefix="o4_key_") as td:
            pdir = pathlib.Path(td)
            (pdir / "Project.toml").write_text('name = "Worker"\n')

            def _run_key() -> str:
                res = _run_julia([key_script, str(pdir)])
                self.assertEqual(res.returncode, 0, msg=f"stdout={res.stdout!r} stderr={res.stderr!r}")
                return res.stdout.strip()

            k1 = _run_key()
            k2 = _run_key()
            self.assertRegex(k1, r"^[0-9a-f]{64}$")
            self.assertEqual(k1, k2)

            (pdir / "Manifest.toml").write_text('# manifest v1\n[[deps.FFTW]]\nversion = "1.10.0"\n')
            k3 = _run_key()
            self.assertRegex(k3, r"^[0-9a-f]{64}$")
            self.assertNotEqual(k1, k3)

            (pdir / "Project.toml").write_text('name = "Worker"\n[compat]\njulia = "1.12"\n')
            k4 = _run_key()
            self.assertNotEqual(k3, k4)

    def test_sysimage_cache_key_sha256_and_layout(self) -> None:
        key_script = WT / "scripts/sysimage_cache_key.jl"
        with tempfile.TemporaryDirectory(prefix="o4_sha_") as td:
            tdp = pathlib.Path(td)
            # Lengths straddle the SHA-256 padding boundaries (55/56/63/64/65) and multiple blocks.
            payloads = [b"", b"abc", b"a" * 55, b"b" * 56, b"c" * 63, b"d" * 64, b"e" * 65, bytes(range(256)) * 5]
            paths = []
            for i, data in enumerate(payloads):
                p = tdp / f"payload_{i}.bin"
                p.write_bytes(data)
                paths.append(str(p))
            res = _run_julia_snippet(tdp, "o4_sha_probe.jl", _SHA256_PROBE_JL, [str(key_script), *paths])
            self.assertEqual(res.returncode, 0, msg=f"stdout={res.stdout!r} stderr={res.stderr!r}")
            lines = res.stdout.splitlines()
            got = [ln[len("SHA="):] for ln in lines if ln.startswith("SHA=")]
            self.assertEqual(got, [hashlib.sha256(d).hexdigest() for d in payloads])

            header = [ln[len("HEADER="):] for ln in lines if ln.startswith("HEADER=")]
            self.assertEqual(len(header), 1)

            pdir = tdp / "proj"
            pdir.mkdir()
            proj = b'name = "Worker"\n'
            man = b'# manifest v1\n[[deps.FFTW]]\nversion = "1.10.0"\n'
            (pdir / "Project.toml").write_bytes(proj)
            key_res = _run_julia([str(key_script), str(pdir)])
            self.assertEqual(key_res.returncode, 0, msg=f"stdout={key_res.stdout!r} stderr={key_res.stderr!r}")
            buf = (header[0] + "\n").encode()
            buf += b"FILE:Project.toml:%d\n" % len(proj) + proj + b"\n"
            buf += b"MISSING:Manifest.toml\n"
            self.assertEqual(key_res.stdout.strip(), hashlib.sha256(buf).hexdigest())

            (pdir / "Manifest.toml").write_bytes(man)
            key_res2 = _run_julia([str(key_script), str(pdir)])
            self.assertEqual(key_res2.returncode, 0, msg=f"stdout={key_res2.stdout!r} stderr={key_res2.stderr!r}")
            buf2 = (header[0] + "\n").encode()
            buf2 += b"FILE:Project.toml:%d\n" % len(proj) + proj + b"\n"
            buf2 += b"FILE:Manifest.toml:%d\n" % len(man) + man + b"\n"
            self.assertEqual(key_res2.stdout.strip(), hashlib.sha256(buf2).hexdigest())

    def test_build_shm_worker_sysimage_parses_cleanly(self) -> None:
        script = WT / "scripts/build_shm_worker_sysimage.jl"
        with tempfile.TemporaryDirectory(prefix="o4_parse_") as td:
            res = _run_julia_snippet(pathlib.Path(td), "o4_parse_check.jl", _PARSE_CHECK_JL, [str(script)])
        self.assertEqual(res.returncode, 0, msg=f"stdout={res.stdout!r} stderr={res.stderr!r}")
        self.assertIn("PARSE_OK", res.stdout)
        self.assertNotIn("PARSE_ERROR", res.stdout)
        txt = script.read_text()
        for tok in ("sysimage_cache_key.jl", "--check-only", "--build-inner", "--cache-dir=", "--worker-project=", "--print-cache-key"):
            self.assertIn(tok, txt)

    def test_julia_calls_avoid_inline_code(self) -> None:
        # Guard against reintroducing inline `julia -e "<code>"` calls, which break
        # under quote-fragile Windows launchers.
        banned = {"-" + "e", "--" + "eval", "-" + "E", "--" + "print"}
        tree = ast.parse(pathlib.Path(__file__).read_text(encoding="utf-8"))
        found = [
            (node.lineno, node.value)
            for node in ast.walk(tree)
            if isinstance(node, ast.Constant) and isinstance(node.value, str) and node.value in banned
        ]
        self.assertEqual(found, [])

    def test_setup_windows_deps_ps1_structure(self) -> None:
        ps1 = (WT / "scripts/setup_windows_deps.ps1").read_text()
        self.assertEqual(ps1.count("{"), ps1.count("}"))
        self.assertEqual(ps1.count("("), ps1.count(")"))
        for tok in ("$CacheDir", "$NoCache", "STRATA_WIN_DEPS_CACHE", "Restore-CachedDll", "Save-CachedDll", "SDL2.dll", "freetype.dll", "dlopen"):
            self.assertIn(tok, ps1)


    @unittest.skipUnless(sys.platform == "win32" and shutil.which("pwsh") is not None, "needs Windows with PowerShell 7 (pwsh)")
    def test_setup_windows_deps_ps1_cache_behaviour(self) -> None:
        ps1 = str(WT / "scripts/setup_windows_deps.ps1")
        with tempfile.TemporaryDirectory(prefix="o4_ps1_") as td:
            tdp = pathlib.Path(td)
            stub = tdp / "stub"
            stub.mkdir()
            # Stand-in for the final `julia ... dlopen` verification: the DLLs here are fake bytes.
            (stub / "julia.cmd").write_text("@echo off\r\necho Windows_native_deps_OK\r\nexit /b 0\r\n", encoding="ascii", newline="")
            for sub in ("tmp", "profile", "localappdata"):
                (tdp / sub).mkdir()
            env = dict(os.environ)
            env["PATH"] = str(stub) + os.pathsep + env.get("PATH", "")
            env["TEMP"] = env["TMP"] = str(tdp / "tmp")
            env["USERPROFILE"] = str(tdp / "profile")
            env["LOCALAPPDATA"] = str(tdp / "localappdata")
            # Any download attempt must fail fast instead of reaching the network.
            env["HTTP_PROXY"] = env["HTTPS_PROXY"] = env["ALL_PROXY"] = "http://127.0.0.1:9"
            env.pop("NO_PROXY", None)
            env.pop("STRATA_WIN_DEPS_CACHE", None)

            def _ps(args: list[str], extra_env: dict[str, str] | None = None) -> subprocess.CompletedProcess[str]:
                run_env = dict(env)
                if extra_env:
                    run_env.update(extra_env)
                return subprocess.run(
                    ["pwsh", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", ps1, *args],
                    capture_output=True,
                    text=True,
                    encoding="utf-8",
                    errors="replace",
                    timeout=JULIA_TIMEOUT_S,
                    check=False,
                    env=run_env,
                )

            # A: empty DestDir restores both DLLs from an explicit -CacheDir.
            cache_a = tdp / "cache_a"
            cache_a.mkdir()
            (cache_a / "SDL2.dll").write_bytes(b"cached-sdl2")
            (cache_a / "freetype.dll").write_bytes(b"cached-freetype")
            dest_a = tdp / "dest_a"
            res = _ps(["-DestDir", str(dest_a), "-CacheDir", str(cache_a)])
            self.assertEqual(res.returncode, 0, msg=f"stdout={res.stdout!r} stderr={res.stderr!r}")
            self._assert_file_bytes(dest_a / "SDL2.dll", b"cached-sdl2")
            self._assert_file_bytes(dest_a / "freetype.dll", b"cached-freetype")
            self.assertIn("Restored SDL2.dll from cache", res.stdout)
            self.assertIn("Restored freetype.dll from cache", res.stdout)

            # B: existing DestDir DLLs are saved into an empty cache.
            cache_b = tdp / "cache_b"
            dest_b = tdp / "dest_b"
            dest_b.mkdir()
            (dest_b / "SDL2.dll").write_bytes(b"local-sdl2")
            (dest_b / "freetype.dll").write_bytes(b"local-freetype")
            res = _ps(["-DestDir", str(dest_b), "-CacheDir", str(cache_b)])
            self.assertEqual(res.returncode, 0, msg=f"stdout={res.stdout!r} stderr={res.stderr!r}")
            self._assert_file_bytes(cache_b / "SDL2.dll", b"local-sdl2")

            # C: -NoCache neither creates nor fills the cache.
            cache_c = tdp / "cache_c"
            res = _ps(["-DestDir", str(dest_b), "-CacheDir", str(cache_c), "-NoCache"])
            self.assertEqual(res.returncode, 0, msg=f"stdout={res.stdout!r} stderr={res.stderr!r}")
            self.assertFalse(cache_c.exists())

            # D: STRATA_WIN_DEPS_CACHE is the default cache when -CacheDir is omitted.
            cache_d = tdp / "cache_d"
            cache_d.mkdir()
            (cache_d / "SDL2.dll").write_bytes(b"env-sdl2")
            (cache_d / "freetype.dll").write_bytes(b"env-freetype")
            dest_d = tdp / "dest_d"
            res = _ps(["-DestDir", str(dest_d)], {"STRATA_WIN_DEPS_CACHE": str(cache_d)})
            self.assertEqual(res.returncode, 0, msg=f"stdout={res.stdout!r} stderr={res.stderr!r}")
            self._assert_file_bytes(dest_d / "SDL2.dll", b"env-sdl2")
            self._assert_file_bytes(dest_d / "freetype.dll", b"env-freetype")


if __name__ == "__main__":
    unittest.main()
