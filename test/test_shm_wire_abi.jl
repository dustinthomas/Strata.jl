using Test
using Strata

const _ABI_ROOT = normpath(joinpath(@__DIR__, ".."))
const _ABI_HEADER_PATH = joinpath(_ABI_ROOT, "bindings", "c", "strata_shm.h")
const _ABI_PROTOCOL_PATH = joinpath(_ABI_ROOT, "src", "shm_protocol.jl")

function _parse_c_int_expr(raw::AbstractString, env::Dict{String, UInt64})::Union{Nothing, UInt64}
    s = strip(replace(String(raw), r"/\*.*?\*/" => ""))
    haskey(env, s) && return env[s]

    m_shift = match(r"^\(UINT64_C\((\d+)\)\s*<<\s*(\d+)\)$", s)
    if m_shift !== nothing
        return parse(UInt64, m_shift.captures[1]) << parse(Int, m_shift.captures[2])
    end

    m_u64c = match(r"^UINT(?:32|64)_C\((0x[0-9a-fA-F]+|\d+)\)$", s)
    if m_u64c !== nothing
        return parse(UInt64, m_u64c.captures[1])
    end

    m_hex = match(r"^0x[0-9a-fA-F]+$", s)
    if m_hex !== nothing
        return parse(UInt64, s)
    end

    m_dec = match(r"^\d+$", s)
    if m_dec !== nothing
        return parse(UInt64, s)
    end

    return nothing
end

function _parse_header_defines(text::String)::Dict{String, UInt64}
    defs = Dict{String, UInt64}()
    for raw_line in eachline(IOBuffer(text))
        line = strip(replace(raw_line, r"/\*.*?\*/" => ""))
        m = match(r"^#define\s+(STRATA_SHM_[A-Z0-9_]+)\s+(.+)$", line)
        m === nothing && continue
        name = String(m.captures[1])
        val = _parse_c_int_expr(m.captures[2], defs)
        val !== nothing && (defs[name] = val)
    end
    return defs
end

function _parse_header_enums(text::String)::Dict{String, UInt64}
    enums = Dict{String, UInt64}()
    for m_block in eachmatch(r"typedef\s+enum\s+\w+\s*\{(.*?)\}\s*\w+\s*;"s, text)
        for raw_line in eachline(IOBuffer(m_block.captures[1]))
            line = strip(replace(raw_line, r"/\*.*?\*/" => ""))
            isempty(line) && continue
            m = match(r"^(STRATA_SHM_[A-Z0-9_]+)\s*=\s*(0x[0-9a-fA-F]+|\d+)\s*,?$", line)
            m === nothing && continue
            enums[String(m.captures[1])] = parse(UInt64, m.captures[2])
        end
    end
    return enums
end

function _parse_header_static_asserts(text::String, defs::Dict{String, UInt64})
    sizeof_asserts = Dict{String, UInt64}()
    offset_asserts = Dict{Tuple{String, String}, UInt64}()
    for m in eachmatch(r"STRATA_SHM_STATIC_ASSERT\(\s*sizeof\((\w+)\)\s*==\s*([^,]+),", text)
        val = _parse_c_int_expr(m.captures[2], defs)
        val !== nothing && (sizeof_asserts[String(m.captures[1])] = val)
    end
    for m in eachmatch(r"STRATA_SHM_STATIC_ASSERT\(\s*offsetof\((\w+)\s*,\s*(\w+)\)\s*==\s*([^,]+),", text)
        val = _parse_c_int_expr(m.captures[3], defs)
        val !== nothing && (offset_asserts[(String(m.captures[1]), String(m.captures[2]))] = val)
    end
    return (sizeof_asserts, offset_asserts)
end

function _parse_julia_shm_off_names(proto_text::String)::Set{String}
    out = Set{String}()
    for m in eachmatch(r"const\s+(SHM_OFF_[A-Z0-9_]+)\s*=", proto_text)
        push!(out, String(m.captures[1]))
    end
    return out
end

function _parse_julia_rpc_off_names(proto_text::String)::Set{String}
    out = Set{String}()
    for m in eachmatch(r"const\s+(SHM_RPC_OFF_[A-Z0-9_]+)\s*=", proto_text)
        push!(out, String(m.captures[1]))
    end
    return out
end

function _find_first_tool(candidates::Tuple{Vararg{String}})::Union{Nothing, String}
    for c in candidates
        p = Sys.which(c)
        p !== nothing && return p
    end
    return nothing
end

function _c_probe_source()::String
    return """
    #include <stdio.h>
    #include <string.h>
    #include "strata_shm.h"

    static int check_layout(const strata_shm_spec_t *spec,
                            int64_t exp_total,
                            int64_t exp_cmd_off,
                            int64_t exp_log_off,
                            int64_t exp_s0,
                            int64_t exp_s1,
                            int64_t exp_s2,
                            int64_t exp_table_off,
                            int64_t exp_rpc_off) {
        strata_shm_layout_t lay;
        if (!strata_shm_compute_layout(spec, &lay)) return 1;
        if (lay.total_bytes != exp_total) return 2;
        if (lay.cmd_ring_offset != exp_cmd_off) return 3;
        if (lay.log_ring_offset != exp_log_off) return 4;
        if (lay.slot_offsets[0] != exp_s0) return 5;
        if (lay.slot_offsets[1] != exp_s1) return 6;
        if (lay.slot_offsets[2] != exp_s2) return 7;
        if (lay.table_off != exp_table_off) return 8;
        if (lay.rpc_off != exp_rpc_off) return 9;
        return 0;
    }

    int main(void) {
        strata_shm_spec_t s1 = {8, 2, 64, 32, 32, 256, 8, 0, 0, 0, 32, 0};
        if (check_layout(&s1, 18368, 320, 832, 1088, 6848, 12608, 0, 0) != 0) return 10;

        strata_shm_spec_t s2 = {16, 2, 256, 64, 64, 1024, 16, 0, 4, 3, 24, 2};
        if (check_layout(&s2, 71040, 320, 1344, 2368, 25088, 47808, 70528, 70912) != 0) return 11;

        strata_shm_layout_t lay1;
        strata_shm_compute_layout(&s1, &lay1);
        if (!strata_shm_validate_header(STRATA_SHM_MAGIC, STRATA_SHM_VERSION, (uint64_t)lay1.total_bytes, &s1)) return 12;
        if (strata_shm_validate_header(STRATA_SHM_MAGIC ^ 1ULL, STRATA_SHM_VERSION, (uint64_t)lay1.total_bytes, &s1)) return 13;
        if (strata_shm_validate_header(STRATA_SHM_MAGIC, 2ULL, (uint64_t)lay1.total_bytes, &s1)) return 14;
        if (strata_shm_validate_header(STRATA_SHM_MAGIC, STRATA_SHM_VERSION, (uint64_t)(lay1.total_bytes - 1), &s1)) return 15;

        int32_t w = 0;
        uint64_t seq = 0;
        /* Legacy host r1 == 0 */
        if (!strata_shm_recover_worker_slot(0, (7ULL << 2) | 2ULL, &w, &seq) || w != 1 || seq != 7) return 20;
        /* Valid (r1=3, m=1) -> w0=0 -> w=1 */
        if (!strata_shm_recover_worker_slot(3, (9ULL << 2) | 1ULL, &w, &seq) || w != 1 || seq != 9) return 21;
        /* Valid (r1=1, m=2) -> w0=1 -> w=2 */
        if (!strata_shm_recover_worker_slot(1, (11ULL << 2) | 2ULL, &w, &seq) || w != 2 || seq != 11) return 22;
        /* Torn r0 == m */
        if (strata_shm_recover_worker_slot(1, 0ULL, &w, &seq)) return 23;
        if (strata_shm_recover_worker_slot(2, 1ULL, &w, &seq)) return 24;
        /* Out of range */
        if (strata_shm_recover_worker_slot(4, 1ULL, &w, &seq)) return 25;
        if (strata_shm_recover_worker_slot(1, 3ULL, &w, &seq)) return 26;

        if (strata_shm_is_alive(0, 100, 50)) return 30;
        if (!strata_shm_is_alive(100, 90, 50)) return 31;
        if (!strata_shm_is_alive(100, 150, 50)) return 32;
        if (strata_shm_is_alive(100, 151, 50)) return 33;

        return 0;
    }
    """
end

@testset "ShmBridge Wire Format ABI & Header Drift" begin
    @test isfile(_ABI_HEADER_PATH)
    @test isfile(_ABI_PROTOCOL_PATH)

    hdr_text = read(_ABI_HEADER_PATH, String)
    proto_text = read(_ABI_PROTOCOL_PATH, String)

    defs = _parse_header_defines(hdr_text)
    enums = _parse_header_enums(hdr_text)
    sizeof_asserts, offset_asserts = _parse_header_static_asserts(hdr_text, defs)

    @testset "Scalar constants match Julia" begin
        @test defs["STRATA_SHM_MAGIC"] == Strata.SHM_MAGIC
        @test defs["STRATA_SHM_VERSION"] == UInt64(Strata.SHM_VERSION)
        @test defs["STRATA_SHM_HEADER_BYTES"] == UInt64(Strata.SHM_HEADER_BYTES)
        @test defs["STRATA_SHM_DIRTY_BIT"] == Strata._SHM_DIRTY_BIT
        @test defs["STRATA_SHM_IDX_MASK"] == Strata._SHM_IDX_MASK
        @test defs["STRATA_SHM_SEQ_MASK"] == Strata._SHM_SEQ_MASK

        @test defs["STRATA_SHM_MAX_SCALARS"] == UInt64(Strata.SHM_MAX_SCALARS)
        @test defs["STRATA_SHM_MAX_SERIES"] == UInt64(Strata.SHM_MAX_SERIES)
        @test defs["STRATA_SHM_MAX_SERIES_LEN"] == UInt64(Strata.SHM_MAX_SERIES_LEN)
        @test defs["STRATA_SHM_MAX_TEX_DIM"] == UInt64(Strata.SHM_MAX_TEX_DIM)
        @test defs["STRATA_SHM_MAX_LOG_CAP_BYTES"] == UInt64(Strata.SHM_MAX_LOG_CAP_BYTES)
        @test defs["STRATA_SHM_MAX_CMD_RING_CAP"] == UInt64(Strata.SHM_MAX_CMD_RING_CAP)
        @test defs["STRATA_SHM_RPC_SLOT_BYTES"] == UInt64(Strata.SHM_RPC_SLOT_BYTES)
    end

    @testset "Header & RPC offsets match Julia (bidirectional)" begin
        jl_shm_offs = _parse_julia_shm_off_names(proto_text)
        c_shm_offs = Set(k for k in keys(defs) if startswith(k, "STRATA_SHM_OFF_"))
        @test Set("STRATA_" * n for n in jl_shm_offs) == c_shm_offs
        for jl_name in jl_shm_offs
            c_name = "STRATA_" * jl_name
            @test defs[c_name] == UInt64(getfield(Strata, Symbol(jl_name)))
        end

        jl_rpc_offs = _parse_julia_rpc_off_names(proto_text)
        c_rpc_offs = Set(k for k in keys(defs) if startswith(k, "STRATA_SHM_RPC_OFF_"))
        @test Set("STRATA_" * n for n in jl_rpc_offs) == c_rpc_offs
        for jl_name in jl_rpc_offs
            c_name = "STRATA_" * jl_name
            @test defs[c_name] == UInt64(getfield(Strata, Symbol(jl_name)))
        end
    end

    @testset "Enums match Julia (bidirectional)" begin
        expected_enums = Dict{String, UInt64}(
            "STRATA_SHM_HOST" => UInt64(SHM_HOST),
            "STRATA_SHM_WORKER" => UInt64(SHM_WORKER),
            "STRATA_SHM_CMD_NONE" => UInt64(SHM_CMD_NONE),
            "STRATA_SHM_CMD_SET_PARAM" => UInt64(SHM_CMD_SET_PARAM),
            "STRATA_SHM_CMD_ACTION" => UInt64(SHM_CMD_ACTION),
            "STRATA_SHM_CMD_TRIGGER_GC" => UInt64(SHM_CMD_TRIGGER_GC),
            "STRATA_SHM_CMD_RESET" => UInt64(SHM_CMD_RESET),
            "STRATA_SHM_CMD_SHUTDOWN" => UInt64(SHM_CMD_SHUTDOWN),
            "STRATA_SHM_STATUS_BOOTING" => UInt64(SHM_STATUS_BOOTING),
            "STRATA_SHM_STATUS_READY" => UInt64(SHM_STATUS_READY),
            "STRATA_SHM_STATUS_BUSY_GC" => UInt64(SHM_STATUS_BUSY_GC),
            "STRATA_SHM_STATUS_STOPPED" => UInt64(SHM_STATUS_STOPPED),
            "STRATA_SHM_RPC_IDLE" => UInt64(RPC_IDLE),
            "STRATA_SHM_RPC_RUNNING" => UInt64(RPC_RUNNING),
            "STRATA_SHM_RPC_DONE" => UInt64(RPC_DONE),
            "STRATA_SHM_RPC_FAILED" => UInt64(RPC_FAILED),
            "STRATA_SHM_RPC_CANCELLED" => UInt64(RPC_CANCELLED),
        )
        @test keys(enums) == keys(expected_enums)
        for (k, v) in expected_enums
            @test enums[k] == v
        end
    end

    @testset "Struct sizes and field offsets match Julia" begin
        @test sizeof_asserts["strata_shm_spec_t"] == UInt64(sizeof(ShmSpec))
        for (idx, fname) in enumerate(fieldnames(ShmSpec))
            @test offset_asserts[("strata_shm_spec_t", String(fname))] == UInt64(fieldoffset(ShmSpec, idx))
        end

        @test sizeof_asserts["strata_shm_command_t"] == UInt64(sizeof(ShmCommand))
        for (idx, fname) in enumerate(fieldnames(ShmCommand))
            @test offset_asserts[("strata_shm_command_t", String(fname))] == UInt64(fieldoffset(ShmCommand, idx))
        end

        @test sizeof_asserts["strata_shm_slot_meta_t"] == UInt64(sizeof(ShmSlotMeta))
        for (idx, fname) in enumerate(fieldnames(ShmSlotMeta))
            @test offset_asserts[("strata_shm_slot_meta_t", String(fname))] == UInt64(fieldoffset(ShmSlotMeta, idx))
        end

        @test sizeof_asserts["strata_shm_header_t"] == UInt64(Strata.SHM_HEADER_BYTES)
        header_fields = (
            ("magic", Strata.SHM_OFF_MAGIC),
            ("version", Strata.SHM_OFF_VERSION),
            ("total_bytes", Strata.SHM_OFF_TOTAL_BYTES),
            ("triple_state", Strata.SHM_OFF_TRIPLE_STATE),
            ("host_hb_ns", Strata.SHM_OFF_HOST_HB_NS),
            ("worker_hb_ns", Strata.SHM_OFF_WORKER_HB_NS),
            ("worker_pid", Strata.SHM_OFF_WORKER_PID),
            ("worker_status", Strata.SHM_OFF_WORKER_STATUS),
            ("host_read_slot", Strata.SHM_OFF_HOST_READ_SLOT),
            ("cmd_head", Strata.SHM_OFF_CMD_HEAD),
            ("cmd_tail", Strata.SHM_OFF_CMD_TAIL),
            ("log_head", Strata.SHM_OFF_LOG_HEAD),
            ("log_tail", Strata.SHM_OFF_LOG_TAIL),
            ("spec", Strata.SHM_OFF_SPEC),
        )
        for (fname, off) in header_fields
            @test offset_asserts[("strata_shm_header_t", fname)] == UInt64(off)
        end

        @test sizeof_asserts["strata_shm_rpc_slot_t"] == UInt64(Strata.SHM_RPC_SLOT_BYTES)
        rpc_fields = (
            ("host_seq", Strata.SHM_RPC_OFF_HOST_SEQ),
            ("req_id", Strata.SHM_RPC_OFF_REQ_ID),
            ("cmd_kind", Strata.SHM_RPC_OFF_CMD_KIND),
            ("arg0", Strata.SHM_RPC_OFF_ARG0),
            ("arg1", Strata.SHM_RPC_OFF_ARG1),
            ("cancel_id", Strata.SHM_RPC_OFF_CANCEL_ID),
            ("resp_seq", Strata.SHM_RPC_OFF_RESP_SEQ),
            ("resp_req_id", Strata.SHM_RPC_OFF_RESP_REQ_ID),
            ("status", Strata.SHM_RPC_OFF_STATUS),
            ("progress", Strata.SHM_RPC_OFF_PROGRESS),
            ("result0", Strata.SHM_RPC_OFF_RESULT0),
            ("result1", Strata.SHM_RPC_OFF_RESULT1),
        )
        for (fname, off) in rpc_fields
            @test offset_asserts[("strata_shm_rpc_slot_t", fname)] == UInt64(off)
        end
    end

    @testset "Golden compute_shm_layout values" begin
        s1 = ShmSpec(n_scalars = 8, n_series = 2, series_len = 64, tex_w = 32, tex_h = 32, log_cap_bytes = 256, cmd_ring_cap = 8)
        l1 = compute_shm_layout(s1)
        @test l1.cmd_ring_offset == 320
        @test l1.log_ring_offset == 832
        @test l1.slot_offsets == (1088, 6848, 12608)
        @test l1.total_bytes == 18368
        @test l1.table_off == 0
        @test l1.rpc_off == 0

        s2 = ShmSpec(n_scalars = 16, n_series = 2, series_len = 256, tex_w = 64, tex_h = 64,
                     log_cap_bytes = 1024, cmd_ring_cap = 16, table_rows = 4, table_cols = 3,
                     table_cell_bytes = 24, rpc_slots = 2)
        l2 = compute_shm_layout(s2)
        @test l2.cmd_ring_offset == 320
        @test l2.log_ring_offset == 1344
        @test l2.slot_offsets == (2368, 25088, 47808)
        @test l2.table_off == 70528
        @test l2.rpc_off == 70912
        @test l2.total_bytes == 71040
    end

    @testset "Optional C11 and C++17 compile-and-run conformance" begin
        inc_dir = joinpath(_ABI_ROOT, "bindings", "c")
        cc = _find_first_tool(("cc", "gcc", "clang"))
        cxx = _find_first_tool(("c++", "g++", "clang++"))

        if cc !== nothing
            mktempdir() do tmp
                c_src = joinpath(tmp, "abi_probe.c")
                c_bin = joinpath(tmp, Sys.iswindows() ? "abi_probe_c.exe" : "abi_probe_c")
                write(c_src, _c_probe_source())
                run(`$cc -std=c11 -Wall -Wextra -Werror -I$inc_dir $c_src -o $c_bin`)
                @test success(`$c_bin`)
            end
        else
            @info "Skipping optional C11 compile-and-run check (no cc/gcc/clang on PATH)"
        end

        if cxx !== nothing
            mktempdir() do tmp
                cpp_src = joinpath(tmp, "abi_probe.cpp")
                cpp_bin = joinpath(tmp, Sys.iswindows() ? "abi_probe_cpp.exe" : "abi_probe_cpp")
                write(cpp_src, _c_probe_source())
                run(`$cxx -std=c++17 -Wall -Wextra -Werror -I$inc_dir $cpp_src -o $cpp_bin`)
                @test success(`$cpp_bin`)
            end
        else
            @info "Skipping optional C++17 compile-and-run check (no c++/g++/clang++ on PATH)"
        end
    end
end
