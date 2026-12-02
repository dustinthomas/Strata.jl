# Thin, zero-allocation, trim-safe SDL2 bindings via direct ccall to LIBSDL2
# (resolved per OS in src/platform.jl). Eliminates JLL/artifact dynamic loading
# overhead so both PackageCompiler and Julia 1.12 `juliac --trim=safe` compile cleanly.

const SDL_INIT_VIDEO              = UInt32(0x00000020)
const SDL_WINDOWPOS_CENTERED      = Cint(0x2FFF0000)
const SDL_WINDOW_SHOWN            = UInt32(0x00000004)
const SDL_WINDOW_RESIZABLE        = UInt32(0x00000020)
const SDL_WINDOW_ALLOW_HIGHDPI    = UInt32(0x00002000)
const SDL_RENDERER_ACCELERATED    = UInt32(0x00000002)
const SDL_RENDERER_PRESENTVSYNC   = UInt32(0x00000004)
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
const SDL_WINDOWEVENT_DISPLAY_CHANGED = UInt8(18)

const SDLK_ESCAPE = KEY_ESCAPE
const SDLK_SPACE  = KEY_SPACE
const SDLK_1      = KEY_1
const SDLK_2      = KEY_2
const SDLK_3      = KEY_3
const SDLK_4      = KEY_4
const SDLK_PLUS   = KEY_PLUS
const SDLK_MINUS  = KEY_MINUS
const SDLK_R      = KEY_R
"""
    SDLK_ESCAPE
    SDLK_SPACE
    SDLK_1
    SDLK_2
    SDLK_3
    SDLK_4
    SDLK_PLUS
    SDLK_MINUS
    SDLK_R

Legacy `SDLK_*` aliases for [`KEY_ESCAPE`](@ref) and related keycode constants.
"""
SDLK_ESCAPE, SDLK_SPACE, SDLK_1, SDLK_2, SDLK_3, SDLK_4, SDLK_PLUS, SDLK_MINUS, SDLK_R

"""
    SDLWindow

SDL2 software-rendered window, renderer, streaming ARGB8888 texture, and reusable 56-byte event buffer.
Create via [`sdl_create_window`](@ref) and destroy via [`sdl_destroy!`](@ref).
"""
mutable struct SDLWindow
    window::Ptr{Cvoid}
    renderer::Ptr{Cvoid}
    texture::Ptr{Cvoid}
    width::Int32
    height::Int32
    dpi_scale::Float32
    event_buf::Vector{UInt8}
end

function _sdl_query_dpi_scale(ren::Ptr{Cvoid}, width::Int32)::Float32
    rw_ref = Ref{Cint}(0)
    rh_ref = Ref{Cint}(0)
    ccall((:SDL_GetRendererOutputSize, LIBSDL2), Cint,
          (Ptr{Cvoid}, Ref{Cint}, Ref{Cint}), ren, rw_ref, rh_ref)
    rw = Int32(rw_ref[])
    return rw > Int32(0) ? max(Float32(rw) / Float32(max(width, Int32(1))), 1.0f0) : 1.0f0
end

function _sdl_query_gl_dpi_scale(win::Ptr{Cvoid}, width::Int32)::Float32
    win == C_NULL && return 1.0f0
    dw_ref = Ref{Cint}(0)
    dh_ref = Ref{Cint}(0)
    ccall((:SDL_GL_GetDrawableSize, LIBSDL2), Cvoid,
          (Ptr{Cvoid}, Ref{Cint}, Ref{Cint}), win, dw_ref, dh_ref)
    dw = Int32(dw_ref[])
    return dw > Int32(0) ? max(Float32(dw) / Float32(max(width, Int32(1))), 1.0f0) : 1.0f0
end

"""
    sdl_create_window(title::String, width::Int, height::Int; vsync = true) -> SDLWindow

Create an SDL2 window with a hardware-accelerated 2D renderer and streaming ARGB8888 texture.
"""
function sdl_create_window(title::String, width::Int, height::Int; vsync::Bool = true)::SDLWindow
    rc = ccall((:SDL_Init, LIBSDL2), Cint, (UInt32,), SDL_INIT_VIDEO)
    rc != 0 && error("SDL_Init failed")

    win = ccall((:SDL_CreateWindow, LIBSDL2), Ptr{Cvoid},
                (Cstring, Cint, Cint, Cint, Cint, UInt32),
                title, SDL_WINDOWPOS_CENTERED, SDL_WINDOWPOS_CENTERED,
                Cint(width), Cint(height),
                SDL_WINDOW_SHOWN | SDL_WINDOW_RESIZABLE | SDL_WINDOW_ALLOW_HIGHDPI)
    win == C_NULL && error("SDL_CreateWindow failed")

    rflags = vsync ? (SDL_RENDERER_ACCELERATED | SDL_RENDERER_PRESENTVSYNC) : SDL_RENDERER_ACCELERATED
    ren = ccall((:SDL_CreateRenderer, LIBSDL2), Ptr{Cvoid}, (Ptr{Cvoid}, Cint, UInt32), win, Cint(-1), rflags)
    if ren == C_NULL
        # Fallback to software SDL renderer if no GPU acceleration
        ren = ccall((:SDL_CreateRenderer, LIBSDL2), Ptr{Cvoid}, (Ptr{Cvoid}, Cint, UInt32), win, Cint(-1), UInt32(0))
    end
    ren == C_NULL && error("SDL_CreateRenderer failed")

    tex = ccall((:SDL_CreateTexture, LIBSDL2), Ptr{Cvoid},
                (Ptr{Cvoid}, UInt32, Cint, Cint, Cint),
                ren, SDL_PIXELFORMAT_ARGB8888, SDL_TEXTUREACCESS_STREAMING, Cint(width), Cint(height))
    tex == C_NULL && error("SDL_CreateTexture failed")
    sdl_start_text_input!()
    dpi = _sdl_query_dpi_scale(ren, Int32(width))

    return SDLWindow(win, ren, tex, Int32(width), Int32(height), dpi, zeros(UInt8, 64))
end

"""
    sdl_resize_texture!(sw::SDLWindow, width::Int32, height::Int32)

Recreate `sw.texture` at `(width, height)` after a window resize.
"""
function sdl_resize_texture!(sw::SDLWindow, width::Int32, height::Int32)::Nothing
    w = max(width, Int32(1))
    h = max(height, Int32(1))
    if sw.texture != C_NULL
        ccall((:SDL_DestroyTexture, LIBSDL2), Cvoid, (Ptr{Cvoid},), sw.texture)
    end
    sw.texture = ccall((:SDL_CreateTexture, LIBSDL2), Ptr{Cvoid},
                       (Ptr{Cvoid}, UInt32, Cint, Cint, Cint),
                       sw.renderer, SDL_PIXELFORMAT_ARGB8888, SDL_TEXTUREACCESS_STREAMING, Cint(w), Cint(h))
    sw.width = w
    sw.height = h
    sw.dpi_scale = _sdl_query_dpi_scale(sw.renderer, w)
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
        ccall((:SDL_UpdateTexture, LIBSDL2), Cint,
              (Ptr{Cvoid}, Ptr{Cvoid}, Ptr{UInt32}, Cint),
              sw.texture, C_NULL, pointer(pixels), pitch)
    end
    ccall((:SDL_RenderCopy, LIBSDL2), Cint,
          (Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}),
          sw.renderer, sw.texture, C_NULL, C_NULL)
    ccall((:SDL_RenderPresent, LIBSDL2), Cvoid, (Ptr{Cvoid},), sw.renderer)
    return nothing
end

"""
    sdl_destroy!(sw::SDLWindow)

Release the SDL2 texture, renderer, and window owned by `sw`.
"""
function sdl_destroy!(sw::SDLWindow)::Nothing
    if sw.texture != C_NULL
        ccall((:SDL_DestroyTexture, LIBSDL2), Cvoid, (Ptr{Cvoid},), sw.texture)
        sw.texture = C_NULL
    end
    if sw.renderer != C_NULL
        ccall((:SDL_DestroyRenderer, LIBSDL2), Cvoid, (Ptr{Cvoid},), sw.renderer)
        sw.renderer = C_NULL
    end
    if sw.window != C_NULL
        ccall((:SDL_DestroyWindow, LIBSDL2), Cvoid, (Ptr{Cvoid},), sw.window)
        sw.window = C_NULL
    end
    ccall((:SDL_Quit, LIBSDL2), Cvoid, ())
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
        ptr = ccall((:SDL_CreateSystemCursor, LIBSDL2), Ptr{Cvoid}, (Cint,), _sdl_sys_cursor_id(kind))
        @inbounds cc.ptrs[idx] = ptr
    end
    ptr != C_NULL && ccall((:SDL_SetCursor, LIBSDL2), Cvoid, (Ptr{Cvoid},), ptr)
    cc.current = kind
    return nothing
end

function sdl_destroy_cursors!(cc::SDLCursorCache)::Nothing
    @inbounds for i in 1:length(cc.ptrs)
        if cc.ptrs[i] != C_NULL
            ccall((:SDL_FreeCursor, LIBSDL2), Cvoid, (Ptr{Cvoid},), cc.ptrs[i])
            cc.ptrs[i] = C_NULL
        end
    end
    cc.current = CURSOR_ARROW
    return nothing
end

"""
    sdl_set_window_icon!(win::Ptr{Cvoid}, tex::Texture2D) -> Bool

Apply an ARGB8888 [`Texture2D`](@ref) as the OS window icon via `SDL_SetWindowIcon`.
Returns `false` safely if `win == C_NULL` or surface creation fails.
"""
function sdl_set_window_icon!(win::Ptr{Cvoid}, tex::Texture2D)::Bool
    (win == C_NULL || tex.width <= Int32(0) || tex.height <= Int32(0)) && return false
    surf = GC.@preserve tex ccall(
        (:SDL_CreateRGBSurfaceFrom, LIBSDL2), Ptr{Cvoid},
        (Ptr{UInt32}, Cint, Cint, Cint, Cint, UInt32, UInt32, UInt32, UInt32),
        pointer(tex.pixels), Cint(tex.width), Cint(tex.height), Cint(32), Cint(tex.width * 4),
        UInt32(0x00ff0000), UInt32(0x0000ff00), UInt32(0x000000ff), UInt32(0xff000000)
    )
    surf == C_NULL && return false
    ccall((:SDL_SetWindowIcon, LIBSDL2), Cvoid, (Ptr{Cvoid}, Ptr{Cvoid}), win, surf)
    ccall((:SDL_FreeSurface, LIBSDL2), Cvoid, (Ptr{Cvoid},), surf)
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
    rc = ccall((:SDL_ShowSimpleMessageBox, LIBSDL2), Cint,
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
    sdl_key_down(scancode::Int32) -> Bool

Query SDL2's live keyboard state (`SDL_GetKeyboardState`) for `scancode` (`0 B` allocation).
Returns `false` safely when `scancode` is out of range or SDL video is uninitialized.
"""
function sdl_key_down(scancode::Int32)::Bool
    (scancode < Int32(0) || scancode >= Int32(512)) && return false
    nref = Ref{Cint}(0)
    ptr = ccall((:SDL_GetKeyboardState, LIBSDL2), Ptr{UInt8}, (Ref{Cint},), nref)
    (ptr == C_NULL || Int(scancode) >= Int(nref[])) && return false
    return unsafe_load(ptr, Int(scancode) + 1) != UInt8(0)
end
