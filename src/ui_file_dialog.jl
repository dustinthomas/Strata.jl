# Pure-Core Modal File / Folder Dialog (`ui_file_dialog!`).
# Zero I/O, zero ccall, zero Framebuffer — 0 B/frame steady state & --trim=safe.

@enum FileDialogMode::UInt8 begin
    FILE_DIALOG_OPEN   = 0x00
    FILE_DIALOG_SAVE   = 0x01
    FILE_DIALOG_FOLDER = 0x02
end
"""
    FileDialogMode
    FILE_DIALOG_OPEN
    FILE_DIALOG_SAVE
    FILE_DIALOG_FOLDER

Selection mode (`UInt8` enum) for [`FileDialogState`](@ref) and [`ui_file_dialog!`](@ref).
"""
FileDialogMode, FILE_DIALOG_OPEN, FILE_DIALOG_SAVE, FILE_DIALOG_FOLDER

"""
    FileEntry(name::String, is_dir::Bool, size_bytes::Int64)

Directory entry record populated by [`file_dialog_scan_dir!`](@ref) or [`file_dialog_set_entries!`](@ref).

# Stable fields

`name`, `is_dir`, and `size_bytes` are the supported surface.

# Do not read or construct positionally

Construct with `FileEntry(name, is_dir, size_bytes)`.
"""
struct FileEntry
    name::String
    is_dir::Bool
    size_bytes::Int64
end

"""
    FileDialogState(; capacity::Int = 256)

Retained state for the modal [`ui_file_dialog!`](@ref) widget.

# Stable fields

`is_open`, `mode`, `accepted`, and `result_path` are the supported reads. Drive the dialog with [`open_file_dialog!`](@ref), [`close_file_dialog!`](@ref), and [`ui_file_dialog!`](@ref).

# Do not read or construct positionally

Path buffers and the entry cache are dialog scratch. Do not build a `FileDialogState` by field position.
"""
mutable struct FileDialogState
    is_open::Bool
    mode::FileDialogMode
    title::String
    dir_buf::TextBuffer
    filename_buf::TextBuffer
    filter_ext::String
    entries::Vector{FileEntry}
    entry_count::Int32
    filtered_idx::Vector{Int32}
    filtered_count::Int32
    selected_idx::Int32
    scroll_y::Float32
    needs_scan::Bool
    result_path::String
    accepted::Bool
end

function FileDialogState(; capacity::Int = 256)
    entries = Vector{FileEntry}(undef, capacity)
    @inbounds for i in 1:capacity
        entries[i] = FileEntry("", false, Int64(0))
    end
    return FileDialogState(
        false, FILE_DIALOG_OPEN, "Open File",
        TextBuffer("."; capacity = 512),
        TextBuffer(""; capacity = 256),
        "", entries, Int32(0), zeros(Int32, capacity), Int32(0),
        Int32(0), 0.0f0, false, "", false
    )
end

function _fd_set_text!(tb::TextBuffer, s::String)::Nothing
    n = min(ncodeunits(s), length(tb.bytes))
    # Do not split a UTF-8 code point at the fixed buffer boundary.
    if n < ncodeunits(s)
        n = thisind(s, n + 1) - 1
    end
    @inbounds for i in 1:n
        tb.bytes[i] = codeunit(s, i)
    end
    tb.len = Int32(n)
    tb.cursor = Int32(n)
    tb.sel_anchor = Int32(-1)
    edit_history_clear!(tb.history)
    return nothing
end

"""
    open_file_dialog!(st::FileDialogState; mode = FILE_DIALOG_OPEN, title = "Open File", start_dir = ".", default_name = "", filter_ext = "")

Open [`FileDialogState`](@ref) `st` in `mode` starting at `start_dir`.
"""
function open_file_dialog!(st::FileDialogState;
                           mode::FileDialogMode = FILE_DIALOG_OPEN,
                           title::String = "Open File",
                           start_dir::String = ".",
                           filter_ext::String = "",
                           default_name::String = "")::Nothing
    st.is_open = true
    st.mode = mode
    st.title = title
    _fd_set_text!(st.dir_buf, isempty(start_dir) ? "." : start_dir)
    _fd_set_text!(st.filename_buf, default_name)
    st.filter_ext = filter_ext
    st.selected_idx = Int32(0)
    st.scroll_y = 0.0f0
    st.needs_scan = true
    st.result_path = ""
    st.accepted = false
    return nothing
end

"""
    close_file_dialog!(st::FileDialogState)

Close [`FileDialogState`](@ref) `st` without accepting a selection (`0 B` allocation).
"""
@inline function close_file_dialog!(st::FileDialogState)::Nothing
    st.is_open = false
    st.needs_scan = false
    return nothing
end

function _fd_rebuild_filter!(st::FileDialogState)::Nothing
    cnt = Int32(0)
    n = Int(st.entry_count)
    if n > length(st.filtered_idx)
        resize!(st.filtered_idx, max(n, length(st.filtered_idx) * 2))
    end
    @inbounds for i in 1:n
        if _fd_matches_filter(st.entries[i], st.filter_ext)
            cnt += Int32(1)
            st.filtered_idx[cnt] = Int32(i)
        end
    end
    st.filtered_count = cnt
    return nothing
end

"""
    file_dialog_set_entries!(st::FileDialogState, entries::Vector{FileEntry})

Populate `st` with directory entries (useful for testing or custom virtual filesystems) and rebuild the filter.
"""
function file_dialog_set_entries!(st::FileDialogState, entries::Vector{FileEntry})::Nothing
    n = length(entries)
    if n > length(st.entries)
        old_n = length(st.entries)
        resize!(st.entries, max(n, old_n * 2))
        resize!(st.filtered_idx, length(st.entries))
        @inbounds for i in (old_n + 1):length(st.entries)
            st.entries[i] = FileEntry("", false, Int64(0))
        end
    end
    @inbounds for i in 1:n
        st.entries[i] = entries[i]
    end
    st.entry_count = Int32(n)
    st.selected_idx = Int32(0)
    st.needs_scan = false
    _fd_rebuild_filter!(st)
    return nothing
end

function _fd_join_path(dir::String, name::String)::String
    isempty(dir) && return name
    isempty(name) && return dir
    last_b = codeunit(dir, ncodeunits(dir))
    if last_b == UInt8('/') || last_b == UInt8('\\')
        return dir * name
    end
    return dir * "/" * name
end

@inline function _fd_is_ascii_letter(b::UInt8)::Bool
    return (b >= UInt8('A') && b <= UInt8('Z')) || (b >= UInt8('a') && b <= UInt8('z'))
end

@inline function _fd_is_win_drive(dir::String, n::Int)::Bool
    Sys.iswindows() || return false
    return n >= 2 && _fd_is_ascii_letter(@inbounds codeunit(dir, 1)) && @inbounds(codeunit(dir, 2) == UInt8(':'))
end

function _fd_parent_dir(dir::String)::String
    isempty(dir) && return "."
    n = ncodeunits(dir)
    is_win_drive = _fd_is_win_drive(dir, n)
    min_n = is_win_drive ? 3 : 1
    while n > min_n && (@inbounds (codeunit(dir, n) == UInt8('/') || codeunit(dir, n) == UInt8('\\')))
        n -= 1
    end
    if is_win_drive && n <= 3
        n == 2 && return dir * "\\"
        return String(codeunits(dir)[1:3])
    end
    sep = 0
    @inbounds for i in n:-1:1
        b = codeunit(dir, i)
        if b == UInt8('/') || b == UInt8('\\')
            sep = i
            break
        end
    end
    sep == 0 && return "."
    sep == 1 && return "/"
    (is_win_drive && sep == 3) && return String(codeunits(dir)[1:3])
    return String(codeunits(dir)[1:(sep - 1)])
end

function _fd_matches_filter(e::FileEntry, ext::String)::Bool
    e.is_dir && return true
    isempty(ext) && return true
    ne = ncodeunits(e.name)
    nx = ncodeunits(ext)
    ne <= nx + 1 && return false
    @inbounds codeunit(e.name, ne - nx) == UInt8('.') || return false
    @inbounds for i in 1:nx
        b1 = codeunit(e.name, ne - nx + i)
        b2 = codeunit(ext, i)
        (b1 >= UInt8('A') && b1 <= UInt8('Z')) && (b1 += UInt8(32))
        (b2 >= UInt8('A') && b2 <= UInt8('Z')) && (b2 += UInt8(32))
        b1 != b2 && return false
    end
    return true
end

function _fd_accept!(st::FileDialogState)::Bool
    cur_dir = text_buffer_string(st.dir_buf)
    if st.mode == FILE_DIALOG_FOLDER
        if st.selected_idx >= Int32(1) && st.selected_idx <= st.entry_count
            e = @inbounds st.entries[st.selected_idx]
            st.result_path = e.is_dir ? _fd_join_path(cur_dir, e.name) : cur_dir
        else
            st.result_path = cur_dir
        end
        st.accepted = true
        st.is_open = false
        return true
    end
    fname = text_buffer_string(st.filename_buf)
    isempty(fname) && return false
    st.result_path = _fd_join_path(cur_dir, fname)
    st.accepted = true
    st.is_open = false
    return true
end

function _fd_render_entries!(ui::UIContext, st::FileDialogState)::Nothing
    th = ui.theme
    row_h = 26.0f0
    row_step = row_h + 2.0f0
    total = Int(st.filtered_count)
    scroll_id = widget_id("fd_scroll")
    begin_scroll!(ui, scroll_id; weight = 1.0f0, padding = Edges(4.0f0), gap = 2.0f0)
    vis = scroll_visible_range(ui, scroll_id, total, row_step)
    top_pad = Float32(max(first(vis) - 1, 0)) * row_step
    top_pad > 0.0f0 && ui_spacer!(ui; weight = 0.0f0, min_px = top_pad)
    for fi in vis
        i = Int(@inbounds st.filtered_idx[fi])
        e = @inbounds st.entries[i]
        sel = (Int32(i) == st.selected_idx)
        push_id!(ui, Int32(i))
        bg = sel ? th.accent : th.surface_alt
        if ui_button!(ui, widget_id("fd_row"), e.name; height = row_h, bg = bg,
                      bg_hover = sel ? th.accent_hover : th.surface,
                      border = sel ? th.border_focus : th.border)
            if e.is_dir
                _fd_set_text!(st.dir_buf, _fd_join_path(text_buffer_string(st.dir_buf), e.name))
                st.selected_idx = Int32(0)
                st.scroll_y = 0.0f0
                st.needs_scan = true
            else
                st.selected_idx = Int32(i)
                _fd_set_text!(st.filename_buf, e.name)
            end
        end
        pop_id!(ui)
    end
    rem_rows = max(total - last(vis), 0)
    bot_pad = Float32(rem_rows) * row_step
    bot_pad > 0.0f0 && ui_spacer!(ui; weight = 0.0f0, min_px = bot_pad)
    end_scroll!(ui)
    return nothing
end

"""
    ui_file_dialog!(ui::UIContext, id::WidgetID, st::FileDialogState; labels = DialogLabels(), width = 580f0, height = 420f0) -> Tuple{Bool, Bool}

Render the modal file or folder dialog. Return `(accepted, needs_scan)`.
Pass [`DialogLabels`](@ref) to localize actions and placeholders. The title
comes from [`open_file_dialog!`](@ref).
"""
function ui_file_dialog!(ui::UIContext, id::WidgetID, st::FileDialogState;
                         labels::DialogLabels = _DEFAULT_DIALOG_LABELS,
                         width::Float32 = 580.0f0, height::Float32 = 420.0f0)::Tuple{Bool, Bool}
    st.is_open || return (false, false)
    st.accepted = false
    should_close = begin_modal!(ui, id, st.title; width = width, height = height)
    begin_hstack!(ui; gap = 6.0f0, height = 34.0f0)
    if ui_button!(ui, widget_id("fd_up"), labels.up; min_w = 52.0f0, height = 32.0f0)
        _fd_set_text!(st.dir_buf, _fd_parent_dir(text_buffer_string(st.dir_buf)))
        st.selected_idx = Int32(0)
        st.scroll_y = 0.0f0
        st.needs_scan = true
    end
    if ui_text_input!(ui, widget_id("fd_dir"), st.dir_buf; placeholder = labels.directory, height = 32.0f0, weight = 1.0f0)
        st.needs_scan = true
    end
    end_container!(ui)

    _fd_render_entries!(ui, st)

    if st.mode != FILE_DIALOG_FOLDER
        ui_text_input!(ui, widget_id("fd_file"), st.filename_buf; placeholder = labels.filename, height = 34.0f0)
    end

    begin_hstack!(ui; gap = 8.0f0, height = 34.0f0)
    ui_spacer!(ui; weight = 1.0f0)
    if ui_button!(ui, widget_id("fd_cancel"), labels.cancel; min_w = 90.0f0, height = 32.0f0)
        close_file_dialog!(st)
    end
    ok_lbl = st.mode == FILE_DIALOG_SAVE ? labels.save : (st.mode == FILE_DIALOG_FOLDER ? labels.select : labels.open)
    if ui_button!(ui, widget_id("fd_ok"), ok_lbl; min_w = 90.0f0, height = 32.0f0)
        _fd_accept!(st)
    end
    end_container!(ui)

    end_modal!(ui)
    should_close && close_file_dialog!(st)
    !st.is_open && overlay_clear_modal_capture!(ui.overlays, _scoped_id(ui, id))
    return (st.accepted, st.needs_scan)
end
