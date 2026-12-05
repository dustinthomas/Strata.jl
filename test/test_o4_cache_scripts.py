#!/usr/bin/env python3
"""Lightweight tests for O4 caching scripts (sysimage_cache_key.jl, build_shm_worker_sysimage.jl, setup_windows_deps.ps1)."""

from __future__ import annotations

import ast
import hashlib
import io
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile
import unittest
import zipfile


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
println("VERSION=", VERSION)
println("COMMIT=", Base.GIT_VERSION_INFO.commit)
println("ARCH=", Sys.ARCH)
println("KERNEL=", Sys.KERNEL)
println("CPU=", Sys.CPU_NAME)
for p in ARGS[2:end]
    println("SHA=", _sha256_bytes(read(p)))
end
"""

# Drives scripts/build_shm_worker_sysimage.jl in-process: includes it (its
# `exit(main(ARGS))` only runs as a program) and calls `main` once per scenario
# line `name<TAB>out_dir<TAB>env<TAB>args`, where env is `K=V` items and args are
# separated by \x1f, and a value of <unset> deletes the variable. The ShmBridge
# workload is replaced by a counter; the inner build step is a real subprocess.
_BUILD_DRIVER_JL = """\
include(ARGS[1])
for line in eachline(ARGS[2])
    isempty(line) && continue
    name, outdir, envs, argstr = split(line, '\\t')
    saved = Dict{String, Union{Nothing, String}}()
    for kv in split(envs, '\\x1f'; keepempty = false)
        k, v = split(kv, '='; limit = 2)
        saved[String(k)] = get(ENV, String(k), nothing)
        if v == "<unset>"
            delete!(ENV, String(k))
        else
            ENV[String(k)] = String(v)
        end
    end
    args = String[split(argstr, '\\x1f'; keepempty = false)...]
    workload = Ref(0)
    println("BEGIN ", name)
    rc = try
        main(args; out_dir = String(outdir), run_workload = () -> (workload[] += 1; nothing))
    catch e
        println("EXCEPTION ", sprint(showerror, e))
        -1
    end
    println("END ", name, " rc=", rc, " workload=", workload[])
    for (k, v) in saved
        v === nothing ? delete!(ENV, k) : (ENV[k] = v)
    end
end
"""

# Stand-in for PackageCompiler, loaded through JULIA_LOAD_PATH. It never compiles
# anything: it logs its arguments and writes (or not) the requested output file.
_STUB_PACKAGECOMPILER_TOML = 'name = "PackageCompiler"\nuuid = "0a1b2c3d-0000-4000-8000-00000000c0de"\nversion = "9.8.7"\n'
_STUB_PACKAGECOMPILER_JL = """\
__precompile__(false)
module PackageCompiler
function create_sysimage(pkgs; sysimage_path, project, cpu_target = "unset", kwargs...)
    log = get(ENV, "O4_STUB_LOG", "")
    if !isempty(log)
        open(log, "a") do io
            println(io, "pkgs=", join(string.(pkgs), ","), "|project=", project, "|cpu_target=", cpu_target, "|out=", sysimage_path)
        end
    end
    mode = get(ENV, "O4_STUB_MODE", "write")
    mode == "write" && write(sysimage_path, "fresh-sysimage")
    mode == "empty" && write(sysimage_path, "")
    return nothing
end
end
"""

_SYSIMAGE_EXT = ".dll" if sys.platform == "win32" else ".dylib" if sys.platform == "darwin" else ".so"
_WIN_DEPS_CACHE_TAG = "sdl2-2.30.11_ft-2.13.3"


def _sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def _make_stub_packagecompiler(root: pathlib.Path) -> pathlib.Path:
    pkg = root / "PackageCompiler"
    (pkg / "src").mkdir(parents=True)
    (pkg / "Project.toml").write_text(_STUB_PACKAGECOMPILER_TOML, encoding="utf-8")
    (pkg / "src" / "PackageCompiler.jl").write_text(_STUB_PACKAGECOMPILER_JL, encoding="utf-8")
    return root


def _load_path(*entries: str) -> str:
    return os.pathsep.join(entries)


def _run_julia(args: list[str], env_extra: dict[str, str] | None = None,
               cwd: pathlib.Path | None = None) -> subprocess.CompletedProcess[str]:
    env = dict(os.environ)
    if env_extra:
        env.update(env_extra)
    return subprocess.run(
        ["julia", "--startup-file=no", *args],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        timeout=JULIA_TIMEOUT_S,
        check=False,
        env=env,
        cwd=str(cwd) if cwd else None,
    )


def _run_julia_snippet(td: pathlib.Path, name: str, code: str, args: list[str],
                       env_extra: dict[str, str] | None = None,
                       cwd: pathlib.Path | None = None) -> subprocess.CompletedProcess[str]:
    snippet = td / name
    snippet.write_text(code, encoding="utf-8")
    return _run_julia([str(snippet), *args], env_extra=env_extra, cwd=cwd)


def _key_header(probe: dict[str, str], packagecompiler: str) -> bytes:
    return (
        f"julia={probe['VERSION']}|commit={probe['COMMIT']}|arch={probe['ARCH']}|kernel={probe['KERNEL']}"
        f"|cpu_target=native|cpu={probe['CPU']}|packagecompiler={packagecompiler}\n"
    ).encode()


def _expected_key(probe: dict[str, str], packagecompiler: str, proj: pathlib.Path, script_dir: pathlib.Path) -> str:
    buf = _key_header(probe, packagecompiler)
    for fname in ("Project.toml", "Manifest.toml"):
        f = proj / fname
        if f.is_file():
            raw = f.read_bytes()
            buf += b"FILE:%s:%d\n" % (fname.encode(), len(raw)) + raw + b"\n"
        else:
            buf += b"MISSING:%s\n" % fname.encode()
    src = proj / "src"
    if src.is_dir():
        for rel in sorted(q.relative_to(src).as_posix() for q in src.rglob("*") if q.is_file()):
            raw = (src / rel).read_bytes()
            buf += b"SRC:%s:%d\n" % (rel.encode(), len(raw)) + raw + b"\n"
    else:
        buf += b"MISSING:src\n"
    for name in ("build_shm_worker_sysimage.jl", "sysimage_cache_key.jl", "trim_build_helper.jl"):
        f = script_dir / name
        if f.is_file():
            raw = f.read_bytes()
            buf += b"SCRIPT:%s:%d\n" % (name.encode(), len(raw)) + raw + b"\n"
        else:
            buf += b"MISSING:SCRIPT:%s\n" % name.encode()
    return hashlib.sha256(buf).hexdigest()


def _norm(path: str) -> str:
    return os.path.normcase(os.path.normpath(path))


class TestO4CacheScripts(unittest.TestCase):
    def _assert_file_bytes(self, path: pathlib.Path, expected: bytes) -> None:
        self.assertTrue(path.is_file(), msg=f"missing file: {path}")
        self.assertEqual(path.read_bytes() if path.is_file() else None, expected)

    def _probe(self, td: pathlib.Path, key_script: pathlib.Path, payloads: list[str] | None = None) -> tuple[dict[str, str], list[str]]:
        res = _run_julia_snippet(td, "o4_sha_probe.jl", _SHA256_PROBE_JL, [str(key_script), *(payloads or [])],
                                 env_extra={"JULIA_LOAD_PATH": "@stdlib"})
        self.assertEqual(res.returncode, 0, msg=f"stdout={res.stdout!r} stderr={res.stderr!r}")
        info: dict[str, str] = {}
        shas: list[str] = []
        for ln in res.stdout.splitlines():
            k, _, v = ln.partition("=")
            if k == "SHA":
                shas.append(v)
            elif k in ("VERSION", "COMMIT", "ARCH", "KERNEL", "CPU"):
                info[k] = v
        self.assertEqual(sorted(info), ["ARCH", "COMMIT", "CPU", "KERNEL", "VERSION"])
        return info, shas

    def _key_cli(self, key_script: pathlib.Path, proj: pathlib.Path, load_path: str = "@stdlib") -> str:
        res = _run_julia([str(key_script), str(proj)], env_extra={"JULIA_LOAD_PATH": load_path})
        self.assertEqual(res.returncode, 0, msg=f"stdout={res.stdout!r} stderr={res.stderr!r}")
        return res.stdout.strip()

    def test_sysimage_cache_key_deterministic_and_sensitive(self) -> None:
        key_script = WT / "scripts/sysimage_cache_key.jl"
        with tempfile.TemporaryDirectory(prefix="o4_key_") as td:
            pdir = pathlib.Path(td)
            (pdir / "Project.toml").write_text('name = "Worker"\n')

            k1 = self._key_cli(key_script, pdir)
            k2 = self._key_cli(key_script, pdir)
            self.assertRegex(k1, r"^[0-9a-f]{64}$")
            self.assertEqual(k1, k2)

            (pdir / "Manifest.toml").write_text('# manifest v1\n[[deps.FFTW]]\nversion = "1.10.0"\n')
            k3 = self._key_cli(key_script, pdir)
            self.assertRegex(k3, r"^[0-9a-f]{64}$")
            self.assertNotEqual(k1, k3)

            (pdir / "Project.toml").write_text('name = "Worker"\n[compat]\njulia = "1.12"\n')
            k4 = self._key_cli(key_script, pdir)
            self.assertNotEqual(k3, k4)

            (pdir / "src").mkdir()
            (pdir / "src" / "Worker.jl").write_text("module Worker end\n")
            k5 = self._key_cli(key_script, pdir)
            self.assertNotEqual(k4, k5)
            (pdir / "src" / "Worker.jl").write_text("module Worker\nf() = 1\nend\n")
            k6 = self._key_cli(key_script, pdir)
            self.assertNotEqual(k5, k6)

    def test_sysimage_cache_key_sha256_and_layout(self) -> None:
        real_key_script = WT / "scripts/sysimage_cache_key.jl"
        with tempfile.TemporaryDirectory(prefix="o4_sha_") as td:
            tdp = pathlib.Path(td)
            # Lengths straddle the SHA-256 padding boundaries (55/56/63/64/65) and multiple blocks.
            payloads = [b"", b"abc", b"a" * 55, b"b" * 56, b"c" * 63, b"d" * 64, b"e" * 65, bytes(range(256)) * 5]
            paths = []
            for i, data in enumerate(payloads):
                p = tdp / f"payload_{i}.bin"
                p.write_bytes(data)
                paths.append(str(p))
            probe, got = self._probe(tdp, real_key_script, paths)
            self.assertEqual(got, [hashlib.sha256(d).hexdigest() for d in payloads])

            # An isolated scripts/ directory so the build-script inputs can be edited.
            sdir = tdp / "scripts"
            sdir.mkdir()
            key_script = sdir / "sysimage_cache_key.jl"
            shutil.copyfile(real_key_script, key_script)
            (sdir / "build_shm_worker_sysimage.jl").write_bytes(b"# build v1\n")

            pdir = tdp / "proj"
            (pdir / "src" / "sub").mkdir(parents=True)
            (pdir / "Project.toml").write_bytes(b'name = "Worker"\n')
            (pdir / "src" / "B.jl").write_bytes(b"module B end\n")
            (pdir / "src" / "a.jl").write_bytes(b"a = 1\n")
            (pdir / "src" / "sub" / "c.jl").write_bytes(b"c = 3\n")

            seen = set()

            def _check(load_path: str = "@stdlib", packagecompiler: str = "none") -> None:
                key = self._key_cli(key_script, pdir, load_path)
                self.assertEqual(key, _expected_key(probe, packagecompiler, pdir, sdir))
                self.assertNotIn(key, seen)
                seen.add(key)

            _check()
            (pdir / "src" / "sub" / "c.jl").write_bytes(b"c = 4\n")
            _check()
            (pdir / "src" / "d.jl").write_bytes(b"")
            _check()
            (sdir / "build_shm_worker_sysimage.jl").write_bytes(b"# build v2\n")
            _check()
            (sdir / "trim_build_helper.jl").write_bytes(b"# helper\n")
            _check()
            (pdir / "Manifest.toml").write_bytes(b'# manifest v1\n[[deps.FFTW]]\nversion = "1.10.0"\n')
            _check()
            stubs = _make_stub_packagecompiler(tdp / "stubpkgs")
            _check(_load_path(str(stubs), "@stdlib"), "9.8.7")
            shutil.rmtree(pdir / "src")
            _check()

            # The real repository: the key covers src/** and the real build scripts.
            self.assertEqual(self._key_cli(real_key_script, WT), _expected_key(probe, "none", WT, WT / "scripts"))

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

    def test_build_shm_worker_sysimage_cache_behaviour(self) -> None:
        script = WT / "scripts/build_shm_worker_sysimage.jl"
        key_script = WT / "scripts/sysimage_cache_key.jl"
        ext = _SYSIMAGE_EXT
        with tempfile.TemporaryDirectory(prefix="o4_build_") as td:
            tdp = pathlib.Path(td)
            stubs = _make_stub_packagecompiler(tdp / "stubpkgs")
            lp_stub = _load_path("@", str(stubs), "@stdlib")
            lp_nostub = _load_path("@", "@stdlib")
            stub_log = tdp / "stub.log"
            worker = tdp / "worker"
            (worker / "src").mkdir(parents=True)
            (worker / "Project.toml").write_text('name = "Strata"\n')
            (worker / "src" / "Strata.jl").write_text("module Strata end\n")

            key_root = self._key_cli(key_script, WT, lp_stub)
            key_worker = self._key_cli(key_script, worker, lp_stub)
            self.assertNotEqual(key_root, key_worker)
            name_root = f"shm_worker_{key_root[:16]}{ext}"
            name_worker = f"shm_worker_{key_worker[:16]}{ext}"

            def out(n: str) -> pathlib.Path:
                return tdp / f"out_{n}"

            cache = {n: tdp / f"cache_{n}" for n in ("env", "restore", "empty", "missing", "emptybuild", "worker")}
            cache["restore"].mkdir()
            (cache["restore"] / name_root).write_bytes(b"cached-sysimage")
            cache["empty"].mkdir()
            (cache["empty"] / name_root).write_bytes(b"")
            out("missing").mkdir()
            (out("missing") / f"shm_worker{ext}").write_bytes(b"stale-sysimage")

            sep = "\x1f"
            scenarios = [
                ("print_root", "", ["--print-cache-key"]),
                ("print_worker", "", ["--print-cache-key", f"--worker-project={worker}"]),
                ("print_rel", "", ["--print-cache-key", "--worker-project=."]),
                ("check_only", "", ["--check-only"]),
                ("build_env", f"STRATA_SYSIMAGE_CACHE={cache['env']}", []),
                ("restore", "", [f"--cache-dir={cache['restore']}"]),
                ("empty", "", [f"--cache-dir={cache['empty']}"]),
                ("missing", f"JULIA_LOAD_PATH={lp_nostub}", [f"--cache-dir={cache['missing']}"]),
                ("emptybuild", "O4_STUB_MODE=empty", [f"--cache-dir={cache['emptybuild']}"]),
                ("worker", "", [f"--worker-project={worker}", f"--cache-dir={cache['worker']}"]),
            ]
            spec = tdp / "scenarios.tsv"
            spec.write_text("".join(f"{n}\t{out(n)}\t{e}\t{sep.join(a)}\n" for n, e, a in scenarios), encoding="utf-8")
            res = _run_julia_snippet(
                tdp, "o4_build_driver.jl", _BUILD_DRIVER_JL, [str(script), str(spec)],
                env_extra={"JULIA_LOAD_PATH": lp_stub, "O4_STUB_LOG": str(stub_log), "O4_STUB_MODE": "write",
                           "STRATA_SYSIMAGE_CACHE": ""},
                cwd=tdp,
            )
            self.assertEqual(res.returncode, 0, msg=f"stdout={res.stdout!r} stderr={res.stderr!r}")

            blocks: dict[str, tuple[str, str]] = {}
            cur: list[str] | None = None
            for ln in res.stdout.splitlines():
                if ln.startswith("BEGIN "):
                    cur = []
                elif ln.startswith("END ") and cur is not None:
                    name, _, tail = ln[len("END "):].partition(" ")
                    blocks[name] = ("\n".join(cur), tail)
                    cur = None
                elif cur is not None:
                    cur.append(ln)
            self.assertEqual(sorted(blocks), sorted(n for n, _, _ in scenarios), msg=res.stdout)

            stub_calls: dict[str, list[dict[str, str]]] = {n: [] for n, _, _ in scenarios}
            if stub_log.exists():
                for ln in stub_log.read_text(encoding="utf-8").splitlines():
                    call = dict(item.split("=", 1) for item in ln.split("|"))
                    for n, _, _ in scenarios:
                        if _norm(os.path.dirname(call["out"])) == _norm(str(out(n))):
                            stub_calls[n].append(call)

            def files(d: pathlib.Path) -> list[str]:
                return sorted(q.name for q in d.iterdir()) if d.exists() else []

            sysimg = f"shm_worker{ext}"
            # --print-cache-key prints the key for the selected worker project and nothing is built.
            for n, key in (("print_root", key_root), ("print_worker", key_worker), ("print_rel", key_root)):
                text, tail = blocks[n]
                self.assertEqual(tail, "rc=0 workload=0", msg=n)
                self.assertEqual([ln for ln in text.splitlines() if ln.startswith("key=")], [f"key={key}"], msg=n)
                self.assertEqual(stub_calls[n], [], msg=n)
                self.assertEqual(files(out(n)), [], msg=n)

            text, tail = blocks["check_only"]
            self.assertEqual(tail, "rc=0 workload=1")
            self.assertIn(f"check-only OK (output target: {out('check_only') / sysimg}, key={key_root[:16]})", text)
            self.assertEqual(stub_calls["check_only"], [])
            self.assertEqual(files(out("check_only")), [])

            # STRATA_SYSIMAGE_CACHE is the default cache; a fresh build is installed and cached.
            text, tail = blocks["build_env"]
            self.assertEqual(tail, "rc=0 workload=1")
            self.assertEqual(len(stub_calls["build_env"]), 1)
            call = stub_calls["build_env"][0]
            self.assertEqual(call["pkgs"], "Strata")
            self.assertEqual(call["cpu_target"], "native")
            self.assertEqual(_norm(call["project"]), _norm(str(WT)))
            self.assertEqual(files(out("build_env")), [sysimg])
            self._assert_file_bytes(out("build_env") / sysimg, b"fresh-sysimage")
            self.assertEqual(files(cache["env"]), [name_root])
            self._assert_file_bytes(cache["env"] / name_root, b"fresh-sysimage")

            # A non-empty cache entry is restored without building.
            text, tail = blocks["restore"]
            self.assertEqual(tail, "rc=0 workload=1")
            self.assertIn("Restored ShmBridge worker sysimage from cache", text)
            self.assertEqual(stub_calls["restore"], [])
            self.assertEqual(files(out("restore")), [sysimg])
            self._assert_file_bytes(out("restore") / sysimg, b"cached-sysimage")
            self.assertEqual(files(cache["restore"]), [name_root])

            # An empty cache entry is ignored, rebuilt and replaced.
            text, tail = blocks["empty"]
            self.assertEqual(tail, "rc=0 workload=1")
            self.assertNotIn("Restored", text)
            self.assertEqual(len(stub_calls["empty"]), 1)
            self._assert_file_bytes(out("empty") / sysimg, b"fresh-sysimage")
            self.assertEqual(files(cache["empty"]), [name_root])
            self._assert_file_bytes(cache["empty"] / name_root, b"fresh-sysimage")

            # Without PackageCompiler nothing is built, so a stale sysimage is neither replaced nor cached.
            text, tail = blocks["missing"]
            self.assertEqual(tail, "rc=0 workload=1")
            self.assertIn("No ShmBridge worker sysimage was built", text)
            self.assertEqual(stub_calls["missing"], [])
            self.assertEqual(files(out("missing")), [sysimg])
            self._assert_file_bytes(out("missing") / sysimg, b"stale-sysimage")
            self.assertEqual(files(cache["missing"]), [])

            # An empty build output is not installed or cached.
            text, tail = blocks["emptybuild"]
            self.assertEqual(tail, "rc=0 workload=1")
            self.assertIn("No ShmBridge worker sysimage was built", text)
            self.assertEqual(len(stub_calls["emptybuild"]), 1)
            self.assertEqual(files(out("emptybuild")), [])
            self.assertEqual(files(cache["emptybuild"]), [])

            # --worker-project is the project baked into the sysimage and keys the cache entry.
            text, tail = blocks["worker"]
            self.assertEqual(tail, "rc=0 workload=1")
            self.assertEqual(len(stub_calls["worker"]), 1)
            self.assertEqual(_norm(stub_calls["worker"][0]["project"]), _norm(str(worker)))
            self.assertEqual(files(cache["worker"]), [name_worker])
            self._assert_file_bytes(cache["worker"] / name_worker, b"fresh-sysimage")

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

    def test_setup_windows_deps_ps1_cache_behaviour(self) -> None:
        shells = []
        if shutil.which("pwsh"):
            shells.append("pwsh")
        if sys.platform == "win32" and shutil.which("powershell"):
            shells.append("powershell")
        if not shells:
            self.skipTest("needs PowerShell (pwsh, or Windows PowerShell on Windows)")
        for shell in shells:
            with self.subTest(shell=shell):
                self._ps1_cache_behaviour(shell)

    def _ps1_cache_behaviour(self, shell: str) -> None:
        ps1 = str(WT / "scripts/setup_windows_deps.ps1")
        tag = _WIN_DEPS_CACHE_TAG
        sdl, ft = b"sdl2-bytes", b"freetype-bytes"
        pins = ["-Sdl2Sha256", _sha256(sdl), "-FreetypeSha256", _sha256(ft)]
        with tempfile.TemporaryDirectory(prefix="o4_ps1_") as td:
            tdp = pathlib.Path(td)
            stub = tdp / "stub"
            stub.mkdir()
            # Stand-in for the final `julia ... dlopen` verification: the DLLs here are fake
            # bytes. O4_JULIA_STUB_RC=1 makes it fail the way a failed dlopen does.
            if sys.platform == "win32":
                (stub / "julia.cmd").write_text(
                    '@echo off\r\nif "%O4_JULIA_STUB_RC%"=="1" (\r\n  echo dlopen failed\r\n  exit /b 1\r\n)\r\n'
                    "echo Windows_native_deps_OK\r\nexit /b 0\r\n",
                    encoding="ascii", newline="")
            else:
                (stub / "julia").write_text(
                    '#!/bin/sh\nif [ "$O4_JULIA_STUB_RC" = "1" ]; then echo dlopen failed; exit 1; fi\n'
                    "echo Windows_native_deps_OK\nexit 0\n")
                (stub / "julia").chmod(0o755)
            for sub in ("profile", "localappdata"):
                (tdp / sub).mkdir()
            env = dict(os.environ)
            env["PATH"] = str(stub) + os.pathsep + env.get("PATH", "")
            env["USERPROFILE"] = str(tdp / "profile")
            env["LOCALAPPDATA"] = str(tdp / "localappdata")
            # Any download attempt must fail without reaching the network: the proxy is a
            # dead port, and each download target in TEMP is a directory, which cannot be written.
            env["HTTP_PROXY"] = env["HTTPS_PROXY"] = env["ALL_PROXY"] = "http://127.0.0.1:9"
            env.pop("NO_PROXY", None)
            env.pop("STRATA_WIN_DEPS_CACHE", None)
            sdl_zip_name = "SDL2-2.30.11-win32-x64.zip"

            def temp_dir(name: str, zip_bytes: bytes | None = None) -> pathlib.Path:
                t = tdp / f"tmp_{name}"
                t.mkdir()
                (t / "freetype-windows-binaries-2.13.3.zip").mkdir()
                if zip_bytes is None:
                    (t / sdl_zip_name).mkdir()
                else:
                    (t / sdl_zip_name).write_bytes(zip_bytes)
                return t

            def make_zip(dll: bytes) -> bytes:
                buf = io.BytesIO()
                with zipfile.ZipFile(buf, "w") as z:
                    z.writestr("SDL2.dll", dll)
                return buf.getvalue()

            def make_cache(root: pathlib.Path, entries: dict[str, bytes], manifest: dict[str, str] | None = None) -> pathlib.Path:
                d = root / tag
                d.mkdir(parents=True)
                for n, b in entries.items():
                    (d / n).write_bytes(b)
                recorded = {n: _sha256(b) for n, b in entries.items()}
                recorded.update(manifest or {})
                (d / "cache-manifest.txt").write_text("".join(f"{h}  {n}\n" for n, h in sorted(recorded.items())), encoding="ascii")
                return root

            def make_dest(name: str, entries: dict[str, bytes] | None = None) -> pathlib.Path:
                d = tdp / name
                d.mkdir()
                for n, b in (entries or {}).items():
                    (d / n).write_bytes(b)
                return d

            def run(name: str, args: list[str], extra_env: dict[str, str | None] | None = None,
                    zip_bytes: bytes | None = None) -> tuple[int, str]:
                run_env = dict(env)
                t = temp_dir(name, zip_bytes)
                run_env["TEMP"] = run_env["TMP"] = str(t)
                for k, v in (extra_env or {}).items():
                    if v is None:
                        run_env.pop(k, None)
                    else:
                        run_env[k] = v
                res = subprocess.run(
                    [shell, "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", ps1, *args],
                    capture_output=True, text=True, encoding="utf-8", errors="replace",
                    timeout=JULIA_TIMEOUT_S, check=False, env=run_env,
                )
                return res.returncode, f"{res.stdout}\n{res.stderr}"

            def cached_names(root: pathlib.Path) -> list[str]:
                d = root / tag
                return sorted(q.name for q in d.iterdir()) if d.exists() else []

            # A: an empty DestDir is restored from the cache, side DLLs included, without
            # overwriting a local side DLL. Paths contain [ ] to require literal path handling.
            cache_a = make_cache(tdp / "cache [a]", {"SDL2.dll": sdl, "freetype.dll": ft,
                                                     "libpng16.dll": b"cached-png", "zlib1.dll": b"cached-zlib"})
            dest_a = make_dest("dest [a]", {"zlib1.dll": b"local-zlib"})
            rc, outp = run("a", ["-DestDir", str(dest_a), "-CacheDir", str(cache_a), *pins])
            self.assertEqual(rc, 0, msg=outp)
            self._assert_file_bytes(dest_a / "SDL2.dll", sdl)
            self._assert_file_bytes(dest_a / "freetype.dll", ft)
            self._assert_file_bytes(dest_a / "libpng16.dll", b"cached-png")
            self._assert_file_bytes(dest_a / "zlib1.dll", b"local-zlib")
            self.assertIn("Restored SDL2.dll from cache", outp)
            self.assertIn("Restored freetype.dll from cache", outp)

            # B: DestDir DLLs whose contents match the expected SHA-256 are cached, after
            # verification, in the versioned subdirectory with a manifest.
            cache_b = tdp / "cache [b]"
            dest_b = make_dest("dest_b", {"SDL2.dll": sdl, "freetype.dll": ft})
            rc, outp = run("b", ["-DestDir", str(dest_b), "-CacheDir", str(cache_b), *pins])
            self.assertEqual(rc, 0, msg=outp)
            self.assertEqual(cached_names(cache_b), ["SDL2.dll", "cache-manifest.txt", "freetype.dll"])
            self.assertEqual(sorted(q.name for q in cache_b.iterdir()), [tag])
            self._assert_file_bytes(cache_b / tag / "SDL2.dll", sdl)
            self._assert_file_bytes(cache_b / tag / "freetype.dll", ft)
            manifest = (cache_b / tag / "cache-manifest.txt").read_text(encoding="ascii").split()
            self.assertEqual(sorted(zip(manifest[1::2], manifest[0::2])), [("SDL2.dll", _sha256(sdl)), ("freetype.dll", _sha256(ft))])

            # B2: DestDir DLLs with other contents are not cached under the versioned name.
            cache_b2 = tdp / "cache_b2"
            dest_b2 = make_dest("dest_b2", {"SDL2.dll": b"other-sdl2", "freetype.dll": b"other-freetype"})
            rc, outp = run("b2", ["-DestDir", str(dest_b2), "-CacheDir", str(cache_b2), *pins])
            self.assertEqual(rc, 0, msg=outp)
            self.assertEqual(cached_names(cache_b2), [])
            self.assertIn("Not caching", outp)

            # B3: a failed dlopen verification fails the script and caches nothing.
            cache_b3 = tdp / "cache_b3"
            dest_b3 = make_dest("dest_b3", {"SDL2.dll": sdl, "freetype.dll": ft})
            rc, outp = run("b3", ["-DestDir", str(dest_b3), "-CacheDir", str(cache_b3), *pins], {"O4_JULIA_STUB_RC": "1"})
            self.assertNotEqual(rc, 0, msg=outp)
            self.assertIn("dlopen failed", outp)
            self.assertEqual(cached_names(cache_b3), [])

            # C: -NoCache neither creates nor fills the cache.
            cache_c = tdp / "cache_c"
            dest_c = make_dest("dest_c", {"SDL2.dll": sdl, "freetype.dll": ft})
            rc, outp = run("c", ["-DestDir", str(dest_c), "-CacheDir", str(cache_c), "-NoCache", *pins])
            self.assertEqual(rc, 0, msg=outp)
            self.assertFalse(cache_c.exists())

            # D: STRATA_WIN_DEPS_CACHE is the default cache when -CacheDir is omitted.
            cache_d = make_cache(tdp / "cache_d", {"SDL2.dll": sdl, "freetype.dll": ft})
            dest_d = make_dest("dest_d")
            rc, outp = run("d", ["-DestDir", str(dest_d), *pins], {"STRATA_WIN_DEPS_CACHE": str(cache_d)})
            self.assertEqual(rc, 0, msg=outp)
            self._assert_file_bytes(dest_d / "SDL2.dll", sdl)
            self._assert_file_bytes(dest_d / "freetype.dll", ft)

            # D2: otherwise the default is the versioned cache under LOCALAPPDATA.
            lad = tdp / "lad"
            # PowerShell treats a backslash as a path separator on every platform.
            base = lad / "strata" / "win-deps-cache"
            make_cache(base, {"SDL2.dll": sdl, "freetype.dll": ft})
            dest_d2 = make_dest("dest_d2")
            rc, outp = run("d2", ["-DestDir", str(dest_d2), *pins], {"LOCALAPPDATA": str(lad)})
            self.assertEqual(rc, 0, msg=outp)
            self._assert_file_bytes(dest_d2 / "SDL2.dll", sdl)
            self._assert_file_bytes(dest_d2 / "freetype.dll", ft)

            # E/F/G: a cached SDL2.dll that is empty, disagrees with the manifest, or does not
            # match the expected SHA-256 is not restored; the script falls back to downloading.
            for name, entries, manifest_over, args in (
                ("e", {"SDL2.dll": b"", "freetype.dll": ft}, None, ["-Sdl2Sha256", _sha256(b""), "-FreetypeSha256", _sha256(ft)]),
                ("f", {"SDL2.dll": sdl, "freetype.dll": ft}, {"SDL2.dll": _sha256(b"something-else")}, pins),
                ("g", {"SDL2.dll": sdl, "freetype.dll": ft}, None, []),
            ):
                cache_x = make_cache(tdp / f"cache_{name}", entries, manifest_over)
                dest_x = make_dest(f"dest_{name}")
                rc, outp = run(name, ["-DestDir", str(dest_x), "-CacheDir", str(cache_x), *args])
                self.assertNotEqual(rc, 0, msg=f"{name}: {outp}")
                self.assertNotIn("Restored SDL2.dll", outp, msg=name)
                self.assertIn("Downloading SDL2", outp, msg=name)
                self.assertFalse((dest_x / "SDL2.dll").exists(), msg=name)

            # H/H2: -Force skips every cache restore and refreshes SDL2 from a verified archive
            # (here a local stand-in for the release zip); FreeType then has to be fetched.
            zsdl = b"zip-sdl2-bytes"
            zbytes = make_zip(zsdl)
            zpins = ["-Sdl2Sha256", _sha256(zsdl), "-Sdl2ZipSha256", _sha256(zbytes), "-FreetypeSha256", _sha256(ft)]
            for name, dest_entries in (("h", {"SDL2.dll": b"local-old-sdl2", "freetype.dll": ft}), ("h2", {})):
                cache_x = make_cache(tdp / f"cache_{name}", {"SDL2.dll": zsdl, "freetype.dll": ft})
                dest_x = make_dest(f"dest_{name}", dest_entries)
                rc, outp = run(name, ["-DestDir", str(dest_x), "-CacheDir", str(cache_x), "-Force", *zpins], zip_bytes=zbytes)
                self.assertNotEqual(rc, 0, msg=f"{name}: {outp}")
                self.assertIn("Using verified SDL2 archive", outp, msg=name)
                self.assertNotIn("Restored", outp, msg=name)
                self.assertIn("Downloading FreeType", outp, msg=name)
                self._assert_file_bytes(dest_x / "SDL2.dll", zsdl)

            # I: SDL2 from a verified archive plus a cached FreeType; the fresh SDL2.dll is
            # cached once verification passes.
            cache_i = make_cache(tdp / "cache_i", {"freetype.dll": ft})
            dest_i = make_dest("dest_i")
            rc, outp = run("i", ["-DestDir", str(dest_i), "-CacheDir", str(cache_i), *zpins], zip_bytes=zbytes)
            self.assertEqual(rc, 0, msg=outp)
            self._assert_file_bytes(dest_i / "SDL2.dll", zsdl)
            self._assert_file_bytes(cache_i / tag / "SDL2.dll", zsdl)

            # J: an archive that fails its SHA-256 is not used; K: an archive whose SDL2.dll
            # fails its SHA-256 is rejected.
            dest_j = make_dest("dest_j")
            rc, outp = run("j", ["-DestDir", str(dest_j), "-NoCache", "-Sdl2Sha256", _sha256(zsdl),
                                 "-Sdl2ZipSha256", _sha256(b"another-zip")], zip_bytes=zbytes)
            self.assertNotEqual(rc, 0, msg=outp)
            self.assertIn("Downloading SDL2", outp)
            self.assertFalse((dest_j / "SDL2.dll").exists())
            dest_k = make_dest("dest_k")
            rc, outp = run("k", ["-DestDir", str(dest_k), "-NoCache", "-Sdl2Sha256", _sha256(b"another-dll"),
                                 "-Sdl2ZipSha256", _sha256(zbytes)], zip_bytes=zbytes)
            self.assertNotEqual(rc, 0, msg=outp)
            self.assertIn("SDL2.dll SHA-256 mismatch", outp)
            self.assertFalse((dest_k / "SDL2.dll").exists())


if __name__ == "__main__":
    unittest.main()
