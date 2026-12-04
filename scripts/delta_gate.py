#!/usr/bin/env python3
"""delta_gate.py — Provably sound verified delta gate & carry-over planner for Strata.jl.

Soundness invariants (fail-closed):
1. A non-test gate step (docs, run-app, e2e-ui, trim, shm-lab-trim, apps-10, sims, crap)
   may be carried over ONLY IF the previous gate recorded PASS for that step AND every
   file in that step's exact dependency closure is SHA-256 byte-identical.
2. A mutant's kill (CARRIED_KILLED) may be carried over ONLY IF:
   (a) its previous status is confirmed KILLED solely by "Test Failed" assert(s)
       (NEVER ERRKILL / Error During Test, TIMEOUT, SURVIVED, MISSING, or unconfirmed SUSPECT),
   (b) every file in its tested source closure (Project.toml, all src/**, target_file,
       and all examples/** when target_file is under examples/) is SHA-256 byte-identical,
   (c) test/Project.toml and EVERY killing test file in its kill record (non-empty) are
       SHA-256 byte-identical, and
   (d) if --prev-mutants-dir and --curr-mutants-dir are supplied, the mutated file bytes
       for that mutant ID are SHA-256 byte-identical.
3. Missing/malformed metadata or empty killing_test_files always fails closed -> RUN.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import pathlib
import re
import sys
from typing import Any, Callable


ANSI_RE = re.compile(r"\x1b\[[0-9;]*[A-Za-z]")
TEST_FAILED_RE = re.compile(r"Test Failed at \S*?((?:test|examples|src)/[^\s:]+\.jl):(\d+)")


def _strip_ansi(s: str) -> str:
    return ANSI_RE.sub("", s)


def _sha256_file(path: pathlib.Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def snapshot_tree(root: pathlib.Path) -> dict[str, str]:
    """Return {rel_posix_path: sha256_hex} for all source/test/doc/script files."""
    snap: dict[str, str] = {}
    root = root.resolve()
    for p in sorted(root.rglob("*")):
        if not p.is_file():
            continue
        rel = p.relative_to(root).as_posix()
        if rel.startswith((".git/", "build/", "__pycache__/")) or "/__pycache__/" in rel:
            continue
        if rel.endswith(".cov"):
            continue
        if rel == "examples/shm_worker_env/Manifest.toml":
            continue
        snap[rel] = _sha256_file(p)
    return snap


def tree_digest(snap: dict[str, str]) -> str:
    h = hashlib.sha256()
    for rel in sorted(snap):
        h.update(f"{rel}\t{snap[rel]}\n".encode("utf-8"))
    return h.hexdigest()


def closure_identical(
    prev_snap: dict[str, str],
    curr_snap: dict[str, str],
    pred: Callable[[str], bool],
) -> tuple[bool, list[str]]:
    """Return (is_identical, changed_or_added_or_removed_paths) for files matching pred."""
    prev_sub = {k: v for k, v in prev_snap.items() if pred(k)}
    curr_sub = {k: v for k, v in curr_snap.items() if pred(k)}
    if prev_sub == curr_sub:
        return True, []
    diff = sorted(
        k
        for k in (set(prev_sub) | set(curr_sub))
        if prev_sub.get(k) != curr_sub.get(k)
    )
    return False, diff


def _match_any(paths_or_prefixes: tuple[str, ...]) -> Callable[[str], bool]:
    exact = {x for x in paths_or_prefixes if not x.endswith("/")}
    prefixes = tuple(x for x in paths_or_prefixes if x.endswith("/"))

    def _pred(rel: str) -> bool:
        return rel in exact or rel.startswith(prefixes)

    return _pred


STEP_CLOSURES: dict[str, Callable[[str], bool]] = {
    "docs": _match_any(("Project.toml", "run.sh", "run.ps1", "docs/", "src/", "examples/")),
    "run-app": _match_any(
        ("Project.toml", "run.sh", "run.ps1", "src/", "examples/demo.jl", "test/visual_regression.jl", "test/goldens/")
    ),
    "e2e-ui": _match_any(("Project.toml", "run.sh", "run.ps1", "src/", "scripts/e2e_ui_replay.jl")),
    "trim": _match_any(
        (
            "Project.toml",
            "run.sh",
            "run.ps1",
            "src/",
            "examples/demo.jl",
            "scripts/build_trimmed.jl",
            "scripts/build_dark_mode_probe.jl",
            "scripts/build_png_probe_trimmed.jl",
            "scripts/trim_build_helper.jl",
        )
    ),
    "shm-lab-trim": _match_any(
        (
            "Project.toml",
            "run.sh",
            "run.ps1",
            "src/",
            "examples/shm_workbench.jl",
            "examples/shm_workbench/",
            "examples/shm_worker.jl",
            "scripts/build_shm_trimmed.jl",
            "scripts/trim_build_helper.jl",
        )
    ),
    "apps-10": _match_any(("Project.toml", "run.sh", "run.ps1", "src/", "examples/")),
    "sims": _match_any(
        (
            "Project.toml",
            "run.sh",
            "run.ps1",
            "src/",
            "examples/shm_workbench.jl",
            "examples/shm_workbench/",
            "examples/shm_worker.jl",
            "examples/shm_worker_env/Project.toml",
            "scripts/build_shm_trimmed.jl",
            "scripts/trim_build_helper.jl",
        )
    ),
    "crap": _match_any(("Project.toml", "run.sh", "run.ps1", "src/", "test/", "scripts/crap_score.jl", "scripts/trim_build_helper.jl")),
    "pkgtest": _match_any(("Project.toml", "test/Project.toml", "src/", "examples/", "test/", "scripts/")),
}


def _parse_classify_tsv(path: pathlib.Path) -> dict[str, tuple[str, list[str]]]:
    out: dict[str, tuple[str, list[str]]] = {}
    if not path.exists():
        return out
    for ln in path.read_text(errors="replace").splitlines():
        q = ln.split("\t")
        if len(q) >= 2 and q[0].strip():
            out[q[0].strip()] = (q[1].strip(), q)
    return out


def _extract_killing_test_files(log_paths: list[pathlib.Path]) -> list[str]:
    files: set[str] = set()
    for lp in log_paths:
        if not lp.exists():
            continue
        txt = _strip_ansi(lp.read_text(errors="replace"))
        for m in TEST_FAILED_RE.finditer(txt):
            files.add(m.group(1))
    return sorted(files)


def _read_meta_rc(meta_path: pathlib.Path) -> str | None:
    if not meta_path.exists():
        return None
    for ln in meta_path.read_text(errors="replace").splitlines():
        if ln.startswith("rc="):
            return ln.split("=", 1)[1].strip()
    return None


def extract_uit_results(gate_dir: pathlib.Path) -> dict[str, Any]:
    """Extract normalized step statuses & Test-Failed-only mutant kill records from a UIT gate dir."""
    gate_dir = gate_dir.resolve()
    logs = gate_dir / "logs"
    notes = gate_dir / "notes"

    head_sha = (notes / "HEAD_SHA").read_text().strip() if (notes / "HEAD_SHA").exists() else ""
    tree_sha = (notes / "tree-sha.txt").read_text().strip() if (notes / "tree-sha.txt").exists() else ""

    steps: dict[str, str] = {}
    for step_name in STEP_CLOSURES:
        if step_name == "apps-10":
            rcs = [_read_meta_rc(p) for p in sorted(logs.glob("app-*.meta"))]
            steps[step_name] = "PASS" if (rcs and all(rc == "0" for rc in rcs)) else "MISSING"
        elif step_name == "sims":
            env_rc = _read_meta_rc(logs / "sims-env-as-shipped.meta")
            sim_rcs = [_read_meta_rc(logs / f"{s}.meta") for s in ("sim-wave", "sim-lorenz", "sim-gs", "sim-spectrum")]
            if env_rc == "0" and all(rc == "0" for rc in sim_rcs):
                steps[step_name] = "PASS"
            elif env_rc is None and all(rc is None for rc in sim_rcs):
                steps[step_name] = "MISSING"
            else:
                steps[step_name] = "FAIL"
        else:
            meta_name = "runsh-test" if step_name == "run-test" else step_name
            rc = _read_meta_rc(logs / f"{meta_name}.meta")
            if rc is None:
                steps[step_name] = "MISSING"
            elif rc == "0":
                steps[step_name] = "PASS"
            else:
                steps[step_name] = "FAIL"

    c1 = _parse_classify_tsv(logs / "classify.tsv")
    c2 = _parse_classify_tsv(logs / "classify2.tsv")
    reasons: dict[str, str] = {}
    if (logs / "rerun-reason.tsv").exists():
        for ln in (logs / "rerun-reason.tsv").read_text(errors="replace").splitlines():
            a, _, b = ln.partition("\t")
            if a.strip():
                reasons[a.strip()] = b.strip()

    mutants: dict[str, Any] = {}
    list_tsv = gate_dir / "mutants/list.tsv"
    rows: list[list[str]] = []
    if list_tsv.exists():
        rows = [l.split("\t") for l in list_tsv.read_text(errors="replace").splitlines() if l.strip()]
    else:
        rows = [[mid, "req", "1", "", "", ""] for mid in sorted(c1)]

    for q in rows:
        mid = q[0].strip()
        kind = q[1].strip() if len(q) > 1 else "req"
        rounds = q[2].strip() if len(q) > 2 else "1"
        st1 = c1[mid][0] if mid in c1 else "MISSING"
        st2 = c2[mid][0] if mid in c2 else None
        reason = reasons.get(mid, "")

        # Strictly require Test Failed kills only (never ERRKILL/TIMEOUT/SURVIVED/MISSING).
        if mid in reasons or st2 is not None or rounds == "2":
            if reason.startswith("SUSPECT"):
                confirmed = st2 == "KILLED"
                relevant_logs = [logs / "mut2" / f"{mid}.log"]
            else:
                confirmed = st1 == "KILLED" and st2 == "KILLED"
                relevant_logs = [logs / "mut" / f"{mid}.log", logs / "mut2" / f"{mid}.log"]
        else:
            confirmed = st1 == "KILLED"
            relevant_logs = [logs / "mut" / f"{mid}.log"]

        tgt_file_p = gate_dir / "mutants/files" / mid / "TARGET"
        target_file = tgt_file_p.read_text(errors="replace").strip() if tgt_file_p.exists() else ""
        killing_files = _extract_killing_test_files(relevant_logs) if confirmed else []

        mutants[mid] = {
            "kind": kind,
            "rounds": rounds,
            "pass1": st1,
            "pass2": st2,
            "confirmed_killed": bool(confirmed),
            "target_file": target_file,
            "killing_test_files": killing_files,
        }

    return {
        "gate_dir": str(gate_dir),
        "head_sha": head_sha,
        "tree_sha": tree_sha,
        "steps": steps,
        "mutants": mutants,
    }


def _mutant_source_closure(target_file: str) -> Callable[[str], bool]:
    def _pred(rel: str) -> bool:
        if rel == "Project.toml" or rel.startswith("src/"):
            return True
        if target_file and rel == target_file:
            return True
        if target_file.startswith("examples/") and rel.startswith("examples/"):
            return True
        return False

    return _pred


def _mutant_files_identical(
    mid: str,
    target_file: str,
    prev_mdir: pathlib.Path | None,
    curr_mdir: pathlib.Path | None,
) -> tuple[bool, str]:
    if prev_mdir is None or curr_mdir is None:
        return True, ""
    if not target_file:
        return False, "missing TARGET for mutant file comparison"
    base = pathlib.Path(target_file).name
    p1 = prev_mdir / mid / base
    p2 = curr_mdir / mid / base
    if not p1.exists() or not p2.exists():
        return False, f"missing mutant artifact {base}"
    if _sha256_file(p1) != _sha256_file(p2):
        return False, f"mutated {base} bytes changed"
    return True, ""


def plan_delta_gate(
    prev_tree: pathlib.Path,
    curr_tree: pathlib.Path,
    prev_results: dict[str, Any],
    mutants_rows: list[list[str]] | None = None,
    prev_mutants_dir: pathlib.Path | None = None,
    curr_mutants_dir: pathlib.Path | None = None,
) -> dict[str, Any]:
    prev_snap = snapshot_tree(prev_tree)
    curr_snap = snapshot_tree(curr_tree)
    changed_files = sorted(
        k for k in (set(prev_snap) | set(curr_snap)) if prev_snap.get(k) != curr_snap.get(k)
    )

    prev_steps = prev_results.get("steps", {})
    step_decisions: dict[str, dict[str, Any]] = {}
    for step_name, pred in STEP_CLOSURES.items():
        prev_st = prev_steps.get(step_name, "MISSING")
        ok_closure, diffs = closure_identical(prev_snap, curr_snap, pred)
        if prev_st == "PASS" and ok_closure:
            step_decisions[step_name] = {"action": "CARRY", "reason": "prev PASS and closure byte-identical"}
        elif prev_st != "PASS":
            step_decisions[step_name] = {"action": "RUN", "reason": f"prev status={prev_st}"}
        else:
            step_decisions[step_name] = {"action": "RUN", "reason": f"closure changed: {diffs[:5]}"}

    prev_mutants = prev_results.get("mutants", {})
    if mutants_rows is None:
        mutants_rows = [[mid] for mid in sorted(prev_mutants)]

    mutant_decisions: dict[str, dict[str, Any]] = {}
    for q in mutants_rows:
        mid = q[0].strip()
        pm = prev_mutants.get(mid)
        if not pm:
            mutant_decisions[mid] = {"action": "RUN", "reason": "no previous mutant record"}
            continue
        if not pm.get("confirmed_killed"):
            mutant_decisions[mid] = {
                "action": "RUN",
                "reason": f"not confirmed killed by Test Failed (pass1={pm.get('pass1')}, pass2={pm.get('pass2')})",
            }
            continue
        target_file = pm.get("target_file", "")
        killing_files = pm.get("killing_test_files") or []
        if not target_file:
            mutant_decisions[mid] = {"action": "RUN", "reason": "unknown target_file (fail-closed)"}
            continue
        if not killing_files:
            mutant_decisions[mid] = {"action": "RUN", "reason": "empty killing_test_files (fail-closed)"}
            continue

        src_ok, src_diffs = closure_identical(prev_snap, curr_snap, _mutant_source_closure(target_file))
        if not src_ok:
            mutant_decisions[mid] = {"action": "RUN", "reason": f"source closure changed: {src_diffs[:5]}"}
            continue

        test_closure = tuple(["test/Project.toml", *killing_files])
        tst_ok, tst_diffs = closure_identical(prev_snap, curr_snap, _match_any(test_closure))
        if not tst_ok:
            mutant_decisions[mid] = {"action": "RUN", "reason": f"killing test file changed: {tst_diffs[:5]}"}
            continue

        mut_ok, mut_reason = _mutant_files_identical(mid, target_file, prev_mutants_dir, curr_mutants_dir)
        if not mut_ok:
            mutant_decisions[mid] = {"action": "RUN", "reason": mut_reason}
            continue

        mutant_decisions[mid] = {
            "action": "CARRIED_KILLED",
            "reason": "confirmed Test Failed kill; source and killing test files byte-identical",
            "target_file": target_file,
            "killing_test_files": killing_files,
            "source_sha256": curr_snap.get(target_file, ""),
        }

    carried_steps = sorted(k for k, v in step_decisions.items() if v["action"] == "CARRY")
    carried_muts = sum(1 for v in mutant_decisions.values() if v["action"] == "CARRIED_KILLED")
    run_muts = sum(1 for v in mutant_decisions.values() if v["action"] == "RUN")

    return {
        "prev_head_sha": prev_results.get("head_sha", ""),
        "prev_tree_sha256": tree_digest(prev_snap),
        "curr_tree_sha256": tree_digest(curr_snap),
        "changed_files": changed_files,
        "steps": step_decisions,
        "mutants": mutant_decisions,
        "summary": {
            "carried_steps": carried_steps,
            "carried_mutants": carried_muts,
            "run_mutants": run_muts,
        },
    }


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(prog="delta_gate.py")
    sub = ap.add_subparsers(dest="subcmd", required=True)

    ap_ext = sub.add_parser("extract-uit", help="Extract verified Test-Failed-only results from a UIT gate dir")
    ap_ext.add_argument("--gate-dir", required=True)
    ap_ext.add_argument("--out-json", required=True)

    ap_pl = sub.add_parser("plan", help="Plan byte-identity carry-over and delta mutants")
    ap_pl.add_argument("--prev-tree", required=True)
    ap_pl.add_argument("--curr-tree", required=True)
    ap_pl.add_argument("--prev-results", required=True)
    ap_pl.add_argument("--mutants-tsv", default=None)
    ap_pl.add_argument("--prev-mutants-dir", default=None)
    ap_pl.add_argument("--curr-mutants-dir", default=None)
    ap_pl.add_argument("--out-json", required=True)
    ap_pl.add_argument("--out-carry-txt", default=None)
    ap_pl.add_argument("--out-run-mutants", default=None)
    ap_pl.add_argument("--out-carried-mutants", default=None)

    args = ap.parse_args(argv)
    if args.subcmd == "extract-uit":
        res = extract_uit_results(pathlib.Path(args.gate_dir))
        out = pathlib.Path(args.out_json)
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_text(json.dumps(res, indent=2, sort_keys=True) + "\n")
        return 0

    prev_results = json.loads(pathlib.Path(args.prev_results).read_text())
    mrows: list[list[str]] | None = None
    if args.mutants_tsv:
        mrows = [
            l.split("\t")
            for l in pathlib.Path(args.mutants_tsv).read_text(errors="replace").splitlines()
            if l.strip()
        ]
    plan = plan_delta_gate(
        pathlib.Path(args.prev_tree),
        pathlib.Path(args.curr_tree),
        prev_results,
        mutants_rows=mrows,
        prev_mutants_dir=pathlib.Path(args.prev_mutants_dir) if args.prev_mutants_dir else None,
        curr_mutants_dir=pathlib.Path(args.curr_mutants_dir) if args.curr_mutants_dir else None,
    )
    out_json = pathlib.Path(args.out_json)
    out_json.parent.mkdir(parents=True, exist_ok=True)
    out_json.write_text(json.dumps(plan, indent=2, sort_keys=True) + "\n")

    if args.out_carry_txt:
        cs = plan["summary"]["carried_steps"]
        pathlib.Path(args.out_carry_txt).write_text(("\n".join(cs) if cs else "NONE") + "\n")

    if args.out_run_mutants and mrows is not None:
        run_lines = [
            "\t".join(q)
            for q in mrows
            if plan["mutants"].get(q[0].strip(), {}).get("action", "RUN") == "RUN"
        ]
        pathlib.Path(args.out_run_mutants).write_text(("\n".join(run_lines) + "\n") if run_lines else "")

    if args.out_carried_mutants:
        clines = []
        for mid, info in sorted(plan["mutants"].items()):
            if info.get("action") == "CARRIED_KILLED":
                clines.append(
                    "\t".join(
                        [
                            mid,
                            "CARRIED_KILLED",
                            plan["prev_head_sha"],
                            ",".join(info.get("killing_test_files", [])),
                            info.get("source_sha256", ""),
                        ]
                    )
                )
        pathlib.Path(args.out_carried_mutants).write_text(("\n".join(clines) + "\n") if clines else "")
    return 0


if __name__ == "__main__":
    sys.exit(main())
