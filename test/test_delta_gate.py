#!/usr/bin/env python3
"""Unit tests for scripts/delta_gate.py soundness invariants."""

from __future__ import annotations

import pathlib
import shutil
import sys
import tempfile
import unittest


REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO_ROOT / "scripts"))

import delta_gate  # noqa: E402


class TestDeltaGate(unittest.TestCase):
    def setUp(self) -> None:
        self._td = tempfile.TemporaryDirectory(prefix="delta_gate_test_")
        self.root = pathlib.Path(self._td.name)
        self.prev = self.root / "prev"
        self.curr = self.root / "curr"
        self._seed_tree(self.prev)
        shutil.copytree(self.prev, self.curr)

    def tearDown(self) -> None:
        self._td.cleanup()

    def _seed_tree(self, base: pathlib.Path) -> None:
        files = {
            "Project.toml": 'name = "Strata"\n',
            "run.sh": "#!/usr/bin/env bash\n",
            "run.ps1": "# ps1\n",
            "src/Strata.jl": "module Strata\nend\n",
            "src/shm_bridge.jl": "f(x) = x\n",
            "examples/demo.jl": "demo() = 0\n",
            "examples/shm_workbench.jl": "wb() = 0\n",
            "examples/shm_workbench/workbench_app.jl": "app() = 0\n",
            "examples/shm_worker.jl": "wrk() = 0\n",
            "examples/shm_worker_env/Project.toml": 'name = "Worker"\n',
            "docs/src/index.md": "# Docs\n",
            "scripts/crap_score.jl": "# crap\n",
            "scripts/e2e_ui_replay.jl": "# e2e\n",
            "scripts/build_trimmed.jl": "# trim\n",
            "scripts/build_dark_mode_probe.jl": "# dm\n",
            "scripts/build_png_probe_trimmed.jl": "# png\n",
            "scripts/build_shm_trimmed.jl": "# shmtrim\n",
            "scripts/trim_build_helper.jl": "# helper\n",
            "test/Project.toml": '[deps]\nTest = "1"\n',
            "test/visual_regression.jl": "# vis\n",
            "test/goldens/g1.png": "PNG",
            "test/test_unit.jl": "@test true\n",
            "test/test_shm_example.jl": "@test true\n",
        }
        for rel, content in files.items():
            p = base / rel
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_text(content)

    def _base_results(self) -> dict:
        return {
            "head_sha": "abc1234",
            "steps": {
                "docs": "PASS",
                "run-app": "PASS",
                "e2e-ui": "PASS",
                "trim": "PASS",
                "shm-lab-trim": "PASS",
                "apps-10": "PASS",
                "sims": "PASS",
                "crap": "PASS",
                "pkgtest": "PASS",
            },
            "mutants": {
                "M_unit": {
                    "pass1": "KILLED",
                    "pass2": None,
                    "confirmed_killed": True,
                    "target_file": "examples/shm_worker.jl",
                    "killing_test_files": ["test/test_unit.jl"],
                },
                "M_shm": {
                    "pass1": "KILLED",
                    "pass2": "KILLED",
                    "confirmed_killed": True,
                    "target_file": "examples/shm_worker.jl",
                    "killing_test_files": ["test/test_shm_example.jl"],
                },
            },
        }

    def test_test_only_edit_carries_build_steps_and_untouched_file_mutants(self) -> None:
        (self.curr / "test/test_shm_example.jl").write_text("@test true\n@test 1 == 1\n")
        plan = delta_gate.plan_delta_gate(self.prev, self.curr, self._base_results())
        for step in ("docs", "run-app", "e2e-ui", "trim", "shm-lab-trim", "apps-10", "sims"):
            self.assertEqual(plan["steps"][step]["action"], "CARRY", step)
        self.assertEqual(plan["steps"]["crap"]["action"], "RUN")
        self.assertEqual(plan["steps"]["pkgtest"]["action"], "RUN")
        self.assertEqual(plan["mutants"]["M_unit"]["action"], "CARRIED_KILLED")
        self.assertEqual(plan["mutants"]["M_shm"]["action"], "RUN")

    def test_monolithic_test_edit_forces_rerun_of_mutants_killed_by_that_file(self) -> None:
        (self.curr / "test/test_shm_example.jl").write_text("@test true # 1-line edit\n")
        res = self._base_results()
        res["mutants"]["M_unit"]["killing_test_files"] = ["test/test_shm_example.jl"]
        plan = delta_gate.plan_delta_gate(self.prev, self.curr, res)
        self.assertEqual(plan["mutants"]["M_unit"]["action"], "RUN")
        self.assertEqual(plan["mutants"]["M_shm"]["action"], "RUN")

    def test_source_edit_invalidates_all_mutant_and_build_carryover(self) -> None:
        (self.curr / "src/shm_bridge.jl").write_text("f(x) = x + 1\n")
        plan = delta_gate.plan_delta_gate(self.prev, self.curr, self._base_results())
        for step in delta_gate.STEP_CLOSURES:
            self.assertEqual(plan["steps"][step]["action"], "RUN", step)
        for mid in plan["mutants"]:
            self.assertEqual(plan["mutants"][mid]["action"], "RUN", mid)

    def test_errkill_timeout_survived_unconfirmed_never_carried(self) -> None:
        res = self._base_results()
        for bad_id, st1, st2, conf in [
            ("M_err", "ERRKILL", None, False),
            ("M_to", "TIMEOUT", None, False),
            ("M_surv", "SURVIVED", None, False),
            ("M_unconf", "KILLED", "TIMEOUT", False),
        ]:
            res["mutants"][bad_id] = {
                "pass1": st1,
                "pass2": st2,
                "confirmed_killed": conf,
                "target_file": "examples/shm_worker.jl",
                "killing_test_files": ["test/test_unit.jl"],
            }
        plan = delta_gate.plan_delta_gate(self.prev, self.curr, res)
        for bad_id in ("M_err", "M_to", "M_surv", "M_unconf"):
            self.assertEqual(plan["mutants"][bad_id]["action"], "RUN", bad_id)

    def test_missing_killing_test_files_fails_closed(self) -> None:
        res = self._base_results()
        res["mutants"]["M_unit"]["killing_test_files"] = []
        plan = delta_gate.plan_delta_gate(self.prev, self.curr, res)
        self.assertEqual(plan["mutants"]["M_unit"]["action"], "RUN")

    def test_prev_failed_step_never_carried(self) -> None:
        res = self._base_results()
        res["steps"]["docs"] = "FAIL"
        res["steps"]["trim"] = "MISSING"
        plan = delta_gate.plan_delta_gate(self.prev, self.curr, res)
        self.assertEqual(plan["steps"]["docs"]["action"], "RUN")
        self.assertEqual(plan["steps"]["trim"]["action"], "RUN")

    def test_added_or_deleted_src_file_invalidates_carryover(self) -> None:
        (self.curr / "src/new_helper.jl").write_text("g() = 1\n")
        plan = delta_gate.plan_delta_gate(self.prev, self.curr, self._base_results())
        self.assertEqual(plan["mutants"]["M_unit"]["action"], "RUN")
        self.assertEqual(plan["steps"]["trim"]["action"], "RUN")

    def test_extract_uit_enforces_test_failed_only_and_extracts_killing_files(self) -> None:
        g = self.root / "gate"
        (g / "logs/mut").mkdir(parents=True)
        (g / "logs/mut2").mkdir(parents=True)
        (g / "notes").mkdir(parents=True)
        (g / "mutants/files/M1").mkdir(parents=True)
        (g / "mutants/files/N01").mkdir(parents=True)
        (g / "notes/HEAD_SHA").write_text("deadbeef\n")
        (g / "notes/tree-sha.txt").write_text("cafebabe\n")
        (g / "mutants/files/M1/TARGET").write_text("examples/shm_worker.jl\n")
        (g / "mutants/files/N01/TARGET").write_text("examples/shm_worker.jl\n")
        (g / "mutants/list.tsv").write_text(
            "M1\treq\t1\texpect\t10\tnote\n"
            "N01\treqE\t1\texpect\t20\tnote\n"
        )
        (g / "logs/classify.tsv").write_text(
            "M1\tKILLED\t1\t1\tlines=42\tsum=1\n"
            "N01\tERRKILL\t1\t0\tlines=183\tsum=1\n"
        )
        (g / "logs/mut/M1.log").write_text(
            "Test Failed at /tmp/mt/M1/test/test_shm_example.jl:42\n"
        )
        (g / "logs/mut/N01.log").write_text(
            "Error During Test at /tmp/mt/N01/test/test_shm_example.jl:183\n"
        )
        (g / "logs/docs.meta").write_text("rc=0\n")

        out = delta_gate.extract_uit_results(g)
        self.assertEqual(out["steps"]["docs"], "PASS")
        self.assertTrue(out["mutants"]["M1"]["confirmed_killed"])
        self.assertEqual(out["mutants"]["M1"]["killing_test_files"], ["test/test_shm_example.jl"])
        self.assertFalse(out["mutants"]["N01"]["confirmed_killed"])
        self.assertEqual(out["mutants"]["N01"]["killing_test_files"], [])


if __name__ == "__main__":
    unittest.main()
