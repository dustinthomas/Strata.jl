# Review checklist

Every PR is reviewed against this list before testing. A failed blocking item is a request for changes on the PR.

## Blocking
- **Scope:** one issue per PR, body has "Fixes #N", no unrelated changes.
- **Hot files:** no edits to `Project.toml` version, `CHANGELOG.md`, or goldens unless the PR is explicitly for that (goldens regenerated after rebase, never hand-merged).
- **Allocations:** no new allocations in per-frame paths (draw lists, layout, input, widget update). No closures capturing non-isbits state, no `Vector` growth, no string building in hot loops.
- **isbits:** types used in hot paths stay `isbitstype`. No new `String`, `Vector`, `Any`, abstract-typed fields, or `mutable struct` there.
- **--trim safety:** no dynamic dispatch the compiler can't resolve (no `Vector{AbstractX}` iteration, no `eval`/`invokelatest`, no type-unstable returns in compiled paths).
- **Untrusted input:** sizes, counts, and dimensions from files or users are checked before allocating (image headers, decompressed lengths, table rows). Integer conversions can't overflow (`Int32` and friends). Float inputs handle NaN/Inf.
- **Tests:** a regression test reproduces the issue and passes with the fix.

## Non-blocking (flag, don't fail)
- Exported API added, removed, or changed: call it out for the changelog.
- Behavior that contradicts an ADR: link the ADR.
- Docs or docstrings out of date with the change.

## Verdict format
`APPROVE` or `CHANGES REQUESTED`, followed by file:line findings, blocking first.
