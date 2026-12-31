# OS Multi-Window WindowManager (`M8-S4`, Platform Shell).
# Supports primary + N secondary OS windows (CPU & shared OpenGL 3.3 Core context)
# with strict windowID event routing and 0 B/frame steady-state rendering.

# Sampling is per window. The RSS and Julia allocation counters are process-wide.
mutable struct _WindowStats
    visible::Bool
    since::UInt64
    frames::Int32
    fps::Float32
    rss::Float32
    peak::Int64
    displayed_peak::Int64
    counter::Base.RefValue{Int64}
    scratch::Vector{UInt8}
end

_WindowStats() = _WindowStats(false, 0, 0, 0f0, 0f0, 0, 0, Ref(Int64(0)), zeros(UInt8, 64))

@inline function _toggle_stats!(stats::_WindowStats, input::InputState)::Nothing
    input.last_key == KEY_F9 || return nothing
    # Ignore lock keys, preserve Shift/Ctrl/Alt/GUI combinations for the app.
    (input.key_mod & 0x0fc3) == 0 || return nothing
    input.last_key = Int32(0)
    stats.visible = !stats.visible
    stats.since = UInt64(0)
    return nothing
end

function _sample_stats!(s::_WindowStats, now::UInt64)::Nothing
    previous = s.counter[]
    Base.gc_bytes(s.counter)
    if s.since == 0
        s.frames = Int32(0)
        s.fps = 0f0
        s.peak = 0
        s.displayed_peak = 0
    else
        s.frames += Int32(1)
        s.peak = max(s.peak, s.counter[] - previous)
        elapsed = now - s.since
        elapsed < UInt64(500_000_000) && return nothing
        s.fps = Float32(s.frames) * 1f9 / Float32(elapsed)
        s.displayed_peak = s.peak
        s.peak = 0
        s.frames = Int32(0)
    end
    s.since = now
    s.rss = app_sample_rss_mib!(s.scratch)
    return nothing
end

function _stats_row!(list::DrawList, atlas::SDFFontAtlas, x::Float32, y::Float32,
                     scale::Float32, label::String, val::Int64, unit::String,
                     color::ColorRGBA)::Nothing
    fs = 14f0 * scale
    muted = rgba(191, 210, 220)
    draw_sdf_text!(list, atlas, x, y, label, fs, muted)
    vx = x + 90f0 * scale
    if val < 0
        draw_sdf_text!(list, atlas, vx, y, "--", fs, muted)
    else
        v = Int32(min(val, typemax(Int32)))
        stop = draw_sdf_int!(list, atlas, vx, y, v, fs, color)
        draw_sdf_text!(list, atlas, stop + 5f0 * scale, y, unit, fs, muted)
    end
    return nothing
end

function _draw_stats!(list::DrawList, atlas::SDFFontAtlas, s::_WindowStats,
                      w::Float32, h::Float32, ui_scale::Float32)::Nothing
    s.visible || return nothing
    _sample_stats!(s, time_ns())
    scale = min(ui_scale, w / 248f0, h / 106f0)
    scale > 0f0 || return nothing
    x = w - 238f0 * scale
    y = 10f0 * scale
    panel = RoundedRect(x, y, 228f0 * scale, 86f0 * scale, 9f0 * scale)
    draw!(list, panel, Fill(rgba(13, 28, 40, 247)))
    draw!(list, panel, Stroke(rgba(82, 109, 125), scale))
    x += 14f0 * scale
    mint = rgba(105, 236, 198)
    white = rgba(242, 248, 252)
    ready = s.fps > 0f0
    _stats_row!(list, atlas, x, y + 10f0 * scale, scale, "Frame rate",
                ready ? round(Int64, s.fps) : Int64(-1), "FPS", mint)
    _stats_row!(list, atlas, x, y + 34f0 * scale, scale, "RAM",
                s.rss > 0f0 ? round(Int64, s.rss) : Int64(-1), "MiB", white)
    _stats_row!(list, atlas, x, y + 58f0 * scale, scale, "Alloc peak",
                ready ? s.displayed_peak : Int64(-1), "B", s.displayed_peak > 0 ? rgba(255, 198, 103) : mint)
    return nothing
end

"""
    ManagedWindow

Single OS window entry managed by [`WindowManager`](@ref), holding its own [`UIContext`](@ref),
[`InputState`](@ref), [`DrawList`](@ref), and optional [`Framebuffer`](@ref) or OpenGL handle.

# Stable fields

`width`, `height`, `dpi_scale`, `open`, `is_primary`, and `tag` are the supported reads. Resize through [`wm_set_size_limits!`](@ref) and [`wm_refresh_dpi!`](@ref).

# Do not read or construct positionally

SDL pointers and the per-window `ui` / `list` are shell state. Do not build a `ManagedWindow` by field position.
"""
mutable struct ManagedWindow
    win_id::UInt32
    sdl_win::Ptr{Cvoid}
    sdl_ren::Ptr{Cvoid}
    sdl_tex::Ptr{Cvoid}
    fb::Framebuffer
    width::Int32
    height::Int32
    drawable_width::Int32
    drawable_height::Int32
    dpi_scale::Float32
    input::InputState
    ui::UIContext
    list::DrawList
    open::Bool
    is_primary::Bool
    tag::WidgetID
    min_w::Int32
    min_h::Int32
    max_w::Int32
    max_h::Int32
    stats::_WindowStats
end

"""
    WindowManager(atlas::SDFFontAtlas; backend = BACKEND_GL, theme = default_theme(), vsync = true)

Multi-window OS shell manager sharing one [`SDFFontAtlas`](@ref) and OpenGL 3.3 context
across primary and secondary windows.

# Stable fields

`backend`, `vsync`, and `headless` are the supported reads. `gl` is always a [`GLBackend`](@ref). CPU mode keeps an inactive backend that owns no window or GL context. Prefer [`wm_open_window!`](@ref) and [`wm_close_window!`](@ref) over field writes.

# Do not read or construct positionally

The window vector and the event buffer are shell state. Do not build a `WindowManager` by field position. New state belongs in an internal side table, not a new field.
"""
mutable struct WindowManager
    backend::Int32
    atlas::SDFFontAtlas
    gl::GLBackend
    windows::Vector{ManagedWindow}
    event_buf::Vector{UInt8}
    vsync::Bool
    headless::Bool
    next_synth_id::UInt32
    quit_all::Bool
    last_poll_timeout_ms::Int32
end

function WindowManager(atlas::SDFFontAtlas;
                       backend::Int32 = BACKEND_GL,
                       vsync::Bool = true,
                       headless::Bool = false)
    return WindowManager(
        backend, atlas, _gl_inactive(atlas), ManagedWindow[], zeros(UInt8, 64),
        vsync, headless, UInt32(1), false, Int32(-1)
    )
end

"""
    wm_find_by_win_id(wm::WindowManager, win_id::UInt32) -> Int32

Return the 1-based slot index in `wm` matching SDL `win_id`, or `Int32(0)` (`0 B` allocation).
"""
function wm_find_by_win_id(wm::WindowManager, win_id::UInt32)::Int32
    @inbounds for i in 1:length(wm.windows)
        w = wm.windows[i]
        if w.open && w.win_id == win_id
            return Int32(i)
        end
    end
    return Int32(0)
end

"""
    wm_find_by_tag(wm::WindowManager, tag::WidgetID) -> Int32

Return the 1-based slot index in `wm` matching `tag`, or `Int32(0)` (`0 B` allocation).
"""
function wm_find_by_tag(wm::WindowManager, tag::WidgetID)::Int32
    tag == WIDGET_ID_NONE && return Int32(0)
    @inbounds for i in 1:length(wm.windows)
        w = wm.windows[i]
        if w.open && w.tag == tag
            return Int32(i)
        end
    end
    return Int32(0)
end

"""
    wm_open_count(wm::WindowManager) -> Int

Return the number of currently open windows in `wm`.
"""
function wm_open_count(wm::WindowManager)::Int
    cnt = 0
    @inbounds for i in 1:length(wm.windows)
        wm.windows[i].open && (cnt += 1)
    end
    return cnt
end

"""
    wm_open_window!(wm::WindowManager, title::String, width::Int, height::Int; tag = WIDGET_ID_NONE, hidden = false) -> Int32

Open a new OS window (primary or secondary sharing `wm`'s GL context) and return its 1-based slot index.
"""
function wm_open_window!(wm::WindowManager, title::String, width::Int, height::Int;
                         tag::WidgetID = WIDGET_ID_NONE,
                         primary::Bool = false,
                         drawlist_cap::Int = 16384)::Int32
    existing = wm_find_by_tag(wm, tag)
    existing > Int32(0) && return existing

    w32 = Int32(max(width, 64))
    h32 = Int32(max(height, 64))
    input = InputState()
    ui = UIContext(wm.atlas, input)
    list = DrawList(drawlist_cap)

    win_id = UInt32(0)
    sdl_win = C_NULL
    sdl_ren = C_NULL
    sdl_tex = C_NULL
    dw = w32
    dh = h32
    dpi = 1.0f0
    fb = Framebuffer(wm.backend == BACKEND_GL && !wm.headless ? 1 : Int(w32),
                     wm.backend == BACKEND_GL && !wm.headless ? 1 : Int(h32))

    if wm.headless
        win_id = wm.next_synth_id
        wm.next_synth_id += UInt32(1)
    elseif wm.backend == BACKEND_GL
        if !_gl_is_live(wm.gl)
            gl = gl_create_backend(title, Int(w32), Int(h32), wm.atlas; vsync = wm.vsync)
            wm.gl = gl
            sdl_win = gl.window
            dw = gl.drawable_width
            dh = gl.drawable_height
            dpi = gl.dpi_scale
        else
            sdl_win = gl_create_secondary_window(title, Int(w32), Int(h32))
            dw, dh, dpi = _gl_sync_drawable_size!(sdl_win, w32, h32)
        end
        win_id = @_sdl_ccall(:SDL_GetWindowID, UInt32, (Ptr{Cvoid},), sdl_win)
    else
        sw = sdl_create_window(title, Int(w32), Int(h32); vsync = wm.vsync)
        sdl_win = sw.window
        sdl_ren = sw.renderer
        sdl_tex = sw.texture
        dw = sw.drawable_width
        dh = sw.drawable_height
        dpi = sw.dpi_scale
        if dw != w32 || dh != h32
            resize_framebuffer!(fb, Int(dw), Int(dh))
        end
        win_id = @_sdl_ccall(:SDL_GetWindowID, UInt32, (Ptr{Cvoid},), sdl_win)
    end
    input.dpi_scale = dpi
    if !wm.headless && sdl_win != C_NULL
        _sdl_sync_window_visibility!(sdl_win, input)
    end

    mw = ManagedWindow(
        win_id, sdl_win, sdl_ren, sdl_tex, fb,
        w32, h32, dw, dh, dpi, input, ui, list, true, primary, tag,
        Int32(0), Int32(0), Int32(0), Int32(0), _WindowStats()
    )

    @inbounds for i in 1:length(wm.windows)
        if !wm.windows[i].open
            wm.windows[i] = mw
            return Int32(i)
        end
    end
    push!(wm.windows, mw)
    return Int32(length(wm.windows))
end

"""
    wm_set_size_limits!(wm::WindowManager, idx::Int32, min_w::Int, min_h::Int; max_w = 0, max_h = 0)

Set minimum and optional maximum OS window dimensions for window slot `idx` in `wm`.
"""
function wm_set_size_limits!(wm::WindowManager, idx::Int32, min_w::Int, min_h::Int;
                             max_w::Int = 0, max_h::Int = 0)::Nothing
    (idx < Int32(1) || idx > Int32(length(wm.windows))) && return nothing
    w = @inbounds wm.windows[idx]
    w.open || return nothing
    w.min_w = Int32(max(min_w, 0))
    w.min_h = Int32(max(min_h, 0))
    w.max_w = Int32(max(max_w, 0))
    w.max_h = Int32(max(max_h, 0))
    if !wm.headless && w.sdl_win != C_NULL
        if w.min_w > Int32(0) && w.min_h > Int32(0)
            @_sdl_ccall(:SDL_SetWindowMinimumSize, Cvoid, (Ptr{Cvoid}, Cint, Cint), w.sdl_win, Cint(w.min_w), Cint(w.min_h))
        end
        if w.max_w > Int32(0) && w.max_h > Int32(0)
            @_sdl_ccall(:SDL_SetWindowMaximumSize, Cvoid, (Ptr{Cvoid}, Cint, Cint), w.sdl_win, Cint(w.max_w), Cint(w.max_h))
        end
    end
    return nothing
end

"""
    wm_close_window!(wm::WindowManager, idx::Int32)

Close and destroy the window at slot `idx` in `wm`.
"""
function wm_close_window!(wm::WindowManager, idx::Int32)::Nothing
    (idx < Int32(1) || idx > Int32(length(wm.windows))) && return nothing
    w = @inbounds wm.windows[idx]
    w.open || return nothing
    w.open = false
    _input_vis_clear!(w.input)
    _ui_frame_req_reset!(w.ui)
    if !wm.headless
        if wm.backend == BACKEND_GL
            if !w.is_primary && w.sdl_win != C_NULL
                @_sdl_ccall(:SDL_DestroyWindow, Cvoid, (Ptr{Cvoid},), w.sdl_win)
            end
        else
            w.sdl_tex != C_NULL && @_sdl_ccall(:SDL_DestroyTexture, Cvoid, (Ptr{Cvoid},), w.sdl_tex)
            w.sdl_ren != C_NULL && @_sdl_ccall(:SDL_DestroyRenderer, Cvoid, (Ptr{Cvoid},), w.sdl_ren)
            w.sdl_win != C_NULL && @_sdl_ccall(:SDL_DestroyWindow, Cvoid, (Ptr{Cvoid},), w.sdl_win)
        end
    end
    w.sdl_tex = C_NULL
    w.sdl_ren = C_NULL
    w.sdl_win = C_NULL
    return nothing
end

"""
    wm_begin_frame_inputs!(wm::WindowManager)

Reset per-frame input state for every open window in `wm` (`0 B` allocation).
"""
function wm_begin_frame_inputs!(wm::WindowManager)::Nothing
    @inbounds for i in 1:length(wm.windows)
        w = wm.windows[i]
        w.open || continue
        if !wm.headless && w.input.clipboard_dirty
            _sdl_push_clipboard!(w.input)
        end
        reset_frame_input!(w.input)
    end
    return nothing
end

function _wm_apply_resize!(wm::WindowManager, w::ManagedWindow)::Nothing
    nw = max(w.input.new_width, Int32(1))
    nh = max(w.input.new_height, Int32(1))
    w.width = nw
    w.height = nh
    if wm.headless
        w.drawable_width = nw
        w.drawable_height = nh
        resize_framebuffer!(w.fb, Int(nw), Int(nh))
    elseif wm.backend == BACKEND_GL
        dw, dh, dpi = _gl_sync_drawable_size!(w.sdl_win, nw, nh)
        w.drawable_width = dw
        w.drawable_height = dh
        w.dpi_scale = dpi
        w.input.dpi_scale = dpi
    else
        dw, dh, dpi = _sdl_query_output_size(w.sdl_ren, nw, nh)
        w.drawable_width = dw
        w.drawable_height = dh
        w.dpi_scale = dpi
        w.input.dpi_scale = dpi
        resize_framebuffer!(w.fb, Int(dw), Int(dh))
        if w.sdl_tex != C_NULL
            @_sdl_ccall(:SDL_DestroyTexture, Cvoid, (Ptr{Cvoid},), w.sdl_tex)
        end
        w.sdl_tex = @_sdl_ccall(:SDL_CreateTexture, Ptr{Cvoid},
                          (Ptr{Cvoid}, UInt32, Cint, Cint, Cint),
                          w.sdl_ren, SDL_PIXELFORMAT_ARGB8888, SDL_TEXTUREACCESS_STREAMING, Cint(dw), Cint(dh))
    end
    return nothing
end

"""
    wm_set_dpi_scale!(w::ManagedWindow, dpi::Float32)

Set `w.dpi_scale` and `w.input.dpi_scale` explicitly (clamped to `>= 0.5f0`, `0 B` allocation).
"""
@inline function wm_set_dpi_scale!(w::ManagedWindow, dpi::Float32)::Nothing
    s = max(dpi, 0.5f0)
    w.dpi_scale = s
    w.input.dpi_scale = s
    return nothing
end

"""
    wm_refresh_dpi!(w::ManagedWindow) -> Float32

Query the live OS drawable-to-logical pixel ratio for `w` and update `w.dpi_scale` and `w.input.dpi_scale` (`0 B` allocation).
"""
function wm_refresh_dpi!(w::ManagedWindow)::Float32
    if w.sdl_win != C_NULL
        if w.sdl_ren != C_NULL
            dw, dh, dpi = _sdl_query_output_size(w.sdl_ren, w.width, w.height)
            if dw != w.drawable_width || dh != w.drawable_height
                w.drawable_width = dw
                w.drawable_height = dh
                resize_framebuffer!(w.fb, Int(dw), Int(dh))
                if w.sdl_tex != C_NULL
                    @_sdl_ccall(:SDL_DestroyTexture, Cvoid, (Ptr{Cvoid},), w.sdl_tex)
                end
                w.sdl_tex = @_sdl_ccall(:SDL_CreateTexture, Ptr{Cvoid},
                                  (Ptr{Cvoid}, UInt32, Cint, Cint, Cint),
                                  w.sdl_ren, SDL_PIXELFORMAT_ARGB8888, SDL_TEXTUREACCESS_STREAMING, Cint(dw), Cint(dh))
            end
            wm_set_dpi_scale!(w, dpi)
        else
            dw, dh, dpi = _gl_sync_drawable_size!(w.sdl_win, w.width, w.height)
            w.drawable_width = dw
            w.drawable_height = dh
            wm_set_dpi_scale!(w, dpi)
        end
    end
    return w.dpi_scale
end

"""
    wm_route_event!(wm::WindowManager, event_buf::Vector{UInt8}; free_drop = false) -> UInt32

Decode an SDL2 event from `event_buf` and route it to the target [`ManagedWindow`](@ref) (`0 B` allocation).
"""
function wm_route_event!(wm::WindowManager, event_buf::Vector{UInt8}; free_drop::Bool = false)::UInt32
    length(event_buf) < 4 && return UInt32(0)
    ev_type = GC.@preserve event_buf unsafe_load(Ptr{UInt32}(pointer(event_buf)))
    if ev_type == SDL_QUIT
        wm.quit_all = true
        @inbounds for i in 1:length(wm.windows)
            wm.windows[i].open && (wm.windows[i].input.quit = true)
        end
        return UInt32(0)
    end
    wid = sdl_event_window_id(event_buf)
    idx = wm_find_by_win_id(wm, wid)
    idx <= Int32(0) && return UInt32(0)
    w = @inbounds wm.windows[idx]
    decode_sdl_event!(event_buf, w.input; free_drop = free_drop)
    ev_type == SDL_KEYDOWN && _toggle_stats!(w.stats, w.input)
    w.input.resized && _wm_apply_resize!(wm, w)
    w.input.display_changed && !wm.headless && wm_refresh_dpi!(w)
    if !wm.headless && w.input.last_key == KEY_V && (w.input.key_mod & MOD_CTRL) != UInt16(0)
        _sdl_pull_clipboard!(w.input)
    end
    return wid
end

"""
    wm_sync_visibility!(wm::WindowManager)

Resync internal hidden and minimized visibility state from SDL2 for all open windows (`0 B` allocation).
"""
function wm_sync_visibility!(wm::WindowManager)::Nothing
    wm.headless && return nothing
    @inbounds for i in 1:length(wm.windows)
        w = wm.windows[i]
        w.open || continue
        _sdl_sync_window_visibility!(w.sdl_win, w.input)
    end
    return nothing
end

"""
    wm_poll_events!(wm::WindowManager; timeout_ms = Int32(0)) -> Bool

Poll (or wait up to `timeout_ms` for) SDL2 events and route them to windows in `wm` (`0 B` allocation).
"""
function wm_poll_events!(wm::WindowManager; timeout_ms::Int32 = Int32(0))::Bool
    # Record the argument before the headless return. Callers that pass a
    # literal instead of the live-loop timeout are visible to tests.
    wm.last_poll_timeout_ms = timeout_ms
    wm_begin_frame_inputs!(wm)
    _platform_reap_pending!()
    wm.headless && return false
    edge = _sdl_phase_edge!(_SDL_PUMP_MARKED)
    edge && _sdl_phase!("before_event_pump")
    got = false
    eb = wm.event_buf
    GC.@preserve eb begin
        ptr = pointer(eb)
        if timeout_ms > Int32(0)
            if @_sdl_ccall(:SDL_WaitEventTimeout, Cint, (Ptr{UInt8}, Cint), ptr, Cint(timeout_ms)) != Cint(0)
                wm_route_event!(wm, eb; free_drop = true)
                got = true
            end
        end
        while @_sdl_ccall(:SDL_PollEvent, Cint, (Ptr{UInt8},), ptr) != Cint(0)
            wm_route_event!(wm, eb; free_drop = true)
            got = true
        end
    end
    edge && _sdl_phase!("after_event_pump")
    return got
end

"""
    wm_present_window!(wm::WindowManager, idx::Int32, clear_color::ColorRGBA)

Render and swap buffers for window slot `idx` in `wm` (`0 B/frame`).
"""
function wm_present_window!(wm::WindowManager, idx::Int32, clear_color::ColorRGBA)::Nothing
    (idx < Int32(1) || idx > Int32(length(wm.windows))) && return nothing
    w = @inbounds wm.windows[idx]
    w.open || return nothing
    original = w.list.count
    try
        _draw_stats!(w.list, wm.atlas, w.stats, Float32(w.width), Float32(w.height), w.ui.ui_scale)
        _wm_present_list!(wm, w, clear_color)
    finally
        # A caller can present a retained list again without rebuilding it.
        w.list.count = original
    end
    return nothing
end

function _wm_present_list!(wm::WindowManager, w::ManagedWindow, clear_color::ColorRGBA)::Nothing
    if wm.headless || wm.backend != BACKEND_GL
        if !wm.headless && w.sdl_ren != C_NULL
            dw, dh, dpi = _sdl_query_output_size(w.sdl_ren, w.width, w.height)
            if dw != w.drawable_width || dh != w.drawable_height
                w.drawable_width = dw
                w.drawable_height = dh
                resize_framebuffer!(w.fb, Int(dw), Int(dh))
                if w.sdl_tex != C_NULL
                    @_sdl_ccall(:SDL_DestroyTexture, Cvoid, (Ptr{Cvoid},), w.sdl_tex)
                end
                w.sdl_tex = @_sdl_ccall(:SDL_CreateTexture, Ptr{Cvoid},
                                  (Ptr{Cvoid}, UInt32, Cint, Cint, Cint),
                                  w.sdl_ren, SDL_PIXELFORMAT_ARGB8888, SDL_TEXTUREACCESS_STREAMING, Cint(dw), Cint(dh))
                wm_set_dpi_scale!(w, dpi)
            elseif dpi != w.dpi_scale
                wm_set_dpi_scale!(w, dpi)
            end
        end
        sx = Float32(w.fb.width) / Float32(max(w.width, Int32(1)))
        sy = Float32(w.fb.height) / Float32(max(w.height, Int32(1)))
        clear!(w.fb, clear_color)
        execute!(w.fb, w.list, wm.atlas, sx, sy)
        if !wm.headless && w.sdl_ren != C_NULL && w.sdl_tex != C_NULL
            pix = w.fb.pixels
            pitch = Cint(w.fb.width) * Cint(4)
            GC.@preserve pix begin
                @_sdl_ccall(:SDL_UpdateTexture, Cint,
                      (Ptr{Cvoid}, Ptr{Cvoid}, Ptr{UInt32}, Cint),
                      w.sdl_tex, C_NULL, pointer(pix), pitch)
            end
            @_sdl_ccall(:SDL_RenderCopy, Cint, (Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}),
                  w.sdl_ren, w.sdl_tex, C_NULL, C_NULL)
            edge = _sdl_phase_edge!(_SDL_PRESENT_MARKED)
            edge && _sdl_phase!("before_sdl_render_present")
            @_sdl_ccall(:SDL_RenderPresent, Cvoid, (Ptr{Cvoid},), w.sdl_ren)
            edge && _sdl_phase!("after_sdl_render_present")
        end
    else
        gl = wm.gl
        _gl_is_live(gl) || return nothing
        gl_make_current!(gl, w.sdl_win, w.width, w.height)
        if w.drawable_width != gl.drawable_width || w.drawable_height != gl.drawable_height || w.dpi_scale != gl.dpi_scale
            w.drawable_width = gl.drawable_width
            w.drawable_height = gl.drawable_height
            wm_set_dpi_scale!(w, gl.dpi_scale)
        end
        execute!(gl, w.list, clear_color)
        gl_swap_window!(w.sdl_win)
    end
    return nothing
end

"""
    wm_destroy!(wm::WindowManager)

Destroy all open windows and shared rendering backends owned by `wm`.
"""
function wm_destroy!(wm::WindowManager)::Nothing
    @inbounds for i in 1:length(wm.windows)
        if wm.windows[i].open && !wm.windows[i].is_primary
            wm_close_window!(wm, Int32(i))
        end
    end
    @inbounds for i in 1:length(wm.windows)
        if wm.windows[i].open
            wm_close_window!(wm, Int32(i))
        end
    end
    # A null window is the CPU sentinel. `gl_destroy!` always calls `SDL_Quit`.
    if _gl_is_live(wm.gl)
        gl_destroy!(wm.gl)
    end
    empty!(wm.windows)
    _platform_reap_pending!()
    return nothing
end
