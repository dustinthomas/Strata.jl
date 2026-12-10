# Zero-drift Showcase Gallery Markdown generator for Documenter.jl.
# Reads docs/gallery.toml and extracts exact source ranges from examples/*.

using TOML

const GITHUB_BLOB_BASE = "https://github.com/dustinthomas/Strata.jl/blob/master"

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

function _extract_source_slice(repo_root::String, source_rel::String, lines_spec)::Tuple{String, String}
    src_path = joinpath(repo_root, source_rel)
    isfile(src_path) || error("Gallery source file not found: $source_rel")
    all_lines = readlines(src_path)
    n = length(all_lines)
    if lines_spec === nothing
        gh_url = "$(GITHUB_BLOB_BASE)/$(source_rel)"
        return (join(all_lines, "\n"), gh_url)
    end
    length(lines_spec) == 2 || error("Invalid lines range for $source_rel: expected [a, b]")
    a = Int(lines_spec[1])
    b = Int(lines_spec[2])
    (1 <= a <= b <= n) || error("Line range [$a, $b] out of bounds for $source_rel (1..$n)")
    gh_url = "$(GITHUB_BLOB_BASE)/$(source_rel)#L$(a)-L$(b)"
    return (join(all_lines[a:b], "\n"), gh_url)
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

    mkpath(out_dir)
    for existing in readdir(out_dir)
        if endswith(existing, ".md")
            rm(joinpath(out_dir, existing); force = true)
        end
    end

    # Relative path from docs/src/gallery/index.html to docs/src/assets/...
    idx_asset_prefix = "../"
    # Relative path from docs/src/gallery/<id>.html (or <id>/index.html) to docs/src/assets/...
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

    first_entry = scenes[1]
    f_id = String(first_entry["id"])
    f_title = String(first_entry["title"])
    f_desc = String(first_entry["description"])
    f_poster = _asset_rel(String(first_entry["poster"]), idx_asset_prefix)
    f_href = _scene_href(f_id, prettyurls)

    println(idx_io, "```@raw html")
    println(idx_io, "<div class=\"sg-gallery-hero\">")
    println(idx_io, "  <a href=\"$(f_href)\" class=\"sg-gallery-hero-media\">")
    println(idx_io, "    <img src=\"$(f_poster)\" alt=\"$(f_title)\" loading=\"eager\" />")
    println(idx_io, "  </a>")
    println(idx_io, "  <div class=\"sg-gallery-card-body\">")
    println(idx_io, "    <span class=\"sg-gallery-badge\">Featured</span>")
    println(idx_io, "    <h3><a href=\"$(f_href)\">$(f_title)</a></h3>")
    println(idx_io, "    <p>$(f_desc)</p>")
    println(idx_io, "    <a class=\"sg-gallery-cta\" href=\"$(f_href)\">Watch video &amp; view source &rarr;</a>")
    println(idx_io, "  </div>")
    println(idx_io, "</div>")
    println(idx_io, "<div class=\"sg-grid-2\">")
    for entry in scenes[2:end]
        id = String(entry["id"])
        title = String(entry["title"])
        desc = String(entry["description"])
        poster = _asset_rel(String(entry["poster"]), idx_asset_prefix)
        href = _scene_href(id, prettyurls)
        println(idx_io, "  <div class=\"sg-gallery-card\">")
        println(idx_io, "    <a href=\"$(href)\"><img src=\"$(poster)\" alt=\"$(title)\" loading=\"lazy\" /></a>")
        println(idx_io, "    <div class=\"sg-gallery-card-body\">")
        println(idx_io, "      <h3><a href=\"$(href)\">$(title)</a></h3>")
        println(idx_io, "      <p>$(desc)</p>")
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
        title = String(entry["title"])
        desc = String(entry["description"])
        source_rel = String(entry["source"])
        lines_spec = get(entry, "lines", nothing)
        video_rel = _asset_rel(String(entry["video"]), page_asset_prefix)
        poster_rel = _asset_rel(String(entry["poster"]), page_asset_prefix)

        code_slice, gh_url = _extract_source_slice(repo_root, source_rel, lines_spec)
        line_label = lines_spec === nothing ? source_rel : "$(source_rel) (lines $(lines_spec[1])–$(lines_spec[2]))"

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
        println(p_io)
        println(p_io, "```@raw html")
        println(p_io, "<video autoplay loop muted playsinline controls preload=\"none\" poster=\"$(poster_rel)\">")
        println(p_io, "  <source src=\"$(video_rel)\" type=\"video/mp4\" />")
        println(p_io, "</video>")
        println(p_io, "```")
        println(p_io)
        println(p_io, "## Synced Source: `$(line_label)`")
        println(p_io)
        println(p_io, "[View on GitHub]($(gh_url))")
        println(p_io)
        println(p_io, "```julia")
        println(p_io, code_slice)
        println(p_io, "```")

        write(joinpath(out_dir, "$(id).md"), String(take!(p_io)))
        push!(nav_pages, title => "gallery/$(id).md")
    end

    return nav_pages
end
