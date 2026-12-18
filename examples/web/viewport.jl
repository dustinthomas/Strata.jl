# Shared CSS-to-drawable conversion for the Wasm hosts.
const _DPR_MAX = 4.0f0
const _EDGE_MAX = Int32(8192)

@inline function _css_ok(v::Int32)::Bool
    return v > Int32(0) && v <= _EDGE_MAX
end

@inline function _dpr_use(dpr::Float32)::Float32
    (isfinite(dpr) && dpr > 0.0f0) || return 0.0f0
    return dpr > _DPR_MAX ? _DPR_MAX : dpr
end

@inline function _phys_edge(css::Int32, dpr::Float32)::Int32
    p = round(Int, Float32(css) * dpr)
    p < 1 && return Int32(0)
    p > Int(_EDGE_MAX) && return _EDGE_MAX
    return Int32(p)
end

@inline function _pack_phys(w::Int32, h::Int32)::Int32
    return Int32((UInt32(w) << 16) | UInt32(h))
end
