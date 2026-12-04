import json
import os
import re
import subprocess
import tempfile
import unittest
from pathlib import Path

import yaml


ROOT = Path(__file__).resolve().parent.parent
WORKFLOWS_DIR = ROOT / ".github" / "workflows"
CI_YML = WORKFLOWS_DIR / "ci.yml"
RUNTESTS_JL = ROOT / "test" / "runtests.jl"
CRAP_JL = ROOT / "scripts" / "crap_score.jl"

EXPECTED_EXAMPLES = [
    "test/test_rga_example.jl",
    "test/test_vacuum_example.jl",
    "test/test_vtools_example.jl",
    "test/test_plife_example.jl",
    "test/test_hmi_example.jl",
    "test/test_studio_example.jl",
    "test/test_shm_example.jl",
]

EXPECTED_TRIM_TARGETS = {
    "trim",
    "gallery-trim",
    "showcase-trim",
    "rga-trim",
    "vacuum-trim",
    "vtools-trim",
    "plife-trim",
    "hmi-trim",
    "studio-trim",
    "shm-lab-trim",
}


def _collect_uses(obj):
    out = []
    if isinstance(obj, dict):
        for k, v in obj.items():
            if k == "uses" and isinstance(v, str):
                out.append(v)
            else:
                out.extend(_collect_uses(v))
    elif isinstance(obj, list):
        for item in obj:
            out.extend(_collect_uses(item))
    return out


class TestO7CISharding(unittest.TestCase):
    def test_all_workflows_parse_with_pyyaml(self):
        yml_files = sorted(WORKFLOWS_DIR.glob("*.yml"))
        self.assertGreaterEqual(len(yml_files), 6)
        for path in yml_files:
            with self.subTest(workflow=path.name):
                data = yaml.safe_load(path.read_text(encoding="utf-8"))
                self.assertIsInstance(data, dict)
                on_cfg = data.get("on") if "on" in data else data.get(True)
                self.assertIsNotNone(on_cfg)
                self.assertIn("jobs", data)

    def test_ci_actions_are_sha_pinned(self):
        ci = yaml.safe_load(CI_YML.read_text(encoding="utf-8"))
        uses_list = _collect_uses(ci)
        self.assertGreater(len(uses_list), 0)
        for ref in uses_list:
            self.assertRegex(
                ref,
                r"^[^@]+@[0-9a-f]{40}$",
                f"Action reference must be 40-hex SHA-pinned: {ref}",
            )

    def test_ci_preserves_every_gate_and_job_name(self):
        ci = yaml.safe_load(CI_YML.read_text(encoding="utf-8"))
        jobs = ci["jobs"]

        # Preserved required check name
        self.assertIn("gauntlet", jobs)
        gauntlet = jobs["gauntlet"]
        self.assertEqual(
            gauntlet["needs"],
            ["unit-tests", "examples-and-app", "trim-matrix", "crap"],
        )
        self.assertEqual(gauntlet.get("if"), "always()")

        # 1. unit-tests: 3 shards, Pkg.test(), ./run.sh test, ./run.sh test-png-bounds
        unit = jobs["unit-tests"]
        self.assertEqual(unit["strategy"]["matrix"]["shard"], [1, 2, 3])
        unit_runs = "\n".join(
            s.get("run", "") for s in unit["steps"] if isinstance(s, dict)
        )
        self.assertIn("Pkg.test()", unit_runs)
        self.assertIn("./run.sh test", unit_runs)
        png_steps = [
            s
            for s in unit["steps"]
            if isinstance(s, dict) and "./run.sh test-png-bounds" in s.get("run", "")
        ]
        self.assertEqual(len(png_steps), 1)
        self.assertIn("matrix.shard == 1", str(png_steps[0].get("if", "")))

        # 2. examples-and-app: all example suites, app + visual-check + e2e-ui
        #    (the docs build runs in docs.yml, not in ci.yml)
        ex = jobs["examples-and-app"]
        ex_runs = "\n".join(
            s.get("run", "") for s in ex["steps"] if isinstance(s, dict)
        )
        self.assertNotIn("./run.sh docs", ex_runs)
        # the showcase example is covered by runtests.jl (unit-tests job), not run separately
        self.assertNotIn("test_showcase_example.jl", ex_runs)
        self.assertIn("test_showcase_example.jl", RUNTESTS_JL.read_text())
        for example_test in EXPECTED_EXAMPLES:
            self.assertIn(example_test, ex_runs)
        self.assertIn("./run.sh app && ./run.sh visual-check --cpu-only && ./run.sh e2e-ui --cpu-only", ex_runs)

        # 3. trim-matrix: covers all 10 trim targets without drops or duplicates
        trim = jobs["trim-matrix"]
        seen_targets = []
        for entry in trim["strategy"]["matrix"]["include"]:
            seen_targets.extend(entry["targets"].split())
        self.assertEqual(len(seen_targets), len(EXPECTED_TRIM_TARGETS))
        self.assertEqual(set(seen_targets), EXPECTED_TRIM_TARGETS)

        # 4. crap-coverage (2 shards) -> crap merge
        crap_cov = jobs["crap-coverage"]
        self.assertEqual(crap_cov["strategy"]["matrix"]["shard"], [1, 2])
        crap_cov_runs = "\n".join(
            s.get("run", "") for s in crap_cov["steps"] if isinstance(s, dict)
        )
        self.assertIn('include("test/runtests.jl"); include("test/visual_regression.jl")', crap_cov_runs)
        self.assertIn('include("test/runtests.jl")', crap_cov_runs)

        crap = jobs["crap"]
        self.assertEqual(crap["needs"], ["crap-coverage"])
        crap_runs = "\n".join(
            s.get("run", "") for s in crap["steps"] if isinstance(s, dict)
        )
        self.assertIn(
            "./run.sh crap --lcov=build/crap-lcov/lcov-shard-1.info --lcov=build/crap-lcov/lcov-shard-2.info",
            crap_runs,
        )

        # 5. Depot and apt caches present on heavy jobs
        for job_name in ("unit-tests", "examples-and-app", "trim-matrix", "crap-coverage"):
            step_names = [s.get("name", "") for s in jobs[job_name]["steps"] if isinstance(s, dict)]
            self.assertTrue(
                any("Cache apt archives" in n for n in step_names),
                f"Missing apt cache in {job_name}",
            )
            self.assertTrue(
                any("Cache Julia" in n for n in step_names),
                f"Missing Julia depot cache in {job_name}",
            )

    def test_julia_files_parse_cleanly(self):
        for path in (RUNTESTS_JL, CRAP_JL):
            with self.subTest(file=path.name):
                res = subprocess.run(
                    [
                        "julia",
                        "--startup-file=no",
                        "-e",
                        f"Meta.parseall(read({json.dumps(str(path))}, String))",
                    ],
                    capture_output=True,
                    text=True,
                    timeout=30,
                )
                self.assertEqual(res.returncode, 0, res.stderr)

    def test_runtests_sharding_is_exact_partition_of_54_files(self):
        src = RUNTESTS_JL.read_text(encoding="utf-8")
        m = re.search(
            r"# --- BEGIN STRATA_TEST_SHARD HELPERS ---\n(.*?)\n# --- END STRATA_TEST_SHARD HELPERS ---",
            src,
            re.S,
        )
        self.assertIsNotNone(m, "Shard helper block missing from test/runtests.jl")
        helpers = m.group(1)

        # Also compare against origin/master's exact include list
        om_rt = subprocess.check_output(
            ["git", "-C", str(ROOT), "show", "origin/master:test/runtests.jl"],
            text=True,
        )
        expected_files = re.findall(r'include\("([^"]+)"\)', om_rt)
        self.assertEqual(len(expected_files), 54)

        jl_check = helpers + """
        all_files = vcat(_RUNTEST_FILES_PART1, _RUNTEST_FILES_PART2)
        @assert length(all_files) == 54
        @assert length(unique(all_files)) == 54
        @assert _parse_test_shard("") == (0, 1)
        @assert _parse_test_shard(" 2/3 ") == (2, 3)
        @assert _should_run_inline(0) == true
        @assert _should_run_inline(1) == true
        @assert _should_run_inline(2) == false
        @assert _should_run_inline(3) == false
        for bad in ("0/3", "4/3", "abc", "1/0", "1/2/3")
            threw = false
            try
                _parse_test_shard(bad)
            catch
                threw = true
            end
            @assert threw "Expected error for invalid shard spec: $bad"
        end
        for n in (1, 2, 3, 4)
            cmap = _assign_test_shards(all_files, n)
            buckets = [String[f for f in all_files if cmap[f] == k] for k in 1:n]
            for k in 1:n
                @assert !isempty(buckets[k]) "Empty shard $k of $n"
            end
            combined = vcat(buckets...)
            @assert length(combined) == length(all_files)
            @assert Set(combined) == Set(all_files)
        end
        println(join(all_files, "\\n"))
        """
        res = subprocess.run(
            ["julia", "--startup-file=no", "-e", jl_check],
            capture_output=True,
            text=True,
            timeout=30,
        )
        self.assertEqual(res.returncode, 0, res.stderr)
        actual_files = [line for line in res.stdout.strip().splitlines() if line]
        self.assertEqual(actual_files, expected_files)

    def test_crap_score_merges_multiple_lcov_files(self):
        target = ROOT / "src" / "types.jl"
        # Find two line numbers inside types.jl that appear in a method body
        lines = target.read_text(encoding="utf-8").splitlines()
        func_lines = [i + 1 for i, ln in enumerate(lines) if ln.strip().startswith("function ")]
        # Pick lines just inside the first function, or lines 10 and 12
        ln_a = func_lines[0] + 1 if func_lines else 10
        ln_b = func_lines[0] + 2 if func_lines else 11

        with tempfile.TemporaryDirectory() as td:
            lcov1 = Path(td) / "a.info"
            lcov2 = Path(td) / "b.info"
            lcov1.write_text(f"SF:src/types.jl\nDA:{ln_a},2\nDA:{ln_b},0\nend_of_record\n", encoding="utf-8")
            lcov2.write_text(f"SF:src/types.jl\nDA:{ln_a},0\nDA:{ln_b},3\nend_of_record\n", encoding="utf-8")

            res_single = subprocess.run(
                ["julia", "--startup-file=no", f"--project={ROOT}", str(CRAP_JL), "--report-only", f"--lcov={lcov1}", "src/types.jl"],
                cwd=ROOT,
                capture_output=True,
                text=True,
                timeout=30,
            )
            self.assertEqual(res_single.returncode, 0, res_single.stderr)

            res_merged = subprocess.run(
                [
                    "julia",
                    "--startup-file=no",
                    f"--project={ROOT}",
                    str(CRAP_JL),
                    "--report-only",
                    f"--lcov={lcov1}",
                    f"--lcov={lcov2}",
                    "src/types.jl",
                ],
                cwd=ROOT,
                capture_output=True,
                text=True,
                timeout=30,
            )
            self.assertEqual(res_merged.returncode, 0, res_merged.stderr)
            self.assertIn("methods=", res_merged.stdout)

            # Verify missing LCOV fails cleanly
            res_missing = subprocess.run(
                ["julia", "--startup-file=no", f"--project={ROOT}", str(CRAP_JL), "--report-only", f"--lcov={Path(td) / 'missing.info'}", "src/types.jl"],
                cwd=ROOT,
                capture_output=True,
                text=True,
                timeout=30,
            )
            self.assertNotEqual(res_missing.returncode, 0)


if __name__ == "__main__":
    unittest.main()
