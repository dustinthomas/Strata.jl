# Strata interactive demo & headless benchmark entrypoint.
# Supports 3 backends on the EXACT SAME DrawList:
#   --backend=cpu    (pure-Julia single-threaded SDF software rasterizer)
#   --backend=tiled  (pure-Julia tile-based software rasterizer; -t auto for multi-core)
#   --backend=gl     (OpenGL 3.3 Core GPU backend with 4x MSAA & fwidth SDF font shader)
#
# Works identically across:
#   1. Stock Julia:      julia --project=. examples/demo.jl [--backend=gl] [--scene=4]
#   2. Multi-threaded:   julia -t auto --project=. examples/demo.jl --backend=tiled
#   3. Sysimage:         julia --project=. -J build/strata_sysimage.so examples/demo.jl
#   4. Trimmed binary:   ./build/strata_demo [--backend=gl] [--scene=4]

using Strata
using Strata.Shm
using Strata: sdl_key_down, SDL_SCANCODE_A

# Trim-safe concrete stdout helpers (proper x86_64 varargs ABI)
@inline _cputs(s::String)::Nothing = (ccall(:puts, Cint, (Cstring,), s); nothing)
@inline _cprint_kv_i(k::String, v::Int64)::Nothing = (@ccall printf("%s%lld\n"::Cstring; k::Cstring, Clonglong(v)::Clonglong)::Cint; nothing)
@inline _cprint_kv_f(k::String, v::Float64)::Nothing = (@ccall printf("%s%.3f\n"::Cstring; k::Cstring, Cdouble(v)::Cdouble)::Cint; nothing)

function _parse_int_after(arg::String, prefix_len::Int, default_val::Int)::Int
    n = ncodeunits(arg)
    n <= prefix_len && return default_val
    val = 0
    @inbounds for i in (prefix_len + 1):n
        b = codeunit(arg, i)
        if b >= UInt8('0') && b <= UInt8('9')
            val = val * 10 + Int(b - UInt8('0'))
        else
            return default_val
        end
    end
    return val
end

function _startswith(s::String, prefix::String)::Bool
    ns = ncodeunits(s)
    np = ncodeunits(prefix)
    ns < np && return false
    @inbounds for i in 1:np
        codeunit(s, i) != codeunit(prefix, i) && return false
    end
    return true
end

function _substr_after(s::String, prefix_len::Int)::String
    n = ncodeunits(s)
    n <= prefix_len && return ""
    buf = Vector{UInt8}(undef, n - prefix_len)
    @inbounds for i in 1:(n - prefix_len)
        buf[i] = codeunit(s, prefix_len + i)
    end
    return String(buf)
end

function _insertion_sort!(a::Vector{Float64})::Nothing
    n = length(a)
    @inbounds for i in 2:n
        key = a[i]
        j = i - 1
        while j >= 1 && a[j] > key
            a[j + 1] = a[j]
            j -= 1
        end
        a[j + 1] = key
    end
    return nothing
end

function _load_default_atlas()::SDFFontAtlas
    fpath = default_system_font_path()
    mpath = default_system_mono_font_path()
    return ncodeunits(fpath) > 0 ? load_sdf_font(fpath; base_px = 40, atlas_size = 1536, mono_path = mpath) : empty_sdf_atlas()
end

function run_headless_cpu(width::Int, height::Int, scene::Int, stress_count::Int,
                          frames::Int, ppm_path::String, use_tiled::Bool)::Cint
    t_start = time_ns()
    atlas = _load_default_atlas()
    fb = Framebuffer(width, height)
    list = DrawList(max(stress_count * 2 + 2048, 8192))
    input = InputState()
    input.mouse_x = Float32(width) * 0.5f0
    input.mouse_y = Float32(height) * 0.5f0
    ctx = UIContext(atlas, input)
    work = TileWork(fb; ntiles = max(Threads.nthreads() * 2, 16))
    st = Strata.DemoState(width, height; scene = scene, stress_count = stress_count)

    # First frame (TTFF inside process)
    Strata.step_demo!(st, input, 0.016f0, Float32(width), Float32(height))
    if use_tiled
        Strata.render_demo_tiled!(fb, list, st, input, ctx, work)
    else
        Strata.render_demo!(fb, list, st, input, ctx)
    end
    t_first = time_ns()
    first_frame_ms = Float64(t_first - t_start) * 1e-6

    n_bench = max(frames, 1)
    times_ms = Vector{Float64}(undef, n_bench)
    max_alloc = Int64(0)
    @inbounds for i in 1:n_bench
        Strata.step_demo!(st, input, 0.016f0, Float32(width), Float32(height))
        t0 = time_ns()
        bytes = use_tiled ? (@allocated Strata.render_demo_tiled!(fb, list, st, input, ctx, work)) :
                            (@allocated Strata.render_demo!(fb, list, st, input, ctx))
        t1 = time_ns()
        dt_ms = Float64(t1 - t0) * 1e-6
        times_ms[i] = dt_ms
        if Int64(bytes) > max_alloc
            max_alloc = Int64(bytes)
        end
        Strata.record_frame_time!(st, Float32(dt_ms), 0.016f0, Int32(bytes))
    end

    if ncodeunits(ppm_path) > 0
        write_ppm(ppm_path, fb)
    end

    _insertion_sort!(times_ms)
    p50 = times_ms[max(1, div(n_bench, 2))]
    p99 = times_ms[max(1, min(n_bench, div(n_bench * 99 + 99, 100)))]
    pmax = times_ms[n_bench]

    _cprint_kv_i("scene=", Int64(scene))
    _cprint_kv_i("frames=", Int64(n_bench))
    _cprint_kv_i("threads=", Int64(Threads.nthreads()))
    _cprint_kv_i("commands_per_frame=", Int64(length(list)))
    _cprint_kv_f("in_process_first_frame_ms=", first_frame_ms)
    _cprint_kv_f("p50_ms=", p50)
    _cprint_kv_f("p99_ms=", p99)
    _cprint_kv_f("max_ms=", pmax)
    _cprint_kv_f("fps_p50=", p50 > 0.0 ? (1000.0 / p50) : 0.0)
    _cprint_kv_i("max_frame_alloc_bytes=", max_alloc)
    return Cint(0)
end

function run_headless_gl(width::Int, height::Int, scene::Int, stress_count::Int, frames::Int)::Cint
    t_start = time_ns()
    atlas = _load_default_atlas()
    list = DrawList(max(stress_count * 2 + 2048, 8192))
    input = InputState()
    input.mouse_x = Float32(width) * 0.5f0
    input.mouse_y = Float32(height) * 0.5f0
    ctx = UIContext(atlas, input)
    st = Strata.DemoState(width, height; scene = scene, stress_count = stress_count)

    gl = gl_create_backend("Strata GL Bench", width, height, atlas; vsync = false, hidden = true)

    # First frame warmup
    Strata.step_demo!(st, input, 0.016f0, Float32(width), Float32(height))
    Strata.build_demo_list!(list, st, input, ctx, Float32(width), Float32(height))
    execute!(gl, list)
    gl_finish!(gl)
    t_first = time_ns()
    first_frame_ms = Float64(t_first - t_start) * 1e-6

    n_bench = max(frames, 1)
    times_ms = Vector{Float64}(undef, n_bench)
    max_alloc = Int64(0)
    @inbounds for i in 1:n_bench
        Strata.step_demo!(st, input, 0.016f0, Float32(width), Float32(height))
        t0 = time_ns()
        b1 = @allocated Strata.build_demo_list!(list, st, input, ctx, Float32(width), Float32(height))
        b2 = @allocated execute!(gl, list)
        gl_finish!(gl)
        t1 = time_ns()
        dt_ms = Float64(t1 - t0) * 1e-6
        times_ms[i] = dt_ms
        tot_b = Int64(b1) + Int64(b2)
        if tot_b > max_alloc
            max_alloc = tot_b
        end
        Strata.record_frame_time!(st, Float32(dt_ms), 0.016f0, Int32(tot_b))
    end

    verts = Int64(gl.mesh.vcount)
    tris = Int64(div(gl.mesh.icount, Int32(3)))
    draws = Int64(gl.mesh.bcount)
    gl_destroy!(gl)

    _insertion_sort!(times_ms)
    p50 = times_ms[max(1, div(n_bench, 2))]
    p99 = times_ms[max(1, min(n_bench, div(n_bench * 99 + 99, 100)))]
    pmax = times_ms[n_bench]

    _cprint_kv_i("scene=", Int64(scene))
    _cprint_kv_i("frames=", Int64(n_bench))
    _cprint_kv_i("commands_per_frame=", Int64(length(list)))
    _cprint_kv_i("gpu_vertices=", verts)
    _cprint_kv_i("gpu_triangles=", tris)
    _cprint_kv_i("gpu_draw_calls=", draws)
    _cprint_kv_f("in_process_first_frame_ms=", first_frame_ms)
    _cprint_kv_f("p50_ms=", p50)
    _cprint_kv_f("p99_ms=", p99)
    _cprint_kv_f("max_ms=", pmax)
    _cprint_kv_f("fps_p50=", p50 > 0.0 ? (1000.0 / p50) : 0.0)
    _cprint_kv_i("max_frame_alloc_bytes=", max_alloc)
    return Cint(0)
end

function run_interactive_cpu(width::Int, height::Int, scene::Int, stress_count::Int,
                             vsync::Bool, use_tiled::Bool, idle_wait::Bool)::Cint
    atlas = _load_default_atlas()
    list = DrawList(max(stress_count * 2 + 2048, 8192))
    input = InputState()
    ctx = UIContext(atlas, input)
    st = Strata.DemoState(width, height; scene = scene, stress_count = stress_count)
    title = use_tiled ? "Strata — Tiled CPU Rasterizer (Zero-JIT)" : "Strata — CPU Rasterizer (Zero-JIT)"
    sw = sdl_create_window(title, width, height; vsync = vsync)
    fb = Framebuffer(Int(sw.drawable_width), Int(sw.drawable_height))
    work = TileWork(fb; ntiles = max(Threads.nthreads() * 2, 16))
    input.dpi_scale = sw.dpi_scale

    lw = Float32(sw.width)
    lh = Float32(sw.height)
    sx = Float32(fb.width) / max(lw, 1.0f0)
    sy = Float32(fb.height) / max(lh, 1.0f0)
    clear!(fb, rgba(11, 17, 32))
    Strata.build_demo_list!(list, st, input, ctx, lw, lh)
    if use_tiled
        execute_tiled!(fb, list, atlas, work, sx, sy)
    else
        execute!(fb, list, atlas, sx, sy)
    end
    stats = Strata._WindowStats()
    t_prev = time_ns()
    hidden_streak = Int32(0)

    while !input.quit
        wait_ms = Strata._frame_wait_ms(;
            idle_wait = idle_wait,
            vsync = vsync,
            hidden = Strata._input_window_obscured(input),
            req_now = !st.paused || ui_needs_redraw(ctx),
            req_after_ms = Strata._ui_frame_req_after_ms(ctx),
            idle_ms = st.text_input_focused ? Int32(100) : Int32(250),
        )
        sdl_wait_or_poll_events!(sw, input, wait_ms)
        Strata._toggle_stats!(stats, input)
        if input.resized
            sdl_resize_texture!(sw, input.new_width, input.new_height)
            resize_framebuffer!(fb, Int(sw.drawable_width), Int(sw.drawable_height))
            input.dpi_scale = sw.dpi_scale
        elseif input.display_changed
            sdl_resize_texture!(sw, sw.width, sw.height)
            resize_framebuffer!(fb, Int(sw.drawable_width), Int(sw.drawable_height))
            input.dpi_scale = sw.dpi_scale
        end

        t_now = time_ns()
        frame_dt = clamp(Float32(Float64(t_now - t_prev) * 1e-9), 0.0001f0, 0.1f0)
        t_prev = t_now

        lw = Float32(sw.width)
        lh = Float32(sw.height)
        sx = Float32(fb.width) / max(lw, 1.0f0)
        sy = Float32(fb.height) / max(lh, 1.0f0)
        Strata.step_demo!(st, input, frame_dt, lw, lh)

        if Strata._input_window_obscured(input)
            hidden_streak += Int32(1)
            if hidden_streak >= Strata._VISIBILITY_RESYNC_EVERY
                Strata._sdl_sync_window_visibility!(sw.window, input)
                hidden_streak = Int32(0)
            end
        else
            hidden_streak = Int32(0)
            tr0 = time_ns()
            bytes = @allocated begin
                clear!(fb, rgba(11, 17, 32))
                Strata.build_demo_list!(list, st, input, ctx, lw, lh)
                Strata._draw_stats!(list, atlas, stats, lw, lh, ctx.ui_scale)
                use_tiled ? execute_tiled!(fb, list, atlas, work, sx, sy) :
                            execute!(fb, list, atlas, sx, sy)
            end
            tr1 = time_ns()
            render_ms = Float32(Float64(tr1 - tr0) * 1e-6)
            Strata.record_frame_time!(st, render_ms, frame_dt, Int32(bytes))

            sdl_present!(sw, fb)
        end
    end

    sdl_destroy!(sw)
    return Cint(0)
end

function run_interactive_gl(width::Int, height::Int, scene::Int, stress_count::Int, vsync::Bool, idle_wait::Bool)::Cint
    atlas = _load_default_atlas()
    list = DrawList(max(stress_count * 2 + 2048, 8192))
    input = InputState()
    ctx = UIContext(atlas, input)
    st = Strata.DemoState(width, height; scene = scene, stress_count = stress_count)
    gl = gl_create_backend("Strata — OpenGL 3.3 GPU Backend (Zero-JIT)", width, height, atlas; vsync = vsync)

    # Warmup frame
    Strata.build_demo_list!(list, st, input, ctx, Float32(gl.width), Float32(gl.height))
    execute!(gl, list)
    gl_present!(gl)
    stats = Strata._WindowStats()
    t_prev = time_ns()
    hidden_streak = Int32(0)

    while !input.quit
        wait_ms = Strata._frame_wait_ms(;
            idle_wait = idle_wait,
            vsync = vsync,
            hidden = Strata._input_window_obscured(input),
            req_now = !st.paused || ui_needs_redraw(ctx),
            req_after_ms = Strata._ui_frame_req_after_ms(ctx),
            idle_ms = st.text_input_focused ? Int32(100) : Int32(250),
        )
        sdl_wait_or_poll_events!(gl, input, wait_ms)
        Strata._toggle_stats!(stats, input)
        if input.resized
            gl_resize!(gl, input.new_width, input.new_height)
        end

        t_now = time_ns()
        frame_dt = clamp(Float32(Float64(t_now - t_prev) * 1e-9), 0.0001f0, 0.1f0)
        t_prev = t_now

        Strata.step_demo!(st, input, frame_dt, Float32(gl.width), Float32(gl.height))

        if Strata._input_window_obscured(input)
            hidden_streak += Int32(1)
            if hidden_streak >= Strata._VISIBILITY_RESYNC_EVERY
                Strata._sdl_sync_window_visibility!(gl.window, input)
                hidden_streak = Int32(0)
            end
        else
            hidden_streak = Int32(0)
            tr0 = time_ns()
            b1 = @allocated begin
                Strata.build_demo_list!(list, st, input, ctx, Float32(gl.width), Float32(gl.height))
                Strata._draw_stats!(list, ctx.atlas, stats, Float32(gl.width), Float32(gl.height), ctx.ui_scale)
            end
            b2 = @allocated execute!(gl, list)
            tr1 = time_ns()
            render_ms = Float32(Float64(tr1 - tr0) * 1e-6)
            Strata.record_frame_time!(st, render_ms, frame_dt, Int32(b1 + b2))

            gl_present!(gl)
        end
    end

    gl_destroy!(gl)
    return Cint(0)
end

function _trim_probe_glass_frame!(fb::Framebuffer, list::DrawList, ui::UIContext, vp::Rect, style::GlassStyle)::Nothing
    reset!(list)
    clear!(fb, rgba(12, 18, 32))
    begin_frame!(ui, vp, 0.016f0)
    begin_zstack!(ui; weight = 1.0f0)
        ui_glass_panel!(ui, surface_style(ui, SURFACE_FLOATING_NAV; glow_blur = 3f0))
        begin_glass_panel!(ui, style; padding = Edges(8.0f0))
            ui_label!(ui, "Glass")
        end_container!(ui)
    end_container!(ui)
    end_frame!(ui, list)
    pose = ui_transition!(ui, MotionTransition(MotionValue(ui.theme.surface)),
                          MotionValue(ui.theme.accent; scale = 1.2f0), motion_settings(ui).dock,
                          CubicBezier(0.24f0, 1.48f0, 0.48f0, 1f0))
    draw!(list, motion_rect(Rect(8f0, 8f0, 12f0, 12f0), pose.value), Fill(motion_color(pose.value)))
    execute!(fb, list, ui.atlas)
    return nothing
end

function run_trim_probe(probe_wav::String = "")::Cint
    _k = KEY_H
    _k == Int32(0) && return Cint(1)
    cb = CodeBuffer("alpha foo beta foo gamma")
    cb.cursor = Int32(0)
    code_buffer_replace_next!(cb, "foo", "qux") || return Cint(2)
    code_buffer_string(cb) == "alpha qux beta foo gamma" || return Cint(3)
    code_buffer_undo!(cb) || return Cint(4)
    code_buffer_string(cb) == "alpha foo beta foo gamma" || return Cint(5)
    code_buffer_redo!(cb) || return Cint(6)
    code_buffer_string(cb) == "alpha qux beta foo gamma" || return Cint(7)
    cnt = code_buffer_replace_all!(cb, "foo", "Z")
    cnt == 1 || return Cint(8)
    code_buffer_string(cb) == "alpha qux beta Z gamma" || return Cint(9)
    code_buffer_undo!(cb) || return Cint(10)
    code_buffer_string(cb) == "alpha qux beta foo gamma" || return Cint(11)
    code_buffer_redo!(cb) || return Cint(12)
    code_buffer_string(cb) == "alpha qux beta Z gamma" || return Cint(13)
    t_atlas = empty_sdf_atlas()
    t_inp = InputState()
    t_ui = UIContext(t_atlas, t_inp; node_cap = 128)
    t_list = DrawList(512)
    t_cols = TableColumn[TableColumn("K"; width = 80.0f0), TableColumn("V"; width = 80.0f0)]
    t_rows = Vector{String}[["a", "1"], ["b", "2"]]
    t_st = TableState()
    t_vp = Rect(0.0f0, 0.0f0, 300.0f0, 200.0f0)
    t_id = widget_id("trim_tbl_filter")
    for fi in 1:3
        flt = fi <= 2 ? "a" : "b"
        reset!(t_list)
        begin_frame!(t_ui, t_vp, 0.016f0)
        t_rng = begin_table!(t_ui, t_id, t_st, t_cols, 2; height = 120.0f0, filter = flt)
        for r in t_rng
            table_row!(t_ui, t_id, t_st, r, t_rows[r], t_cols; editable = true)
        end
        end_table!(t_ui, 2, t_rng)
        end_frame!(t_ui, t_list)
        if fi == 1
            t_st.editing_row = Int32(1)
            t_st.editing_col = Int32(1)
        elseif fi == 2
            t_st.editing_row == Int32(1) || return Cint(14)
        else
            t_st.editing_row == Int32(0) || return Cint(15)
        end
    end

    tabs = String["A", "B", "C", "D"]
    ui_tab_reorder_apply!(tabs, Int32(1), Int32(4)) || return Cint(16)
    (tabs[1] == "B" && tabs[4] == "A") || return Cint(17)

    # ShmBridge v2 --trim=safe probe: header validation, table channel, single-writer atomic RPC & supervision
    spec = ShmSpec(; n_scalars = 4, n_series = 1, series_len = 16, tex_w = 8, tex_h = 8,
                   table_rows = 2, table_cols = 2, table_cell_bytes = 24, rpc_slots = 2)
    lay = compute_shm_layout(spec)
    shm_validate_header(SHM_MAGIC, UInt64(SHM_VERSION), UInt64(lay.total_bytes), spec) || return Cint(18)
    host, worker = shm_create_inmemory(spec)
    cells = ["K" "V"; "T" "300"]
    shm_publish_table!(worker, cells) || (shm_close!(worker); shm_close!(host); return Cint(19))
    scratch = zeros(UInt8, 24)
    nb = shm_reader_table_cell!(scratch, host, 1, 2)
    nb == Int32(1) || (shm_close!(worker); shm_close!(host); return Cint(20))
    rid1 = shm_send_rpc!(host, 1, UInt16(7); arg0 = 1.5f0, arg1 = 2.5f0)
    rid2 = shm_send_rpc!(host, 2, UInt16(8); arg0 = 3.0f0)
    (rid1 != UInt32(0) && rid2 != UInt32(0) && rid2 != rid1) || (shm_close!(worker); shm_close!(host); return Cint(21))
    shm_worker_update_rpc!(worker, 1, UInt8(RPC_DONE), 1.0f0; result0 = 4.0f0, req_id = rid1) ||
        (shm_close!(worker); shm_close!(host); return Cint(22))
    shm_rpc_cancel!(host, 1) || (shm_close!(worker); shm_close!(host); return Cint(23))
    st = shm_rpc_progress(host, 1)
    st.status == UInt8(RPC_DONE) || (shm_close!(worker); shm_close!(host); return Cint(24))
    st_to = shm_rpc_call!(host, 1, UInt16(9); arg0 = 1.0f0, timeout_ms = 0.0)
    (st_to.status == UInt8(RPC_FAILED) && !islocked(host.rpc_lock)) || (shm_close!(worker); shm_close!(host); return Cint(31))
    wp = ShmWorkerProcess(""; pid = Int32(0), log_path = "")
    lb = LogBuffer(8)
    shm_check_and_restart!(wp, lb; max_restarts = 0)
    shm_close!(worker)
    shm_close!(host)

    t_st2 = TableState()
    t_keys = UInt64[101, 102]
    for ki in 1:4
        if ki == 3
            t_keys[1], t_keys[2] = t_keys[2], t_keys[1]
            t_rows[1], t_rows[2] = t_rows[2], t_rows[1]
        elseif ki == 4
            t_keys[2] = UInt64(999)
        end
        reset!(t_list)
        begin_frame!(t_ui, t_vp, 0.016f0)
        t_rng2 = begin_table!(t_ui, t_id, t_st2, t_cols, 2; height = 120.0f0, row_key = t_keys)
        for r in t_rng2
            table_row!(t_ui, t_id, t_st2, r, t_rows[r], t_cols; editable = true)
        end
        end_table!(t_ui, 2, t_rng2)
        end_frame!(t_ui, t_list)
        if ki == 1
            t_st2.editing_row = Int32(1)
            t_st2.editing_col = Int32(1)
        elseif ki == 2
            (t_st2.edit_has_row_key && t_st2.edit_row_key == UInt64(101)) || return Cint(28)
        elseif ki == 3
            t_st2.editing_row == Int32(2) || return Cint(29)
        else
            t_st2.editing_row == Int32(0) || return Cint(30)
        end
    end

    # Layer 08 --trim=safe probe: parse_wav_pcm16, audio_*, sdl_key_down (c19/ pattern)
    wav = UInt8[
        0x52, 0x49, 0x46, 0x46, 0x2c, 0x00, 0x00, 0x00, 0x57, 0x41, 0x56, 0x45,
        0x66, 0x6d, 0x74, 0x20, 0x10, 0x00, 0x00, 0x00, 0x01, 0x00, 0x01, 0x00,
        0x44, 0xac, 0x00, 0x00, 0x88, 0x58, 0x01, 0x00, 0x02, 0x00, 0x10, 0x00,
        0x64, 0x61, 0x74, 0x61, 0x08, 0x00, 0x00, 0x00,
        0xe8, 0x03, 0x18, 0xfc, 0xd0, 0x07, 0x30, 0xf8
    ]
    pcm = parse_wav_pcm16(wav)
    length(pcm) == 4 || return Cint(25)
    eng = audio_init!(; headless = true)
    audio_load_wav!(eng, "") == Int32(0) || return Cint(26)
    if !isempty(probe_wav)
        cid_probe = audio_load_wav!(eng, probe_wav)
        _cputs(cid_probe > Int32(0) ? "trim_probe_wav=loaded" : "trim_probe_wav=rejected")
    end
    push!(eng.clips, pcm)
    audio_play!(eng, Int32(1); gain = 0.5f0)
    audio_update!(eng, 0.016f0)
    audio_shutdown!(eng)
    _kd1 = sdl_key_down(SDL_SCANCODE_A)
    _kd2 = sdl_key_down(Int32(9999))
    (_kd1 && _kd2) && return Cint(27)

    # Glassmorphism public API --trim=safe probe: GlassStyle, glass_style, draw_glass!, ui_glass_panel!, begin_glass_panel!
    gs_dark = glass_style(dark_theme())
    gs_light = glass_style(light_theme())
    gs_dark != gs_light || return Cint(32)
    reset!(t_list)
    draw_glass!(t_list, Rect(10.0f0, 10.0f0, 100.0f0, 60.0f0), gs_dark)
    t_list.count == Int32(4) || return Cint(33)
    g_fb = Framebuffer(160, 120)
    semantics = AccessibilitySnapshot(8)
    g_vp = Rect(0.0f0, 0.0f0, 160.0f0, 120.0f0)
    _trim_probe_glass_frame!(g_fb, t_list, t_ui, g_vp, gs_dark)
    alloc_g = @allocated _trim_probe_glass_frame!(g_fb, t_list, t_ui, g_vp, gs_dark)
    alloc_g == 0 || return Cint(34)
    accessibility_snapshot!(semantics, t_ui)
    length(semantics) > 0 && accessible_name(semantics, 1) == "Glass" || return Cint(34)
    t_list.count >= Int32(8) || return Cint(35)
    bg_px = rgba(12, 18, 32).argb
    any(p -> p != bg_px, g_fb.pixels) || return Cint(36)

    # GPU command export --trim=safe probe: GpuExportBuffer, gpu_export_frame!, gpu_validate_buffer, gpu_shader_source
    ge_buf = GpuExportBuffer(; vcap = 1024, icap = 3072, bcap = 32, byte_cap = 32768)
    ge_n = gpu_export_frame!(ge_buf, t_list, t_atlas, Int32(160), Int32(120))
    ge_n > Int32(GPU_EXPORT_HEADER_BYTES) || return Cint(37)
    gpu_validate_buffer(ge_buf.bytes, Int(ge_n)) || return Cint(38)
    ge_alloc = @allocated gpu_export_frame!(ge_buf, t_list, t_atlas, Int32(160), Int32(120))
    ge_alloc == 0 || return Cint(39)
    ge_hdr = gpu_decode_header(ge_buf.bytes)
    (ge_hdr.magic == GPU_EXPORT_MAGIC && ge_hdr.total_bytes == UInt32(ge_n)) || return Cint(40)
    startswith(gpu_shader_source(GPU_SHADER_MAIN_FRAG), "#version 300 es") || return Cint(41)
    length(gpu_atlas_pixels(t_atlas)) >= 1 || return Cint(42)

    # Layer cache --trim=safe probe: LayerCache, execute_cached!, layer_cache_stats, 0 B steady-state
    lc_fb = Framebuffer(64, 64)
    lc_list = DrawList(32)
    lc_cache = LayerCache(lc_fb)
    draw!(lc_list, Rect(0.0f0, 0.0f0, 64.0f0, 64.0f0), Fill(rgba(12, 18, 32)))
    draw!(lc_list, Rect(8.0f0, 8.0f0, 16.0f0, 16.0f0), Fill(rgba(255, 0, 0)))
    execute_cached!(lc_fb, lc_list, t_atlas, lc_cache)
    execute_cached!(lc_fb, lc_list, t_atlas, lc_cache)
    lc_alloc = @allocated execute_cached!(lc_fb, lc_list, t_atlas, lc_cache)
    lc_alloc == 0 || return Cint(43)
    lc_st1 = layer_cache_stats(lc_cache)
    (lc_st1.full_frames == UInt64(1) && lc_st1.unchanged_frames >= UInt64(2)) || return Cint(44)
    reset!(lc_list)
    draw!(lc_list, Rect(0.0f0, 0.0f0, 64.0f0, 64.0f0), Fill(rgba(12, 18, 32)))
    draw!(lc_list, Rect(8.0f0, 8.0f0, 16.0f0, 16.0f0), Fill(rgba(0, 255, 0)))
    execute_cached!(lc_fb, lc_list, t_atlas, lc_cache)
    lc_alloc2 = @allocated execute_cached!(lc_fb, lc_list, t_atlas, lc_cache)
    lc_alloc2 == 0 || return Cint(45)
    lc_st2 = layer_cache_stats(lc_cache)
    lc_st2.dirty_frames >= UInt64(1) || return Cint(46)
    reset!(lc_cache)
    layer_cache_stats(lc_cache).total_frames == UInt64(0) || return Cint(47)

    # Layer cache follow-up (#80) --trim=safe probe: clip-aware diff, scroll blit, RetainedLayer, shadow/glow
    reset!(lc_list)
    draw!(lc_list, Rect(0.0f0, 0.0f0, 64.0f0, 64.0f0), Fill(rgba(12, 18, 32)))
    set_clip!(lc_list, 4.0f0, 4.0f0, 56.0f0, 56.0f0)
    begin_scroll_hint!(lc_list, UInt32(1), Rect(4.0f0, 4.0f0, 56.0f0, 56.0f0), 0.0f0, 0.0f0)
    draw!(lc_list, Rect(8.0f0, 12.0f0, 40.0f0, 16.0f0), Fill(rgba(40, 120, 220)))
    end_scroll_hint!(lc_list, UInt32(1))
    reset_clip!(lc_list)
    draw!(lc_list, GlowRect(12.0f0, 12.0f0, 40.0f0, 40.0f0, 4.0f0, 4.0f0, 0.0f0, true), Fill(rgba(80, 180, 255, 120)))
    execute_cached!(lc_fb, lc_list, t_atlas, lc_cache)
    reset!(lc_list)
    draw!(lc_list, Rect(0.0f0, 0.0f0, 64.0f0, 64.0f0), Fill(rgba(12, 18, 32)))
    set_clip!(lc_list, 4.0f0, 4.0f0, 56.0f0, 56.0f0)
    begin_scroll_hint!(lc_list, UInt32(1), Rect(4.0f0, 4.0f0, 56.0f0, 56.0f0), 0.0f0, 8.0f0)
    draw!(lc_list, Rect(8.0f0, 4.0f0, 40.0f0, 16.0f0), Fill(rgba(40, 120, 220)))
    end_scroll_hint!(lc_list, UInt32(1))
    reset_clip!(lc_list)
    draw!(lc_list, GlowRect(12.0f0, 12.0f0, 40.0f0, 40.0f0, 4.0f0, 4.0f0, 0.0f0, true), Fill(rgba(80, 180, 255, 120)))
    lc_alloc3 = @allocated execute_cached!(lc_fb, lc_list, t_atlas, lc_cache)
    lc_alloc3 == 0 || return Cint(48)
    layer_cache_stats(lc_cache).scroll_blit_frames >= UInt64(1) || return Cint(49)

    rl = RetainedLayer(32, 32)
    reset!(lc_list)
    draw!(lc_list, Rect(0.0f0, 0.0f0, 32.0f0, 32.0f0), Fill(rgba(20, 30, 50)))
    render_layer!(rl, lc_list, t_atlas) || return Cint(50)
    rl_alloc = @allocated render_layer!(rl, lc_list, t_atlas)
    rl_alloc == 0 || return Cint(51)
    comp_alloc = @allocated composite_layer!(lc_fb, rl, Int32(4), Int32(4))
    comp_alloc == 0 || return Cint(52)
    resize_layer!(rl, 32, 32)
    _ = layer_texture(rl)
    reset!(rl)

    picker = FileDialogState()
    open_file_dialog!(picker; title = "Ouvrir", default_name = "été.csv")
    reset!(t_list)
    begin_frame!(t_ui, Rect(0f0, 0f0, 800f0, 600f0), 0.016f0)
    ui_file_dialog!(t_ui, widget_id("pick"), picker; labels = DialogLabels(; open = "Ouvrir"))
    end_frame!(t_ui, t_list)
    picker.is_open || return Cint(53)

    _cputs("trim_probe=ok")
    return Cint(0)
end

function (@main)(args::Vector{String})::Cint
    headless = false
    trim_probe = false
    vsync = true
    idle_wait = false
    width = 1280
    height = 720
    scene = 4
    stress_count = 1500
    frames = 60
    ppm_path = ""
    probe_wav = ""
    backend = Int32(0) # 0=cpu, 1=tiled, 2=gl

    for i in 1:length(args)
        a = @inbounds args[i]
        if a == "--headless"
            headless = true
        elseif a == "--trim-probe"
            trim_probe = true
        elseif _startswith(a, "--trim-probe-wav=")
            probe_wav = _substr_after(a, 17)
        elseif a == "--no-vsync"
            vsync = false
        elseif a == "--idle-wait"
            idle_wait = true
        elseif a == "--backend=cpu"
            backend = Int32(0)
        elseif a == "--backend=tiled"
            backend = Int32(1)
        elseif a == "--backend=gl"
            backend = Int32(2)
        elseif _startswith(a, "--scene=")
            scene = _parse_int_after(a, 8, scene)
        elseif _startswith(a, "--count=")
            stress_count = _parse_int_after(a, 8, stress_count)
        elseif _startswith(a, "--frames=")
            frames = _parse_int_after(a, 9, frames)
        elseif _startswith(a, "--width=")
            width = _parse_int_after(a, 8, width)
        elseif _startswith(a, "--height=")
            height = _parse_int_after(a, 9, height)
        elseif _startswith(a, "--ppm=")
            ppm_path = _substr_after(a, 6)
        elseif a == "--help" || a == "-h"
            _cputs("Usage: demo [--backend=cpu|tiled|gl] [--headless] [--no-vsync] [--idle-wait] [--scene=1|2|3|4] [--count=1500] [--frames=60] [--width=1280] [--height=720] [--ppm=out.ppm]")
            return Cint(0)
        end
    end

    if trim_probe
        return run_trim_probe(probe_wav)
    elseif headless
        if backend == Int32(2)
            return run_headless_gl(width, height, scene, stress_count, frames)
        else
            return run_headless_cpu(width, height, scene, stress_count, frames, ppm_path, backend == Int32(1))
        end
    else
        if backend == Int32(2)
            return run_interactive_gl(width, height, scene, stress_count, vsync, idle_wait)
        else
            return run_interactive_cpu(width, height, scene, stress_count, vsync, backend == Int32(1), idle_wait)
        end
    end
end
