# Pure Core UI State, WidgetID hashing, Theme, and Retained WidgetStateStore.
# Zero I/O, zero C/FFI, zero Framebuffer — 100% concrete and --trim=safe.

"""
    Edges(top, right, bottom, left)
    Edges(all::Float32)
    Edges(v::Float32, h::Float32)

Concrete `isbits` padding/margin inset values in logical pixels.

# Stable fields

`top`, `right`, `bottom`, and `left` are the supported surface.

# Do not read or construct positionally

Use `Edges(all)`, `Edges(v, h)`, or `Edges(top, right, bottom, left)`. Field order is not a constructor contract beyond that.
"""
struct Edges
    top::Float32
    right::Float32
    bottom::Float32
    left::Float32
end

@inline Edges(all::Float32) = Edges(all, all, all, all)
@inline Edges(v::Float32, h::Float32) = Edges(v, h, v, h)

@enum Align::UInt8 begin
    ALIGN_START = 0x00
    ALIGN_CENTER = 0x01
    ALIGN_END = 0x02
    ALIGN_STRETCH = 0x03
end
"""
    Align
    ALIGN_START
    ALIGN_CENTER
    ALIGN_END
    ALIGN_STRETCH

Cross-axis alignment mode (`UInt8` enum) for layout containers ([`begin_hstack!`](@ref), [`begin_vstack!`](@ref)).
"""
Align, ALIGN_START, ALIGN_CENTER, ALIGN_END, ALIGN_STRETCH

"""
    Breakpoint

Width classes returned by [`ui_breakpoint`](@ref), ordered from `BP_SMALL` to
`BP_WIDE`. Thresholds are measured in logical pixels.
"""
@enum Breakpoint::UInt8 BP_SMALL BP_MEDIUM BP_LARGE BP_WIDE

"""`Breakpoint` values for small, medium, large and wide containers."""
BP_SMALL, BP_MEDIUM, BP_LARGE, BP_WIDE

"""
    Breakpoints(medium=960f0, large=1600f0, wide=2240f0)

Inclusive lower bounds for the three larger width classes in logical pixels.
"""
struct Breakpoints
    medium::Float32
    large::Float32
    wide::Float32
    function Breakpoints(medium::Float32 = 960f0, large::Float32 = 1600f0, wide::Float32 = 2240f0)
        0f0 < medium < large < wide < Inf32 || throw(ArgumentError("breakpoints must be positive, finite and increasing"))
        new(medium, large, wide)
    end
end

"""Classify a logical width for layout or direct drawing without a UI context."""
@inline function width_class(w::Float32, thresholds::Breakpoints = Breakpoints())::Breakpoint
    w >= thresholds.wide && return BP_WIDE
    w >= thresholds.large && return BP_LARGE
    w >= thresholds.medium && return BP_MEDIUM
    return BP_SMALL
end

"""
    SizeLimits(; min_width=0f0, min_height=0f0, max_width=Inf32, max_height=Inf32)

Bounds on preferred dimensions, in logical pixels. A smaller available rectangle
takes precedence over a minimum so reserved space always remains available.
"""
struct SizeLimits
    min_width::Float32
    min_height::Float32
    max_width::Float32
    max_height::Float32
    function SizeLimits(; min_width::Float32 = 0f0, min_height::Float32 = 0f0,
                        max_width::Float32 = Inf32, max_height::Float32 = Inf32)
        0f0 <= min_width <= max_width && isfinite(min_width) || throw(ArgumentError("invalid width limits"))
        0f0 <= min_height <= max_height && isfinite(min_height) || throw(ArgumentError("invalid height limits"))
        new(min_width, min_height, max_width, max_height)
    end
end

@enum PageOverflow::UInt8 PAGE_CLIP PAGE_SCROLL
"""
    PageOverflow
    PAGE_CLIP
    PAGE_SCROLL

Clip to the page or retain vertical scroll state and show a scrollbar on overflow.
"""
PageOverflow, PAGE_CLIP, PAGE_SCROLL

"""
    WidgetID(raw::UInt64)

Concrete `isbits` 64-bit FNV-1a widget identifier for retained state lookup in [`WidgetStateStore`](@ref).
Construct via [`widget_id`](@ref).

# Stable fields

`raw` is the supported surface.

# Do not read or construct positionally

Construct with [`widget_id`](@ref) or `WidgetID(raw)`.
"""
struct WidgetID
    raw::UInt64
end

"""
    WIDGET_ID_NONE

Sentinel empty [`WidgetID`](@ref) (`WidgetID(UInt64(0))`).
"""
const WIDGET_ID_NONE = WidgetID(UInt64(0))
const _FNV_OFFSET = UInt64(0xcbf29ce484222325)
const _FNV_PRIME  = UInt64(0x00000100000001b3)

@inline function _fnv_mix_u64(h::UInt64, x::UInt64)::UInt64
    for s in 0:8:56
        h = xor(h, (x >> s) & UInt64(0xff)) * _FNV_PRIME
    end
    return h
end

"""
    widget_id(label::String, parent::WidgetID = WIDGET_ID_NONE) -> WidgetID
    widget_id(key::Int32, parent::WidgetID = WIDGET_ID_NONE) -> WidgetID
    widget_id(key::Int, parent::WidgetID = WIDGET_ID_NONE) -> WidgetID

Compute a deterministic 64-bit FNV-1a [`WidgetID`](@ref) from `label` or `key`,
optionally scoped under `parent` (`0 B` allocation).

# Examples
```jldoctest
julia> id1 = widget_id("save_btn"); id2 = widget_id("save_btn"); id1 == id2 && id1 != WIDGET_ID_NONE
true
```
"""
function widget_id(label::String, parent::WidgetID = WIDGET_ID_NONE)::WidgetID
    h = parent.raw == UInt64(0) ? _FNV_OFFSET : _fnv_mix_u64(_FNV_OFFSET, parent.raw)
    n = ncodeunits(label)
    @inbounds for i in 1:n
        h = xor(h, UInt64(codeunit(label, i))) * _FNV_PRIME
    end
    return WidgetID(h == UInt64(0) ? UInt64(1) : h)
end

@inline function widget_id(key::Int32, parent::WidgetID = WIDGET_ID_NONE)::WidgetID
    h = parent.raw == UInt64(0) ? _FNV_OFFSET : _fnv_mix_u64(_FNV_OFFSET, parent.raw)
    h = _fnv_mix_u64(h, reinterpret(UInt64, Int64(key)))
    return WidgetID(h == UInt64(0) ? UInt64(1) : h)
end

@inline widget_id(key::Int, parent::WidgetID = WIDGET_ID_NONE)::WidgetID =
    widget_id(Int32(key), parent)

"""
    Theme

Concrete `isbits` color palette and typography/spacing metrics used by [`UIContext`](@ref).
Construct presets with [`default_theme`](@ref), [`dark_theme`](@ref), or [`light_theme`](@ref),
and apply via [`set_theme!`](@ref) or [`push_style!`](@ref).

# Stable fields

Every field is the supported surface: `bg`, `surface`, `surface_alt`, `border`, `border_focus`, `accent`, `accent_hover`, `accent_active`, `accent_alt`, `accent_alt_hover`, `accent_alt_active`, `text`, `text_muted`, `success`, `warning`, `danger`, `radius_sm`, `radius_md`, `border_width`, `font_sm`, `font_md`, `font_lg`, and `panel_header_h`.

# Do not read or construct positionally

Field order is not a constructor contract. Build a theme with [`default_theme`](@ref), [`dark_theme`](@ref), [`light_theme`](@ref), or the other preset constructors.
"""
struct Theme
    bg::ColorRGBA
    surface::ColorRGBA
    surface_alt::ColorRGBA
    border::ColorRGBA
    border_focus::ColorRGBA
    accent::ColorRGBA
    accent_hover::ColorRGBA
    accent_active::ColorRGBA
    accent_alt::ColorRGBA
    accent_alt_hover::ColorRGBA
    accent_alt_active::ColorRGBA
    text::ColorRGBA
    text_muted::ColorRGBA
    success::ColorRGBA
    warning::ColorRGBA
    danger::ColorRGBA
    radius_sm::Float32
    radius_md::Float32
    border_width::Float32
    font_sm::Float32
    font_md::Float32
    font_lg::Float32
    panel_header_h::Float32
end

"""
    default_theme() -> Theme

Return the default dark engineering [`Theme`](@ref).
"""
function default_theme()::Theme
    return Theme(
        rgba(11, 17, 32),        # bg
        rgba(30, 41, 59, 240),   # surface
        rgba(15, 23, 42, 245),   # surface_alt
        rgba(71, 85, 105, 255),  # border
        rgba(147, 197, 253, 220),# border_focus
        rgba(37, 99, 235, 235),  # accent
        rgba(59, 130, 246, 255), # accent_hover
        rgba(29, 78, 216, 255),  # accent_active
        rgba(5, 150, 105, 235),  # accent_alt
        rgba(16, 185, 129, 255), # accent_alt_hover
        rgba(4, 120, 87, 255),   # accent_alt_active
        rgba(248, 250, 252),     # text
        rgba(148, 163, 184),     # text_muted
        rgba(52, 211, 153),      # success
        rgba(250, 204, 21),      # warning
        rgba(248, 113, 113),     # danger
        6.0f0,                   # radius_sm
        12.0f0,                  # radius_md
        1.5f0,                   # border_width
        16.0f0,                  # font_sm
        19.0f0,                  # font_md
        28.0f0,                  # font_lg
        40.0f0                   # panel_header_h
    )
end

"""
    dark_theme() -> Theme

Alias for [`default_theme`](@ref), returning the dark engineering [`Theme`](@ref).
"""
@inline dark_theme()::Theme = default_theme()

"""
    light_theme() -> Theme

Return the high-contrast light [`Theme`](@ref) preset.
"""
function light_theme()::Theme
    return Theme(
        rgba(241, 245, 249),     # bg
        rgba(255, 255, 255, 245),# surface
        rgba(226, 232, 240, 245),# surface_alt
        rgba(148, 163, 184, 255),# border
        rgba(37, 99, 235, 230),  # border_focus
        rgba(37, 99, 235, 240),  # accent
        rgba(29, 78, 216, 255),  # accent_hover
        rgba(30, 64, 175, 255),  # accent_active
        rgba(5, 150, 105, 240),  # accent_alt
        rgba(4, 120, 87, 255),   # accent_alt_hover
        rgba(6, 95, 70, 255),    # accent_alt_active
        rgba(15, 23, 42),        # text
        rgba(71, 85, 105),       # text_muted
        rgba(5, 150, 105),       # success
        rgba(217, 119, 6),       # warning
        rgba(220, 38, 38),       # danger
        6.0f0,                   # radius_sm
        12.0f0,                  # radius_md
        1.5f0,                   # border_width
        16.0f0,                  # font_sm
        19.0f0,                  # font_md
        28.0f0,                  # font_lg
        40.0f0                   # panel_header_h
    )
end

"""
    compact_theme() -> Theme

Return a denser dark [`Theme`](@ref) preset with smaller typography and panel headers for tool-heavy layouts.
"""
function compact_theme()::Theme
    base = dark_theme()
    return Theme(
        base.bg, base.surface, base.surface_alt, base.border, base.border_focus,
        base.accent, base.accent_hover, base.accent_active,
        base.accent_alt, base.accent_alt_hover, base.accent_alt_active,
        base.text, base.text_muted, base.success, base.warning, base.danger,
        3.0f0, 6.0f0, 1.0f0,
        14.0f0, 16.0f0, 22.0f0, 32.0f0
    )
end

"""
    high_contrast_theme() -> Theme

Return a WCAG AAA high-contrast dark [`Theme`](@ref) preset with crisp white borders and vivid accents.
"""
function high_contrast_theme()::Theme
    return Theme(
        rgba(0, 0, 0),           # bg
        rgba(13, 13, 13, 255),   # surface
        rgba(28, 28, 28, 255),   # surface_alt
        rgba(255, 255, 255, 255),# border
        rgba(255, 255, 0, 255),  # border_focus
        rgba(0, 229, 255, 255),  # accent
        rgba(102, 240, 255, 255),# accent_hover
        rgba(0, 184, 212, 255),  # accent_active
        rgba(255, 255, 0, 255),  # accent_alt
        rgba(255, 255, 128, 255),# accent_alt_hover
        rgba(204, 204, 0, 255),  # accent_alt_active
        rgba(255, 255, 255),     # text
        rgba(212, 212, 212),     # text_muted
        rgba(0, 255, 128),       # success
        rgba(255, 214, 0),       # warning
        rgba(255, 82, 82),       # danger
        4.0f0,                   # radius_sm
        8.0f0,                   # radius_md
        2.0f0,                   # border_width
        17.0f0,                  # font_sm
        20.0f0,                  # font_md
        28.0f0,                  # font_lg
        40.0f0                   # panel_header_h
    )
end

"""
    scale_theme(th::Theme, factor::Float32) -> Theme

Return a copy of `th` with typography, radii, and panel header height scaled by `factor` (clamped to `[0.75, 2.0]`, `0 B`).
"""
@inline function scale_theme(th::Theme, factor::Float32)::Theme
    f = clamp(factor, 0.75f0, 2.0f0)
    return Theme(
        th.bg, th.surface, th.surface_alt, th.border, th.border_focus,
        th.accent, th.accent_hover, th.accent_active,
        th.accent_alt, th.accent_alt_hover, th.accent_alt_active,
        th.text, th.text_muted, th.success, th.warning, th.danger,
        th.radius_sm * f, th.radius_md * f, th.border_width,
        th.font_sm * f, th.font_md * f, th.font_lg * f, th.panel_header_h * f
    )
end

"""
    with_theme(th::Theme; ...) -> Theme

Return a copy of `th` with any specified color or metric keyword arguments overridden (`0 B`).
"""
@inline function with_theme(th::Theme;
                            bg::ColorRGBA = th.bg,
                            surface::ColorRGBA = th.surface,
                            surface_alt::ColorRGBA = th.surface_alt,
                            border::ColorRGBA = th.border,
                            border_focus::ColorRGBA = th.border_focus,
                            accent::ColorRGBA = th.accent,
                            accent_hover::ColorRGBA = th.accent_hover,
                            accent_active::ColorRGBA = th.accent_active,
                            accent_alt::ColorRGBA = th.accent_alt,
                            accent_alt_hover::ColorRGBA = th.accent_alt_hover,
                            accent_alt_active::ColorRGBA = th.accent_alt_active,
                            text::ColorRGBA = th.text,
                            text_muted::ColorRGBA = th.text_muted,
                            success::ColorRGBA = th.success,
                            warning::ColorRGBA = th.warning,
                            danger::ColorRGBA = th.danger,
                            radius_sm::Float32 = th.radius_sm,
                            radius_md::Float32 = th.radius_md,
                            border_width::Float32 = th.border_width,
                            font_sm::Float32 = th.font_sm,
                            font_md::Float32 = th.font_md,
                            font_lg::Float32 = th.font_lg,
                            panel_header_h::Float32 = th.panel_header_h)::Theme
    return Theme(
        bg, surface, surface_alt, border, border_focus,
        accent, accent_hover, accent_active,
        accent_alt, accent_alt_hover, accent_alt_active,
        text, text_muted, success, warning, danger,
        radius_sm, radius_md, border_width,
        font_sm, font_md, font_lg, panel_header_h
    )
end

@enum ControlVariant::UInt8 begin
    VARIANT_PRIMARY     = 0x00
    VARIANT_SECONDARY   = 0x01
    VARIANT_OUTLINE     = 0x02
    VARIANT_GHOST       = 0x03
    VARIANT_DESTRUCTIVE = 0x04
    VARIANT_SUBTLE      = 0x05
    VARIANT_GLASS       = 0x06
end
"""
    ControlVariant
    VARIANT_PRIMARY
    VARIANT_SECONDARY
    VARIANT_OUTLINE
    VARIANT_GHOST
    VARIANT_DESTRUCTIVE
    VARIANT_SUBTLE
    VARIANT_GLASS

Semantic visual style variant (`UInt8` enum) for interactive controls such as [`ui_button!`](@ref), [`ui_icon_button!`](@ref), and [`ui_badge!`](@ref).
"""
ControlVariant, VARIANT_PRIMARY, VARIANT_SECONDARY, VARIANT_OUTLINE, VARIANT_GHOST, VARIANT_DESTRUCTIVE, VARIANT_SUBTLE, VARIANT_GLASS

@enum ControlSize::UInt8 begin
    SIZE_XS = 0x00
    SIZE_SM = 0x01
    SIZE_MD = 0x02
    SIZE_LG = 0x03
end
"""
    ControlSize
    SIZE_XS
    SIZE_SM
    SIZE_MD
    SIZE_LG

Preset density and sizing scale (`UInt8` enum) for controls such as [`ui_button!`](@ref), [`ui_icon_button!`](@ref), and [`ui_badge!`](@ref).
"""
ControlSize, SIZE_XS, SIZE_SM, SIZE_MD, SIZE_LG

"""
    starship_theme() -> Theme

Return a deep-space FUI/sci-fi [`Theme`](@ref) preset with cyan accents and hairline borders (`0 B`).
"""
function starship_theme()::Theme
    return Theme(
        rgba(6, 13, 26),          # bg
        rgba(14, 26, 48, 224),    # surface
        rgba(10, 20, 38, 240),    # surface_alt
        rgba(56, 189, 248, 96),   # border
        rgba(125, 211, 252, 235), # border_focus
        rgba(14, 165, 233, 235),  # accent
        rgba(56, 189, 248, 255),  # accent_hover
        rgba(2, 132, 199, 255),   # accent_active
        rgba(16, 185, 129, 235),  # accent_alt
        rgba(52, 211, 153, 255),  # accent_alt_hover
        rgba(5, 150, 105, 255),   # accent_alt_active
        rgba(226, 242, 255),      # text
        rgba(125, 162, 196),      # text_muted
        rgba(52, 211, 153),       # success
        rgba(250, 204, 21),       # warning
        rgba(248, 113, 113),      # danger
        6.0f0, 12.0f0, 1.5f0,     # radius_sm, radius_md, border_width
        15.0f0, 18.0f0, 26.0f0, 36.0f0
    )
end

const _SRGB_LIN_LUT = ntuple(256) do i
    s = Float64(i - 1) / 255.0
    Float32(s <= 0.04045 ? (s / 12.92) : ((s + 0.055) / 1.055)^2.4)
end

@inline function _srgb_relative_luminance(c::ColorRGBA)::Float32
    @inbounds begin
        r = _SRGB_LIN_LUT[Int(color_r(c)) + 1]
        g = _SRGB_LIN_LUT[Int(color_g(c)) + 1]
        b = _SRGB_LIN_LUT[Int(color_b(c)) + 1]
    end
    return 0.2126f0 * r + 0.7152f0 * g + 0.0722f0 * b
end

@inline function _wcag_contrast_ratio(l1::Float32, l2::Float32)::Float32
    hi = max(l1, l2)
    lo = min(l1, l2)
    return (hi + 0.05f0) / (lo + 0.05f0)
end

"""
    wcag_contrast_ratio(a::ColorRGBA, b::ColorRGBA) -> Float32

Compute the WCAG 2.1 relative contrast ratio (`1.0` to `21.0`) between two [`ColorRGBA`](@ref) colors (`0 B`).
"""
@inline wcag_contrast_ratio(a::ColorRGBA, b::ColorRGBA)::Float32 =
    _wcag_contrast_ratio(_srgb_relative_luminance(a), _srgb_relative_luminance(b))

const _CONTRAST_WHITE = rgba(255, 255, 255)
const _CONTRAST_DARK = rgba(15, 23, 42)
const _CONTRAST_DARK_LUM = _srgb_relative_luminance(_CONTRAST_DARK)

@inline function _contrast_on(bg::ColorRGBA, fallback::ColorRGBA)::ColorRGBA
    l_bg = _srgb_relative_luminance(bg)
    c_fb = _wcag_contrast_ratio(l_bg, _srgb_relative_luminance(fallback))
    c_w  = _wcag_contrast_ratio(l_bg, 1.0f0)
    c_d  = _wcag_contrast_ratio(l_bg, _CONTRAST_DARK_LUM)
    if c_fb >= c_w && c_fb >= c_d
        return fallback
    elseif c_w >= c_d
        return _CONTRAST_WHITE
    else
        return _CONTRAST_DARK
    end
end

"""
    theme_from_seed(accent::ColorRGBA; dark = true, compact = false) -> Theme

Derive a full [`Theme`](@ref) from a single `accent` color on top of [`dark_theme`](@ref), [`light_theme`](@ref), or compact metrics (`0 B`).
"""
function theme_from_seed(accent::ColorRGBA; dark::Bool = true, compact::Bool = false)::Theme
    base0 = dark ? dark_theme() : light_theme()
    base = compact ? with_theme(base0;
        radius_sm = 3.0f0, radius_md = 6.0f0, border_width = 1.0f0,
        font_sm = 14.0f0, font_md = 16.0f0, font_lg = 22.0f0, panel_header_h = 32.0f0
    ) : base0
    hov = _lerp_rgba(accent, dark ? rgba(255, 255, 255) : rgba(0, 0, 0), 0.18f0)
    act = _lerp_rgba(accent, rgba(0, 0, 0), 0.22f0)
    foc = _lerp_rgba(accent, dark ? rgba(255, 255, 255) : rgba(0, 0, 0), 0.35f0)
    return with_theme(base; accent = accent, accent_hover = hov, accent_active = act, border_focus = foc)
end

@enum TextAlignH::UInt8 begin
    TEXT_ALIGN_START  = 0x00
    TEXT_ALIGN_CENTER = 0x01
    TEXT_ALIGN_END    = 0x02
    # 0x03 reserved for future TEXT_ALIGN_JUSTIFY
end
"""
    TextAlignH
    TEXT_ALIGN_START
    TEXT_ALIGN_CENTER
    TEXT_ALIGN_END

Horizontal text alignment (`UInt8` enum) for [`TextAlign`](@ref).
"""
TextAlignH, TEXT_ALIGN_START, TEXT_ALIGN_CENTER, TEXT_ALIGN_END

@enum TextAlignV::UInt8 begin
    TEXT_VALIGN_TOP    = 0x00
    TEXT_VALIGN_CENTER = 0x01
    TEXT_VALIGN_BOTTOM = 0x02
    # 0x03 reserved for future TEXT_VALIGN_BASELINE
end
"""
    TextAlignV
    TEXT_VALIGN_TOP
    TEXT_VALIGN_CENTER
    TEXT_VALIGN_BOTTOM

Vertical text alignment (`UInt8` enum) for [`TextAlign`](@ref).
"""
TextAlignV, TEXT_VALIGN_TOP, TEXT_VALIGN_CENTER, TEXT_VALIGN_BOTTOM

"""
    TextAlign(h::TextAlignH, v::TextAlignV = TEXT_VALIGN_CENTER)

Concrete 2-byte `isbits` per-element text alignment combining horizontal [`TextAlignH`](@ref) and vertical [`TextAlignV`](@ref).
"""
struct TextAlign
    h::TextAlignH
    v::TextAlignV
end
@inline TextAlign(h::TextAlignH) = TextAlign(h, TEXT_VALIGN_CENTER)

"""
    TEXT_START
    TEXT_CENTER
    TEXT_END
    TEXT_TOP_START
    TEXT_TOP_CENTER
    TEXT_TOP_END
    TEXT_BOTTOM_START
    TEXT_BOTTOM_CENTER
    TEXT_BOTTOM_END

Convenience [`TextAlign`](@ref) constants for common horizontal/vertical text alignments.
"""
const TEXT_START         = TextAlign(TEXT_ALIGN_START, TEXT_VALIGN_CENTER)
const TEXT_CENTER        = TextAlign(TEXT_ALIGN_CENTER, TEXT_VALIGN_CENTER)
const TEXT_END           = TextAlign(TEXT_ALIGN_END, TEXT_VALIGN_CENTER)
const TEXT_TOP_START     = TextAlign(TEXT_ALIGN_START, TEXT_VALIGN_TOP)
const TEXT_TOP_CENTER    = TextAlign(TEXT_ALIGN_CENTER, TEXT_VALIGN_TOP)
const TEXT_TOP_END       = TextAlign(TEXT_ALIGN_END, TEXT_VALIGN_TOP)
const TEXT_BOTTOM_START  = TextAlign(TEXT_ALIGN_START, TEXT_VALIGN_BOTTOM)
const TEXT_BOTTOM_CENTER = TextAlign(TEXT_ALIGN_CENTER, TEXT_VALIGN_BOTTOM)
const TEXT_BOTTOM_END    = TextAlign(TEXT_ALIGN_END, TEXT_VALIGN_BOTTOM)

"""
    TextStyle(size_px; font=FONT_REGULAR, tracking=0f0, line_height=1.3f0 * size_px, align=TEXT_TOP_START)

Reusable typography in logical pixels. Tracking separates adjacent glyphs
within a line. Line height controls the label box and the distance between
wrapped lines. Use the same style for measurement, labels and custom drawing.
"""
struct TextStyle
    size_px::Float32
    font::FontSlot
    tracking::Float32
    line_height::Float32
    align::TextAlign

    function TextStyle(size_px::Float32; font::FontSlot = FONT_REGULAR, tracking::Float32 = 0f0,
                       line_height::Float32 = 1.3f0 * size_px, align::TextAlign = TEXT_TOP_START)
        isfinite(size_px) && size_px > 0 || throw(ArgumentError("size_px must be finite and positive"))
        isfinite(line_height) && line_height > 0 || throw(ArgumentError("line_height must be finite and positive"))
        isfinite(tracking) || throw(ArgumentError("tracking must be finite"))
        return new(size_px, font, tracking, line_height, align)
    end
end

@inline measure_text_width(atlas::SDFFontAtlas, text::String, s::TextStyle) =
    measure_text_width(atlas, text, s.size_px; mono = s.font == FONT_MONO,
                       bold = s.font == FONT_BOLD, tracking = s.tracking)

@inline _pack_text_align(ta::TextAlign)::UInt8 = UInt8(ta.h) | (UInt8(ta.v) << 0x02)
@inline _unpack_text_align_h(b::UInt8)::TextAlignH = TextAlignH(b & 0x03)
@inline _unpack_text_align_v(b::UInt8)::TextAlignV = TextAlignV((b >> 0x02) & 0x03)
@inline _align_to_text_align_h(a::Align)::TextAlignH =
    a == ALIGN_END ? TEXT_ALIGN_END : (a == ALIGN_CENTER ? TEXT_ALIGN_CENTER : TEXT_ALIGN_START)

@enum ElevationLevel::UInt8 begin
    ELEV_NONE = 0x00
    ELEV_SM   = 0x01
    ELEV_MD   = 0x02
    ELEV_LG   = 0x03
end
"""
    ElevationLevel
    ELEV_NONE
    ELEV_SM
    ELEV_MD
    ELEV_LG

Semantic shadow/elevation level (`UInt8` enum) resolved via [`elevation_shadow`](@ref).
"""
ElevationLevel, ELEV_NONE, ELEV_SM, ELEV_MD, ELEV_LG

@enum UIDensity::UInt8 DENSITY_COMPACT DENSITY_STANDARD DENSITY_COMFORTABLE DENSITY_TOUCH

"""
    UIDensity

Logical control sizing preset. Standard preserves existing widget defaults.
Compact fits more data, Comfortable adds space and Touch enlarges targets.
"""
UIDensity, DENSITY_COMPACT, DENSITY_STANDARD, DENSITY_COMFORTABLE, DENSITY_TOUCH

"""
    DensityMetrics

Resolved body font, button height, table row height, icon size and spacing
in logical pixels. Obtain a snapshot with [`density_metrics`](@ref).
"""
struct DensityMetrics
    body_font::Float32
    button_h::Float32
    row_h::Float32
    icon_size::Float32
    spacing::Float32
end

"""
    ThemeTokens

Concrete `isbits` design tokens (semantic surface/feedback colors, spacing scale, radius, shadow/glow, focus-ring, animation speed, and alignment defaults) paired with [`Theme`](@ref) on [`UIContext`](@ref).
Construct via [`theme_tokens`](@ref), override via [`with_tokens`](@ref), and apply via [`set_tokens!`](@ref) or [`set_theme!`](@ref).
"""
struct ThemeTokens
    surface_elevated::ColorRGBA
    surface_overlay::ColorRGBA
    accent_subtle::ColorRGBA
    danger_hover::ColorRGBA
    danger_active::ColorRGBA
    on_accent::ColorRGBA
    on_danger::ColorRGBA
    space_xs::Float32
    space_sm::Float32
    space_md::Float32
    space_lg::Float32
    radius_lg::Float32
    shadow_color::ColorRGBA
    shadow_blur_sm::Float32
    shadow_blur_md::Float32
    shadow_blur_lg::Float32
    glow_color::ColorRGBA
    glow_blur::Float32
    focus_ring_width::Float32
    anim_speed::Float32
    button_text_align::TextAlign
    form_label_align::TextAlign
    density::UIDensity
end

# Preserve the original positional constructor for existing themes.
ThemeTokens(args::Vararg{Any,22}) = ThemeTokens(args..., DENSITY_STANDARD)

"""
    density_metrics(th::Theme, tk::ThemeTokens) -> DensityMetrics
    density_metrics(ui::UIContext) -> DensityMetrics

Resolve the current logical sizes without applying a display scale. Body
text follows the active theme and spacing follows the medium spacing token.
"""
@inline function density_metrics(th::Theme, tk::ThemeTokens)::DensityMetrics
    d = tk.density
    if d == DENSITY_COMPACT
        return DensityMetrics(th.font_md * (16f0 / 19f0), 28f0, 22f0, 14f0, tk.space_md * 0.5f0)
    elseif d == DENSITY_COMFORTABLE
        return DensityMetrics(th.font_md * (21f0 / 19f0), 40f0, 36f0, 20f0, tk.space_md * 1.5f0)
    elseif d == DENSITY_TOUCH
        return DensityMetrics(th.font_md * (22f0 / 19f0), 48f0, 48f0, 24f0, tk.space_md * 2f0)
    end
    return DensityMetrics(th.font_md, 36f0, 28f0, 16f0, tk.space_md)
end

"""
    theme_tokens(th::Theme) -> ThemeTokens

Derive default [`ThemeTokens`](@ref) from `th` (`0 B`).
"""
@inline function theme_tokens(th::Theme)::ThemeTokens
    return ThemeTokens(
        th.surface,
        with_alpha(th.surface, 0xff),
        with_alpha(th.accent, 0x2c),
        _lerp_rgba(th.danger, rgba(255, 255, 255), 0.16f0),
        _lerp_rgba(th.danger, rgba(0, 0, 0), 0.18f0),
        _contrast_on(th.accent, th.text),
        _contrast_on(th.danger, th.text),
        4.0f0,
        6.0f0,
        8.0f0,
        14.0f0,
        max(th.radius_md * 1.25f0, th.radius_md),
        ColorRGBA(0x20000000),
        4.0f0,
        8.0f0,
        14.0f0,
        with_alpha(th.accent, 0x55),
        8.0f0,
        2.4f0,
        10.0f0,
        TEXT_CENTER,
        TEXT_START,
        DENSITY_STANDARD
    )
end

"""
    with_tokens(tk::ThemeTokens; ...) -> ThemeTokens

Return a copy of `tk` with any specified design token keyword arguments overridden (`0 B`).
"""
@inline function with_tokens(tk::ThemeTokens;
                             surface_elevated::ColorRGBA = tk.surface_elevated,
                             surface_overlay::ColorRGBA = tk.surface_overlay,
                             accent_subtle::ColorRGBA = tk.accent_subtle,
                             danger_hover::ColorRGBA = tk.danger_hover,
                             danger_active::ColorRGBA = tk.danger_active,
                             on_accent::ColorRGBA = tk.on_accent,
                             on_danger::ColorRGBA = tk.on_danger,
                             space_xs::Float32 = tk.space_xs,
                             space_sm::Float32 = tk.space_sm,
                             space_md::Float32 = tk.space_md,
                             space_lg::Float32 = tk.space_lg,
                             radius_lg::Float32 = tk.radius_lg,
                             shadow_color::ColorRGBA = tk.shadow_color,
                             shadow_blur_sm::Float32 = tk.shadow_blur_sm,
                             shadow_blur_md::Float32 = tk.shadow_blur_md,
                             shadow_blur_lg::Float32 = tk.shadow_blur_lg,
                             glow_color::ColorRGBA = tk.glow_color,
                             glow_blur::Float32 = tk.glow_blur,
                             focus_ring_width::Float32 = tk.focus_ring_width,
                             anim_speed::Float32 = tk.anim_speed,
                             button_text_align::TextAlign = tk.button_text_align,
                             form_label_align::TextAlign = tk.form_label_align,
                             density::UIDensity = tk.density)::ThemeTokens
    return ThemeTokens(
        surface_elevated, surface_overlay, accent_subtle,
        danger_hover, danger_active, on_accent, on_danger,
        space_xs, space_sm, space_md, space_lg, radius_lg,
        shadow_color, shadow_blur_sm, shadow_blur_md, shadow_blur_lg,
        glow_color, glow_blur, focus_ring_width, anim_speed,
        button_text_align, form_label_align, density
    )
end

"""
    elevation_shadow(tk::ThemeTokens, level::ElevationLevel) -> Tuple{ColorRGBA, Float32, Float32}

Resolve `level` against `tk` into `(shadow_color, blur_radius, y_offset)` (`0 B`).
"""
@inline function elevation_shadow(tk::ThemeTokens, level::ElevationLevel)::Tuple{ColorRGBA, Float32, Float32}
    if level == ELEV_NONE
        return (ColorRGBA(0x00000000), 0.0f0, 0.0f0)
    elseif level == ELEV_SM
        return (tk.shadow_color, tk.shadow_blur_sm, tk.shadow_blur_sm * 0.25f0)
    elseif level == ELEV_LG
        return (tk.shadow_color, tk.shadow_blur_lg, tk.shadow_blur_lg * 0.25f0)
    end
    return (tk.shadow_color, tk.shadow_blur_md, tk.shadow_blur_md * 0.25f0)
end

const ENTRY_FLAG_SPLIT_INIT   = UInt32(0x01)
const ENTRY_FLAG_OPEN         = UInt32(0x02)
const ENTRY_FLAG_DRAGGING     = UInt32(0x04)
const ENTRY_FLAG_SECTION_INIT = UInt32(0x08)
const ENTRY_FLAG_TREE_INIT    = UInt32(0x10)
const ENTRY_FLAG_DRAGGING_H   = UInt32(0x20)
"""
    ENTRY_FLAG_SPLIT_INIT
    ENTRY_FLAG_OPEN
    ENTRY_FLAG_DRAGGING
    ENTRY_FLAG_SECTION_INIT
    ENTRY_FLAG_TREE_INIT

Bitmask flags (`UInt32`) stored in [`WidgetEntry`](@ref) `.flags` inside [`WidgetStateStore`](@ref).
"""
ENTRY_FLAG_SPLIT_INIT, ENTRY_FLAG_OPEN, ENTRY_FLAG_DRAGGING, ENTRY_FLAG_SECTION_INIT, ENTRY_FLAG_TREE_INIT

"""
    WidgetEntry

Concrete `isbits` retained per-widget state slot in [`WidgetStateStore`](@ref),
storing resolved `rect`, scroll offsets, split ratio, and interaction flags.
"""
struct WidgetEntry
    id::WidgetID
    last_seen_frame::UInt32
    scroll_x::Float32
    scroll_y::Float32
    scroll_target_y::Float32
    split_ratio::Float32
    hover_t::Float32
    active_t::Float32
    flags::UInt32
    last_rect::Rect
    content_h::Float32
    drag_offset::Float32
end

@inline function _empty_widget_entry()::WidgetEntry
    return WidgetEntry(
        WIDGET_ID_NONE, UInt32(0),
        0.0f0, 0.0f0, 0.0f0, 0.35f0, 0.0f0, 0.0f0,
        UInt32(0), Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0),
        0.0f0, 0.0f0
    )
end

"""
    DragPayload

Concrete `isbits` active drag-and-drop payload stored in [`UIContext`](@ref) for
[`begin_drag_source!`](@ref) and [`begin_drop_target!`](@ref) (`0 B/frame`).
"""
struct DragPayload
    active::Bool
    dragging::Bool
    kind::UInt16
    source_id::WidgetID
    index::Int32
    start_x::Float32
    start_y::Float32
end

@inline _empty_drag_payload()::DragPayload =
    DragPayload(false, false, UInt16(0), WIDGET_ID_NONE, Int32(0), 0.0f0, 0.0f0)

"""
    MotionSettings(; reduced = false, press = 0.08f0, hover = 0.15f0, menu = 0.18f0,
                   card = 0.24f0, dock = 0.30f0, page = 0.35f0)

Suggested durations in seconds for custom transitions. Pass the settings to
[`set_motion!`](@ref) on a UI context. Reduced motion skips transitions,
widget hover and press interpolation, smooth scrolling and spinner rotation.
"""
Base.@kwdef struct MotionSettings
    reduced::Bool = false
    press::Float32 = 0.08f0
    hover::Float32 = 0.15f0
    menu::Float32 = 0.18f0
    card::Float32 = 0.24f0
    dock::Float32 = 0.30f0
    page::Float32 = 0.35f0
end

"""
    WidgetStateStore(cap::Int = 512)

Open-addressing hash table mapping [`WidgetID`](@ref) to [`WidgetEntry`](@ref) across frames
with `0 B` steady-state allocations.

# Stable fields

None. Widget authors use [`state_get_or_insert!`](@ref) and the widget functions.

# Do not read or construct positionally

`entries`, `capacity`, and `count` are the hash table. Do not build a `WidgetStateStore` by field position.
"""
mutable struct WidgetStateStore
    ids::Vector{UInt64}
    entries::Vector{WidgetEntry}
    capacity::Int32
    count::Int32
    motion::MotionSettings
end

function WidgetStateStore(cap::Int = 512)
    p2 = 16
    while p2 < cap
        p2 *= 2
    end
    ids = zeros(UInt64, p2)
    entries = Vector{WidgetEntry}(undef, p2)
    empty = _empty_widget_entry()
    @inbounds for i in 1:p2
        entries[i] = empty
    end
    return WidgetStateStore(ids, entries, Int32(p2), Int32(0), MotionSettings())
end

"""
    state_find_slot(store::WidgetStateStore, id::WidgetID) -> Int32

Return the 1-based slot index of `id` in `store`, or `Int32(0)` if not present (`0 B` allocation).
"""
function state_find_slot(store::WidgetStateStore, id::WidgetID)::Int32
    raw = id.raw
    raw == UInt64(0) && return Int32(0)
    cap = Int(store.capacity)
    mask = UInt64(cap - 1)
    idx = Int(raw & mask) + 1
    ids = store.ids
    @inbounds for _ in 1:cap
        k = ids[idx]
        if k == raw
            return Int32(idx)
        elseif k == UInt64(0)
            return Int32(0)
        end
        idx = (idx == cap) ? 1 : (idx + 1)
    end
    return Int32(0)
end

function _store_compact_or_grow!(store::WidgetStateStore, frame::UInt32)::Nothing
    old_ids = store.ids
    old_entries = store.entries
    old_cap = Int(store.capacity)
    live = 0
    @inbounds for i in 1:old_cap
        k = old_ids[i]
        if k != UInt64(0) && (frame - old_entries[i].last_seen_frame) <= UInt32(2)
            live += 1
        end
    end
    new_cap = (live * 2 >= old_cap) ? (old_cap * 2) : old_cap
    new_ids = zeros(UInt64, new_cap)
    new_entries = Vector{WidgetEntry}(undef, new_cap)
    empty = _empty_widget_entry()
    @inbounds for i in 1:new_cap
        new_entries[i] = empty
    end
    mask = UInt64(new_cap - 1)
    inserted = Int32(0)
    @inbounds for i in 1:old_cap
        k = old_ids[i]
        if k != UInt64(0)
            e = old_entries[i]
            if (frame - e.last_seen_frame) <= UInt32(2)
                idx = Int(k & mask) + 1
                while new_ids[idx] != UInt64(0)
                    idx = (idx == new_cap) ? 1 : (idx + 1)
                end
                new_ids[idx] = k
                new_entries[idx] = e
                inserted += Int32(1)
            end
        end
    end
    store.ids = new_ids
    store.entries = new_entries
    store.capacity = Int32(new_cap)
    store.count = inserted
    return nothing
end

@inline function _lerp_rgba(a::ColorRGBA, b::ColorRGBA, t::Float32)::ColorRGBA
    tt = clamp(t, 0.0f0, 1.0f0)
    tt <= 0.0f0 && return a
    tt >= 1.0f0 && return b
    ar = Float32(color_r(a)); ag = Float32(color_g(a)); ab = Float32(color_b(a)); aa = Float32(color_a(a))
    br = Float32(color_r(b)); bg = Float32(color_g(b)); bb = Float32(color_b(b)); ba = Float32(color_a(b))
    return rgba(
        unsafe_trunc(Int, clamp(ar + (br - ar) * tt + 0.5f0, 0.0f0, 255.0f0)),
        unsafe_trunc(Int, clamp(ag + (bg - ag) * tt + 0.5f0, 0.0f0, 255.0f0)),
        unsafe_trunc(Int, clamp(ab + (bb - ab) * tt + 0.5f0, 0.0f0, 255.0f0)),
        unsafe_trunc(Int, clamp(aa + (ba - aa) * tt + 0.5f0, 0.0f0, 255.0f0))
    )
end

function state_step_anim!(store::WidgetStateStore, id::WidgetID, hov::Bool, act::Bool,
                          dt::Float32, frame::UInt32, speed::Float32 = 10.0f0)::Tuple{Float32, Float32, Bool}
    slot = state_get_or_insert!(store, id, frame)
    slot <= Int32(0) && return (hov ? 1.0f0 : 0.0f0, act ? 1.0f0 : 0.0f0, false)
    @inbounds begin
        e = store.entries[slot]
        step = store.motion.reduced ? 1f0 : clamp(dt * speed, 0.01f0, 1.0f0)
        th = hov ? 1.0f0 : 0.0f0
        ta = act ? 1.0f0 : 0.0f0
        nh = abs(th - e.hover_t) <= 0.01f0 ? th : (e.hover_t + (th - e.hover_t) * step)
        na = abs(ta - e.active_t) <= 0.01f0 ? ta : (e.active_t + (ta - e.active_t) * step)
        moving = (nh != th) || (na != ta)
        store.entries[slot] = WidgetEntry(
            e.id, frame, e.scroll_x, e.scroll_y, e.scroll_target_y, e.split_ratio,
            nh, na, e.flags, e.last_rect, e.content_h, e.drag_offset
        )
        return (nh, na, moving)
    end
end

"""
    state_get_or_insert!(store::WidgetStateStore, id::WidgetID, frame::UInt32) -> Int32

Look up `id` in `store` or insert a fresh [`WidgetEntry`](@ref) stamped with `frame`,
returning its 1-based slot index (`0 B` steady-state allocation).
"""
function state_get_or_insert!(store::WidgetStateStore, id::WidgetID, frame::UInt32)::Int32
    raw = id.raw
    raw == UInt64(0) && return Int32(0)
    if (Int(store.count) + 1) * 4 >= Int(store.capacity) * 3
        _store_compact_or_grow!(store, frame)
    end
    cap = Int(store.capacity)
    mask = UInt64(cap - 1)
    idx = Int(raw & mask) + 1
    ids = store.ids
    entries = store.entries
    @inbounds for _ in 1:cap
        k = ids[idx]
        if k == raw
            e = entries[idx]
            if e.last_seen_frame != frame
                entries[idx] = WidgetEntry(
                    e.id, frame, e.scroll_x, e.scroll_y, e.scroll_target_y, e.split_ratio,
                    e.hover_t, e.active_t, e.flags, e.last_rect,
                    e.content_h, e.drag_offset
                )
            end
            return Int32(idx)
        elseif k == UInt64(0)
            ids[idx] = raw
            entries[idx] = WidgetEntry(
                id, frame, 0.0f0, 0.0f0, 0.0f0, 0.35f0,
                0.0f0, 0.0f0, UInt32(0), Rect(0.0f0, 0.0f0, 0.0f0, 0.0f0),
                0.0f0, 0.0f0
            )
            store.count += Int32(1)
            return Int32(idx)
        end
        idx = (idx == cap) ? 1 : (idx + 1)
    end
    return Int32(0)
end

"""
    state_update_rect!(store::WidgetStateStore, id::WidgetID, rect::Rect, frame::UInt32)

Record the resolved layout `rect` for `id` in `store` (`0 B` allocation).
"""
function state_update_rect!(store::WidgetStateStore, id::WidgetID, rect::Rect, frame::UInt32)::Nothing
    slot = state_get_or_insert!(store, id, frame)
    slot <= Int32(0) && return nothing
    @inbounds begin
        e = store.entries[slot]
        store.entries[slot] = WidgetEntry(
            e.id, frame, e.scroll_x, e.scroll_y, e.scroll_target_y, e.split_ratio,
            e.hover_t, e.active_t, e.flags, rect, e.content_h, e.drag_offset
        )
    end
    return nothing
end

"""
    state_update_scroll!(store::WidgetStateStore, id::WidgetID, sx::Float32, sy::Float32, drag_off::Float32, flags::UInt32, frame::UInt32; target_y = sy)

Update retained scroll offsets `(sx, sy)` and `target_y` for `id` in `store` (`0 B` allocation).
"""
function state_update_scroll!(store::WidgetStateStore, id::WidgetID, sx::Float32, sy::Float32,
                              drag_off::Float32, flags::UInt32, frame::UInt32;
                              target_y::Float32 = sy)::Nothing
    slot = state_get_or_insert!(store, id, frame)
    slot <= Int32(0) && return nothing
    @inbounds begin
        e = store.entries[slot]
        store.entries[slot] = WidgetEntry(
            e.id, frame, sx, sy, target_y, e.split_ratio,
            e.hover_t, e.active_t, flags, e.last_rect, e.content_h, drag_off
        )
    end
    return nothing
end

"""
    state_update_content_h!(store::WidgetStateStore, id::WidgetID, content_h::Float32, frame::UInt32)

Record measured scrollable `content_h` for `id` in `store` (`0 B` allocation).
"""
function state_update_content_h!(store::WidgetStateStore, id::WidgetID, content_h::Float32, frame::UInt32)::Nothing
    slot = state_get_or_insert!(store, id, frame)
    slot <= Int32(0) && return nothing
    @inbounds begin
        e = store.entries[slot]
        store.entries[slot] = WidgetEntry(
            e.id, frame, e.scroll_x, e.scroll_y, e.scroll_target_y, e.split_ratio,
            e.hover_t, e.active_t, e.flags, e.last_rect, content_h, e.drag_offset
        )
    end
    return nothing
end

"""
    state_update_split!(store::WidgetStateStore, id::WidgetID, ratio::Float32, flags::UInt32, frame::UInt32)

Update retained split `ratio` and `flags` for `id` in `store` (`0 B` allocation).
"""
function state_update_split!(store::WidgetStateStore, id::WidgetID, ratio::Float32, flags::UInt32, frame::UInt32)::Nothing
    slot = state_get_or_insert!(store, id, frame)
    slot <= Int32(0) && return nothing
    @inbounds begin
        e = store.entries[slot]
        store.entries[slot] = WidgetEntry(
            e.id, frame, e.scroll_x, e.scroll_y, e.scroll_target_y, ratio,
            e.hover_t, e.active_t, flags, e.last_rect, e.content_h, e.drag_offset
        )
    end
    return nothing
end

"""
    state_update_flags!(store::WidgetStateStore, id::WidgetID, flags::UInt32, frame::UInt32)

Update retained bitmask `flags` for `id` in `store` (`0 B` allocation).
"""
function state_update_flags!(store::WidgetStateStore, id::WidgetID, flags::UInt32, frame::UInt32)::Nothing
    slot = state_get_or_insert!(store, id, frame)
    slot <= Int32(0) && return nothing
    @inbounds begin
        e = store.entries[slot]
        store.entries[slot] = WidgetEntry(
            e.id, frame, e.scroll_x, e.scroll_y, e.scroll_target_y, e.split_ratio,
            e.hover_t, e.active_t, flags, e.last_rect, e.content_h, e.drag_offset
        )
    end
    return nothing
end

"""
    FocusState(cap::Int = 256)

Tracks the currently focused [`WidgetID`](@ref) and the per-frame Tab-order focusable widget ring.

# Stable fields

`focused_id` is the supported read. Move focus with the focus helpers.

# Do not read or construct positionally

The order rings and counters are frame encoding. Do not build a `FocusState` by field position.
"""
mutable struct FocusState
    focused_id::WidgetID
    requested_focus::WidgetID
    clicked_any_focusable::Bool
    show_ring::Bool
    focus_order::Vector{WidgetID}
    focus_count::Int32
    prev_focus_order::Vector{WidgetID}
    prev_focus_count::Int32
end

function FocusState(cap::Int = 256)
    return FocusState(
        WIDGET_ID_NONE, WIDGET_ID_NONE, false, false,
        fill(WIDGET_ID_NONE, cap), Int32(0),
        fill(WIDGET_ID_NONE, cap), Int32(0)
    )
end

const EDIT_OP_INSERT = UInt8(0x01)
const EDIT_OP_DELETE = UInt8(0x02)
const EDIT_OP_CONT   = UInt8(0x80)
const EDIT_OP_MASK   = UInt8(0x0f)

"""
    EditOp

Concrete `isbits` edit operation (`0x01=insert`, `0x02=delete`, `0x80=continues previous step`) stored inside [`EditHistory`](@ref).
"""
struct EditOp
    kind::UInt8
    pos::Int32
    slab_off::Int32
    len::Int32
    cursor_before::Int32
    cursor_after::Int32
end

"""
    EditHistory(; op_cap = 256, slab_cap = 65536)

Preallocated zero-allocation Undo/Redo op-ring and fixed-size byte slab (`64 KiB` default for
[`CodeBuffer`](@ref), `8 KiB` for [`TextBuffer`](@ref)). Oversized edits or multi-op groups
that cannot fit in the slab clear undo/redo history instead of leaving stale ops.

# Stable fields

None. Undo and redo go through [`text_buffer_undo!`](@ref) and [`text_buffer_redo!`](@ref).

# Do not read or construct positionally

`ops`, `slab`, and the cursors are the undo slab. Do not build an `EditHistory` by field position.
"""
mutable struct EditHistory
    ops::Vector{EditOp}
    slab::Vector{UInt8}
    count::Int32
    cursor::Int32
    slab_used::Int32
end

function EditHistory(; op_cap::Int = 256, slab_cap::Int = 65536)
    return EditHistory(
        fill(EditOp(0x00, Int32(0), Int32(0), Int32(0), Int32(0), Int32(0)), max(op_cap, 16)),
        Vector{UInt8}(undef, max(slab_cap, 256)),
        Int32(0), Int32(0), Int32(0)
    )
end

@inline function edit_history_clear!(h::EditHistory)::Nothing
    h.count = Int32(0)
    h.cursor = Int32(0)
    h.slab_used = Int32(0)
    return nothing
end

@inline edit_history_can_undo(h::EditHistory)::Bool = h.cursor > Int32(0)
@inline edit_history_can_redo(h::EditHistory)::Bool = h.cursor < h.count

function _history_evict_half!(h::EditHistory)::Nothing
    cnt = Int(h.count)
    drop = max(1, div(cnt, 2))
    while drop < cnt && (h.ops[drop + 1].kind & EDIT_OP_CONT) != 0x00
        drop += 1
    end
    drop >= cnt && (edit_history_clear!(h); return nothing)
    first_keep = @inbounds h.ops[drop + 1]
    byte_shift = Int(first_keep.slab_off)
    rem_bytes = max(Int(h.slab_used) - byte_shift, 0)
    @inbounds for i in 1:rem_bytes
        h.slab[i] = h.slab[byte_shift + i]
    end
    rem_ops = cnt - drop
    @inbounds for i in 1:rem_ops
        op = h.ops[drop + i]
        h.ops[i] = EditOp(op.kind, op.pos, op.slab_off - Int32(byte_shift), op.len, op.cursor_before, op.cursor_after)
    end
    h.count = Int32(rem_ops)
    h.cursor = Int32(max(Int(h.cursor) - drop, 0))
    h.slab_used = Int32(rem_bytes)
    return nothing
end

function _history_evict_until_space!(evict_fn::F, h::EditHistory, need_ops::Int, need_bytes::Int)::Nothing where {F}
    while Int(h.count) + need_ops > length(h.ops) || Int(h.slab_used) + need_bytes > length(h.slab)
        prev_count = h.count
        prev_used = h.slab_used
        evict_fn(h)
        made_progress = h.count >= Int32(0) && h.slab_used >= Int32(0) &&
                        h.count <= prev_count && h.slab_used <= prev_used &&
                        (h.count < prev_count || h.slab_used < prev_used)
        made_progress || error("EditHistory eviction made no progress")
    end
    return nothing
end

function edit_history_record!(h::EditHistory, kind::UInt8, pos::Int32,
                              src::Vector{UInt8}, src_off::Int, len::Int,
                              cb::Int32, ca::Int32)::Nothing
    len <= 0 && return nothing
    _history_ensure_group_space!(h, 1, len) || return nothing
    off = Int(h.slab_used)
    for i in 1:len
        h.slab[off + i] = src[src_off + i]
    end
    h.count += Int32(1)
    h.cursor = h.count
    h.slab_used = Int32(off + len)
    h.ops[h.count] = EditOp(kind, pos, Int32(off), Int32(len), cb, ca)
    return nothing
end

function _history_ensure_group_space!(h::EditHistory, need_ops::Int, need_bytes::Int)::Bool
    if need_ops > length(h.ops) || need_bytes > length(h.slab)
        edit_history_clear!(h)
        return false
    end
    if h.cursor < h.count
        h.count = h.cursor
        h.slab_used = h.cursor > Int32(0) ?
            (@inbounds h.ops[h.cursor].slab_off + h.ops[h.cursor].len) : Int32(0)
    end
    _history_evict_until_space!(_history_evict_half!, h, need_ops, need_bytes)
    return true
end

@inline function _is_word_byte(b::UInt8)::Bool
    return (b >= UInt8('a') && b <= UInt8('z')) ||
           (b >= UInt8('A') && b <= UInt8('Z')) ||
           (b >= UInt8('0') && b <= UInt8('9')) ||
           b == UInt8('_') || b >= UInt8(0x80)
end

function _word_prev_boundary(bytes::Vector{UInt8}, pos::Int32)::Int32
    p = Int(pos)
    p <= 0 && return Int32(0)
    @inbounds while p > 0 && !_is_word_byte(bytes[p])
        p -= 1
    end
    @inbounds while p > 0 && _is_word_byte(bytes[p])
        p -= 1
    end
    return Int32(p)
end

function _word_next_boundary(bytes::Vector{UInt8}, len::Int32, pos::Int32)::Int32
    p = Int(pos)
    n = Int(len)
    p >= n && return len
    @inbounds while p < n && !_is_word_byte(bytes[p + 1])
        p += 1
    end
    @inbounds while p < n && _is_word_byte(bytes[p + 1])
        p += 1
    end
    return Int32(p)
end

function _word_bounds_at(bytes::Vector{UInt8}, len::Int32, pos::Int32)::Tuple{Int32, Int32}
    n = Int(len)
    n <= 0 && return (Int32(0), Int32(0))
    p = clamp(Int(pos), 0, n)
    @inbounds while p > 0 && p < n && (bytes[p + 1] & 0xc0) == 0x80
        p -= 1
    end
    idx = (p < n && _is_word_byte(@inbounds bytes[p + 1])) ? (p + 1) :
          (p > 0 && _is_word_byte(@inbounds bytes[p])) ? p : 0
    if idx == 0
        p0 = max(p - 1, 0)
        p1 = min(p + 1, n)
        return (Int32(p0), Int32(p1))
    end
    lo = idx - 1
    hi = idx
    @inbounds while lo > 0 && _is_word_byte(bytes[lo])
        lo -= 1
    end
    @inbounds while hi < n && _is_word_byte(bytes[hi + 1])
        hi += 1
    end
    return (Int32(lo), Int32(hi))
end

"""
    TextBuffer(initial::String = ""; capacity::Int = 256)

Preallocated UTF-8 byte buffer with cursor, selection anchor, horizontal scroll state, and a
fixed-size [`EditHistory`](@ref) undo slab (`8 KiB` default; `EditHistory` defaults to `64 KiB`,
and oversized edits clear undo history) for [`ui_text_input!`](@ref) and [`ui_spinbox!`](@ref)
(`0 B/frame` steady-state editing).

# Stable fields

`len`, `cursor`, and `sel_anchor` are the cursor surface. `sel_anchor == -1` means no selection. Edit with `text_buffer_insert_bytes!`, `text_buffer_backspace!`, `text_buffer_delete!`, and `text_buffer_handle_input!`.

# Do not read or construct positionally

`bytes` is the UTF-8 slab. `history`, `blink_t`, and `dragging_sel` are editor bookkeeping. Construct with `TextBuffer`.
"""
mutable struct TextBuffer
    bytes::Vector{UInt8}
    len::Int32
    cursor::Int32
    sel_anchor::Int32
    blink_t::Float32
    history::EditHistory
    dragging_sel::Bool
end

function TextBuffer(initial::String = ""; capacity::Int = 256)
    n = ncodeunits(initial)
    cap = max(capacity, max(n, 16))
    buf = Vector{UInt8}(undef, cap)
    @inbounds for i in 1:n
        buf[i] = codeunit(initial, i)
    end
    return TextBuffer(buf, Int32(n), Int32(n), Int32(-1), 0.0f0, EditHistory(; op_cap = 128, slab_cap = 8192), false)
end

"""
    LogBuffer(capacity::Int = 512)

Ring buffer of log lines with scroll/follow-tail state used by [`ui_text_area!`](@ref).

# Stable fields

None. Use [`push_log_line!`](@ref), [`clear_log!`](@ref), [`log_line_count`](@ref), and [`log_get_line`](@ref).

# Do not read or construct positionally

`lines`, `head`, and `count` are the ring. Do not build a `LogBuffer` by field position.
"""
mutable struct LogBuffer
    lines::Vector{String}
    head::Int32
    count::Int32
    capacity::Int32
    scroll_y::Float32
    follow_tail::Bool
end

function LogBuffer(capacity::Int = 512)
    cap = max(capacity, 8)
    return LogBuffer(fill("", cap), Int32(0), Int32(0), Int32(cap), 0.0f0, true)
end

"""
    log_line_count(lb::LogBuffer) -> Int

Return the number of lines currently stored in `lb`.
"""
@inline log_line_count(lb::LogBuffer)::Int = Int(lb.count)

"""
    clear_log!(lb::LogBuffer)

Reset `lb` to empty (`0` lines) and reset `scroll_y`.
"""
function clear_log!(lb::LogBuffer)::Nothing
    lb.head = Int32(0)
    lb.count = Int32(0)
    lb.scroll_y = 0.0f0
    return nothing
end

"""
    push_log_line!(lb::LogBuffer, line::String)

Append `line` to `lb`, overwriting the oldest entry once `lb.capacity` is reached.
"""
function push_log_line!(lb::LogBuffer, line::String)::Nothing
    cap = Int(lb.capacity)
    idx = (Int(lb.head) % cap) + 1
    @inbounds lb.lines[idx] = line
    lb.head = Int32(idx)
    if Int(lb.count) < cap
        lb.count = Int32(Int(lb.count) + 1)
    end
    return nothing
end

"""
    log_get_line(lb::LogBuffer, i::Int) -> String

Return the 1-based `i`-th line in `lb` (oldest to newest), or `""` if out of bounds.
"""
@inline function log_get_line(lb::LogBuffer, i::Int)::String
    cnt = Int(lb.count)
    (i < 1 || i > cnt) && return ""
    cap = Int(lb.capacity)
    oldest = mod1(Int(lb.head) - cnt + 1, cap)
    idx = mod1(oldest + i - 1, cap)
    @inbounds return lb.lines[idx]
end

# ---------------------------------------------------------------------------
# Phase B Desktop Widget States (Milestone 7, 0 B/frame)
# ---------------------------------------------------------------------------

"""
    ComboBoxState(; capacity::Int = 64)

Retained filter [`TextBuffer`](@ref) and match cache for [`ui_combobox!`](@ref).

# Stable fields

`is_open` is the supported read. The combobox widget owns the filter and the match cache.

# Do not read or construct positionally

`filter`, `matched_idx`, `matched_labels`, and `match_count` are widget scratch. Do not build a `ComboBoxState` by field position.
"""
mutable struct ComboBoxState
    filter::TextBuffer
    is_open::Bool
    matched_idx::Vector{Int32}
    matched_labels::Vector{String}
    match_count::Int32
end

function ComboBoxState(; capacity::Int = 64)
    cap = max(capacity, 16)
    return ComboBoxState(TextBuffer(; capacity = 64), false, zeros(Int32, cap), fill("", cap), Int32(0))
end

"""
    ColorPickerState(initial::ColorRGBA = rgba(59, 130, 246))

Retained HSV + alpha state and backing [`Texture2D`](@ref) SV/Hue gradients for [`ui_color_picker!`](@ref).

# Stable fields

`h`, `s`, `v`, and `alpha` are the supported color. Convert with [`rgba_to_hsv`](@ref) and [`hsv_to_rgba`](@ref).

# Do not read or construct positionally

`sv_tex`, `hue_tex`, and the drag flags are picker scratch. Do not build a `ColorPickerState` by field position.
"""
mutable struct ColorPickerState
    h::Float32
    s::Float32
    v::Float32
    alpha::UInt8
    sv_tex::Texture2D
    hue_tex::Texture2D
    cached_h::Float32
    dragging_sv::Bool
    dragging_hue::Bool
end

"""
    rgba_to_hsv(c::ColorRGBA) -> Tuple{Float32, Float32, Float32}

Convert an ARGB [`ColorRGBA`](@ref) to normalized `(h, s, v)` components in `0.0f0..1.0f0`.
"""
function rgba_to_hsv(c::ColorRGBA)::Tuple{Float32, Float32, Float32}
    r = Float32(color_r(c)) / 255.0f0
    g = Float32(color_g(c)) / 255.0f0
    b = Float32(color_b(c)) / 255.0f0
    mx = max(r, max(g, b))
    mn = min(r, min(g, b))
    d = mx - mn
    h = 0.0f0
    if d > 1.0f-6
        if mx == r
            h = mod((g - b) / d, 6.0f0) / 6.0f0
        elseif mx == g
            h = ((b - r) / d + 2.0f0) / 6.0f0
        else
            h = ((r - g) / d + 4.0f0) / 6.0f0
        end
        h < 0.0f0 && (h += 1.0f0)
    end
    s = mx > 1.0f-6 ? (d / mx) : 0.0f0
    return (h, s, mx)
end

"""
    hsv_to_rgba(h::Float32, s::Float32, v::Float32, a::UInt8 = 0xff) -> ColorRGBA

Convert normalized `(h, s, v)` components in `0.0f0..1.0f0` and alpha `a` to [`ColorRGBA`](@ref).
"""
function hsv_to_rgba(h::Float32, s::Float32, v::Float32, a::UInt8 = 0xff)::ColorRGBA
    hh = clamp(h, 0.0f0, 1.0f0) * 6.0f0
    ss = clamp(s, 0.0f0, 1.0f0)
    vv = clamp(v, 0.0f0, 1.0f0)
    i = unsafe_trunc(Int, floor(hh)) % 6
    f = hh - floor(hh)
    p = vv * (1.0f0 - ss)
    q = vv * (1.0f0 - f * ss)
    t = vv * (1.0f0 - (1.0f0 - f) * ss)
    r, g, b = if i == 0; (vv, t, p)
    elseif i == 1; (q, vv, p)
    elseif i == 2; (p, vv, t)
    elseif i == 3; (p, q, vv)
    elseif i == 4; (t, p, vv)
    else; (vv, p, q)
    end
    return rgba(unsafe_trunc(Int, clamp(r * 255.0f0 + 0.5f0, 0.0f0, 255.0f0)),
                unsafe_trunc(Int, clamp(g * 255.0f0 + 0.5f0, 0.0f0, 255.0f0)),
                unsafe_trunc(Int, clamp(b * 255.0f0 + 0.5f0, 0.0f0, 255.0f0)), Int(a))
end

function ColorPickerState(initial::ColorRGBA = rgba(59, 130, 246))
    h, s, v = rgba_to_hsv(initial)
    return ColorPickerState(h, s, v, UInt8(color_a(initial)), Texture2D(32, 32), Texture2D(16, 32), -1.0f0, false, false)
end

"""
    CommandItem(id::Int32, label::String, category::String, shortcut::String)

Entry descriptor displayed inside [`ui_command_palette!`](@ref).

# Stable fields

`id`, `label`, `category`, and `shortcut` are the supported surface.

# Do not read or construct positionally

Construct with `CommandItem(id, label, category, shortcut)`.
"""
struct CommandItem
    id::Int32
    label::String
    category::String
    shortcut::String
end

"""
    CommandPaletteState(; capacity::Int = 64)

Retained open/closed state, query [`TextBuffer`](@ref), and selection index for [`ui_command_palette!`](@ref).

# Stable fields

`is_open` and `selected_idx` are the supported reads. Open and close with [`open_command_palette!`](@ref) and [`close_command_palette!`](@ref).

# Do not read or construct positionally

`query`, `matched_idx`, and `match_count` are palette scratch. Do not build a `CommandPaletteState` by field position.
"""
mutable struct CommandPaletteState
    is_open::Bool
    query::TextBuffer
    selected_idx::Int32
    matched_idx::Vector{Int32}
    match_count::Int32
end

function CommandPaletteState(; capacity::Int = 64)
    cap = max(capacity, 16)
    return CommandPaletteState(false, TextBuffer(; capacity = 64), Int32(1), zeros(Int32, cap), Int32(0))
end

@enum SyntaxMode::UInt8 begin
    SYNTAX_NONE  = 0x00
    SYNTAX_JULIA = 0x01
    SYNTAX_INI   = 0x02
end
"""
    SyntaxMode
    SYNTAX_NONE
    SYNTAX_JULIA
    SYNTAX_INI

Syntax-highlighting mode (`UInt8` enum) for [`ui_code_editor!`](@ref).
"""
SyntaxMode, SYNTAX_NONE, SYNTAX_JULIA, SYNTAX_INI

"""
    CodeBuffer(initial::String = ""; capacity::Int = 8192)

Preallocated multi-line UTF-8 text buffer with line-start index table, selection anchor,
scroll state, and a fixed `64 KiB` [`EditHistory`](@ref) slab (oversized edits clear undo
history) for [`ui_code_editor!`](@ref).

# Stable fields

`len`, `cursor`, and `sel_anchor` are the cursor surface. Edit through [`ui_code_editor!`](@ref).

# Do not read or construct positionally

`bytes`, `line_starts`, `history`, and the find buffers are editor storage. Do not build a `CodeBuffer` by field position.
"""
mutable struct CodeBuffer
    bytes::Vector{UInt8}
    len::Int32
    cursor::Int32
    sel_anchor::Int32
    line_starts::Vector{Int32}
    line_count::Int32
    scroll_y::Float32
    desired_col::Int32
    blink_t::Float32
    history::EditHistory
    find_buf::TextBuffer
    replace_buf::TextBuffer
    find_open::Bool
    replace_open::Bool
    find_case::Bool
    find_focus::UInt8
    dragging_sel::Bool
end

"""
    code_buffer_rebuild_lines!(cb::CodeBuffer)

Recompute the 1-based line-start byte offsets in `cb.line_starts` after edits.
"""
function code_buffer_rebuild_lines!(cb::CodeBuffer)::Nothing
    n = Int(cb.len)
    lc = 1
    @inbounds cb.line_starts[1] = Int32(1)
    @inbounds for i in 1:n
        if cb.bytes[i] == UInt8('\n')
            lc += 1
            if lc > length(cb.line_starts)
                resize!(cb.line_starts, length(cb.line_starts) * 2)
            end
            cb.line_starts[lc] = Int32(i + 1)
        end
    end
    cb.line_count = Int32(lc)
    return nothing
end

function CodeBuffer(initial::String = ""; capacity::Int = 8192)
    n = ncodeunits(initial)
    cap = max(capacity, max(n, 256))
    buf = Vector{UInt8}(undef, cap)
    @inbounds for i in 1:n
        buf[i] = codeunit(initial, i)
    end
    ls = zeros(Int32, 256)
    cb = CodeBuffer(
        buf, Int32(n), Int32(n), Int32(-1), ls, Int32(1), 0.0f0, Int32(0), 0.0f0,
        EditHistory(; op_cap = 256, slab_cap = 65536),
        TextBuffer(; capacity = 128), TextBuffer(; capacity = 128),
        false, false, false, UInt8(0), false
    )
    code_buffer_rebuild_lines!(cb)
    return cb
end

"""
    CodeEditorRenderReq

Per-frame render request bridging [`ui_code_editor!`](@ref) with [`LayoutBuffer`](@ref).
"""
struct CodeEditorRenderReq
    cb::CodeBuffer
    syntax::SyntaxMode
    show_line_numbers::Bool
end

"""Timing curve for [`step_transition`](@ref)."""
@enum EasingCurve::UInt8 begin
    EASE_LINEAR
    EASE_SMOOTHSTEP
    EASE_OUT_CUBIC
end

"""
    ScalarTransition(value::Float32)

Caller-owned, allocation-free transition state. Store the result of each
[`step_transition`](@ref) and draw `state.value`. The transition has settled when
`state.start == state.target`. Start with a finite value.
"""
struct ScalarTransition
    start::Float32
    value::Float32
    target::Float32
    elapsed::Float32
end

@inline function ScalarTransition(value::Float32)
    isfinite(value) || throw(ArgumentError("initial value must be finite"))
    return ScalarTransition(value, value, value, 0.0f0)
end

@inline function _ease(t::Float32, curve::EasingCurve)::Float32
    curve == EASE_LINEAR && return t
    curve == EASE_OUT_CUBIC && return 1.0f0 - (1.0f0 - t)^3
    return t * t * (3.0f0 - 2.0f0 * t)
end

"""
    CubicBezier(x1, y1, x2, y2)

Timing curve with endpoints (0, 0) and (1, 1). The two time coordinates
must lie in [0, 1]. Vertical coordinates may overshoot. Use Float32 values.
"""
struct CubicBezier
    x1::Float32
    y1::Float32
    x2::Float32
    y2::Float32
    function CubicBezier(x1::Float32, y1::Float32, x2::Float32, y2::Float32)
        0f0 <= x1 <= 1f0 && 0f0 <= x2 <= 1f0 && isfinite(y1) && isfinite(y2) ||
            throw(ArgumentError("expected finite controls and time coordinates in [0, 1]"))
        new(x1, y1, x2, y2)
    end
end

@inline function _bezier_axis(u, a, b)
    v = 1.0 - u
    return 3.0 * u * v * (v * a + u * b) + u^3
end

function _ease(t::Float32, c::CubicBezier)::Float32
    (t <= 0f0 || t >= 1f0) && return t
    # Solve x(u) = t first. Bisection also handles stationary tangents.
    lo, hi = 0.0, 1.0
    for _ in 1:26
        u = (lo + hi) * 0.5
        x = _bezier_axis(u, c.x1, c.x2)
        if x < t
            lo = u
        elseif x > t
            hi = u
        else
            return Float32(_bezier_axis(u, c.y1, c.y2))
        end
    end
    return Float32(_bezier_axis((lo + hi) * 0.5, c.y1, c.y2))
end

"""
    MotionValue(color; offset = Vec2(0f0, 0f0), scale = 1f0, opacity = 1f0)

A visual pose with a logical offset, centered scale, opacity and RGBA tint.
Use [`motion_rect`](@ref) and [`motion_color`](@ref) to draw it.
"""
struct MotionValue
    color::ColorRGBA
    offset::Vec2
    scale::Float32
    opacity::Float32
end

function MotionValue(color::ColorRGBA; offset::Vec2 = Vec2(0f0, 0f0),
                     scale::Float32 = 1f0, opacity::Float32 = 1f0)
    isfinite(offset.x) && isfinite(offset.y) && isfinite(scale) && isfinite(opacity) ||
        throw(ArgumentError("expected finite motion values"))
    return MotionValue(color, offset, max(0f0, scale), clamp(opacity, 0f0, 1f0))
end

"""Transform a drawing rectangle around its center. Keep the original rectangle for input."""
@inline function motion_rect(r::Rect, v::MotionValue)::Rect
    w, h = r.w * v.scale, r.h * v.scale
    return Rect(r.x + (r.w - w) * 0.5f0 + v.offset.x,
                r.y + (r.h - h) * 0.5f0 + v.offset.y, w, h)
end

"""Apply the current opacity to a pose's existing color alpha."""
@inline motion_color(v::MotionValue) = with_alpha(v.color, round(UInt8, color_a(v.color) * v.opacity))

"""
    MotionTransition(value::MotionValue)

Caller-owned transition coordinating offset, scale, opacity and color on one
clock. Keep the result of [`step_transition`](@ref) or [`ui_transition!`](@ref).
"""
struct MotionTransition
    start::MotionValue
    value::MotionValue
    target::MotionValue
    elapsed::Float32
end
MotionTransition(v::MotionValue) = MotionTransition(v, v, v, 0f0)

"""Delay in seconds for one-based entrance index `i` at the given interval."""
@inline stagger_delay(i::Int, interval::Float32 = 0.04f0) =
    i <= 1 || !isfinite(interval) ? 0f0 : (i - 1) * max(interval, 0f0)

@inline function _motion_mix(a::Float32, b::Float32, t::Float32)
    value = muladd(Float64(b) - Float64(a), Float64(t), Float64(a))
    return Float32(clamp(value, -floatmax(Float32), floatmax(Float32)))
end

@inline function _motion_mix(a::MotionValue, b::MotionValue, t::Float32)
    offset = Vec2(_motion_mix(a.offset.x, b.offset.x, t), _motion_mix(a.offset.y, b.offset.y, t))
    return MotionValue(_lerp_rgba(a.color, b.color, t), offset,
                       max(0f0, _motion_mix(a.scale, b.scale, t)),
                       clamp(_motion_mix(a.opacity, b.opacity, t), 0f0, 1f0))
end

@inline function _advance_transition(state::T, target, dt, duration, curve, delay)::T where T
    changed = target != state.target
    start = changed ? state.value : state.start
    if start == target || !(isfinite(duration) && duration > 0f0)
        return T(target)
    end
    wait = isfinite(delay) ? max(0f0, delay) : 0f0
    elapsed = (changed ? -wait : state.elapsed) + (isfinite(dt) && dt > 0f0 ? dt : 0f0)
    elapsed >= duration && return T(target)
    value = elapsed <= 0f0 ? start : _motion_mix(start, target, _ease(elapsed / duration, curve))
    return T(start, value, target, elapsed)
end

"""
    step_transition(state, target, dt, duration, curve = EASE_SMOOTHSTEP; delay = 0f0)

Advance a [`ScalarTransition`](@ref) or [`MotionTransition`](@ref) in seconds.
A changed target starts from the displayed value. Delay applies once per
new target. Choose a built-in curve or a [`CubicBezier`](@ref). Nonpositive
or nonfinite durations snap to the target. Invalid time deltas contribute no
time and nonfinite scalar targets are ignored.
"""
@inline function step_transition(state::ScalarTransition, target::Float32,
                                 dt::Float32, duration::Float32,
                                 curve::Union{EasingCurve,CubicBezier} = EASE_SMOOTHSTEP;
                                 delay::Float32 = 0f0)::ScalarTransition
    return _advance_transition(state, isfinite(target) ? target : state.target, dt, duration, curve, delay)
end

@inline function step_transition(state::MotionTransition, target::MotionValue,
                                 dt::Float32, duration::Float32,
                                 curve::Union{EasingCurve,CubicBezier} = EASE_SMOOTHSTEP;
                                 delay::Float32 = 0f0)::MotionTransition
    return _advance_transition(state, target, dt, duration, curve, delay)
end
