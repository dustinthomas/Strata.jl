"""Run with python3 -B test/test_verify.py on Linux."""
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
import verify


class Verification(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.out = Path(tmp.name)

    def plan(self, mode="full", paths=()):
        return verify.plan(mode, paths, self.out, 4, 3)

    def test_selection(self):
        self.assertEqual(set(self.plan("fast")), {"prepush", "scheduler"})
        self.assertEqual(set(self.plan("affected", ["docs/src/index.md", "examples/vacuum/a.jl"])),
                         {"prepush", "scheduler", "docs", "example-vacuum", "vacuum-trim"})
        for paths in [[], ["test/runtests.jl"], ["src/types.jl", "examples/rga/a.jl"], ["unknown"]]:
            self.assertEqual(self.plan("affected", paths), self.plan())
        integration = self.plan("integration")
        self.assertEqual(set(integration) - set(self.plan()), {"package-1", "package-2", "package-3"})
        for i in range(1, 4):
            self.assertEqual(integration[f"package-{i}"]["env"], {"STRATA_TEST_SHARD": f"{i}/3"})

    def test_timing_cannot_be_overwritten_by_mock(self):
        log = self.out / "test.log"
        log.write_text("STRATA_TEST_TIME file=test_live_edit.jl seconds=112.4\n"
                       "STRATA_TEST_TIME file=test_live_edit.jl seconds=3.0e-8\n")
        self.assertEqual(verify.metrics(log)["file_seconds"], {"test_live_edit.jl": 112.4})

    def test_matrix(self):
        plan = self.plan()
        self.assertEqual({k for k in plan if k.endswith("trim")},
                         set("trim gallery-trim showcase-trim meridian-trim fab-trim starship-trim rga-trim vacuum-trim vtools-trim plife-trim hmi-trim studio-trim shm-lab-trim".split()))
        self.assertEqual({k[8:] for k in plan if k.startswith("example-")},
                         set("rga vacuum vtools plife hmi studio shm".split()))
        self.assertTrue({"test", "app", "visual-check", "e2e-ui", "docs", "test-png-bounds"} <= plan.keys())
        for i in range(1, 4):
            name = f"coverage-{i}"
            self.assertEqual(plan[name]["env"]["STRATA_TEST_SHARD"], f"{i}/3")
            self.assertEqual("visual_regression" in plan[name]["cmd"][-1], i == 1)
            self.assertIn(name, plan["crap"]["needs"])
            self.assertIn(f"--lcov={self.out}/{name}.info", plan["crap"]["cmd"])

    def execute(self, commands, timeout=10):
        tasks = self.plan()
        gates = {name: tasks[name] for name in commands}
        for name, script in commands.items():
            gates[name]["cmd"] = [sys.executable, "-c", script]
        report = {"gates": gates, "status": "incomplete"}
        ok = verify.schedule(self.out, report, 4, timeout)
        return ok, gates

    def test_failure_blocks_crap_and_preserves_other_results(self):
        commands = {f"coverage-{i}": f"open('{self.out}/coverage-{i}.info','w').write('DA:1,1')" for i in (1, 2)}
        commands.update({"coverage-3": "raise SystemExit(7)", "crap": "pass", "app": "print('max_frame_alloc_bytes=0')"})
        ok, tasks = self.execute(commands)
        self.assertFalse(ok)
        self.assertEqual(tasks["coverage-3"]["exit"], 7)
        self.assertEqual(tasks["crap"]["status"], "blocked")
        self.assertEqual(tasks["app"]["status"], "passed")

    def test_missing_trace(self):
        self.assertFalse(self.execute({"coverage-1": "pass"})[0])

    def test_signal(self):
        self.assertFalse(self.execute({"app": "import os; os.kill(os.getpid(), 9)"})[0])

    def test_nonzero_allocation_even_on_clean_exit(self):
        self.assertFalse(self.execute({"trim": "print('max_frame_alloc_bytes=8')"})[0])

    def test_timeout(self):
        ok, tasks = self.execute({"app": "import time; time.sleep(30)"}, timeout=0.1)
        self.assertFalse(ok)
        self.assertTrue(tasks["app"]["timeout"])

    def test_unsharded_even_if_parent_is_sharded(self):
        with patch.dict(os.environ, STRATA_TEST_SHARD="2/3", STRATA_TEST_WORKER_MODE="1"):
            ok, tasks = self.execute({"test": "import os; assert 'STRATA_TEST_SHARD' not in os.environ and 'STRATA_TEST_WORKER_MODE' not in os.environ"})
        self.assertTrue(ok)
        self.assertEqual(json.loads((self.out / "result.json").read_text())["gates"], tasks)


if __name__ == "__main__":
    unittest.main()
