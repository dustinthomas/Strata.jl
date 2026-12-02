# Pure-Core SGUI1 Versioned Line-Oriented Scene Format (M10-S4).
# O(N) serialize/deserialize with escaped strings and cycle/dangling-parent rejection.
# Zero I/O, zero ccall, zero Framebuffer — every method capped at CC <= 14.

const _SGUI_KIND_NAMES = (
    "VSTACK", "HSTACK", "PANEL", "GRID", "FREE_CANVAS",
    "LABEL", "BUTTON", "SPACER", "PROGRESS", "METRIC",
    "CHECKBOX", "TOGGLE", "SLIDER", "TEXT_INPUT", "SPINBOX",
    "DROPDOWN", "LED", "GAUGE", "PLOT"
)

@inline function _sgui_kind_str(k::DesignWidgetKind)::String
    i = Int(UInt8(k))
    return (i >= 1 && i <= length(_SGUI_KIND_NAMES)) ? (@inbounds _SGUI_KIND_NAMES[i]) : "LABEL"
end

function _sgui_parse_kind(s::AbstractString)::Tuple{Bool, DesignWidgetKind}
    for i in 1:length(_SGUI_KIND_NAMES)
        @inbounds _SGUI_KIND_NAMES[i] == s && return (true, DesignWidgetKind(UInt8(i)))
    end
    return (false, DW_LABEL)
end

function _sgui_escape!(io::IOBuffer, s::String)::Nothing
    write(io, '"')
    @inbounds for i in 1:ncodeunits(s)
        b = codeunit(s, i)
        if b == UInt8('"')
            write(io, "\\\"")
        elseif b == UInt8('\\')
            write(io, "\\\\")
        elseif b == UInt8('\n')
            write(io, "\\n")
        else
            write(io, b)
        end
    end
    write(io, '"')
    return nothing
end

function _sgui_unescape(raw::AbstractString)::String
    out = IOBuffer()
    i = firstindex(raw)
    n = lastindex(raw)
    while i <= n
        c = raw[i]
        if c == '\\' && i < n
            ni = nextind(raw, i)
            nc = raw[ni]
            write(out, nc == 'n' ? '\n' : nc)
            i = nextind(raw, ni)
        else
            write(out, c)
            i = nextind(raw, i)
        end
    end
    return String(take!(out))
end

"""
    sgui_serialize(scene::DesignScene) -> String

Serialize `scene` into the human-readable `SGUI1` text format.
"""
function sgui_serialize(scene::DesignScene)::String
    io = IOBuffer()
    write(io, "SGUI1\n")
    write(io, "scene name="); _sgui_escape!(io, scene.name)
    write(io, " theme="); _sgui_escape!(io, scene.theme_name)
    write(io, " grid=", string(Int(round(scene.grid_px))), "\n")
    @inbounds for nd in scene.nodes
        write(io, "node id=", string(nd.id), " parent=", string(nd.parent_id),
              " order=", string(nd.order), " kind=", _sgui_kind_str(nd.kind),
              " place=", nd.place == PLACE_FREE ? "FREE" : "FLOW",
              " x=", string(nd.rel_x), " y=", string(nd.rel_y),
              " w=", string(nd.w), " h=", string(nd.h),
              " weight=", string(nd.weight), " gap=", string(nd.gap),
              " pad=", string(nd.padding.top), ",", string(nd.padding.right), ",",
              string(nd.padding.bottom), ",", string(nd.padding.left),
              " cols=", string(nd.cols),
              " min=", string(nd.min_val), " max=", string(nd.max_val), " def=", string(nd.default_val),
              " name="); _sgui_escape!(io, scene.names[nd.name_idx])
        write(io, " label="); _sgui_escape!(io, scene.labels[nd.label_idx])
        write(io, "\n")
    end
    return String(take!(io))
end

function _sgui_tokenize_kv(line::AbstractString, out::Vector{Tuple{String, String}})::Bool
    empty!(out)
    i = firstindex(line)
    n = lastindex(line)
    while i <= n
        while i <= n && line[i] == ' '; i = nextind(line, i); end
        i > n && break
        k0 = i
        while i <= n && line[i] != '=' && line[i] != ' '; i = nextind(line, i); end
        (i > n || line[i] != '=') && return false
        key = String(SubString(line, k0, prevind(line, i)))
        i = nextind(line, i)
        i > n && return false
        if line[i] == '"'
            i = nextind(line, i)
            v0 = i
            while i <= n && line[i] != '"'
                line[i] == '\\' && i < n && (i = nextind(line, i))
                i = nextind(line, i)
            end
            i > n && return false
            val = _sgui_unescape(SubString(line, v0, prevind(line, i)))
            i = nextind(line, i)
        else
            v0 = i
            while i <= n && line[i] != ' '; i = nextind(line, i); end
            val = String(SubString(line, v0, prevind(line, i)))
        end
        push!(out, (key, val))
    end
    return true
end

function _sgui_parse_edges(s::String)::Tuple{Bool, Edges}
    parts = split(s, ',')
    length(parts) != 4 && return (false, Edges(8.0f0))
    t = tryparse(Float32, parts[1]); r = tryparse(Float32, parts[2])
    b = tryparse(Float32, parts[3]); l = tryparse(Float32, parts[4])
    (t === nothing || r === nothing || b === nothing || l === nothing) && return (false, Edges(8.0f0))
    return (true, Edges(t, r, b, l))
end

mutable struct _SguiParseAcc
    id::Int32
    pid::Int32
    ord::Int32
    kind::DesignWidgetKind
    kind_ok::Bool
    pl::PlacementMode
    rx::Float32
    ry::Float32
    w::Float32
    h::Float32
    wt::Float32
    gp::Float32
    pad::Edges
    cols::Int32
    mn::Float32
    mx::Float32
    df::Float32
    nm::String
    lb::String
end

function _sgui_apply_geom_kv!(a::_SguiParseAcc, k::String, v::String)::Nothing
    k == "x" && (p = tryparse(Float32, v); p !== nothing && (a.rx = p); return nothing)
    k == "y" && (p = tryparse(Float32, v); p !== nothing && (a.ry = p); return nothing)
    k == "w" && (p = tryparse(Float32, v); p !== nothing && (a.w = p); return nothing)
    k == "h" && (p = tryparse(Float32, v); p !== nothing && (a.h = p); return nothing)
    k == "weight" && (p = tryparse(Float32, v); p !== nothing && (a.wt = p); return nothing)
    k == "gap" && (p = tryparse(Float32, v); p !== nothing && (a.gp = p); return nothing)
    if k == "pad"
        okp, ep = _sgui_parse_edges(v)
        okp && (a.pad = ep)
    end
    return nothing
end

function _sgui_apply_meta_kv!(a::_SguiParseAcc, k::String, v::String)::Bool
    if k == "id"
        p = tryparse(Int32, v); p === nothing && return false; a.id = p; return true
    elseif k == "parent"
        p = tryparse(Int32, v); p === nothing && return false; a.pid = p; return true
    elseif k == "order"
        p = tryparse(Int32, v); p !== nothing && (a.ord = p); return true
    elseif k == "kind"
        a.kind_ok, a.kind = _sgui_parse_kind(v); return a.kind_ok
    elseif k == "place"
        a.pl = v == "FREE" ? PLACE_FREE : PLACE_FLOW; return true
    elseif k == "cols"
        p = tryparse(Int32, v); p !== nothing && (a.cols = max(p, Int32(1))); return true
    elseif k == "min"
        p = tryparse(Float32, v); p !== nothing && (a.mn = p); return true
    elseif k == "max"
        p = tryparse(Float32, v); p !== nothing && (a.mx = p); return true
    elseif k == "def"
        p = tryparse(Float32, v); p !== nothing && (a.df = p); return true
    elseif k == "name"
        a.nm = v; return true
    elseif k == "label"
        a.lb = v; return true
    end
    _sgui_apply_geom_kv!(a, k, v)
    return true
end

function _sgui_node_from_kvs(kvs::Vector{Tuple{String, String}}, names::Vector{String}, labels::Vector{String})::Tuple{Bool, DesignNode}
    a = _SguiParseAcc(Int32(0), Int32(-1), Int32(1), DW_LABEL, false, PLACE_FLOW,
                      0.0f0, 0.0f0, 160.0f0, 34.0f0, 0.0f0, 8.0f0, Edges(8.0f0),
                      Int32(2), 0.0f0, 1.0f0, 0.5f0, "node", "")
    for (k, v) in kvs
        _sgui_apply_meta_kv!(a, k, v) || return (false, DesignNode(Int32(0), Int32(0), Int32(1), DW_LABEL))
    end
    (a.id <= Int32(0) || a.pid < Int32(0) || !a.kind_ok) && return (false, DesignNode(Int32(0), Int32(0), Int32(1), DW_LABEL))
    push!(names, a.nm); push!(labels, a.lb)
    nd = DesignNode(a.id, a.pid, a.ord, a.kind; place = a.pl, rel_x = a.rx, rel_y = a.ry, w = a.w, h = a.h,
                    weight = a.wt, gap = a.gp, padding = a.pad, min_val = a.mn, max_val = a.mx, default_val = a.df,
                    cols = a.cols, state_slot = Int32(mod1(Int(a.id), 32)),
                    name_idx = Int32(length(names)), label_idx = Int32(length(labels)))
    return (true, nd)
end

function _sgui_validate_tree(nodes::Vector{DesignNode})::Bool
    isempty(nodes) && return false
    ids = Set{Int32}()
    roots = 0
    for nd in nodes
        nd.id in ids && return false
        push!(ids, nd.id)
        nd.parent_id == Int32(0) && (roots += 1)
    end
    roots == 1 || return false
    for nd in nodes
        nd.parent_id != Int32(0) && !(nd.parent_id in ids) && return false
        cur = nd.parent_id
        steps = 0
        while cur > Int32(0)
            cur == nd.id && return false
            steps += 1
            steps > length(nodes) && return false
            p = Int32(0)
            for x in nodes
                x.id == cur && (p = x.parent_id; break)
            end
            cur = p
        end
    end
    return true
end

"""
    sgui_deserialize!(scene::DesignScene, text::String) -> Bool

Parse `SGUI1` `text` into `scene`, returning `true` on success.
"""
function sgui_deserialize!(scene::DesignScene, text::String)::Bool
    lines = split(replace(text, "\r\n" => "\n"), '\n'; keepempty = false)
    isempty(lines) && return false
    strip(lines[1]) == "SGUI1" || return false

    nodes = DesignNode[]
    names = String[]
    labels = String[]
    sname = scene.name
    stheme = scene.theme_name
    sgrid = scene.grid_px
    kvs = Tuple{String, String}[]

    for idx in 2:length(lines)
        ln = strip(lines[idx])
        (isempty(ln) || startswith(ln, '#')) && continue
        if startswith(ln, "scene ")
            _sgui_tokenize_kv(SubString(ln, 7), kvs) || return false
            for (k, v) in kvs
                k == "name" && (sname = v)
                k == "theme" && (stheme = v)
                k == "grid" && (p = tryparse(Float32, v); p !== nothing && (sgrid = max(p, 4.0f0)))
            end
        elseif startswith(ln, "node ")
            _sgui_tokenize_kv(SubString(ln, 6), kvs) || return false
            ok, nd = _sgui_node_from_kvs(kvs, names, labels)
            ok || return false
            push!(nodes, nd)
        else
            return false
        end
    end
    _sgui_validate_tree(nodes) || return false

    max_id = Int32(1)
    for nd in nodes
        nd.id > max_id && (max_id = nd.id)
    end
    scene.name = sname
    scene.theme_name = stheme
    scene.grid_px = sgrid
    scene.nodes = nodes
    scene.names = names
    scene.labels = labels
    scene.next_id = max_id + Int32(1)
    scene.selected_id = nodes[1].id
    scene.revision += UInt64(1)
    return true
end
