# Trim-Safe INI / Key-Value Settings Persistence (Platform Shell).
# Uses libc fopen/fread/fwrite/fclose directly with zero external dependencies.

"""
    SettingsStore()

Trim-safe INI key/value configuration store organized by `[section]` and `key`.
Persist via [`settings_load!`](@ref) and [`settings_save`](@ref).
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
    fp = ccall(:fopen, Ptr{Cvoid}, (Cstring, Cstring), path, "rb")
    fp == C_NULL && return ""
    ccall(:fseek, Cint, (Ptr{Cvoid}, Clong, Cint), fp, Clong(0), Cint(2))
    sz = Int(ccall(:ftell, Clong, (Ptr{Cvoid},), fp))
    ccall(:fseek, Cint, (Ptr{Cvoid}, Clong, Cint), fp, Clong(0), Cint(0))
    if sz <= 0 || sz > 1_048_576
        ccall(:fclose, Cint, (Ptr{Cvoid},), fp)
        return ""
    end
    buf = Vector{UInt8}(undef, sz)
    nread = Int(GC.@preserve buf ccall(:fread, Csize_t, (Ptr{UInt8}, Csize_t, Csize_t, Ptr{Cvoid}),
                                        pointer(buf), Csize_t(1), Csize_t(sz), fp))
    ccall(:fclose, Cint, (Ptr{Cvoid},), fp)
    nread <= 0 && return ""
    nread < sz && resize!(buf, nread)
    return String(buf)
end

"""
    settings_load!(st::SettingsStore, path::String) -> Bool

Load INI settings from `path` into `st` using `libc` `fopen`/`fread`, returning `true` on success (`--trim=safe`).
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

"""
    save_theme_ini(path::String, th::Theme) -> Bool

Persist `th` colors and typography/radius metrics to an INI file at `path` (`[theme]`, `--trim=safe`).
"""
function save_theme_ini(path::String, th::Theme)::Bool
    st = SettingsStore()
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
    return settings_save(st, path)
end

"""
    load_theme_ini(path::String; base = dark_theme()) -> Theme

Load a [`Theme`](@ref) from an INI file at `path` under `[theme]`, falling back to `base` for missing keys (`--trim=safe`).
"""
function load_theme_ini(path::String; base::Theme = dark_theme())::Theme
    st = SettingsStore()
    settings_load!(st, path) || return base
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