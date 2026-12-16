import json
import os
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parent.parent
PREPUSH_JL = ROOT / "scripts" / "prepush_check.jl"
RUN_SH = ROOT / "run.sh"
PROPOSAL_DIR = ROOT / "docs" / "analysis" / "proposals" / "o8-dev-loop"


def _find_bash() -> str | None:
    if os.name == "nt":
        git_bin = shutil.which("git")
        if git_bin:
            git_dir = Path(git_bin).resolve().parent
            for rel in ("../bin/bash.exe", "bash.exe", "../usr/bin/bash.exe"):
                cand = (git_dir / rel).resolve()
                if cand.is_file():
                    return str(cand)
        found = shutil.which("bash")
        if found and "system32" not in {p.lower() for p in Path(found).resolve().parts}:
            return found
        return None
    return shutil.which("bash")


BASH_BIN = _find_bash()


def _write_lf(path: Path, text: str) -> None:
    path.write_bytes(text.replace("\r\n", "\n").encode("utf-8"))


def _git(cwd: Path, *args: str, env=None) -> subprocess.CompletedProcess:
    merged_env = os.environ.copy()
    if env:
        merged_env.update(env)
    return subprocess.run(
        ["git", "--no-optional-locks", "-C", str(cwd), *args],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        env=merged_env,
        timeout=30,
    )


def _init_mini_repo(td: Path, autocrlf: str = "false") -> Path:
    repo = td / "repo"
    (repo / "src").mkdir(parents=True)
    (repo / "test").mkdir(parents=True)
    _write_lf(
        repo / "Project.toml",
        'name = "Mini"\nauthors = ["Dustin Hess <strata.jl.dev@gmail.com>"]\nversion = "0.1.0"\n',
    )
    _write_lf(
        repo / "test" / "Project.toml",
        '[deps]\nTest = "8dfed614-e22c-5e08-85e1-65c5234f0b40"\n',
    )
    _write_lf(repo / "src" / "Mini.jl", "module Mini\nend\n")
    _write_lf(repo / "test" / "runtests.jl", "using Test\nusing Mini\n@test true\n")
    _write_lf(
        repo / "CHANGELOG.md",
        "# Changelog\n\n## [Unreleased]\n\n## [0.1.0] - 2026-12-01\n\n### Added\n- Init\n",
    )
    assert _git(repo, "init").returncode == 0
    assert _git(repo, "config", "core.autocrlf", autocrlf).returncode == 0
    id_env = {
        "GIT_AUTHOR_NAME": "Dustin Hess",
        "GIT_AUTHOR_EMAIL": "strata.jl.dev@gmail.com",
        "GIT_COMMITTER_NAME": "Dustin Hess",
        "GIT_COMMITTER_EMAIL": "strata.jl.dev@gmail.com",
    }
    assert _git(repo, "add", ".").returncode == 0
    res = _git(repo, "commit", "-m", "init", env=id_env)
    assert res.returncode == 0, res.stderr
    return repo


def _run_prepush(repo: Path, *extra_args: str, env=None) -> subprocess.CompletedProcess:
    merged_env = os.environ.copy()
    for k in ("GIT_AUTHOR_EMAIL", "GIT_COMMITTER_EMAIL", "STRATA_PREPUSH_EMAIL"):
        merged_env.pop(k, None)
    if env:
        merged_env.update(env)
    return subprocess.run(
        [
            "julia",
            "--startup-file=no",
            f"--project={ROOT}",
            str(PREPUSH_JL),
            f"--root={repo}",
            *extra_args,
        ],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        env=merged_env,
        timeout=30,
    )


class TestO8PrepushCheck(unittest.TestCase):
    def test_mini_repo_passes_prepush_all(self):
        # Isolated clean repo so test never depends on developer's live repo state
        with tempfile.TemporaryDirectory() as td:
            repo = _init_mini_repo(Path(td), autocrlf="false")
            res = _run_prepush(repo, "--all", "--check-project-author")
            self.assertEqual(res.returncode, 0, res.stdout + "\n" + res.stderr)
            self.assertIn("[PASS]", res.stdout)

    @unittest.skipUnless(BASH_BIN is not None, "bash not found on PATH; skipping run.sh shell check")
    def test_run_sh_syntax_and_prepush_help(self):
        # Pass a POSIX-style path: str(RUN_SH) has backslashes on Windows, which bash treats as escapes.
        run_sh_posix = RUN_SH.as_posix()
        syntax = subprocess.run([BASH_BIN, "-n", run_sh_posix], capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=10)
        self.assertEqual(syntax.returncode, 0, syntax.stderr)
        help_res = subprocess.run([BASH_BIN, run_sh_posix, "prepush", "--help"], cwd=ROOT, capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=30)
        self.assertEqual(help_res.returncode, 0, help_res.stderr)
        self.assertIn("Strictly additive pre-push sanity check", help_res.stdout)
        usage_res = subprocess.run([BASH_BIN, run_sh_posix, "help"], cwd=ROOT, capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=10)
        self.assertEqual(usage_res.returncode, 0, usage_res.stderr)
        self.assertIn("prepush [args]", usage_res.stdout)

    def test_catches_julia_syntax_error(self):
        with tempfile.TemporaryDirectory() as td:
            repo = _init_mini_repo(Path(td))
            _write_lf(repo / "src" / "Mini.jl", "module Mini\nf(x = \n")
            res = _run_prepush(repo, "--all")
            self.assertNotEqual(res.returncode, 0)
            self.assertIn("[julia-parse]", res.stdout)

    def test_catches_undeclared_test_and_src_stdlib_deps(self):
        with tempfile.TemporaryDirectory() as td:
            repo = _init_mini_repo(Path(td))
            _write_lf(
                repo / "test" / "runtests.jl",
                "using Test\nusing Mini\nusing LinearAlgebra\n@test true\n",
            )
            res = _run_prepush(repo, "--all")
            self.assertNotEqual(res.returncode, 0)
            self.assertIn("[project-deps]", res.stdout)
            self.assertIn("LinearAlgebra", res.stdout)

            # Once declared in test/Project.toml, it passes
            _write_lf(
                repo / "test" / "Project.toml",
                '[deps]\nLinearAlgebra = "37e2e46d-f89d-539d-b4ee-838fcccc9c8e"\nTest = "8dfed614-e22c-5e08-85e1-65c5234f0b40"\n',
            )
            res_ok = _run_prepush(repo, "--all")
            self.assertEqual(res_ok.returncode, 0, res_ok.stdout)

            # Undeclared dep in src/ is caught against Project.toml
            _write_lf(repo / "src" / "Mini.jl", "module Mini\nusing TOML\nend\n")
            res_src = _run_prepush(repo, "--all")
            self.assertNotEqual(res_src.returncode, 0)
            self.assertIn("Project.toml [deps]", res_src.stdout)

            # Multi-arg comma-separated using (`using Test, Random`) catches undeclared 2nd arg
            _write_lf(repo / "src" / "Mini.jl", "module Mini\nend\n")
            _write_lf(repo / "test" / "runtests.jl", "using Test, Random\nusing Mini\n@test true\n")
            res_multi = _run_prepush(repo, "--all")
            self.assertNotEqual(res_multi.returncode, 0)
            self.assertIn("[project-deps]", res_multi.stdout)
            self.assertIn("Random", res_multi.stdout)

    def test_catches_whitespace_crlf_eof_and_conflicts(self):
        with tempfile.TemporaryDirectory() as td:
            repo = _init_mini_repo(Path(td), autocrlf="false")
            (repo / "src" / "Mini.jl").write_bytes(b"module Mini  \r\nend")
            # Without --all, changed files check CRLF, trailing WS, and missing trailing newline
            res = _run_prepush(repo, "--base=HEAD")
            self.assertNotEqual(res.returncode, 0)
            self.assertIn("CRLF", res.stdout)
            self.assertIn("missing trailing newline", res.stdout)
            self.assertIn("trailing whitespace", res.stdout)

            marker = "<" * 7 + " HEAD"
            _write_lf(repo / "src" / "Mini.jl", f"module Mini\n# {marker}\n{marker}\nend\n")
            res_conf = _run_prepush(repo, "--all")
            self.assertNotEqual(res_conf.returncode, 0)
            self.assertIn("conflict marker", res_conf.stdout)

    def test_crlf_autocrlf_tolerance_and_real_bad_endings(self):
        # 1. core.autocrlf=true: LF blob in index + CRLF working tree -> PASS
        with tempfile.TemporaryDirectory() as td:
            repo = _init_mini_repo(Path(td), autocrlf="true")
            (repo / "src" / "Mini.jl").write_bytes(b"module Mini\r\nend\r\n")
            res_norm = _run_prepush(repo, "--all")
            self.assertEqual(res_norm.returncode, 0, res_norm.stdout + "\n" + res_norm.stderr)

            # 2. Mixed CRLF + LF in working tree even with autocrlf=true -> FAIL
            (repo / "src" / "Mini.jl").write_bytes(b"module Mini\r\nx = 1\nend\r\n")
            res_mixed = _run_prepush(repo, "--all")
            self.assertNotEqual(res_mixed.returncode, 0)
            self.assertIn("mixed", res_mixed.stdout)

            # 3. Lone CR -> FAIL
            (repo / "src" / "Mini.jl").write_bytes(b"module Mini\rend\n")
            res_cr = _run_prepush(repo, "--all")
            self.assertNotEqual(res_cr.returncode, 0)
            self.assertIn("lone CR", res_cr.stdout)

        # 4. core.autocrlf=false: CRLF committed/staged in blob -> FAIL
        id_env = {
            "GIT_AUTHOR_NAME": "Dustin Hess",
            "GIT_AUTHOR_EMAIL": "strata.jl.dev@gmail.com",
            "GIT_COMMITTER_NAME": "Dustin Hess",
            "GIT_COMMITTER_EMAIL": "strata.jl.dev@gmail.com",
        }
        with tempfile.TemporaryDirectory() as td:
            repo = _init_mini_repo(Path(td), autocrlf="false")
            (repo / "src" / "Mini.jl").write_bytes(b"module Mini\r\nend\r\n")
            self.assertEqual(_git(repo, "add", "src/Mini.jl").returncode, 0)
            self.assertEqual(_git(repo, "commit", "-m", "crlf blob", env=id_env).returncode, 0)
            res_blob = _run_prepush(repo, "--all")
            self.assertNotEqual(res_blob.returncode, 0)
            self.assertIn("contains CRLF", res_blob.stdout)

            # 5. .sh file with CRLF in blob -> FAIL
            (repo / "run.sh").write_bytes(b"#!/usr/bin/env bash\r\necho hi\r\n")
            self.assertEqual(_git(repo, "add", "run.sh").returncode, 0)
            self.assertEqual(_git(repo, "commit", "-m", "sh crlf", env=id_env).returncode, 0)
            res_sh = _run_prepush(repo, "--all")
            self.assertNotEqual(res_sh.returncode, 0)
            self.assertIn("run.sh", res_sh.stdout)
            self.assertIn("contains CRLF", res_sh.stdout)

            # 6. Staged/committed CRLF blob even when working tree was overwritten with LF -> FAIL
            (repo / "run.sh").write_bytes(b"#!/usr/bin/env bash\necho hi\n")
            res_blob_only = _run_prepush(repo, "--all")
            self.assertNotEqual(res_blob_only.returncode, 0)
            self.assertIn("staged/committed blob contains CRLF", res_blob_only.stdout)

    def test_catches_bad_changelog_format(self):
        with tempfile.TemporaryDirectory() as td:
            repo = _init_mini_repo(Path(td))
            _write_lf(
                repo / "CHANGELOG.md",
                "# Changelog\n\n## [0.1.0]\n\n### Stuff\n- bad\n",
            )
            res = _run_prepush(repo, "--all")
            self.assertNotEqual(res.returncode, 0)
            self.assertIn("[changelog]", res.stdout)
            self.assertIn("unknown Keep-a-Changelog category", res.stdout)
            self.assertIn("expected exactly 1 `## [Unreleased]`", res.stdout)

    def test_accepts_breaking_changelog_category(self):
        with tempfile.TemporaryDirectory() as td:
            repo = _init_mini_repo(Path(td))
            _write_lf(
                repo / "CHANGELOG.md",
                "# Changelog\n\n## [Unreleased]\n\n## [0.2.0] - 2026-12-01\n\n### Breaking\n- Renamed thing\n\n### Added\n- Init\n",
            )
            res = _run_prepush(repo, "--all")
            self.assertNotIn("unknown Keep-a-Changelog category", res.stdout)
            self.assertNotIn("[changelog]", res.stdout)

    def test_catches_identity_mismatch_and_placeholder_email(self):
        with tempfile.TemporaryDirectory() as td:
            repo = _init_mini_repo(Path(td))
            res_wrong = _run_prepush(repo, "--all", "--expected-email=other@strata.example")
            self.assertNotEqual(res_wrong.returncode, 0)
            self.assertIn("[identity]", res_wrong.stdout)
            self.assertNotIn("other@strata.example", res_wrong.stdout)
            self.assertNotIn("strata.jl.dev@gmail.com", res_wrong.stdout)
            self.assertNotIn(str(repo), res_wrong.stdout)
            self.assertIn("<email@", res_wrong.stdout)

            bad_env = {
                "GIT_AUTHOR_NAME": "Someone",
                "GIT_AUTHOR_EMAIL": "dev@example.com",
                "GIT_COMMITTER_NAME": "Other",
                "GIT_COMMITTER_EMAIL": "other@strata-dev.org",
            }
            _write_lf(repo / "src" / "Mini.jl", "module Mini\nx = 1\nend\n")
            _git(repo, "add", "src/Mini.jl")
            _git(repo, "commit", "-m", "bad id", env=bad_env)
            res_bad = _run_prepush(repo, "--all")
            self.assertNotEqual(res_bad.returncode, 0)
            self.assertIn("invalid author email", res_bad.stdout)
            self.assertIn("!= committer email", res_bad.stdout)
            self.assertNotIn("dev@example.com", res_bad.stdout)
            self.assertNotIn("other@strata-dev.org", res_bad.stdout)
            self.assertIn("<email@example.com>", res_bad.stdout)
            self.assertIn("<email@strata-dev.org>", res_bad.stdout)

    def test_catches_secrets_and_honors_allow_comment(self):
        with tempfile.TemporaryDirectory() as td:
            repo = _init_mini_repo(Path(td))
            fake_pat = "gh" + "p_" + "A" * 24
            _write_lf(repo / "src" / "Mini.jl", f'module Mini\nconst K = "{fake_pat}"\nend\n')
            res = _run_prepush(repo, "--all")
            self.assertNotEqual(res.returncode, 0)
            self.assertIn("[secrets]", res.stdout)

            _write_lf(
                repo / "src" / "Mini.jl",
                f'module Mini\nconst K = "{fake_pat}" # prepush:allow-secret\nend\n',
            )
            res_ok = _run_prepush(repo, "--all")
            self.assertEqual(res_ok.returncode, 0, res_ok.stdout)

    def test_catches_forbidden_rga_export_and_staged_artifacts(self):
        with tempfile.TemporaryDirectory() as td:
            repo = _init_mini_repo(Path(td))
            _write_lf(repo / "rga_export.csv", "a,b\n1,2\n")
            res = _run_prepush(repo, "--all")
            self.assertNotEqual(res.returncode, 0)
            self.assertIn("rga_export.csv", res.stdout)
            (repo / "rga_export.csv").unlink()

            _write_lf(repo / ".env", "SECRET=1\n")
            _git(repo, "add", "-f", ".env")
            res_env = _run_prepush(repo, "--all")
            self.assertNotEqual(res_env.returncode, 0)
            self.assertIn(".env", res_env.stdout)
            self.assertEqual(_git(repo, "reset", "--", ".env").returncode, 0)
            (repo / ".env").unlink()

            # Subdirectory forbidden artifacts (kills basename(rel) -> rel mutants)
            (repo / "sub").mkdir()
            _write_lf(repo / "sub" / "rga_export.csv", "a,b\n1,2\n")
            res_sub_rga = _run_prepush(repo, "--all")
            self.assertNotEqual(res_sub_rga.returncode, 0)
            self.assertIn("[artifacts]", res_sub_rga.stdout)
            self.assertIn("sub/rga_export.csv", res_sub_rga.stdout)
            (repo / "sub" / "rga_export.csv").unlink()

            _write_lf(repo / "sub" / ".env", "SECRET=1\n")
            self.assertEqual(_git(repo, "add", "-f", "sub/.env").returncode, 0)
            res_sub_env = _run_prepush(repo, "--all")
            self.assertNotEqual(res_sub_env.returncode, 0)
            self.assertIn("[artifacts]", res_sub_env.stdout)
            self.assertIn("sub/.env", res_sub_env.stdout)

    def test_proposal_mermaid_and_json_schema_valid(self):
        proposal = (PROPOSAL_DIR / "PROPOSAL.md").read_text(encoding="utf-8")
        blocks = re.findall(r"```mermaid\n(.*?)```", proposal, re.S)
        self.assertGreaterEqual(len(blocks), 1)
        for blk in blocks:
            first_line = blk.strip().splitlines()[0].strip()
            self.assertRegex(first_line, r"^(flowchart|graph) (TD|LR)$")

        schema = json.loads((PROPOSAL_DIR / "templates" / "verdict-event.schema.json").read_text(encoding="utf-8"))
        self.assertEqual(schema["title"], "Strata Gate Verdict Event")
        self.assertTrue((PROPOSAL_DIR / "templates" / "round-brief-template.md").is_file())

    def test_t1_conditional_imports_ignored_and_allow_dep_escape_hatch(self):
        with tempfile.TemporaryDirectory() as td:
            repo = _init_mini_repo(Path(td))
            live_test = repo / "test" / "test_live_edit.jl"

            # Conditional imports inside `if` and `try` (#24 shape) must pass
            _write_lf(
                live_test,
                "using Test\nusing Mini\n"
                "flag = false\n"
                "if flag\n    try\n        import Pkg\n    catch\n    end\nend\n"
                "if flag; import LinearAlgebra; end\n"
                "try; using TOML; catch; end\n",
            )
            self.assertEqual(_git(repo, "add", "test/test_live_edit.jl").returncode, 0)
            res_cond = _run_prepush(repo, "--all")
            self.assertEqual(res_cond.returncode, 0, res_cond.stdout + "\n" + res_cond.stderr)

            # Same import at top level must fail and name file + package
            _write_lf(live_test, "using Test\nusing Mini\nimport Pkg\n")
            res_top = _run_prepush(repo, "--all")
            self.assertNotEqual(res_top.returncode, 0)
            self.assertIn("test/test_live_edit.jl", res_top.stdout)
            self.assertIn("Pkg", res_top.stdout)

            # Escape hatch on same line passes
            _write_lf(live_test, "using Test\nusing Mini\nimport Pkg # prepush:allow-dep\n")
            res_inline = _run_prepush(repo, "--all")
            self.assertEqual(res_inline.returncode, 0, res_inline.stdout + "\n" + res_inline.stderr)

            # Escape hatch on line above passes
            _write_lf(live_test, "using Test\nusing Mini\n# prepush:allow-dep\nimport Pkg\n")
            res_above = _run_prepush(repo, "--all")
            self.assertEqual(res_above.returncode, 0, res_above.stdout + "\n" + res_above.stderr)

    def test_t2_branch_behind_base_uses_merge_base(self):
        id_env = {
            "GIT_AUTHOR_NAME": "Dustin Hess",
            "GIT_AUTHOR_EMAIL": "strata.jl.dev@gmail.com",
            "GIT_COMMITTER_NAME": "Dustin Hess",
            "GIT_COMMITTER_EMAIL": "strata.jl.dev@gmail.com",
        }
        with tempfile.TemporaryDirectory() as td:
            repo = _init_mini_repo(Path(td))
            base_branch = _git(repo, "rev-parse", "--abbrev-ref", "HEAD").stdout.strip()

            # Create feature branch from B1 and commit a clean change
            self.assertEqual(_git(repo, "checkout", "-b", "feature").returncode, 0)
            _write_lf(repo / "src" / "Feature.jl", "module Feature\nx = 1\nend\n")
            self.assertEqual(_git(repo, "add", "src/Feature.jl").returncode, 0)
            self.assertEqual(_git(repo, "commit", "-m", "feat: add Feature.jl", env=id_env).returncode, 0)

            # Advance base_branch by MODIFYING an existing file (src/Mini.jl) that feature also has,
            # so a tip-to-tip diff would include src/Mini.jl (files=2) while merge-base diff reports files=1.
            self.assertEqual(_git(repo, "checkout", base_branch).returncode, 0)
            marker = "<" * 7 + " HEAD"
            _write_lf(repo / "src" / "Mini.jl", "module Mini\n# base-only edit\nend\n")
            self.assertEqual(_git(repo, "add", "src/Mini.jl").returncode, 0)
            self.assertEqual(_git(repo, "commit", "-m", "base: advance with Mini.jl edit", env=id_env).returncode, 0)

            # Switch back to feature (now behind base_branch); prepush must inspect ONLY Feature.jl
            self.assertEqual(_git(repo, "checkout", "feature").returncode, 0)
            res_ok = _run_prepush(repo, f"--base={base_branch}")
            self.assertEqual(res_ok.returncode, 0, res_ok.stdout + "\n" + res_ok.stderr)
            self.assertIn("files=1", res_ok.stdout)

            # Negative control: real conflict marker in branch's own file is still caught
            _write_lf(repo / "src" / "Feature.jl", f"module Feature\n{marker}\nend\n")
            res_bad = _run_prepush(repo, f"--base={base_branch}")
            self.assertNotEqual(res_bad.returncode, 0)
            self.assertIn("src/Feature.jl", res_bad.stdout)
            self.assertIn("conflict marker", res_bad.stdout)

            # Missing base ref fails cleanly with [git-base] and no LoadError stacktrace
            res_missing = _run_prepush(repo, "--base=does-not-exist")
            self.assertNotEqual(res_missing.returncode, 0)
            self.assertIn("[git-base]", res_missing.stdout)
            self.assertNotIn("LoadError", res_missing.stderr)

    def test_n1_empty_base_fails_loudly(self):
        with tempfile.TemporaryDirectory() as td:
            repo = _init_mini_repo(Path(td))
            res = _run_prepush(repo)
            self.assertNotEqual(res.returncode, 0)
            self.assertIn("[git-base]", res.stdout)
            self.assertIn("could not determine base ref", res.stdout)
            self.assertNotIn("LoadError", res.stderr)

    def test_blob_lone_cr_and_mixed_endings_with_clean_lf_worktree(self):
        id_env = {
            "GIT_AUTHOR_NAME": "Dustin Hess",
            "GIT_AUTHOR_EMAIL": "strata.jl.dev@gmail.com",
            "GIT_COMMITTER_NAME": "Dustin Hess",
            "GIT_COMMITTER_EMAIL": "strata.jl.dev@gmail.com",
        }

        # 1. Committed blob has lone CR (`ieol == "-text"`, hits `bk === :lone_cr`), working tree restored to LF -> FAIL
        with tempfile.TemporaryDirectory() as td:
            repo = _init_mini_repo(Path(td), autocrlf="false")
            (repo / "src" / "Mini.jl").write_bytes(b"module Mini\nx = 1\ry = 2\nend\n")
            self.assertEqual(_git(repo, "add", "src/Mini.jl").returncode, 0)
            self.assertEqual(_git(repo, "commit", "-m", "blob lone cr", env=id_env).returncode, 0)
            (repo / "src" / "Mini.jl").write_bytes(b"module Mini\nx = 1\ny = 2\nend\n")
            res_lone = _run_prepush(repo, "--all")
            self.assertNotEqual(res_lone.returncode, 0)
            self.assertIn("lone CR", res_lone.stdout)
            self.assertIn("staged/committed blob", res_lone.stdout)

        # 2. Committed blob has mixed CRLF+LF (`ieol == "mixed"`), working tree restored to LF -> FAIL
        with tempfile.TemporaryDirectory() as td:
            repo = _init_mini_repo(Path(td), autocrlf="false")
            (repo / "src" / "Mini.jl").write_bytes(b"module Mini\r\nx = 1\nend\n")
            self.assertEqual(_git(repo, "add", "src/Mini.jl").returncode, 0)
            self.assertEqual(_git(repo, "commit", "-m", "blob mixed", env=id_env).returncode, 0)
            (repo / "src" / "Mini.jl").write_bytes(b"module Mini\nx = 1\nend\n")
            res_mixed = _run_prepush(repo, "--all")
            self.assertNotEqual(res_mixed.returncode, 0)
            self.assertIn("staged/committed blob contains mixed", res_mixed.stdout)

        # 3. Committed blob has NUL + mixed CRLF+LF (`ieol == "-text"`, hits `bk === :mixed`), working tree restored to LF -> FAIL
        with tempfile.TemporaryDirectory() as td:
            repo = _init_mini_repo(Path(td), autocrlf="false")
            (repo / "run.sh").write_bytes(b"#!/usr/bin/env bash\r\n# \x00\necho hi\n")
            self.assertEqual(_git(repo, "add", "run.sh").returncode, 0)
            self.assertEqual(_git(repo, "commit", "-m", "blob nul mixed", env=id_env).returncode, 0)
            (repo / "run.sh").write_bytes(b"#!/usr/bin/env bash\necho hi\n")
            res_nul_mixed = _run_prepush(repo, "--all")
            self.assertNotEqual(res_nul_mixed.returncode, 0)
            self.assertIn("run.sh", res_nul_mixed.stdout)
            self.assertIn("staged/committed blob contains mixed", res_nul_mixed.stdout)

        # 4. Committed blob has NUL + all-CRLF (`ieol == "-text"`, hits `bk === :crlf`), working tree restored to LF -> FAIL
        with tempfile.TemporaryDirectory() as td:
            repo = _init_mini_repo(Path(td), autocrlf="false")
            (repo / "run.sh").write_bytes(b"#!/usr/bin/env bash\r\n# \x00\r\necho hi\r\n")
            self.assertEqual(_git(repo, "add", "run.sh").returncode, 0)
            self.assertEqual(_git(repo, "commit", "-m", "blob nul crlf", env=id_env).returncode, 0)
            (repo / "run.sh").write_bytes(b"#!/usr/bin/env bash\necho hi\n")
            res_nul_crlf = _run_prepush(repo, "--all")
            self.assertNotEqual(res_nul_crlf.returncode, 0)
            self.assertIn("run.sh", res_nul_crlf.stdout)
            self.assertIn("staged/committed blob contains CRLF", res_nul_crlf.stdout)

    # Note: the unmerged-index tests below depend on git ls-files --eol reporting
    # i/mixed or i/crlf for unmerged paths (verified with the local git version).
    def _assert_unmerged_ours_blob_detected(self, ours_bytes: bytes, expected_msg: str):
        with tempfile.TemporaryDirectory() as td:
            repo = _init_mini_repo(Path(td), autocrlf="false")
            id_env = {
                "GIT_AUTHOR_NAME": "Dustin Hess",
                "GIT_AUTHOR_EMAIL": "strata.jl.dev@gmail.com",
                "GIT_COMMITTER_NAME": "Dustin Hess",
                "GIT_COMMITTER_EMAIL": "strata.jl.dev@gmail.com",
            }
            self.assertEqual(_git(repo, "checkout", "-b", "incoming").returncode, 0)
            (repo / "src" / "Mini.jl").write_bytes(b"module Mini\nx = 1\nend\n")
            self.assertEqual(_git(repo, "add", "src/Mini.jl").returncode, 0)
            self.assertEqual(_git(repo, "commit", "-m", "incoming", env=id_env).returncode, 0)

            self.assertEqual(_git(repo, "checkout", "-").returncode, 0)
            (repo / "src" / "Mini.jl").write_bytes(ours_bytes)
            self.assertEqual(_git(repo, "add", "src/Mini.jl").returncode, 0)
            self.assertEqual(_git(repo, "commit", "-m", "main-change", env=id_env).returncode, 0)

            mres = _git(repo, "merge", "incoming", env=id_env)
            self.assertNotEqual(mres.returncode, 0)

            unmerged = _git(repo, "ls-files", "-u", "--", "src/Mini.jl")
            self.assertEqual(unmerged.returncode, 0)
            self.assertEqual(len(unmerged.stdout.strip().splitlines()), 3)
            self.assertIn("src/Mini.jl", unmerged.stdout)

            # Resolve worktree to clean LF WITHOUT git add; unmerged index still reports i/mixed or i/crlf.
            (repo / "src" / "Mini.jl").write_bytes(b"module Mini\nx = 3\nend\n")

            res_all = _run_prepush(repo, "--all")
            self.assertNotEqual(res_all.returncode, 0)
            self.assertIn("src/Mini.jl", res_all.stdout)
            self.assertIn(expected_msg, res_all.stdout)

            res_def = _run_prepush(repo, "--base=HEAD")
            self.assertNotEqual(res_def.returncode, 0)
            self.assertIn("src/Mini.jl", res_def.stdout)
            self.assertIn(expected_msg, res_def.stdout)

    def test_unmerged_mixed_blob_detected_even_when_worktree_lf(self):
        self._assert_unmerged_ours_blob_detected(
            b"module Mini\r\nx = 2\nend\n",
            "staged/committed blob contains mixed",
        )

    def test_unmerged_crlf_blob_detected_even_when_worktree_lf(self):
        self._assert_unmerged_ours_blob_detected(
            b"module Mini\r\nx = 2\r\nend\r\n",
            "staged/committed blob contains CRLF",
        )

    def test_sweep_parse_root_and_whitespace_edge_cases(self):
        id_env = {
            "GIT_AUTHOR_NAME": "Dustin Hess",
            "GIT_AUTHOR_EMAIL": "strata.jl.dev@gmail.com",
            "GIT_COMMITTER_NAME": "Dustin Hess",
            "GIT_COMMITTER_EMAIL": "strata.jl.dev@gmail.com",
        }
        with tempfile.TemporaryDirectory() as td:
            repo = _init_mini_repo(Path(td), autocrlf="false")

            # S-ROOT-1: --root=<cwd> (no trailing slash) prints root=.
            r_dot = subprocess.run(
                ["julia", "--startup-file=no", f"--project={ROOT}", str(PREPUSH_JL), f"--root={repo}", "--all"],
                cwd=repo, capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=30,
            )
            self.assertEqual(r_dot.returncode, 0, r_dot.stdout + r_dot.stderr)
            self.assertIn("root=.", r_dot.stdout)

            # W-EOF-EMPTY & W-TWS-EXT: 0-byte .jl file and trailing space in .md pass
            (repo / "src" / "Empty.jl").write_bytes(b"")
            _write_lf(repo / "NOTES.md", "# Notes  \nBody\n")
            self.assertEqual(_git(repo, "add", "src/Empty.jl", "NOTES.md").returncode, 0)
            self.assertEqual(_git(repo, "commit", "-m", "empty and md", env=id_env).returncode, 0)
            r_empty_md = _run_prepush(repo, "--base=HEAD~1")
            self.assertEqual(r_empty_md.returncode, 0, r_empty_md.stdout + r_empty_md.stderr)

            # W-EOF-FLAG: missing EOF newline passes under --all, fails in default mode
            (repo / "src" / "Empty.jl").write_bytes(b"x = 1")
            self.assertEqual(_git(repo, "add", "src/Empty.jl").returncode, 0)
            self.assertEqual(_git(repo, "commit", "-m", "no eof", env=id_env).returncode, 0)
            self.assertEqual(_run_prepush(repo, "--all").returncode, 0)
            r_no_eof_def = _run_prepush(repo, "--base=HEAD~1")
            self.assertNotEqual(r_no_eof_def.returncode, 0)
            self.assertIn("missing trailing newline at EOF", r_no_eof_def.stdout)
            _write_lf(repo / "src" / "Empty.jl", "")
            self.assertEqual(_git(repo, "add", "src/Empty.jl").returncode, 0)
            self.assertEqual(_git(repo, "commit", "-m", "restore empty", env=id_env).returncode, 0)

            # P-ERR: complete expression with Expr(:error)
            _write_lf(repo / "src" / "Mini.jl", "module Mini\n1 + * 2\nend\n")
            r_perr = _run_prepush(repo, "--all")
            self.assertNotEqual(r_perr.returncode, 0)
            self.assertIn("[julia-parse]", r_perr.stdout)

            # W-TWS-TAB, W-CONFLICT-EQ, W-CONFLICT-GT
            _write_lf(repo / "src" / "Mini.jl", "module Mini\nx = 1\t\nend\n")
            r_tab = _run_prepush(repo, "--all")
            self.assertNotEqual(r_tab.returncode, 0)
            self.assertIn("trailing whitespace", r_tab.stdout)

            for marker in ("=======\n", ">>>>>>> branch\n"):
                _write_lf(repo / "src" / "Mini.jl", f"module Mini\n{marker}end\n")
                r_m = _run_prepush(repo, "--all")
                self.assertNotEqual(r_m.returncode, 0)
                self.assertIn("unresolved git conflict marker", r_m.stdout)
            _write_lf(repo / "src" / "Mini.jl", "module Mini\nend\n")

            # W-CATFILE-COND-EOF: ieol=="-text" blob with lone CR, LF worktree, default mode
            (repo / "src" / "Mini.jl").write_bytes(b"module Mini\nx = 1\ry = 2\nend\n")
            self.assertEqual(_git(repo, "add", "src/Mini.jl").returncode, 0)
            self.assertEqual(_git(repo, "commit", "-m", "lf+cr blob", env=id_env).returncode, 0)
            (repo / "src" / "Mini.jl").write_bytes(b"module Mini\nx = 1\ny = 2\nend\n")
            r_cf_eof = _run_prepush(repo, "--base=HEAD~1")
            self.assertNotEqual(r_cf_eof.returncode, 0)
            self.assertIn("staged/committed blob contains lone CR", r_cf_eof.stdout)

            # W-CATFILE-COND-WT: ieol=="-text" blob with lone CR, autocrlf=true + CRLF worktree, --all
            self.assertEqual(_git(repo, "config", "core.autocrlf", "true").returncode, 0)
            (repo / "src" / "Mini.jl").write_bytes(b"module Mini\r\nx = 1\r\ny = 2\r\nend\r\n")
            r_cf_wt = _run_prepush(repo, "--all")
            self.assertNotEqual(r_cf_wt.returncode, 0)
            self.assertIn("staged/committed blob contains lone CR", r_cf_wt.stdout)

            # Restore clean LF blob
            _write_lf(repo / "src" / "Mini.jl", "module Mini\nend\n")
            self.assertEqual(_git(repo, "add", "src/Mini.jl").returncode, 0)
            self.assertEqual(_git(repo, "commit", "-m", "clean mini", env=id_env).returncode, 0)

            # E14 & W2 (non-vacuous .ps1 CRLF exemption + lone-CR strip before trailing-WS check)
            self.assertEqual(_git(repo, "config", "core.autocrlf", "false").returncode, 0)
            (repo / "a.ps1").write_bytes(b"Write-Host ok\r\n")
            self.assertEqual(_git(repo, "add", "a.ps1").returncode, 0)
            self.assertEqual(_git(repo, "commit", "-m", "ps1 crlf", env=id_env).returncode, 0)
            r_ps1_ok = _run_prepush(repo, "--all")
            self.assertEqual(r_ps1_ok.returncode, 0, r_ps1_ok.stdout + r_ps1_ok.stderr)

            # Lone CR before CRLF: Julia eachline strips final \r\n leaving trailing \r;
            # rstrip(raw_line, '\r') exposes the trailing space only on this path.
            (repo / "a.ps1").write_bytes(b"Write-Host ok \r\r\n")
            r_ps1_ws = _run_prepush(repo, "--all")
            self.assertNotEqual(r_ps1_ws.returncode, 0, r_ps1_ws.stdout + r_ps1_ws.stderr)
            self.assertIn("a.ps1:1: trailing whitespace", r_ps1_ws.stdout)
            self.assertEqual(_git(repo, "rm", "-f", "a.ps1").returncode, 0)
            self.assertEqual(_git(repo, "commit", "-m", "remove ps1", env=id_env).returncode, 0)
            self.assertEqual(_git(repo, "config", "core.autocrlf", "true").returncode, 0)
            (repo / "src" / "Mini.jl").write_bytes(b"module Mini\r\nend\r\n")

            # W-WT-CRLF-TRACKED: untracked CRLF file under autocrlf=true fails (default mode scans untracked)
            (repo / "src" / "Untracked.jl").write_bytes(b"x = 1\r\n")
            r_unt = _run_prepush(repo, "--base=HEAD~1")
            self.assertNotEqual(r_unt.returncode, 0)
            self.assertIn("contains CRLF", r_unt.stdout)
            (repo / "src" / "Untracked.jl").unlink()

            # E-NORM-NOTEXT, E-NORM-BIN under autocrlf=true
            for attr in ("*.jl -text\n", "*.jl binary\n"):
                _write_lf(repo / ".gitattributes", attr)
                r_attr = _run_prepush(repo, "--all")
                self.assertNotEqual(r_attr.returncode, 0, f"Expected fail for {attr!r}: {r_attr.stdout}")
                self.assertIn("contains CRLF", r_attr.stdout)

            # E-NORM-TEXT under autocrlf=false
            self.assertEqual(_git(repo, "config", "core.autocrlf", "false").returncode, 0)
            _write_lf(repo / ".gitattributes", "*.jl text\n")
            r_norm = _run_prepush(repo, "--all")
            self.assertEqual(r_norm.returncode, 0, f"Expected pass for '*.jl text': {r_norm.stdout}")
            (repo / ".gitattributes").unlink()

            # E-NORM-AC-INPUT: autocrlf=input tolerates tracked CRLF worktree (LF blob)
            self.assertEqual(_git(repo, "config", "core.autocrlf", "input").returncode, 0)
            self.assertEqual(_run_prepush(repo, "--all").returncode, 0)

            # E-AUTOCRLF-DEF: unset core.autocrlf defaults to false -> fails CRLF worktree
            self.assertEqual(_git(repo, "config", "--unset", "core.autocrlf").returncode, 0)
            r_def = _run_prepush(repo, "--all")
            self.assertNotEqual(r_def.returncode, 0)
            self.assertIn("contains CRLF", r_def.stdout)

    def test_sweep_identity_and_redaction_edge_cases(self):
        with tempfile.TemporaryDirectory() as td:
            repo = _init_mini_repo(Path(td), autocrlf="false")
            id_env = {
                "GIT_AUTHOR_NAME": "Dustin Hess",
                "GIT_AUTHOR_EMAIL": "strata.jl.dev@gmail.com",
                "GIT_COMMITTER_NAME": "Dustin Hess",
                "GIT_COMMITTER_EMAIL": "strata.jl.dev@gmail.com",
            }

            # A-ENV-INVALID & A-ENV-MISMATCH (author, committer, and STRATA_PREPUSH_EMAIL)
            r_einv = _run_prepush(repo, "--all", env={"GIT_AUTHOR_EMAIL": "bad@example.com"})
            self.assertNotEqual(r_einv.returncode, 0)
            self.assertIn("GIT_AUTHOR_EMAIL", r_einv.stdout)
            r_emis = _run_prepush(repo, "--all", "--check-project-author", env={"GIT_AUTHOR_EMAIL": "other@valid.org"})
            self.assertNotEqual(r_emis.returncode, 0)
            self.assertIn("GIT_AUTHOR_EMAIL", r_emis.stdout)

            r_cinv = _run_prepush(repo, "--all", env={"GIT_COMMITTER_EMAIL": "bad@example.com"})
            self.assertNotEqual(r_cinv.returncode, 0)
            self.assertIn("GIT_COMMITTER_EMAIL", r_cinv.stdout)
            r_cmis = _run_prepush(repo, "--all", "--check-project-author", env={"GIT_COMMITTER_EMAIL": "other@valid.org"})
            self.assertNotEqual(r_cmis.returncode, 0)
            self.assertIn("GIT_COMMITTER_EMAIL", r_cmis.stdout)

            r_strata_env = _run_prepush(repo, "--all", env={"STRATA_PREPUSH_EMAIL": "other@valid.org"})
            self.assertNotEqual(r_strata_env.returncode, 0)
            self.assertIn("[identity]", r_strata_env.stdout)

            # A-PROJ-AUTHOR: --check-project-author catches commit mismatch without --expected-email
            (repo / "src" / "Mini.jl").write_bytes(b"module Mini\nx = 1\nend\n")
            self.assertEqual(_git(repo, "add", "src/Mini.jl").returncode, 0)
            self.assertEqual(_git(repo, "commit", "-m", "other author", env={
                "GIT_AUTHOR_NAME": "Other",
                "GIT_AUTHOR_EMAIL": "other@valid.org",
                "GIT_COMMITTER_NAME": "Other",
                "GIT_COMMITTER_EMAIL": "other@valid.org",
            }).returncode, 0)
            r_proj = _run_prepush(repo, "--all", "--check-project-author")
            self.assertNotEqual(r_proj.returncode, 0)
            self.assertIn("[identity]", r_proj.stdout)

            # A-MIXED-ALLOW & A-EXP-AE / A-EXP-CE
            (repo / "src" / "Mini.jl").write_bytes(b"module Mini\nx = 2\nend\n")
            self.assertEqual(_git(repo, "add", "src/Mini.jl").returncode, 0)
            self.assertEqual(_git(repo, "commit", "-m", "ae mismatch", env={
                "GIT_AUTHOR_NAME": "Other",
                "GIT_AUTHOR_EMAIL": "other@valid.org",
                "GIT_COMMITTER_NAME": "Dustin Hess",
                "GIT_COMMITTER_EMAIL": "strata.jl.dev@gmail.com",
            }).returncode, 0)
            r_allow = _run_prepush(repo, "--all", "--allow-mixed-committer")
            self.assertEqual(r_allow.returncode, 0, r_allow.stdout + r_allow.stderr)
            r_exp_ae = _run_prepush(repo, "--base=HEAD~1", "--allow-mixed-committer", "--check-project-author")
            self.assertNotEqual(r_exp_ae.returncode, 0)
            self.assertIn("[identity]", r_exp_ae.stdout)

            (repo / "src" / "Mini.jl").write_bytes(b"module Mini\nx = 3\nend\n")
            self.assertEqual(_git(repo, "add", "src/Mini.jl").returncode, 0)
            self.assertEqual(_git(repo, "commit", "-m", "ce mismatch", env={
                "GIT_AUTHOR_NAME": "Dustin Hess",
                "GIT_AUTHOR_EMAIL": "strata.jl.dev@gmail.com",
                "GIT_COMMITTER_NAME": "Other",
                "GIT_COMMITTER_EMAIL": "other@valid.org",
            }).returncode, 0)
            r_exp_ce = _run_prepush(repo, "--base=HEAD~1", "--allow-mixed-committer", "--check-project-author")
            self.assertNotEqual(r_exp_ce.returncode, 0)
            self.assertIn("[identity]", r_exp_ce.stdout)

            # A-BAD-CE
            (repo / "src" / "Mini.jl").write_bytes(b"module Mini\nx = 4\nend\n")
            self.assertEqual(_git(repo, "add", "src/Mini.jl").returncode, 0)
            self.assertEqual(_git(repo, "commit", "-m", "bad ce", env={
                "GIT_AUTHOR_NAME": "Dustin Hess",
                "GIT_AUTHOR_EMAIL": "strata.jl.dev@gmail.com",
                "GIT_COMMITTER_NAME": "Other",
                "GIT_COMMITTER_EMAIL": "bad@example.com",
            }).returncode, 0)
            r_bad_ce = _run_prepush(repo, "--base=HEAD~1", "--allow-mixed-committer")
            self.assertNotEqual(r_bad_ce.returncode, 0)
            self.assertIn("invalid committer email", r_bad_ce.stdout)

            # S-REDACT-1 & A-EMAIL-RE: email without '@'
            (repo / "src" / "Mini.jl").write_bytes(b"module Mini\nx = 5\nend\n")
            self.assertEqual(_git(repo, "add", "src/Mini.jl").returncode, 0)
            self.assertEqual(_git(repo, "commit", "-m", "no at", env={
                "GIT_AUTHOR_NAME": "Dustin Hess",
                "GIT_AUTHOR_EMAIL": "notanemail",
                "GIT_COMMITTER_NAME": "Dustin Hess",
                "GIT_COMMITTER_EMAIL": "notanemail",
            }).returncode, 0)
            r_noat = _run_prepush(repo, "--base=HEAD~1")
            self.assertNotEqual(r_noat.returncode, 0)
            self.assertIn("invalid author email (<email>)", r_noat.stdout)
            self.assertNotIn("notanemail", r_noat.stdout)

    def test_default_base_resolution_origin_master_and_head_fallback(self):
        with tempfile.TemporaryDirectory() as td:
            repo = _init_mini_repo(Path(td), autocrlf="false")
            id_env = {
                "GIT_AUTHOR_NAME": "Dustin Hess",
                "GIT_AUTHOR_EMAIL": "strata.jl.dev@gmail.com",
                "GIT_COMMITTER_NAME": "Dustin Hess",
                "GIT_COMMITTER_EMAIL": "strata.jl.dev@gmail.com",
            }
            c1_sha = _git(repo, "rev-parse", "HEAD").stdout.strip()

            _write_lf(repo / "src" / "Clean.jl", "x = 1\n")
            self.assertEqual(_git(repo, "add", "src/Clean.jl").returncode, 0)
            self.assertEqual(_git(repo, "commit", "-m", "clean", env=id_env).returncode, 0)
            r_head1 = _run_prepush(repo)
            self.assertEqual(r_head1.returncode, 0, r_head1.stdout + "\n" + r_head1.stderr)
            self.assertIn("base=HEAD~1", r_head1.stdout)

            self.assertEqual(_git(repo, "update-ref", "refs/remotes/origin/master", c1_sha).returncode, 0)
            _write_lf(repo / "src" / "Dirty.jl", "y = 2 \n")
            self.assertEqual(_git(repo, "add", "src/Dirty.jl").returncode, 0)
            self.assertEqual(_git(repo, "commit", "-m", "dirty", env=id_env).returncode, 0)
            _write_lf(repo / "src" / "Clean2.jl", "z = 3\n")
            self.assertEqual(_git(repo, "add", "src/Clean2.jl").returncode, 0)
            self.assertEqual(_git(repo, "commit", "-m", "clean2", env=id_env).returncode, 0)

            r_om = _run_prepush(repo)
            self.assertNotEqual(r_om.returncode, 0, r_om.stdout + "\n" + r_om.stderr)
            self.assertIn("base=origin/master", r_om.stdout)
            self.assertIn("src/Dirty.jl", r_om.stdout)
            self.assertIn("trailing whitespace", r_om.stdout)

    def test_staged_only_file_checked_via_diff_cached(self):
        with tempfile.TemporaryDirectory() as td:
            repo = _init_mini_repo(Path(td), autocrlf="false")
            _write_lf(repo / "src" / "StagedBad.jl", "x = 1 \n")
            self.assertEqual(_git(repo, "add", "src/StagedBad.jl").returncode, 0)
            res = _run_prepush(repo, "--base=HEAD")
            self.assertNotEqual(res.returncode, 0, res.stdout + "\n" + res.stderr)
            self.assertIn("src/StagedBad.jl", res.stdout)
            self.assertIn("trailing whitespace", res.stdout)

    def test_project_deps_src_isolation_and_import_syntax_forms(self):
        with tempfile.TemporaryDirectory() as td:
            repo = _init_mini_repo(Path(td), autocrlf="false")

            # D4: src/ must not use test-only deps from test/Project.toml
            _write_lf(repo / "src" / "Mini.jl", "module Mini\nusing Test\nend\n")
            r_src_test = _run_prepush(repo, "--all")
            self.assertNotEqual(r_src_test.returncode, 0, r_src_test.stdout + "\n" + r_src_test.stderr)
            self.assertIn("[project-deps]", r_src_test.stdout)
            self.assertIn("Test", r_src_test.stdout)
            self.assertIn("Project.toml", r_src_test.stdout)

            # D5: relative import `using .Sub` is skipped cleanly
            _write_lf(repo / "src" / "Mini.jl", "module Mini\nmodule Sub\nend\nusing .Sub\nend\n")
            r_rel = _run_prepush(repo, "--all")
            self.assertEqual(r_rel.returncode, 0, r_rel.stdout + "\n" + r_rel.stderr)

            # D6: `import Foo as F`
            _write_lf(repo / "src" / "Mini.jl", "module Mini\nimport Random as R\nend\n")
            r_as = _run_prepush(repo, "--all")
            self.assertNotEqual(r_as.returncode, 0, r_as.stdout + "\n" + r_as.stderr)
            self.assertIn("[project-deps]", r_as.stdout)
            self.assertIn("Random", r_as.stdout)

            # D7: `using Foo: bar`
            _write_lf(repo / "src" / "Mini.jl", "module Mini\nusing Random: rand\nend\n")
            r_colon = _run_prepush(repo, "--all")
            self.assertNotEqual(r_colon.returncode, 0, r_colon.stdout + "\n" + r_colon.stderr)
            self.assertIn("[project-deps]", r_colon.stdout)
            self.assertIn("Random", r_colon.stdout)

    def test_catches_all_secret_patterns_without_printing_values(self):
        with tempfile.TemporaryDirectory() as td:
            repo = _init_mini_repo(Path(td), autocrlf="false")
            patterns = [
                ("Private key header", "-----BEGIN RSA " + "PRIVATE KEY-----"),
                ("AWS access key", "AK" + "IA" + "0123456789ABCDEF"),
                ("API sk- token", "sk" + "-proj-" + "a" * 24),
                ("Slack token", "xo" + "xb-" + "123456789012"),
                ("Google API key", "AI" + "za" + "A" * 35),
            ]
            for label, secret in patterns:
                with self.subTest(label=label):
                    _write_lf(repo / "src" / "Mini.jl", f'module Mini\nconst K = "{secret}"\nend\n')
                    res = _run_prepush(repo, "--all")
                    self.assertNotEqual(res.returncode, 0, res.stdout + "\n" + res.stderr)
                    self.assertIn("[secrets]", res.stdout)
                    self.assertIn(label, res.stdout)
                    self.assertNotIn(secret, res.stdout)

    def test_catches_tracked_or_staged_coverage_and_ppm_artifacts(self):
        with tempfile.TemporaryDirectory() as td:
            repo = _init_mini_repo(Path(td), autocrlf="false")
            for fname in ("sample.cov", "trace.lcov", "frame.ppm"):
                with self.subTest(artifact=fname):
                    (repo / fname).write_bytes(b"dummy\n")
                    self.assertEqual(_git(repo, "add", fname).returncode, 0)
                    res = _run_prepush(repo, "--all")
                    self.assertNotEqual(res.returncode, 0, res.stdout + "\n" + res.stderr)
                    self.assertIn("[artifacts]", res.stdout)
                    self.assertIn(fname, res.stdout)
                    self.assertEqual(_git(repo, "reset", "--", fname).returncode, 0)
                    (repo / fname).unlink()

    def test_catches_changelog_title_and_version_date_rules(self):
        with tempfile.TemporaryDirectory() as td:
            repo = _init_mini_repo(Path(td), autocrlf="false")
            cases = [
                (
                    "missing_title",
                    "# History\n\n## [Unreleased]\n\n## [0.1.0] - 2026-12-01\n\n### Added\n- Init\n",
                    "missing `# Changelog`",
                ),
                (
                    "released_without_date",
                    "# Changelog\n\n## [Unreleased]\n\n## [0.2.0]\n\n### Added\n- Item\n",
                    "must include",
                ),
                (
                    "dated_unreleased",
                    "# Changelog\n\n## [Unreleased] - 2026-12-01\n\n## [0.1.0] - 2026-12-01\n\n### Added\n- Init\n",
                    "must not include a date",
                ),
            ]
            for name, body, expected_msg in cases:
                with self.subTest(case=name):
                    _write_lf(repo / "CHANGELOG.md", body)
                    res = _run_prepush(repo, "--all")
                    self.assertNotEqual(res.returncode, 0, res.stdout + "\n" + res.stderr)
                    self.assertIn("[changelog]", res.stdout)
                    self.assertIn(expected_msg, res.stdout)

    def test_catches_empty_author_name_via_git_plumbing(self):
        with tempfile.TemporaryDirectory() as td:
            repo = _init_mini_repo(Path(td), autocrlf="false")
            tree_sha = _git(repo, "rev-parse", "HEAD^{tree}").stdout.strip()
            parent_sha = _git(repo, "rev-parse", "HEAD").stdout.strip()
            commit_obj = (
                f"tree {tree_sha}\n"
                f"parent {parent_sha}\n"
                "author  <strata.jl.dev@gmail.com> 1700000000 +0000\n"
                "committer Dustin Hess <strata.jl.dev@gmail.com> 1700000000 +0000\n"
                "\n"
                "empty author name\n"
            )
            mk = subprocess.run(
                ["git", "--no-optional-locks", "-C", str(repo), "hash-object", "-t", "commit", "--literally", "-w", "--stdin"],
                input=commit_obj,
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
                timeout=30,
            )
            self.assertEqual(mk.returncode, 0, mk.stderr)
            new_sha = mk.stdout.strip()
            self.assertEqual(_git(repo, "update-ref", "HEAD", new_sha).returncode, 0)
            res = _run_prepush(repo, "--base=HEAD~1")
            self.assertNotEqual(res.returncode, 0, res.stdout + "\n" + res.stderr)
            self.assertIn("[identity]", res.stdout)
            self.assertIn("empty author name", res.stdout)

            # Empty committer name must also be caught
            commit_obj_c = (
                f"tree {tree_sha}\n"
                f"parent {parent_sha}\n"
                "author Dustin Hess <strata.jl.dev@gmail.com> 1700000000 +0000\n"
                "committer  <strata.jl.dev@gmail.com> 1700000000 +0000\n"
                "\n"
                "empty committer name\n"
            )
            mk_c = subprocess.run(
                ["git", "--no-optional-locks", "-C", str(repo), "hash-object", "-t", "commit", "--literally", "-w", "--stdin"],
                input=commit_obj_c,
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
                timeout=30,
            )
            self.assertEqual(mk_c.returncode, 0, mk_c.stderr)
            self.assertEqual(_git(repo, "update-ref", "HEAD", mk_c.stdout.strip()).returncode, 0)
            res_c = _run_prepush(repo, "--base=HEAD~1")
            self.assertNotEqual(res_c.returncode, 0, res_c.stdout + "\n" + res_c.stderr)
            self.assertIn("[identity]", res_c.stdout)
            self.assertIn("empty committer name", res_c.stdout)

    def test_docs_scrubbed_of_private_and_ci_refs(self):
        forbidden_re = re.compile(
            r"\.grok|\.gemini|herdr|/home/|sharded|GitHub CI|\bO(?:[234578]|10)\b",
            re.I,
        )
        targets = [
            PREPUSH_JL,
            PROPOSAL_DIR / "PROPOSAL.md",
            PROPOSAL_DIR / "templates" / "round-brief-template.md",
            PROPOSAL_DIR / "templates" / "verdict-event.schema.json",
        ]
        for p in targets:
            with self.subTest(file=p.name):
                txt = p.read_text(encoding="utf-8")
                self.assertIsNone(forbidden_re.search(txt), f"Forbidden reference in {p}")

    def test_orphan_branch_base_fails_with_git_base(self):
        id_env = {
            "GIT_AUTHOR_NAME": "Dustin Hess",
            "GIT_AUTHOR_EMAIL": "strata.jl.dev@gmail.com",
            "GIT_COMMITTER_NAME": "Dustin Hess",
            "GIT_COMMITTER_EMAIL": "strata.jl.dev@gmail.com",
        }
        with tempfile.TemporaryDirectory() as td:
            repo = _init_mini_repo(Path(td), autocrlf="false")
            orig_branch = _git(repo, "rev-parse", "--abbrev-ref", "HEAD").stdout.strip()
            self.assertEqual(_git(repo, "checkout", "--orphan", "orphan_branch").returncode, 0)
            _write_lf(repo / "src" / "Orphan.jl", "x = 1\n")
            self.assertEqual(_git(repo, "add", ".").returncode, 0)
            self.assertEqual(_git(repo, "commit", "-m", "orphan init", env=id_env).returncode, 0)

            res = _run_prepush(repo, f"--base={orig_branch}")
            self.assertNotEqual(res.returncode, 0, res.stdout + "\n" + res.stderr)
            self.assertIn("[git-base]", res.stdout)
            self.assertIn("no merge-base", res.stdout)

    def test_merge_commit_and_github_web_squash_committer(self):
        author_env = {
            "GIT_AUTHOR_NAME": "Dustin Hess",
            "GIT_AUTHOR_EMAIL": "strata.jl.dev@gmail.com",
            "GIT_COMMITTER_NAME": "Dustin Hess",
            "GIT_COMMITTER_EMAIL": "strata.jl.dev@gmail.com",
        }
        gh_squash_env = {
            "GIT_AUTHOR_NAME": "Dustin Hess",
            "GIT_AUTHOR_EMAIL": "strata.jl.dev@gmail.com",
            "GIT_COMMITTER_NAME": "GitHub",
            "GIT_COMMITTER_EMAIL": "noreply@github.com",
        }
        with tempfile.TemporaryDirectory() as td:
            repo = _init_mini_repo(Path(td), autocrlf="false")
            base_branch = _git(repo, "rev-parse", "--abbrev-ref", "HEAD").stdout.strip()

            # Feature branch from initial commit
            self.assertEqual(_git(repo, "checkout", "-b", "feature").returncode, 0)
            _write_lf(repo / "src" / "Feature.jl", "module Feature\nx = 1\nend\n")
            self.assertEqual(_git(repo, "add", "src/Feature.jl").returncode, 0)
            self.assertEqual(_git(repo, "commit", "-m", "feat: add Feature.jl", env=author_env).returncode, 0)

            # Advance base branch with a GitHub squash-merged commit (committer = GitHub <noreply@github.com>)
            self.assertEqual(_git(repo, "checkout", base_branch).returncode, 0)
            _write_lf(repo / "src" / "Mini.jl", "module Mini\ny = 2\nend\n")
            self.assertEqual(_git(repo, "add", "src/Mini.jl").returncode, 0)
            self.assertEqual(_git(repo, "commit", "-m", "upstream squash (#99)", env=gh_squash_env).returncode, 0)
            base_sha = _git(repo, "rev-parse", "HEAD").stdout.strip()

            # Catch-up merge into feature
            self.assertEqual(_git(repo, "checkout", "feature").returncode, 0)
            self.assertEqual(_git(repo, "merge", "--no-ff", base_branch, "-m", "Merge master into feature", env=author_env).returncode, 0)

            # 1. With origin/master pointing to base_sha, prepush passes and checks only Feature.jl
            self.assertEqual(_git(repo, "update-ref", "refs/remotes/origin/master", base_sha).returncode, 0)
            res_om = _run_prepush(repo, "--expected-email=strata.jl.dev@gmail.com")
            self.assertEqual(res_om.returncode, 0, res_om.stdout + "\n" + res_om.stderr)
            self.assertIn("files=1", res_om.stdout)

            # 2. Even with --base=HEAD~1 (traversing the merged GitHub squash commit), GitHub web committer is allowed
            res_h1 = _run_prepush(repo, "--base=HEAD~1", "--expected-email=strata.jl.dev@gmail.com")
            self.assertEqual(res_h1.returncode, 0, res_h1.stdout + "\n" + res_h1.stderr)

            # 3. Without origin/master, upstream/master, or local master, merge-commit HEAD does NOT fall back to HEAD~1
            self.assertEqual(_git(repo, "update-ref", "-d", "refs/remotes/origin/master").returncode, 0)
            self.assertEqual(_git(repo, "branch", "-D", base_branch).returncode, 0)
            res_no_base = _run_prepush(repo)
            self.assertNotEqual(res_no_base.returncode, 0, res_no_base.stdout + "\n" + res_no_base.stderr)
            self.assertIn("[git-base]", res_no_base.stdout)
            self.assertIn("--base=<ref>", res_no_base.stdout)

            # 4. upstream/master fallback resolves cleanly
            self.assertEqual(_git(repo, "update-ref", "refs/remotes/upstream/master", base_sha).returncode, 0)
            res_um = _run_prepush(repo)
            self.assertEqual(res_um.returncode, 0, res_um.stdout + "\n" + res_um.stderr)
            self.assertIn("base=upstream/master", res_um.stdout)
            self.assertIn("files=1", res_um.stdout)

            # 5. Non-GitHub mixed committer still fails
            _write_lf(repo / "src" / "Feature.jl", "module Feature\nx = 2\nend\n")
            self.assertEqual(_git(repo, "add", "src/Feature.jl").returncode, 0)
            self.assertEqual(
                _git(
                    repo,
                    "commit",
                    "-m",
                    "non-github mixed",
                    env={
                        "GIT_AUTHOR_NAME": "Dustin Hess",
                        "GIT_AUTHOR_EMAIL": "strata.jl.dev@gmail.com",
                        "GIT_COMMITTER_NAME": "Other",
                        "GIT_COMMITTER_EMAIL": "other@valid.org",
                    },
                ).returncode,
                0,
            )
            res_mixed = _run_prepush(repo)
            self.assertNotEqual(res_mixed.returncode, 0)
            self.assertIn("!= committer email", res_mixed.stdout)

    def test_fail_closed_on_git_errors_and_signal_timeout(self):
        with tempfile.TemporaryDirectory() as td:
            repo = _init_mini_repo(Path(td), autocrlf="false")
            # Corrupt .git/index so git diff / git ls-files fail
            (repo / ".git" / "index").write_bytes(b"CORRUPT")

            for args in (("--base=HEAD",), ("--all",)):
                res = _run_prepush(repo, *args)
                self.assertNotEqual(res.returncode, 0, f"Expected failure on corrupt index for {args}: {res.stdout}")
                self.assertNotIn("[PASS]", res.stdout)

        # Direct Julia check for _git_eol_map, check_forbidden_artifacts!, and _run_git signal/timeout
        with tempfile.TemporaryDirectory() as td:
            repo = _init_mini_repo(Path(td), autocrlf="false")
            (repo / ".git" / "index").write_bytes(b"CORRUPT")
            jl_code = f"""
            include({json.dumps(str(PREPUSH_JL))})
            let
                threw_eol = false
                try
                    _git_eol_map({json.dumps(str(repo))})
                catch
                    threw_eol = true
                end
                @assert threw_eol
                threw_art = false
                try
                    check_forbidden_artifacts!(CheckFailure[], {json.dumps(str(repo))})
                catch
                    threw_art = true
                end
                @assert threw_art
                threw_collect = false
                try
                    _collect_target_files({json.dumps(str(repo))}, "", false)
                catch
                    threw_collect = true
                end
                @assert threw_collect
                println("FAIL_CLOSED_OK")
            end
            """
            res_jl = subprocess.run(
                ["julia", "--startup-file=no", f"--project={ROOT}", "-e", jl_code],
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
                timeout=30,
            )
            self.assertEqual(res_jl.returncode, 0, res_jl.stdout + "\n" + res_jl.stderr)
            self.assertIn("FAIL_CLOSED_OK", res_jl.stdout)

        if os.name != "nt":
            with tempfile.TemporaryDirectory() as td:
                repo = _init_mini_repo(Path(td), autocrlf="false")
                shim_dir = Path(td) / "shim"
                shim_dir.mkdir()
                git_shim = shim_dir / "git"
                git_shim.write_text("#!/bin/sh\nkill -TERM $$\n", encoding="utf-8")
                git_shim.chmod(0o755)
                env_shim = os.environ.copy()
                env_shim["PATH"] = f"{shim_dir}{os.pathsep}{env_shim.get('PATH', '')}"
                jl_sig = f"""
                include({json.dumps(str(PREPUSH_JL))})
                rc, _ = _run_git({json.dumps(str(repo))}, ["status"])
                @assert rc == 143 "expected 143, got $rc"
                println("SIGNAL_OK")
                """
                res_sig = subprocess.run(
                    ["julia", "--startup-file=no", f"--project={ROOT}", "-e", jl_sig],
                    capture_output=True,
                    text=True,
                    encoding="utf-8",
                    errors="replace",
                    env=env_shim,
                    timeout=30,
                )
                self.assertEqual(res_sig.returncode, 0, res_sig.stdout + "\n" + res_sig.stderr)
                self.assertIn("SIGNAL_OK", res_sig.stdout)

                git_shim.write_text("#!/bin/sh\nsleep 5\n", encoding="utf-8")
                jl_to = f"""
                include({json.dumps(str(PREPUSH_JL))})
                rc, _ = _run_git({json.dumps(str(repo))}, ["status"]; timeout_s = 0.05)
                @assert rc == 124 "expected 124, got $rc"
                println("TIMEOUT_OK")
                """
                res_to = subprocess.run(
                    ["julia", "--startup-file=no", f"--project={ROOT}", "-e", jl_to],
                    capture_output=True,
                    text=True,
                    encoding="utf-8",
                    errors="replace",
                    env=env_shim,
                    timeout=30,
                )
                self.assertEqual(res_to.returncode, 0, res_to.stdout + "\n" + res_to.stderr)
                self.assertIn("TIMEOUT_OK", res_to.stdout)


if __name__ == "__main__":
    unittest.main()
