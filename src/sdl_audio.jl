# Zero-allocation, trim-safe SDL2 push-audio mixer (`SDL_QueueAudio`).
# Platform Shell layer: uses SDL2_jll.libsdl2 directly with no `@cfunction` callbacks
# so `juliac --experimental --trim=safe` compiles cleanly.

const SDL_INIT_AUDIO = UInt32(0x00000010)
const AUDIO_S16LSB   = UInt16(0x8010)
const _AUDIO_VOICES  = 32
const _AUDIO_MIX_CAP = 4096

"""
    SDLAudioSpec

C-ABI `SDL_AudioSpec` layout (32 bytes on 64-bit Linux/macOS/Windows) for `SDL_OpenAudioDevice`.
"""
struct SDLAudioSpec
    freq::Cint
    format::UInt16
    channels::UInt8
    silence::UInt8
    samples::UInt16
    padding::UInt16
    size::UInt32
    callback::Ptr{Cvoid}
    userdata::Ptr{Cvoid}
end

"""
    AudioVoice

Active polyphonic mixer voice (`isbits`).
"""
struct AudioVoice
    clip_id::Int32
    pos::Int32
    gain::Float32
    active::Bool
end

"""
    AudioEngine

Zero-allocation per-frame software mixer feeding SDL2's `SDL_QueueAudio` ring.
"""
mutable struct AudioEngine
    dev_id::UInt32
    clips::Vector{Vector{Int16}}
    voices::Vector{AudioVoice}
    mix_buf::Vector{Int16}
    sample_rate::Int32
    muted::Bool
    master_gain::Float32
    next_steal::Int32
end

function _empty_audio_engine(sample_rate::Int32)::AudioEngine
    voices = fill(AudioVoice(Int32(0), Int32(0), 0.0f0, false), _AUDIO_VOICES)
    return AudioEngine(
        UInt32(0), Vector{Int16}[], voices, zeros(Int16, _AUDIO_MIX_CAP),
        sample_rate, false, 0.8f0, Int32(1)
    )
end

"""
    audio_init!(; sample_rate::Int32 = Int32(44100), headless::Bool = false) -> AudioEngine

Initialize the SDL2 push-audio device (`SDL_QueueAudio`). When `headless` is true or
`SDL_AUDIODRIVER`/`SDL_VIDEODRIVER` is `"dummy"`, returns a safe silent mixer without opening hardware.
"""
function audio_init!(; sample_rate::Int32 = Int32(44100), headless::Bool = false)::AudioEngine
    eng = _empty_audio_engine(sample_rate)
    if headless || get(ENV, "SDL_AUDIODRIVER", "") == "dummy" || get(ENV, "SDL_VIDEODRIVER", "") == "dummy"
        return eng
    end
    rc = ccall((:SDL_InitSubSystem, SDL2_jll.libsdl2), Cint, (UInt32,), SDL_INIT_AUDIO)
    rc < Cint(0) && return eng
    want = Ref(SDLAudioSpec(Cint(sample_rate), AUDIO_S16LSB, UInt8(1), UInt8(0),
                            UInt16(1024), UInt16(0), UInt32(0), C_NULL, C_NULL))
    have = Ref(SDLAudioSpec(Cint(0), UInt16(0), UInt8(0), UInt8(0),
                            UInt16(0), UInt16(0), UInt32(0), C_NULL, C_NULL))
    dev = ccall((:SDL_OpenAudioDevice, SDL2_jll.libsdl2), UInt32,
                (Ptr{Cvoid}, Cint, Ref{SDLAudioSpec}, Ref{SDLAudioSpec}, Cint),
                C_NULL, Cint(0), want, have, Cint(0))
    if dev != UInt32(0)
        eng.dev_id = dev
        ccall((:SDL_PauseAudioDevice, SDL2_jll.libsdl2), Cvoid, (UInt32, Cint), dev, Cint(0))
    end
    return eng
end

@inline function _wav_u16(b::Vector{UInt8}, i::Int)::UInt16
    @inbounds return UInt16(b[i]) | (UInt16(b[i + 1]) << 8)
end

@inline function _wav_u32(b::Vector{UInt8}, i::Int)::UInt32
    @inbounds return UInt32(b[i]) | (UInt32(b[i + 1]) << 8) |
                     (UInt32(b[i + 2]) << 16) | (UInt32(b[i + 3]) << 24)
end

"""
    parse_wav_pcm16(bytes::Vector{UInt8}) -> Vector{Int16}

Decode a RIFF/WAVE 16-bit PCM buffer (mono or stereo, downmixed to mono). Returns `Int16[]` on invalid input.
"""
function parse_wav_pcm16(bytes::Vector{UInt8})::Vector{Int16}
    n = length(bytes)
    n < 44 && return Int16[]
    (bytes[1] == 0x52 && bytes[2] == 0x49 && bytes[3] == 0x46 && bytes[4] == 0x46) || return Int16[]
    (bytes[9] == 0x57 && bytes[10] == 0x41 && bytes[11] == 0x56 && bytes[12] == 0x45) || return Int16[]

    channels = UInt16(0)
    bits_per_sample = UInt16(0)
    pos = 13
    while pos + 7 <= n
        c0 = bytes[pos]; c1 = bytes[pos + 1]; c2 = bytes[pos + 2]; c3 = bytes[pos + 3]
        sz = Int(_wav_u32(bytes, pos + 4))
        body = pos + 8
        if c0 == 0x66 && c1 == 0x6d && c2 == 0x74 && c3 == 0x20 && body + 15 <= n # "fmt "
            fmt = _wav_u16(bytes, body)
            fmt == UInt16(1) || return Int16[]
            channels = _wav_u16(bytes, body + 2)
            bits_per_sample = _wav_u16(bytes, body + 14)
        elseif c0 == 0x64 && c1 == 0x61 && c2 == 0x74 && c3 == 0x61 # "data"
            bits_per_sample == UInt16(16) || return Int16[]
            (channels == UInt16(1) || channels == UInt16(2)) || return Int16[]
            avail = min(sz, n - body + 1)
            avail <= 0 && return Int16[]
            if channels == UInt16(1)
                nsamp = avail ÷ 2
                out = Vector{Int16}(undef, nsamp)
                @inbounds for k in 1:nsamp
                    out[k] = reinterpret(Int16, _wav_u16(bytes, body + (k - 1) * 2))
                end
                return out
            else
                nframes = avail ÷ 4
                out = Vector{Int16}(undef, nframes)
                @inbounds for k in 1:nframes
                    off = body + (k - 1) * 4
                    l = Int32(reinterpret(Int16, _wav_u16(bytes, off)))
                    r = Int32(reinterpret(Int16, _wav_u16(bytes, off + 2)))
                    out[k] = Int16((l + r) >> 1)
                end
                return out
            end
        end
        pos = body + sz + (sz & 1)
    end
    return Int16[]
end

const _AUDIO_MAX_FILE_BYTES = 67_108_864 # 64 MiB safety cap

function _audio_open_nonblock(path::String)::Ptr{Cvoid}
    (isempty(path) || _platform_has_nul(path)) && return C_NULL
    if Sys.iswindows()
        return ccall(:fopen, Ptr{Cvoid}, (Cstring, Cstring), path, "rb")
    end
    fd = ccall(:open, Cint, (Cstring, Cint, Cint...), path,
               _PLATFORM_O_RDONLY | PLATFORM_O_NONBLOCK | _PLATFORM_O_CLOEXEC)
    fd < Cint(0) && return C_NULL
    if !_png_fd_is_regular(fd)
        ccall(:close, Cint, (Cint,), fd)
        return C_NULL
    end
    fp = ccall(:fdopen, Ptr{Cvoid}, (Cint, Cstring), fd, "rb")
    if fp == C_NULL
        ccall(:close, Cint, (Cint,), fd)
        return C_NULL
    end
    return fp
end

function _audio_read_file(path::String)::Vector{UInt8}
    fp = _audio_open_nonblock(path)
    fp == C_NULL && return UInt8[]
    buf = UInt8[]
    try
        ccall(:fseek, Cint, (Ptr{Cvoid}, Clong, Cint), fp, Clong(0), Cint(2)) == Cint(0) || return UInt8[]
        sz_raw = ccall(:ftell, Clong, (Ptr{Cvoid},), fp)
        (sz_raw <= Clong(0) || sz_raw > Clong(_AUDIO_MAX_FILE_BYTES)) && return UInt8[]
        ccall(:fseek, Cint, (Ptr{Cvoid}, Clong, Cint), fp, Clong(0), Cint(0)) == Cint(0) || return UInt8[]
        sz = Int(sz_raw)
        buf = Vector{UInt8}(undef, sz)
        nread = Int(GC.@preserve buf ccall(:fread, Csize_t, (Ptr{UInt8}, Csize_t, Csize_t, Ptr{Cvoid}),
                                            pointer(buf), Csize_t(1), Csize_t(sz), fp))
        ccall(:ferror, Cint, (Ptr{Cvoid},), fp) != Cint(0) && return UInt8[]
        nread <= 0 && return UInt8[]
        nread < sz && resize!(buf, nread)
        return buf
    finally
        ccall(:fclose, Cint, (Ptr{Cvoid},), fp)
    end
end

"""
    audio_load_wav!(eng::AudioEngine, path::String) -> Int32

Load a 16-bit PCM WAV file into `eng` via non-blocking `open`/`fstat`/`fdopen`/`fread` (`--trim=safe`)
and return its 1-based clip ID (`0` if missing, unreadable, non-regular such as a FIFO/device/directory,
empty, or exceeding 64 MiB).
"""
function audio_load_wav!(eng::AudioEngine, path::String)::Int32
    bytes = _audio_read_file(path)
    isempty(bytes) && return Int32(0)
    samples = parse_wav_pcm16(bytes)
    isempty(samples) && return Int32(0)
    push!(eng.clips, samples)
    return Int32(length(eng.clips))
end

"""
    audio_play!(eng::AudioEngine, clip_id::Int32; gain::Float32 = 1.0f0)

Trigger playback of `clip_id` on an available mixer voice (`0 B` allocation).
"""
function audio_play!(eng::AudioEngine, clip_id::Int32; gain::Float32 = 1.0f0)::Nothing
    (eng.muted || clip_id < Int32(1) || Int(clip_id) > length(eng.clips)) && return nothing
    voices = eng.voices
    @inbounds for i in 1:_AUDIO_VOICES
        if !voices[i].active
            voices[i] = AudioVoice(clip_id, Int32(1), gain, true)
            return nothing
        end
    end
    slot = Int(eng.next_steal)
    @inbounds voices[slot] = AudioVoice(clip_id, Int32(1), gain, true)
    eng.next_steal = Int32(slot >= _AUDIO_VOICES ? 1 : slot + 1)
    return nothing
end

"""
    audio_update!(eng::AudioEngine, dt::Float32)

Mix active voices for `dt` seconds into `eng.mix_buf` and queue to SDL2 (`0 B` allocation).
"""
function audio_update!(eng::AudioEngine, dt::Float32)::Nothing
    nsamp = clamp(unsafe_trunc(Int, round(Float32(eng.sample_rate) * clamp(dt, 0.001f0, 0.05f0))),
                  1, _AUDIO_MIX_CAP)
    buf = eng.mix_buf
    voices = eng.voices
    clips = eng.clips
    mg = eng.muted ? 0.0f0 : eng.master_gain

    @inbounds for s in 1:nsamp
        acc = Int32(0)
        for v_idx in 1:_AUDIO_VOICES
            v = voices[v_idx]
            !v.active && continue
            clip = clips[Int(v.clip_id)]
            p = Int(v.pos)
            if p > length(clip)
                voices[v_idx] = AudioVoice(Int32(0), Int32(0), 0.0f0, false)
                continue
            end
            sc = v.gain * mg
            acc += unsafe_trunc(Int32, Float32(clip[p]) * sc)
            np = p + 1
            if np > length(clip)
                voices[v_idx] = AudioVoice(Int32(0), Int32(0), 0.0f0, false)
            else
                voices[v_idx] = AudioVoice(v.clip_id, Int32(np), v.gain, true)
            end
        end
        buf[s] = Int16(clamp(acc, Int32(-32767), Int32(32767)))
    end

    if eng.dev_id != UInt32(0)
        queued = ccall((:SDL_GetQueuedAudioSize, SDL2_jll.libsdl2), UInt32, (UInt32,), eng.dev_id)
        if queued <= UInt32(16384)
            GC.@preserve buf begin
                ccall((:SDL_QueueAudio, SDL2_jll.libsdl2), Cint,
                      (UInt32, Ptr{Int16}, UInt32),
                      eng.dev_id, pointer(buf), UInt32(nsamp * 2))
            end
        end
    end
    return nothing
end

"""
    audio_shutdown!(eng::AudioEngine)

Close the SDL2 audio device if open.
"""
function audio_shutdown!(eng::AudioEngine)::Nothing
    if eng.dev_id != UInt32(0)
        if ccall((:SDL_WasInit, SDL2_jll.libsdl2), UInt32, (UInt32,), SDL_INIT_AUDIO) != UInt32(0)
            ccall((:SDL_CloseAudioDevice, SDL2_jll.libsdl2), Cvoid, (UInt32,), eng.dev_id)
        end
        eng.dev_id = UInt32(0)
    end
    return nothing
end
