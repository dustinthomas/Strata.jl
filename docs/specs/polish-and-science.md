# Visual polish and scientific visualization

Start from the framework at `51f2eee` and the Orbital Desktop R3 comparison. Finish the visual review before moving to the scientific API. The goal is reusable Strata behavior with a convincing application example for each change. The [original parity study](orbital-parity.md) and [field experiments](scientific-fields.md) describe the earlier prototypes.

## Phase one · Visual polish

The browser reference makes quantities easier to scan, keeps playback controls compact and separates the map from its surroundings with a darker sky and rim lighting. The R3 desktop build adds useful slider and keyboard interactions. Preserve those capabilities while improving hierarchy and alignment.

Each row is a review milestone. Keep implementation PRs limited to one concern and split larger rows when dependencies call for it. V0 and V7 are comparisons. V6 belongs to the application. No changes to default widget styling are implied.

| ID | Depends on | Work | Evidence for review |
|---|---|---|---|
| V0 | R3 | Capture the idle fleet in the browser and desktop GL at 1320 × 820. | Compare the header, quantities, ship icons, map controls and console. Retain the R3 captures as a baseline. |
| V1 | V0 | Replace guessed vertical offsets with font metrics. Inspect label weights, digit spacing, SDF edges and small text in separate crops. | Check regular, bold, mono and bitmap fallbacks. Keep alignment steady as values change. Compare CPU and GL at three scales. Only adjust rasterization or add font weights if the specimens justify it. |
| V2 | V0 | Audit existing icons. Add missing reusable outline symbols for actions and units on a consistent grid. | Show 16, 20 and 24 px specimens with labels, disabled states and fractional scaling. Retain semantic names and keyboard access. |
| V3 | V1, V2 | Compose compact quantity steppers and grouped playback controls. Keep sliders available for large changes. | Check focus, hover, press, held keys, bounds, disabled actions, long values and unit alignment. Compare a gallery example and all six Orbital quantities. |
| V4 | V0 | Tune opt-in panel and selected-control treatments using existing gradients, borders and shadows. | Compare dark and light themes, clipping and contrast. Avoid painting beneath opaque map textures. Preserve unchanged defaults. |
| V5 | V4 | Compare cached lighting, layered strokes and a GPU pass for planet rims, route glow and occlusion. | Measure moving and paused frames, resize, transfers and fallback. Keep the simplest approach meeting the visual goal. No public shader contract is assumed. |
| V6 | V1–V5 | Rebuild Orbital Desktop with the reviewed treatments and compare the two missions. | Verify packaged CPU and GL builds, six quantity fields, pause, speed, disabled states, console alignment and narrow layouts. Record remaining differences. |
| V7 | V6 | Review matched images and motion with the maintainer. | Document accepted differences and remaining issues before starting phase two. Publication is a separate decision. |

V1, V2 and V4 can proceed independently. Integrate shared exports, gallery code and visual changes in sequence. Do not replace golden images to make a visual difference disappear.

### Comparison protocol

Use 1320 × 820 first, then 960 × 640 and 1920 × 1080, with 1×, 1.25× and 1.5× UI scale where supported. Record the source revision, fonts, backend, device scale, fixture time, focus and pointer state. Compare browser WebGL with desktop GL and CPU in the same mission state. Review idle, hover, pressed, flight, pause and completion. Inspect text at actual size. Compare video or stepped frames for motion. Log clear differences in addition to screenshots, including which changes improve readability and which are personal preferences.

## Phase two · Scientific visualization

The earlier experiment colored a million samples, but its producer and renderer ran on one thread. The proposed first interface should let users inspect scalar data, set a range and change the palette without retransmitting an unchanged grid. The API remains provisional until a concurrent solver and another application exercise it.

| ID | Depends on | Work | Evidence for review |
|---|---|---|---|
| S1 | V7 | Define grid orientation, coordinates, units, generations and snapshot ownership in an experimental CPU implementation. | Test asymmetric grids, boundaries, empty input, resize, invalid values and generation changes. |
| S2 | S1 | Add palette and range controls with an explicit missing-data treatment and a labeled legend. | Compare known samples, clamping, constant fields, NaN and infinities. Changing a palette must preserve the samples. |
| S3 | S2 | Add pan, zoom, cursor probes and a bounded time history. | Check inverse transforms at corners and fractional scale, keyboard inspection, clipping and wraparound. |
| S4 | S1 | Exercise a real concurrent producer with a bounded handoff. A reader must hold a complete snapshot until upload finishes. | Test stalls, producer restart and resize at 0, 10, 60 and 120 Hz. Track displayed, repeated and superseded generations. Keep recording independent of display sampling. |
| S5 | S2, S4 | Implement optional GL and WebGL acceleration behind the same display semantics, preserving CPU fallback. | Check palette agreement, no redundant uploads, context loss, resource limits and recovery. Keep handles out of portable commands. |
| S6 | S3–S5 | Build a thermal simulation workbench and validate the same contract in a second scientific application such as a membrane solver. | Review accuracy, responsiveness, memory, trimming, user documentation and API ownership before promoting any experimental interface. |

## Shared checks

Follow the [path-specific gates](../src/dev/invariants_and_testing.md) and [UI guardrails](../src/dev/ui_guardrails.md). Keep 36-byte commands, zero steady-state frame allocations, concrete hot paths and the current dependency boundary. Record warm median and p95 frame time, allocations and changed texture bytes. Keep full suites serialized per machine, use focused checks in parallel and verify on real Windows. Document any proposed behavior change and get visual review before changing defaults.
