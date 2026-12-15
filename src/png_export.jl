# Pure-Julia Zero-Dependency Trim-Safe PNG Exporter (Adapter Layer).
# Uses uncompressed zlib stored blocks + IEEE CRC32 + Adler-32 + libc fopen/fwrite/fclose.

function _png_crc32_update(crc::UInt32, data::AbstractVector{UInt8}, start_i::Int, len::Int)::UInt32
    @inbounds for i in start_i:(start_i + len - 1)
        crc ⊻= UInt32(data[i])
        for _ in 1:8
            crc = (crc & UInt32(1)) != UInt32(0) ? ((crc >> 1) ⊻ UInt32(0xedb88320)) : (crc >> 1)
        end
    end
    return crc
end

function _png_crc32(data::AbstractVector{UInt8}, start_i::Int, len::Int)::UInt32
    return ~_png_crc32_update(UInt32(0xffffffff), data, start_i, len)
end

function _png_adler32(data::AbstractVector{UInt8})::UInt32
    s1 = UInt32(1)
    s2 = UInt32(0)
    modv = UInt32(65521)
    @inbounds for b in data
        s1 = (s1 + UInt32(b)) % modv
        s2 = (s2 + s1) % modv
    end
    return (s2 << 16) | s1
end

@inline function _png_put_be32!(buf::Vector{UInt8}, off::Int, v::UInt32)::Nothing
    @inbounds begin
        buf[off]     = UInt8((v >> 24) & 0xff)
        buf[off + 1] = UInt8((v >> 16) & 0xff)
        buf[off + 2] = UInt8((v >> 8) & 0xff)
        buf[off + 3] = UInt8(v & 0xff)
    end
    return nothing
end

function _png_write_chunk(fp::Ptr{Cvoid}, tag::NTuple{4, UInt8}, payload::Vector{UInt8})::Bool
    plen = length(payload)
    hdr = UInt8[0, 0, 0, 0, tag[1], tag[2], tag[3], tag[4]]
    _png_put_be32!(hdr, 1, UInt32(plen))
    # Compute CRC32 over tag (4 bytes) + payload
    crc_buf = Vector{UInt8}(undef, 4 + plen)
    @inbounds for i in 1:4; crc_buf[i] = tag[i]; end
    @inbounds for i in 1:plen; crc_buf[4 + i] = payload[i]; end
    crc = _png_crc32(crc_buf, 1, 4 + plen)
    crc_bytes = UInt8[
        UInt8((crc >> 24) & 0xff), UInt8((crc >> 16) & 0xff),
        UInt8((crc >> 8) & 0xff), UInt8(crc & 0xff),
    ]
    w1 = GC.@preserve hdr ccall(:fwrite, Csize_t, (Ptr{UInt8}, Csize_t, Csize_t, Ptr{Cvoid}), pointer(hdr), Csize_t(1), Csize_t(8), fp)
    w2 = plen == 0 ? Csize_t(0) : (GC.@preserve payload ccall(:fwrite, Csize_t, (Ptr{UInt8}, Csize_t, Csize_t, Ptr{Cvoid}), pointer(payload), Csize_t(1), Csize_t(plen), fp))
    w3 = GC.@preserve crc_bytes ccall(:fwrite, Csize_t, (Ptr{UInt8}, Csize_t, Csize_t, Ptr{Cvoid}), pointer(crc_bytes), Csize_t(1), Csize_t(4), fp)
    return w1 == Csize_t(8) && w2 == Csize_t(plen) && w3 == Csize_t(4)
end

"""
    export_png(path::String, pixels::Vector{UInt32}, width::Int, height::Int) -> Bool
    export_png(path::String, fb::Framebuffer) -> Bool
    export_png(path::String, tex::Texture2D) -> Bool

Write an ARGB8888 pixel buffer, [`Framebuffer`](@ref), or [`Texture2D`](@ref) to a PNG file at `path`.
Uses pure-Julia uncompressed zlib stored blocks + `libc` `fopen`/`fwrite`/`fclose` (`--trim=safe`).
"""
function export_png(path::String, pixels::Vector{UInt32}, width::Int, height::Int)::Bool
    (isempty(path) || width <= 0 || height <= 0 || length(pixels) < width * height) && return false
    fp = ccall(:fopen, Ptr{Cvoid}, (Cstring, Cstring), path, "wb")
    fp == C_NULL && return false

    ok = false
    try
        sig = UInt8[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]
        wsig = GC.@preserve sig ccall(:fwrite, Csize_t, (Ptr{UInt8}, Csize_t, Csize_t, Ptr{Cvoid}), pointer(sig), Csize_t(1), Csize_t(8), fp)
        wsig == Csize_t(8) || return false

        ihdr = zeros(UInt8, 13)
        _png_put_be32!(ihdr, 1, UInt32(width))
        _png_put_be32!(ihdr, 5, UInt32(height))
        @inbounds begin
            ihdr[9]  = UInt8(8) # bit depth
            ihdr[10] = UInt8(6) # RGBA
        end
        _png_write_chunk(fp, (UInt8('I'), UInt8('H'), UInt8('D'), UInt8('R')), ihdr) || return false

        # Scanlines: filter byte 0x00 + RGBA
        stride = 1 + width * 4
        raw = Vector{UInt8}(undef, height * stride)
        @inbounds for y in 0:(height - 1)
            row_off = y * stride
            raw[row_off + 1] = 0x00
            p_off = y * width
            for x in 1:width
                px = pixels[p_off + x]
                o = row_off + 1 + (x - 1) * 4
                raw[o + 1] = UInt8((px >> 16) & 0xff) # R
                raw[o + 2] = UInt8((px >> 8) & 0xff)  # G
                raw[o + 3] = UInt8(px & 0xff)         # B
                raw[o + 4] = UInt8((px >> 24) & 0xff) # A
            end
        end

        # Zlib stored blocks (max 65535 bytes per block)
        nraw = length(raw)
        nblocks = max(1, cld(nraw, 65535))
        idat = Vector{UInt8}(undef, 2 + nraw + nblocks * 5 + 4)
        @inbounds idat[1] = 0x78
        @inbounds idat[2] = 0x01
        pos = 3
        src = 1
        while src <= nraw
            blk = min(65535, nraw - src + 1)
            last = (src + blk - 1) >= nraw
            nblk = UInt16(blk) ⊻ 0xffff
            @inbounds begin
                idat[pos]     = last ? 0x01 : 0x00
                idat[pos + 1] = UInt8(blk & 0xff)
                idat[pos + 2] = UInt8((blk >> 8) & 0xff)
                idat[pos + 3] = UInt8(nblk & 0xff)
                idat[pos + 4] = UInt8((nblk >> 8) & 0xff)
            end
            pos += 5
            @inbounds for k in 0:(blk - 1)
                idat[pos + k] = raw[src + k]
            end
            pos += blk
            src += blk
        end
        _png_put_be32!(idat, pos, _png_adler32(raw))
        _png_write_chunk(fp, (UInt8('I'), UInt8('D'), UInt8('A'), UInt8('T')), idat) || return false
        _png_write_chunk(fp, (UInt8('I'), UInt8('E'), UInt8('N'), UInt8('D')), UInt8[]) || return false
        ok = true
    finally
        ok = (ccall(:fclose, Cint, (Ptr{Cvoid},), fp) == Cint(0)) && ok
    end
    return ok
end

export_png(path::String, fb::Framebuffer)::Bool =
    export_png(path, fb.pixels, Int(fb.width), Int(fb.height))

export_png(path::String, tex::Texture2D)::Bool =
    export_png(path, tex.pixels, Int(tex.width), Int(tex.height))

"""
    export_plot_png(path::String, series::Vector{PlotSeriesView}, cfg::PlotConfig, state::PlotState, atlas::SDFFontAtlas; width = 960, height = 540, theme = dark_theme()) -> Bool

Render a Plot v4 chart offscreen at `width × height` into a temporary [`Framebuffer`](@ref) and save it as a PNG at `path` (`--trim=safe`).
"""
function export_plot_png(path::String, series::Vector{PlotSeriesView},
                         cfg::PlotConfig, state::PlotState, atlas::SDFFontAtlas;
                         width::Int = 960, height::Int = 540,
                         theme::Theme = dark_theme())::Bool
    (isempty(path) || width <= 0 || height <= 0) && return false
    fb = Framebuffer(width, height)
    list = DrawList(16384)
    buf = LayoutBuffer(4)
    clear!(fb, theme.bg)
    req = PlotRenderReq(state, series, cfg, PlotLinkGroup(), false)
    _emit_plot!(list, buf, atlas, theme, Rect(0.0f0, 0.0f0, Float32(width), Float32(height)), req)
    execute!(fb, list, atlas)
    return export_png(path, fb)
end

"""
    export_plot_png!(path::String, series::Vector{PlotSeriesView}, cfg::PlotConfig, state::PlotState, atlas::SDFFontAtlas; width = 960, height = 540, theme = dark_theme()) -> Bool

Deprecated name for [`export_plot_png`](@ref). Forwards the same arguments and emits one deprecation warning.
"""
function export_plot_png!(path::String, series::Vector{PlotSeriesView},
                          cfg::PlotConfig, state::PlotState, atlas::SDFFontAtlas;
                          width::Int = 960, height::Int = 540,
                          theme::Theme = dark_theme())::Bool
    Base.depwarn("`export_plot_png!` is deprecated, use `export_plot_png` instead.", :export_plot_png!)
    return export_plot_png(path, series, cfg, state, atlas; width, height, theme)
end
