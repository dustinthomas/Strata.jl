# Planet rims, route glow and occlusion

For a fixed map, cache the lit planet and the soft route separately. Submit the route first and the planet second. The opaque disc hides the far side of the route. Partially transparent pixels outside the limb let the route shine through the atmosphere. Move spacecraft and labels independently. A moving marker alone does not invalidate the route.

Run the comparison from the repository root on Julia 1.12 with an instantiated environment and a desktop OpenGL 3.3 session at 1× drawable scale.

```sh
julia --project=. examples/gpu_fields/rim.jl
```

Inspect the PNGs in `build/rim`. The synthetic scene uses a straight gold path behind a blue planet. Lighting and the camera stay fixed. The path moves vertically to isolate the cost of changing its position. A rotating surface texture or a curved path that changes shape would need a separate measurement.

## What the probe checks

- The CPU composite computes the glow over the entire sky each time the route moves. The shader evaluates the same model in a framebuffer pass.
- The cached version translates a precomputed texture in whole pixels. Its reference uses the same snapped coordinates. A shader can move the glow continuously. Both paths must stay within two channel levels of the CPU reference when moving and paused.
- Four layered strokes approximate the glow without a route texture. Their edges form visible bands. The tests check route visibility away from the disc and occlusion at its center. The two draw-list variants also render on the software backend.
- The same pass and context survive a shrink and a resize back to the original dimensions. The window starts at the larger size because SDL offscreen surfaces can retain their original backing allocation. Corner pixels check that readback covers the resized viewport. A fresh CPU composite replaces the last GPU frame to test fallback. The steady-state loop asserts zero Julia heap allocation per frame.

## Measurements

One run on a Ryzen 9 5950X and RTX 3090 with Julia 1.12.7. Each cell gives median / p95 milliseconds for 60 frames after 20 warmups. Timings include GL completion and exclude capture, cache setup, presentation and UI. Even the CPU composite uses GL for presentation. These figures describe this probe on a shared machine and are not thresholds.

| Path | 512 × 256 moving | 512 × 256 paused | 1024 × 512 moving | 1024 × 512 paused |
|---|---:|---:|---:|---:|
| CPU composite | 2.127 / 2.346 | 0.017 / 0.018 | 8.501 / 8.533 | 0.020 / 0.021 |
| Layered strokes | 0.018 / 0.019 | 0.018 / 0.019 | 0.021 / 0.022 | 0.021 / 0.027 |
| Cached textures | 0.019 / 0.020 | 0.018 / 0.019 | 0.023 / 0.029 | 0.025 / 0.057 |
| Fragment pass | 0.040 / 0.046 | 0.017 / 0.022 | 0.045 / 0.065 | 0.020 / 0.021 |

At 1024 × 512 each RGBA texture costs 2 MiB. The CPU composite uploads 120 MiB/s at 60 moving frames per second. The other paths upload zero texture bytes per steady frame after initialization, assuming stable texture slots. Pausing eliminates the CPU upload too. These counts exclude geometry and uniforms.

Resizing the hidden window back to the larger size took 1.47 ms. Building both caches took another 16.7 ms at the larger size, up from 4.2 ms. Keep the previous cache during a resize drag and refresh it when the viewport settles. Use layered strokes for paths being edited. Consider a fragment pass when continuous motion or frequently changing geometry justifies it. This experiment uses the existing example adapter and adds no public GPU API.
