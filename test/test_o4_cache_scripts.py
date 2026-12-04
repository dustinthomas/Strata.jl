#!/usr/bin/env python3
"""Lightweight tests for O4 caching scripts (sysimage_cache_key.jl, build_shm_worker_sysimage.jl, setup_windows_deps.ps1)."""

from __future__ import annotations

import json
import pathlib
import re
import subprocess
import tempfile
import unittest


WT = pathlib.Path(__file__).resolve().parent.parent


class TestO4CacheScripts(unittest.TestCase):
    def test_sysimage_cache_key_deterministic_and_sensitive(self) -> None:
        key_script = str(WT / "scripts/sysimage_cache_key.jl")
        with tempfile.TemporaryDirectory(prefix="o4_key_") as td:
            pdir = pathlib.Path(td)
            (pdir / "Project.toml").write_text('name = "Worker"\n')

            def _run_key() -> str:
                res = subprocess.run(
                    ["julia", "--startup-file=no", key_script, str(pdir)],
                    capture_output=True,
                    text=True,
                    timeout=20,
                    check=True,
                )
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

    def test_build_shm_worker_sysimage_parses_cleanly(self) -> None:
        script = WT / "scripts/build_shm_worker_sysimage.jl"
        res = subprocess.run(
            [
                "julia",
                "--startup-file=no",
                "-e",
                f'Meta.parseall(read({json.dumps(str(script))}, String)); println("PARSE_OK")',
            ],
            capture_output=True,
            text=True,
            timeout=20,
            check=True,
        )
        self.assertIn("PARSE_OK", res.stdout)
        txt = script.read_text()
        for tok in ("sysimage_cache_key.jl", "--check-only", "--build-inner", "--cache-dir=", "--worker-project=", "--print-cache-key"):
            self.assertIn(tok, txt)

    def test_setup_windows_deps_ps1_structure(self) -> None:
        ps1 = (WT / "scripts/setup_windows_deps.ps1").read_text()
        self.assertEqual(ps1.count("{"), ps1.count("}"))
        self.assertEqual(ps1.count("("), ps1.count(")"))
        for tok in ("$CacheDir", "$NoCache", "STRATA_WIN_DEPS_CACHE", "Restore-CachedDll", "Save-CachedDll", "SDL2.dll", "freetype.dll", "dlopen"):
            self.assertIn(tok, ps1)


if __name__ == "__main__":
    unittest.main()
