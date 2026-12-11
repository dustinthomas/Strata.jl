# Shared CPU Framebuffer -> ffmpeg H.264 MP4 & WebP poster encoder for Strata docs/gallery.

function save_webp!(path::String, fb::Framebuffer; quality::Int = 90)::Nothing
    w = Int(fb.width)
    h = Int(fb.height)
    mkpath(dirname(path))
    cmd = `ffmpeg -y -loglevel error -f rawvideo -pix_fmt bgra -s $(w)x$(h) -i pipe:0 -frames:v 1 -vf setsar=1 -c:v libwebp -quality $(quality) -compression_level 6 -fflags +bitexact $path`
    open(cmd, "w") do io
        write(io, fb.pixels)
    end
    (isfile(path) && filesize(path) > 500) || error("Invalid WebP output: $path")
    println("  [WEBP] ", basename(path), " (", w, "x", h, ", ", round(filesize(path) / 1024; digits = 1), " KiB)")
    return nothing
end

function record_mp4!(
    path::String,
    w::Int,
    h::Int,
    nframes::Int,
    render_frame_fn!::F;
    fps::Int = 24,
    crf::Int = 22,
    preset::String = "medium",
    poster_path::Union{Nothing, String} = nothing,
    poster_frame::Int = 0,
    poster_quality::Int = 90,
)::Nothing where {F}
    @assert iseven(w) && iseven(h) "yuv420p requires even dimensions"
    mkpath(dirname(path))
    fb = Framebuffer(w, h)
    list = DrawList(32768)
    cmd = `ffmpeg -y -loglevel error -f rawvideo -pix_fmt bgra -s $(w)x$(h) -r $(fps) -i pipe:0 -vf scale=out_color_matrix=bt709:flags=lanczos,setsar=1 -c:v libx264 -preset $(preset) -crf $(crf) -pix_fmt yuv420p -colorspace bt709 -color_primaries bt709 -color_trc bt709 -movflags +faststart -fflags +bitexact $path`
    open(cmd, "w") do io
        for fi in 1:nframes
            render_frame_fn!(fb, list, fi)
            write(io, fb.pixels)
            if poster_path !== nothing && fi == poster_frame
                save_webp!(poster_path, fb; quality = poster_quality)
            end
        end
    end
    (isfile(path) && filesize(path) > 4000) || error("Invalid MP4 output: $path")
    println("  [MP4] ", basename(path), " (", w, "x", h, ", ", nframes, " frames @ ", fps, "fps, ", round(filesize(path) / 1024; digits = 1), " KiB)")
    return nothing
end
