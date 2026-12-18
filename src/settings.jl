# Trim-Safe INI / Key-Value Settings Persistence (Platform Shell).
# Uses libc fopen/fread/fwrite/fclose directly with zero external dependencies.

"""
    SettingsStore()

Trim-safe INI key/value configuration store organized by `[section]` and `key`.
Persist via [`settings_load!`](@ref) and [`settings_save`](@ref).

# Stable fields

None. Read keys with `settings_get_string`, `settings_get_float`, `settings_get_int`, and `settings_get_bool`. Write with [`settings_set!`](@ref). `settings_save` takes `(store, path)` and does not mutate the store. [`settings_load!`](@ref) takes `(store, path)`.

# Do not read or construct positionally

`sections`, `keys`, and `values` are parallel vectors. Do not build a `SettingsStore` by field position.
"""
mutable struct SettingsStore
    sections::Vector{String}
    keys::Vector{String}
    values::Vector{String}
end

function SettingsStore()
    return SettingsStore(String[], String[], String[])
end

function _settings_find(st::SettingsStore, section::String, key::String)::Int
    n = length(st.keys)
    @inbounds for i in 1:n
        if st.sections[i] == section && st.keys[i] == key
            return i
        end
    end
    return 0
end

"""
    settings_set!(st::SettingsStore, section::String, key::String, val::String)
    settings_set!(st::SettingsStore, section::String, key::String, val::Float64)
    settings_set!(st::SettingsStore, section::String, key::String, val::Int64)
    settings_set!(st::SettingsStore, section::String, key::String, val::Bool)

Set `key` in `[section]` of `st` to `val`.
"""
function settings_set!(st::SettingsStore, section::String, key::String, val::String)::Nothing
    idx = _settings_find(st, section, key)
    if idx > 0
        @inbounds st.values[idx] = val
    else
        push!(st.sections, section)
        push!(st.keys, key)
        push!(st.values, val)
    end
    return nothing
end

function settings_set!(st::SettingsStore, section::String, key::String, val::Float64)::Nothing
    settings_set!(st, section, key, string(val))
    return nothing
end

function settings_set!(st::SettingsStore, section::String, key::String, val::Int64)::Nothing
    settings_set!(st, section, key, string(val))
    return nothing
end

function settings_set!(st::SettingsStore, section::String, key::String, val::Bool)::Nothing
    settings_set!(st, section, key, val ? "true" : "false")
    return nothing
end

"""
    settings_get_string(st::SettingsStore, section::String, key::String, default = "") -> String

Return the string value for `(section, key)` in `st`, or `default` if absent.
"""
function settings_get_string(st::SettingsStore, section::String, key::String, default::String = "")::String
    idx = _settings_find(st, section, key)
    idx > 0 && return (@inbounds st.values[idx])
    return default
end

"""
    settings_get_float(st::SettingsStore, section::String, key::String, default = 0.0) -> Float64

Parse and return the `Float64` value for `(section, key)` in `st`, or `default` if absent/invalid.
"""
function settings_get_float(st::SettingsStore, section::String, key::String, default::Float64 = 0.0)::Float64
    idx = _settings_find(st, section, key)
    idx <= 0 && return default
    v = tryparse(Float64, strip(@inbounds st.values[idx]))
    return v === nothing ? default : v
end

"""
    settings_get_int(st::SettingsStore, section::String, key::String, default = Int64(0)) -> Int64

Parse and return the `Int64` value for `(section, key)` in `st`, or `default` if absent/invalid.
"""
function settings_get_int(st::SettingsStore, section::String, key::String, default::Int64 = Int64(0))::Int64
    idx = _settings_find(st, section, key)
    idx <= 0 && return default
    v = tryparse(Int64, strip(@inbounds st.values[idx]))
    return v === nothing ? default : v
end

"""
    settings_get_bool(st::SettingsStore, section::String, key::String, default = false) -> Bool

Parse and return the `Bool` value (`true`/`1`/`yes`/`on`) for `(section, key)` in `st`, or `default`.
"""
function settings_get_bool(st::SettingsStore, section::String, key::String, default::Bool = false)::Bool
    idx = _settings_find(st, section, key)
    idx <= 0 && return default
    s = lowercase(strip(@inbounds st.values[idx]))
    (s == "true" || s == "1" || s == "yes" || s == "on") && return true
    (s == "false" || s == "0" || s == "no" || s == "off") && return false
    return default
end

function _settings_read_all(path::String)::String
    isempty(path) && return ""
    bytes, code = read_regular_file(path, SETTINGS_MAX_FILE_BYTES)
    (code != READ_FILE_OK || isempty(bytes)) && return ""
    return String(bytes)
end

"""
    settings_load!(st::SettingsStore, path::String) -> Bool

Load INI settings from `path` into `st`, returning `true` on success (`--trim=safe`).
Non-regular paths and files over 1 MiB fail immediately.
"""
function settings_load!(st::SettingsStore, path::String)::Bool
    empty!(st.sections); empty!(st.keys); empty!(st.values)
    raw = _settings_read_all(path)
    isempty(raw) && return false
    cur_sec = "general"
    for line_raw in eachsplit(raw, '\n')
        line = strip(replace(line_raw, '\r' => ""))
        (isempty(line) || startswith(line, "#") || startswith(line, ";")) && continue
        if startswith(line, "[") && endswith(line, "]") && length(line) >= 3
            sec = strip(SubString(line, 2, lastindex(line) - 1))
            !isempty(sec) && (cur_sec = String(sec))
            continue
        end
        eq = findfirst('=', line)
        eq === nothing && continue
        k = strip(SubString(line, 1, prevind(line, eq)))
        v = strip(SubString(line, nextind(line, eq)))
        isempty(k) && continue
        settings_set!(st, cur_sec, String(k), String(v))
    end
    return true
end

"""
    settings_save(st::SettingsStore, path::String) -> Bool

Write `st` as an INI file at `path` using `libc` `fopen`/`fwrite`, returning `true` on success (`--trim=safe`).
"""
function settings_save(st::SettingsStore, path::String)::Bool
    isempty(path) && return false
    fp = ccall(:fopen, Ptr{Cvoid}, (Cstring, Cstring), path, "wb")
    fp == C_NULL && return false
    ok = true
    seen_secs = String[]
    n = length(st.keys)
    @inbounds for i in 1:n
        sec = st.sections[i]
        sec in seen_secs && continue
        push!(seen_secs, sec)
        ok = ok && (ccall(:fputs, Cint, (Cstring, Ptr{Cvoid}), "[" * sec * "]\n", fp) >= Cint(0))
        for j in i:n
            if st.sections[j] == sec
                line = st.keys[j] * " = " * st.values[j] * "\n"
                ok = ok && (ccall(:fputs, Cint, (Cstring, Ptr{Cvoid}), line, fp) >= Cint(0))
            end
        end
        ok = ok && (ccall(:fputs, Cint, (Cstring, Ptr{Cvoid}), "\n", fp) >= Cint(0))
    end
    return ccall(:fclose, Cint, (Ptr{Cvoid},), fp) == Cint(0) && ok
end

"""
    save_dock_layout!(st::SettingsStore, ds::DockSpace; section = "dock", key = "layout")

Serialize `ds` via [`dock_serialize_layout`](@ref) and store it in `st`.
"""
function save_dock_layout!(st::SettingsStore, ds::DockSpace;
                           section::String = "dock", key::String = "layout")::Nothing
    settings_set!(st, section, key, dock_serialize_layout(ds))
    return nothing
end

"""
    load_dock_layout!(st::SettingsStore, ds::DockSpace; section = "dock", key = "layout") -> Bool

Restore `ds` from `st` via [`dock_deserialize_layout!`](@ref), returning `true` if a valid layout was loaded.
"""
function load_dock_layout!(st::SettingsStore, ds::DockSpace;
                           section::String = "dock", key::String = "layout")::Bool
    raw = settings_get_string(st, section, key, "")
    isempty(raw) && return false
    return dock_deserialize_layout!(ds, raw)
end

@inline function _hex_nibble(v::UInt32)::UInt8
    vv = UInt8(v & UInt32(0x0f))
    return vv < UInt8(10) ? (UInt8('0') + vv) : (UInt8('A') + (vv - UInt8(10)))
end

function _rgba_to_hex(c::ColorRGBA)::String
    r = color_r(c); g = color_g(c); b = color_b(c); a = color_a(c)
    buf = Vector{UInt8}(undef, 9)
    @inbounds begin
        buf[1] = UInt8('#')
        buf[2] = _hex_nibble((r >> 4) & 0x0f); buf[3] = _hex_nibble(r & 0x0f)
        buf[4] = _hex_nibble((g >> 4) & 0x0f); buf[5] = _hex_nibble(g & 0x0f)
        buf[6] = _hex_nibble((b >> 4) & 0x0f); buf[7] = _hex_nibble(b & 0x0f)
        buf[8] = _hex_nibble((a >> 4) & 0x0f); buf[9] = _hex_nibble(a & 0x0f)
    end
    return String(buf)
end

@inline function _parse_hex_byte(s::String, idx::Int)::Int
    c1 = codeunit(s, idx)
    c2 = codeunit(s, idx + 1)
    n1 = (c1 >= UInt8('0') && c1 <= UInt8('9')) ? Int(c1 - UInt8('0')) :
         (c1 >= UInt8('A') && c1 <= UInt8('F')) ? Int(c1 - UInt8('A') + 10) :
         (c1 >= UInt8('a') && c1 <= UInt8('f')) ? Int(c1 - UInt8('a') + 10) : -1
    n2 = (c2 >= UInt8('0') && c2 <= UInt8('9')) ? Int(c2 - UInt8('0')) :
         (c2 >= UInt8('A') && c2 <= UInt8('F')) ? Int(c2 - UInt8('A') + 10) :
         (c2 >= UInt8('a') && c2 <= UInt8('f')) ? Int(c2 - UInt8('a') + 10) : -1
    (n1 < 0 || n2 < 0) && return -1
    return (n1 << 4) | n2
end

function _parse_hex_rgba(raw::String, fallback::ColorRGBA)::ColorRGBA
    s = String(strip(raw))
    n = ncodeunits(s)
    start = (n > 0 && codeunit(s, 1) == UInt8('#')) ? 2 : 1
    rem = n - start + 1
    (rem == 6 || rem == 8) || return fallback
    r = _parse_hex_byte(s, start)
    g = _parse_hex_byte(s, start + 2)
    b = _parse_hex_byte(s, start + 4)
    a = rem == 8 ? _parse_hex_byte(s, start + 6) : 255
    (r < 0 || g < 0 || b < 0 || a < 0) && return fallback
    return rgba(r, g, b, a)
end

function _populate_theme_ini!(st::SettingsStore, th::Theme)::Nothing
    sec = "theme"
    settings_set!(st, sec, "bg", _rgba_to_hex(th.bg))
    settings_set!(st, sec, "surface", _rgba_to_hex(th.surface))
    settings_set!(st, sec, "surface_alt", _rgba_to_hex(th.surface_alt))
    settings_set!(st, sec, "border", _rgba_to_hex(th.border))
    settings_set!(st, sec, "border_focus", _rgba_to_hex(th.border_focus))
    settings_set!(st, sec, "accent", _rgba_to_hex(th.accent))
    settings_set!(st, sec, "accent_hover", _rgba_to_hex(th.accent_hover))
    settings_set!(st, sec, "accent_active", _rgba_to_hex(th.accent_active))
    settings_set!(st, sec, "accent_alt", _rgba_to_hex(th.accent_alt))
    settings_set!(st, sec, "accent_alt_hover", _rgba_to_hex(th.accent_alt_hover))
    settings_set!(st, sec, "accent_alt_active", _rgba_to_hex(th.accent_alt_active))
    settings_set!(st, sec, "text", _rgba_to_hex(th.text))
    settings_set!(st, sec, "text_muted", _rgba_to_hex(th.text_muted))
    settings_set!(st, sec, "success", _rgba_to_hex(th.success))
    settings_set!(st, sec, "warning", _rgba_to_hex(th.warning))
    settings_set!(st, sec, "danger", _rgba_to_hex(th.danger))
    settings_set!(st, sec, "radius_sm", string(th.radius_sm))
    settings_set!(st, sec, "radius_md", string(th.radius_md))
    settings_set!(st, sec, "border_width", string(th.border_width))
    settings_set!(st, sec, "font_sm", string(th.font_sm))
    settings_set!(st, sec, "font_md", string(th.font_md))
    settings_set!(st, sec, "font_lg", string(th.font_lg))
    settings_set!(st, sec, "panel_header_h", string(th.panel_header_h))
    return nothing
end

function _read_theme_ini(st::SettingsStore, base::Theme)::Theme
    sec = "theme"
    cget(k::String, fb::ColorRGBA) = _parse_hex_rgba(settings_get_string(st, sec, k, ""), fb)
    fget(k::String, fb::Float32) = Float32(settings_get_float(st, sec, k, Float64(fb)))
    return Theme(
        cget("bg", base.bg), cget("surface", base.surface), cget("surface_alt", base.surface_alt),
        cget("border", base.border), cget("border_focus", base.border_focus),
        cget("accent", base.accent), cget("accent_hover", base.accent_hover), cget("accent_active", base.accent_active),
        cget("accent_alt", base.accent_alt), cget("accent_alt_hover", base.accent_alt_hover), cget("accent_alt_active", base.accent_alt_active),
        cget("text", base.text), cget("text_muted", base.text_muted),
        cget("success", base.success), cget("warning", base.warning), cget("danger", base.danger),
        fget("radius_sm", base.radius_sm), fget("radius_md", base.radius_md), fget("border_width", base.border_width),
        fget("font_sm", base.font_sm), fget("font_md", base.font_md), fget("font_lg", base.font_lg), fget("panel_header_h", base.panel_header_h)
    )
end

@inline function _text_align_h_str(h::TextAlignH)::String
    h == TEXT_ALIGN_CENTER && return "center"
    h == TEXT_ALIGN_END && return "end"
    return "start"
end

@inline function _text_align_v_str(v::TextAlignV)::String
    v == TEXT_VALIGN_TOP && return "top"
    v == TEXT_VALIGN_BOTTOM && return "bottom"
    return "center"
end

@inline _text_align_to_str(ta::TextAlign)::String =
    _text_align_h_str(ta.h) * "," * _text_align_v_str(ta.v)

function _parse_text_align(s::String, fb::TextAlign)::TextAlign
    t = strip(lowercase(s))
    isempty(t) && return fb
    parts = split(t, ',')
    length(parts) == 2 || return fb
    hs = strip(parts[1])
    vs = strip(parts[2])
    h = hs == "start" ? TEXT_ALIGN_START :
        hs == "center" ? TEXT_ALIGN_CENTER :
        hs == "end" ? TEXT_ALIGN_END : return fb
    v = vs == "top" ? TEXT_VALIGN_TOP :
        vs == "center" ? TEXT_VALIGN_CENTER :
        vs == "bottom" ? TEXT_VALIGN_BOTTOM : return fb
    return TextAlign(h, v)
end

"""
    save_theme_ini(path::String, th::Theme) -> Bool
    save_theme_ini(path::String, th::Theme, tk::ThemeTokens) -> Bool

Persist `th` colors and typography/radius metrics to an INI file at `path` (`[theme]`, `--trim=safe`).
The 3-argument method also writes `[theme.tokens]` for [`ThemeTokens`](@ref).
"""
function save_theme_ini(path::String, th::Theme)::Bool
    st = SettingsStore()
    _populate_theme_ini!(st, th)
    return settings_save(st, path)
end

@inline function _density_name(d::UIDensity)::String
    d == DENSITY_COMPACT && return "compact"
    d == DENSITY_COMFORTABLE && return "comfortable"
    d == DENSITY_TOUCH && return "touch"
    return "standard"
end

@inline function _read_density(value::String)::UIDensity
    value == "compact" && return DENSITY_COMPACT
    value == "comfortable" && return DENSITY_COMFORTABLE
    value == "touch" && return DENSITY_TOUCH
    return DENSITY_STANDARD
end

function save_theme_ini(path::String, th::Theme, tk::ThemeTokens)::Bool
    st = SettingsStore()
    _populate_theme_ini!(st, th)
    tsec = "theme.tokens"
    settings_set!(st, tsec, "density", _density_name(tk.density))
    settings_set!(st, tsec, "surface_elevated", _rgba_to_hex(tk.surface_elevated))
    settings_set!(st, tsec, "surface_overlay", _rgba_to_hex(tk.surface_overlay))
    settings_set!(st, tsec, "accent_subtle", _rgba_to_hex(tk.accent_subtle))
    settings_set!(st, tsec, "danger_hover", _rgba_to_hex(tk.danger_hover))
    settings_set!(st, tsec, "danger_active", _rgba_to_hex(tk.danger_active))
    settings_set!(st, tsec, "on_accent", _rgba_to_hex(tk.on_accent))
    settings_set!(st, tsec, "on_danger", _rgba_to_hex(tk.on_danger))
    settings_set!(st, tsec, "space_xs", string(tk.space_xs))
    settings_set!(st, tsec, "space_sm", string(tk.space_sm))
    settings_set!(st, tsec, "space_md", string(tk.space_md))
    settings_set!(st, tsec, "space_lg", string(tk.space_lg))
    settings_set!(st, tsec, "radius_lg", string(tk.radius_lg))
    settings_set!(st, tsec, "shadow_color", _rgba_to_hex(tk.shadow_color))
    settings_set!(st, tsec, "shadow_blur_sm", string(tk.shadow_blur_sm))
    settings_set!(st, tsec, "shadow_blur_md", string(tk.shadow_blur_md))
    settings_set!(st, tsec, "shadow_blur_lg", string(tk.shadow_blur_lg))
    settings_set!(st, tsec, "glow_color", _rgba_to_hex(tk.glow_color))
    settings_set!(st, tsec, "glow_blur", string(tk.glow_blur))
    settings_set!(st, tsec, "focus_ring_width", string(tk.focus_ring_width))
    settings_set!(st, tsec, "anim_speed", string(tk.anim_speed))
    settings_set!(st, tsec, "button_text_align", _text_align_to_str(tk.button_text_align))
    settings_set!(st, tsec, "form_label_align", _text_align_to_str(tk.form_label_align))
    return settings_save(st, path)
end

"""
    load_theme_ini(path::String; base = dark_theme()) -> Theme

Load a [`Theme`](@ref) from an INI file at `path` under `[theme]`, falling back to `base` for missing keys (`--trim=safe`).
"""
function load_theme_ini(path::String; base::Theme = dark_theme())::Theme
    st = SettingsStore()
    settings_load!(st, path) || return base
    return _read_theme_ini(st, base)
end

"""
    load_theme_ini_tokens(path::String; base = dark_theme()) -> Tuple{Theme, ThemeTokens}

Load both [`Theme`](@ref) (`[theme]`) and [`ThemeTokens`](@ref) (`[theme.tokens]`) from `path`.
Missing `[theme.tokens]` sections or keys fall back to `theme_tokens(loaded_theme)` (`--trim=safe`).
"""
function load_theme_ini_tokens(path::String; base::Theme = dark_theme())::Tuple{Theme, ThemeTokens}
    st = SettingsStore()
    settings_load!(st, path) || return (base, theme_tokens(base))
    th = _read_theme_ini(st, base)
    fb_tk = theme_tokens(th)
    tsec = "theme.tokens"
    tcget(k::String, fb::ColorRGBA) = _parse_hex_rgba(settings_get_string(st, tsec, k, ""), fb)
    function tfget(k::String, fb::Float32; min_val::Float32 = 0.0f0)::Float32
        v = Float32(settings_get_float(st, tsec, k, Float64(fb)))
        return (isfinite(v) && v >= min_val) ? v : fb
    end
    tk = ThemeTokens(
        tcget("surface_elevated", fb_tk.surface_elevated),
        tcget("surface_overlay", fb_tk.surface_overlay),
        tcget("accent_subtle", fb_tk.accent_subtle),
        tcget("danger_hover", fb_tk.danger_hover),
        tcget("danger_active", fb_tk.danger_active),
        tcget("on_accent", fb_tk.on_accent),
        tcget("on_danger", fb_tk.on_danger),
        tfget("space_xs", fb_tk.space_xs),
        tfget("space_sm", fb_tk.space_sm),
        tfget("space_md", fb_tk.space_md),
        tfget("space_lg", fb_tk.space_lg),
        tfget("radius_lg", fb_tk.radius_lg),
        tcget("shadow_color", fb_tk.shadow_color),
        tfget("shadow_blur_sm", fb_tk.shadow_blur_sm),
        tfget("shadow_blur_md", fb_tk.shadow_blur_md),
        tfget("shadow_blur_lg", fb_tk.shadow_blur_lg),
        tcget("glow_color", fb_tk.glow_color),
        tfget("glow_blur", fb_tk.glow_blur),
        tfget("focus_ring_width", fb_tk.focus_ring_width),
        tfget("anim_speed", fb_tk.anim_speed; min_val = 0.1f0),
        _parse_text_align(settings_get_string(st, tsec, "button_text_align", ""), fb_tk.button_text_align),
        _parse_text_align(settings_get_string(st, tsec, "form_label_align", ""), fb_tk.form_label_align),
        _read_density(settings_get_string(st, tsec, "density", "")),
    )
    return (th, tk)
end

"""
    save_window_geometry!(path::String, x::Int, y::Int, w::Int, h::Int; maximized = false) -> Bool

Persist window position, dimensions, and maximized flag to an INI file at `path` (`[window]`, `--trim=safe`).
"""
function save_window_geometry!(path::String, x::Int, y::Int, w::Int, h::Int; maximized::Bool = false)::Bool
    st = SettingsStore()
    sec = "window"
    settings_set!(st, sec, "x", string(x))
    settings_set!(st, sec, "y", string(y))
    settings_set!(st, sec, "w", string(w))
    settings_set!(st, sec, "h", string(h))
    settings_set!(st, sec, "maximized", maximized ? "true" : "false")
    return settings_save(st, path)
end

"""
    load_window_geometry!(path::String) -> Tuple{Bool, Int32, Int32, Int32, Int32, Bool}

Load saved window geometry from `path`, returning `(ok, x, y, w, h, maximized)` (`--trim=safe`).
"""
function load_window_geometry!(path::String)::Tuple{Bool, Int32, Int32, Int32, Int32, Bool}
    st = SettingsStore()
    settings_load!(st, path) || return (false, Int32(0), Int32(0), Int32(0), Int32(0), false)
    sec = "window"
    x = Int32(settings_get_int(st, sec, "x", Int64(0)))
    y = Int32(settings_get_int(st, sec, "y", Int64(0)))
    w = Int32(settings_get_int(st, sec, "w", Int64(0)))
    h = Int32(settings_get_int(st, sec, "h", Int64(0)))
    mx = settings_get_bool(st, sec, "maximized", false)
    return (w > Int32(0) && h > Int32(0), x, y, w, h, mx)
end
