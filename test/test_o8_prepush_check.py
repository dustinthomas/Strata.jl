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
BASH_BIN = shutil.which("bash")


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
        syntax = subprocess.run([BASH_BIN, "-n", run_sh_posix], capture_output=True, text=True, timeout=10)
        self.assertEqual(syntax.returncode, 0, syntax.stderr)
        help_res = subprocess.run([BASH_BIN, run_sh_posix, "prepush", "--help"], cwd=ROOT, capture_output=True, text=True, timeout=30)
        self.assertEqual(help_res.returncode, 0, help_res.stderr)
        self.assertIn("Strictly additive pre-push sanity check", help_res.stdout)
        usage_res = subprocess.run([BASH_BIN, run_sh_posix, "help"], cwd=ROOT, capture_output=True, text=True, timeout=10)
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
                cwd=repo, capture_output=True, text=True, timeout=30,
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

            # W-CATFILE-COND-EOF: ieol=="lf" blob with lone CR, LF worktree, default mode
            (repo / "src" / "Mini.jl").write_bytes(b"module Mini\nx = 1\ry = 2\nend\n")
            self.assertEqual(_git(repo, "add", "src/Mini.jl").returncode, 0)
            self.assertEqual(_git(repo, "commit", "-m", "lf+cr blob", env=id_env).returncode, 0)
            (repo / "src" / "Mini.jl").write_bytes(b"module Mini\nx = 1\ny = 2\nend\n")
            r_cf_eof = _run_prepush(repo, "--base=HEAD~1")
            self.assertNotEqual(r_cf_eof.returncode, 0)
            self.assertIn("staged/committed blob contains lone CR", r_cf_eof.stdout)

            # W-CATFILE-COND-WT: ieol=="lf" blob with lone CR, autocrlf=true + CRLF worktree, --all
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

            # A-ENV-INVALID & A-ENV-MISMATCH
            r_einv = _run_prepush(repo, "--all", env={"GIT_AUTHOR_EMAIL": "bad@example.com"})
            self.assertNotEqual(r_einv.returncode, 0)
            self.assertIn("GIT_AUTHOR_EMAIL", r_einv.stdout)
            r_emis = _run_prepush(repo, "--all", "--check-project-author", env={"GIT_AUTHOR_EMAIL": "other@valid.org"})
            self.assertNotEqual(r_emis.returncode, 0)
            self.assertIn("GIT_AUTHOR_EMAIL", r_emis.stdout)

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
                timeout=30,
            )
            self.assertEqual(mk.returncode, 0, mk.stderr)
            new_sha = mk.stdout.strip()
            self.assertEqual(_git(repo, "update-ref", "HEAD", new_sha).returncode, 0)
            res = _run_prepush(repo, "--base=HEAD~1")
            self.assertNotEqual(res.returncode, 0, res.stdout + "\n" + res.stderr)
            self.assertIn("[identity]", res.stdout)
            self.assertIn("empty author name", res.stdout)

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


if __name__ == "__main__":
    unittest.main()
