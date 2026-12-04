import json
import os
import re
import subprocess
import tempfile
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parent.parent
PREPUSH_JL = ROOT / "scripts" / "prepush_check.jl"
RUN_SH = ROOT / "run.sh"
PROPOSAL_DIR = ROOT / "docs" / "analysis" / "proposals" / "o8-dev-loop"


def _git(cwd: Path, *args: str, env=None) -> subprocess.CompletedProcess:
    merged_env = os.environ.copy()
    if env:
        merged_env.update(env)
    return subprocess.run(
        ["git", "-C", str(cwd), *args],
        capture_output=True,
        text=True,
        env=merged_env,
        timeout=30,
    )


def _init_mini_repo(td: Path) -> Path:
    repo = td / "repo"
    (repo / "src").mkdir(parents=True)
    (repo / "test").mkdir(parents=True)
    (repo / "Project.toml").write_text(
        'name = "Mini"\nauthors = ["Dustin Hess <strata.jl.dev@gmail.com>"]\nversion = "0.1.0"\n',
        encoding="utf-8",
    )
    (repo / "test" / "Project.toml").write_text(
        '[deps]\nTest = "8dfed614-e22c-5e08-85e1-65c5234f0b40"\n',
        encoding="utf-8",
    )
    (repo / "src" / "Mini.jl").write_text("module Mini\nend\n", encoding="utf-8")
    (repo / "test" / "runtests.jl").write_text("using Test\nusing Mini\n@test true\n", encoding="utf-8")
    (repo / "CHANGELOG.md").write_text(
        "# Changelog\n\n## [Unreleased]\n\n## [0.1.0] - 2026-12-01\n\n### Added\n- Init\n",
        encoding="utf-8",
    )
    _git(repo, "init")
    id_env = {
        "GIT_AUTHOR_NAME": "Dustin Hess",
        "GIT_AUTHOR_EMAIL": "strata.jl.dev@gmail.com",
        "GIT_COMMITTER_NAME": "Dustin Hess",
        "GIT_COMMITTER_EMAIL": "strata.jl.dev@gmail.com",
    }
    _git(repo, "add", ".")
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
    def test_worktree_passes_prepush_all(self):
        res = _run_prepush(ROOT, "--all", "--check-project-author")
        self.assertEqual(res.returncode, 0, res.stdout + "\n" + res.stderr)
        self.assertIn("[PASS]", res.stdout)

    def test_run_sh_syntax_and_prepush_help(self):
        syntax = subprocess.run(["bash", "-n", str(RUN_SH)], capture_output=True, text=True, timeout=10)
        self.assertEqual(syntax.returncode, 0, syntax.stderr)
        help_res = subprocess.run([str(RUN_SH), "prepush", "--help"], cwd=ROOT, capture_output=True, text=True, timeout=30)
        self.assertEqual(help_res.returncode, 0, help_res.stderr)
        self.assertIn("Strictly additive pre-push sanity check", help_res.stdout)

    def test_catches_julia_syntax_error(self):
        with tempfile.TemporaryDirectory() as td:
            repo = _init_mini_repo(Path(td))
            (repo / "src" / "Mini.jl").write_text("module Mini\nf(x = \n", encoding="utf-8")
            res = _run_prepush(repo, "--all")
            self.assertNotEqual(res.returncode, 0)
            self.assertIn("[julia-parse]", res.stdout)

    def test_catches_undeclared_test_and_src_stdlib_deps(self):
        with tempfile.TemporaryDirectory() as td:
            repo = _init_mini_repo(Path(td))
            (repo / "test" / "runtests.jl").write_text(
                "using Test\nusing Mini\nusing LinearAlgebra\n@test true\n",
                encoding="utf-8",
            )
            res = _run_prepush(repo, "--all")
            self.assertNotEqual(res.returncode, 0)
            self.assertIn("[project-deps]", res.stdout)
            self.assertIn("LinearAlgebra", res.stdout)

            # Once declared in test/Project.toml, it passes
            (repo / "test" / "Project.toml").write_text(
                '[deps]\nLinearAlgebra = "37e2e46d-f89d-539d-b4ee-838fcccc9c8e"\nTest = "8dfed614-e22c-5e08-85e1-65c5234f0b40"\n',
                encoding="utf-8",
            )
            res_ok = _run_prepush(repo, "--all")
            self.assertEqual(res_ok.returncode, 0, res_ok.stdout)

            # Undeclared dep in src/ is caught against Project.toml
            (repo / "src" / "Mini.jl").write_text("module Mini\nusing TOML\nend\n", encoding="utf-8")
            res_src = _run_prepush(repo, "--all")
            self.assertNotEqual(res_src.returncode, 0)
            self.assertIn("Project.toml [deps]", res_src.stdout)

    def test_catches_whitespace_crlf_eof_and_conflicts(self):
        with tempfile.TemporaryDirectory() as td:
            repo = _init_mini_repo(Path(td))
            (repo / "src" / "Mini.jl").write_bytes(b"module Mini  \r\nend")
            # Without --all, changed files check CRLF, trailing WS, and missing trailing newline
            res = _run_prepush(repo, "--base=HEAD")
            self.assertNotEqual(res.returncode, 0)
            self.assertIn("CRLF", res.stdout)
            self.assertIn("missing trailing newline", res.stdout)
            self.assertIn("trailing whitespace", res.stdout)

            marker = "<" * 7 + " HEAD"
            (repo / "src" / "Mini.jl").write_text(f"module Mini\n# {marker}\n{marker}\nend\n", encoding="utf-8")
            res_conf = _run_prepush(repo, "--all")
            self.assertNotEqual(res_conf.returncode, 0)
            self.assertIn("conflict marker", res_conf.stdout)

    def test_catches_bad_changelog_format(self):
        with tempfile.TemporaryDirectory() as td:
            repo = _init_mini_repo(Path(td))
            (repo / "CHANGELOG.md").write_text(
                "# Changelog\n\n## [0.1.0]\n\n### Stuff\n- bad\n",
                encoding="utf-8",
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
            (repo / "src" / "Mini.jl").write_text("module Mini\nx = 1\nend\n", encoding="utf-8")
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
            (repo / "src" / "Mini.jl").write_text(f'module Mini\nconst K = "{fake_pat}"\nend\n', encoding="utf-8")
            res = _run_prepush(repo, "--all")
            self.assertNotEqual(res.returncode, 0)
            self.assertIn("[secrets]", res.stdout)

            (repo / "src" / "Mini.jl").write_text(
                f'module Mini\nconst K = "{fake_pat}" # prepush:allow-secret\nend\n',
                encoding="utf-8",
            )
            res_ok = _run_prepush(repo, "--all")
            self.assertEqual(res_ok.returncode, 0, res_ok.stdout)

    def test_catches_forbidden_rga_export_and_staged_artifacts(self):
        with tempfile.TemporaryDirectory() as td:
            repo = _init_mini_repo(Path(td))
            (repo / "rga_export.csv").write_text("a,b\n1,2\n", encoding="utf-8")
            res = _run_prepush(repo, "--all")
            self.assertNotEqual(res.returncode, 0)
            self.assertIn("rga_export.csv", res.stdout)
            (repo / "rga_export.csv").unlink()

            (repo / ".env").write_text("SECRET=1\n", encoding="utf-8")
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
            live_test.write_text(
                "using Test\nusing Mini\n"
                "flag = false\n"
                "if flag\n    try\n        import Pkg\n    catch\n    end\nend\n"
                "if flag; import LinearAlgebra; end\n"
                "try; using TOML; catch; end\n",
                encoding="utf-8",
            )
            self.assertEqual(_git(repo, "add", "test/test_live_edit.jl").returncode, 0)
            res_cond = _run_prepush(repo, "--all")
            self.assertEqual(res_cond.returncode, 0, res_cond.stdout + "\n" + res_cond.stderr)

            # Same import at top level must fail and name file + package
            live_test.write_text("using Test\nusing Mini\nimport Pkg\n", encoding="utf-8")
            res_top = _run_prepush(repo, "--all")
            self.assertNotEqual(res_top.returncode, 0)
            self.assertIn("test/test_live_edit.jl", res_top.stdout)
            self.assertIn("Pkg", res_top.stdout)

            # Escape hatch on same line passes
            live_test.write_text("using Test\nusing Mini\nimport Pkg # prepush:allow-dep\n", encoding="utf-8")
            res_inline = _run_prepush(repo, "--all")
            self.assertEqual(res_inline.returncode, 0, res_inline.stdout + "\n" + res_inline.stderr)

            # Escape hatch on line above passes
            live_test.write_text("using Test\nusing Mini\n# prepush:allow-dep\nimport Pkg\n", encoding="utf-8")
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
            (repo / "src" / "Feature.jl").write_text("module Feature\nx = 1\nend\n", encoding="utf-8")
            self.assertEqual(_git(repo, "add", "src/Feature.jl").returncode, 0)
            self.assertEqual(_git(repo, "commit", "-m", "feat: add Feature.jl", env=id_env).returncode, 0)

            # Advance base_branch with a commit touching a base-only file containing a conflict marker
            self.assertEqual(_git(repo, "checkout", base_branch).returncode, 0)
            marker = "<" * 7 + " HEAD"
            (repo / "src" / "BaseOnly.jl").write_text(f"module BaseOnly\n# {marker}\nend\n", encoding="utf-8")
            self.assertEqual(_git(repo, "add", "src/BaseOnly.jl").returncode, 0)
            self.assertEqual(_git(repo, "commit", "-m", "base: advance with BaseOnly.jl", env=id_env).returncode, 0)

            # Switch back to feature (now behind base_branch); prepush must inspect ONLY Feature.jl
            self.assertEqual(_git(repo, "checkout", "feature").returncode, 0)
            res_ok = _run_prepush(repo, f"--base={base_branch}")
            self.assertEqual(res_ok.returncode, 0, res_ok.stdout + "\n" + res_ok.stderr)
            self.assertIn("files=1", res_ok.stdout)

            # Negative control: real conflict marker in branch's own file is still caught
            (repo / "src" / "Feature.jl").write_text(f"module Feature\n{marker}\nend\n", encoding="utf-8")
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

    def test_docs_scrubbed_of_private_and_ci_refs(self):
        forbidden_re = re.compile(
            r"\.grok|\.gemini|herdr|/home/|dustyolbones|sharded|GitHub CI|\bO(?:[234578]|10)\b",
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
