# Unified SDL2 Event Decoder & Clipboard Bridge.
# Shared by both SDLWindow (CPU / Tiled CPU) and GLBackend (OpenGL 3.3 Core).
# Linux x86_64 SDL2 2.x offsets verified against <SDL2/SDL_events.h>.

const SDL_TEXTEDITING     = UInt32(0x302)
const SDL_TEXTINPUT       = UInt32(0x303)
const SDL_TEXTEDITING_EXT = UInt32(0x305)
const SDL_MOUSEWHEEL      = UInt32(0x403)
const SDL_DROPFILE   = UInt32(0x1000)
const SDL_MOUSEWHEEL_FLIPPED = UInt32(1)
const SDL_BUTTON_LEFT  = UInt8(1)
const SDL_BUTTON_RIGHT = UInt8(3)
const SDL_WINDOWEVENT_SHOWN        = UInt8(1)
const SDL_WINDOWEVENT_HIDDEN       = UInt8(2)
const SDL_WINDOWEVENT_EXPOSED      = UInt8(3)
const SDL_WINDOWEVENT_MINIMIZED    = UInt8(7)
const SDL_WINDOWEVENT_RESTORED     = UInt8(9)
const SDL_WINDOWEVENT_FOCUS_GAINED = UInt8(12)
const SDL_WINDOWEVENT_FOCUS_LOST   = UInt8(13)
const SDL_WINDOWEVENT_CLOSE        = UInt8(14)

"""
    sdl_start_text_input!()

Enable SDL2 UTF-8 text input events (`SDL_StartTextInput`).
"""
@inline function sdl_start_text_input!()::Nothing
    @_sdl_ccall(:SDL_StartTextInput, Cvoid, ())
    return nothing
end

"""
    sdl_set_text_input_rect!(x::Int32, y::Int32, w::Int32, h::Int32)

Notify SDL2 of the active text input caret rectangle (`SDL_SetTextInputRect`) in
window/logical pixels so the OS IME candidate window is positioned near the caret (`0 B`).
"""
@inline function sdl_set_text_input_rect!(x::Int32, y::Int32, w::Int32, h::Int32)::Nothing
    rect = (Cint(x), Cint(y), Cint(w), Cint(h))
    @_sdl_ccall(:SDL_SetTextInputRect, Cvoid, (Ref{NTuple{4, Cint}},), rect)
    return nothing
end

function _decode_key_event!(ptr::Ptr{UInt8}, ev_type::UInt32, input::InputState)::Nothing
    sym = unsafe_load(Ptr{Int32}(ptr + 20))
    mod = unsafe_load(Ptr{UInt16}(ptr + 24))
    if ev_type == SDL_KEYDOWN
        # SDL_KeyboardEvent.repeat is set on auto-repeat while holding F9.
        sym == KEY_F9 && (mod & 0x0fc3) == 0 && unsafe_load(ptr + 13) != 0 && return nothing
        input.key_mod = mod
        input.last_key = sym
        if sym == KEY_ESCAPE && input.text_len == Int32(0)
            # Note: callers/widgets can inspect last_key; keep Esc quit when not handled
            input.quit = true
        end
    elseif input.last_key == Int32(0)
        input.key_mod = mod
    end
    return nothing
end

function _decode_mouse_event!(ptr::Ptr{UInt8}, ev_type::UInt32, input::InputState)::Nothing
    if ev_type == SDL_MOUSEMOTION
        input.mouse_x = Float32(unsafe_load(Ptr{Int32}(ptr + 20)))
        input.mouse_y = Float32(unsafe_load(Ptr{Int32}(ptr + 24)))
    elseif ev_type == SDL_MOUSEBUTTONDOWN
        btn = unsafe_load(Ptr{UInt8}(ptr + 16))
        clicks = unsafe_load(Ptr{UInt8}(ptr + 18))
        input.mouse_x = Float32(unsafe_load(Ptr{Int32}(ptr + 20)))
        input.mouse_y = Float32(unsafe_load(Ptr{Int32}(ptr + 24)))
        if btn == SDL_BUTTON_LEFT
            input.mouse_down = true
            input.mouse_clicked = true
            clicks >= UInt8(2) && (input.mouse_double_clicked = true)
            clicks >= UInt8(3) && (input.mouse_triple_clicked = true)
        elseif btn == SDL_BUTTON_RIGHT
            input.mouse_right_down = true
            input.mouse_right_clicked = true
        end
    elseif ev_type == SDL_MOUSEBUTTONUP
        btn = unsafe_load(Ptr{UInt8}(ptr + 16))
        if btn == SDL_BUTTON_LEFT
            input.mouse_down = false
        elseif btn == SDL_BUTTON_RIGHT
            input.mouse_right_down = false
        end
    end
    return nothing
end

function _decode_wheel_event!(ptr::Ptr{UInt8}, input::InputState)::Nothing
    wx = Float32(unsafe_load(Ptr{Int32}(ptr + 16)))
    wy = Float32(unsafe_load(Ptr{Int32}(ptr + 20)))
    dir = unsafe_load(Ptr{UInt32}(ptr + 24))
    if dir == SDL_MOUSEWHEEL_FLIPPED
        wx = -wx
        wy = -wy
    end
    input.wheel_x += wx
    input.wheel_y += wy
    return nothing
end

function _decode_text_event!(ptr::Ptr{UInt8}, input::InputState)::Nothing
    text_ptr = ptr + 12
    n = 0
    while n < 32
        b = unsafe_load(text_ptr + n)
        b == UInt8(0) && break
        n += 1
    end
    n <= 0 && return nothing
    need = Int(input.text_len) + n
    if need > length(input.text_buf)
        resize!(input.text_buf, max(need, length(input.text_buf) * 2))
    end
    off = Int(input.text_len)
    @inbounds for i in 1:n
        input.text_buf[off + i] = unsafe_load(text_ptr + (i - 1))
    end
    input.text_len = Int32(need)
    input.text_edit_updated = false
    input.text_edit_len = Int32(0)
    input.text_edit_cursor = Int32(0)
    input.text_edit_sel_len = Int32(0)
    return nothing
end

function _cp_index_to_utf8_byte(buf::Vector{UInt8}, len::Int, cp_idx::Int32)::Int32
    cp_idx <= Int32(0) && return Int32(0)
    cnt = Int32(0)
    i = 1
    @inbounds while i <= len && cnt < cp_idx
        b = buf[i]
        step = b < 0x80 ? 1 : (b < 0xe0 ? 2 : (b < 0xf0 ? 3 : 4))
        i += min(step, len - i + 1)
        cnt += Int32(1)
    end
    return Int32(i - 1)
end

function _decode_text_edit_ptr!(tptr::Ptr{UInt8}, max_scan::Int, start_cp::Int32, sel_cp::Int32, input::InputState)::Nothing
    cap = length(input.text_edit_buf)
    n = 0
    while n < max_scan
        b = unsafe_load(tptr + n)
        b == UInt8(0) && break
        n += 1
    end
    copy_n = min(n, cap)
    if n > cap
        while copy_n > 0 && (unsafe_load(tptr + copy_n) & 0xc0) == 0x80
            copy_n -= 1
        end
    end
    @inbounds for i in 1:copy_n
        input.text_edit_buf[i] = unsafe_load(tptr + (i - 1))
    end
    c = _cp_index_to_utf8_byte(input.text_edit_buf, copy_n, start_cp)
    e = _cp_index_to_utf8_byte(input.text_edit_buf, copy_n, start_cp + max(sel_cp, Int32(0)))
    input.text_edit_len = Int32(copy_n)
    input.text_edit_cursor = c
    input.text_edit_sel_len = max(e - c, Int32(0))
    input.text_edit_updated = true
    return nothing
end

function _decode_text_edit_event!(ptr::Ptr{UInt8}, input::InputState)::Nothing
    text_ptr = ptr + 12
    start_cp = unsafe_load(Ptr{Int32}(ptr + 44))
    sel_cp = unsafe_load(Ptr{Int32}(ptr + 48))
    return _decode_text_edit_ptr!(text_ptr, 32, start_cp, sel_cp, input)
end

function _decode_text_edit_ext_event!(ptr::Ptr{UInt8}, input::InputState, free_drop::Bool)::Nothing
    text_off = sizeof(Ptr{Cvoid}) == 8 ? 16 : 12
    tptr = unsafe_load(Ptr{Ptr{UInt8}}(ptr + text_off))
    tptr == C_NULL && return nothing
    start_cp = unsafe_load(Ptr{Int32}(ptr + text_off + sizeof(Ptr{Cvoid})))
    sel_cp = unsafe_load(Ptr{Int32}(ptr + text_off + sizeof(Ptr{Cvoid}) + 4))
    _decode_text_edit_ptr!(tptr, length(input.text_edit_buf) + 4, start_cp, sel_cp, input)
    if free_drop
        @_sdl_ccall(:SDL_free, Cvoid, (Ptr{Cvoid},), tptr)
    end
    return nothing
end

function _decode_window_event!(ptr::Ptr{UInt8}, input::InputState)::Nothing
    wev = unsafe_load(Ptr{UInt8}(ptr + 12))
    if wev == SDL_WINDOWEVENT_RESIZED || wev == SDL_WINDOWEVENT_SIZE_CHANGED
        w = unsafe_load(Ptr{Int32}(ptr + 16))
        h = unsafe_load(Ptr{Int32}(ptr + 20))
        if w > Int32(0) && h > Int32(0)
            input.resized = true
            input.new_width = w
            input.new_height = h
        end
    elseif wev == SDL_WINDOWEVENT_MOVED || wev == SDL_WINDOWEVENT_DISPLAY_CHANGED
        input.display_changed = true
    elseif wev == SDL_WINDOWEVENT_SHOWN
        _input_set_window_hidden!(input, false)
    elseif wev == SDL_WINDOWEVENT_HIDDEN
        _input_set_window_hidden!(input, true)
    elseif wev == SDL_WINDOWEVENT_EXPOSED
        _input_set_window_hidden!(input, false)
        _input_set_window_minimized!(input, false)
    elseif wev == SDL_WINDOWEVENT_MINIMIZED
        _input_set_window_minimized!(input, true)
    elseif wev == SDL_WINDOWEVENT_RESTORED
        _input_set_window_minimized!(input, false)
    elseif wev == SDL_WINDOWEVENT_CLOSE
        input.close_requested = true
    elseif wev == SDL_WINDOWEVENT_FOCUS_GAINED
        input.window_focused = true
    elseif wev == SDL_WINDOWEVENT_FOCUS_LOST
        input.window_focused = false
    end
    return nothing
end

"""
    sdl_event_window_id(event_buf::Vector{UInt8}) -> UInt32

Extract the SDL2 `windowID` field from a raw 56-byte SDL event buffer (`0 B` allocation).
"""
function sdl_event_window_id(event_buf::Vector{UInt8})::UInt32
    length(event_buf) < 20 && return UInt32(0)
    GC.@preserve event_buf begin
        ptr = pointer(event_buf)
        ev_type = unsafe_load(Ptr{UInt32}(ptr))
        if ev_type == SDL_WINDOWEVENT || ev_type == SDL_KEYDOWN || ev_type == SDL_KEYUP ||
           ev_type == SDL_TEXTEDITING || ev_type == SDL_TEXTINPUT || ev_type == SDL_TEXTEDITING_EXT ||
           ev_type == SDL_MOUSEMOTION || ev_type == SDL_MOUSEBUTTONDOWN || ev_type == SDL_MOUSEBUTTONUP || ev_type == SDL_MOUSEWHEEL
            return unsafe_load(Ptr{UInt32}(ptr + 8))
        elseif ev_type == SDL_DROPFILE
            return unsafe_load(Ptr{UInt32}(ptr + 16))
        end
    end
    return UInt32(0)
end

function _decode_drop_event!(ptr::Ptr{UInt8}, input::InputState, free_drop::Bool)::Nothing
    fpath = unsafe_load(Ptr{Ptr{UInt8}}(ptr + 8))
    fpath == C_NULL && return nothing
    n = 0
    while unsafe_load(fpath + n) != UInt8(0)
        n += 1
    end
    if n > length(input.dropped_path_buf)
        resize!(input.dropped_path_buf, max(n, length(input.dropped_path_buf) * 2))
    end
    @inbounds for i in 1:n
        input.dropped_path_buf[i] = unsafe_load(fpath + (i - 1))
    end
    input.dropped_len = Int32(n)
    if free_drop
        @_sdl_ccall(:SDL_free, Cvoid, (Ptr{Cvoid},), fpath)
    end
    return nothing
end

"""
    decode_sdl_event!(event_buf::Vector{UInt8}, input::InputState; free_drop = false)

Decode a single 56-byte raw SDL2 event in `event_buf` into `input` (`0 B` allocation).
"""
function decode_sdl_event!(event_buf::Vector{UInt8}, input::InputState; free_drop::Bool = false)::Nothing
    GC.@preserve event_buf begin
        ptr = pointer(event_buf)
        ev_type = unsafe_load(Ptr{UInt32}(ptr))
        if ev_type == SDL_QUIT
            input.quit = true
        elseif ev_type == SDL_KEYDOWN || ev_type == SDL_KEYUP
            _decode_key_event!(ptr, ev_type, input)
        elseif ev_type == SDL_MOUSEMOTION || ev_type == SDL_MOUSEBUTTONDOWN || ev_type == SDL_MOUSEBUTTONUP
            _decode_mouse_event!(ptr, ev_type, input)
        elseif ev_type == SDL_MOUSEWHEEL
            _decode_wheel_event!(ptr, input)
        elseif ev_type == SDL_TEXTEDITING
            _decode_text_edit_event!(ptr, input)
        elseif ev_type == SDL_TEXTINPUT
            _decode_text_event!(ptr, input)
        elseif ev_type == SDL_TEXTEDITING_EXT
            _decode_text_edit_ext_event!(ptr, input, free_drop)
        elseif ev_type == SDL_WINDOWEVENT
            _decode_window_event!(ptr, input)
        elseif ev_type == SDL_DROPFILE
            _decode_drop_event!(ptr, input, free_drop)
        end
    end
    return nothing
end

function _sdl_push_clipboard!(input::InputState)::Nothing
    n = Int(input.clipboard_len)
    need = n + 1
    tmp = Vector{UInt8}(undef, need)
    @inbounds for i in 1:n
        tmp[i] = input.clipboard_buf[i]
    end
    @inbounds tmp[need] = UInt8(0)
    GC.@preserve tmp begin
        @_sdl_ccall(:SDL_SetClipboardText, Cint, (Ptr{UInt8},), pointer(tmp))
    end
    input.clipboard_dirty = false
    return nothing
end

function _sdl_pull_clipboard!(input::InputState)::Nothing
    cptr = @_sdl_ccall(:SDL_GetClipboardText, Ptr{UInt8}, ())
    cptr == C_NULL && return nothing
    n = 0
    while unsafe_load(cptr + n) != UInt8(0)
        n += 1
    end
    if n > length(input.clipboard_buf)
        resize!(input.clipboard_buf, max(n, length(input.clipboard_buf) * 2))
    end
    @inbounds for i in 1:n
        input.clipboard_buf[i] = unsafe_load(cptr + (i - 1))
    end
    input.clipboard_len = Int32(n)
    @_sdl_ccall(:SDL_free, Cvoid, (Ptr{Cvoid},), cptr)
    return nothing
end

"""
    sdl_wait_or_poll_events_into!(event_buf::Vector{UInt8}, input::InputState, timeout_ms::Int32) -> Bool

Wait up to `timeout_ms` for an SDL2 event, then drain all pending events into `input` (`0 B` allocation).
"""
function sdl_wait_or_poll_events_into!(event_buf::Vector{UInt8}, input::InputState, timeout_ms::Int32)::Bool
    if input.clipboard_dirty
        _sdl_push_clipboard!(input)
    end
    reset_frame_input!(input)
    _platform_reap_pending!()
    got_event = false
    GC.@preserve event_buf begin
        ptr = pointer(event_buf)
        if timeout_ms > Int32(0)
            if @_sdl_ccall(:SDL_WaitEventTimeout, Cint, (Ptr{UInt8}, Cint), ptr, Cint(timeout_ms)) != Cint(0)
                decode_sdl_event!(event_buf, input; free_drop = true)
                got_event = true
            end
        end
        while @_sdl_ccall(:SDL_PollEvent, Cint, (Ptr{UInt8},), ptr) != Cint(0)
            decode_sdl_event!(event_buf, input; free_drop = true)
            got_event = true
        end
    end
    if input.last_key == KEY_V && (input.key_mod & MOD_CTRL) != UInt16(0)
        _sdl_pull_clipboard!(input)
    end
    return got_event
end

"""
    sdl_poll_events_into!(event_buf::Vector{UInt8}, input::InputState)

Poll all pending SDL2 events into `input` without blocking (`0 B` allocation).
"""
@inline function sdl_poll_events_into!(event_buf::Vector{UInt8}, input::InputState)::Nothing
    sdl_wait_or_poll_events_into!(event_buf, input, Int32(0))
    return nothing
end

# ---------------------------------------------------------------------------
# Trim-Safe Cross-Platform Native File/Folder Picker + Directory Scanner
# ---------------------------------------------------------------------------

@inline _shell_quote(s::String)::String = _platform_shell_quote(s)

function _popen_read_line(cmd::String)::String
    isempty(cmd) && return ""
    fp = Sys.iswindows() ?
         ccall(:_popen, Ptr{Cvoid}, (Cstring, Cstring), cmd, "rb") :
         ccall(:popen, Ptr{Cvoid}, (Cstring, Cstring), cmd, "r")
    fp == C_NULL && return ""
    buf = Vector{UInt8}(undef, 4096)
    n = Int(GC.@preserve buf ccall(:fread, Csize_t, (Ptr{UInt8}, Csize_t, Csize_t, Ptr{Cvoid}),
                                    pointer(buf), Csize_t(1), Csize_t(4096), fp))
    if Sys.iswindows()
        ccall(:_pclose, Cint, (Ptr{Cvoid},), fp)
    else
        ccall(:pclose, Cint, (Ptr{Cvoid},), fp)
    end
    while n > 0 && (@inbounds (buf[n] == UInt8('\n') || buf[n] == UInt8('\r')))
        n -= 1
    end
    n <= 0 && return ""
    resize!(buf, n)
    return String(buf)
end

function _win_file_dialog_filter(filter_ext::String)::String
    isempty(filter_ext) && return "All Files|*.*"
    return "*." * filter_ext * "|*." * filter_ext * "|All Files|*.*"
end

function _win_run_ps_with_dialog_env(cmd::String, title::String, start_dir::String,
                                      filter_str::String, default_name::String)::String
    ex_t, old_t = _platform_win_get_env("STRATA_DIALOG_TITLE")
    ex_d, old_d = _platform_win_get_env("STRATA_DIALOG_DIR")
    ex_f, old_f = _platform_win_get_env("STRATA_DIALOG_FILTER")
    ex_n, old_n = _platform_win_get_env("STRATA_DIALOG_NAME")
    try
        _platform_win_set_env("STRATA_DIALOG_TITLE", title)
        _platform_win_set_env("STRATA_DIALOG_DIR", start_dir)
        _platform_win_set_env("STRATA_DIALOG_FILTER", filter_str)
        _platform_win_set_env("STRATA_DIALOG_NAME", default_name)
        return _popen_read_line(cmd)
    finally
        _platform_win_restore_env("STRATA_DIALOG_TITLE", ex_t, old_t)
        _platform_win_restore_env("STRATA_DIALOG_DIR", ex_d, old_d)
        _platform_win_restore_env("STRATA_DIALOG_FILTER", ex_f, old_f)
        _platform_win_restore_env("STRATA_DIALOG_NAME", ex_n, old_n)
    end
end

function _build_file_picker_cmd(title::String, start_dir::String, filter_ext::String, folder::Bool;
                                save::Bool = false, default_name::String = "")::String
    mode = folder ? UInt8(0x02) : (save ? UInt8(0x01) : UInt8(0x00))
    return platform_build_file_dialog_cmd(platform_os_symbol(), title, start_dir, filter_ext, mode; default_name = default_name)
end

function _run_native_file_dialog(title::String, start_dir::String, filter_ext::String, folder::Bool;
                                 save::Bool = false, default_name::String = "")::String
    cmd = _build_file_picker_cmd(title, start_dir, filter_ext, folder; save = save, default_name = default_name)
    if Sys.iswindows()
        return _win_run_ps_with_dialog_env(cmd, title, start_dir, _win_file_dialog_filter(filter_ext), default_name)
    end
    return _popen_read_line(cmd)
end

"""
    native_open_file(; title = "Open File", start_dir = "", filter_ext = "") -> String

Invoke the OS native file-open dialog (via `zenity`/`osascript`/PowerShell) and return the chosen path, or `""` if cancelled.
"""
function native_open_file(; title::String = "Open File", start_dir::String = "", filter_ext::String = "")::String
    return _run_native_file_dialog(title, start_dir, filter_ext, false)
end

"""
    native_save_file(; title = "Save File", start_dir = "", filter_ext = "", default_name = "") -> String

Invoke the OS native file-save dialog and return the chosen path, or `""` if cancelled.
"""
function native_save_file(; title::String = "Save File", start_dir::String = "", filter_ext::String = "", default_name::String = "")::String
    return _run_native_file_dialog(title, start_dir, filter_ext, false; save = true, default_name = default_name)
end

"""
    native_open_folder(; title = "Select Folder", start_dir = "") -> String

Invoke the OS native folder-picker dialog and return the chosen directory path, or `""` if cancelled.
"""
function native_open_folder(; title::String = "Select Folder", start_dir::String = "")::String
    return _run_native_file_dialog(title, start_dir, "", true)
end

"""
    file_dialog_scan_dir!(st::FileDialogState) -> Int32

Read directory entries from `st.dir_buf` into `st` and return the number of entries loaded.
"""
function file_dialog_scan_dir!(st::FileDialogState)::Int32
    dir = text_buffer_string(st.dir_buf)
    isempty(dir) && (dir = ".")
    entries = FileEntry[]
    try
        names = readdir(dir)
        sort!(names)
        for nm in names
            full = _fd_join_path(dir, nm)
            is_d = isdir(full)
            sz = is_d ? Int64(0) : Int64(filesize(full))
            push!(entries, FileEntry(nm, is_d, sz))
        end
    catch
        empty!(entries)
    end
    file_dialog_set_entries!(st, entries)
    return st.entry_count
end
