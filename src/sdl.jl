# Thin, zero-allocation, trim-safe SDL2 bindings via direct ccall to SDL2_jll.libsdl2
# (resolved per OS in src/platform.jl). Eliminates JLL/artifact dynamic loading
# overhead so both PackageCompiler and Julia 1.12 `juliac --trim=safe` compile cleanly.

const SDL_INIT_VIDEO              = UInt32(0x00000020)
const SDL_WINDOWPOS_CENTERED      = Cint(0x2FFF0000)
const SDL_WINDOW_SHOWN            = UInt32(0x00000004)
const SDL_WINDOW_RESIZABLE        = UInt32(0x00000020)
const SDL_WINDOW_MINIMIZED        = UInt32(0x00000040)
const SDL_WINDOW_ALLOW_HIGHDPI    = UInt32(0x00002000)
const SDL_RENDERER_SOFTWARE       = UInt32(0x00000001)
const SDL_RENDERER_ACCELERATED    = UInt32(0x00000002)
const SDL_RENDERER_PRESENTVSYNC   = UInt32(0x00000004)

# Flushed only while the live-edit child asked for it. A sticky task blocked
# inside SDL never reaches the caller's timedwait, so the phase has to land
# before the ccall. Off the steady frame: the refs stay false and the poll
# loop does not touch ENV.
const _SDL_PHASE_ON = Ref(false)
const _SDL_PUMP_MARKED = Ref(false)
const _SDL_PRESENT_MARKED = Ref(false)
const _SDL_SWAP_MARKED = Ref(false)
const _SDL_CURRENT_MARKED = Ref(false)

function _sdl_phase_enable!()::Nothing
    _SDL_PHASE_ON[] = get(ENV, "STRATA_LIVE_PHASE", "") == "1"
    return nothing
end

# Direct write to fds 1 and 2. `println` does not resolve under `--trim=safe`
# on the demo present path, and a Julia IO buffer would hide the line if the
# task then blocked inside SDL.
# Julia 1.12 on Windows links msvcrt (`CRTDLL_BASENAME` in dlload.c, and
# `-lmsvcrt-os` in linking.jl). POSIX `write` is not in that CRT, so a bare
# `ccall(:write, ...)` throws "could not load symbol write". `_write` is the
# msvcrt symbol, and fds 1 and 2 belong to that CRT. ucrtbase keeps a separate
# fd table, so a write there would miss the pipe the parent is reading.
function _sdl_write_fd!(fd::Cint, line::String)::Nothing
    n = sizeof(line)
    GC.@preserve line begin
        @static if Sys.iswindows()
            ccall((:_write, "msvcrt.dll"), Cint, (Cint, Ptr{UInt8}, Cuint),
                  fd, pointer(line), Cuint(n))
        else
            ccall(:write, Cssize_t, (Cint, Ptr{UInt8}, Csize_t),
                  fd, pointer(line), Csize_t(n))
        end
    end
    return nothing
end

function _sdl_phase!(step::AbstractString)::Nothing
    _SDL_PHASE_ON[] || return nothing
    line = "live_phase " * string(round(time(); digits = 3)) * " " * step * "\n"
    _sdl_write_fd!(Cint(1), line)
    _sdl_write_fd!(Cint(2), line)
    return nothing
end

# One load of the phase ref when tracing is off. The first true edge prints;
# later frames only load the flag.
function _sdl_phase_edge!(flag::Ref{Bool})::Bool
    _SDL_PHASE_ON[] || return false
    flag[] && return false
    flag[] = true
    return true
end

# Windows-only. A background child (stdin closed, no one to dismiss a driver
# dialog) must not create a shown, accelerated window on the sticky live task.
# That task is the thread that would pump the window, so D3D or DPI setup can
# block forever and the 30s await never runs.
function _sdl_quiet_window()::Bool
    return Sys.iswindows() && (get(ENV, "STRATA_SDL_HIDDEN", "") == "1" ||
                               get(ENV, "SDL_VIDEODRIVER", "") == "dummy")
end

# ASCII name and value. Older SDL reads the CRT getenv copy, which Julia's
# Win32 ENV write does not update. A wide-string ccall argument is not
# trim-safe (UInt16 conversion plus a colored error printer).
function _sdl_quiet_env()::Tuple{String,String}
    return ("SDL_VIDEODRIVER", "dummy")
end

# SetEnvironmentVariable returns nonzero on success. `_putenv_s` returns 0.
function _sdl_env_rc_ok(win_ok::Int32, crt_rc::Cint)::Bool
    return win_ok != Int32(0) && crt_rc == Cint(0)
end

function _sdl_require_env_rc!(win_ok::Int32, crt_rc::Cint)::Nothing
    _sdl_env_rc_ok(win_ok, crt_rc) || throw(ErrorException("quiet window env failed"))
    return nothing
end

# Windows symbols stay in this function. The caller is `@static`, so Linux
# trim does not reach them. `_putenv_s` is an msvcrt.dll export.
function _sdl_win_arm_quiet_window!()::Nothing
    name, val = _sdl_quiet_env()
    GC.@preserve name val begin
        win_ok = ccall((:SetEnvironmentVariableA, "kernel32.dll"), stdcall, Int32,
                       (Ptr{UInt8}, Ptr{UInt8}), pointer(name), pointer(val))
        crt_rc = ccall((:_putenv_s, "msvcrt.dll"), Cint,
                       (Ptr{UInt8}, Ptr{UInt8}), pointer(name), pointer(val))
        _sdl_require_env_rc!(win_ok, crt_rc)
    end
    @_sdl_ccall(:SDL_SetHint, Cint, (Cstring, Cstring), name, val)
    @_sdl_ccall(:SDL_SetHint, Cint, (Cstring, Cstring), "SDL_RENDER_DRIVER", "software")
    @_sdl_ccall(:SDL_SetHint, Cint, (Cstring, Cstring), "SDL_WINDOWS_DPI_AWARENESS", "unaware")
    return nothing
end

function _sdl_arm_quiet_window!()::Nothing
    @static if Sys.iswindows()
        _sdl_win_arm_quiet_window!()
    end
    return nothing
end

# Pure so both branches can be asserted on every OS. Quiet must not
# become the default for a real Windows `run_live!` user.
@inline function _sdl_window_flags(quiet::Bool)::UInt32
    return (quiet ? SDL_WINDOW_HIDDEN : SDL_WINDOW_SHOWN) | SDL_WINDOW_RESIZABLE | SDL_WINDOW_ALLOW_HIGHDPI
end

@inline function _sdl_renderer_flags(quiet::Bool, vsync::Bool)::UInt32
    quiet && return SDL_RENDERER_SOFTWARE
    return vsync ? (SDL_RENDERER_ACCELERATED | SDL_RENDERER_PRESENTVSYNC) : SDL_RENDERER_ACCELERATED
end

# Non-quiet windows still start IME. The test child skips it.
@inline function _sdl_wants_text_input(quiet::Bool)::Bool
    return !quiet
end

# Non-quiet accelerated failure uses flags 0, the historical "SDL picks" request.
@inline function _sdl_renderer_fallback_flags()::UInt32
    return UInt32(0)
end

const SDL_PIXELFORMAT_ARGB8888    = UInt32(0x16362004)
const SDL_TEXTUREACCESS_STREAMING = Cint(1)

const SDL_QUIT            = UInt32(0x100)
const SDL_WINDOWEVENT     = UInt32(0x200)
const SDL_KEYDOWN         = UInt32(0x300)
const SDL_KEYUP           = UInt32(0x301)
const SDL_MOUSEMOTION     = UInt32(0x400)
const SDL_MOUSEBUTTONDOWN = UInt32(0x401)
const SDL_MOUSEBUTTONUP   = UInt32(0x402)

const SDL_WINDOWEVENT_MOVED           = UInt8(4)
const SDL_WINDOWEVENT_RESIZED         = UInt8(5)
const SDL_WINDOWEVENT_SIZE_CHANGED    = UInt8(6)
"""
    SDL_WINDOWEVENT_DISPLAY_CHANGED

SDL2 window-event code (`UInt8` 18) delivered with `SDL_WINDOWEVENT`. It is not a `KEY_*` value and it is not stored in [`InputState`](@ref) `.last_key`. The shell copies a display change into `InputState.display_changed`.
"""
const SDL_WINDOWEVENT_DISPLAY_CHANGED = UInt8(18)

"""
    SDLWindow

SDL2 software-rendered window, renderer, streaming ARGB8888 texture, and reusable 56-byte event buffer.
Create via [`sdl_create_window`](@ref) and destroy via [`sdl_destroy!`](@ref).

# Stable fields

`width`, `height`, `drawable_width`, `drawable_height`, and `dpi_scale` are the supported reads.

# Do not read or construct positionally

SDL pointers and the event buffer are shell state. Do not build an `SDLWindow` by field position.
"""
mutable struct SDLWindow
    window::Ptr{Cvoid}
    renderer::Ptr{Cvoid}
    texture::Ptr{Cvoid}
    width::Int32
    height::Int32
    drawable_width::Int32
    drawable_height::Int32
    dpi_scale::Float32
    event_buf::Vector{UInt8}
end

function _sdl_query_output_size(ren::Ptr{Cvoid}, width::Int32, height::Int32)::Tuple{Int32, Int32, Float32}
    w = max(width, Int32(1))
    h = max(height, Int32(1))
    ren == C_NULL && return (w, h, 1.0f0)
    rw_ref = Ref{Cint}(0)
    rh_ref = Ref{Cint}(0)
    @_sdl_ccall(:SDL_GetRendererOutputSize, Cint,
          (Ptr{Cvoid}, Ref{Cint}, Ref{Cint}), ren, rw_ref, rh_ref)
    rw = Int32(rw_ref[])
    rh = Int32(rh_ref[])
    if rw > Int32(0) && rh > Int32(0)
        dpi = max(Float32(rw) / Float32(w), 1.0f0)
        return (rw, rh, dpi)
    end
    return (w, h, 1.0f0)
end

function _sdl_query_dpi_scale(ren::Ptr{Cvoid}, width::Int32)::Float32
    rw_ref = Ref{Cint}(0)
    rh_ref = Ref{Cint}(0)
    @_sdl_ccall(:SDL_GetRendererOutputSize, Cint,
          (Ptr{Cvoid}, Ref{Cint}, Ref{Cint}), ren, rw_ref, rh_ref)
    rw = Int32(rw_ref[])
    return rw > Int32(0) ? max(Float32(rw) / Float32(max(width, Int32(1))), 1.0f0) : 1.0f0
end

function _sdl_query_gl_dpi_scale(win::Ptr{Cvoid}, width::Int32)::Float32
    win == C_NULL && return 1.0f0
    dw_ref = Ref{Cint}(0)
    dh_ref = Ref{Cint}(0)
    @_sdl_ccall(:SDL_GL_GetDrawableSize, Cvoid,
          (Ptr{Cvoid}, Ref{Cint}, Ref{Cint}), win, dw_ref, dh_ref)
    dw = Int32(dw_ref[])
    return dw > Int32(0) ? max(Float32(dw) / Float32(max(width, Int32(1))), 1.0f0) : 1.0f0
end

@inline function _sdl_sync_window_visibility!(sdl_win::Ptr{Cvoid}, input::InputState)::Nothing
    sdl_win == C_NULL && return nothing
    flags = @_sdl_ccall(:SDL_GetWindowFlags, UInt32, (Ptr{Cvoid},), sdl_win)
    _input_set_window_hidden!(input, (flags & SDL_WINDOW_HIDDEN) != UInt32(0))
    _input_set_window_minimized!(input, (flags & SDL_WINDOW_MINIMIZED) != UInt32(0))
    return nothing
end

"""
    sdl_create_window(title::String, width::Int, height::Int; vsync = true) -> SDLWindow

Create an SDL2 window with a hardware-accelerated 2D renderer and streaming ARGB8888 texture.
On Windows, a visible window opts into per-monitor DPI scaling (`SDL_WINDOWS_DPI_SCALING=1`
before `SDL_Init`): window size and mouse coordinates stay logical, while the drawable texture
and `dpi_scale` follow physical pixels (set `SDL_WINDOWS_DPI_SCALING=0` to opt out).
`STRATA_SDL_HIDDEN=1` or `SDL_VIDEODRIVER=dummy` selects a hidden software window and skips text input.
"""
function sdl_create_window(title::String, width::Int, height::Int; vsync::Bool = true)::SDLWindow
    _sdl_phase_enable!()
    quiet = _sdl_quiet_window()
    quiet && _sdl_arm_quiet_window!()
    _sdl_arm_dpi_scaling!(quiet)
    _sdl_phase!("before_sdl_init_video")
    rc = @_sdl_ccall(:SDL_Init, Cint, (UInt32,), SDL_INIT_VIDEO)
    _SDL_PHASE_ON[] && _sdl_phase!("after_sdl_init_video rc=" * string(rc))
    rc != 0 && error("SDL_Init failed")

    wflags = _sdl_window_flags(quiet)
    _sdl_phase!("before_sdl_create_window")
    win = @_sdl_ccall(:SDL_CreateWindow, Ptr{Cvoid},
                (Cstring, Cint, Cint, Cint, Cint, UInt32),
                title, SDL_WINDOWPOS_CENTERED, SDL_WINDOWPOS_CENTERED,
                Cint(width), Cint(height), wflags)
    _sdl_phase!("after_sdl_create_window")
    win == C_NULL && error("SDL_CreateWindow failed")

    rflags = _sdl_renderer_flags(quiet, vsync)
    _sdl_phase!("before_sdl_create_renderer")
    ren = @_sdl_ccall(:SDL_CreateRenderer, Ptr{Cvoid}, (Ptr{Cvoid}, Cint, UInt32), win, Cint(-1), rflags)
    if ren == C_NULL && !quiet
        ren = @_sdl_ccall(:SDL_CreateRenderer, Ptr{Cvoid}, (Ptr{Cvoid}, Cint, UInt32), win, Cint(-1), _sdl_renderer_fallback_flags())
    end
    _sdl_phase!("after_sdl_create_renderer")
    ren == C_NULL && error("SDL_CreateRenderer failed")

    dw, dh, dpi = _sdl_query_output_size(ren, Int32(width), Int32(height))
    tex = @_sdl_ccall(:SDL_CreateTexture, Ptr{Cvoid},
                (Ptr{Cvoid}, UInt32, Cint, Cint, Cint),
                ren, SDL_PIXELFORMAT_ARGB8888, SDL_TEXTUREACCESS_STREAMING, Cint(dw), Cint(dh))
    tex == C_NULL && error("SDL_CreateTexture failed")
    if _sdl_wants_text_input(quiet)
        _sdl_phase!("before_text_input")
        sdl_start_text_input!()
        _sdl_phase!("after_text_input")
    else
        # IME setup wants a foreground window. This child has nothing to click.
        _sdl_phase!("skip_text_input")
    end

    return SDLWindow(win, ren, tex, Int32(width), Int32(height), dw, dh, dpi, zeros(UInt8, 64))
end

"""
    sdl_resize_texture!(sw::SDLWindow, width::Int32, height::Int32)

Recreate `sw.texture` at the current drawable output size for logical `(width, height)`.
"""
function sdl_resize_texture!(sw::SDLWindow, width::Int32, height::Int32)::Nothing
    w = max(width, Int32(1))
    h = max(height, Int32(1))
    dw, dh, dpi = _sdl_query_output_size(sw.renderer, w, h)
    if sw.texture != C_NULL
        @_sdl_ccall(:SDL_DestroyTexture, Cvoid, (Ptr{Cvoid},), sw.texture)
    end
    sw.texture = @_sdl_ccall(:SDL_CreateTexture, Ptr{Cvoid},
                       (Ptr{Cvoid}, UInt32, Cint, Cint, Cint),
                       sw.renderer, SDL_PIXELFORMAT_ARGB8888, SDL_TEXTUREACCESS_STREAMING, Cint(dw), Cint(dh))
    sw.width = w
    sw.height = h
    sw.drawable_width = dw
    sw.drawable_height = dh
    sw.dpi_scale = dpi
    return nothing
end

"""
    sdl_poll_events!(sw::SDLWindow, input::InputState)

Poll all pending SDL2 events for `sw` into `input` (`0 B` allocation).
"""
@inline function sdl_poll_events!(sw::SDLWindow, input::InputState)::Nothing
    sdl_poll_events_into!(sw.event_buf, input)
    return nothing
end

"""
    sdl_wait_or_poll_events!(sw::SDLWindow, input::InputState, timeout_ms::Int32) -> Bool
    sdl_wait_or_poll_events!(gl::GLBackend, input::InputState, timeout_ms::Int32) -> Bool

Wait up to `timeout_ms` for an SDL2 event, then drain all pending events into `input` (`0 B` allocation).
"""
@inline function sdl_wait_or_poll_events!(sw::SDLWindow, input::InputState, timeout_ms::Int32)::Bool
    return sdl_wait_or_poll_events_into!(sw.event_buf, input, timeout_ms)
end

"""
    sdl_present!(sw::SDLWindow, fb::Framebuffer)

Upload `fb.pixels` to `sw.texture` and present the frame via `SDL_RenderPresent` (`0 B/frame`).
"""
function sdl_present!(sw::SDLWindow, fb::Framebuffer)::Nothing
    pixels = fb.pixels
    pitch = Cint(fb.width) * Cint(4)
    GC.@preserve pixels begin
        @_sdl_ccall(:SDL_UpdateTexture, Cint,
              (Ptr{Cvoid}, Ptr{Cvoid}, Ptr{UInt32}, Cint),
              sw.texture, C_NULL, pointer(pixels), pitch)
    end
    @_sdl_ccall(:SDL_RenderCopy, Cint,
          (Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}),
          sw.renderer, sw.texture, C_NULL, C_NULL)
    edge = _sdl_phase_edge!(_SDL_PRESENT_MARKED)
    edge && _sdl_phase!("before_sdl_render_present")
    @_sdl_ccall(:SDL_RenderPresent, Cvoid, (Ptr{Cvoid},), sw.renderer)
    edge && _sdl_phase!("after_sdl_render_present")
    return nothing
end

"""
    sdl_destroy!(sw::SDLWindow)

Release the SDL2 texture, renderer, and window owned by `sw`.
"""
function sdl_destroy!(sw::SDLWindow)::Nothing
    if sw.texture != C_NULL
        @_sdl_ccall(:SDL_DestroyTexture, Cvoid, (Ptr{Cvoid},), sw.texture)
        sw.texture = C_NULL
    end
    if sw.renderer != C_NULL
        @_sdl_ccall(:SDL_DestroyRenderer, Cvoid, (Ptr{Cvoid},), sw.renderer)
        sw.renderer = C_NULL
    end
    if sw.window != C_NULL
        @_sdl_ccall(:SDL_DestroyWindow, Cvoid, (Ptr{Cvoid},), sw.window)
        sw.window = C_NULL
    end
    @_sdl_ccall(:SDL_Quit, Cvoid, ())
    _platform_reap_pending!()
    return nothing
end

@inline function _sdl_sys_cursor_id(c::CursorKind)::Cint
    c == CURSOR_IBEAM && return Cint(1)
    c == CURSOR_CROSSHAIR && return Cint(3)
    c == CURSOR_NWSE && return Cint(5)
    c == CURSOR_NESW && return Cint(6)
    c == CURSOR_HRESIZE && return Cint(7)
    c == CURSOR_VRESIZE && return Cint(8)
    c == CURSOR_HAND && return Cint(11)
    return Cint(0)
end

mutable struct SDLCursorCache
    ptrs::Vector{Ptr{Cvoid}}
    current::CursorKind
end

SDLCursorCache() = SDLCursorCache(fill(C_NULL, 8), CURSOR_ARROW)

function sdl_apply_cursor!(cc::SDLCursorCache, kind::CursorKind)::Nothing
    kind == cc.current && return nothing
    idx = Int(UInt8(kind)) + 1
    (idx < 1 || idx > 8) && return nothing
    ptr = @inbounds cc.ptrs[idx]
    if ptr == C_NULL
        ptr = @_sdl_ccall(:SDL_CreateSystemCursor, Ptr{Cvoid}, (Cint,), _sdl_sys_cursor_id(kind))
        @inbounds cc.ptrs[idx] = ptr
    end
    ptr != C_NULL && @_sdl_ccall(:SDL_SetCursor, Cvoid, (Ptr{Cvoid},), ptr)
    cc.current = kind
    return nothing
end

function sdl_destroy_cursors!(cc::SDLCursorCache)::Nothing
    @inbounds for i in 1:length(cc.ptrs)
        if cc.ptrs[i] != C_NULL
            @_sdl_ccall(:SDL_FreeCursor, Cvoid, (Ptr{Cvoid},), cc.ptrs[i])
            cc.ptrs[i] = C_NULL
        end
    end
    cc.current = CURSOR_ARROW
    return nothing
end

mutable struct SDLTextInputCache
    valid::Bool
    x::Int32
    y::Int32
    w::Int32
    h::Int32
end

SDLTextInputCache() = SDLTextInputCache(false, Int32(0), Int32(0), Int32(0), Int32(0))

function sdl_sync_text_input_rect!(cache::SDLTextInputCache, ui::UIContext)::Nothing
    rect, focused = ui_caret_rect(ui)
    if !focused || !isfinite(rect.x) || !isfinite(rect.y) || !isfinite(rect.w) || !isfinite(rect.h)
        cache.valid = false
        return nothing
    end
    ix = unsafe_trunc(Int32, floor(rect.x + 0.5f0))
    iy = unsafe_trunc(Int32, floor(rect.y + 0.5f0))
    iw = max(unsafe_trunc(Int32, floor(rect.w + 0.5f0)), Int32(1))
    ih = max(unsafe_trunc(Int32, floor(rect.h + 0.5f0)), Int32(1))
    if !cache.valid || cache.x != ix || cache.y != iy || cache.w != iw || cache.h != ih
        cache.valid = true
        cache.x = ix
        cache.y = iy
        cache.w = iw
        cache.h = ih
        sdl_set_text_input_rect!(ix, iy, iw, ih)
    end
    return nothing
end

"""
    sdl_set_window_icon!(win::Ptr{Cvoid}, tex::Texture2D) -> Bool

Apply an ARGB8888 [`Texture2D`](@ref) as the OS window icon via `SDL_SetWindowIcon`.
Returns `false` safely if `win == C_NULL` or surface creation fails.
"""
function sdl_set_window_icon!(win::Ptr{Cvoid}, tex::Texture2D)::Bool
    (win == C_NULL || tex.width <= Int32(0) || tex.height <= Int32(0)) && return false
    surf = GC.@preserve tex @_sdl_ccall(:SDL_CreateRGBSurfaceFrom, Ptr{Cvoid},
        (Ptr{UInt32}, Cint, Cint, Cint, Cint, UInt32, UInt32, UInt32, UInt32),
        pointer(tex.pixels), Cint(tex.width), Cint(tex.height), Cint(32), Cint(tex.width * 4),
        UInt32(0x00ff0000), UInt32(0x0000ff00), UInt32(0x000000ff), UInt32(0xff000000)
    )
    surf == C_NULL && return false
    @_sdl_ccall(:SDL_SetWindowIcon, Cvoid, (Ptr{Cvoid}, Ptr{Cvoid}), win, surf)
    @_sdl_ccall(:SDL_FreeSurface, Cvoid, (Ptr{Cvoid},), surf)
    return true
end

"""
    ui_alert_box(title::String, message::String; kind = :info, win = C_NULL) -> Bool

Display a native OS message box (`:info`, `:warning`, or `:error`) via `SDL_ShowSimpleMessageBox`.
Returns `false` immediately without blocking when running under `SDL_VIDEODRIVER=dummy`.
"""
function ui_alert_box(title::String, message::String; kind::Symbol = :info, win::Ptr{Cvoid} = C_NULL)::Bool
    get(ENV, "SDL_VIDEODRIVER", "") == "dummy" && return false
    flags = kind === :error ? UInt32(0x00000010) :
            kind === :warning ? UInt32(0x00000020) : UInt32(0x00000040)
    rc = @_sdl_ccall(:SDL_ShowSimpleMessageBox, Cint,
               (UInt32, Cstring, Cstring, Ptr{Cvoid}),
               flags, title, message, win)
    return rc == Cint(0)
end

const SDL_SCANCODE_A     = Int32(4)
const SDL_SCANCODE_D     = Int32(7)
const SDL_SCANCODE_R     = Int32(21)
const SDL_SCANCODE_S     = Int32(22)
const SDL_SCANCODE_W     = Int32(26)
const SDL_SCANCODE_1     = Int32(30)
const SDL_SCANCODE_2     = Int32(31)
const SDL_SCANCODE_3     = Int32(32)
const SDL_SCANCODE_SPACE = Int32(44)
const SDL_SCANCODE_F9    = Int32(66)
const SDL_SCANCODE_RIGHT = Int32(79)
const SDL_SCANCODE_LEFT  = Int32(80)
const SDL_SCANCODE_DOWN  = Int32(81)
const SDL_SCANCODE_UP    = Int32(82)
"""
    SDL_SCANCODE_A
    SDL_SCANCODE_D
    SDL_SCANCODE_R
    SDL_SCANCODE_S
    SDL_SCANCODE_W
    SDL_SCANCODE_1
    SDL_SCANCODE_2
    SDL_SCANCODE_3
    SDL_SCANCODE_SPACE
    SDL_SCANCODE_F9
    SDL_SCANCODE_RIGHT
    SDL_SCANCODE_LEFT
    SDL_SCANCODE_DOWN
    SDL_SCANCODE_UP

SDL scancodes (`Int32`), not `KEY_*` keycodes. Do not compare these values to [`InputState`](@ref) `.last_key`. `last_key` holds a `KEY_*` value. [`sdl_key_down`](@ref) takes one of these scancodes.
"""
SDL_SCANCODE_A, SDL_SCANCODE_D, SDL_SCANCODE_R, SDL_SCANCODE_S, SDL_SCANCODE_W,
SDL_SCANCODE_1, SDL_SCANCODE_2, SDL_SCANCODE_3, SDL_SCANCODE_SPACE, SDL_SCANCODE_F9,
SDL_SCANCODE_RIGHT, SDL_SCANCODE_LEFT, SDL_SCANCODE_DOWN, SDL_SCANCODE_UP

"""
    sdl_key_down(scancode::Int32) -> Bool

Query SDL2's live keyboard state (`SDL_GetKeyboardState`) for an `SDL_SCANCODE_*` value (`0 B` allocation).
This is a scancode, not a `KEY_*` value stored in [`InputState`](@ref) `.last_key`.
Returns `false` safely when `scancode` is out of range or SDL video is uninitialized.
"""
function sdl_key_down(scancode::Int32)::Bool
    (scancode < Int32(0) || scancode >= Int32(512)) && return false
    nref = Ref{Cint}(0)
    ptr = @_sdl_ccall(:SDL_GetKeyboardState, Ptr{UInt8}, (Ref{Cint},), nref)
    (ptr == C_NULL || Int(scancode) >= Int(nref[])) && return false
    return unsafe_load(ptr, Int(scancode) + 1) != UInt8(0)
end
