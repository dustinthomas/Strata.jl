# Core concrete `isbits` types for Strata.
# All coordinates are Float32 and colors are packed ARGB8888 UInt32 so every
# primitive, style, and command is stack-allocated with zero heap boxing.

"""
    Vec2(x::Float32, y::Float32)

Immutable 2D `Float32` vector (`isbits`). Supports `+`, `-`, scalar `*`, [`dot2`](@ref), and [`len2`](@ref).

# Stable fields

`x` and `y` are the supported surface.

# Do not read or construct positionally

Field order is not a constructor contract. Construct with `Vec2(x, y)`.
"""
struct Vec2
    x::Float32
    y::Float32
end

@inline Base.:+(a::Vec2, b::Vec2) = Vec2(a.x + b.x, a.y + b.y)
@inline Base.:-(a::Vec2, b::Vec2) = Vec2(a.x - b.x, a.y - b.y)
@inline Base.:*(a::Vec2, s::Float32) = Vec2(a.x * s, a.y * s)
@inline Base.:*(s::Float32, a::Vec2) = Vec2(a.x * s, a.y * s)

"""
    dot2(a::Vec2, b::Vec2) -> Float32

Compute the 2D Euclidean dot product `a.x * b.x + a.y * b.y` (`0 B` allocation).
"""
@inline dot2(a::Vec2, b::Vec2)::Float32 = a.x * b.x + a.y * b.y

"""
    len2(a::Vec2) -> Float32

Compute the Euclidean length `sqrt(a.x^2 + a.y^2)` of vector `a` (`0 B` allocation).
"""
@inline len2(a::Vec2)::Float32 = sqrt(a.x * a.x + a.y * a.y)

"""
    ColorRGBA(argb::UInt32)

Packed ARGB8888 color (`isbits`, matching `SDL_PIXELFORMAT_ARGB8888` on little-endian).
Construct with [`rgba`](@ref) and inspect channels via [`color_r`](@ref), [`color_g`](@ref),
[`color_b`](@ref), [`color_a`](@ref), or [`with_alpha`](@ref).

# Stable fields

`argb` is the only field. The pack order is ARGB8888: bits 31–24 alpha, 23–16 red, 15–8 green, 7–0 blue, the same order [`rgba`](@ref) writes. Do not shift `argb` yourself.

# Do not read or construct positionally

Construct with [`rgba`](@ref). Do not invent a channel-wise positional constructor.
"""
struct ColorRGBA
    argb::UInt32
end

"""
    rgba(r, g, b, a = 255) -> ColorRGBA

Pack 8-bit red, green, blue, and alpha channels into a [`ColorRGBA`](@ref).
`Int` arguments are clamped to `0..255`.

# Examples
```jldoctest
julia> c = rgba(255, 128, 0); (color_r(c), color_g(c), color_b(c), color_a(c))
(0x000000ff, 0x00000080, 0x00000000, 0x000000ff)
```
"""
@inline function rgba(r::UInt8, g::UInt8, b::UInt8, a::UInt8 = 0xff)::ColorRGBA
    ColorRGBA((UInt32(a) << 24) | (UInt32(r) << 16) | (UInt32(g) << 8) | UInt32(b))
end

@inline function rgba(r::Int, g::Int, b::Int, a::Int = 255)::ColorRGBA
    rgba(UInt8(clamp(r, 0, 255)), UInt8(clamp(g, 0, 255)),
         UInt8(clamp(b, 0, 255)), UInt8(clamp(a, 0, 255)))
end

"""
    color_a(c::ColorRGBA) -> UInt32

Extract the 8-bit alpha channel (`0..255`) from `c` as `UInt32`.
"""
@inline color_a(c::ColorRGBA)::UInt32 = (c.argb >> 24) & 0x000000ff

"""
    color_r(c::ColorRGBA) -> UInt32

Extract the 8-bit red channel (`0..255`) from `c` as `UInt32`.
"""
@inline color_r(c::ColorRGBA)::UInt32 = (c.argb >> 16) & 0x000000ff

"""
    color_g(c::ColorRGBA) -> UInt32

Extract the 8-bit green channel (`0..255`) from `c` as `UInt32`.
"""
@inline color_g(c::ColorRGBA)::UInt32 = (c.argb >> 8) & 0x000000ff

"""
    color_b(c::ColorRGBA) -> UInt32

Extract the 8-bit blue channel (`0..255`) from `c` as `UInt32`.
"""
@inline color_b(c::ColorRGBA)::UInt32 = c.argb & 0x000000ff

"""
    with_alpha(c::ColorRGBA, a::UInt8) -> ColorRGBA

Return a copy of `c` with its alpha channel replaced by `a`.
"""
@inline function with_alpha(c::ColorRGBA, a::UInt8)::ColorRGBA
    ColorRGBA((c.argb & 0x00ffffff) | (UInt32(a) << 24))
end

"""
    ClipRect(x0::Int32, y0::Int32, x1::Int32, y1::Int32)

Integer scissor rectangle (`isbits`) with inclusive top-left `(x0, y0)` and exclusive bottom-right `(x1, y1)`.
"""
struct ClipRect
    x0::Int32
    y0::Int32
    x1::Int32 # exclusive
    y1::Int32 # exclusive
end

# ---------------------------------------------------------------------------
# Concrete Styles (multiple-dispatch second axis)
# ---------------------------------------------------------------------------

"""
    AbstractStyle

Abstract supertype for concrete `isbits` drawing styles ([`Fill`](@ref), [`Stroke`](@ref),
[`DrawPanelStyle`](@ref), [`DrawButtonStyle`](@ref), [`DrawProgressBarStyle`](@ref)).
"""
abstract type AbstractStyle end

"""
    Fill(color::ColorRGBA)

Solid-fill style (`isbits`, [`AbstractStyle`](@ref)) passed to [`draw!`](@ref).
"""
struct Fill <: AbstractStyle
    color::ColorRGBA
end

"""
    Stroke(color::ColorRGBA, width::Float32 = 1.0f0)

Outline stroke style (`isbits`, [`AbstractStyle`](@ref)) passed to [`draw!`](@ref).
"""
struct Stroke <: AbstractStyle
    color::ColorRGBA
    width::Float32
end

@inline Stroke(color::ColorRGBA) = Stroke(color, 1.0f0)

# ---------------------------------------------------------------------------
# Concrete Graphics Primitives (all `isbits`, Float32)
# ---------------------------------------------------------------------------

"""
    AbstractPrimitive

Abstract supertype for concrete `isbits` 2D graphics primitives dispatched by [`draw!`](@ref).
"""
abstract type AbstractPrimitive end

"""
    Rect(x::Float32, y::Float32, w::Float32, h::Float32)

Axis-aligned rectangle primitive (`isbits`) at `(x, y)` with size `(w, h)`.

# Stable fields

`x`, `y`, `w`, and `h` are the supported surface.

# Do not read or construct positionally

Field order is not a constructor contract beyond `Rect(x, y, w, h)`.
"""
struct Rect <: AbstractPrimitive
    x::Float32
    y::Float32
    w::Float32
    h::Float32
end

"""
    RoundedRect(x::Float32, y::Float32, w::Float32, h::Float32, radius::Float32)

Axis-aligned rectangle with uniform corner `radius` (`isbits`).
"""
struct RoundedRect <: AbstractPrimitive
    x::Float32
    y::Float32
    w::Float32
    h::Float32
    radius::Float32
end

"""
    Circle(cx::Float32, cy::Float32, radius::Float32)

Circle primitive (`isbits`) centered at `(cx, cy)` with `radius`.
"""
struct Circle <: AbstractPrimitive
    cx::Float32
    cy::Float32
    radius::Float32
end

"""
    Line(p0::Vec2, p1::Vec2)
    Line(x0::Float32, y0::Float32, x1::Float32, y1::Float32)

Line segment primitive (`isbits`) from `p0` to `p1`.
"""
struct Line <: AbstractPrimitive
    p0::Vec2
    p1::Vec2
end

@inline Line(x0::Float32, y0::Float32, x1::Float32, y1::Float32) =
    Line(Vec2(x0, y0), Vec2(x1, y1))

"""
    Triangle(p0::Vec2, p1::Vec2, p2::Vec2)

Triangle primitive (`isbits`) with vertices `p0`, `p1`, `p2`.
"""
struct Triangle <: AbstractPrimitive
    p0::Vec2
    p1::Vec2
    p2::Vec2
end

"""
    Glyph(x::Float32, y::Float32, scale::Float32, code::UInt8)

Built-in 5×7 bitmap ASCII glyph primitive (`isbits`) at `(x, y)` with integer `scale`.
"""
struct Glyph <: AbstractPrimitive
    x::Float32
    y::Float32
    scale::Float32
    code::UInt8
end

@enum FontSlot::UInt8 begin
    FONT_REGULAR = 0x00
    FONT_MONO    = 0x01
    FONT_BOLD    = 0x02
end
"""
    FontSlot
    FONT_REGULAR
    FONT_MONO
    FONT_BOLD

Font slot selector (`UInt8` enum) for [`SDFGlyph`](@ref) and [`SDFFontAtlas`](@ref).
"""
FontSlot, FONT_REGULAR, FONT_MONO, FONT_BOLD

"""
    SDFGlyph(x::Float32, y::Float32, size_px::Float32, code::UInt8, slot::UInt8 = UInt8(FONT_REGULAR))

Signed-distance-field glyph primitive (`isbits`) referencing glyph index `code` in [`FontSlot`](@ref) `slot`.
"""
struct SDFGlyph <: AbstractPrimitive
    x::Float32
    y::Float32
    size_px::Float32
    code::UInt8
    slot::UInt8
end

@inline SDFGlyph(x::Float32, y::Float32, size_px::Float32, code::UInt8) =
    SDFGlyph(x, y, size_px, code, UInt8(FONT_REGULAR))

"""
    Texture2D(w::Int, h::Int)

Mutable 2D ARGB8888 pixel buffer (`Vector{UInt32}`) with monotonic `version` counter for GPU upload caching.
Call [`texture_mark_dirty!`](@ref) after writing pixels via [`texture_set_pixel!`](@ref) or directly into `pixels`.

# Stable fields

`pixels`, `width`, `height`, and `version` are the supported surface. Write `pixels`, then call [`texture_mark_dirty!`](@ref).

# Do not read or construct positionally

Construct with `Texture2D(w, h)`.
"""
mutable struct Texture2D
    pixels::Vector{UInt32}
    width::Int32
    height::Int32
    version::UInt64
end

function Texture2D(w::Int, h::Int)
    iw = max(w, 1)
    ih = max(h, 1)
    return Texture2D(zeros(UInt32, iw * ih), Int32(iw), Int32(ih), UInt64(1))
end

"""
    texture_mark_dirty!(t::Texture2D)

Increment `t.version` so rendering backends re-upload modified pixel data (`0 B` allocation).
"""
@inline function texture_mark_dirty!(t::Texture2D)::Nothing
    t.version += UInt64(1)
    return nothing
end

"""
    texture_set_pixel!(t::Texture2D, x::Int, y::Int, c::ColorRGBA)

Set 1-based pixel `(x, y)` of `t` to `c` (out-of-bounds writes are safely ignored, `0 B` allocation).
"""
@inline function texture_set_pixel!(t::Texture2D, x::Int, y::Int, c::ColorRGBA)::Nothing
    (x < 1 || x > Int(t.width) || y < 1 || y > Int(t.height)) && return nothing
    @inbounds t.pixels[(y - 1) * Int(t.width) + x] = c.argb
    return nothing
end

"""
    ImageQuad(x::Float32, y::Float32, w::Float32, h::Float32, tex_slot::UInt16)

Textured quad primitive (`isbits`) referencing texture slot `tex_slot` in a [`DrawList`](@ref).
"""
struct ImageQuad <: AbstractPrimitive
    x::Float32
    y::Float32
    w::Float32
    h::Float32
    tex_slot::UInt16
end

"""
    SpriteQuad(x::Float32, y::Float32, w::Float32, h::Float32, tex_slot::UInt16, u0::Float32, v0::Float32, u1::Float32, v1::Float32, angle::Float32)

Rotated, UV-subrect textured quad primitive (`isbits`) referencing texture slot `tex_slot` in a [`DrawList`](@ref).
Supports horizontal/vertical flipping via `u0 > u1` or `v0 > v1`, and rotation in radians around its center.
"""
struct SpriteQuad <: AbstractPrimitive
    x::Float32
    y::Float32
    w::Float32
    h::Float32
    tex_slot::UInt16
    u0::Float32
    v0::Float32
    u1::Float32
    v1::Float32
    angle::Float32
end

@inline function _pack_uv_pair(u::Float32, v::Float32)::Float32
    uq = UInt32(clamp(unsafe_trunc(Int32, floor(u * 8192.0f0 + 0.5f0)), Int32(0), Int32(8192)))
    vq = UInt32(clamp(unsafe_trunc(Int32, floor(v * 8192.0f0 + 0.5f0)), Int32(0), Int32(8192)))
    return reinterpret(Float32, UInt32(0x3000_0000) | (vq << 14) | uq)
end

@inline function _unpack_uv_pair(packed::Float32)::Tuple{Float32, Float32}
    bits = reinterpret(UInt32, packed)
    u = Float32(bits & UInt32(0x3fff)) * (1.0f0 / 8192.0f0)
    v = Float32((bits >> 14) & UInt32(0x3fff)) * (1.0f0 / 8192.0f0)
    return (u, v)
end

# ---------------------------------------------------------------------------
# Glassmorphism primitives & styles (ADR-0015, tracking issue #54)
#
# Every type is isbits. Each primitive/style is encoded into the existing 36-byte DrawCommand:
#
#   CMD_FILL_GRADIENT_RECT            p0..p3 rect, p4 radius, p5 end color (ARGB bits),
#                                     color = start color, extra = angle (q8), _pad1 bit0 = dither
#   CMD_STROKE_GRADIENT_ROUNDED_RECT  same, aux = stroke width
#   CMD_DROP_SHADOW / CMD_GLOW_RECT   p0..p3 caster rect, aux radius, p4 blur, p5 spread,
#                                     color, extra bit0 = knock out caster, _pad1/_pad2 = dx/dy (Int8 px)
#   CMD_BLUR_BACKDROP                 p0..p3 rect, aux radius, p4 blur radius, p5 grain,
#                                     color = tint, extra bit0 = reuse snapshot, bits1-2 = quality cap,
#                                     _pad1 = saturation (128 = 1.0x), _pad2 = fallback alpha
#   CMD_SET_ROUNDED_CLIP              p0..p3 rect, aux radius
# ---------------------------------------------------------------------------

const GLASS_FLAG_DITHER   = 0x01  # gradient commands: _pad1 bit 0
const GLASS_FLAG_KNOCKOUT = 0x01  # shadow / glow commands: extra bit 0
const GLASS_FLAG_REUSE    = 0x01  # backdrop blur: extra bit 0 (reuse previous snapshot)
const GLASS_BLUR_QUALITY_SHIFT = 0x01  # backdrop blur: extra bits 1-2 hold the quality cap (0 = auto)

"""
    GradientFill(start::ColorRGBA, stop::ColorRGBA, angle::Float32, dither::Bool)
    GradientFill(start::ColorRGBA, stop::ColorRGBA)

Two-stop linear gradient style for a [`RoundedRect`](@ref) (`isbits`). `angle` is in radians,
measured so that `0` runs top to bottom and `pi/2` left to right; it is stored quantized to 256 steps.
"""
struct GradientFill <: AbstractStyle
    start::ColorRGBA
    stop::ColorRGBA
    angle::Float32
    dither::Bool
end
@inline GradientFill(start::ColorRGBA, stop::ColorRGBA) = GradientFill(start, stop, 0.0f0, true)

"""
    GradientStroke(start::ColorRGBA, stop::ColorRGBA, width::Float32, angle::Float32)

Two-stop linear gradient stroke style for a [`RoundedRect`](@ref) (`isbits`), used for specular hairline
borders. Angle convention as in `GradientFill`.
"""
struct GradientStroke <: AbstractStyle
    start::ColorRGBA
    stop::ColorRGBA
    width::Float32
    angle::Float32
end

"""
    DropShadow(x, y, w, h, radius, blur, spread, dx, dy, knockout)

Analytic rounded-box drop shadow primitive (`isbits`) drawn with `Fill(color)`. The caster rect is
`(x, y, w, h)`; `dx`/`dy` offset the shadow in whole pixels (clamped to -128..127). With `knockout`
the caster interior is left clear so translucent glass is not darkened.
"""
struct DropShadow <: AbstractPrimitive
    x::Float32
    y::Float32
    w::Float32
    h::Float32
    radius::Float32
    blur::Float32
    spread::Float32
    dx::Float32
    dy::Float32
    knockout::Bool
end

"""
    GlowRect(x, y, w, h, radius, blur, spread, knockout)

Outer glow primitive (`isbits`) drawn with `Fill(color)`: the same shader as `DropShadow`
with zero offset.
"""
struct GlowRect <: AbstractPrimitive
    x::Float32
    y::Float32
    w::Float32
    h::Float32
    radius::Float32
    blur::Float32
    spread::Float32
    knockout::Bool
end

"""
    BackdropBlur(x, y, w, h, radius, blur, grain, saturation, fallback_alpha, quality, reuse)

Backdrop blur primitive (`isbits`) drawn with `Fill(tint)`. On OpenGL it blurs what was drawn behind
the rounded rect; CPU backends draw the tint at `fallback_alpha` instead. `saturation` 1.0 is neutral,
`quality` 0 means automatic, `reuse` re-uses the previous snapshot.
"""
struct BackdropBlur <: AbstractPrimitive
    x::Float32
    y::Float32
    w::Float32
    h::Float32
    radius::Float32
    blur::Float32
    grain::Float32
    saturation::Float32
    fallback_alpha::UInt8
    quality::UInt8
    reuse::Bool
end

"""
    RoundedClip(x::Float32, y::Float32, w::Float32, h::Float32, radius::Float32)

Rounded-rectangle clip primitive (`isbits`), emitted with [`set_rounded_clip!`](@ref).
"""
struct RoundedClip <: AbstractPrimitive
    x::Float32
    y::Float32
    w::Float32
    h::Float32
    radius::Float32
end

# Non-finite or negative magnitudes never reach a backend loop bound.
@inline _glass_mag(v::Float32)::Float32 = (isfinite(v) && v > 0.0f0) ? v : 0.0f0

"""
    GlassStyle(; tint, blur_radius, saturation, grain, radius, border_hi, border_lo, border_width, shadow_color, shadow_blur, shadow_dx, shadow_dy, shadow_spread, glow_color, glow_blur, glow_spread, fallback_alpha, blur_quality, reuse_backdrop)

Concrete `isbits` style descriptor for frosted-glass panels ([`draw_glass!`](@ref),
[`begin_glass_panel!`](@ref), [`ui_glass_panel!`](@ref)). Derive theme-matched defaults via
[`glass_style`](@ref).

# Fields & Defaults
- `tint::ColorRGBA = rgba(24, 34, 56, 115)`: translucent tint composited over the blurred backdrop (and used for the gradient sheen).
- `blur_radius::Float32 = 16.0f0`: Dual-Kawase backdrop blur radius in logical px on OpenGL (`0` skips backdrop blur).
- `saturation::Float32 = 1.25f0`: backdrop saturation multiplier (`0.0..2.0`, `1.0` neutral; `NaN` sanitizes to `1.0`).
- `grain::Float32 = 0.015f0`: frost noise amplitude (`0.0..0.1`).
- `radius::Float32 = 12.0f0`: corner radius in logical px.
- `border_hi::ColorRGBA = rgba(255, 255, 255, 118)`: top-left specular hairline color.
- `border_lo::ColorRGBA = rgba(255, 255, 255, 10)`: bottom-right specular hairline color.
- `border_width::Float32 = 1.0f0`: specular border width in logical px (`0` skips stroke).
- `shadow_color::ColorRGBA = rgba(0, 0, 0, 96)`: drop shadow color (`alpha == 0` skips shadow).
- `shadow_blur::Float32 = 18.0f0`: shadow blur radius in logical px.
- `shadow_dx::Float32 = 0.0f0`, `shadow_dy::Float32 = 6.0f0`: shadow offset in logical px (clamped to `-128..127`).
- `shadow_spread::Float32 = 0.0f0`: signed shadow spread in logical px.
- `glow_color::ColorRGBA = rgba(0, 0, 0, 0)`: outer glow color (`alpha == 0` skips glow).
- `glow_blur::Float32 = 0.0f0`: outer glow blur radius in logical px.
- `glow_spread::Float32 = 0.0f0`: signed outer glow spread in logical px.
- `fallback_alpha::UInt8 = 0xd8`: tint alpha used on CPU / Tiled CPU and over-budget OpenGL paths.
- `blur_quality::UInt8 = 0x00`: Dual-Kawase level cap (`0x00` auto, `0x01..0x03` capped).
- `reuse_backdrop::Bool = false`: reuse the previous backdrop blur snapshot for sibling cards in a layer.

Non-finite and out-of-range numeric inputs are sanitized on construction (`0 B` allocation).

# Stable fields

Every field listed above is the supported surface. Build a value with the keyword constructor or with [`glass_style`](@ref).

# Do not read or construct positionally

Field order is not a constructor contract. Use the keyword constructor.
"""
struct GlassStyle
    tint::ColorRGBA
    blur_radius::Float32
    saturation::Float32
    grain::Float32
    radius::Float32
    border_hi::ColorRGBA
    border_lo::ColorRGBA
    border_width::Float32
    shadow_color::ColorRGBA
    shadow_blur::Float32
    shadow_dx::Float32
    shadow_dy::Float32
    shadow_spread::Float32
    glow_color::ColorRGBA
    glow_blur::Float32
    glow_spread::Float32
    fallback_alpha::UInt8
    blur_quality::UInt8
    reuse_backdrop::Bool

    @inline function GlassStyle(
        tint::ColorRGBA,
        blur_radius::Float32,
        saturation::Float32,
        grain::Float32,
        radius::Float32,
        border_hi::ColorRGBA,
        border_lo::ColorRGBA,
        border_width::Float32,
        shadow_color::ColorRGBA,
        shadow_blur::Float32,
        shadow_dx::Float32,
        shadow_dy::Float32,
        shadow_spread::Float32,
        glow_color::ColorRGBA,
        glow_blur::Float32,
        glow_spread::Float32,
        fallback_alpha::UInt8,
        blur_quality::UInt8,
        reuse_backdrop::Bool,
    )
        sat = isfinite(saturation) ? clamp(saturation, 0.0f0, 2.0f0) : 1.0f0
        gr = clamp(_glass_mag(grain), 0.0f0, 0.1f0)
        sdx = isfinite(shadow_dx) ? clamp(shadow_dx, -128.0f0, 127.0f0) : 0.0f0
        sdy = isfinite(shadow_dy) ? clamp(shadow_dy, -128.0f0, 127.0f0) : 0.0f0
        ssp = isfinite(shadow_spread) ? shadow_spread : 0.0f0
        gsp = isfinite(glow_spread) ? glow_spread : 0.0f0
        return new(
            tint,
            _glass_mag(blur_radius),
            sat,
            gr,
            _glass_mag(radius),
            border_hi,
            border_lo,
            _glass_mag(border_width),
            shadow_color,
            _glass_mag(shadow_blur),
            sdx,
            sdy,
            ssp,
            glow_color,
            _glass_mag(glow_blur),
            gsp,
            fallback_alpha,
            min(blur_quality, 0x03),
            reuse_backdrop,
        )
    end
end

@inline function GlassStyle(;
    tint::ColorRGBA = rgba(24, 34, 56, 115),
    blur_radius::Float32 = 16.0f0,
    saturation::Float32 = 1.25f0,
    grain::Float32 = 0.015f0,
    radius::Float32 = 12.0f0,
    border_hi::ColorRGBA = rgba(255, 255, 255, 118),
    border_lo::ColorRGBA = rgba(255, 255, 255, 10),
    border_width::Float32 = 1.0f0,
    shadow_color::ColorRGBA = rgba(0, 0, 0, 96),
    shadow_blur::Float32 = 18.0f0,
    shadow_dx::Float32 = 0.0f0,
    shadow_dy::Float32 = 6.0f0,
    shadow_spread::Float32 = 0.0f0,
    glow_color::ColorRGBA = rgba(0, 0, 0, 0),
    glow_blur::Float32 = 0.0f0,
    glow_spread::Float32 = 0.0f0,
    fallback_alpha::UInt8 = 0xd8,
    blur_quality::UInt8 = 0x00,
    reuse_backdrop::Bool = false,
)
    return GlassStyle(
        tint, blur_radius, saturation, grain, radius,
        border_hi, border_lo, border_width,
        shadow_color, shadow_blur, shadow_dx, shadow_dy, shadow_spread,
        glow_color, glow_blur, glow_spread,
        fallback_alpha, blur_quality, reuse_backdrop,
    )
end

# Bits-in-Float32 transport: the value is only ever copied/reinterpreted, never used in arithmetic.
@inline _color_to_f32(c::ColorRGBA)::Float32 = reinterpret(Float32, c.argb)
@inline _f32_to_color(f::Float32)::ColorRGBA = ColorRGBA(reinterpret(UInt32, f))

# Gradient angle: radians -> 0..255 (2*pi/256 per step); non-finite -> 0. Reduced to one turn first,
# so huge angles cannot overflow the integer conversion.
@inline function _pack_angle_q8(angle::Float32)::UInt8
    isfinite(angle) || return 0x00
    turns = angle * (1.0f0 / 6.2831855f0)
    turns -= floor(turns)
    q = unsafe_trunc(Int32, floor(turns * 256.0f0 + 0.5f0))
    return UInt8(q & Int32(0xff))
end
@inline _unpack_angle_q8(q::UInt8)::Float32 = Float32(q) * (6.2831855f0 / 256.0f0)

# Saturation 1.0 -> 128 (0..255 => 0.0..~2.0); NaN -> neutral.
@inline function _pack_saturation(s::Float32)::UInt8
    isnan(s) && return 0x80
    return UInt8(clamp(unsafe_trunc(Int32, floor(clamp(s, 0.0f0, 2.0f0) * 128.0f0 + 0.5f0)), Int32(0), Int32(255)))
end
@inline _unpack_saturation(q::UInt8)::Float32 = Float32(q) * (1.0f0 / 128.0f0)

# Whole-pixel signed offset stored in a UInt8 pad byte; non-finite -> 0.
@inline function _pack_i8_px(v::Float32)::UInt8
    isfinite(v) || return 0x00
    return reinterpret(UInt8, unsafe_trunc(Int8, clamp(floor(v + 0.5f0), -128.0f0, 127.0f0)))
end
@inline _unpack_i8_px(q::UInt8)::Float32 = Float32(reinterpret(Int8, q))

# Shared linear gradient & deterministic PCG dither helpers (ADR-0015 D2; unexported).
struct _GradientParams
    cx::Float32
    cy::Float32
    dx::Float32
    dy::Float32
    inv_span::Float32
    r0::Float32
    g0::Float32
    b0::Float32
    a0::Float32
    dr::Float32
    dg::Float32
    db::Float32
    da::Float32
end

@inline function _gradient_params(x::Float32, y::Float32, w::Float32, h::Float32,
                                  c0::ColorRGBA, c1::ColorRGBA, angle_q8::UInt8)::_GradientParams
    hw = w * 0.5f0
    hh = h * 0.5f0
    cx = x + hw
    cy = y + hh
    dx, dy = sincospi(Float32(angle_q8) * 0.0078125f0)
    half_ext = abs(dx) * hw + abs(dy) * hh
    inv_span = half_ext > 1.0f-6 ? (0.5f0 / half_ext) : 0.0f0
    r0 = Float32(color_r(c0))
    g0 = Float32(color_g(c0))
    b0 = Float32(color_b(c0))
    a0 = Float32(color_a(c0))
    return _GradientParams(
        cx, cy, dx, dy, inv_span,
        r0, g0, b0, a0,
        Float32(color_r(c1)) - r0,
        Float32(color_g(c1)) - g0,
        Float32(color_b(c1)) - b0,
        Float32(color_a(c1)) - a0,
    )
end

@inline function _gradient_t(gp::_GradientParams, px::Float32, py::Float32)::Float32
    proj = (px - gp.cx) * gp.dx + (py - gp.cy) * gp.dy
    t = proj * gp.inv_span + 0.5f0
    return isfinite(t) ? clamp(t, 0.0f0, 1.0f0) : 0.0f0
end

@inline function _pcg_hash(v::UInt32)::UInt32
    state = v * UInt32(747796405) + UInt32(2891336453)
    word = ((state >> ((state >> UInt32(28)) + UInt32(4))) ⊻ state) * UInt32(277803737)
    return (word >> UInt32(22)) ⊻ word
end

@inline function _glass_dither(px::UInt32, py::UInt32)::Float32
    h = _pcg_hash(px + _pcg_hash(py))
    return (Float32(h >> UInt32(9)) + 0.5f0) * (1.0f0 / 8388608.0f0) - 0.5f0
end
@inline _glass_dither(px::Int, py::Int)::Float32 = _glass_dither(px % UInt32, py % UInt32)

@inline _quant_u8(v::Float32)::UInt32 = unsafe_trunc(UInt32, clamp(floor(v + 0.5f0), 0.0f0, 255.0f0))

@inline function _gradient_eval_argb(gp::_GradientParams, t::Float32, dither::Float32 = 0.0f0)::Tuple{UInt32, UInt32}
    r = _quant_u8(gp.r0 + gp.dr * t + dither)
    g = _quant_u8(gp.g0 + gp.dg * t + dither)
    b = _quant_u8(gp.b0 + gp.db * t + dither)
    a = _quant_u8(gp.a0 + gp.da * t + dither)
    return ((a << 24) | (r << 16) | (g << 8) | b, a)
end

@inline function _clamp_i32_floor(v::Float32, lo::Int32, hi::Int32)::Int32
    isfinite(v) || return lo
    fv = floor(v)
    fv <= Float32(lo) && return lo
    fv >= Float32(hi) && return hi
    return unsafe_trunc(Int32, fv)
end

@inline function _clamp_i32_ceil(v::Float32, lo::Int32, hi::Int32)::Int32
    isfinite(v) || return lo
    fv = ceil(v)
    fv <= Float32(lo) && return lo
    fv >= Float32(hi) && return hi
    return unsafe_trunc(Int32, fv)
end

const _GLASS_SQRT2 = sqrt(2.0f0)

# Abramowitz & Stegun 7.1.27 rational erf approximation (Float32; max error <= 5e-4).
@inline function _glass_erf_approx(x::Float32)::Float32
    t = abs(x)
    p = 1.0f0 + t * (0.278393f0 + t * (0.230389f0 + t * (0.000972f0 + t * 0.078108f0)))
    p2 = p * p
    y = 1.0f0 - 1.0f0 / (p2 * p2)
    return x < 0.0f0 ? -y : y
end

@inline _glass_erfc_approx(x::Float32)::Float32 = 1.0f0 - _glass_erf_approx(x)

# Signed distance from pixel centre (px, py) to rounded box centred at (cx, cy) with
# half-size (hx, hy) and corner radius r (matches GLSL: q = abs(p - c) - h + r).
@inline function _glass_rounded_box_sdf(px::Float32, py::Float32,
                                        cx::Float32, cy::Float32,
                                        hx::Float32, hy::Float32, r::Float32)::Float32
    qx = abs(px - cx) - hx + r
    qy = abs(py - cy) - hy + r
    ox = max(qx, 0.0f0)
    oy = max(qy, 0.0f0)
    return sqrt(ox * ox + oy * oy) + min(max(qx, qy), 0.0f0) - r
end

# Analytic Gaussian-CDF shadow coverage: 0.5 * erfc(d / (sigma * sqrt(2))).
@inline function _shadow_coverage(d::Float32, sigma::Float32)::Float32
    isnan(d) && return 0.0f0
    s = (isfinite(sigma) && sigma > 1.0f-3) ? sigma : 1.0f-3
    return clamp(0.5f0 * _glass_erfc_approx(d / (s * _GLASS_SQRT2)), 0.0f0, 1.0f0)
end

# Un-offset caster interior knockout mask: 1 - clamp(0.5 - d_caster, 0, 1).
@inline function _shadow_knockout(px::Float32, py::Float32,
                                  ccx::Float32, ccy::Float32,
                                  chx::Float32, chy::Float32, rc::Float32)::Float32
    d_caster = _glass_rounded_box_sdf(px, py, ccx, ccy, chx, chy, rc)
    return 1.0f0 - clamp(0.5f0 - d_caster, 0.0f0, 1.0f0)
end

# Infinity-safe bbox clamps: -Inf clamps to lo, +Inf clamps to hi, NaN clamps to lo.
# Unlike _clamp_i32_ceil (which maps +Inf to lo), huge blur pads (3*sigma+1 -> +Inf32)
# clamp cleanly to the active clip/framebuffer bounds without collapsing or overflowing.
@inline function _clamp_i32_floor_inf(v::Float32, lo::Int32, hi::Int32)::Int32
    isnan(v) && return lo
    v <= Float32(lo) && return lo
    v >= Float32(hi) && return hi
    return unsafe_trunc(Int32, floor(v))
end

@inline function _clamp_i32_ceil_inf(v::Float32, lo::Int32, hi::Int32)::Int32
    isnan(v) && return lo
    v <= Float32(lo) && return lo
    v >= Float32(hi) && return hi
    return unsafe_trunc(Int32, ceil(v))
end

# ---------------------------------------------------------------------------
# Flat Reusable Command Buffer (Dear ImGui / Skia style)
# Eliminates heterogeneous Vector{AbstractPrimitive} boxing & dynamic dispatch.
# ---------------------------------------------------------------------------

@enum CmdKind::UInt8 begin
    CMD_FILL_RECT = 0x01
    CMD_STROKE_RECT = 0x02
    CMD_FILL_ROUNDED_RECT = 0x03
    CMD_STROKE_ROUNDED_RECT = 0x04
    CMD_FILL_CIRCLE = 0x05
    CMD_STROKE_CIRCLE = 0x06
    CMD_STROKE_LINE = 0x07
    CMD_FILL_TRIANGLE = 0x08
    CMD_STROKE_TRIANGLE = 0x09
    CMD_GLYPH = 0x0a
    CMD_SET_CLIP = 0x0b
    CMD_RESET_CLIP = 0x0c
    CMD_SDF_GLYPH = 0x0d
    CMD_IMAGE_QUAD = 0x0e
    CMD_SPRITE_QUAD = 0x0f
    # Glassmorphism commands (ADR-0015, tracking issue #54). Unexported; backends that do not
    # implement a kind ignore it, so the stack can land layer by layer.
    CMD_FILL_GRADIENT_RECT = 0x10
    CMD_STROKE_GRADIENT_ROUNDED_RECT = 0x11
    CMD_DROP_SHADOW = 0x12
    CMD_GLOW_RECT = 0x13
    CMD_BLUR_BACKDROP = 0x14
    CMD_SET_ROUNDED_CLIP = 0x15
    CMD_SCROLL_HINT = 0x16
end

const SCROLL_HINT_BEGIN = 0x01
const SCROLL_HINT_END = 0x02
"""
    CmdKind
    CMD_IMAGE_QUAD
    CMD_SPRITE_QUAD

Tagged command opcode (`UInt8` enum) stored inside [`DrawCommand`](@ref).
"""
CmdKind, CMD_IMAGE_QUAD, CMD_SPRITE_QUAD

"""
    DrawCommand

Fixed-size 36-byte `isbits` tagged command storing any primitive without heap boxing or dynamic dispatch.
`sizeof(DrawCommand)` is 36 and stays 36. Do not add, remove, or reorder a field. New commands reuse bits in this record.

Byte layout, little-endian: `p0`..`p5` (`Float32`, 24 bytes), `aux` (`Float32`), `color` (ARGB8888 `UInt32`), `kind` (`CmdKind` as `UInt8`), `extra` (`UInt8`), `_pad1` (`UInt8`), `_pad2` (`UInt8`).

Frozen map (`kind` selects the meaning):

- `CMD_FILL_RECT`: `p0` x, `p1` y, `p2` w, `p3` h, `color`.
- `CMD_STROKE_RECT`: same rect, `aux` stroke width.
- `CMD_FILL_ROUNDED_RECT`: rect in `p0`..`p3`, `aux` radius.
- `CMD_STROKE_ROUNDED_RECT`: rect in `p0`..`p3`, `p4` radius, `aux` stroke width.
- `CMD_FILL_CIRCLE`: `p0` cx, `p1` cy, `p2` radius.
- `CMD_STROKE_CIRCLE`: same, `aux` stroke width.
- `CMD_STROKE_LINE`: `p0`,`p1` start, `p2`,`p3` end, `aux` width.
- `CMD_FILL_TRIANGLE` / `CMD_STROKE_TRIANGLE`: vertices `(p0,p1)`, `(p2,p3)`, `(p4,p5)`; stroke width in `aux`.
- `CMD_GLYPH`: `p0` x, `p1` y, `aux` scale, `extra` ASCII code.
- `CMD_SDF_GLYPH`: `p0` x, `p1` y, `aux` size in px, `extra` glyph code, `_pad1` font slot.
- `CMD_SET_CLIP`: rect in `p0`..`p3`. `CMD_RESET_CLIP` carries no payload.
- `CMD_IMAGE_QUAD`: rect in `p0`..`p3`, tint in `color`, texture slot in `extra` (low) and `_pad1` (high).
- `CMD_SPRITE_QUAD`: rect in `p0`..`p3`, packed UV pairs in `p4` and `p5`, angle in `aux`, texture slot in `extra` and `_pad1`.
- `CMD_FILL_GRADIENT_RECT`: rect in `p0`..`p3`, radius in `p4`, end color bits in `p5`, start color in `color`, quantized angle in `extra`, dither flag in `_pad1` bit 0.
- `CMD_STROKE_GRADIENT_ROUNDED_RECT`: same, stroke width in `aux`.
- `CMD_DROP_SHADOW` / `CMD_GLOW_RECT`: caster rect in `p0`..`p3`, blur in `p4`, spread in `p5`, radius in `aux`, color in `color`, knockout in `extra` bit 0, pixel offset in `_pad1` and `_pad2` as `Int8` (`CMD_GLOW_RECT` stores a zero offset).
- `CMD_BLUR_BACKDROP`: rect in `p0`..`p3`, blur in `p4`, grain in `p5`, radius in `aux`, tint in `color`, reuse and quality in `extra`, saturation in `_pad1` (128 = 1.0), fallback alpha in `_pad2`.
- `CMD_SET_ROUNDED_CLIP`: rect in `p0`..`p3`, radius in `aux`.

`CMD_IMAGE_QUAD` and `CMD_SPRITE_QUAD` are the stable opcode names. The other numeric values are backend encoding and may gain aliases. They do not change the bytes above.

# Stable fields

The map above is the supported read for a custom backend. Read `p0`..`p5`, `aux`, `color`, `kind`, `extra`, `_pad1`, and `_pad2` by name.

# Do not read or construct positionally

`_pad1` and `_pad2` are frozen encoding, not spare padding and not a user knob. Do not construct a `DrawCommand` by field position from application code. Append with [`draw!`](@ref), [`set_clip!`](@ref), [`set_rounded_clip!`](@ref), [`reset_clip!`](@ref), or [`push_cmd!`](@ref).
"""
struct DrawCommand
    p0::Float32
    p1::Float32
    p2::Float32
    p3::Float32
    p4::Float32
    p5::Float32
    aux::Float32      # radius or stroke width or scale
    color::ColorRGBA
    kind::CmdKind
    extra::UInt8      # glyph ASCII code
    _pad1::UInt8
    _pad2::UInt8
end

"""
    DrawList(capacity::Int = 4096)

Reusable flat command buffer storing [`DrawCommand`](@ref)s and referenced [`Texture2D`](@ref) slots
for zero-allocation frame rendering across CPU, Tiled CPU, and OpenGL backends.

# Stable fields

None. Append with [`draw!`](@ref), [`push_cmd!`](@ref), and [`push_texture!`](@ref). Reset with [`reset!`](@ref). Read the live count with `length`.

# Do not read or construct positionally

`commands`, `count`, `textures`, and `tex_count` are the arena. Do not build a `DrawList` by field position. Construct with `DrawList(capacity)`.
"""
mutable struct DrawList
    commands::Vector{DrawCommand}
    count::Int32
    textures::Vector{Texture2D}
    tex_count::Int32
end

function DrawList(capacity::Int = 4096)
    cmds = Vector{DrawCommand}(undef, capacity)
    texs = Texture2D[]
    sizehint!(texs, 16)
    return DrawList(cmds, Int32(0), texs, Int32(0))
end

"""
    reset!(list::DrawList)

Reset `list` command and texture counts to zero without freeing capacity (`0 B` allocation).
"""
@inline function reset!(list::DrawList)::Nothing
    list.count = Int32(0)
    list.tex_count = Int32(0)
    return nothing
end

"""
    push_texture!(list::DrawList, tex::Texture2D) -> UInt16

Register `tex` in `list` (deduplicating by identity) and return its 1-based texture slot index.
"""
function push_texture!(list::DrawList, tex::Texture2D)::UInt16
    nt = Int(list.tex_count)
    @inbounds for i in 1:nt
        if list.textures[i] === tex
            return UInt16(i)
        end
    end
    idx = nt + 1
    if idx > length(list.textures)
        push!(list.textures, tex)
    else
        @inbounds list.textures[idx] = tex
    end
    list.tex_count = Int32(idx)
    return UInt16(idx)
end

"""
    push_cmd!(list::DrawList, cmd::DrawCommand)

Append a raw [`DrawCommand`](@ref) to `list` (`0 B` allocation when within capacity).
"""
@inline function push_cmd!(list::DrawList, cmd::DrawCommand)::Nothing
    idx = Int(list.count) + 1
    if idx > length(list.commands)
        # Grow geometrically if capacity is exceeded; in steady state, zero allocs.
        resize!(list.commands, max(idx, length(list.commands) * 2))
    end
    @inbounds list.commands[idx] = cmd
    list.count = Int32(idx)
    return nothing
end

@inline Base.length(list::DrawList)::Int = Int(list.count)

# Platform-agnostic keycodes & modifier masks (matching SDL2 Linux x86_64 values)
const KEY_TAB       = Int32(9)
const KEY_RETURN    = Int32(13)
const KEY_ESCAPE    = Int32(27)
const KEY_SPACE     = Int32(32)
const KEY_BACKSPACE = Int32(8)
const KEY_DELETE    = Int32(127)
const KEY_PLUS      = Int32(Int('='))
const KEY_MINUS     = Int32(Int('-'))
const KEY_0         = Int32(Int('0'))
const KEY_1         = Int32(Int('1'))
const KEY_2         = Int32(Int('2'))
const KEY_3         = Int32(Int('3'))
const KEY_4         = Int32(Int('4'))
const KEY_A         = Int32(97)
const KEY_C         = Int32(99)
const KEY_D         = Int32(Int('d'))
const KEY_E         = Int32(Int('e'))
const KEY_F         = Int32(Int('f'))
const KEY_G         = Int32(Int('g'))
const KEY_H         = Int32(Int('h'))
const KEY_I         = Int32(Int('i'))
const KEY_K         = Int32(Int('k'))
const KEY_M         = Int32(Int('m'))
const KEY_O         = Int32(Int('o'))
const KEY_P         = Int32(Int('p'))
const KEY_R         = Int32(Int('r'))
const KEY_S         = Int32(Int('s'))
const KEY_T         = Int32(Int('t'))
const KEY_V         = Int32(118)
const KEY_X         = Int32(120)
const KEY_Y         = Int32(Int('y'))
const KEY_Z         = Int32(Int('z'))
const KEY_RIGHT     = Int32(1073741903)
const KEY_LEFT      = Int32(1073741904)
const KEY_DOWN      = Int32(1073741905)
const KEY_UP        = Int32(1073741906)
const KEY_HOME      = Int32(1073741898)
const KEY_END       = Int32(1073741901)
const KEY_F9        = Int32(1073741890)
const KEY_F12       = Int32(1073741893)
"""
    KEY_TAB
    KEY_RETURN
    KEY_ESCAPE
    KEY_SPACE
    KEY_BACKSPACE
    KEY_DELETE
    KEY_PLUS
    KEY_MINUS
    KEY_0
    KEY_1
    KEY_2
    KEY_3
    KEY_4
    KEY_A
    KEY_C
    KEY_D
    KEY_E
    KEY_F
    KEY_G
    KEY_H
    KEY_I
    KEY_K
    KEY_M
    KEY_O
    KEY_P
    KEY_R
    KEY_S
    KEY_T
    KEY_V
    KEY_X
    KEY_Y
    KEY_Z
    KEY_RIGHT
    KEY_LEFT
    KEY_DOWN
    KEY_UP
    KEY_HOME
    KEY_END
    KEY_F9
    KEY_F12

Platform-agnostic `Int32` virtual keycodes stored in [`InputState`](@ref) `.last_key`.
"""
KEY_TAB, KEY_RETURN, KEY_ESCAPE, KEY_SPACE, KEY_BACKSPACE, KEY_DELETE,
KEY_PLUS, KEY_MINUS, KEY_0, KEY_1, KEY_2, KEY_3, KEY_4, KEY_A, KEY_C, KEY_D, KEY_E,
KEY_F, KEY_G, KEY_H, KEY_I, KEY_K, KEY_M, KEY_O, KEY_P, KEY_R, KEY_S, KEY_T, KEY_V, KEY_X,
KEY_Y, KEY_Z, KEY_RIGHT, KEY_LEFT, KEY_DOWN, KEY_UP, KEY_HOME, KEY_END, KEY_F9, KEY_F12

@enum CursorKind::UInt8 begin
    CURSOR_ARROW     = 0x00
    CURSOR_IBEAM     = 0x01
    CURSOR_HAND      = 0x02
    CURSOR_HRESIZE   = 0x03
    CURSOR_VRESIZE   = 0x04
    CURSOR_CROSSHAIR = 0x05
    CURSOR_NESW      = 0x06
    CURSOR_NWSE      = 0x07
end
"""
    CursorKind
    CURSOR_ARROW
    CURSOR_IBEAM
    CURSOR_HAND
    CURSOR_HRESIZE
    CURSOR_VRESIZE
    CURSOR_CROSSHAIR
    CURSOR_NESW
    CURSOR_NWSE

OS mouse cursor shape (`UInt8` enum) requested by Core widgets via [`ui_set_cursor!`](@ref)
and applied by the SDL2 shell.
"""
CursorKind, CURSOR_ARROW, CURSOR_IBEAM, CURSOR_HAND, CURSOR_HRESIZE, CURSOR_VRESIZE,
CURSOR_CROSSHAIR, CURSOR_NESW, CURSOR_NWSE

const MOD_NONE  = UInt16(0x0000)
const MOD_SHIFT = UInt16(0x0003)
const MOD_CTRL  = UInt16(0x00c0)
const MOD_ALT   = UInt16(0x0300)
"""
    MOD_NONE
    MOD_SHIFT
    MOD_CTRL
    MOD_ALT

Keyboard modifier bitmasks (`UInt16`) stored in [`InputState`](@ref) `.key_mod` and passed to [`shortcut_pressed`](@ref).
"""
MOD_NONE, MOD_SHIFT, MOD_CTRL, MOD_ALT

"""
    InputState()

Platform-agnostic per-frame input snapshot (mouse, keyboard, wheel, UTF-8 text input,
clipboard, dropped file path, HiDPI `dpi_scale`, and window focus/close flags).

# Stable fields

Pointer, key, and DPI fields are the supported surface: `mouse_x`, `mouse_y`, `mouse_down`, `mouse_clicked`, `mouse_right_down`, `mouse_right_clicked`, `mouse_double_clicked`, `mouse_triple_clicked`, `wheel_x`, `wheel_y`, `last_key`, `key_mod`, and `dpi_scale`. `last_key` holds a `KEY_*` value (a platform keycode such as [`KEY_ESCAPE`](@ref)). It is not an `SDL_SCANCODE_*` value. `quit`, `resized`, `new_width`, `new_height`, `close_requested`, `window_focused`, and `display_changed` are the frame flags the shell fills.

# Do not read or construct positionally

`text_buf`, `clipboard_buf`, `dropped_path_buf`, and their length fields are scratch storage. Do not build an `InputState` by field position. Construct with `InputState()`.
"""
mutable struct InputState
    quit::Bool
    mouse_x::Float32
    mouse_y::Float32
    mouse_down::Bool
    mouse_clicked::Bool
    last_key::Int32
    resized::Bool
    new_width::Int32
    new_height::Int32
    key_mod::UInt16
    wheel_x::Float32
    wheel_y::Float32
    text_buf::Vector{UInt8}
    text_len::Int32
    clipboard_buf::Vector{UInt8}
    clipboard_len::Int32
    clipboard_dirty::Bool
    mouse_right_down::Bool
    mouse_right_clicked::Bool
    mouse_double_clicked::Bool
    mouse_triple_clicked::Bool
    dropped_path_buf::Vector{UInt8}
    dropped_len::Int32
    dpi_scale::Float32
    close_requested::Bool
    window_focused::Bool
    display_changed::Bool
    text_edit_buf::Vector{UInt8}
    text_edit_len::Int32
    text_edit_cursor::Int32
    text_edit_sel_len::Int32
    text_edit_updated::Bool
end

function InputState(
    quit::Bool, mouse_x::Float32, mouse_y::Float32, mouse_down::Bool, mouse_clicked::Bool,
    last_key::Int32, resized::Bool, new_width::Int32, new_height::Int32, key_mod::UInt16,
    wheel_x::Float32, wheel_y::Float32, text_buf::Vector{UInt8}, text_len::Int32,
    clipboard_buf::Vector{UInt8}, clipboard_len::Int32, clipboard_dirty::Bool,
    mouse_right_down::Bool, mouse_right_clicked::Bool, mouse_double_clicked::Bool,
    mouse_triple_clicked::Bool, dropped_path_buf::Vector{UInt8}, dropped_len::Int32,
    dpi_scale::Float32, close_requested::Bool, window_focused::Bool, display_changed::Bool
)
    return InputState(
        quit, mouse_x, mouse_y, mouse_down, mouse_clicked, last_key, resized, new_width, new_height,
        key_mod, wheel_x, wheel_y, text_buf, text_len, clipboard_buf, clipboard_len, clipboard_dirty,
        mouse_right_down, mouse_right_clicked, mouse_double_clicked, mouse_triple_clicked,
        dropped_path_buf, dropped_len, dpi_scale, close_requested, window_focused, display_changed,
        zeros(UInt8, 256), Int32(0), Int32(0), Int32(0), false
    )
end

const _SIDE_TABLE_INIT_CAP = 256

@inline function _side_key(x)::UInt
    k = objectid(x)
    return k == UInt(0) ? UInt(1) : k
end

@inline function _side_table_should_shift(hole0::Int, curr0::Int, k::UInt, mask::Int)::Bool
    home0 = Int(k & UInt(mask))
    return ((curr0 - home0) & mask) >= ((curr0 - hole0) & mask)
end

mutable struct _InputVisTable
    keys::Vector{UInt}
    hidden::Vector{Bool}
    minimized::Vector{Bool}
    count::Int
end

const _INPUT_VIS_TABLE = _InputVisTable(
    zeros(UInt, _SIDE_TABLE_INIT_CAP),
    fill(false, _SIDE_TABLE_INIT_CAP),
    fill(false, _SIDE_TABLE_INIT_CAP),
    0,
)

@inline function _input_vis_find(k::UInt)::Int
    t = _INPUT_VIS_TABLE
    keys = t.keys
    cap = length(keys)
    mask = cap - 1
    idx0 = Int(k & UInt(mask))
    @inbounds for _ in 1:cap
        tk = keys[idx0 + 1]
        tk == k && return idx0 + 1
        tk == UInt(0) && return 0
        idx0 = (idx0 + 1) & mask
    end
    return 0
end

function _input_vis_grow!()::Nothing
    t = _INPUT_VIS_TABLE
    old_keys = t.keys
    old_hidden = t.hidden
    old_min = t.minimized
    old_cap = length(old_keys)
    new_cap = old_cap * 2
    new_mask = new_cap - 1
    new_keys = zeros(UInt, new_cap)
    new_hidden = fill(false, new_cap)
    new_min = fill(false, new_cap)
    @inbounds for i in 1:old_cap
        k = old_keys[i]
        k == UInt(0) && continue
        idx0 = Int(k & UInt(new_mask))
        while new_keys[idx0 + 1] != UInt(0)
            idx0 = (idx0 + 1) & new_mask
        end
        new_keys[idx0 + 1] = k
        new_hidden[idx0 + 1] = old_hidden[i]
        new_min[idx0 + 1] = old_min[i]
    end
    t.keys = new_keys
    t.hidden = new_hidden
    t.minimized = new_min
    return nothing
end

function _input_vis_slot!(k::UInt)::Int
    t = _INPUT_VIS_TABLE
    if t.count * 4 >= length(t.keys) * 3
        _input_vis_grow!()
    end
    keys = t.keys
    cap = length(keys)
    mask = cap - 1
    idx0 = Int(k & UInt(mask))
    @inbounds for _ in 1:cap
        tk = keys[idx0 + 1]
        tk == k && return idx0 + 1
        if tk == UInt(0)
            keys[idx0 + 1] = k
            t.hidden[idx0 + 1] = false
            t.minimized[idx0 + 1] = false
            t.count += 1
            return idx0 + 1
        end
        idx0 = (idx0 + 1) & mask
    end
    return 0
end

function _input_vis_delete_at!(idx::Int)::Nothing
    t = _INPUT_VIS_TABLE
    keys = t.keys
    hidden = t.hidden
    minimized = t.minimized
    cap = length(keys)
    mask = cap - 1
    hole0 = idx - 1
    curr0 = (hole0 + 1) & mask
    @inbounds while true
        tk = keys[curr0 + 1]
        tk == UInt(0) && break
        if _side_table_should_shift(hole0, curr0, tk, mask)
            keys[hole0 + 1] = tk
            hidden[hole0 + 1] = hidden[curr0 + 1]
            minimized[hole0 + 1] = minimized[curr0 + 1]
            hole0 = curr0
        end
        curr0 = (curr0 + 1) & mask
    end
    @inbounds begin
        keys[hole0 + 1] = UInt(0)
        hidden[hole0 + 1] = false
        minimized[hole0 + 1] = false
    end
    t.count -= 1
    return nothing
end

@inline function _input_vis_clear!(inp::InputState)::Nothing
    idx = _input_vis_find(_side_key(inp))
    idx > 0 && _input_vis_delete_at!(idx)
    return nothing
end

function InputState()
    inp = InputState(
        false, 0.0f0, 0.0f0, false, false, Int32(0), false, Int32(0), Int32(0),
        UInt16(0), 0.0f0, 0.0f0,
        zeros(UInt8, 64), Int32(0),
        zeros(UInt8, 256), Int32(0), false,
        false, false, false, false,
        zeros(UInt8, 512), Int32(0), 1.0f0,
        false, true, false,
        zeros(UInt8, 256), Int32(0), Int32(0), Int32(0), false
    )
    _input_vis_clear!(inp)
    return inp
end

@inline function _input_window_hidden(input::InputState)::Bool
    idx = _input_vis_find(_side_key(input))
    return idx > 0 ? (@inbounds _INPUT_VIS_TABLE.hidden[idx]) : false
end

@inline function _input_window_minimized(input::InputState)::Bool
    idx = _input_vis_find(_side_key(input))
    return idx > 0 ? (@inbounds _INPUT_VIS_TABLE.minimized[idx]) : false
end

@inline function _input_window_obscured(input::InputState)::Bool
    idx = _input_vis_find(_side_key(input))
    return idx > 0 ? (@inbounds (_INPUT_VIS_TABLE.hidden[idx] || _INPUT_VIS_TABLE.minimized[idx])) : false
end

@inline function _input_set_window_hidden!(input::InputState, v::Bool)::Nothing
    k = _side_key(input)
    if !v
        idx = _input_vis_find(k)
        if idx > 0
            @inbounds _INPUT_VIS_TABLE.hidden[idx] = false
            @inbounds !_INPUT_VIS_TABLE.minimized[idx] && _input_vis_delete_at!(idx)
        end
        return nothing
    end
    idx = _input_vis_slot!(k)
    @inbounds _INPUT_VIS_TABLE.hidden[idx] = true
    return nothing
end

@inline function _input_set_window_minimized!(input::InputState, v::Bool)::Nothing
    k = _side_key(input)
    if !v
        idx = _input_vis_find(k)
        if idx > 0
            @inbounds _INPUT_VIS_TABLE.minimized[idx] = false
            @inbounds !_INPUT_VIS_TABLE.hidden[idx] && _input_vis_delete_at!(idx)
        end
        return nothing
    end
    idx = _input_vis_slot!(k)
    @inbounds _INPUT_VIS_TABLE.minimized[idx] = true
    return nothing
end

"""
    reset_frame_input!(input::InputState)

Clear per-frame edge-triggered input flags (clicks, `last_key`, wheel deltas, text buffer,
and dropped path) at the start of a new frame (`0 B` allocation).
"""
@inline function reset_frame_input!(input::InputState)::Nothing
    input.mouse_clicked = false
    input.mouse_right_clicked = false
    input.mouse_double_clicked = false
    input.mouse_triple_clicked = false
    input.last_key = Int32(0)
    input.resized = false
    input.display_changed = false
    input.close_requested = false
    input.wheel_x = 0.0f0
    input.wheel_y = 0.0f0
    input.text_len = Int32(0)
    input.dropped_len = Int32(0)
    input.text_edit_updated = false
    return nothing
end

"""
    input_push_text!(input::InputState, s::String)

Append UTF-8 bytes of `s` into `input.text_buf` for consumption by text widgets.
"""
function input_push_text!(input::InputState, s::String)::Nothing
    n = ncodeunits(s)
    n <= 0 && return nothing
    need = Int(input.text_len) + n
    if need > length(input.text_buf)
        resize!(input.text_buf, max(need, length(input.text_buf) * 2))
    end
    off = Int(input.text_len)
    @inbounds for i in 1:n
        input.text_buf[off + i] = codeunit(s, i)
    end
    input.text_len = Int32(need)
    input.text_edit_updated = false
    input.text_edit_len = Int32(0)
    input.text_edit_cursor = Int32(0)
    input.text_edit_sel_len = Int32(0)
    return nothing
end

@inline function _utf8_snap_str_offset(s::String, limit::Int32, pos::Int32)::Int32
    p = clamp(Int(pos), 0, Int(limit))
    @inbounds while p > 0 && p < Int(limit) && (codeunit(s, p + 1) & 0xc0) == 0x80
        p -= 1
    end
    return Int32(p)
end

"""
    input_text_edit!(input::InputState, preedit::String, caret::Int32 = Int32(ncodeunits(preedit)), sel_len::Int32 = Int32(0))

Inject an IME preedit (composition) `text_edit` event into `input` (`0 B` allocation).
`caret` and `sel_len` are UTF-8 byte offsets within `preedit`, clamped and snapped to
valid codepoint boundaries. Passing an empty `preedit` clears active composition.
"""
function input_text_edit!(input::InputState, preedit::String,
                          caret::Int32 = Int32(ncodeunits(preedit)),
                          sel_len::Int32 = Int32(0))::Nothing
    cap = length(input.text_edit_buf)
    raw_n = ncodeunits(preedit)
    n = min(raw_n, cap)
    if raw_n > cap
        @inbounds while n > 0 && (codeunit(preedit, n + 1) & 0xc0) == 0x80
            n -= 1
        end
    end
    @inbounds for i in 1:n
        input.text_edit_buf[i] = codeunit(preedit, i)
    end
    n32 = Int32(n)
    c = _utf8_snap_str_offset(preedit, n32, caret)
    e = _utf8_snap_str_offset(preedit, n32, c + max(sel_len, Int32(0)))
    input.text_edit_len = n32
    input.text_edit_cursor = c
    input.text_edit_sel_len = max(e - c, Int32(0))
    input.text_edit_updated = true
    return nothing
end

"""
    input_set_clipboard!(input::InputState, s::String)

Store UTF-8 string `s` in `input.clipboard_buf` and mark `clipboard_dirty = true`.
"""
function input_set_clipboard!(input::InputState, s::String)::Nothing
    n = ncodeunits(s)
    if n > length(input.clipboard_buf)
        resize!(input.clipboard_buf, max(n, length(input.clipboard_buf) * 2))
    end
    @inbounds for i in 1:n
        input.clipboard_buf[i] = codeunit(s, i)
    end
    input.clipboard_len = Int32(n)
    input.clipboard_dirty = true
    return nothing
end

"""
    input_clipboard_string(input::InputState) -> String

Return the current clipboard buffer contents as a `String` (or `""` if empty).
"""
function input_clipboard_string(input::InputState)::String
    n = Int(input.clipboard_len)
    n <= 0 && return ""
    buf = Vector{UInt8}(undef, n)
    @inbounds for i in 1:n
        buf[i] = input.clipboard_buf[i]
    end
    return String(buf)
end

"""
    input_has_dropped_file(input::InputState) -> Bool

Return `true` if a file path was dropped onto the window during the current frame (`0 B` allocation).
"""
@inline input_has_dropped_file(input::InputState)::Bool = input.dropped_len > Int32(0)

"""
    input_set_dropped_path!(input::InputState, s::String)

Store a dropped file path `s` in `input.dropped_path_buf`.
"""
function input_set_dropped_path!(input::InputState, s::String)::Nothing
    n = ncodeunits(s)
    if n > length(input.dropped_path_buf)
        resize!(input.dropped_path_buf, max(n, length(input.dropped_path_buf) * 2))
    end
    @inbounds for i in 1:n
        input.dropped_path_buf[i] = codeunit(s, i)
    end
    input.dropped_len = Int32(n)
    return nothing
end

"""
    input_dropped_path(input::InputState) -> String

Return the dropped file path from `input` as a `String` (or `""` if none).
"""
function input_dropped_path(input::InputState)::String
    n = Int(input.dropped_len)
    n <= 0 && return ""
    buf = Vector{UInt8}(undef, n)
    @inbounds for i in 1:n
        buf[i] = input.dropped_path_buf[i]
    end
    return String(buf)
end
