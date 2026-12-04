#!/usr/bin/env python3
"""Lightweight unit/integration tests for uit_queue.py (temp-dir isolated, <5 s)."""

from __future__ import annotations

import json
import os
import pathlib
import signal
import subprocess
import sys
import tempfile
import time
import unittest


SCRIPT = str(pathlib.Path(__file__).resolve().with_name("uit_queue.py"))


class TestUITQueue(unittest.TestCase):
    def setUp(self) -> None:
        self._td = tempfile.TemporaryDirectory(prefix="uit_queue_test_")
        self.root = pathlib.Path(self._td.name)
        self.qdir = self.root / "queue"
        self.crdir = self.root / "cr"
        self.crdir.mkdir()
        self.log = self.root / "events.log"

    def tearDown(self) -> None:
        self._td.cleanup()

    def _spawn(
        self,
        lock_class: str,
        tag: str,
        py_code: str,
        *,
        max_shared: int = 2,
        no_cr: bool = True,
        busy_file: pathlib.Path | None = None,
    ) -> subprocess.Popen[str]:
        cmd = [
            sys.executable,
            SCRIPT,
            "run",
            "--class",
            lock_class,
            "--tag",
            tag,
            "--queue-dir",
            str(self.qdir),
            "--max-shared",
            str(max_shared),
            "--poll-s",
            "0.05",
            "--heartbeat-s",
            "0",
        ]
        if no_cr:
            cmd.append("--no-cr-check")
        else:
            cmd.extend(["--cr-dir", str(self.crdir)])
        if busy_file is not None:
            cmd.extend(["--busy-file", str(busy_file)])
        cmd.extend(["--", sys.executable, "-c", py_code])
        return subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)

    def _wait_seq(self, expected_seq: int, timeout_s: float = 5.0) -> None:
        deadline = time.monotonic() + timeout_s
        seq_file = self.qdir / "seq.txt"
        while time.monotonic() < deadline:
            if seq_file.exists():
                try:
                    if int(seq_file.read_text().strip() or "0") >= expected_seq:
                        return
                except ValueError:
                    pass
            time.sleep(0.02)
        self.fail(f"timed out waiting for seq >= {expected_seq}")

    def test_strict_fifo_exclusive(self) -> None:
        procs = []
        for idx in (1, 2, 3):
            dur = 0.35 if idx == 1 else 0.08
            code = (
                f"import pathlib, time; p=pathlib.Path({str(self.log)!r}); "
                f"open(p,'a').write('START {idx}\\n'); time.sleep({dur}); "
                f"open(p,'a').write('END {idx}\\n')"
            )
            p = self._spawn("exclusive", f"ex-{idx}", code)
            procs.append(p)
            self._wait_seq(idx)
        for p in procs:
            out, err = p.communicate(timeout=10)
            self.assertEqual(p.returncode, 0, msg=err + out)
        lines = self.log.read_text().splitlines()
        self.assertEqual(
            lines,
            ["START 1", "END 1", "START 2", "END 2", "START 3", "END 3"],
        )

    def test_shared_concurrency_and_exclusive_barrier(self) -> None:
        # s1 & s2 run concurrently (max_shared=2), ex3 waits for both, s4 waits behind ex3.
        def mk(tag: str, dur: float) -> str:
            return (
                f"import pathlib, time; p=pathlib.Path({str(self.log)!r}); "
                f"open(p,'a').write('START {tag}\\n'); time.sleep({dur}); "
                f"open(p,'a').write('END {tag}\\n')"
            )

        p_s1 = self._spawn("shared", "s1", mk("s1", 0.25))
        self._wait_seq(1)
        p_s2 = self._spawn("shared", "s2", mk("s2", 0.25))
        self._wait_seq(2)
        p_ex3 = self._spawn("exclusive", "ex3", mk("ex3", 0.15))
        self._wait_seq(3)
        p_s4 = self._spawn("shared", "s4", mk("s4", 0.05))

        for p in (p_s1, p_s2, p_ex3, p_s4):
            out, err = p.communicate(timeout=10)
            self.assertEqual(p.returncode, 0, msg=err + out)

        lines = self.log.read_text().splitlines()
        # Both s1 and s2 must start before either ends (concurrent).
        self.assertIn("START s1", lines[:2])
        self.assertIn("START s2", lines[:2])
        # ex3 must start only after both s1 and s2 ended, and s4 must start after ex3 ended.
        self.assertGreater(lines.index("START ex3"), lines.index("END s1"))
        self.assertGreater(lines.index("START ex3"), lines.index("END s2"))
        self.assertGreater(lines.index("START s4"), lines.index("END ex3"))

    def test_sigkill_holder_recovers_immediately(self) -> None:
        p1 = self._spawn("exclusive", "victim", "import time; time.sleep(30)")
        deadline = time.monotonic() + 5.0
        while not list((self.qdir / "holders").glob("*.lock")):
            self.assertLess(time.monotonic(), deadline)
            time.sleep(0.02)

        p2 = self._spawn(
            "exclusive",
            "waiter",
            f"import pathlib; open({str(self.log)!r},'w').write('RAN\\n')",
        )
        time.sleep(0.1)
        p1.send_signal(signal.SIGKILL)
        p1.wait(timeout=5)
        if p1.stdout:
            p1.stdout.close()
        if p1.stderr:
            p1.stderr.close()
        out, err = p2.communicate(timeout=5)
        self.assertEqual(p2.returncode, 0, msg=err + out)
        self.assertEqual(self.log.read_text().strip(), "RAN")

    def test_wall_clock_jump_does_not_evict_live_holder(self) -> None:
        p1 = self._spawn("exclusive", "long-live", "import time; time.sleep(0.4)")
        deadline = time.monotonic() + 5.0
        hjsons = []
        while not hjsons:
            hjsons = list((self.qdir / "holders").glob("*.json"))
            self.assertLess(time.monotonic(), deadline)
            time.sleep(0.02)
        # Backdate created_wall_iso by 24h; live flock must still protect holder.
        data = json.loads(hjsons[0].read_text())
        data["created_wall_iso"] = "2020-01-01T00:00:00+0000"
        hjsons[0].write_text(json.dumps(data))

        p2 = self._spawn(
            "exclusive",
            "after-live",
            f"import pathlib; open({str(self.log)!r},'a').write('AFTER\\n')",
        )
        time.sleep(0.15)
        # p2 must still be waiting while p1 is alive.
        self.assertIsNone(p2.poll())
        self.assertFalse(self.log.exists())
        p1.communicate(timeout=5)
        out, err = p2.communicate(timeout=5)
        self.assertEqual(p2.returncode, 0, msg=err + out)
        self.assertEqual(self.log.read_text().strip(), "AFTER")

    def test_child_does_not_inherit_lock_fds(self) -> None:
        code = (
            "import os, pathlib; "
            f"q={str(self.qdir)!r}; "
            "bad=[fd for fd in os.listdir('/proc/self/fd') "
            "if q in os.path.realpath(f'/proc/self/fd/{fd}')]; "
            f"open({str(self.log)!r},'w').write(','.join(bad) if bad else 'CLEAN')"
        )
        p = self._spawn("exclusive", "fd-check", code)
        out, err = p.communicate(timeout=5)
        self.assertEqual(p.returncode, 0, msg=err + out)
        self.assertEqual(self.log.read_text().strip(), "CLEAN")

    def test_cr_busy_file_blocks_without_deleting(self) -> None:
        cr_file = self.crdir / "BOX-BUSY-CODE-REVIEW-test.txt"
        cr_file.write_text(f"owner=CR\npid={os.getpid()}\n")
        p = self._spawn(
            "exclusive",
            "after-cr",
            f"import pathlib; open({str(self.log)!r},'w').write('CR_DONE\\n')",
            no_cr=False,
        )
        time.sleep(0.2)
        self.assertIsNone(p.poll())
        self.assertTrue(cr_file.exists(), "uit_queue.py must NEVER delete CR busy files")
        self.assertFalse(self.log.exists())
        cr_file.unlink()
        out, err = p.communicate(timeout=5)
        self.assertEqual(p.returncode, 0, msg=err + out)
        self.assertEqual(self.log.read_text().strip(), "CR_DONE")


if __name__ == "__main__":
    unittest.main()
