# Zero-Allocation, Trim-Safe Application Shell Harness (`AppConfig`, `run_app!`).
# Eliminates duplicated SDL2/GL/CPU/headless runner boilerplate across Strata apps.

"""
    AppConfig(; title = "Strata App", width = 1280, height = 800, backend = BACKEND_GL, vsync = true, idle_wait = false, headless = false, frames = 20, drawlist_cap = 16384, show_help = false, dev_enabled = false, dev_port = -1, dev_token = UInt64(0), dev_no_auth = false, dev_caps = DEV_CAP_ALL, font_path = "", mono_font_path = "", bold_font_path = "", ui_scale = 1f0, atlas = nothing)

Typed application configuration passed to [`run_app!`](@ref) and updated from CLI flags via [`parse_app_args`](@ref).

Pass `atlas::SDFFontAtlas` to share an existing atlas across layout, CPU,
tiled CPU, OpenGL and managed windows. A supplied atlas takes precedence
over font paths, including CLI overrides. With `atlas = nothing`, the shell
loads the configured fonts at 40 px in a 1536 × 1536 atlas as usual.

# Stable fields

Every field is the supported surface. Build one with the keyword constructor.

# Do not read or construct positionally

Field order is not a constructor contract. Use `AppConfig(; ...)`.
"""
struct AppConfig
    title::String
    width::Int
    height::Int
    backend::Int32
    vsync::Bool
    idle_wait::Bool
    headless::Bool
    frames::Int
    drawlist_cap::Int
    show_help::Bool
    dev_enabled::Bool
    dev_port::Int
    dev_token::UInt64
    dev_no_auth::Bool
    dev_caps::UInt16
    font_path::String
    mono_font_path::String
    bold_font_path::String
    ui_scale::Float32
    atlas::Union{Nothing, SDFFontAtlas}
end

function AppConfig(; title::String = "Strata App",
                   width::Int = 1280,
                   height::Int = 800,
                   backend::Int32 = BACKEND_GL,
                   vsync::Bool = true,
                   idle_wait::Bool = false,
                   headless::Bool = false,
                   frames::Int = 20,
                   drawlist_cap::Int = 16384,
                   show_help::Bool = false,
                   dev_enabled::Bool = false,
                   dev_port::Int = -1,
                   dev_token::UInt64 = UInt64(0),
                   dev_no_auth::Bool = false,
                   dev_caps::UInt16 = DEV_CAP_ALL,
                   font_path::String = "",
                   mono_font_path::String = "",
                   bold_font_path::String = "",
                   ui_scale::Float32 = 1.0f0,
                   atlas::Union{Nothing, SDFFontAtlas} = nothing)
    return AppConfig(
        title, width, height, backend, vsync, idle_wait,
        headless, frames, drawlist_cap, show_help,
        dev_enabled, dev_port, dev_token, dev_no_auth, dev_caps,
        font_path, mono_font_path, bold_font_path, clamp(ui_scale, 0.75f0, 2.0f0), atlas
    )
end

"""
    AppMetrics()

Live per-frame performance telemetry (`fps`, `render_ms`, `alloc_bytes`, `rss_mib`, `dpi_scale`, `frame_count`)
populated by [`run_app!`](@ref) and rendered via [`ui_app_metrics!`](@ref).

# Stable fields

`fps`, `render_ms`, `alloc_bytes`, `rss_mib`, `dpi_scale`, and `frame_count` are the supported reads.

# Do not read or construct positionally

`rss_acc` and `statm_buf` are sampler scratch. Do not build an `AppMetrics` by field position. Construct with `AppMetrics()`.
"""
mutable struct AppMetrics
    fps::Float32
    render_ms::Float32
    alloc_bytes::Int32
    rss_mib::Float32
    dpi_scale::Float32
    frame_count::Int64
    rss_acc::Float32
    statm_buf::Vector{UInt8}
end

mutable struct _AppMetricsExtTable
    keys::Vector{UInt}
    skipped_frames::Vector{Int64}
    count::Int
end

const _APP_METRICS_EXT = _AppMetricsExtTable(
    zeros(UInt, _SIDE_TABLE_INIT_CAP),
    zeros(Int64, _SIDE_TABLE_INIT_CAP),
    0,
)

@inline function _metrics_ext_find(k::UInt)::Int
    t = _APP_METRICS_EXT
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

function _metrics_ext_grow!()::Nothing
    t = _APP_METRICS_EXT
    old_keys = t.keys
    old_skip = t.skipped_frames
    old_cap = length(old_keys)
    new_cap = old_cap * 2
    new_mask = new_cap - 1
    new_keys = zeros(UInt, new_cap)
    new_skip = zeros(Int64, new_cap)
    @inbounds for i in 1:old_cap
        k = old_keys[i]
        k == UInt(0) && continue
        idx0 = Int(k & UInt(new_mask))
        while new_keys[idx0 + 1] != UInt(0)
            idx0 = (idx0 + 1) & new_mask
        end
        new_keys[idx0 + 1] = k
        new_skip[idx0 + 1] = old_skip[i]
    end
    t.keys = new_keys
    t.skipped_frames = new_skip
    return nothing
end

function _metrics_ext_slot!(k::UInt)::Int
    t = _APP_METRICS_EXT
    if t.count * 4 >= length(t.keys) * 3
        _metrics_ext_grow!()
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
            t.skipped_frames[idx0 + 1] = Int64(0)
            t.count += 1
            return idx0 + 1
        end
        idx0 = (idx0 + 1) & mask
    end
    return 0
end

function _metrics_ext_delete_at!(idx::Int)::Nothing
    t = _APP_METRICS_EXT
    keys = t.keys
    skipped = t.skipped_frames
    cap = length(keys)
    mask = cap - 1
    hole0 = idx - 1
    curr0 = (hole0 + 1) & mask
    @inbounds while true
        tk = keys[curr0 + 1]
        tk == UInt(0) && break
        if _side_table_should_shift(hole0, curr0, tk, mask)
            keys[hole0 + 1] = tk
            skipped[hole0 + 1] = skipped[curr0 + 1]
            hole0 = curr0
        end
        curr0 = (curr0 + 1) & mask
    end
    @inbounds begin
        keys[hole0 + 1] = UInt(0)
        skipped[hole0 + 1] = Int64(0)
    end
    t.count -= 1
    return nothing
end

@inline function _metrics_ext_reset!(m::AppMetrics)::Nothing
    idx = _metrics_ext_find(_side_key(m))
    idx > 0 && _metrics_ext_delete_at!(idx)
    return nothing
end

@inline function _metrics_skipped_frames(m::AppMetrics)::Int64
    idx = _metrics_ext_find(_side_key(m))
    return idx > 0 ? (@inbounds _APP_METRICS_EXT.skipped_frames[idx]) : Int64(0)
end

@inline function _metrics_inc_skipped!(m::AppMetrics)::Nothing
    idx = _metrics_ext_slot!(_side_key(m))
    @inbounds _APP_METRICS_EXT.skipped_frames[idx] += Int64(1)
    return nothing
end

function AppMetrics()
    buf = zeros(UInt8, 64)
    m = AppMetrics(60.0f0, 0.0f0, Int32(0), app_sample_rss_mib!(buf), 1.0f0, Int64(0), 0.0f0, buf)
    _metrics_ext_reset!(m)
    return m
end

"""
    ui_app_metrics!(ui::UIContext, metrics::AppMetrics; size_px = 13.0f0)

Emit a compact one-line performance readout (`FPS`, `render_ms`, `B/frame`, `RSS MiB`) inside `ui` (`0 B/frame`).
"""
function ui_app_metrics!(ui::UIContext, metrics::AppMetrics;
                         size_px::Float32 = 13.0f0, gap::Float32 = 10.0f0)::Nothing
    th = ui.theme
    alloc_col = metrics.alloc_bytes == Int32(0) ? th.success : th.danger
    begin_hstack!(ui; gap = gap, align = ALIGN_CENTER)
    ui_metric!(ui, "FPS:", metrics.fps; is_int = false, size_px = size_px, label_color = th.text_muted, value_color = th.success)
    ui_metric!(ui, "ms:", metrics.render_ms; is_int = false, size_px = size_px, label_color = th.text_muted, value_color = th.warning)
    ui_metric!(ui, "RAM(MiB):", metrics.rss_mib; is_int = false, size_px = size_px, label_color = th.text_muted, value_color = th.accent_hover)
    ui_metric!(ui, "Alloc:", Float32(metrics.alloc_bytes); is_int = true, size_px = size_px, label_color = th.text_muted, value_color = alloc_col)
    end_container!(ui)
    return nothing
end

@inline _app_cputs(s::String)::Nothing = (ccall(:puts, Cint, (Cstring,), s); nothing)
@inline _app_print_kv_i(k::String, v::Int64)::Nothing = (@ccall printf("%s%lld\n"::Cstring; k::Cstring, Clonglong(v)::Clonglong)::Cint; nothing)
@inline _app_print_kv_u(k::String, v::UInt64)::Nothing = (@ccall printf("%s%llu\n"::Cstring; k::Cstring, Culonglong(v)::Culonglong)::Cint; nothing)
@inline _app_print_kv_f(k::String, v::Float64)::Nothing = (@ccall printf("%s%.3f\n"::Cstring; k::Cstring, Cdouble(v)::Cdouble)::Cint; nothing)

const _WIN_PMC_BUF = zeros(UInt8, 72)

# macOS: `task_info(mach_task_self(), MACH_TASK_BASIC_INFO, ...)`.
# `struct mach_task_basic_info` is declared under `#pragma pack(4)` as
#   mach_vm_size_t virtual_size;       # offset  0 (8 B)
#   mach_vm_size_t resident_size;      # offset  8 (8 B)  <- current RSS, bytes
#   mach_vm_size_t resident_size_max;  # offset 16 (8 B)
#   time_value_t   user_time;          # offset 24 (2 x int32 = 8 B)
#   time_value_t   system_time;        # offset 32 (8 B)
#   policy_t       policy;             # offset 40 (4 B)
#   integer_t      suspend_count;      # offset 44 (4 B)
# = 48 bytes = 12 `natural_t` words (`MACH_TASK_BASIC_INFO_COUNT`). Identical on ARM64
# and x86_64: every 8-byte field already sits on an 8-byte boundary, so pack(4)
# introduces no padding difference.
const _MACH_TASK_BASIC_INFO = UInt32(20)
const _MACH_TASK_BASIC_INFO_COUNT = UInt32(12)
const _MACH_TBI_RESIDENT_OFFSET = 8
const _MACH_TBI_BUF = zeros(UInt32, 16)   # 64 B, >= 48 B struct
const _MACH_TBI_CNT = zeros(UInt32, 1)    # in/out `mach_msg_type_number_t`

# Decode `resident_size` (bytes, offset 8) of a `mach_task_basic_info` buffer to MiB.
@inline function _app_mach_rss_mib(buf::Vector{UInt32})::Float32
    rss = GC.@preserve buf unsafe_load(Ptr{UInt64}(pointer(buf)) + _MACH_TBI_RESIDENT_OFFSET)
    return Float32(rss) / 1048576.0f0
end

@static if Sys.isapple()
    function _app_sample_rss_mib_macos()::Float32
        return GC.@preserve _MACH_TBI_BUF _MACH_TBI_CNT begin
            unsafe_store!(pointer(_MACH_TBI_CNT), _MACH_TASK_BASIC_INFO_COUNT)
            task = ccall(:mach_task_self, UInt32, ())
            kr = ccall(:task_info, Cint, (UInt32, UInt32, Ptr{UInt32}, Ptr{UInt32}),
                       task, _MACH_TASK_BASIC_INFO, pointer(_MACH_TBI_BUF), pointer(_MACH_TBI_CNT))
            kr == Cint(0) || return 0.0f0
            _app_mach_rss_mib(_MACH_TBI_BUF)
        end
    end
end

"""
    app_sample_rss_mib!(buf::Vector{UInt8}) -> Float32

Read the current process resident set size (MiB) with `0 B` heap allocation
(`/proc/self/statm` on Linux, `K32GetProcessMemoryInfo` on Windows,
`task_info(MACH_TASK_BASIC_INFO)` on macOS).
"""
function app_sample_rss_mib!(buf::Vector{UInt8})::Float32
    if Sys.iswindows()
        h = ccall((:GetCurrentProcess, "kernel32.dll"), Ptr{Cvoid}, ())
        return GC.@preserve _WIN_PMC_BUF begin
            p = pointer(_WIN_PMC_BUF)
            unsafe_store!(Ptr{UInt32}(p), UInt32(72))
            ok = ccall((:K32GetProcessMemoryInfo, "kernel32.dll"), Cint,
                       (Ptr{Cvoid}, Ptr{UInt8}, UInt32), h, p, UInt32(72))
            ok == Cint(0) && return 0.0f0
            ws = unsafe_load(Ptr{UInt64}(p + 16))
            Float32(ws) / 1048576.0f0
        end
    end
    @static if Sys.isapple()
        return _app_sample_rss_mib_macos()
    end
    Sys.islinux() || return 0.0f0
    fp = ccall(:fopen, Ptr{Cvoid}, (Cstring, Cstring), "/proc/self/statm", "r")
    fp == C_NULL && return 0.0f0
    nread = Int(GC.@preserve buf ccall(:fread, Csize_t, (Ptr{UInt8}, Csize_t, Csize_t, Ptr{Cvoid}),
                                        pointer(buf), Csize_t(1), Csize_t(length(buf)), fp))
    ccall(:fclose, Cint, (Ptr{Cvoid},), fp)
    nread <= 0 && return 0.0f0
    i = 1
    @inbounds while i <= nread && buf[i] > UInt8(' ')
        i += 1
    end
    @inbounds while i <= nread && buf[i] <= UInt8(' ')
        i += 1
    end
    rss_pages = Int64(0)
    @inbounds while i <= nread && buf[i] >= UInt8('0') && buf[i] <= UInt8('9')
        rss_pages = rss_pages * Int64(10) + Int64(buf[i] - UInt8('0'))
        i += 1
    end
    rss_pages <= Int64(0) && return 0.0f0
    psize = Int64(ccall(:getpagesize, Cint, ()))
    return Float32(rss_pages * psize) / 1048576.0f0
end

"""
    parse_app_args(base::AppConfig, args::Vector{String}) -> AppConfig

Parse standard Strata CLI flags (`--backend=cpu|tiled|gl`, `--headless`, `--idle-wait`,
`--frames=N`, `--dev`, `--dev-port=...`, etc.) on top of `base` (`--trim=safe`).
"""
function parse_app_args(base::AppConfig, args::Vector{String})::AppConfig
    headless = base.headless
    vsync = base.vsync
    idle_wait = base.idle_wait
    width = base.width
    height = base.height
    frames = base.frames
    backend = base.backend
    show_help = false
    dev_enabled = base.dev_enabled
    dev_port = base.dev_port
    dev_token = base.dev_token
    dev_no_auth = base.dev_no_auth
    dev_caps = base.dev_caps
    font_path = base.font_path
    mono_font_path = base.mono_font_path
    bold_font_path = base.bold_font_path
    ui_scale = base.ui_scale

    for a in args
        if a == "--headless"
            headless = true
        elseif a == "--no-vsync"
            vsync = false
        elseif a == "--idle-wait"
            idle_wait = true
        elseif a == "--backend=cpu"
            backend = BACKEND_CPU
        elseif a == "--backend=tiled"
            backend = BACKEND_TILED
        elseif a == "--backend=gl"
            backend = BACKEND_GL
        elseif startswith(a, "--frames=")
            v = tryparse(Int, SubString(a, 10))
            v !== nothing && (frames = max(v, 1))
        elseif startswith(a, "--width=")
            v = tryparse(Int, SubString(a, 9))
            v !== nothing && (width = max(v, 64))
        elseif startswith(a, "--height=")
            v = tryparse(Int, SubString(a, 10))
            v !== nothing && (height = max(v, 64))
        elseif a == "--dev"
            dev_enabled = true
            dev_port < 0 && (dev_port = 9449)
        elseif a == "--dev-port=auto"
            dev_port = 0
        elseif startswith(a, "--dev-port=")
            v = tryparse(Int, SubString(a, 12))
            v !== nothing && (dev_port = max(v, 0))
        elseif startswith(a, "--dev-token=")
            v = tryparse(UInt64, SubString(a, 13))
            v !== nothing && (dev_token = v)
        elseif a == "--dev-no-auth"
            dev_no_auth = true
        elseif a == "--dev-read-only"
            dev_caps = DEV_CAP_INSPECT
        elseif startswith(a, "--font=")
            font_path = String(SubString(a, 8))
        elseif startswith(a, "--mono-font=")
            mono_font_path = String(SubString(a, 13))
        elseif startswith(a, "--bold-font=")
            bold_font_path = String(SubString(a, 13))
        elseif startswith(a, "--ui-scale=")
            v = tryparse(Float32, SubString(a, 12))
            v !== nothing && (ui_scale = clamp(v, 0.75f0, 2.0f0))
        elseif a == "--help" || a == "-h"
            show_help = true
        end
    end

    return AppConfig(
        base.title, width, height, backend, vsync, idle_wait,
        headless, frames, base.drawlist_cap, show_help,
        dev_enabled, dev_port, dev_token, dev_no_auth, dev_caps,
        font_path, mono_font_path, bold_font_path, ui_scale, base.atlas
    )
end

@inline function _default_app_step!(state, input::InputState, dt::Float32, w::Float32, h::Float32)::Nothing
    return nothing
end

function _load_app_atlas()::SDFFontAtlas
    fpath = default_system_font_path()
    return ncodeunits(fpath) > 0 ? load_sdf_font(fpath; base_px = 40, atlas_size = 1536) : empty_sdf_atlas()
end

function _load_app_atlas(cfg::AppConfig)::SDFFontAtlas
    atlas = cfg.atlas
    atlas === nothing || return atlas
    fpath = isempty(cfg.font_path) ? default_system_font_path() : cfg.font_path
    mpath = isempty(cfg.mono_font_path) ? default_system_mono_font_path() : cfg.mono_font_path
    bpath = isempty(cfg.bold_font_path) ? default_system_bold_font_path() : cfg.bold_font_path
    return ncodeunits(fpath) > 0 ? load_sdf_font(fpath; base_px = 40, atlas_size = 1536, mono_path = mpath, bold_path = bpath) : empty_sdf_atlas()
end

function _apply_ui_zoom!(ui::UIContext, base_theme::Theme, input::InputState)::Bool
    (input.key_mod & MOD_CTRL) == UInt16(0) && return false
    k = input.last_key
    new_s = ui.ui_scale
    if k == KEY_PLUS || k == Int32(43)
        new_s = clamp(ui.ui_scale + 0.1f0, 0.75f0, 2.0f0)
    elseif k == KEY_MINUS
        new_s = clamp(ui.ui_scale - 0.1f0, 0.75f0, 2.0f0)
    elseif k == KEY_0
        new_s = 1.0f0
    else
        return false
    end
    ui.ui_scale = new_s
    set_theme!(ui, scale_theme(base_theme, new_s))
    return true
end

"""
    dev_capture_frame_png!(fb::Framebuffer, path::String) -> Bool
    dev_capture_frame_png!(gl::GLBackend, pix_buf::Vector{UInt32}, path::String) -> Bool

Capture the current CPU [`Framebuffer`](@ref) or OpenGL [`GLBackend`](@ref) backbuffer to a PNG file at `path`.
"""
function dev_capture_frame_png!(fb::Framebuffer, path::String)::Bool
    return export_png(path, fb)
end

function dev_capture_frame_png!(gl::GLBackend, pix_buf::Vector{UInt32}, path::String)::Bool
    need = Int(gl.drawable_width) * Int(gl.drawable_height)
    need <= 0 && return false
    length(pix_buf) < need && resize!(pix_buf, need)
    gl_read_framebuffer!(gl, pix_buf) || return false
    return export_png(path, pix_buf, Int(gl.drawable_width), Int(gl.drawable_height))
end

"""
    dev_render_inspector_window!(list::DrawList, app_ui::UIContext, insp_ui::UIContext, w::Float32, h::Float32) -> Bool

Render the popped-out OS Dev Inspector window for `app_ui` into `list`, returning `true` if `Re-Dock` was clicked.
"""
function dev_render_inspector_window!(list::DrawList, app_ui::UIContext, insp_ui::UIContext,
                                      w::Float32, h::Float32)::Bool
    reset!(list)
    set_theme!(insp_ui, app_ui.theme)
    begin_frame!(insp_ui, Rect(0.0f0, 0.0f0, w, h), 0.016f0)
    begin_vstack!(insp_ui; gap = 6.0f0, padding = Edges(10.0f0), weight = 1.0f0)
    begin_hstack!(insp_ui; gap = 8.0f0, height = 28.0f0)
    ui_label!(insp_ui, "Dev Inspector Window"; size_px = 14.0f0, color = insp_ui.theme.text, bold = true, weight = 1.0f0)
    redock = ui_button!(insp_ui, widget_id("dev_win_redock"), "Re-Dock"; min_w = 84.0f0, height = 26.0f0)
    end_container!(insp_ui)
    d = app_ui.dev
    d.pick_mode = ui_checkbox!(insp_ui, widget_id("dw_pick"), "Pick / Mask App Input", d.pick_mode; height = 22.0f0)
    d.show_grid = ui_checkbox!(insp_ui, widget_id("dw_grid"), "Grid Overlay (G)", d.show_grid; height = 22.0f0)
    d.show_rulers = ui_checkbox!(insp_ui, widget_id("dw_rul"), "Pixel Rulers (R)", d.show_rulers; height = 22.0f0)
    d.show_box_model = ui_checkbox!(insp_ui, widget_id("dw_box"), "Box Model Padding", d.show_box_model; height = 22.0f0)
    _dev_hud_selected!(app_ui, insp_ui)
    if d.knobs.count > Int32(0)
        ui_label!(insp_ui, "Live Dev Knobs"; size_px = 12.0f0, color = insp_ui.theme.accent_hover, bold = true)
        for i in 1:Int(d.knobs.count)
            _dev_hud_knob_row!(d.knobs, insp_ui, i)
        end
    end
    ui_spacer!(insp_ui; weight = 1.0f0)
    end_container!(insp_ui)
    end_frame!(insp_ui, list)
    return redock
end

function _app_start_dev_server(cfg::AppConfig)::Tuple{Bool, DevServer}
    tok = cfg.dev_token != UInt64(0) ? cfg.dev_token : dev_generate_token()
    srv = DevServer(; token = tok, no_auth = cfg.dev_no_auth, caps = cfg.dev_caps)
    cfg.dev_port < 0 && return (false, srv)
    ok = dev_server_start!(srv; port = UInt16(cfg.dev_port))
    if ok
        _app_print_kv_i("dev_port=", Int64(srv.port))
        _app_print_kv_u("dev_token=", srv.token)
        ccall(:fflush, Cint, (Ptr{Cvoid},), C_NULL)
    end
    return (ok, srv)
end

function _app_handle_capture!(srv::DevServer, fb::Framebuffer)::Nothing
    srv.capture_requested || return nothing
    srv.capture_requested = false
    p = joinpath(platform_temp_dir(), "strata_capture.png")
    ok = dev_capture_frame_png!(fb, p)
    if ok
        n = min(ncodeunits(p), length(srv.tmp_payload))
        @inbounds for i in 1:n; srv.tmp_payload[i] = codeunit(p, i); end
        dev_server_post_frame!(srv, DEV_MSG_CAPTURE_RES, srv.capture_req_id, srv.tmp_payload, n)
    else
        dev_put_u16!(srv.tmp_payload, 1, UInt16(500))
        dev_server_post_frame!(srv, DEV_MSG_ERR, srv.capture_req_id, srv.tmp_payload, 2)
    end
    return nothing
end

function _app_handle_capture_gl!(srv::DevServer, gl::GLBackend, pix::Vector{UInt32})::Nothing
    srv.capture_requested || return nothing
    srv.capture_requested = false
    p = joinpath(platform_temp_dir(), "strata_capture.png")
    ok = dev_capture_frame_png!(gl, pix, p)
    if ok
        n = min(ncodeunits(p), length(srv.tmp_payload))
        @inbounds for i in 1:n; srv.tmp_payload[i] = codeunit(p, i); end
        dev_server_post_frame!(srv, DEV_MSG_CAPTURE_RES, srv.capture_req_id, srv.tmp_payload, n)
    else
        dev_put_u16!(srv.tmp_payload, 1, UInt16(500))
        dev_server_post_frame!(srv, DEV_MSG_ERR, srv.capture_req_id, srv.tmp_payload, 2)
    end
    return nothing
end

function _run_app_headless_cpu!(state::S, render_fn::F, step_fn::G, cfg::AppConfig,
                                metrics::AppMetrics, print_stats::Bool,
                                dev_slot_scene::D = nothing)::Cint where {S, F, G, D}
    atlas = _load_app_atlas(cfg)
    fb = Framebuffer(cfg.width, cfg.height)
    list = DrawList(cfg.drawlist_cap)
    input = InputState()
    ui = UIContext(atlas, input)
    ui.ui_scale = cfg.ui_scale
    cfg.ui_scale != 1.0f0 && set_theme!(ui, scale_theme(ui.theme, cfg.ui_scale))
    if cfg.dev_enabled || cfg.dev_port >= 0
        dev_enable!(ui, true)
        if !cfg.dev_enabled
            ui.dev.show_grid = false
            ui.dev.show_rulers = false
            ui.dev.show_box_model = false
            ui.dev.pick_mode = false
        end
    end
    work = TileWork(fb; ntiles = max(Threads.nthreads() * 2, 16))
    use_tiled = cfg.backend == BACKEND_TILED
    w = Float32(cfg.width)
    h = Float32(cfg.height)
    use_srv, srv = _app_start_dev_server(cfg)

    # 2 warmup frames
    for _ in 1:2
        _platform_reap_pending!()
        step_fn(state, input, 0.016f0, w, h)
        render_fn(list, state, ui, w, h, metrics)
        clear!(fb, ui.theme.bg)
        use_tiled ? execute_tiled!(fb, list, atlas, work) : execute!(fb, list, atlas)
    end

    max_alloc = Int64(0)
    for _ in 1:max(cfg.frames, 1)
        use_srv && dev_server_poll!(srv, ui)
        use_srv && dev_slot_scene !== nothing && dev_server_consume_scene!(srv, dev_slot_scene)
        t0 = time_ns()
        b = @allocated begin
            _platform_reap_pending!()
            step_fn(state, input, 0.016f0, w, h)
            render_fn(list, state, ui, w, h, metrics)
            clear!(fb, ui.theme.bg)
            use_tiled ? execute_tiled!(fb, list, atlas, work) : execute!(fb, list, atlas)
        end
        use_srv && _app_handle_capture!(srv, fb)
        use_srv && platform_sleep_us(UInt32(15_000))
        metrics.render_ms = Float32((time_ns() - t0) * 1e-6)
        metrics.alloc_bytes = Int32(b)
        metrics.frame_count += Int64(1)
        max_alloc = max(max_alloc, Int64(b))
    end
    use_srv && dev_server_stop!(srv)
    _platform_reap_pending!()
    metrics.rss_mib = app_sample_rss_mib!(metrics.statm_buf)
    if print_stats
        _app_print_kv_i("commands_per_frame=", Int64(length(list)))
        _app_print_kv_i("max_frame_alloc_bytes=", max_alloc)
        _app_print_kv_f("rss_mib=", Float64(metrics.rss_mib))
    end
    return Cint(0)
end

function _run_app_headless_gl!(state::S, render_fn::F, step_fn::G, cfg::AppConfig,
                               metrics::AppMetrics, print_stats::Bool,
                               dev_slot_scene::D = nothing)::Cint where {S, F, G, D}
    atlas = _load_app_atlas(cfg)
    list = DrawList(cfg.drawlist_cap)
    input = InputState()
    ui = UIContext(atlas, input)
    ui.ui_scale = cfg.ui_scale
    cfg.ui_scale != 1.0f0 && set_theme!(ui, scale_theme(ui.theme, cfg.ui_scale))
    if cfg.dev_enabled || cfg.dev_port >= 0
        dev_enable!(ui, true)
        if !cfg.dev_enabled
            ui.dev.show_grid = false
            ui.dev.show_rulers = false
            ui.dev.show_box_model = false
            ui.dev.pick_mode = false
        end
    end
    gl = gl_create_backend(cfg.title, cfg.width, cfg.height, atlas; vsync = false, hidden = true)
    input.dpi_scale = gl.dpi_scale
    metrics.dpi_scale = gl.dpi_scale
    w = Float32(cfg.width)
    h = Float32(cfg.height)
    use_srv, srv = _app_start_dev_server(cfg)
    cap_pix = use_srv ? Vector{UInt32}(undef, max(cfg.width * cfg.height, 1)) : UInt32[]

    for _ in 1:2
        _platform_reap_pending!()
        step_fn(state, input, 0.016f0, w, h)
        render_fn(list, state, ui, w, h, metrics)
        execute!(gl, list, ui.theme.bg)
        gl_finish!(gl)
    end

    max_alloc = Int64(0)
    for _ in 1:max(cfg.frames, 1)
        use_srv && dev_server_poll!(srv, ui)
        use_srv && dev_slot_scene !== nothing && dev_server_consume_scene!(srv, dev_slot_scene)
        t0 = time_ns()
        b1 = @allocated begin
            _platform_reap_pending!()
            step_fn(state, input, 0.016f0, w, h)
            render_fn(list, state, ui, w, h, metrics)
        end
        b2 = @allocated execute!(gl, list, ui.theme.bg)
        gl_finish!(gl)
        use_srv && _app_handle_capture_gl!(srv, gl, cap_pix)
        use_srv && platform_sleep_us(UInt32(15_000))
        tot = Int64(b1) + Int64(b2)
        metrics.render_ms = Float32((time_ns() - t0) * 1e-6)
        metrics.alloc_bytes = Int32(tot)
        metrics.frame_count += Int64(1)
        max_alloc = max(max_alloc, tot)
    end
    use_srv && dev_server_stop!(srv)
    metrics.rss_mib = app_sample_rss_mib!(metrics.statm_buf)
    gl_destroy!(gl)
    _platform_reap_pending!()
    if print_stats
        _app_print_kv_i("commands_per_frame=", Int64(length(list)))
        _app_print_kv_i("max_frame_alloc_bytes=", max_alloc)
        _app_print_kv_f("rss_mib=", Float64(metrics.rss_mib))
    end
    return Cint(0)
end

const _IDLE_WAIT_MS            = Int32(100)
const _HIDDEN_WAIT_MS          = Int32(100)
const _NO_VSYNC_FLOOR_MS       = Int32(16)
const _VISIBILITY_RESYNC_EVERY = Int32(16)

@inline function _dev_server_cap_ms(srv::DevServer)::Int32
    !srv.active && return Int32(-1)
    return io_is_open(srv.client) ? Int32(8) : Int32(16)
end

@inline function _frame_wait_ms(;
    idle_wait::Bool,
    vsync::Bool,
    hidden::Bool,
    req_now::Bool,
    req_after_ms::Int32 = Int32(-1),
    dev_cap_ms::Int32 = Int32(-1),
    idle_ms::Int32 = _IDLE_WAIT_MS,
)::Int32
    w = if hidden
        _HIDDEN_WAIT_MS
    elseif !idle_wait
        Int32(0)
    elseif req_now || req_after_ms == Int32(0)
        vsync ? Int32(0) : _NO_VSYNC_FLOOR_MS
    elseif req_after_ms > Int32(0)
        base = min(idle_ms, req_after_ms)
        vsync ? base : max(base, min(idle_ms, _NO_VSYNC_FLOOR_MS))
    else
        idle_ms
    end
    return dev_cap_ms >= Int32(0) ? min(w, dev_cap_ms) : w
end

function _wm_frame_wait_ms(wm::WindowManager, idle_wait::Bool;
                           dev_cap_ms::Int32 = Int32(-1),
                           extra_req_now::Bool = false,
                           idle_ms::Int32 = _IDLE_WAIT_MS)::Int32
    any_visible = false
    any_req_now = extra_req_now
    min_after_ms = Int32(-1)
    @inbounds for i in 1:length(wm.windows)
        w = wm.windows[i]
        w.open || continue
        _input_window_obscured(w.input) && continue
        any_visible = true
        ui_needs_redraw(w.ui) && (any_req_now = true)
        req_ms = _ui_frame_req_after_ms(w.ui)
        if req_ms >= Int32(0) && (min_after_ms < Int32(0) || req_ms < min_after_ms)
            min_after_ms = req_ms
        end
    end
    return _frame_wait_ms(;
        idle_wait = idle_wait,
        vsync = wm.vsync,
        hidden = !any_visible,
        req_now = any_req_now,
        req_after_ms = min_after_ms,
        dev_cap_ms = dev_cap_ms,
        idle_ms = idle_ms,
    )
end

function _app_wm_step_inspector!(wm::WindowManager, mw::ManagedWindow, insp_tag::WidgetID)::Nothing
    if mw.input.last_key == KEY_D && (mw.input.key_mod & (MOD_CTRL | MOD_SHIFT)) == (MOD_CTRL | MOD_SHIFT)
        cur_insp = wm_find_by_tag(wm, insp_tag)
        if cur_insp > Int32(0)
            wm_close_window!(wm, cur_insp)
            mw.ui.dev.show_hud = true
        else
            wm_open_window!(wm, "Strata Dev Inspector", 360, 680; tag = insp_tag, primary = false, drawlist_cap = 8192)
            mw.ui.dev.show_hud = false
        end
        mw.input.last_key = Int32(0)
    end
    iidx = wm_find_by_tag(wm, insp_tag)
    if iidx > Int32(0)
        iw = wm.windows[iidx]
        if iw.input.close_requested
            wm_close_window!(wm, iidx)
            mw.ui.dev.show_hud = true
        elseif !_input_window_obscured(iw.input)
            redock = dev_render_inspector_window!(iw.list, mw.ui, iw.ui, Float32(iw.width), Float32(iw.height))
            wm_present_window!(wm, iidx, iw.ui.theme.bg)
            redock && (wm_close_window!(wm, iidx); mw.ui.dev.show_hud = true)
        end
    end
    return nothing
end

function _run_app_wm_loop!(wm::WindowManager, pidx::Int32, state::S, render_fn::F, step_fn::G,
                           cfg::AppConfig, metrics::AppMetrics, base_theme::Theme, dev_ui::UIContext,
                           use_srv::Bool, srv::DevServer, cap_pix::Vector{UInt32},
                           cursor_cache::SDLCursorCache, insp_tag::WidgetID,
                           dev_slot_scene::D = nothing;
                           max_iters::Int64 = Int64(-1),
                           on_iter::H = nothing)::Nothing where {S, F, G, D, H}
    mw = wm.windows[pidx]
    t_prev = time_ns()
    first_frame = true
    hidden_streak = Int32(0)
    iter = Int64(0)
    ime_cache = SDLTextInputCache()

    while !wm.quit_all && mw.open && !mw.input.quit && !mw.input.close_requested && (max_iters < Int64(0) || iter < max_iters)
        dev_cap = use_srv ? _dev_server_cap_ms(srv) : Int32(-1)
        wait_ms = first_frame ? Int32(0) : _wm_frame_wait_ms(wm, cfg.idle_wait; dev_cap_ms = dev_cap)
        wm_poll_events!(wm; timeout_ms = wait_ms)
        iter += Int64(1)
        on_iter !== nothing && on_iter(iter, wait_ms, wm)
        (wm.quit_all || !mw.open || mw.input.quit || mw.input.close_requested) && break

        t_now = time_ns()
        dt = wm.headless ? 0.016f0 : clamp(Float32((t_now - t_prev) * 1e-9), 0.0001f0, 0.1f0)
        t_prev = t_now
        metrics.dpi_scale = mw.dpi_scale

        use_srv && dev_server_poll!(srv, mw.ui)
        use_srv && dev_slot_scene !== nothing && dev_server_consume_scene!(srv, dev_slot_scene)
        w = Float32(mw.width)
        h = Float32(mw.height)
        obscured = _input_window_obscured(mw.input)
        tr0 = time_ns()
        if obscured
            b = @allocated begin
                app_in = dev_intercept_input!(mw.ui, mw.input)
                _apply_ui_zoom!(mw.ui, base_theme, app_in) && (app_in.last_key = Int32(0))
                mw.ui.input = app_in
                step_fn(state, app_in, dt, w, h)
            end
            if use_srv && srv.capture_requested
                srv.capture_requested = false
                dev_put_u16!(srv.tmp_payload, 1, UInt16(503))
                dev_server_post_frame!(srv, DEV_MSG_ERR, srv.capture_req_id, srv.tmp_payload, 2)
            end
            metrics.alloc_bytes = Int32(b)
            _metrics_inc_skipped!(metrics)
            hidden_streak += Int32(1)
            if hidden_streak >= _VISIBILITY_RESYNC_EVERY
                wm_sync_visibility!(wm)
                hidden_streak = Int32(0)
            end
        else
            hidden_streak = Int32(0)
            b = @allocated begin
                app_in = dev_intercept_input!(mw.ui, mw.input)
                _apply_ui_zoom!(mw.ui, base_theme, app_in) && (app_in.last_key = Int32(0))
                mw.ui.input = app_in
                step_fn(state, app_in, dt, w, h)
                render_fn(mw.list, state, mw.ui, w, h, metrics)
                if mw.ui.dev.enabled
                    emit_dev_overlay!(mw.list, mw.ui)
                    hud_r = emit_dev_hud!(mw.list, mw.ui, dev_ui)
                    dev_update_interaction!(mw.ui, mw.input; hud_rect = hud_r,
                                            dev_ui_focused = dev_ui.focus.focused_id != WIDGET_ID_NONE)
                end
            end
            if use_srv && srv.capture_requested
                if cfg.backend == BACKEND_GL && _gl_is_live(wm.gl)
                    _app_handle_capture_gl!(srv, wm.gl, cap_pix)
                else
                    _app_handle_capture!(srv, mw.fb)
                end
            end
            wm_present_window!(wm, pidx, mw.ui.theme.bg)
            !wm.headless && sdl_apply_cursor!(cursor_cache, ui_cursor(mw.ui))
            !wm.headless && sdl_sync_text_input_rect!(ime_cache, mw.ui)
            metrics.alloc_bytes = Int32(b)
            metrics.frame_count += Int64(1)
        end
        _app_wm_step_inspector!(wm, mw, insp_tag)

        metrics.render_ms = Float32((time_ns() - tr0) * 1e-6)
        metrics.fps = metrics.fps * 0.9f0 + (1.0f0 / dt) * 0.1f0
        metrics.rss_acc += dt
        if metrics.rss_acc >= 0.5f0
            metrics.rss_mib = app_sample_rss_mib!(metrics.statm_buf)
            metrics.rss_acc = 0.0f0
        end
        first_frame = false
    end
    return nothing
end

function _run_app_interactive_wm!(state::S, render_fn::F, step_fn::G, cfg::AppConfig,
                                  metrics::AppMetrics, dev_slot_scene::D = nothing)::Cint where {S, F, G, D}
    atlas = _load_app_atlas(cfg)
    wm = WindowManager(atlas; backend = cfg.backend, vsync = cfg.vsync)
    pidx = wm_open_window!(wm, cfg.title, cfg.width, cfg.height;
                           tag = widget_id("app_main"), primary = true, drawlist_cap = cfg.drawlist_cap)
    mw = wm.windows[pidx]
    base_theme = mw.ui.theme
    mw.ui.ui_scale = cfg.ui_scale
    cfg.ui_scale != 1.0f0 && set_theme!(mw.ui, scale_theme(base_theme, cfg.ui_scale))
    cfg.dev_enabled && dev_enable!(mw.ui, true)
    dev_ui = UIContext(atlas, mw.input)
    use_srv, srv = _app_start_dev_server(cfg)
    cap_pix = use_srv ? Vector{UInt32}(undef, max(cfg.width * cfg.height, 1)) : UInt32[]
    cursor_cache = SDLCursorCache()
    insp_tag = widget_id("app_dev_insp")

    _run_app_wm_loop!(wm, pidx, state, render_fn, step_fn, cfg, metrics, base_theme, dev_ui,
                      use_srv, srv, cap_pix, cursor_cache, insp_tag, dev_slot_scene)

    use_srv && dev_server_stop!(srv)
    sdl_destroy_cursors!(cursor_cache)
    wm_destroy!(wm)
    return Cint(0)
end

"""
    run_app!(state, render_fn; config = AppConfig(), step_fn = ..., args = String[], print_stats = true, metrics = AppMetrics(), dev_slot_scene = nothing) -> Cint

Run a Strata application across CPU, Tiled CPU, or OpenGL 3.3 GPU backends
with zero steady-state frame allocations (`0 B/frame`) and full `juliac --trim=safe` compatibility.
"""
function run_app!(state::S, render_fn::F;
                  config::AppConfig = AppConfig(),
                  step_fn::G = _default_app_step!,
                  args::Vector{String} = String[],
                  print_stats::Bool = true,
                  metrics::AppMetrics = AppMetrics(),
                  dev_slot_scene::D = nothing)::Cint where {S, F, G, D}
    cfg = isempty(args) ? config : parse_app_args(config, args)
    if cfg.show_help
        _app_cputs("Usage: app [--backend=cpu|tiled|gl] [--headless] [--no-vsync] [--idle-wait] [--frames=20] [--width=1280] [--height=800] [--dev] [--dev-port=auto|<N>] [--dev-token=<tok>] [--dev-no-auth] [--dev-read-only]")
        return Cint(0)
    end
    if cfg.headless
        return cfg.backend == BACKEND_GL ?
            _run_app_headless_gl!(state, render_fn, step_fn, cfg, metrics, print_stats, dev_slot_scene) :
            _run_app_headless_cpu!(state, render_fn, step_fn, cfg, metrics, print_stats, dev_slot_scene)
    else
        return _run_app_interactive_wm!(state, render_fn, step_fn, cfg, metrics, dev_slot_scene)
    end
end

# Live REPL loop. `run_app!` does not call these. `invokelatest`, `try`/`catch`,
# `yield`, and the 0 ms poll exist only here so the default frame stays at 0 B.

"""
    LiveHandle

Handle returned by [`run_live!`](@ref). The loop runs on `task` (calling thread,
`@async`, sticky). [`stop_live!`](@ref) stops it. `wait(handle)` blocks until it exits.
The live method exists only when Revise is loaded. The loop is not in the trimmed binary.

# Stable fields

None. `wait` the handle and call [`stop_live!`](@ref).

# Do not read or construct positionally

`task`, `seen_err`, `steady_alloc`, and the other refs are loop bookkeeping. Do not read them and do not build a `LiveHandle` by field position. New state belongs in an internal side table, not a new field.
"""
mutable struct LiveHandle
    task::Task
    stop::Base.RefValue{Bool}
    frame::Base.RefValue{Int}
    fb::Framebuffer
    metrics::AppMetrics
    poll_timeout_ms::Int32
    observed_poll_ms::Int32
    cleaned::Base.RefValue{Bool}
    wm_open::Base.RefValue{Int}
    seen_err::Set{String}
    steady_alloc::Base.RefValue{Int}
    ran_on::Base.RefValue{Int}
    queue_was_nonempty::Base.RefValue{Bool}
    last_queue_n::Base.RefValue{Int}
    revise_calls::Base.RefValue{Int}
end

function LiveHandle(metrics::AppMetrics)::LiveHandle
    return LiveHandle(
        Task(() -> nothing),
        Ref(false),
        Ref(0),
        Framebuffer(1, 1),
        metrics,
        Int32(-1),
        Int32(-1),
        Ref(false),
        Ref(-1),
        Set{String}(),
        Ref(-1),
        Ref(0),
        Ref(false),
        Ref(0),
        Ref(0),
    )
end

@inline function _live_poll_timeout_ms(desired_wait_ms::Int32 = Int32(0))::Int32
    return desired_wait_ms > Int32(0) ? Int32(0) : Int32(0)
end

@inline function _live_stop_requested(h::LiveHandle, wm::WindowManager, mw::ManagedWindow)::Bool
    return h.stop[] || wm.quit_all || !mw.open || mw.input.quit || mw.input.close_requested
end

function _live_before_noop!(::LiveHandle)::Nothing
    return nothing
end

function _live_report_error!(h::LiveHandle, e)::Nothing
    msg = sprint(showerror, e)
    if !(msg in h.seen_err)
        push!(h.seen_err, msg)
        showerror(stderr, e)
        println(stderr)
        flush(stderr)
    end
    return nothing
end

function _live_release!(wm::WindowManager, h::LiveHandle)::Nothing
    wm_destroy!(wm)
    n = wm_open_count(wm)
    h.wm_open[] = n
    h.cleaned[] = n == 0
    return nothing
end

# Built once per `run_live!`, outside the frame. `invokelatest` on this
# 0-arg callable enters the latest world, so a Revise edit shows up on the
# next frame, and the steady frame measures 0 bytes. Calling `step_fn` and
# `render_fn` directly is also 0 bytes but stays in the old world. Two
# separate `invokelatest` calls measured 48 + 32 bytes.
mutable struct _LiveFrameCall{G, F, S}
    step_fn::G
    render_fn::F
    state::S
    mw::ManagedWindow
    handle::LiveHandle
    dt::Float32
    w::Float32
    ht::Float32
end

function (c::_LiveFrameCall)()
    c.step_fn(c.state, c.mw.input, c.dt, c.w, c.ht)
    c.render_fn(c.mw.list, c.state, c.mw.ui, c.w, c.ht, c.handle.metrics)
    return nothing
end

function _live_one_frame!(h::LiveHandle, wm::WindowManager, pidx::Int32, mw::ManagedWindow,
                          call::_LiveFrameCall, before_frame!::B,
                          dt::Float32)::Tuple{Int32, Int} where {B}
    local b::Int = 0
    try
        # Steady bytes are 0 (frame 1 can compile). Keep `invokelatest`
        # inside `@allocated` so an extra allocation fails the live-path test.
        b = @allocated begin
            before_frame!(h)
            call.dt = dt
            call.w = Float32(mw.width)
            call.ht = Float32(mw.height)
            Base.invokelatest(call)
            wm_present_window!(wm, pidx, mw.ui.theme.bg)
        end
        return (Int32(0), b)
    catch e
        if e isa InterruptException
            rethrow()
        end
        _live_report_error!(h, e)
        return (Int32(1), 0)
    end
end

function _live_task!(h::LiveHandle, state, render_fn, step_fn, cfg::AppConfig, before_frame!, metrics::AppMetrics)
    atlas = _load_app_atlas(cfg)
    wm = WindowManager(atlas; backend = cfg.backend, vsync = cfg.vsync, headless = cfg.headless)
    try
        pidx = wm_open_window!(wm, cfg.title, cfg.width, cfg.height;
                               tag = widget_id("live_main"), primary = true,
                               drawlist_cap = cfg.drawlist_cap)
        mw = wm.windows[pidx]
        h.fb = mw.fb
        mw.ui.ui_scale = cfg.ui_scale
        cfg.ui_scale != 1.0f0 && set_theme!(mw.ui, scale_theme(mw.ui.theme, cfg.ui_scale))
        h.ran_on[] = Threads.threadid()
        frame_call = _LiveFrameCall(step_fn, render_fn, state, mw, h, 0.0f0, 0.0f0, 0.0f0)
        max_frames = cfg.headless ? max(cfg.frames, 1) : typemax(Int)
        t_prev = time_ns()
        while h.frame[] < max_frames
            _live_stop_requested(h, wm, mw) && break
            desired_wait = _wm_frame_wait_ms(wm, cfg.idle_wait)
            h.poll_timeout_ms = _live_poll_timeout_ms(desired_wait)
            wm_poll_events!(wm; timeout_ms = h.poll_timeout_ms)
            h.observed_poll_ms = wm.last_poll_timeout_ms
            _live_stop_requested(h, wm, mw) && break
            t_now = time_ns()
            dt = cfg.headless ? 0.016f0 : clamp(Float32((t_now - t_prev) * 1.0e-9), 0.0001f0, 0.1f0)
            t_prev = t_now
            kind, b = _live_one_frame!(h, wm, pidx, mw, frame_call, before_frame!, dt)
            h.frame[] += 1
            metrics.frame_count += Int64(1)
            if kind == Int32(0)
                empty!(h.seen_err)
                metrics.alloc_bytes = Int32(b > typemax(Int32) ? typemax(Int32) : b)
                h.frame[] >= 3 && (h.steady_alloc[] = b)
            end
            yield()
        end
    catch e
        if !(e isa InterruptException)
            rethrow()
        end
    finally
        _live_release!(wm, h)
    end
    return nothing
end

function _wait_live_task!(h::LiveHandle)::Nothing
    istaskdone(h.task) && return nothing
    # Yields so a sticky live task can finish a sleep in user code.
    # A finished task returns immediately. 30s bounds a task that never exits.
    result = timedwait(() -> istaskdone(h.task), 30.0; pollint = 0.001)
    result == :ok || error("run_live! task did not stop")
    return nothing
end

"""
    stop_live!(handle::LiveHandle) -> LiveHandle

Ask the live loop to exit and wait until its task has finished.
The window and SDL handles are released. [`run_live!`](@ref) can be called again after this returns.
"""
function stop_live!(h::LiveHandle)::LiveHandle
    h.stop[] = true
    _wait_live_task!(h)
    return h
end

function Base.wait(h::LiveHandle)
    try
        wait(h.task)
    catch e
        if e isa InterruptException
            h.stop[] = true
            _wait_live_task!(h)
        end
        rethrow()
    end
    return h
end

"""
Internal entry used by the Revise extension. Not the default `run_app!` path.
"""
function _start_live!(state::S, render_fn::F;
                      config::AppConfig = AppConfig(),
                      step_fn::G = _default_app_step!,
                      before_frame!::B = _live_before_noop!,
                      metrics::AppMetrics = AppMetrics())::LiveHandle where {S, F, G, B}
    h = LiveHandle(metrics)
    h.task = @async _live_task!(h, state, render_fn, step_fn, config, before_frame!, metrics)
    return h
end

"""
    export_plot_csv(path::String, series::Vector{PlotSeriesView}) -> Bool

Export `series` `(x, y)` data to a CSV file at `path` using `libc` `fopen`/`fprintf` (`--trim=safe`).
"""
function export_plot_csv(path::String, series::Vector{PlotSeriesView})::Bool
    isempty(path) && return false
    isempty(series) && return false
    fp = ccall(:fopen, Ptr{Cvoid}, (Cstring, Cstring), path, "wb")
    fp == C_NULL && return false
    ok = ccall(:fputs, Cint, (Cstring, Ptr{Cvoid}), "series,x,y\n", fp) >= Cint(0)
    @inbounds for si in 1:length(series)
        ok || break
        s = series[si]
        lbl = isempty(s.label) ? ("series_" * string(si)) : s.label
        n = min(length(s.xs), length(s.ys))
        for i in 1:n
            xv = s.xs[i]
            yv = s.ys[i]
            (!isfinite(xv) || !isfinite(yv)) && continue
            rc = @ccall fprintf(fp::Ptr{Cvoid}, "%s,%.10g,%.10g\n"::Cstring;
                                lbl::Cstring, Cdouble(xv)::Cdouble, Cdouble(yv)::Cdouble)::Cint
            if rc < Cint(0)
                ok = false
                break
            end
        end
    end
    return ccall(:fclose, Cint, (Ptr{Cvoid},), fp) == Cint(0) && ok
end
