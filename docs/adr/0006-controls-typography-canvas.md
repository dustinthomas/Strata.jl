# ADR-0006: Controls Instrumentation, Engineering Unicode SDF & Z-Ordered `ui_canvas!`

- **Status:** Accepted
- **Milestone:** 5 (`M5-S1`..`M5-S5`)

## Context

To serve engineering and SCADA/controls HMIs at `0 B/frame` and `juliac --trim=safe` without external dependencies, StaticGfx needed:
1. Engineering Unicode symbols (`° ± μ Ω Δ π ² ³ × ÷ ≤ ≥ ≈ ≠ ∞ → ← ↑ ↓ ↔ • — … ✓ ✕`) and a **Bold** font weight alongside Regular and Monospace.
2. First-class Z-ordered custom 2D canvases so P&ID schematics and interactive matrices clip cleanly and never overdraw `Z_POPUP` / `Z_MODAL` overlays.
3. Pure-Core vector icons and controls instrumentation (`ui_spinbox!`, `ui_gauge!`, `ui_led!`, `ui_segmented!`).

## Decisions

1. **Three-Slot Engineering Unicode `SDFFontAtlas` (`SGF2`):** Packed `144` glyphs per `FontSlot` (`FONT_REGULAR`, `FONT_MONO`, `FONT_BOLD`) into a single SDF texture (`atlas_size = 1536`), storing `FontSlot` in `DrawCommand._pad1` (`DrawCommand` remains `36` bytes `isbits`) and decoding UTF-8 bytes in O(1) with `0` heap allocations.
2. **Explicit Two-Stage Frame Flush (`end_base!` / `end_overlays!` + `ui_canvas!`):** `end_frame!` splits into `end_base!(ui, list)` and `end_overlays!(ui, list)`. Between them, `begin_canvas!(ui, list, id)` returns `(rect, can_interact)` (guarding against active modals/popups) and pushes `ClipRect`, and `end_canvas!(ui, list)` pops it — zero closures, zero `Any` boxing, 100% `--trim=safe`.
3. **Pure-Core Vector Icons & Controls (`src/ui_icons.jl`, `src/ui_controls.jl`):** Geometric `IconKind` icons render directly via `DrawList` primitives; `ui_spinbox!` defaults to controls-safe explicit commit (`live = false`, amber draft border, `Enter` commits, `Esc` reverts) with opt-in `live = true`, `Shift`/`Ctrl` steppers, and zero-alloc scientific float formatting/parsing.

## Consequences

- All apps without custom canvases keep using `end_frame!` unchanged.
- `ParticleLife` and the new `ProcessHMI` (`examples/process_hmi.jl`) share one trim-safe Z-order pattern with `0 B/frame` allocations and Core `CRAP <= 30`.
