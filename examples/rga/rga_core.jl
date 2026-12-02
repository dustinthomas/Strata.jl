# Pure-Julia RGA Spectrum Data Model, `.asc` / `.acs` Parser, and Leak-Check Physics.
# Zero external dependencies (no Printf, no ColorTypes) — uses Strata ColorRGBA.

const LEAK_MASSES = (28.0, 32.0, 40.0)
const AIR_PCT_N2  = 78.08
const AIR_PCT_O2  = 20.95
const AIR_PCT_AR  = 0.93
const AIR_I28_I32 = AIR_PCT_N2 / AIR_PCT_O2
const AIR_I28_I40 = AIR_PCT_N2 / AIR_PCT_AR
const AIR_I32_I40 = AIR_PCT_O2 / AIR_PCT_AR
const FARADAY_S_A_PER_TORR = 2.0e-4

const RGA_SERIES_PALETTE = (
    rgba(46, 107, 209),
    rgba(230, 102, 31),
    rgba(31, 158, 97),
    rgba(173, 71, 184),
    rgba(217, 158, 20),
    rgba(38, 173, 199),
    rgba(191, 56, 89),
    rgba(102, 102, 115),
)

@inline function leak_color(m::Float64)::ColorRGBA
    if abs(m - 28.0) <= 0.01
        return rgba(56, 145, 245)
    elseif abs(m - 32.0) <= 0.01
        return rgba(235, 82, 72)
    elseif abs(m - 40.0) <= 0.01
        return rgba(52, 195, 115)
    else
        return rgba(115, 140, 179)
    end
end

@inline function is_leak_mass(m::Float64)::Bool
    return abs(m - 28.0) <= 0.01 || abs(m - 32.0) <= 0.01 || abs(m - 40.0) <= 0.01
end

function gas_label_for_mass(m::Float64)::String
    mi = round(Int, m)
    abs(m - Float64(mi)) > 0.05 && return ""
    mi == 1  && return "H+"
    mi == 2  && return "H2"
    mi == 4  && return "He"
    mi == 12 && return "C"
    mi == 13 && return "CH"
    mi == 14 && return "N/CH2"
    mi == 15 && return "CH3"
    mi == 16 && return "O/CH4"
    mi == 17 && return "OH"
    mi == 18 && return "H2O"
    mi == 19 && return "F/H3O+"
    mi == 20 && return "Ar2+/HF"
    mi == 28 && return "N2/CO"
    mi == 29 && return "N2H/C2H5"
    mi == 30 && return "NO/C2H6"
    mi == 32 && return "O2"
    mi == 40 && return "Ar"
    mi == 44 && return "CO2"
    return ""
end

# ---------------------------------------------------------------------------
# Pure-Julia Formatting (called only on file load / state mutation)
# ---------------------------------------------------------------------------

function _lpad_zeros(s::String, n::Int)::String
    ns = ncodeunits(s)
    ns >= n && return s
    pad = n - ns
    buf = Vector{UInt8}(undef, n)
    @inbounds for i in 1:pad
        buf[i] = UInt8('0')
    end
    @inbounds for i in 1:ns
        buf[pad + i] = codeunit(s, i)
    end
    return String(buf)
end

function format_fixed(val::Float64, digits::Int)::String
    (!isfinite(val)) && return "n/a"
    neg = val < 0.0
    v = abs(val)
    scale = 10.0 ^ digits
    scaled = round(Int64, v * scale)
    ip = div(scaled, Int64(round(scale)))
    fp = rem(scaled, Int64(round(scale)))
    s = neg ? "-" * string(ip) : string(ip)
    if digits > 0
        fstr = _lpad_zeros(string(fp), digits)
        s = s * "." * fstr
    end
    return s
end

function format_sci(val::Float64, digits::Int = 2)::String
    !isfinite(val) && return "-"
    val == 0.0 && return "0"
    neg = val < 0.0
    v = abs(val)
    e = floor(Int, log10(v))
    mant = v / (10.0 ^ e)
    scale = 10.0 ^ digits
    m_scaled = round(Int64, mant * scale)
    limit = Int64(round(10.0 * scale))
    if m_scaled >= limit
        m_scaled = div(m_scaled, 10)
        e += 1
    end
    ip = div(m_scaled, Int64(round(scale)))
    fp = rem(m_scaled, Int64(round(scale)))
    esign = e >= 0 ? "+" : "-"
    eabs = abs(e)
    estr = eabs < 10 ? ("0" * string(eabs)) : string(eabs)
    fstr = digits > 0 ? ("." * _lpad_zeros(string(fp), digits)) : ""
    return (neg ? "-" : "") * string(ip) * fstr * "e" * esign * estr
end

function format_current(I::Float64)::String
    !isfinite(I) && return "-"
    I == 0.0 && return "0 A"
    return format_sci(I, 2) * " A"
end

function format_pressure_torr(P::Float64)::String
    (!isfinite(P) || P <= 0.0) && return "n/a"
    return format_sci(P, 1) * " Torr"
end

# ---------------------------------------------------------------------------
# Concrete Data Model
# ---------------------------------------------------------------------------

struct RGAPeakRow
    amu::Float64
    amu_str::String
    gas::String
    current::Float64
    formatted::String
    color::ColorRGBA
end

struct RGARatioRow
    name::String
    meas::Float64
    meas_str::String
    air::Float64
    air_str::String
    band_lo::Float64
    band_hi::Float64
    status_color::ColorRGBA
end

struct RGAMetrics
    I28::Float64
    I32::Float64
    I40::Float64
    I18::Float64
    r_28_32::Float64
    r_28_40::Float64
    r_32_40::Float64
    I_sum::Float64
    I_max::Float64
    P_est::Float64
    regime::String
    summary::String
    i_sum_str::String
    p_est_str::String
    peaks::Vector{RGAPeakRow}
    ratios::Vector{RGARatioRow}
end

mutable struct RGASeries
    name::String
    path::String
    base_name::String
    masses::Vector{Float64}
    currents::Vector{Float64}
    y_display::Vector{Float64}
    leak_masses::Vector{Float64}
    leak_y_display::Vector{Float64}
    bar_colors::Vector{ColorRGBA}
    leak_bar_colors::Vector{ColorRGBA}
    fillto::Float64
    sourcefile::String
    start_time::String
    color::ColorRGBA
    metrics::RGAMetrics
end

struct RGAFileEntry
    name::String
    path::String
end

# ---------------------------------------------------------------------------
# Leak-Check Physics
# ---------------------------------------------------------------------------

function current_at(masses::Vector{Float64}, currents::Vector{Float64}, target::Float64)::Float64
    @inbounds for i in 1:length(masses)
        if abs(masses[i] - target) <= 0.01
            return currents[i]
        end
    end
    return NaN
end

@inline function safe_ratio(a::Float64, b::Float64)::Float64
    (isnan(a) || isnan(b) || b == 0.0) && return NaN
    return a / b
end

function vacuum_regime_from_currents(currents::Vector{Float64})::Tuple{Float64, Float64, Float64, String}
    I_sum = 0.0
    I_max = 0.0
    @inbounds for c in currents
        if c > 0.0
            I_sum += c
        end
        if c > I_max
            I_max = c
        end
    end
    I_sum <= 0.0 && return (I_sum, I_max, NaN, "no signal")
    P_est = I_sum / FARADAY_S_A_PER_TORR
    regime = if P_est >= 1e-3
        "rough / med"
    elseif P_est >= 1e-6
        "medium-high"
    elseif P_est >= 1e-9
        "high vacuum"
    elseif P_est >= 1e-12
        "UHV-ish"
    else
        "Faraday floor"
    end
    return (I_sum, I_max, P_est, regime)
end

function ratio_status_color(meas::Float64, air::Float64; tol_frac::Float64 = 0.35)::ColorRGBA
    (isnan(meas) || air <= 0.0) && return rgba(140, 140, 140)
    err = abs(meas - air) / air
    if err <= tol_frac
        return rgba(46, 175, 95)
    elseif err <= tol_frac * 2.0
        return rgba(230, 160, 40)
    else
        return rgba(220, 70, 65)
    end
end

function empty_rga_metrics()::RGAMetrics
    ratios = [
        RGARatioRow("I28/I32", NaN, "n/a", AIR_I28_I32, format_fixed(AIR_I28_I32, 1), 2.5, 5.0, rgba(140, 140, 140)),
        RGARatioRow("I28/I40", NaN, "n/a", AIR_I28_I40, format_fixed(AIR_I28_I40, 0), 50.0, 120.0, rgba(140, 140, 140)),
        RGARatioRow("I32/I40", NaN, "n/a", AIR_I32_I40, format_fixed(AIR_I32_I40, 0), 12.0, 35.0, rgba(140, 140, 140)),
    ]
    peaks = [
        RGAPeakRow(28.0, "28", "N2/CO", NaN, "-", leak_color(28.0)),
        RGAPeakRow(32.0, "32", "O2", NaN, "-", leak_color(32.0)),
        RGAPeakRow(40.0, "40", "Ar", NaN, "-", leak_color(40.0)),
        RGAPeakRow(18.0, "18", "H2O", NaN, "-", rgba(56, 130, 210)),
    ]
    return RGAMetrics(
        NaN, NaN, NaN, NaN, NaN, NaN, NaN,
        0.0, 0.0, NaN, "-", "No spectrum - pick a series.",
        "0 A", "n/a", peaks, ratios
    )
end

function compute_rga_metrics(masses::Vector{Float64}, currents::Vector{Float64})::RGAMetrics
    I28 = current_at(masses, currents, 28.0)
    I32 = current_at(masses, currents, 32.0)
    I40 = current_at(masses, currents, 40.0)
    I18 = current_at(masses, currents, 18.0)
    r_28_32 = safe_ratio(I28, I32)
    r_28_40 = safe_ratio(I28, I40)
    r_32_40 = safe_ratio(I32, I40)
    I_sum, I_max, P_est, regime = vacuum_regime_from_currents(currents)

    bits = String[]
    if !isnan(r_28_32)
        if 2.5 <= r_28_32 <= 5.0
            push!(bits, "N2/O2=" * format_fixed(r_28_32, 2) * " air-like")
        else
            push!(bits, "N2/O2=" * format_fixed(r_28_32, 2) * " not air")
        end
    end
    if !isnan(I18) && !isnan(I32) && I18 > 3.0 * max(I32, 0.0)
        push!(bits, "H2O>>O2 (desorb)")
    end
    push!(bits, regime)
    summary = join(bits, " | ")

    ratios = [
        RGARatioRow("I28/I32", r_28_32, isnan(r_28_32) ? "n/a" : format_fixed(r_28_32, 2),
                    AIR_I28_I32, format_fixed(AIR_I28_I32, 1), 2.5, 5.0,
                    ratio_status_color(r_28_32, AIR_I28_I32)),
        RGARatioRow("I28/I40", r_28_40, isnan(r_28_40) ? "n/a" : format_fixed(r_28_40, 2),
                    AIR_I28_I40, format_fixed(AIR_I28_I40, 0), 50.0, 120.0,
                    ratio_status_color(r_28_40, AIR_I28_I40)),
        RGARatioRow("I32/I40", r_32_40, isnan(r_32_40) ? "n/a" : format_fixed(r_32_40, 2),
                    AIR_I32_I40, format_fixed(AIR_I32_I40, 0), 12.0, 35.0,
                    ratio_status_color(r_32_40, AIR_I32_I40)),
    ]
    peaks = [
        RGAPeakRow(28.0, "28", "N2/CO", I28, isnan(I28) ? "-" : format_sci(I28, 2), leak_color(28.0)),
        RGAPeakRow(32.0, "32", "O2",    I32, isnan(I32) ? "-" : format_sci(I32, 2), leak_color(32.0)),
        RGAPeakRow(40.0, "40", "Ar",    I40, isnan(I40) ? "-" : format_sci(I40, 2), leak_color(40.0)),
        RGAPeakRow(18.0, "18", "H2O",   I18, isnan(I18) ? "-" : format_sci(I18, 2), rgba(56, 130, 210)),
    ]
    return RGAMetrics(
        I28, I32, I40, I18, r_28_32, r_28_40, r_32_40,
        I_sum, I_max, P_est, regime, summary,
        format_sci(I_sum, 1) * " A", format_pressure_torr(P_est),
        peaks, ratios
    )
end

# ---------------------------------------------------------------------------
# `.asc` / `.acs` Parser & Series Builder
# ---------------------------------------------------------------------------

struct RawRGAScan
    masses::Vector{Float64}
    currents::Vector{Float64}
    sourcefile::String
    start_time::String
end

function _commit_rga_scan!(scans::Vector{RawRGAScan}, masses::Vector{Float64},
                           currents::Vector{Float64}, sourcefile::String,
                           scan_start::String, pending_start::String,
                           file_start_time::String)::Nothing
    if !isempty(masses)
        st = !isempty(scan_start) ? scan_start :
             (!isempty(pending_start) ? pending_start : file_start_time)
        push!(scans, RawRGAScan(copy(masses), copy(currents), sourcefile, st))
    end
    empty!(masses)
    empty!(currents)
    return nothing
end

function parse_rga_scans_text(text::String)::Vector{RawRGAScan}
    sourcefile = ""
    file_start_time = ""
    scans = RawRGAScan[]

    masses = Float64[]
    currents = Float64[]
    scan_start = ""
    pending_start = ""
    in_data = false

    for raw_line in split(text, '\n')
        stripped = strip(raw_line)
        isempty(stripped) && continue

        if startswith(stripped, "Sourcefile")
            parts = split(stripped, '\t')
            sourcefile = length(parts) >= 2 ? String(strip(parts[2])) : ""
            continue
        end
        if startswith(stripped, "Start Time")
            parts = split(stripped, '\t')
            t = length(parts) >= 2 ? String(strip(parts[2])) : ""
            isempty(file_start_time) && (file_start_time = t)
            pending_start = t
            continue
        end
        if startswith(stripped, "Mass [amu]")
            _commit_rga_scan!(scans, masses, currents, sourcefile, scan_start, pending_start, file_start_time)
            scan_start = pending_start
            in_data = true
            continue
        end
        if in_data
            parts = split(stripped, '\t')
            if length(parts) < 2
                _commit_rga_scan!(scans, masses, currents, sourcefile, scan_start, pending_start, file_start_time)
                scan_start = ""
                in_data = false
                continue
            end
            m = tryparse(Float64, strip(parts[1]))
            c = tryparse(Float64, strip(parts[2]))
            if m === nothing || c === nothing
                _commit_rga_scan!(scans, masses, currents, sourcefile, scan_start, pending_start, file_start_time)
                scan_start = ""
                in_data = false
                continue
            end
            push!(masses, m)
            push!(currents, c)
        end
    end
    _commit_rga_scan!(scans, masses, currents, sourcefile, scan_start, pending_start, file_start_time)
    return scans
end

function load_rga_scans(path::String)::Vector{RawRGAScan}
    isfile(path) || return RawRGAScan[]
    return parse_rga_scans_text(read(path, String))
end

function recompute_display!(s::RGASeries, log_y::Bool)::Nothing
    min_pos = Inf
    @inbounds for c in s.currents
        if c > 0.0 && c < min_pos
            min_pos = c
        end
    end
    floor_I = isfinite(min_pos) ? min_pos * 0.5 : 1e-15
    n = length(s.currents)
    if length(s.y_display) != n
        resize!(s.y_display, n)
    end
    @inbounds for i in 1:n
        c = s.currents[i]
        s.y_display[i] = log_y ? max(c, floor_I) : c
    end
    empty!(s.leak_masses)
    empty!(s.leak_y_display)
    @inbounds for i in 1:n
        m = s.masses[i]
        if is_leak_mass(m)
            push!(s.leak_masses, m)
            push!(s.leak_y_display, s.y_display[i])
        end
    end
    s.fillto = log_y ? floor_I * 0.5 : 0.0
    return nothing
end

function fill_rga_bar_colors!(s::RGASeries, color_by_series::Bool)::Nothing
    n = length(s.masses)
    length(s.bar_colors) != n && resize!(s.bar_colors, n)
    empty!(s.leak_bar_colors)
    @inbounds for i in 1:n
        m = s.masses[i]
        c = s.currents[i]
        col = if color_by_series
            c > 0.0 ? with_alpha(s.color, 0xe0) : with_alpha(s.color, 0x5a)
        elseif is_leak_mass(m)
            with_alpha(leak_color(m), 0xe8)
        elseif c > 0.0
            rgba(115, 140, 179, 225)
        else
            rgba(71, 85, 105, 110)
        end
        s.bar_colors[i] = col
        is_leak_mass(m) && push!(s.leak_bar_colors, col)
    end
    return nothing
end

function make_series_from_file(path::String; log_y::Bool = true, color_start::Int = 1)::Vector{RGASeries}
    scans = load_rga_scans(path)
    max_n = 0
    for s in scans
        max_n = max(max_n, length(s.masses))
    end
    min_keep = max(10, div(max_n, 4))
    kept = RawRGAScan[]
    for s in scans
        if length(s.masses) >= min_keep
            push!(kept, s)
        end
    end
    isempty(kept) && (kept = scans)

    base = basename(path)
    ab = abspath(path)
    out = RGASeries[]
    for (i, scan) in enumerate(kept)
        name = length(kept) == 1 ? base : (base * " #" * string(i))
        col = RGA_SERIES_PALETTE[mod1(color_start + i - 1, length(RGA_SERIES_PALETTE))]
        yd = Vector{Float64}(undef, length(scan.currents))
        m = compute_rga_metrics(scan.masses, scan.currents)
        ser = RGASeries(name, ab, base, scan.masses, scan.currents, yd,
                        Float64[], Float64[], ColorRGBA[], ColorRGBA[], 0.0,
                        scan.sourcefile, scan.start_time, col, m)
        recompute_display!(ser, log_y)
        push!(out, ser)
    end
    return out
end

function discover_asc_files(dir::String)::Vector{RGAFileEntry}
    out = RGAFileEntry[]
    isdir(dir) || return out
    for name in readdir(dir)
        lower = lowercase(name)
        if endswith(lower, ".asc") || endswith(lower, ".acs")
            full = abspath(joinpath(dir, name))
            isfile(full) && push!(out, RGAFileEntry(name, full))
        end
    end
    sort!(out; by = e -> lowercase(e.name))
    return out
end
