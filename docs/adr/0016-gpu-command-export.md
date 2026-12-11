# ADR-0016: GPU Command-Buffer Export (`SGCB`) & Portable GLSL ES 3.00 Shaders

- **Status:** Accepted
- **Date:** 2026-12-11
- **Scope:** Adapters (`src/gpu_shaders.jl`, `src/gpu_export.jl`, `src/gl_backend.jl`), Shaders (`shaders/es300/*.glsl`), Docs (`docs/src/guides/gpu_command_export.md`)
- **Tracking issue:** [#84](https://github.com/dustinthomas/Strata.jl/issues/84)
- **Predecessors:** [ADR-0001](0001-static-dispatch-drawlist-aot.md) (static-dispatch drawlist), [ADR-0005](0005-textures-heatmaps-png-and-atlas-cache.md) (textures), [ADR-0014](0014-dynamic-unicode-hidpi-and-packaging.md) (SDF text, HiDPI), [ADR-0015](0015-glassmorphism-primitives.md) (glassmorphism primitives, `SdfParams`, Dual Kawase backdrop blur)

## Context

A downstream WebGL2 executor (running Strata and application code compiled to WasmGC behind a thin JavaScript host) currently CPU-rasterizes every frame (`40–54 ms` for full-page updates). To offload rendering to WebGL2 without traversing Julia/WasmGC heap objects from JavaScript, Strata needs:

1. A compact, deterministic, versioned, little-endian binary export of a frame's GPU draw output (vertices, indices, scissor/rounded-clip batches, `SdfParams`, Dual Kawase backdrop-blur passes, texture descriptors, and SDF font atlas metadata/dirty state) stored in a preallocated, reused `Vector{UInt8}` (`@allocated == 0` in steady state).
2. Portable GLSL ES 3.00 (WebGL2) shader sources for the main draw program (solid primitives, SDF text, image/sprite quads, analytic SDF shadows/glow, rounded-rect SDF clips, and backdrop-blur compositing) and the Dual Kawase downsample/upsample program, derived from the same single source of truth as the native OpenGL 3.3 Core backend (`src/gl_backend.jl`).

Hard constraints:
- Native CPU, Tiled CPU, and OpenGL 3.3 Core outputs stay bit-identical (existing goldens unchanged).
- Zero steady-state frame allocations (`@allocated == 0`), `isbits` records, zero dynamic dispatch on hot paths, and full `juliac --experimental --trim=safe` compatibility.
- Clean Architecture dependency boundaries: Adapters-layer files must not import SDL2, FreeType, `GLBackend`, `GLProcs`, `Framebuffer`, or `ccall`.

## Decisions

### D1. Tessellated Binary Container (`SGCB` v1.0)

Rather than exporting raw 36-byte `DrawCommand`s (which would force every external executor to re-implement rounded-rect/circle/gradient tessellation, glyph metric lookup, `SdfParams` packing, Dual Kawase level/margin/offset math, and clip-bbox intersection), `gpu_export_frame!` runs `tessellate!` into a `GpuExportBuffer`-owned `MeshBuffer` and serializes the resulting GPU-ready tables into a flat, little-endian, 8-byte section-aligned byte buffer (`SGCB`).

All encoding uses pure-Julia `@inbounds` byte writes (no raw pointer casts or `unsafe_copyto!`), making it safe under both `juliac --trim=safe` and WasmGC. Alignment padding bytes between sections are explicitly zeroed so repeated exports of the same frame are bit-for-bit deterministic.

#### Top-Level Container Layout

1. `GpuExportHeader` (128 bytes at offset `0`)
2. `GpuAtlasRecord` (48 bytes at `atlas_offset`, if `atlas_offset != 0`)
3. `GpuTextureRecord[texture_count]` (32 bytes each at `textures_offset`)
4. `GpuBatchRecord[batch_count]` (48 bytes each at `batches_offset`)
5. `Vertex[vertex_count]` (24 bytes each at `vertices_offset`, matching `Strata.Vertex`)
6. `UInt32[index_count]` (4 bytes each at `indices_offset`)
7. `SdfParams[sdf_param_count]` (48 bytes each at `sdf_params_offset`, matching `Strata.SdfParams`, 3 `RGBA32F` texels)
8. `GpuBlurOpRecord[blur_op_count]` (72 bytes each at `blur_ops_offset`)
9. `GpuExtEntry[extension_count]` + extension payloads (16 bytes per entry at `extension_offset`, reserved for #79 / #80)

Every non-zero section offset is 8-byte aligned.

#### `GpuExportHeader` (128 bytes)

| Offset | Size | Type | Field | Notes |
| :---: | :---: | :--- | :--- | :--- |
| `0` | 4 | `UInt32` | `magic` | `0x42434753` (`"SGCB"` in LE) |
| `4` | 2 | `UInt16` | `version_major` | `1` |
| `6` | 2 | `UInt16` | `version_minor` | `0` |
| `8` | 4 | `UInt32` | `header_bytes` | `128` |
| `12` | 4 | `UInt32` | `total_bytes` | Total valid byte length of the frame buffer |
| `16` | 4 | `UInt32` | `flags` | Frame flags (`GPU_FRAME_FLAG_*`) |
| `20` | 4 | `UInt32` | `clear_color` | Packed ARGB8888 (`ColorRGBA.argb`) |
| `24` | 4 | `Int32` | `viewport_w` | Logical viewport width (`>= 1`) |
| `28` | 4 | `Int32` | `viewport_h` | Logical viewport height (`>= 1`) |
| `32` | 4 | `Int32` | `drawable_w` | Physical drawable width (`>= 1`) |
| `36` | 4 | `Int32` | `drawable_h` | Physical drawable height (`>= 1`) |
| `40` | 4 | `Float32` | `dpi_scale_x` | `drawable_w / viewport_w` |
| `44` | 4 | `Float32` | `dpi_scale_y` | `drawable_h / viewport_h` |
| `48` | 4 | `UInt32` | `vertex_count` | Number of `Vertex` records |
| `52` | 4 | `UInt32` | `vertices_offset` | Byte offset to `Vertex` array |
| `56` | 4 | `UInt32` | `index_count` | Number of `UInt32` indices |
| `60` | 4 | `UInt32` | `indices_offset` | Byte offset to `UInt32` index array |
| `64` | 4 | `UInt32` | `batch_count` | Number of `GpuBatchRecord` entries |
| `68` | 4 | `UInt32` | `batches_offset` | Byte offset to `GpuBatchRecord` array |
| `72` | 4 | `UInt32` | `sdf_param_count` | Number of `SdfParams` records |
| `76` | 4 | `UInt32` | `sdf_params_offset` | Byte offset to `SdfParams` array |
| `80` | 4 | `UInt32` | `blur_op_count` | Number of `GpuBlurOpRecord` entries |
| `84` | 4 | `UInt32` | `blur_ops_offset` | Byte offset to `GpuBlurOpRecord` array |
| `88` | 4 | `UInt32` | `texture_count` | Number of `GpuTextureRecord` entries |
| `92` | 4 | `UInt32` | `textures_offset` | Byte offset to `GpuTextureRecord` array |
| `96` | 4 | `UInt32` | `atlas_offset` | Byte offset to `GpuAtlasRecord` |
| `100` | 4 | `UInt32` | `extension_count` | Number of `GpuExtEntry` records (`0` in v1.0) |
| `104` | 4 | `UInt32` | `extension_offset` | Byte offset to `GpuExtEntry` table (`0` if none) |
| `108` | 4 | `UInt32` | `source_cmd_count` | `list.count` from source `DrawList` |
| `112` | 4 | `UInt32` | `sdf_overflow_count` | `mesh.sdf_overflow_count` |
| `116` | 4 | `UInt32` | `blur_fallback_count` | `mesh.blur_fallback_count` |
| `120` | 4 | `UInt32` | `blur_reuse_count` | `mesh.blur_reuse_count` |
| `124` | 4 | `UInt32` | `reserved0` | `0` |

Frame flags:
- `0x01` (`GPU_FRAME_FLAG_HAS_SDF_PARAMS`)
- `0x02` (`GPU_FRAME_FLAG_HAS_BLUR_OPS`)
- `0x04` (`GPU_FRAME_FLAG_ATLAS_LOADED`)
- `0x08` (`GPU_FRAME_FLAG_ATLAS_DIRTY`)
- `0x10` (`GPU_FRAME_FLAG_ATLAS_FULL_UPLOAD`)
- `0x20` (`GPU_FRAME_FLAG_HAS_EXTENSIONS`)

#### `GpuAtlasRecord` (48 bytes)

| Offset | Size | Type | Field | Notes |
| :---: | :---: | :--- | :--- | :--- |
| `0` | 4 | `Int32` | `width` | Atlas width in pixels |
| `4` | 4 | `Int32` | `height` | Atlas height in pixels |
| `8` | 4 | `Float32` | `base_px` | Reference SDF bake pixel size |
| `12` | 4 | `Float32` | `spread_px` | SDF spread radius in pixels |
| `16` | 4 | `UInt32` | `dirty_version` | `atlas.cache.dirty_version` |
| `20` | 4 | `UInt32` | `atlas_flags` | `LOADED (1)`, `DIRTY (2)`, `FULL_UPLOAD (4)`, `MONO_LOADED (8)`, `BOLD_LOADED (16)` |
| `24` | 4 | `Int32` | `dirty_x` | Dirty sub-rect X (`0` on full upload) |
| `28` | 4 | `Int32` | `dirty_y` | Dirty sub-rect Y (`0` on full upload) |
| `32` | 4 | `Int32` | `dirty_w` | Dirty sub-rect width (`width` on full upload) |
| `36` | 4 | `Int32` | `dirty_h` | Dirty sub-rect height (`height` on full upload) |
| `40` | 4 | `UInt32` | `pixel_format` | `GPU_PIXEL_FORMAT_R8 = 1` |
| `44` | 4 | `UInt32` | `byte_length` | `width * height` when loaded, `0` otherwise |

`GpuExportBuffer` tracks `atlas_uploaded` and `last_atlas_version` internally and **never mutates `atlas.cache`**, so exporting a frame cannot interfere with `GLBackend`'s own dirty tracking.

#### `GpuTextureRecord` (32 bytes)

| Offset | Size | Type | Field | Notes |
| :---: | :---: | :--- | :--- | :--- |
| `0` | 8 | `UInt64` | `texture_id` | `UInt64(objectid(tex))` |
| `8` | 8 | `UInt64` | `version` | `tex.version` |
| `16` | 2 | `UInt16` | `slot` | 1-based `DrawList` texture slot |
| `18` | 2 | `UInt16` | `flags` | `DIRTY (1)`, `REALLOC (2)`, `INVALID (4)` |
| `20` | 4 | `Int32` | `width` | `tex.width` |
| `24` | 4 | `Int32` | `height` | `tex.height` |
| `28` | 4 | `UInt32` | `pixel_format` | `GPU_PIXEL_FORMAT_ARGB8888 = 2` |

Note: `Texture2D.pixels` stores packed `ARGB8888` `UInt32` values (little-endian bytes `[B, G, R, A]`). Native GL uploads with `GL_BGRA` + `GL_UNSIGNED_INT_8_8_8_8_REV`; WebGL2 lacks `GL_BGRA`, so the downstream WebGL2 host swizzles `[B, G, R, A]` -> `[R, G, B, A]` into a staging `Uint8Array` on dirty texture uploads.

#### `GpuBatchRecord` (48 bytes)

| Offset | Size | Type | Field | Notes |
| :---: | :---: | :--- | :--- | :--- |
| `0` | 4 | `Int32` | `index_offset` | First element index in `indices` |
| `4` | 4 | `Int32` | `index_count` | Number of indices (`glDrawElements`) |
| `8` | 4 | `Int32` | `clip_x` | Logical GL scissor X (bottom-left) |
| `12` | 4 | `Int32` | `clip_y` | Logical GL scissor Y (bottom-left) |
| `16` | 4 | `Int32` | `clip_w` | Logical scissor width |
| `20` | 4 | `Int32` | `clip_h` | Logical scissor height |
| `24` | 4 | `Int32` | `rclip_param` | `SdfParams` index for rounded clip (`-1` = none) |
| `28` | 2 | `UInt16` | `tex_slot` | 1-based texture slot (`0` = none) |
| `30` | 1 | `UInt8` | `blur_op` | 1-based `GpuBlurOpRecord` index (`0` = none) |
| `31` | 1 | `UInt8` | `batch_flags` | `HAS_CLIP (1)`, `HAS_RCLIP (2)`, `HAS_BLUR_OP (4)`, `HAS_TEXTURE (8)` |
| `32` | 4 | `Int32` | `phys_clip_x` | Precomputed `floor(clip_x * dpi_scale_x)` |
| `36` | 4 | `Int32` | `phys_clip_y` | Precomputed `floor(clip_y * dpi_scale_y)` |
| `40` | 4 | `Int32` | `phys_clip_w` | Precomputed `ceil(clip_w * dpi_scale_x)` |
| `44` | 4 | `Int32` | `phys_clip_h` | Precomputed `ceil(clip_h * dpi_scale_y)` |

#### `Vertex` (24 bytes) & `SdfParams` (48 bytes)

- `Vertex`: `x::Float32` (`0`), `y::Float32` (`4`), `u::Float32` (`8`), `v::Float32` (`12`), `color::UInt32` (`16`), `mode::Float32` (`20`). Exact match with `Strata.Vertex`.
- `SdfParams`: 12 consecutive `Float32` fields (`cx, cy, hx, hy, radius, sigma, spread, flags, dx, dy, aux0, aux1` at offsets `0..44`), matching `Strata.SdfParams` (3 `RGBA32F` texels in `uSdfParams`).

#### `GpuBlurOpRecord` (72 bytes)

| Offset | Size | Type | Field | Notes |
| :---: | :---: | :--- | :--- | :--- |
| `0` | 4 | `Float32` | `x0` | Logical top-left X |
| `4` | 4 | `Float32` | `y0` | Logical top-left Y |
| `8` | 4 | `Float32` | `x1` | Logical bottom-right X |
| `12` | 4 | `Float32` | `y1` | Logical bottom-right Y |
| `16` | 4 | `Float32` | `blur_radius` | Logical blur radius in px |
| `20` | 4 | `Float32` | `offset` | Precomputed Dual Kawase sample offset |
| `24` | 4 | `Int32` | `levels` | Pyramid depth (`0..4`) |
| `28` | 4 | `Int32` | `pass_count` | Total passes (`2 * levels`) |
| `32` | 4 | `Int32` | `margin_px` | Precomputed physical capture margin |
| `36` | 4 | `Int32` | `reuse_count` | Number of sibling reuse quads |
| `40` | 4 | `Int32` | `phys_x0` | Physical GL bottom-left X0 |
| `44` | 4 | `Int32` | `phys_y0` | Physical GL bottom-left Y0 |
| `48` | 4 | `Int32` | `phys_x1` | Physical GL bottom-left X1 |
| `52` | 4 | `Int32` | `phys_y1` | Physical GL bottom-left Y1 |
| `56` | 4 | `Int32` | `blit_x0` | Clamped physical capture blit X0 (`phys_x0 - margin_px`) |
| `60` | 4 | `Int32` | `blit_y0` | Clamped physical capture blit Y0 |
| `64` | 4 | `Int32` | `blit_x1` | Clamped physical capture blit X1 |
| `68` | 4 | `Int32` | `blit_y1` | Clamped physical capture blit Y1 |

#### `GpuExtEntry` (16 bytes)

| Offset | Size | Type | Field | Notes |
| :---: | :---: | :--- | :--- | :--- |
| `0` | 4 | `UInt32` | `tag` | FourCC ASCII tag (e.g. `0x52545244` = `"DRTR"`) |
| `4` | 4 | `UInt32` | `flags` | Bit 0: `GPU_EXT_FLAG_REQUIRED` |
| `8` | 4 | `UInt32` | `byte_offset` | 8-byte aligned payload offset from start of buffer |
| `12` | 4 | `UInt32` | `byte_length` | Payload length in bytes |

### D2. Versioning & Stability Promise

- Wire versioning follows `version_major.version_minor`:
  - `version_major` (`1`) bumps only on breaking layout changes to existing headers or records.
  - `version_minor` bumps on additive header fields (`header_bytes > 128`), new optional flags, or new extension blocks.
- Decoders validate `magic == 0x42434753`, `version_major == 1`, `header_bytes >= 128`, `total_bytes <= buffer_length`, 8-byte section alignment, overflow-safe `UInt64` section bounds, and cross-table index bounds (`batch.index_offset + batch.index_count <= index_count`, `batch.blur_op <= blur_op_count`, `batch.tex_slot <= texture_count`, `batch.rclip_param < sdf_param_count`).
- Extension handling: unknown extensions with `GPU_EXT_FLAG_REQUIRED == 0` are ignored; unknown extensions with `GPU_EXT_FLAG_REQUIRED == 1` cause `gpu_validate_buffer` to return `false`.

### D3. Portable Shader Sources (Single Source of Truth)

- Ship standalone GLSL ES 3.00 files under `shaders/es300/`:
  - `main.vert.glsl`
  - `main.frag.glsl`
  - `kawase.vert.glsl`
  - `kawase.frag.glsl`
- Each ES 3.00 file starts with `#version 300 es` followed by explicit `precision highp float;`, `precision highp int;`, and (in fragment shaders) `precision highp sampler2D;` so 32-bit `uint` `pcgHash` arithmetic and `RGBA32F` `texelFetch` in `uSdfParams` never lose precision on WebGL2/ANGLE.
- `src/gpu_shaders.jl` embeds these files at compile time (`Base.include_dependency`, zero runtime file I/O for `--trim=safe` and WasmGC) and derives the `#version 330 core` variants at compile time by swapping `#version 300 es` + leading `precision ...;` lines for `#version 330 core`.
- `src/gl_backend.jl` binds `_GL_VERT_SRC`, `_GL_FRAG_SRC`, `_GL_KAWASE_VERT_SRC`, and `_GL_KAWASE_FRAG_SRC` to `gpu_shader_source(..., GPU_SHADER_GL330)`, guaranteeing zero drift between native GL 3.3 and WebGL2 while keeping native GL shader text byte-identical.

### D4. Layer Placement & Public API Staging

- `src/gpu_shaders.jl` and `src/gpu_export.jl` live in the **Adapters** layer (zero SDL2, FreeType, `GLBackend`, `GLProcs`, `Framebuffer`, or `ccall` dependencies).
- During intermediate PRs (02–04), all new symbols remain unexported (`Strata.X`). PR 05 exports the public shader and export/decoder API and updates reference docs and the `--trim=safe` probe.

### D5. Forward Extensibility for #79 and #80

- **#79 (Layer Cache / Dirty Rects):** Advisory extension `"DRTR"` (`0x52545244`, `GPU_EXT_FLAG_REQUIRED = 0`) carrying cache mode (`FULL`, `UNCHANGED`, `DIRTY_RECTS`, `PREFIX_SNAPSHOT`), prefix batch count, and up to 24 dirty `ClipRect`s. Existing v1.0 executors that ignore `"DRTR"` still render full frames identically.
- **#80 (Scroll-Blit & Retained Layers):**
  - Advisory extension `"SCLB"` (`0x424C4353`, `GPU_EXT_FLAG_REQUIRED = 0`) carrying scroll-blit regions `(clip_rect, dx, dy, exposed_strip)`.
  - Retained offscreen layer targets and per-batch layer bindings use extension `"LAYR"` (`0x5259414C`, `GPU_EXT_FLAG_REQUIRED = 1` when active) without changing `GpuExportHeader` `version_major` or existing v1.0 record layouts.

### D6. 5-PR Staging Plan

1. **PR 01 (`fix/84-01-adr`):** ADR-0016 (`docs/adr/0016-gpu-command-export.md`) and `docs/src/dev/architecture.md` link update.
2. **PR 02 (`fix/84-02-shaders`):** `shaders/es300/*.glsl`, `src/gpu_shaders.jl` (unexported), `src/gl_backend.jl` single-source derivation, shader validation tests.
3. **PR 03 (`fix/84-03-export-format`):** `src/gpu_export.jl` (unexported `SGCB` v1.0 encoder + untrusted-input-safe decoder), `0 B/frame` and `code_typed` tests.
4. **PR 04 (`fix/84-04-reference-tests`):** Comprehensive round-trip tests (all `CmdKind`s, demo scenes, glass/gallery scenes, HiDPI) + native GL golden-stability tests.
5. **PR 05 (`fix/84-05-public-api-docs`):** Export public API in `src/Strata.jl`, extend `run_trim_probe` in `examples/demo.jl`, add `docs/src/guides/gpu_command_export.md` and API/ontology docs.

## Alternatives Considered

- **Exporting raw `DrawCommand`s (`36 B`):** Rejected because every downstream WebGL2/WGSL executor would have to re-implement tessellation, glyph metric lookup, `SdfParams` packing, and Dual Kawase pass/margin calculation, risking visual drift.
- **Runtime shader file reads (`open`/`read`):** Rejected because `--trim=safe` standalone binaries and WasmGC builds must not depend on runtime filesystem paths to `shaders/es300/`.
- **Pointer-based `unsafe_copyto!` packing:** Rejected because WasmGC forbids raw pointer aliasing into managed arrays; pure `@inbounds` little-endian byte writes are both WasmGC-safe and `0 B/frame`.

## Consequences

- **Positive:** Downstream WebGL2 executors get a single, deterministic, `0 B/frame`, WasmGC-safe command buffer and drift-free GLSL ES 3.00 shaders; native CPU/GL output is untouched; #79 and #80 extend cleanly via `"DRTR"`, `"SCLB"`, and `"LAYR"`.
- **Negative:** Two new Adapters files (`src/gpu_shaders.jl`, `src/gpu_export.jl`) and four shader files (`shaders/es300/*.glsl`) to maintain alongside `src/gl_backend.jl`.
