# Accelerated scalar colors

Run from the repository root. The native comparison needs desktop GL 3.3.
The browser test uses Playwright and Chromium. Open `build/scalar.html`
to try the comparison offline.

```sh
julia --project=. examples/gpu_fields/scalar_check.jl
julia --project=. examples/gpu_fields/scalar_web.jl
node examples/gpu_fields/scalar_check.cjs
```

The two adapters share a GLSL ES shader, a nearest-sampled R32F field and
the [CPU reference](GRID.md) palette entries. The input starts at the lower
left. The output starts at the upper left. Each destination pixel corresponds
to one cell before Strata scales the image. Apply the range as uniforms,
using a power-of-two rescaling near Float32 extremes to avoid overflow and
subnormal reciprocals. The CPU uses a Float64 intermediate. Values very
near lookup boundaries can select adjacent entries on the GPU. Use the
original samples for numeric readout. Hardware that flushes subnormal
values to zero can lose very small signals. Use CPU mode for those fields.

## Resource ownership

Create one ScalarPass per current GL context and close it before destroying
the backend. The pass owns its shader, framebuffer, vertex array, palette
and input texture. The backend owns the output texture for the draw list.
Reserve a dedicated Texture2D of matching dimensions as a destination.
Its CPU bytes do not contain the prepass result. Use a separate FieldImage
for export, software rendering or fallback. The native check demonstrates
rebuilding the image command on failure. No handles enter portable commands.

Finish the synchronous pass while the snapshot is held. The cache compares
identity and generation. It never samples an old source during a subsequent
upload. A shape mismatch, device limit, closed pass, unsupported translucent
missing color or failed upload can select the CPU image. On context loss
discard the adapter. Recreate it and upload the current snapshot on the next
frame. The browser keeps the field, palette and bounds in ordinary memory
through a loss, including steps taken during fallback. Its fixed-size fixture
uses a validated Strata draw list and an independent Canvas 2D fallback.

## Results on dusty

The asymmetric native fixture matched every tested pixel in two recreated
contexts on NVIDIA and Mesa. The browser compared sixteen palette and range
combinations to the CPU interior, with at most one channel level of difference.
It also checked texture counts across context loss, a step while offline
and restoration. The CPU-only narrow view worked with WebGL disabled.

For 1024 × 1024 input and a 512 × 256 viewport on NVIDIA, the following
times include GL completion and exclude solver work, swap and readback.
Each row used 20 warmups and 60 timed frames. Julia allocated zero bytes
per steady-state frame. Changes to range and palette preserve the grid.

| Change | Median ms | p95 ms | Grid bytes | Palette bytes |
| --- | ---: | ---: | ---: | ---: |
| Range | 0.056 | 1.218 | 0 | 0 |
| Palette | 0.069 | 0.074 | 0 | 4,100 |
| Published field | 0.773 | 1.698 | 4,194,304 | 0 |
