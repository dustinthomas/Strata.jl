function _rd(p::String)::Vector{UInt8}
    fp = ccall(:fopen, Ptr{Cvoid}, (Cstring, Cstring), p, "rb")
    fp == C_NULL && error("Unable to open probe PNG")
    buf = Vector{UInt8}(undef, 4096)
    n = Int(GC.@preserve buf ccall(:fread, Csize_t, (Ptr{UInt8}, Csize_t, Csize_t, Ptr{Cvoid}), pointer(buf), Csize_t(1), Csize_t(4096), fp))
    ccall(:fclose, Cint, (Ptr{Cvoid},), fp)
    resize!(buf, n)
    return buf
end

function _mk_probe_dir(parent::String)::String
    if Sys.iswindows()
        return mktempdir(parent; prefix = "strata_png_probe_")
    end
    tmpl = parent * "/strata_png_probe_XXXXXX\0"
    buf = Vector{UInt8}(codeunits(tmpl))
    ptr = GC.@preserve buf ccall(:mkdtemp, Ptr{UInt8}, (Ptr{UInt8},), pointer(buf))
    ptr == C_NULL && return ""
    return unsafe_string(ptr)
end

function _rm_probe_dir(dir::String)::Nothing
    isempty(dir) && return nothing
    if Sys.iswindows()
        rm(dir; recursive = true, force = true)
    else
        ccall(:rmdir, Cint, (Cstring,), dir)
    end
    return nothing
end

using Strata

function (@main)(args::Vector{String})::Cint
    t = Texture2D(4, 3)
    for y in 1:3, x in 1:4
        texture_set_pixel!(t, x, y, rgba(x * 30, y * 40, 50, 255))
    end
    dir = _mk_probe_dir(platform_temp_dir())
    isempty(dir) && return Cint(7)
    p = dir * "/probe.png"
    try
        export_png(p, t) || return Cint(1)
        a = load_png(p; max_pixels = 12, max_raw = 51)
        a.pixels == t.pixels || return Cint(2)

        sub = load_png(SubString(p, 1); max_pixels = Int32(12), max_raw = UInt32(51))
        sub.pixels == t.pixels || return Cint(3)

        ok_px = false
        try
            load_png(p; max_pixels = 11)
        catch e
            ok_px = e isa ErrorException
        end
        ok_px || return Cint(4)

        ok_raw = false
        try
            load_png(p; max_raw = 50)
        catch e
            ok_raw = e isa ErrorException
        end
        ok_raw || return Cint(5)

        bytes = _rd(p)
        b = load_png(bytes; max_pixels = 12, max_raw = 51)
        b.pixels == t.pixels || return Cint(6)

        c = load_png(p; max_pixels = 12, max_raw = 51, max_idat = 62)
        c.pixels == t.pixels || return Cint(8)

        d = load_png(bytes; max_pixels = 12, max_raw = 51, max_idat = UInt32(62))
        d.pixels == t.pixels || return Cint(9)

        ok_idat = false
        try
            load_png(p; max_idat = 61)
        catch e
            ok_idat = e isa ErrorException
        end
        ok_idat || return Cint(10)

        ok_idat_b = false
        try
            load_png(bytes; max_idat = 61)
        catch e
            ok_idat_b = e isa ErrorException
        end
        ok_idat_b || return Cint(11)

        bad_crc = copy(bytes)
        bad_crc[length(bad_crc) - 12] ⊻= 0x01 # flip byte in IDAT CRC
        ok_crc_b = false
        try
            load_png(bad_crc)
        catch e
            ok_crc_b = e isa ErrorException
        end
        ok_crc_b || return Cint(12)
        load_png(bad_crc; verify = false).pixels == t.pixels || return Cint(13)

        p_bad = dir * "/probe_bad.png"
        fp_bad = ccall(:fopen, Ptr{Cvoid}, (Cstring, Cstring), p_bad, "wb")
        fp_bad == C_NULL && return Cint(14)
        GC.@preserve bad_crc ccall(:fwrite, Csize_t, (Ptr{UInt8}, Csize_t, Csize_t, Ptr{Cvoid}),
                                   pointer(bad_crc), Csize_t(1), Csize_t(length(bad_crc)), fp_bad)
        ccall(:fclose, Cint, (Ptr{Cvoid},), fp_bad)
        ok_crc_p = false
        try
            load_png(p_bad)
        catch e
            ok_crc_p = e isa ErrorException
        finally
            ccall(:remove, Cint, (Cstring,), p_bad)
        end
        ok_crc_p || return Cint(15)
    finally
        ccall(:remove, Cint, (Cstring,), p)
        _rm_probe_dir(dir)
    end
    println(Core.stdout, "probe ok")
    return Cint(0)
end
