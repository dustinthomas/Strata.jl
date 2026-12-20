# Shared AST-based function slice resolver and recorder/manifest drift guard
# for docs/gallery/generate_pages.jl, scripts/prepush_check.jl, and test/test_gallery.jl.

using TOML

const GALLERY_ID_RE = r"^[a-z0-9][a-z0-9_-]*$"
const GALLERY_MIN_WIDTH = 1920
const GALLERY_MIN_HEIGHT = 1080

function _valid_square_sar(sar::AbstractString)::Bool
    s = strip(String(sar))
    return isempty(s) || s == "1:1" || s == "N/A"
end

function _parse_ffprobe_csv(out::AbstractString)
    line = strip(String(out))
    isempty(line) && return nothing
    first_line = strip(split(line, '\n'; keepempty = false)[1])
    parts = split(first_line, ',')
    length(parts) >= 2 || return nothing
    w = tryparse(Int, strip(parts[1]))
    h = tryparse(Int, strip(parts[2]))
    (w === nothing || h === nothing || w <= 0 || h <= 0) && return nothing
    sar = length(parts) >= 3 ? String(strip(parts[3])) : "N/A"
    return (width = w, height = h, sar = sar)
end

function _probe_media_stream(path::String)
    Sys.which("ffprobe") === nothing && return nothing
    isfile(path) || return nothing
    try
        out = read(`ffprobe -v error -select_streams v:0 -show_entries stream=width,height,sample_aspect_ratio -of csv=p=0 $path`, String)
        return _parse_ffprobe_csv(out)
    catch
        return nothing
    end
end

function _ast_has_error(ex)::Bool
    ex isa Expr || return false
    (ex.head === :error || ex.head === :incomplete) && return true
    for a in ex.args
        _ast_has_error(a) && return true
    end
    return false
end

function _extract_fn_name(ex)::Union{Nothing, String}
    ex isa Expr || return nothing
    if ex.head === :macrocall && length(ex.args) >= 3
        return _extract_fn_name(ex.args[3])
    elseif ex.head === :function && length(ex.args) >= 2
        sig = ex.args[1]
        while sig isa Expr && (sig.head === :where || sig.head === :(::))
            sig = sig.args[1]
        end
        if sig isa Expr && sig.head === :call && !isempty(sig.args)
            f = sig.args[1]
            return f isa Symbol ? String(f) :
                   (f isa Expr && f.head === :curly && !isempty(f.args) && f.args[1] isa Symbol ? String(f.args[1]) : nothing)
        end
    elseif ex.head === :(=) && length(ex.args) == 2
        lhs = ex.args[1]
        while lhs isa Expr && (lhs.head === :where || lhs.head === :(::))
            lhs = lhs.args[1]
        end
        if lhs isa Expr && lhs.head === :call && !isempty(lhs.args)
            f = lhs.args[1]
            return f isa Symbol ? String(f) :
                   (f isa Expr && f.head === :curly && !isempty(f.args) && f.args[1] isa Symbol ? String(f.args[1]) : nothing)
        end
    end
    return nothing
end

function _skip_ws_and_comments(src::String, p::Int, nbytes::Int)::Int
    while p <= nbytes
        c = src[p]
        if c == ' ' || c == '\t' || c == '\r' || c == '\n'
            p = nextind(src, p)
        elseif c == '#'
            nxt = nextind(src, p)
            if nxt <= nbytes && src[nxt] == '='
                p = nextind(src, nxt)
                depth = 1
                while p <= nbytes && depth > 0
                    p2 = nextind(src, p)
                    if src[p] == '#' && p2 <= nbytes && src[p2] == '='
                        depth += 1
                        p = nextind(src, p2)
                    elseif src[p] == '=' && p2 <= nbytes && src[p2] == '#'
                        depth -= 1
                        p = nextind(src, p2)
                    else
                        p = p2
                    end
                end
            else
                while p <= nbytes && src[p] != '\n'
                    p = nextind(src, p)
                end
            end
        else
            break
        end
    end
    return p
end

function parse_top_level_functions(path::String)
    isfile(path) || error("Source file not found: $path")
    src = read(path, String)
    ast = Meta.parseall(src; filename = path)
    _ast_has_error(ast) && error("Syntax error in $path")

    line_starts = Int[1]
    for i in eachindex(src)
        if src[i] == '\n'
            push!(line_starts, nextind(src, i))
        end
    end
    byte_to_line(b::Int)::Int = searchsortedlast(line_starts, b)

    nbytes = ncodeunits(src)
    pos = 1
    top_idx = 0
    out = NamedTuple{(:name, :start_line, :end_line, :top_idx), Tuple{String, Int, Int, Int}}[]

    while pos <= nbytes
        p = _skip_ws_and_comments(src, pos, nbytes)
        p > nbytes && break
        ex, next_pos = Meta.parse(src, p; raise = true, depwarn = false)
        ex === nothing && break
        top_idx += 1

        e = min(next_pos - 1, nbytes)
        while e > p
            b = codeunit(src, e)
            (b == UInt8(' ') || b == UInt8('\t') || b == UInt8('\r') || b == UInt8('\n')) || break
            e -= 1
        end

        nm = _extract_fn_name(ex)
        if nm !== nothing
            push!(out, (name = nm, start_line = byte_to_line(p), end_line = byte_to_line(e), top_idx = top_idx))
        end
        pos = next_pos
    end
    return out
end

function resolve_function_blocks(path::String, fn_names::AbstractVector{<:AbstractString})
    !isempty(fn_names) || error("functions list must not be empty for $path")
    all_fns = parse_top_level_functions(path)

    wanted = Set{String}(String(f) for f in fn_names)
    found_names = Set{String}()
    matched = NamedTuple{(:name, :start_line, :end_line, :top_idx), Tuple{String, Int, Int, Int}}[]
    seen_top = Set{Int}()

    for f in all_fns
        if f.name in wanted
            push!(found_names, f.name)
            if !(f.top_idx in seen_top)
                push!(seen_top, f.top_idx)
                push!(matched, f)
            end
        end
    end

    for req in fn_names
        if !(String(req) in found_names)
            error("Function '$(req)' not found as a top-level definition in $path")
        end
    end

    sort!(matched; by = x -> x.start_line)

    blocks = NamedTuple{(:start_line, :end_line, :functions), Tuple{Int, Int, Vector{String}}}[]
    for m in matched
        if !isempty(blocks) && m.top_idx == matched_prev_top(blocks, matched, m) + 1
            prev = blocks[end]
            fns = copy(prev.functions)
            !(m.name in fns) && push!(fns, m.name)
            blocks[end] = (start_line = prev.start_line, end_line = m.end_line, functions = fns)
        else
            push!(blocks, (start_line = m.start_line, end_line = m.end_line, functions = String[m.name]))
        end
    end
    return blocks
end

function matched_prev_top(blocks, matched, cur)::Int
    idx = findfirst(x -> x.top_idx == cur.top_idx, matched)
    return idx !== nothing && idx > 1 ? matched[idx - 1].top_idx : -999
end

function _joinpath_string_parts(ex)::Union{Nothing, String}
    ex isa Expr && ex.head === :call && !isempty(ex.args) && ex.args[1] === :joinpath || return nothing
    parts = String[]
    for a in ex.args[2:end]
        if a isa String
            a == ".." && continue
            push!(parts, a)
        end
    end
    isempty(parts) && return nothing
    return join(parts, "/")
end

function _walk_recorder_expr!(mod_names::Set{String}, calls::Set{String}, widget_ids::Set{String}, ex)::Nothing
    ex isa Expr || return nothing
    if ex.head === :call && !isempty(ex.args)
        callee = ex.args[1]
        if callee isa Expr && callee.head === :. && length(callee.args) == 2 &&
           callee.args[1] isa Symbol && callee.args[2] isa QuoteNode
            mod_sym = String(callee.args[1])
            fn_sym = String(callee.args[2].value)
            if startswith(mod_sym, "_Gal")
                push!(mod_names, mod_sym)
                if startswith(fn_sym, "build_") || startswith(fn_sym, "step_")
                    push!(calls, fn_sym)
                end
            end
        elseif callee === :widget_id && length(ex.args) >= 2 && ex.args[2] isa String
            push!(widget_ids, ex.args[2])
        end
    end
    for a in ex.args
        _walk_recorder_expr!(mod_names, calls, widget_ids, a)
    end
    return nothing
end

function extract_recorder_scene_info(record_path::String)
    isfile(record_path) || error("Recorder file not found: $record_path")
    src = read(record_path, String)
    ast = Meta.parseall(src; filename = record_path)
    _ast_has_error(ast) && error("Syntax error in $record_path")

    mod_to_source = Dict{String, String}()
    scenes = Dict{String, NamedTuple{(:source, :calls, :widget_ids), Tuple{String, Set{String}, Set{String}}}}()

    for node in ast.args
        node isa Expr || continue
        if node.head === :module && length(node.args) >= 3 && node.args[2] isa Symbol
            mname = String(node.args[2])
            body = node.args[3]
            if body isa Expr
                for stmt in body.args
                    if stmt isa Expr && stmt.head === :call && !isempty(stmt.args) && stmt.args[1] === :include && length(stmt.args) == 2
                        rel = _joinpath_string_parts(stmt.args[2])
                        if rel !== nothing
                            mod_to_source[mname] = rel
                        end
                    end
                end
            end
        elseif node.head === :function && length(node.args) >= 2
            fn_nm = _extract_fn_name(node)
            fn_nm === nothing && continue
            m = match(r"^record_(.+)!$", fn_nm)
            m === nothing && continue
            slug = String(m.captures[1])
            id = replace(slug, "_" => "-")

            mod_names = Set{String}()
            calls = Set{String}()
            widget_ids = Set{String}()
            _walk_recorder_expr!(mod_names, calls, widget_ids, node.args[2])

            src_rel = ""
            if length(mod_names) == 1
                mn = first(mod_names)
                src_rel = get(mod_to_source, mn, "")
            end
            scenes[id] = (source = src_rel, calls = calls, widget_ids = widget_ids)
        end
    end
    return scenes
end

function validate_gallery_manifest(root::String)::Tuple{Int, Vector{String}}
    errors = String[]
    manifest_path = joinpath(root, "docs", "gallery.toml")
    if !isfile(manifest_path)
        push!(errors, "docs/gallery.toml: file not found")
        return (0, errors)
    end

    manifest = try
        TOML.parsefile(manifest_path)
    catch err
        push!(errors, "docs/gallery.toml: failed to parse TOML ($(sprint(showerror, err)))")
        return (0, errors)
    end

    scenes = get(manifest, "scenes", nothing)
    if !(scenes isa AbstractVector) || isempty(scenes)
        push!(errors, "docs/gallery.toml: missing or empty [[scenes]] array")
        return (0, errors)
    end

    record_path = joinpath(root, "docs", "gallery", "record.jl")
    rec_info = isfile(record_path) ? extract_recorder_scene_info(record_path) : Dict{String, Any}()

    seen_ids = Set{String}()
    featured_count = 0

    for (idx, entry) in enumerate(scenes)
        if !(entry isa AbstractDict)
            push!(errors, "docs/gallery.toml: scene #$idx is not a table")
            continue
        end
        id = String(get(entry, "id", ""))
        if isempty(strip(id)) || !occursin(GALLERY_ID_RE, id)
            push!(errors, "docs/gallery.toml: scene #$idx has invalid id $(repr(id)) (must match $(GALLERY_ID_RE.pattern))")
            continue
        end
        if id in seen_ids
            push!(errors, "docs/gallery.toml: duplicate scene id $(repr(id))")
        else
            push!(seen_ids, id)
        end

        if haskey(entry, "lines")
            push!(errors, "docs/gallery.toml[$id]: hardcoded 'lines' is not allowed; use symbol-based 'functions = [...]'")
        end

        if haskey(entry, "featured")
            fv = entry["featured"]
            if !(fv isa Bool)
                push!(errors, "docs/gallery.toml[$id]: 'featured' must be a Bool")
            elseif fv
                featured_count += 1
            end
        end

        for req_key in ("title", "description", "source", "video", "poster")
            v = get(entry, req_key, "")
            if !(v isa AbstractString) || isempty(strip(v))
                push!(errors, "docs/gallery.toml[$id]: missing non-empty '$req_key'")
            end
        end

        fns_raw = get(entry, "functions", nothing)
        if !(fns_raw isa AbstractVector) || isempty(fns_raw) || any(x -> !(x isa AbstractString) || isempty(strip(x)), fns_raw)
            push!(errors, "docs/gallery.toml[$id]: 'functions' must be a non-empty array of function names")
        end

        source_rel = String(get(entry, "source", ""))
        video_rel  = String(get(entry, "video", ""))
        poster_rel = String(get(entry, "poster", ""))

        has_w = haskey(entry, "width")
        has_h = haskey(entry, "height")
        exp_w = nothing
        exp_h = nothing
        if has_w || has_h
            if !(has_w && has_h)
                push!(errors, "docs/gallery.toml[$id]: 'width' and 'height' must both be specified together")
            else
                wv = entry["width"]
                hv = entry["height"]
                if !(wv isa Integer) || !(hv isa Integer) || wv <= 0 || hv <= 0
                    push!(errors, "docs/gallery.toml[$id]: 'width' and 'height' must be positive integers")
                elseif isodd(wv) || isodd(hv)
                    push!(errors, "docs/gallery.toml[$id]: 'width' ($(wv)) and 'height' ($(hv)) must be even for yuv420p")
                elseif wv < GALLERY_MIN_WIDTH || hv < GALLERY_MIN_HEIGHT
                    push!(errors, "docs/gallery.toml[$id]: resolution $(wv)x$(hv) is below minimum $(GALLERY_MIN_WIDTH)x$(GALLERY_MIN_HEIGHT)")
                else
                    exp_w = Int(wv)
                    exp_h = Int(hv)
                end
            end
        end

        vid_info = nothing
        pos_info = nothing

        if !isempty(video_rel)
            vp = joinpath(root, video_rel)
            if !isfile(vp) || filesize(vp) == 0
                push!(errors, "docs/gallery.toml[$id]: missing or empty video $video_rel")
            else
                vid_info = _probe_media_stream(vp)
                if vid_info !== nothing
                    if !_valid_square_sar(vid_info.sar)
                        push!(errors, "docs/gallery.toml[$id]: video $video_rel has non-square SAR=$(repr(vid_info.sar))")
                    end
                    if vid_info.width < GALLERY_MIN_WIDTH || vid_info.height < GALLERY_MIN_HEIGHT
                        push!(errors, "docs/gallery.toml[$id]: video $video_rel resolution $(vid_info.width)x$(vid_info.height) is below minimum $(GALLERY_MIN_WIDTH)x$(GALLERY_MIN_HEIGHT)")
                    end
                    if exp_w !== nothing && (vid_info.width != exp_w || vid_info.height != exp_h)
                        push!(errors, "docs/gallery.toml[$id]: video $video_rel resolution $(vid_info.width)x$(vid_info.height) != manifest $(exp_w)x$(exp_h)")
                    end
                end
            end
        end

        if !isempty(poster_rel)
            pp = joinpath(root, poster_rel)
            if !isfile(pp) || filesize(pp) == 0
                push!(errors, "docs/gallery.toml[$id]: missing or empty poster $poster_rel")
            else
                pos_info = _probe_media_stream(pp)
                if pos_info !== nothing
                    if !_valid_square_sar(pos_info.sar)
                        push!(errors, "docs/gallery.toml[$id]: poster $poster_rel has non-square SAR=$(repr(pos_info.sar))")
                    end
                    if pos_info.width < GALLERY_MIN_WIDTH || pos_info.height < GALLERY_MIN_HEIGHT
                        push!(errors, "docs/gallery.toml[$id]: poster $poster_rel resolution $(pos_info.width)x$(pos_info.height) is below minimum $(GALLERY_MIN_WIDTH)x$(GALLERY_MIN_HEIGHT)")
                    end
                    if exp_w !== nothing && (pos_info.width != exp_w || pos_info.height != exp_h)
                        push!(errors, "docs/gallery.toml[$id]: poster $poster_rel resolution $(pos_info.width)x$(pos_info.height) != manifest $(exp_w)x$(exp_h)")
                    end
                end
            end
        end

        if vid_info !== nothing && pos_info !== nothing
            if vid_info.width != pos_info.width || vid_info.height != pos_info.height
                push!(errors, "docs/gallery.toml[$id]: video $(vid_info.width)x$(vid_info.height) != poster $(pos_info.width)x$(pos_info.height)")
            end
        end

        if !isempty(source_rel)
            src_path = joinpath(root, source_rel)
            if !isfile(src_path)
                push!(errors, "docs/gallery.toml[$id]: missing source file $source_rel")
            elseif fns_raw isa AbstractVector && !isempty(fns_raw)
                fn_list = String[String(x) for x in fns_raw]
                blocks = try
                    resolve_function_blocks(src_path, fn_list)
                catch err
                    push!(errors, "docs/gallery.toml[$id]: $(sprint(showerror, err))")
                    nothing
                end

                if blocks !== nothing && haskey(rec_info, id)
                    ri = rec_info[id]
                    if !isempty(ri.source) && ri.source != source_rel
                        push!(errors, "docs/gallery.toml[$id]: source=$(repr(source_rel)) disagrees with recorder submodule source=$(repr(ri.source))")
                    end
                    for called_fn in ri.calls
                        if !(called_fn in fn_list)
                            push!(errors, "docs/gallery.toml[$id]: recorder calls '$called_fn' which is missing from manifest functions=$fn_list")
                        end
                    end
                    all_lines = readlines(src_path)
                    extracted = join([join(all_lines[b.start_line:b.end_line], "\n") for b in blocks], "\n")
                    for wid in ri.widget_ids
                        if !occursin("\"$wid\"", extracted)
                            push!(errors, "docs/gallery.toml[$id]: recorder uses widget_id(\"$wid\") which is not present in published functions=$fn_list")
                        end
                    end
                elseif !isempty(rec_info) && !haskey(rec_info, id)
                    push!(errors, "docs/gallery.toml[$id]: no matching record_$(replace(id, '-' => '_'))! function in docs/gallery/record.jl")
                end
            end
        end
    end

    if featured_count > 1
        push!(errors, "docs/gallery.toml: at most one scene may set featured = true (found $featured_count)")
    end

    if !isempty(rec_info)
        for rec_id in sort!(collect(keys(rec_info)))
            if !(rec_id in seen_ids)
                push!(errors, "docs/gallery/record.jl: recorder for '$rec_id' has no matching entry in docs/gallery.toml")
            end
        end
    end

    return (length(scenes), errors)
end
