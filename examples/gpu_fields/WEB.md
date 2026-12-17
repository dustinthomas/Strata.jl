# Try the field studies offline

From the Strata root, run `julia --project=. examples/gpu_fields/publish.jl` and open `build/fields.html`. Everything needed to play the demo is embedded in that file. Julia creates two draw lists, validates their serialized buffers and includes Strata's reference WebGL 2 executor. The host creates one offscreen target for each scene and reuses those sessions until the page closes or the graphics context is lost.

Select a membrane mode to send a new Float32 grid. Play or scrub the phase to recolor it without resending the samples. Select Orbit to see a line behind a moving light on a sphere. Switch to CPU rendering in either scene to exercise the Canvas 2D fallback. Both paths use the same controls and preserve phase across changes.

To test, run `node examples/gpu_fields/check.cjs` with Playwright available to Node. Set `CHROMIUM` to the browser executable if it differs from `/usr/bin/chromium`. The test compares RGB values inside the border with a tolerance of three channel levels. It checks scene switching, playback, an invalid shader, context loss and restoration, and a narrow viewport without WebGL. Screenshots and pixel readback are test operations only.

This adapter is experimental. It relies on image slots in two fixed command buffers. A general application must also track image replacement, resize and renderer generations.
