# Zero-drift Showcase Gallery Markdown generator for Documenter.jl.
# Reads docs/gallery.toml and resolves exact function definitions via Julia's parser.

include(joinpath(@__DIR__, "manifest_utils.jl"))

const GITHUB_BLOB_BASE = "https://github.com/dustinthomas/Strata.jl/blob/master"

function _html_escape(s::AbstractString)::String
    out = replace(String(s), "&" => "&amp;")
    out = replace(out, "<" => "&lt;")
    out = replace(out, ">" => "&gt;")
    out = replace(out, "\"" => "&quot;")
    return out
end

function _markdown_fence(code::AbstractString)::String
    max_run = 0
    cur_run = 0
    for c in code
        if c == '`'
            cur_run += 1
            cur_run > max_run && (max_run = cur_run)
        else
            cur_run = 0
        end
    end
    return "`"^max(3, max_run + 1)
end

function _asset_rel(path_from_docs_src::AbstractString, prefix::AbstractString)::String
    s = replace(String(path_from_docs_src), "\\" => "/")
    if startswith(s, "docs/src/")
        s = s[10:end]
    end
    return prefix * s
end

function _scene_href(id::AbstractString, prettyurls::Bool)::String
    return prettyurls ? "$(id)/" : "$(id).html"
end

function _select_hero_index(scenes::AbstractVector)::Int
    featured_idxs = Int[]
    for (i, entry) in enumerate(scenes)
        if haskey(entry, "featured")
            fv = entry["featured"]
            fv isa Bool || error("Gallery manifest entry #$(i): 'featured' must be a Bool")
            fv && push!(featured_idxs, i)
        end
    end
    length(featured_idxs) <= 1 || error("Gallery manifest must have at most one featured = true entry (found $(length(featured_idxs)))")
    return isempty(featured_idxs) ? 1 : featured_idxs[1]
end

function generate_gallery_pages!(;
    repo_root::String = normpath(joinpath(@__DIR__, "..", "..")),
    manifest_path::String = joinpath(repo_root, "docs", "gallery.toml"),
    out_dir::String = joinpath(repo_root, "docs", "src", "gallery"),
    prettyurls::Bool = false,
)::Vector{Pair{String, String}}
    isfile(manifest_path) || error("Gallery manifest not found: $manifest_path")
    manifest = TOML.parsefile(manifest_path)
    scenes = get(manifest, "scenes", Any[])
    !isempty(scenes) || error("Gallery manifest contains no [[scenes]] entries")

    hero_idx = _select_hero_index(scenes)

    mkpath(out_dir)
    for existing in readdir(out_dir)
        if endswith(existing, ".md")
            rm(joinpath(out_dir, existing); force = true)
        end
    end

    idx_asset_prefix = "../"
    page_asset_prefix = prettyurls ? "../../" : "../"

    # 1. Generate docs/src/gallery/index.md
    idx_io = IOBuffer()
    println(idx_io, "```@meta")
    println(idx_io, "CurrentModule = Strata")
    println(idx_io, "```")
    println(idx_io)
    println(idx_io, "# [Showcase Gallery](@id showcase_gallery)")
    println(idx_io)
    println(idx_io, "Interactive video recordings of Strata applications paired with the exact zero-allocation Julia source code that drives each frame. Regenerate all clips locally with `./run.sh gallery-assets`.")
    println(idx_io)

    hero_entry = scenes[hero_idx]
    h_id = String(hero_entry["id"])
    occursin(GALLERY_ID_RE, h_id) || error("Invalid gallery scene id: $(repr(h_id))")
    h_title = _html_escape(String(hero_entry["title"]))
    h_desc = _html_escape(String(hero_entry["description"]))
    h_poster = _html_escape(_asset_rel(String(hero_entry["poster"]), idx_asset_prefix))
    h_href = _html_escape(_scene_href(h_id, prettyurls))
    h_w = get(hero_entry, "width", nothing)
    h_h = get(hero_entry, "height", nothing)
    h_dim_attrs = (h_w isa Integer && h_h isa Integer) ? " width=\"$(h_w)\" height=\"$(h_h)\"" : ""

    println(idx_io, "```@raw html")
    println(idx_io, "<div class=\"sg-gallery-hero\">")
    println(idx_io, "  <a href=\"$(h_href)\" class=\"sg-gallery-hero-media\">")
    println(idx_io, "    <img src=\"$(h_poster)\" alt=\"$(h_title)\"$(h_dim_attrs) loading=\"eager\" />")
    println(idx_io, "  </a>")
    println(idx_io, "  <div class=\"sg-gallery-card-body\">")
    println(idx_io, "    <span class=\"sg-gallery-badge\">Featured</span>")
    println(idx_io, "    <h3><a href=\"$(h_href)\">$(h_title)</a></h3>")
    println(idx_io, "    <p>$(h_desc)</p>")
    println(idx_io, "    <a class=\"sg-gallery-cta\" href=\"$(h_href)\">Watch video &amp; view source &rarr;</a>")
    println(idx_io, "  </div>")
    println(idx_io, "</div>")
    println(idx_io, "<div class=\"sg-grid-2\">")
    for (i, entry) in enumerate(scenes)
        i == hero_idx && continue
        id = String(entry["id"])
        occursin(GALLERY_ID_RE, id) || error("Invalid gallery scene id: $(repr(id))")
        title = _html_escape(String(entry["title"]))
        desc = _html_escape(String(entry["description"]))
        poster = _html_escape(_asset_rel(String(entry["poster"]), idx_asset_prefix))
        href = _html_escape(_scene_href(id, prettyurls))
        ew = get(entry, "width", nothing)
        eh = get(entry, "height", nothing)
        dim_attrs = (ew isa Integer && eh isa Integer) ? " width=\"$(ew)\" height=\"$(eh)\"" : ""
        println(idx_io, "  <div class=\"sg-gallery-card\">")
        println(idx_io, "    <a href=\"$(href)\"><img src=\"$(poster)\" alt=\"$(title)\"$(dim_attrs) loading=\"lazy\" /></a>")
        println(idx_io, "    <div class=\"sg-gallery-card-body\">")
        println(idx_io, "      <h3><a href=\"$(href)\">$(title)</a></h3>")
        println(idx_io, "      <p>$(desc)</p>")
        if haskey(entry, "live")
            live = _html_escape(_asset_rel(String(entry["live"]), idx_asset_prefix))
            println(idx_io, "      <a class=\"sg-gallery-cta\" href=\"$(live)\">Run live demo &rarr;</a>")
        end
        println(idx_io, "    </div>")
        println(idx_io, "  </div>")
    end
    println(idx_io, "</div>")
    println(idx_io, "```")

    write(joinpath(out_dir, "index.md"), String(take!(idx_io)))

    # 2. Generate docs/src/gallery/<id>.md for every scene
    nav_pages = Pair{String, String}[]
    for entry in scenes
        id = String(entry["id"])
        occursin(GALLERY_ID_RE, id) || error("Invalid gallery scene id: $(repr(id))")
        title = String(entry["title"])
        desc = String(entry["description"])
        source_rel = String(entry["source"])
        fns_raw = get(entry, "functions", nothing)
        (fns_raw isa AbstractVector && !isempty(fns_raw)) || error("Scene $(id) must specify non-empty functions = [...]")
        fn_list = String[String(x) for x in fns_raw]

        src_path = joinpath(repo_root, source_rel)
        blocks = resolve_function_blocks(src_path, fn_list)
        all_lines = readlines(src_path)

        video_rel = _html_escape(_asset_rel(String(entry["video"]), page_asset_prefix))
        poster_rel = _html_escape(_asset_rel(String(entry["poster"]), page_asset_prefix))
        vw = get(entry, "width", nothing)
        vh = get(entry, "height", nothing)
        v_attrs = (vw isa Integer && vh isa Integer) ? " width=\"$(vw)\" height=\"$(vh)\" style=\"aspect-ratio: $(vw) / $(vh);\"" : ""

        p_io = IOBuffer()
        println(p_io, "```@meta")
        println(p_io, "CurrentModule = Strata")
        println(p_io, "```")
        println(p_io)
        println(p_io, "# $(title)")
        println(p_io)
        println(p_io, "[&larr; Back to Showcase Gallery](index.md)")
        println(p_io)
        println(p_io, desc)
        if haskey(entry, "companion")
            println(p_io)
            println(p_io, entry["companion"])
        end
        if haskey(entry, "live")
            live = _html_escape(_asset_rel(String(entry["live"]), page_asset_prefix))
            println(p_io)
            println(p_io, "```@raw html")
            println(p_io, "<a class=\"sg-gallery-cta\" href=\"$(live)\">Run live demo &rarr;</a>")
            println(p_io, "```")
        end
        println(p_io)
        println(p_io, "```@raw html")
        println(p_io, "<video autoplay loop muted playsinline controls preload=\"none\" class=\"sg-gallery-video\"$(v_attrs) poster=\"$(poster_rel)\">")
        println(p_io, "  <source src=\"$(video_rel)\" type=\"video/mp4\" />")
        println(p_io, "</video>")
        println(p_io, "```")
        println(p_io)
        println(p_io, "## Synced Source: `$(source_rel)`")
        println(p_io)

        for (bi, blk) in enumerate(blocks)
            if bi > 1
                prev_end = blocks[bi - 1].end_line
                if blk.start_line > prev_end + 1
                    println(p_io, "... *(lines $(prev_end + 1)–$(blk.start_line - 1) omitted)*")
                    println(p_io)
                end
            end
            a, b = blk.start_line, blk.end_line
            gh_url = "$(GITHUB_BLOB_BASE)/$(source_rel)#L$(a)-L$(b)"
            slice = join(all_lines[a:b], "\n")
            fence = _markdown_fence(slice)
            println(p_io, "[View lines $(a)–$(b) on GitHub]($(gh_url))")
            println(p_io)
            println(p_io, "$(fence)julia")
            println(p_io, slice)
            println(p_io, fence)
            println(p_io)
        end

        write(joinpath(out_dir, "$(id).md"), String(take!(p_io)))
        push!(nav_pages, title => "gallery/$(id).md")
    end

    return nav_pages
end
