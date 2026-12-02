# Pure-Core Live Julia Codegen & Override Patch Export (M10-S4).
# Zero I/O, zero ccall, zero Framebuffer — every method capped at CC <= 14.

function _cg_sanitize_ident(s::String, fallback::String = "scene")::String
    out = IOBuffer()
    @inbounds for i in 1:ncodeunits(s)
        b = codeunit(s, i)
        ok = (b >= UInt8('a') && b <= UInt8('z')) ||
             (b >= UInt8('A') && b <= UInt8('Z')) ||
             (b >= UInt8('0') && b <= UInt8('9')) || b == UInt8('_')
        write(out, ok ? Char(b) : '_')
    end
    res = String(take!(out))
    isempty(res) && return fallback
    b0 = codeunit(res, 1)
    (b0 >= UInt8('0') && b0 <= UInt8('9')) && return "_" * res
    return res
end

function _cg_julia_str!(io::IOBuffer, s::String)::Nothing
    write(io, '"')
    @inbounds for i in 1:ncodeunits(s)
        b = codeunit(s, i)
        if b == UInt8('\\')
            write(io, "\\\\")
        elseif b == UInt8('"')
            write(io, "\\\"")
        elseif b == UInt8('$')
            write(io, "\\\$")
        elseif b == UInt8('\n')
            write(io, "\\n")
        else
            write(io, b)
        end
    end
    write(io, '"')
    return nothing
end

function _cg_pascal(s::String)::String
    clean = _cg_sanitize_ident(s, "Generated")
    return uppercasefirst(clean)
end

function _cg_unique_field_names(scene::DesignScene)::Vector{String}
    n = length(scene.nodes)
    out = Vector{String}(undef, n)
    seen = Set{String}()
    @inbounds for i in 1:n
        nd = scene.nodes[i]
        base = _cg_sanitize_ident(scene.names[nd.name_idx], "w_$(nd.id)")
        cand = base
        if cand in seen
            k = 2
            while string(base, "_", k) in seen
                k += 1
            end
            cand = string(base, "_", k)
        end
        push!(seen, cand)
        out[i] = cand
    end
    return out
end

function _cg_emit_state_fields!(io::IOBuffer, scene::DesignScene, fnames::Vector{String})::Nothing
    @inbounds for i in 1:length(scene.nodes)
        nd = scene.nodes[i]
        k = nd.kind
        fn = fnames[i]
        if k == DW_SLIDER
            write(io, "    ", fn, "::Float32\n")
        elseif k == DW_CHECKBOX || k == DW_TOGGLE
            write(io, "    ", fn, "::Bool\n")
        elseif k == DW_DROPDOWN
            write(io, "    ", fn, "::Int32\n")
        elseif k == DW_TEXT_INPUT
            write(io, "    ", fn, "::TextBuffer\n")
        elseif k == DW_SPINBOX
            write(io, "    ", fn, "::SpinBoxState\n")
        elseif k == DW_PLOT
            write(io, "    ", fn, "::PlotState\n")
        end
    end
    return nothing
end

function _cg_emit_state_defaults!(io::IOBuffer, scene::DesignScene)::Nothing
    first = true
    @inbounds for nd in scene.nodes
        k = nd.kind
        val = if k == DW_SLIDER
            string(nd.default_val, "f0")
        elseif k == DW_CHECKBOX || k == DW_TOGGLE
            nd.default_val >= 0.5f0 ? "true" : "false"
        elseif k == DW_DROPDOWN
            "Int32(1)"
        elseif k == DW_TEXT_INPUT
            "TextBuffer(\"\")"
        elseif k == DW_SPINBOX
            string("SpinBoxState(", Float64(nd.default_val), ")")
        elseif k == DW_PLOT
            "PlotState()"
        else
            ""
        end
        isempty(val) && continue
        first || write(io, ", ")
        write(io, val)
        first = false
    end
    return nothing
end

function _cg_emit_container_open!(io::IOBuffer, ind::String, nd::DesignNode, lbl::String)::Nothing
    k = nd.kind
    write(io, ind)
    if k == DW_VSTACK
        write(io, "begin_vstack!(ui; gap = ", string(nd.gap), "f0, weight = ", string(nd.weight), "f0)\n")
    elseif k == DW_HSTACK
        write(io, "begin_hstack!(ui; gap = ", string(nd.gap), "f0, weight = ", string(nd.weight), "f0)\n")
    elseif k == DW_PANEL
        write(io, "begin_panel!(ui, "); _cg_julia_str!(io, lbl)
        write(io, "; gap = ", string(nd.gap), "f0, weight = ", string(nd.weight), "f0)\n")
    elseif k == DW_GRID
        write(io, "begin_grid!(ui, ", string(Int(nd.cols)), "; gap = ", string(nd.gap), "f0, weight = ", string(nd.weight), "f0)\n")
    else
        write(io, "begin_free_canvas!(ui; width = ", string(nd.w), "f0, height = ", string(nd.h), "f0, weight = ", string(nd.weight), "f0)\n")
    end
    return nothing
end

function _cg_emit_leaf!(io::IOBuffer, ind::String, nd::DesignNode, fn::String, lbl::String)::Nothing
    k = nd.kind
    wid = string("widget_id(\"w_", nd.id, "\")")
    write(io, ind)
    if k == DW_LABEL
        write(io, "ui_label!(ui, "); _cg_julia_str!(io, lbl); write(io, "; size_px = 14.0f0)\n")
    elseif k == DW_BUTTON
        write(io, "ui_button!(ui, ", wid, ", "); _cg_julia_str!(io, lbl); write(io, "; min_w = ", string(nd.w), "f0, height = ", string(nd.h), "f0)\n")
    elseif k == DW_SPACER
        write(io, "ui_spacer!(ui; weight = ", string(max(nd.weight, 1.0f0)), "f0)\n")
    elseif k == DW_PROGRESS
        write(io, "ui_progress!(ui, ", string(nd.default_val), "f0; width = ", string(nd.w), "f0)\n")
    elseif k == DW_METRIC
        write(io, "ui_metric!(ui, "); _cg_julia_str!(io, lbl); write(io, ", ", string(nd.default_val), "f0)\n")
    elseif k == DW_SLIDER
        write(io, "app.", fn, " = ui_slider!(ui, ", wid, ", "); _cg_julia_str!(io, lbl); write(io, ", app.", fn, ", ", string(nd.min_val), "f0, ", string(nd.max_val), "f0)\n")
    elseif k == DW_CHECKBOX
        write(io, "app.", fn, " = ui_checkbox!(ui, ", wid, ", "); _cg_julia_str!(io, lbl); write(io, ", app.", fn, ")\n")
    elseif k == DW_TOGGLE
        write(io, "app.", fn, " = ui_toggle!(ui, ", wid, ", "); _cg_julia_str!(io, lbl); write(io, ", app.", fn, ")\n")
    elseif k == DW_DROPDOWN
        write(io, "app.", fn, " = ui_dropdown!(ui, ", wid, ", app.", fn, ", [\"Option 1\", \"Option 2\"]; width = ", string(nd.w), "f0)\n")
    elseif k == DW_TEXT_INPUT
        write(io, "ui_text_input!(ui, ", wid, ", app.", fn, "; width = ", string(nd.w), "f0, height = ", string(nd.h), "f0)\n")
    elseif k == DW_SPINBOX
        write(io, "app.", fn, ".last_val, _ = ui_spinbox!(ui, ", wid, ", app.", fn, ", app.", fn, ".last_val, ", string(Float64(nd.min_val)), ", ", string(Float64(nd.max_val)), ")\n")
    elseif k == DW_GAUGE
        write(io, "ui_gauge!(ui, ", wid, ", ", string(Float64(nd.default_val)), ", GaugeConfig(; min_val = ", string(Float64(nd.min_val)), ", max_val = ", string(Float64(nd.max_val)), ", label = "); _cg_julia_str!(io, lbl); write(io, "); width = ", string(nd.w), "f0, height = ", string(nd.h), "f0)\n")
    elseif k == DW_PLOT
        write(io, "ui_plot!(ui, ", wid, ", app.", fn, ", PlotSeriesView[], PlotConfig(; title = "); _cg_julia_str!(io, lbl); write(io, "); width = ", string(nd.w), "f0, height = ", string(nd.h), "f0)\n")
    elseif k == DW_LED
        write(io, "ui_led!(ui, "); _cg_julia_str!(io, lbl); write(io, ", STATUS_OK)\n")
    else
        write(io, "ui_label!(ui, "); _cg_julia_str!(io, lbl); write(io, ")\n")
    end
    return nothing
end

function _cg_indent(depth::Int)::String
    buf = IOBuffer()
    for _ in 1:depth
        write(buf, "    ")
    end
    return String(take!(buf))
end

"""
    design_generate_julia(scene::DesignScene) -> String

Generate clean, `0 B/frame` `--trim=safe` Julia source code implementing `scene`.
"""
function design_generate_julia(scene::DesignScene)::String
    _design_sync_ops!(scene)
    fnames = _cg_unique_field_names(scene)
    sname = _cg_sanitize_ident(scene.name, "generated")
    st_name = _cg_pascal(sname) * "State"
    fn_name = "build_" * lowercase(sname) * "_frame!"
    io = IOBuffer()
    write(io, "# Generated by Strata Visual Builder (SGUI1)\n")
    write(io, "mutable struct ", st_name, "\n")
    _cg_emit_state_fields!(io, scene, fnames)
    write(io, "end\n\n")
    write(io, st_name, "() = ", st_name, "(")
    _cg_emit_state_defaults!(io, scene)
    write(io, ")\n\n")
    write(io, "function ", fn_name, "(list::DrawList, app::", st_name, ", ui::UIContext, w::Float32, h::Float32)::Nothing\n")
    write(io, "    reset!(list)\n    begin_frame!(ui, Rect(0.0f0, 0.0f0, w, h), 0.016f0)\n")
    depth = 1
    @inbounds for op in scene.render_ops
        nd = scene.nodes[op.node_idx]
        ind = _cg_indent(depth)
        if op.op == UInt8(0)
            if nd.place == PLACE_FREE
                write(io, ind, "begin_free_item!(ui, ", string(nd.rel_x), "f0, ", string(nd.rel_y), "f0, ", string(nd.w), "f0, ", string(nd.h), "f0)\n")
                depth += 1
                ind = _cg_indent(depth)
            end
            nm = scene.names[nd.name_idx]
            lbl = scene.labels[nd.label_idx]
            if design_is_container(nd.kind)
                _cg_emit_container_open!(io, ind, nd, lbl)
                depth += 1
            else
                _cg_emit_leaf!(io, ind, nd, fnames[op.node_idx], lbl)
            end
        else
            depth = max(depth - 1, 1)
            write(io, _cg_indent(depth), "end_container!(ui)\n")
        end
    end
    write(io, "    end_frame!(ui, list)\n    return nothing\nend\n")
    return String(take!(io))
end

"""
    design_generate_julia!(cb::CodeBuffer, scene::DesignScene) -> String

Generate Julia source code for `scene` via [`design_generate_julia`](@ref) and load it into `cb`.
"""
function design_generate_julia!(cb::CodeBuffer, scene::DesignScene)::String
    src = design_generate_julia(scene)
    code_buffer_replace_keep_view!(cb, src)
    return src
end

"""
    dev_export_override_patch!(cb::CodeBuffer, ui::UIContext) -> String

Emit a Julia override summary for all active [`DevOverride`](@ref)s in `ui.dev.overrides` into `cb`.
"""
function dev_export_override_patch!(cb::CodeBuffer, ui::UIContext)::String
    io = IOBuffer()
    write(io, "# Strata Dev Mode Override Patch\n")
    tbl = ui.dev.overrides
    @inbounds for e in tbl.entries
        e.key == UInt64(0) && continue
        write(io, "dev_set_override!(ui, DevOverride(UInt64(0x", string(e.key; base = 16), "); mask = UInt16(0x",
              string(e.mask; base = 16), "), dx = ", string(e.dx), "f0, dy = ", string(e.dy),
              "f0, fixed_w = ", string(e.fixed_w), "f0, fixed_h = ", string(e.fixed_h), "f0))\n")
    end
    src = String(take!(io))
    code_buffer_replace_keep_view!(cb, src)
    return src
end
