# Scientific visualization after Strata 1.2

Engineering applications need to display simulation results while the user pans, adjusts a color scale or inspects samples. A solver can publish new values much less often than the display refreshes. Keep the latest complete field available so a change to the view can redraw immediately.

This extends [the Orbital plan](orbital-parity.md) at I–L. The panel paint, motion, typography and path PRs remain independent of graphics resources. Each step below is a separate review. The examples can use private adapter functions to test feasibility. They establish no public resource types.

## I. Native offscreen rendering

Use the same prepass for an occluded orbit and a membrane displacement field. Draw the result as an ordinary image under Strata text and controls. Keep a CPU implementation for each effect. Exercise different slot orders, clipping, resize, missing targets, invalid shaders, repeated close and context recreation. Measure image differences at a fixed phase and check that a route stays behind the planet.

The scientific fixture samples a standing wave on a rectangular membrane. The horizontal and vertical mode numbers are three and two. Changing amplitude is a uniform update. Replacing all samples represents a solver publication. These workloads have different transfer costs.

Initial measurements on dusty used a 1024 × 1024 grid of Float32 samples, a matching destination, 20 warmup frames, then 60 frames with GL completion. These are illustrative medians from one run. They exclude solver work, presentation and capture.

| Operation | Grid or image transferred per frame | Median ms |
| --- | ---: | ---: |
| Reuse a finished image | 0 | 0.032 |
| Recolor resident samples | 0 | 0.069 |
| Upload all samples and recolor | 4 MiB | 0.730 |
| Color on the CPU and upload the image | 4 MiB | 2.071 |

The CPU path also displays through GL in this comparison. Full-grid streaming still costs 240 MiB/s at 60 updates per second. Include p95, transfer counts and hardware details when repeating the experiment. Avoid hardware-specific timing gates.

## J. Browser and fallback

Use one GLSL ES source per shader and Strata's desktop conversion. Feed validated Strata command buffers to the existing WebGL 2 executor. Draw each effect into an image before UI composition. Keep driver identifiers out of the serialized frame. Test a missing context, an explicit context loss and restoration, switching scenes while unavailable, shader failure and CPU selection. Compare the same phase, palette and sample orientation. Exercise both missions in the independent Orbital application with graphics disabled. Keep mission logic in that application.

## K. Solver update cadence

Drive a deterministic sequence with a 60 Hz display and 0, 10, 60 and 120 Hz publishers. Use numbered complete grids and a bounded handoff. Count produced, consumed, superseded and repeated frames. Upload once per newly displayed grid. A paused solver should permit palette and scale changes without another upload. A fast producer may supersede an unpresented grid. Document the policy explicitly and check that the display never combines two generations. Measure upload and frame costs separately. Include stalled, resized and restarted producers.

First test local publication independently of any transport. A shared memory example can exercise the same contract later. Keep synchronization outside the render loop and preserve static dispatch, safe trimming and zero steady-state frame allocations.

## L. Public API decision

Review the native and browser evidence together. Specify who creates, borrows and releases each resource, how the renderer invalidates stale handles and how data survives device loss. Define the CPU image to show on failure. Address sampling orientation, invalid numeric samples and the lifetime of a solver snapshot. Verify unchanged CPU-only applications, 36-byte commands and portable export records.

Choose between keeping an example adapter and proposing a public Strata interface in a separate PR. A public proposal needs evidence that both applications can share the contract and that the existing image API leaves a measured gap. Preserve the ability to use Strata without a GPU.
