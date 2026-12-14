# Input ring and ev_* host exports for ElementViewerWeb.

function _sat_inc(n::Int32)::Int32
    n == typemax(Int32) && return n
    return n + Int32(1)
end

function push_event!(ring::InRing, ev::WebIn)::Int32
    n = Int(ring.n)
    if n >= RING_CAP
        ring.drop = _sat_inc(ring.drop)
        return Int32(0)
    end
    ring.n = Int32(n + 1)
    @inbounds ring.slot[n + 1] = ev
    return Int32(1)
end

function text_event_bytes(utf8::NTuple{8,UInt8}, n::Int32)::WebIn
    n < Int32(0) && (n = Int32(0))
    n > Int32(8) && (n = Int32(8))
    return WebIn(KIND_TEXT, Int32(0), Int32(0), 0.0f0, 0.0f0, 0.0f0, 0.0f0, utf8, n)
end

function text_event(b::Int32)::WebIn
    u = UInt8(b & Int32(0xff))
    return text_event_bytes((u, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00), Int32(1))
end

function _u8(b::Int32)::UInt8
    return UInt8(b & Int32(0xff))
end

function key_event(code::Int32, mods::Int32 = Int32(0))::WebIn
    return WebIn(KIND_KEY, code, mods, 0.0f0, 0.0f0, 0.0f0, 0.0f0, _UTF0, Int32(0))
end

function push_key_mod!(ring::InRing, key::Int32, mods::Int32)::Int32
    return push_event!(ring, key_event(key, mods))
end

function _append_text!(inp::InputState, b::Int32)::Nothing
    n = Int(inp.text_len)
    n >= length(inp.text_buf) && return nothing
    inp.text_buf[n + 1] = UInt8(b & Int32(0xff))
    inp.text_len = Int32(n + 1)
    return nothing
end

function apply_input!(inp::InputState, ev::WebIn)::Nothing
    k = ev.kind
    if k == KIND_POINTER
        inp.mouse_x = ev.x
        inp.mouse_y = ev.y
        inp.mouse_down = ev.code != Int32(0)
        ev.mods != Int32(0) && (inp.mouse_clicked = true)
    elseif k == KIND_WHEEL
        inp.wheel_y += ev.dy
    elseif k == KIND_KEY
        inp.last_key = ev.code
        inp.key_mod = UInt16(ev.mods & Int32(0xffff))
    elseif k == KIND_TEXT
        n = Int(ev.nutf)
        n > 8 && (n = 8)
        @inbounds for i in 1:n
            _append_text!(inp, Int32(ev.utf8[i]))
        end
    end
    return nothing
end

function _ring_consume!(st::EVState, ev::WebIn)::Nothing
    apply_input!(st.input, ev)
    return nothing
end

function _ring_commit!(st::EVState, dt::Float32)::Nothing
    _step_render!(st, dt)
    return nothing
end

function _group_last(ring::InRing, i::Int, n::Int, ev::WebIn)::Int
    if ev.kind == KIND_POINTER && ev.mods == Int32(0)
        j = i + 1
        while j <= n
            nxt = @inbounds ring.slot[j]
            if nxt.kind != KIND_POINTER || nxt.mods != Int32(0) || nxt.code != ev.code
                break
            end
            j += 1
        end
        return j - 1
    end
    return i
end

function drain_ring!(ring::InRing, page::EVState, dt::Float32)::Int32
    n = Int(ring.n)
    steps = Int32(0)
    if n == 0
        _ring_commit!(page, dt)
        steps = Int32(1)
    else
        i = 1
        first = true
        while i <= n
            ev = @inbounds ring.slot[i]
            last = _group_last(ring, i, n, ev)
            @inbounds for j in i:last
                _ring_consume!(page, ring.slot[j])
            end
            _ring_commit!(page, first ? dt : 0.0f0)
            first = false
            steps = _sat_inc(steps)
            i = last + 1
        end
        ring.n = Int32(0)
    end
    ring.last_steps = steps
    return steps
end

@inline _finite(x::Float32)::Bool = isfinite(x)

function ev_pointer(st::EVState, x::Float32, y::Float32, down::Int32, clicked::Int32)::Int32
    inp = st.input
    inp.mouse_x = _lx(st.sx, x)
    inp.mouse_y = _ly(st.sy, y)
    inp.mouse_down = down != Int32(0)
    clicked != Int32(0) && (inp.mouse_clicked = true)
    return Int32(0)
end

ev_wheel(st::EVState, dy::Float32)::Int32 = (st.input.wheel_y += dy; Int32(0))
ev_key(st::EVState, key::Int32)::Int32 = (st.input.last_key = key; Int32(0))

function ev_text(st::EVState, b::Int32)::Int32
    inp = st.input
    n = Int(inp.text_len)
    n >= length(inp.text_buf) && return Int32(0)
    _append_text!(inp, b)
    return Int32(1)
end

ev_fps(st::EVState, fps::Float32)::Int32 = (st.metrics.fps = fps; Int32(0))
ev_selected(st::EVState)::Int32 = st.app.selected
ev_temp(st::EVState)::Float32 = Float32(st.app.temperature)
ev_paused(st::EVState)::Int32 = st.app.paused ? Int32(1) : Int32(0)
ev_mode(st::EVState)::Int32 = st.last_mode
ev_changed(st::EVState)::Int32 = st.changed ? Int32(1) : Int32(0)
ev_set_cache(st::EVState, on::Int32)::Int32 = _set_cache!(st, on)
ev_set_dirty(st::EVState, on::Int32)::Int32 = _set_dirty!(st, on)
ev_ring_drop(st::EVState)::Int32 = st.ring.drop

function ev_push_pointer(st::EVState, x::Float32, y::Float32, down::Int32, clicked::Int32)::Int32
    (_finite(x) && _finite(y)) || return Int32(0)
    return push_event!(st.ring, WebIn(KIND_POINTER, down, clicked, _lx(st.sx, x), _ly(st.sy, y), 0.0f0, 0.0f0, _UTF0, Int32(0)))
end

function ev_push_wheel(st::EVState, dy::Float32)::Int32
    _finite(dy) || return Int32(0)
    return push_event!(st.ring, WebIn(KIND_WHEEL, Int32(0), Int32(0), 0.0f0, 0.0f0, 0.0f0, dy, _UTF0, Int32(0)))
end

ev_push_key(st::EVState, key::Int32)::Int32 = push_event!(st.ring, key_event(key))
ev_push_key_mod(st::EVState, key::Int32, mods::Int32)::Int32 = push_key_mod!(st.ring, key, mods)
ev_push_text(st::EVState, b::Int32)::Int32 = push_event!(st.ring, text_event(b))
