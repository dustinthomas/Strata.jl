```@meta
CurrentModule = Strata
```

# [GPU Command-Buffer Export & Portable Shaders](@id guide_gpu_command_export)

Strata provides a compact, versioned, little-endian binary export (`SGCB` v1.0) of each frame's tessellated GPU draw output ([`gpu_export_frame!`](@ref)) alongside portable GLSL ES 3.00 shader sources ([`gpu_shader_source`](@ref)) for a downstream WebGL2 executor ([ADR-0016](https://github.com/dustinthomas/Strata.jl/blob/master/docs/adr/0016-gpu-command-export.md)).

---

## 1. Exporting & Validating a Frame

Allocate a reusable [`GpuExportBuffer`](@ref) once and call [`gpu_export_frame!`](@ref) each frame (`0 B/frame` in steady state):

```jldoctest
julia> using Strata

julia> list = DrawList(64);

julia> atlas = empty_sdf_atlas();

julia> draw!(list, Rect(10.0f0, 10.0f0, 80.0f0, 40.0f0), Fill(rgba(40, 140, 240)));

julia> buf = GpuExportBuffer(; vcap = 256, icap = 512, bcap = 16, byte_cap = 16384);

julia> n = gpu_export_frame!(buf, list, atlas, Int32(320), Int32(200));

julia> gpu_validate_buffer(buf.bytes, Int(n))
true

julia> hdr = gpu_decode_header(buf.bytes);

julia> hdr.magic == GPU_EXPORT_MAGIC && hdr.version_major == GPU_EXPORT_VERSION_MAJOR && hdr.batch_count == 1
true
```

- **Zero-allocation hot path:** [`gpu_export_frame!`](@ref) returns `n::Int32` (total valid bytes written into `buf.bytes`) with `0` heap allocations in steady state. [`gpu_export_bytes`](@ref) returns a convenience `SubArray` view `@view buf.bytes[1:Int(buf.byte_len)]`; retaining a `SubArray` wrapper allocates in Julia, so hot loops should pass `buf.bytes` and `Int(n)` directly.
- **Untrusted-buffer contract:** All `gpu_decode_*` functions use `@inbounds` without per-call index bounds checks. When reading an untrusted buffer, always call [`gpu_validate_buffer`](@ref) first and only index `1 <= idx <= count`.
- **Non-mutating atlas dirty tracking:** `GpuExportBuffer` tracks `last_atlas_version` internally without mutating `atlas.cache.dirty_*`, so exporting never interferes with native `GLBackend` dirty uploads.
- **Pixel-bytes seam:** [`gpu_atlas_pixels`](@ref) and [`gpu_texture_pixels`](@ref) return the backing `Vector{UInt8}` / `Vector{UInt32}` pixel arrays (`0 B` allocation) for dirty GPU uploads without traversing Julia structs. Inline pixel payloads are intentionally omitted from `SGCB` v1.0 and can be added in the future as an advisory extension without bumping `version_major`.

---

## 2. `SGCB` v1.0 Binary Wire Format

All multi-byte fields are **little-endian**. Every non-zero section offset is **8-byte aligned**, and alignment padding bytes are zeroed deterministically.

### Section Order

1. [`GpuExportHeader`](@ref) (`128` bytes at offset `0`)
2. [`GpuAtlasRecord`](@ref) (`48` bytes at `atlas_offset`)
3. [`GpuTextureRecord`](@ref)`[texture_count]` (`32` bytes each at `textures_offset`)
4. [`GpuBatchRecord`](@ref)`[batch_count]` (`48` bytes each at `batches_offset`)
5. [`Vertex`](@ref)`[vertex_count]` (`24` bytes each at `vertices_offset`)
6. `UInt32[index_count]` (`4` bytes each at `indices_offset`)
7. `SdfParams[sdf_param_count]` (`48` bytes each at `sdf_params_offset`, 3 `RGBA32F` texels per record)
8. [`GpuBlurOpRecord`](@ref)`[blur_op_count]` (`72` bytes each at `blur_ops_offset`)
9. [`GpuExtEntry`](@ref)`[extension_count]` (`16` bytes each at `extension_offset`, `0` in v1.0)

### `GpuExportHeader` (128 bytes)

| Offset | Size | Type | Field | Notes |
| :---: | :---: | :--- | :--- | :--- |
| `0` | 4 | `UInt32` | `magic` | `0x42434753` (`"SGCB"` in LE) |
| `4` | 2 | `UInt16` | `version_major` | `1` |
| `6` | 2 | `UInt16` | `version_minor` | `0` |
| `8` | 4 | `UInt32` | `header_bytes` | `128` |
| `12` | 4 | `UInt32` | `total_bytes` | Valid byte length of exported frame |
| `16` | 4 | `UInt32` | `flags` | `GPU_FRAME_FLAG_*` bitmask |
| `20` | 4 | `UInt32` | `clear_color` | Packed ARGB8888 (`ColorRGBA.argb`) |
| `24` | 4 | `Int32` | `viewport_w` | Logical viewport width (`>= 1`) |
| `28` | 4 | `Int32` | `viewport_h` | Logical viewport height (`>= 1`) |
| `32` | 4 | `Int32` | `drawable_w` | Physical drawable width (`>= 1`) |
| `36` | 4 | `Int32` | `drawable_h` | Physical drawable height (`>= 1`) |
| `40` | 4 | `Float32` | `dpi_scale_x` | `drawable_w / viewport_w` |
| `44` | 4 | `Float32` | `dpi_scale_y` | `drawable_h / viewport_h` |
| `48` | 4 | `UInt32` | `vertex_count` | Number of `Vertex` records |
| `52` | 4 | `UInt32` | `vertices_offset` | Byte offset to `Vertex` array (`0` if empty) |
| `56` | 4 | `UInt32` | `index_count` | Number of `UInt32` indices |
| `60` | 4 | `UInt32` | `indices_offset` | Byte offset to `UInt32` array (`0` if empty) |
| `64` | 4 | `UInt32` | `batch_count` | Number of `GpuBatchRecord`s |
| `68` | 4 | `UInt32` | `batches_offset` | Byte offset to `GpuBatchRecord` array (`0` if empty) |
| `72` | 4 | `UInt32` | `sdf_param_count` | Number of `SdfParams` records |
| `76` | 4 | `UInt32` | `sdf_params_offset` | Byte offset to `SdfParams` array (`0` if empty) |
| `80` | 4 | `UInt32` | `blur_op_count` | Number of `GpuBlurOpRecord`s |
| `84` | 4 | `UInt32` | `blur_ops_offset` | Byte offset to `GpuBlurOpRecord` array (`0` if empty) |
| `88` | 4 | `UInt32` | `texture_count` | Number of `GpuTextureRecord`s |
| `92` | 4 | `UInt32` | `textures_offset` | Byte offset to `GpuTextureRecord` array (`0` if empty) |
| `96` | 4 | `UInt32` | `atlas_offset` | Byte offset to `GpuAtlasRecord` (`128`) |
| `100` | 4 | `UInt32` | `extension_count` | Number of `GpuExtEntry` records (`0` in v1.0) |
| `104` | 4 | `UInt32` | `extension_offset` | Byte offset to `GpuExtEntry` array (`0` if empty) |
| `108` | 4 | `UInt32` | `source_cmd_count` | `list.count` |
| `112` | 4 | `UInt32` | `sdf_overflow_count` | `mesh.sdf_overflow_count` |
| `116` | 4 | `UInt32` | `blur_fallback_count` | `mesh.blur_fallback_count` |
| `120` | 4 | `UInt32` | `blur_reuse_count` | `mesh.blur_reuse_count` |
| `124` | 4 | `UInt32` | `reserved0` | `0` |

Frame flags (`GPU_FRAME_FLAG_*`):
- `0x01`: `GPU_FRAME_FLAG_HAS_SDF_PARAMS`
- `0x02`: `GPU_FRAME_FLAG_HAS_BLUR_OPS`
- `0x04`: `GPU_FRAME_FLAG_ATLAS_LOADED`
- `0x08`: `GPU_FRAME_FLAG_ATLAS_DIRTY`
- `0x10`: `GPU_FRAME_FLAG_ATLAS_FULL_UPLOAD`
- `0x20`: `GPU_FRAME_FLAG_HAS_EXTENSIONS`

### `GpuAtlasRecord` (48 bytes)

| Offset | Size | Type | Field | Notes |
| :---: | :---: | :--- | :--- | :--- |
| `0` | 4 | `Int32` | `width` | Atlas bitmap width |
| `4` | 4 | `Int32` | `height` | Atlas bitmap height |
| `8` | 4 | `Float32` | `base_px` | SDF bake reference pixel size |
| `12` | 4 | `Float32` | `spread_px` | SDF spread radius in pixels |
| `16` | 4 | `UInt32` | `dirty_version` | `atlas.cache.dirty_version` |
| `20` | 4 | `UInt32` | `atlas_flags` | `LOADED (1)`, `DIRTY (2)`, `FULL_UPLOAD (4)`, `MONO_LOADED (8)`, `BOLD_LOADED (16)` |
| `24` | 4 | `Int32` | `dirty_x` | Dirty sub-rect X (`0` on full upload) |
| `28` | 4 | `Int32` | `dirty_y` | Dirty sub-rect Y (`0` on full upload) |
| `32` | 4 | `Int32` | `dirty_w` | Dirty sub-rect width (`width` on full upload) |
| `36` | 4 | `Int32` | `dirty_h` | Dirty sub-rect height (`height` on full upload) |
| `40` | 4 | `UInt32` | `pixel_format` | `GPU_PIXEL_FORMAT_R8` (`1`) |
| `44` | 4 | `UInt32` | `byte_length` | `width * height` when loaded, `0` otherwise |

### `GpuTextureRecord` (32 bytes)

| Offset | Size | Type | Field | Notes |
| :---: | :---: | :--- | :--- | :--- |
| `0` | 8 | `UInt64` | `texture_id` | `UInt64(objectid(tex))` |
| `8` | 8 | `UInt64` | `version` | `tex.version` |
| `16` | 2 | `UInt16` | `slot` | 1-based `DrawList` texture slot |
| `18` | 2 | `UInt16` | `flags` | `DIRTY (1)`, `REALLOC (2)`, `INVALID (4)` |
| `20` | 4 | `Int32` | `width` | `tex.width` |
| `24` | 4 | `Int32` | `height` | `tex.height` |
| `28` | 4 | `UInt32` | `pixel_format` | `GPU_PIXEL_FORMAT_ARGB8888` (`2`) |

### `GpuBatchRecord` (48 bytes)

| Offset | Size | Type | Field | Notes |
| :---: | :---: | :--- | :--- | :--- |
| `0` | 4 | `Int32` | `index_offset` | Element offset in `indices` |
| `4` | 4 | `Int32` | `index_count` | Number of indices |
| `8` | 4 | `Int32` | `clip_x` | Logical GL scissor X (bottom-left) |
| `12` | 4 | `Int32` | `clip_y` | Logical GL scissor Y (bottom-left) |
| `16` | 4 | `Int32` | `clip_w` | Logical scissor width |
| `20` | 4 | `Int32` | `clip_h` | Logical scissor height |
| `24` | 4 | `Int32` | `rclip_param` | `SdfParams` index for rounded clip (`-1` = none) |
| `28` | 2 | `UInt16` | `tex_slot` | 1-based texture slot (`0` = none) |
| `30` | 1 | `UInt8` | `blur_op` | 1-based `GpuBlurOpRecord` index (`0` = none) |
| `31` | 1 | `UInt8` | `batch_flags` | `HAS_CLIP (1)`, `HAS_RCLIP (2)`, `HAS_BLUR_OP (4)`, `HAS_TEXTURE (8)` |
| `32` | 4 | `Int32` | `phys_clip_x` | `floor(clip_x * dpi_scale_x)` |
| `36` | 4 | `Int32` | `phys_clip_y` | `floor(clip_y * dpi_scale_y)` |
| `40` | 4 | `Int32` | `phys_clip_w` | `ceil(clip_w * dpi_scale_x)` |
| `44` | 4 | `Int32` | `phys_clip_h` | `ceil(clip_h * dpi_scale_y)` |

### `Vertex` (24 bytes) & `SdfParams` (48 bytes)

- `Vertex`: `x::Float32` (`0`), `y::Float32` (`4`), `u::Float32` (`8`), `v::Float32` (`12`), `color::UInt32` (`16`), `mode::Float32` (`20`).
- `SdfParams`: 12 `Float32` fields (`cx, cy, hx, hy, radius, sigma, spread, flags, dx, dy, aux0, aux1` at offsets `0..44`), uploaded as `3 × RGBA32F` texels in `uSdfParams` (`192 × 64` max, 64 params per row, 3 texels per param).

### `GpuBlurOpRecord` (72 bytes)

| Offset | Size | Type | Field | Notes |
| :---: | :---: | :--- | :--- | :--- |
| `0..12` | 16 | `Float32[4]` | `x0, y0, x1, y1` | Logical blur region |
| `16` | 4 | `Float32` | `blur_radius` | Logical blur radius (px) |
| `20` | 4 | `Float32` | `offset` | Dual Kawase sample offset from `r_phys = blur_radius * max(sx, sy)` |
| `24` | 4 | `Int32` | `levels` | Pyramid depth `N` (`0..4`) |
| `28` | 4 | `Int32` | `pass_count` | `2 * levels` (`N` down + `N` up) |
| `32` | 4 | `Int32` | `margin_px` | `_blur_total_margin(offset, levels)` |
| `36` | 4 | `Int32` | `reuse_count` | Number of sibling reuse quads |
| `40..52` | 16 | `Int32[4]` | `phys_x0, phys_y0, phys_x1, phys_y1` | Physical GL bottom-left bounds |
| `56..68` | 16 | `Int32[4]` | `blit_x0, blit_y0, blit_x1, blit_y1` | Clamped physical capture blit box |

Exact physical & capture blit formulas (matching `src/gl_backend.jl`):
- `px0 = clamp(floor(x0 * sx), 0, dw)`, `px1 = clamp(ceil(x1 * sx), px0, dw)`
- `py0 = clamp(floor(dh - y1 * sy), 0, dh)`, `py1 = clamp(ceil(dh - y0 * sy), py0, dh)`
- `blit_x0 = max(px0 - margin_px, 0)`, `blit_y0 = max(py0 - margin_px, 0)`
- `blit_x1 = min(px1 + margin_px, dw)`, `blit_y1 = min(py1 + margin_px, dh)`

---

## 3. Portable GLSL ES 3.00 Shaders & WebGL2 Executor Guide

The four shader files under `shaders/es300/` (`main.vert.glsl`, `main.frag.glsl`, `kawase.vert.glsl`, `kawase.frag.glsl`) are read at compile/include time (with `Base.include_dependency` for precompile invalidation) so `--trim=safe` and WasmGC builds perform zero runtime file I/O. Native OpenGL 3.3 Core (`GPU_SHADER_GL330`) is derived from the exact same files by swapping `#version 300 es` + leading `precision ...;` lines for `#version 330 core`.

### Vertex Attributes & Uniform Bindings (Main Program)

- `aPos` (`location = 0`): `vec2` (`FLOAT`, stride `24`, offset `0`)
- `aUV` (`location = 1`): `vec2` (`FLOAT`, stride `24`, offset `8`)
- `aColor` (`location = 2`): `vec4` (`UNSIGNED_BYTE`, normalized `true`, stride `24`, offset `16`)
- `aMode` (`location = 3`): `float` (`FLOAT`, stride `24`, offset `20`)
- Uniforms: `uViewport` (`vec2(viewport_w, viewport_h)`), `uAtlas` (`0`, `R8` `LINEAR`), `uImage` (`1`, `RGBA8` `NEAREST`), `uSdfParams` (`2`, `RGBA32F` `NEAREST`, `192 × 64`), `uBackdrop` (`3`, `RGBA8` `LINEAR`, level 0 of Kawase pyramid), `uBackdropReady` (`int`), `uRClipParam` (`int`).

### WebGL2 Notes

- **Texture swizzle:** `Texture2D.pixels` stores `ARGB8888` `UInt32` values (little-endian bytes `[B, G, R, A]`). WebGL2 lacks `GL_BGRA`, so swizzle `[B, G, R, A] -> [R, G, B, A]` into a staging `Uint8Array` when `GPU_TEX_FLAG_DIRTY` is set.
- **Dual Kawase pass loop:** For each `GpuBatchRecord` with `blur_op > 0`, look up `op = blur_ops[blur_op]`, blit `blit_x0..y1` from the draw framebuffer into pyramid level `0`, run `op.levels` downsample passes (`uPassDir = 0`, `uHalfPixel = (1/src_w, 1/src_h)`, `uOffset = op.offset`) then `op.levels` upsample passes (`uPassDir = 1`, `uHalfPixel = (0.5/src_w, 0.5/src_h)`), bind level `0` to `uBackdrop` (`TEXTURE3`) with `uBackdropReady = 1`, and restore viewport/scissor/program/VAO before `drawElements`.

---

## 4. Versioning & Future Extensions (#79, #80)

- **`version_major.version_minor`:** `version_major = 1` changes only on breaking layout changes. Additive header fields (`header_bytes > 128`) or optional extensions bump `version_minor`.
- **Extensions:** Unknown entries in `GpuExtEntry` with `GPU_EXT_FLAG_REQUIRED == 0` are safely skipped; unknown entries with `GPU_EXT_FLAG_REQUIRED == 1` are rejected by [`gpu_validate_buffer`](@ref).
  - `#79` (Layer Cache): advisory `"DRTR"` (`0x52545244`) carrying cache mode and dirty rects.
  - `#80` (Scroll-Blit & Retained Layers): advisory `"SCLB"` (`0x424C4353`) for scroll-blit hints and `"LAYR"` (`0x5259414C`) for retained offscreen layer targets.
