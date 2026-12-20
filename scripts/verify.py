"""Local Linux verification. Run through ./run.sh check-* from a Strata checkout."""
import argparse
import contextlib
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import signal
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
JULIA = ["julia", "--startup-file=no", "--project=."]
TRIMS = "trim gallery-trim showcase-trim meridian-trim fab-trim starship-trim rga-trim vacuum-trim vtools-trim plife-trim hmi-trim studio-trim shm-lab-trim".split()
EXAMPLES = {
    "rga": ("rga", "rga_viewer"),
    "vacuum": ("vacuum", "vacuum_monitor"),
    "vtools": ("vacuum_tools", "vacuum_tools"),
    "plife": ("particle_life", "particle_life"),
    "hmi": ("process_hmi", "process_hmi"),
    "studio": ("studio_inspector", "studio_inspector"),
    "shm": ("shm_workbench", "shm_workbench"),
}


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT).decode().rstrip("\n")


def snapshot(base):
    head = git("rev-parse", "HEAD")
    changed = set(git("diff", "--no-renames", "--name-only", "-z", base, "--").split("\0"))
    untracked = set(git("ls-files", "--others", "--exclude-standard", "-z").split("\0"))
    untracked -= {"", "HANDOFF.md"}
    digest = hashlib.sha256(subprocess.check_output(["git", "diff", "--binary", "HEAD", "--"], cwd=ROOT))
    for name in sorted(untracked):
        path = ROOT / name
        digest.update(name.encode() + b"\0")
        digest.update(hashlib.sha256(path.read_bytes()).digest())
    return dict(head=head, tree=git("rev-parse", "HEAD^{tree}"), base=base,
                changes=sorted((changed | untracked) - {""}), working_diff=digest.hexdigest(),
                clean=not untracked and not git("status", "--porcelain", "-uno"))


def select(changes):
    """Only narrow development checks for known independent examples and prose."""
    targets = set()
    for path in changes:
        if path.startswith("docs/src/") and path.endswith(".md"):
            targets.add("docs")
            continue
        for name, (directory, entry) in EXAMPLES.items():
            if path.startswith(f"examples/{directory}/") or path in (
                    f"examples/{entry}.jl", f"test/test_{name}_example.jl"):
                targets.update(("example-" + name, "shm-lab-trim" if name == "shm" else name + "-trim"))
                break
        else:
            return None
    return targets or None


def plan(mode, changes, out, jobs, shards):
    tasks = {}

    def add(name, cmd=None, *, env=None, needs=(), slots=1):
        tasks[name] = dict(cmd=cmd or ["./run.sh", name], env=env or {}, needs=list(needs),
                           slots=slots, status="pending", log=name + ".log")

    add("prepush")
    add("scheduler", ["python3", "-B", "test/test_verify.py"])
    if mode == "fast":
        return tasks
    selected = select(changes) if mode == "affected" else None
    if selected is None:
        coverage = []
        for index in range(1, shards + 1):
            name = f"coverage-{index}"
            coverage.append(name)
            expr = 'include("test/runtests.jl")'
            if index == 1:
                expr += '; include("test/visual_regression.jl")'
            add(name, JULIA + ["--pkgimages=no", f"--code-coverage={out}/{name}.info", "-e", expr],
                env={"STRATA_TEST_SHARD": f"{index}/{shards}"})
        add("crap", ["./run.sh", "crap"] + [f"--lcov={out}/{n}.info" for n in coverage], needs=coverage)
        add("test", env={"STRATA_TEST_JOBS": str(jobs)}, slots=jobs)
        add("test-png-bounds")
        add("app")
        add("e2e-ui")
        add("visual-check")
        if mode == "integration":
            for index in range(1, shards + 1):
                add(f"package-{index}", JULIA + ["-e", "using Pkg; Pkg.test()"],
                    env={"STRATA_TEST_SHARD": f"{index}/{shards}"})
    if selected is None or "docs" in selected:
        add("docs")
    for target in TRIMS:
        if selected is None or target in selected:
            add(target)
    for name in EXAMPLES:
        if selected is None or "example-" + name in selected:
            threads = ["-t", "4"] if name in ("vacuum", "plife") else []
            add("example-" + name, JULIA + threads + [f"test/test_{name}_example.jl"],
                slots=4 if threads else 1)
    return tasks


def save(out, report):
    tmp = out / "result.tmp"
    tmp.write_text(json.dumps(report, indent=2) + "\n")
    tmp.replace(out / "result.json")


def metrics(log):
    text = log.read_text(errors="replace")
    timings = re.findall(r"^STRATA_TEST_TIME file=(\S+) seconds=([0-9.eE+-]+)", text, re.M)
    files = {}
    for name, seconds in timings:
        files[name] = max(files.get(name, 0.0), float(seconds))
    return dict(file_seconds=files,
                allocations=[int(n) for n in re.findall(r"max_frame_alloc_bytes=(\d+)", text)],
                summary=[line for line in text.splitlines() if re.search(
                    r"^Union Totals:|max_CRAP=|MiB|^STRATA_WORKER_SUMMARY ", line)])


def schedule(out, report, slots, timeout):
    # Short temporary paths also leave room for Unix socket names.
    with tempfile.TemporaryDirectory(prefix="strata-") as tmp:
        return run_queue(out, report, slots, timeout, Path(tmp))


def run_queue(out, report, slots, timeout, tmp):
    tasks = report["gates"]
    active = {}
    env = {k: v for k, v in os.environ.items() if not k.startswith("STRATA_TEST_")}
    env.pop("STRATA_CRAP_COV_EXPR", None)
    env.update(STRATA_TEST_TIMINGS="1", OPENBLAS_NUM_THREADS="1",
               STRATA_TEST_WORKER_TIMEOUT_S=str(timeout),
               STRATA_TRIM_CARRYOVER="1" if report.get("mode") == "affected" else "0")
    try:
        while True:
            for name, (process, started) in list(active.items()):
                task = tasks[name]
                elapsed = time.monotonic() - started
                if process.poll() is None:
                    if elapsed < timeout:
                        continue
                    with contextlib.suppress(ProcessLookupError):
                        os.killpg(process.pid, signal.SIGKILL)
                    process.wait()
                    task["timeout"] = True
                del active[name]
                ok = process.returncode == 0 and not task.get("timeout")
                if name.startswith("coverage-"):
                    trace = out / (name + ".info")
                    ok = ok and trace.is_file() and "DA:" in trace.read_text()
                measurements = metrics(out / task["log"])
                if name in TRIMS or name == "app":
                    ok = ok and bool(measurements["allocations"]) and not any(measurements["allocations"])
                task.update(status="passed" if ok else "failed", seconds=round(elapsed, 2),
                            exit=process.returncode, metrics=measurements)
                print(name, task["status"], task["seconds"], flush=True)
                save(out, report)

            for name, task in tasks.items():
                if task["status"] != "pending":
                    continue
                dependencies = [tasks[n]["status"] for n in task["needs"]]
                if any(s in ("failed", "blocked") for s in dependencies):
                    task.update(status="blocked")
                    continue
                if any(s != "passed" for s in dependencies):
                    continue
                # Reserve capacity for earlier large jobs to avoid starving the suite.
                if task["slots"] + sum(tasks[n]["slots"] for n in active) > slots:
                    break
                if name in TRIMS and sum(n in TRIMS for n in active) >= 2:
                    continue
                work = tmp / name
                work.mkdir()
                local = dict(env, **task["env"], TMPDIR=str(work), XDG_CACHE_HOME=str(work / "cache"))
                with (out / task["log"]).open("wb") as log:
                    process = subprocess.Popen(task["cmd"], cwd=ROOT, env=local, stdout=log,
                                               stderr=subprocess.STDOUT, start_new_session=True)
                active[name] = (process, time.monotonic())
                task.update(status="running")
                print(name, "started", flush=True)
                save(out, report)
            if not active:
                return all(t["status"] == "passed" for t in tasks.values())
            time.sleep(0.2)
    finally:
        for process, _ in active.values():
            if process.poll() is None:
                with contextlib.suppress(ProcessLookupError):
                    os.killpg(process.pid, signal.SIGKILL)
                process.wait()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=["fast", "affected", "full", "integration"])
    parser.add_argument("--slots", type=int, default=8)
    parser.add_argument("--jobs", type=int, default=4)
    parser.add_argument("--shards", type=int, default=3)
    parser.add_argument("--timeout", type=int, default=1800)
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()
    if not (4 <= args.slots <= 64 and 1 <= args.jobs <= args.slots and 1 <= args.shards <= 8 and args.timeout > 0):
        parser.error("require 4..64 slots, jobs within slots, 1..8 coverage shards and positive timeout")
    base = git("merge-base", "origin/master", "HEAD")
    source = snapshot(base)
    if args.mode == "integration" and not source["clean"]:
        parser.error("integration requires a clean candidate checkout")
    root = ROOT / "build" / "verification"
    if args.dry_run:
        print(*plan(args.mode, source["changes"], root, args.jobs, args.shards), sep="\n")
        return 0
    root.mkdir(parents=True, exist_ok=True)
    with (root / "lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        out = Path(tempfile.mkdtemp(prefix=source["head"][:10] + "-", dir=root))
        print(out, flush=True)
        started = time.monotonic()
        report = dict(source=source, mode=args.mode, status="incomplete", options=vars(args),
                      julia=subprocess.check_output(["julia", "--version"], text=True).strip(),
                      gates=plan(args.mode, source["changes"], out, args.jobs, args.shards))
        save(out, report)
        ok = schedule(out, report, args.slots, args.timeout)
        if snapshot(base) != source:
            print("Source changed during verification", flush=True)
            ok = False
        report.update(status="passed" if ok else "failed", seconds=round(time.monotonic() - started, 2))
        save(out, report)
        print(report["status"], report["seconds"], out / "result.json")
        return 0 if ok else 1


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, signal.default_int_handler)
    raise SystemExit(main())
