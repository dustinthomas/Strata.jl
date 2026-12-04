#!/usr/bin/env python3
"""uit_queue.py — Fair FIFO, two-class, VM-pause-proof lock & queue manager for Linux UIT.

Zero wall-clock timeouts or lease expirations:
- Ordering uses a monotonic integer sequence counter (seq.txt).
- Liveness uses kernel flock(2) on per-ticket and per-holder .lock files, which
  the kernel releases automatically on exit/SIGKILL/OOM and NEVER releases during
  hypervisor/VMM pauses.
- Every lock FD is marked non-inheritable (FD_CLOEXEC) and child processes are
  spawned with close_fds=True so Julia/worker children never hold queue FDs.
"""

from __future__ import annotations

import argparse
import fcntl
import json
import os
import pathlib
import re
import signal
import subprocess
import sys
import threading
import time
from typing import Any


DEFAULT_QUEUE_DIR = "/workspace/reviews/.uit-queue"
DEFAULT_CR_DIR = "/workspace/strata-stress"


def _open_cloexec(path: pathlib.Path, flags: int = os.O_CREAT | os.O_RDWR, mode: int = 0o666) -> int:
    fd = os.open(str(path), flags | getattr(os, "O_CLOEXEC", 0), mode)
    os.set_inheritable(fd, False)
    return fd


def _try_flock_ex_nb(path: pathlib.Path) -> int | None:
    """Return an open CLOEXEC fd holding LOCK_EX if nobody else holds it; else None."""
    try:
        fd = _open_cloexec(path, os.O_CREAT | os.O_RDWR)
    except OSError:
        return None
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        return fd
    except BlockingIOError:
        os.close(fd)
        return None
    except OSError:
        os.close(fd)
        return None


def _read_proc_starttime(pid: int) -> int | None:
    """Return field 22 (starttime in clock ticks) from /proc/<pid>/stat, or None."""
    try:
        raw = pathlib.Path(f"/proc/{pid}/stat").read_text(errors="replace")
    except OSError:
        return None
    idx = raw.rfind(") ")
    if idx < 0:
        return None
    rest = raw[idx + 2 :].split()
    if len(rest) < 20:
        return None
    try:
        return int(rest[19])
    except ValueError:
        return None


def _read_json(path: pathlib.Path) -> dict[str, Any]:
    try:
        return json.loads(path.read_text(errors="replace"))
    except (OSError, json.JSONDecodeError):
        return {}


def _atomic_write_text(path: pathlib.Path, content: str) -> None:
    tmp = path.with_name(f".{path.name}.tmp.{os.getpid()}")
    fd = _open_cloexec(tmp, os.O_CREAT | os.O_WRONLY | os.O_TRUNC)
    try:
        os.write(fd, content.encode("utf-8"))
        os.fsync(fd)
    finally:
        os.close(fd)
    os.replace(tmp, path)


def _ensure_queue_dirs(qdir: pathlib.Path) -> tuple[pathlib.Path, pathlib.Path]:
    tdir = qdir / "tickets"
    hdir = qdir / "holders"
    tdir.mkdir(parents=True, exist_ok=True)
    hdir.mkdir(parents=True, exist_ok=True)
    return tdir, hdir


def _with_meta_lock(qdir: pathlib.Path, fn):
    _ensure_queue_dirs(qdir)
    mfd = _open_cloexec(qdir / "meta.lock")
    try:
        fcntl.flock(mfd, fcntl.LOCK_EX)
        return fn()
    finally:
        try:
            fcntl.flock(mfd, fcntl.LOCK_UN)
        finally:
            os.close(mfd)


def _next_seq(qdir: pathlib.Path) -> int:
    seq_file = qdir / "seq.txt"
    cur = 0
    if seq_file.exists():
        try:
            cur = int(seq_file.read_text().strip() or "0")
        except ValueError:
            cur = 0
    nxt = cur + 1
    _atomic_write_text(seq_file, f"{nxt:06d}\n")
    return nxt


def _reap_dead_entries(directory: pathlib.Path) -> list[dict[str, Any]]:
    """Scan .lock/.json pairs; unlink dead entries whose flock can be acquired."""
    live: list[dict[str, Any]] = []
    for lock_path in sorted(directory.glob("*.lock")):
        probe_fd = _try_flock_ex_nb(lock_path)
        json_path = lock_path.with_suffix(".json")
        if probe_fd is not None:
            try:
                lock_path.unlink(missing_ok=True)
                json_path.unlink(missing_ok=True)
            finally:
                try:
                    fcntl.flock(probe_fd, fcntl.LOCK_UN)
                finally:
                    os.close(probe_fd)
            continue
        meta = _read_json(json_path)
        if not meta:
            meta = {"slot": lock_path.stem}
        live.append(meta)
    return live


def _cr_live(cr_dir: pathlib.Path | None, check_procs: bool) -> str | None:
    """Return reason string if Code Review holds the box; never modifies CR files."""
    if cr_dir is None:
        return None
    for f in sorted(cr_dir.glob("BOX-BUSY-CODE-REVIEW-*.txt")):
        try:
            txt = f.read_text(errors="replace")
        except OSError:
            continue
        m = re.search(r"^pid=(\d+)", txt, re.M)
        if m:
            pid = int(m.group(1))
            try:
                os.kill(pid, 0)
                return f"live CR busy file {f.name} (pid={pid})"
            except ProcessLookupError:
                continue
            except PermissionError:
                return f"live CR busy file {f.name} (pid={pid})"
    if check_procs:
        try:
            out = subprocess.check_output(
                ["pgrep", "-af", r"/home/box/\.local/bin/julia|/home/box/julia/"],
                text=True,
                stderr=subprocess.DEVNULL,
            )
            for ln in out.splitlines():
                if re.search(r"/workspace/rev[0-9]+", ln):
                    return f"live CR julia process: {ln[:120]}"
        except (subprocess.CalledProcessError, FileNotFoundError):
            pass
    return None


def _update_busy_file(busy_file: pathlib.Path | None, holders: list[dict[str, Any]]) -> None:
    if busy_file is None:
        return
    if not holders:
        busy_file.unlink(missing_ok=True)
        return
    primary = sorted(holders, key=lambda h: int(h.get("seq", 0)))[0]
    lines = [
        f"owner=UI tester (uit_queue holders={len(holders)})",
        f"start={primary.get('created_wall_iso', 'unknown')}",
        f"pid={primary.get('pid', '')}",
        f"cmd={primary.get('tag', '')}",
    ]
    for h in sorted(holders, key=lambda x: int(x.get("seq", 0))):
        lines.append(
            f"holder={h.get('slot','?')} seq={h.get('seq','?')} "
            f"class={h.get('lock_class','?')} pid={h.get('pid','?')} tag={h.get('tag','')}"
        )
    _atomic_write_text(busy_file, "\n".join(lines) + "\n")


def _can_acquire(
    lock_class: str,
    my_seq: int,
    max_shared: int,
    live_holders: list[dict[str, Any]],
    live_tickets: list[dict[str, Any]],
) -> tuple[bool, str | None]:
    if lock_class == "exclusive":
        if live_holders:
            return False, None
        seqs = [int(t.get("seq", 10**9)) for t in live_tickets]
        if seqs and min(seqs) < my_seq:
            return False, None
        return True, "exclusive"

    # shared
    if any(h.get("lock_class") == "exclusive" for h in live_holders):
        return False, None
    if len(live_holders) >= max_shared:
        return False, None
    # Phase-fair barrier: never let a later shared ticket jump an earlier exclusive ticket.
    for t in live_tickets:
        if t.get("lock_class") == "exclusive" and int(t.get("seq", 10**9)) < my_seq:
            return False, None
    used = {h.get("slot") for h in live_holders}
    for i in range(1, max_shared + 1):
        cand = f"shared-{i}"
        if cand not in used:
            return True, cand
    return False, None


def cmd_status(args: argparse.Namespace) -> int:
    qdir = pathlib.Path(args.queue_dir)
    tdir, hdir = _ensure_queue_dirs(qdir)

    def _snap():
        holders = sorted(_reap_dead_entries(hdir), key=lambda x: int(x.get("seq", 0)))
        tickets = sorted(_reap_dead_entries(tdir), key=lambda x: int(x.get("seq", 0)))
        return {"holders": holders, "tickets": tickets}

    snap = _with_meta_lock(qdir, _snap)
    if args.json:
        print(json.dumps(snap, indent=2, sort_keys=True))
    else:
        print(f"Active holders ({len(snap['holders'])}):")
        for h in snap["holders"]:
            print(
                f"  slot={h.get('slot')} seq={h.get('seq')} class={h.get('lock_class')} "
                f"pid={h.get('pid')} tag={h.get('tag')} start={h.get('created_wall_iso')}"
            )
        print(f"Queued tickets ({len(snap['tickets'])}):")
        for t in snap["tickets"]:
            print(
                f"  seq={t.get('seq')} class={t.get('lock_class')} "
                f"pid={t.get('pid')} tag={t.get('tag')} queued={t.get('created_wall_iso')}"
            )
    return 0


def cmd_run(args: argparse.Namespace) -> int:
    cmd = list(args.cmd)
    if cmd and cmd[0] == "--":
        cmd = cmd[1:]
    if not cmd:
        print("uit_queue.py: missing command after --", file=sys.stderr)
        return 2

    qdir = pathlib.Path(args.queue_dir)
    tdir, hdir = _ensure_queue_dirs(qdir)
    cr_dir = None if args.no_cr_check else pathlib.Path(args.cr_dir)
    busy_file = pathlib.Path(args.busy_file) if args.busy_file else None
    legacy_lock = pathlib.Path(args.legacy_lock) if args.legacy_lock else None

    mypid = os.getpid()
    starttime = _read_proc_starttime(mypid)
    wall_iso = time.strftime("%Y-%m-%dT%H:%M:%S%z", time.localtime())

    # 1. Enqueue ticket under meta.lock and hold ticket .lock FD.
    ticket_fd: int | None = None
    ticket_lock_path: pathlib.Path | None = None
    ticket_json_path: pathlib.Path | None = None

    def _enqueue() -> int:
        nonlocal ticket_fd, ticket_lock_path, ticket_json_path
        seq = _next_seq(qdir)
        stem = f"{seq:06d}-{mypid}"
        ticket_lock_path = tdir / f"{stem}.lock"
        ticket_json_path = tdir / f"{stem}.json"
        ticket_fd = _open_cloexec(ticket_lock_path)
        fcntl.flock(ticket_fd, fcntl.LOCK_EX)
        meta = {
            "seq": seq,
            "pid": mypid,
            "proc_starttime": starttime,
            "lock_class": args.lock_class,
            "tag": args.tag,
            "created_mono_s": round(time.monotonic(), 3),
            "created_wall_iso": wall_iso,
        }
        _atomic_write_text(ticket_json_path, json.dumps(meta, sort_keys=True) + "\n")
        return seq

    my_seq = _with_meta_lock(qdir, _enqueue)
    holder_fd: int | None = None
    holder_lock_path: pathlib.Path | None = None
    holder_json_path: pathlib.Path | None = None
    legacy_fd: int | None = None
    stop_hb = threading.Event()
    child_proc: subprocess.Popen[bytes] | None = None

    def _cleanup_all() -> None:
        stop_hb.set()
        if legacy_fd is not None:
            try:
                fcntl.flock(legacy_fd, fcntl.LOCK_UN)
            finally:
                os.close(legacy_fd)
        if ticket_fd is not None:
            def _drop_ticket():
                if ticket_lock_path:
                    ticket_lock_path.unlink(missing_ok=True)
                if ticket_json_path:
                    ticket_json_path.unlink(missing_ok=True)
            try:
                _with_meta_lock(qdir, _drop_ticket)
            finally:
                try:
                    fcntl.flock(ticket_fd, fcntl.LOCK_UN)
                finally:
                    os.close(ticket_fd)
        if holder_fd is not None:
            def _drop_holder():
                if holder_lock_path:
                    holder_lock_path.unlink(missing_ok=True)
                if holder_json_path:
                    holder_json_path.unlink(missing_ok=True)
                live_h = _reap_dead_entries(hdir)
                _update_busy_file(busy_file, live_h)
            try:
                _with_meta_lock(qdir, _drop_holder)
            finally:
                try:
                    fcntl.flock(holder_fd, fcntl.LOCK_UN)
                finally:
                    os.close(holder_fd)

    def _on_signal(signum: int, _frame: Any) -> None:
        if child_proc is not None and child_proc.poll() is None:
            try:
                child_proc.send_signal(signum)
            except OSError:
                pass
        raise SystemExit(128 + signum)

    signal.signal(signal.SIGTERM, _on_signal)
    signal.signal(signal.SIGINT, _on_signal)

    try:
        # 2. Wait for turn in strict FIFO + two-class order (NO wall-clock timeouts).
        while True:
            cr_reason = _cr_live(cr_dir, args.cr_proc_check)
            if cr_reason is None:
                def _try_promote() -> str | None:
                    nonlocal holder_fd, holder_lock_path, holder_json_path, ticket_fd
                    live_h = _reap_dead_entries(hdir)
                    live_t = _reap_dead_entries(tdir)
                    ok, slot = _can_acquire(args.lock_class, my_seq, args.max_shared, live_h, live_t)
                    if not ok or slot is None:
                        return None
                    hlock = hdir / f"{slot}.lock"
                    hjson = hdir / f"{slot}.json"
                    hfd = _open_cloexec(hlock)
                    try:
                        fcntl.flock(hfd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                    except OSError:
                        os.close(hfd)
                        return None
                    hmeta = {
                        "slot": slot,
                        "seq": my_seq,
                        "pid": mypid,
                        "proc_starttime": starttime,
                        "lock_class": args.lock_class,
                        "tag": args.tag,
                        "created_mono_s": round(time.monotonic(), 3),
                        "heartbeat_mono_s": round(time.monotonic(), 3),
                        "created_wall_iso": wall_iso,
                    }
                    _atomic_write_text(hjson, json.dumps(hmeta, sort_keys=True) + "\n")
                    holder_fd = hfd
                    holder_lock_path = hlock
                    holder_json_path = hjson
                    # Release ticket now that holder slot is locked.
                    if ticket_lock_path:
                        ticket_lock_path.unlink(missing_ok=True)
                    if ticket_json_path:
                        ticket_json_path.unlink(missing_ok=True)
                    if ticket_fd is not None:
                        try:
                            fcntl.flock(ticket_fd, fcntl.LOCK_UN)
                        finally:
                            os.close(ticket_fd)
                            ticket_fd = None
                    _update_busy_file(busy_file, live_h + [hmeta])
                    return slot

                acquired_slot = _with_meta_lock(qdir, _try_promote)
                if acquired_slot is not None:
                    break
            time.sleep(args.poll_s)

        # 3. Optional legacy .heavy.lock bridge for exclusive class during rollout.
        if legacy_lock is not None and args.lock_class == "exclusive":
            legacy_lock.parent.mkdir(parents=True, exist_ok=True)
            legacy_fd = _open_cloexec(legacy_lock)
            fcntl.flock(legacy_fd, fcntl.LOCK_EX)

        # 4. Diagnostic monotonic heartbeat (never used for eviction).
        if args.heartbeat_s > 0 and holder_json_path is not None:
            def _hb_loop() -> None:
                while not stop_hb.wait(args.heartbeat_s):
                    try:
                        data = _read_json(holder_json_path)
                        if data:
                            data["heartbeat_mono_s"] = round(time.monotonic(), 3)
                            _atomic_write_text(holder_json_path, json.dumps(data, sort_keys=True) + "\n")
                    except OSError:
                        pass

            t = threading.Thread(target=_hb_loop, daemon=True)
            t.start()

        # 5. Execute child with close_fds=True so no queue/lock FD leaks.
        child_proc = subprocess.Popen(cmd, close_fds=True)
        return child_proc.wait()
    finally:
        _cleanup_all()


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(prog="uit_queue.py")
    sub = ap.add_subparsers(dest="subcmd", required=True)

    ap_run = sub.add_parser("run", help="Acquire FIFO/two-class lock and run command")
    ap_run.add_argument("--class", dest="lock_class", choices=("shared", "exclusive"), required=True)
    ap_run.add_argument("--tag", required=True)
    ap_run.add_argument("--queue-dir", default=DEFAULT_QUEUE_DIR)
    ap_run.add_argument("--max-shared", type=int, default=2)
    ap_run.add_argument("--poll-s", type=float, default=1.0)
    ap_run.add_argument("--heartbeat-s", type=float, default=30.0)
    ap_run.add_argument("--cr-dir", default=DEFAULT_CR_DIR)
    ap_run.add_argument("--no-cr-check", action="store_true")
    ap_run.add_argument("--cr-proc-check", action="store_true")
    ap_run.add_argument("--busy-file", default=None)
    ap_run.add_argument("--legacy-lock", default=None)
    ap_run.add_argument("cmd", nargs=argparse.REMAINDER)

    ap_st = sub.add_parser("status", help="Show live holders and FIFO queue")
    ap_st.add_argument("--queue-dir", default=DEFAULT_QUEUE_DIR)
    ap_st.add_argument("--json", action="store_true")

    args = ap.parse_args(argv)
    if args.subcmd == "run":
        return cmd_run(args)
    return cmd_status(args)


if __name__ == "__main__":
    sys.exit(main())
