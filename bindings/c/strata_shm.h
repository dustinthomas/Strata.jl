/*
 * Copyright 2026 Dustin Hess and Strata Contributors
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *     http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */

/*
 * Strata ShmBridge v1 Wire-Format Header (Spec 1.0, SHM_VERSION = 1)
 * Mirrors src/shm_protocol.jl and src/shm_bridge.jl.
 * Compatible with C11 (-std=c11) and C++17 (-std=c++17).
 */

#ifndef STRATA_SHM_H
#define STRATA_SHM_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
#include <atomic>
#else
#include <stdatomic.h>
#endif

#ifdef __cplusplus
#define STRATA_SHM_STATIC_ASSERT(cond, msg) static_assert(cond, msg)
#else
#define STRATA_SHM_STATIC_ASSERT(cond, msg) _Static_assert(cond, msg)
#endif

#ifdef __cplusplus
extern "C" {
#endif

/* -------------------------------------------------------------------------
 * Protocol Constants (mirrors src/shm_protocol.jl & src/shm_bridge.jl)
 * ------------------------------------------------------------------------- */

#define STRATA_SHM_MAGIC UINT64_C(0x5347465853484d31) /* "SGFXSHM1" */
#define STRATA_SHM_VERSION UINT32_C(1)

/* Cache-line-aligned fixed header byte offsets (total header = 320 bytes) */
#define STRATA_SHM_OFF_MAGIC          0
#define STRATA_SHM_OFF_VERSION        8
#define STRATA_SHM_OFF_TOTAL_BYTES    16
#define STRATA_SHM_OFF_TRIPLE_STATE   64
#define STRATA_SHM_OFF_HOST_HB_NS     72
#define STRATA_SHM_OFF_WORKER_HB_NS   80
#define STRATA_SHM_OFF_WORKER_PID     88
#define STRATA_SHM_OFF_WORKER_STATUS  96
#define STRATA_SHM_OFF_HOST_READ_SLOT 104
#define STRATA_SHM_OFF_CMD_HEAD       128
#define STRATA_SHM_OFF_CMD_TAIL       136
#define STRATA_SHM_OFF_LOG_HEAD       192
#define STRATA_SHM_OFF_LOG_TAIL       200
#define STRATA_SHM_OFF_SPEC           256
#define STRATA_SHM_HEADER_BYTES       320

/* Triple-buffer state bit masks */
#define STRATA_SHM_DIRTY_BIT (UINT64_C(1) << 63)
#define STRATA_SHM_IDX_MASK  UINT64_C(3)
#define STRATA_SHM_SEQ_MASK  UINT64_C(0x1fffffffffffffff)

/* ShmSpec validation bounds */
#define STRATA_SHM_MAX_SCALARS          4096
#define STRATA_SHM_MAX_SERIES           64
#define STRATA_SHM_MAX_SERIES_LEN       1048576
#define STRATA_SHM_MAX_TEX_DIM          4096
#define STRATA_SHM_MAX_LOG_CAP_BYTES    1048576
#define STRATA_SHM_MAX_CMD_RING_CAP     4096
#define STRATA_SHM_MAX_TABLE_ROWS       4096
#define STRATA_SHM_MAX_TABLE_COLS       64
#define STRATA_SHM_MIN_TABLE_CELL_BYTES 8
#define STRATA_SHM_MAX_TABLE_CELL_BYTES 256
#define STRATA_SHM_MAX_RPC_SLOTS        256

/* 64-byte single-writer RPC slot wire layout */
#define STRATA_SHM_RPC_SLOT_BYTES      64
#define STRATA_SHM_RPC_OFF_HOST_SEQ    0
#define STRATA_SHM_RPC_OFF_REQ_ID      4
#define STRATA_SHM_RPC_OFF_CMD_KIND    8
#define STRATA_SHM_RPC_OFF_ARG0        12
#define STRATA_SHM_RPC_OFF_ARG1        16
#define STRATA_SHM_RPC_OFF_CANCEL_ID   20
#define STRATA_SHM_RPC_OFF_RESP_SEQ    32
#define STRATA_SHM_RPC_OFF_RESP_REQ_ID 36
#define STRATA_SHM_RPC_OFF_STATUS      40
#define STRATA_SHM_RPC_OFF_PROGRESS    44
#define STRATA_SHM_RPC_OFF_RESULT0     48
#define STRATA_SHM_RPC_OFF_RESULT1     52

/* -------------------------------------------------------------------------
 * Enums
 * ------------------------------------------------------------------------- */

typedef enum strata_shm_role {
    STRATA_SHM_HOST   = 0x00,
    STRATA_SHM_WORKER = 0x01
} strata_shm_role_t;

typedef enum strata_shm_cmd_kind {
    STRATA_SHM_CMD_NONE       = 0x0000,
    STRATA_SHM_CMD_SET_PARAM  = 0x0001,
    STRATA_SHM_CMD_ACTION     = 0x0002,
    STRATA_SHM_CMD_TRIGGER_GC = 0x0003,
    STRATA_SHM_CMD_RESET      = 0x0004,
    STRATA_SHM_CMD_SHUTDOWN   = 0x0005
} strata_shm_cmd_kind_t;

typedef enum strata_shm_status {
    STRATA_SHM_STATUS_BOOTING = 0,
    STRATA_SHM_STATUS_READY   = 1,
    STRATA_SHM_STATUS_BUSY_GC = 2,
    STRATA_SHM_STATUS_STOPPED = 3
} strata_shm_status_t;

typedef enum strata_shm_rpc_status {
    STRATA_SHM_RPC_IDLE      = 0x00,
    STRATA_SHM_RPC_RUNNING   = 0x01,
    STRATA_SHM_RPC_DONE      = 0x02,
    STRATA_SHM_RPC_FAILED    = 0x03,
    STRATA_SHM_RPC_CANCELLED = 0x04
} strata_shm_rpc_status_t;

/* -------------------------------------------------------------------------
 * Wire Structs
 * ------------------------------------------------------------------------- */

typedef struct strata_shm_spec {
    int32_t n_scalars;
    int32_t n_series;
    int32_t series_len;
    int32_t tex_w;
    int32_t tex_h;
    int32_t log_cap_bytes;
    int32_t cmd_ring_cap;
    int32_t _pad;
    int32_t table_rows;
    int32_t table_cols;
    int32_t table_cell_bytes;
    int32_t rpc_slots;
} strata_shm_spec_t;

typedef struct strata_shm_header {
    uint64_t magic;
    uint64_t version;
    uint64_t total_bytes;
    uint8_t  _pad0[40];
    uint64_t triple_state;
    uint64_t host_hb_ns;
    uint64_t worker_hb_ns;
    uint64_t worker_pid;
    uint64_t worker_status;
    uint64_t host_read_slot;
    uint8_t  _pad1[16];
    uint64_t cmd_head;
    uint64_t cmd_tail;
    uint8_t  _pad2[48];
    uint64_t log_head;
    uint64_t log_tail;
    uint8_t  _pad3[48];
    strata_shm_spec_t spec;
    uint8_t  _pad4[16];
} strata_shm_header_t;

typedef struct strata_shm_command {
    uint16_t kind;
    uint16_t flags;
    int32_t  param_id;
    int64_t  arg_i64;
    double   arg_f64;
    double   arg_f64_2;
    uint64_t seq;
    uint64_t _pad1;
    uint64_t _pad2;
    uint64_t _pad3;
} strata_shm_command_t;

typedef struct strata_shm_slot_meta {
    double   sim_time;
    int64_t  step_count;
    int32_t  series_valid_len;
    int32_t  tex_valid;
    uint64_t flags;
} strata_shm_slot_meta_t;

typedef struct strata_shm_rpc_slot {
    uint32_t host_seq;
    uint32_t req_id;
    uint32_t cmd_kind;
    uint32_t arg0;
    uint32_t arg1;
    uint32_t cancel_id;
    uint8_t  _pad0[8];
    uint32_t resp_seq;
    uint32_t resp_req_id;
    uint32_t status;
    uint32_t progress;
    uint32_t result0;
    uint32_t result1;
    uint8_t  _pad1[8];
} strata_shm_rpc_slot_t;

typedef struct strata_shm_layout {
    int64_t total_bytes;
    int64_t cmd_ring_offset;
    int64_t cmd_ring_bytes;
    int64_t log_ring_offset;
    int64_t log_ring_bytes;
    int64_t slot_offsets[3];
    int64_t slot_stride;
    int64_t meta_rel;
    int64_t scalars_rel;
    int64_t xs_rel;
    int64_t ys_rel;
    int64_t ys_stride;
    int64_t tex_rel;
    int64_t table_off;
    int64_t table_bytes;
    int64_t rpc_off;
    int64_t rpc_bytes;
} strata_shm_layout_t;

/* -------------------------------------------------------------------------
 * Compile-Time ABI Assertions
 * ------------------------------------------------------------------------- */

STRATA_SHM_STATIC_ASSERT(sizeof(strata_shm_spec_t) == 48, "ShmSpec must be 48 bytes");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_spec_t, n_scalars) == 0, "spec.n_scalars offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_spec_t, n_series) == 4, "spec.n_series offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_spec_t, series_len) == 8, "spec.series_len offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_spec_t, tex_w) == 12, "spec.tex_w offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_spec_t, tex_h) == 16, "spec.tex_h offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_spec_t, log_cap_bytes) == 20, "spec.log_cap_bytes offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_spec_t, cmd_ring_cap) == 24, "spec.cmd_ring_cap offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_spec_t, _pad) == 28, "spec._pad offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_spec_t, table_rows) == 32, "spec.table_rows offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_spec_t, table_cols) == 36, "spec.table_cols offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_spec_t, table_cell_bytes) == 40, "spec.table_cell_bytes offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_spec_t, rpc_slots) == 44, "spec.rpc_slots offset");

STRATA_SHM_STATIC_ASSERT(sizeof(strata_shm_header_t) == STRATA_SHM_HEADER_BYTES, "Header must be 320 bytes");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_header_t, magic) == STRATA_SHM_OFF_MAGIC, "header.magic offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_header_t, version) == STRATA_SHM_OFF_VERSION, "header.version offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_header_t, total_bytes) == STRATA_SHM_OFF_TOTAL_BYTES, "header.total_bytes offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_header_t, triple_state) == STRATA_SHM_OFF_TRIPLE_STATE, "header.triple_state offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_header_t, host_hb_ns) == STRATA_SHM_OFF_HOST_HB_NS, "header.host_hb_ns offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_header_t, worker_hb_ns) == STRATA_SHM_OFF_WORKER_HB_NS, "header.worker_hb_ns offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_header_t, worker_pid) == STRATA_SHM_OFF_WORKER_PID, "header.worker_pid offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_header_t, worker_status) == STRATA_SHM_OFF_WORKER_STATUS, "header.worker_status offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_header_t, host_read_slot) == STRATA_SHM_OFF_HOST_READ_SLOT, "header.host_read_slot offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_header_t, cmd_head) == STRATA_SHM_OFF_CMD_HEAD, "header.cmd_head offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_header_t, cmd_tail) == STRATA_SHM_OFF_CMD_TAIL, "header.cmd_tail offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_header_t, log_head) == STRATA_SHM_OFF_LOG_HEAD, "header.log_head offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_header_t, log_tail) == STRATA_SHM_OFF_LOG_TAIL, "header.log_tail offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_header_t, spec) == STRATA_SHM_OFF_SPEC, "header.spec offset");

STRATA_SHM_STATIC_ASSERT(sizeof(strata_shm_command_t) == 64, "ShmCommand must be 64 bytes");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_command_t, kind) == 0, "cmd.kind offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_command_t, flags) == 2, "cmd.flags offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_command_t, param_id) == 4, "cmd.param_id offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_command_t, arg_i64) == 8, "cmd.arg_i64 offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_command_t, arg_f64) == 16, "cmd.arg_f64 offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_command_t, arg_f64_2) == 24, "cmd.arg_f64_2 offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_command_t, seq) == 32, "cmd.seq offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_command_t, _pad1) == 40, "cmd._pad1 offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_command_t, _pad2) == 48, "cmd._pad2 offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_command_t, _pad3) == 56, "cmd._pad3 offset");

STRATA_SHM_STATIC_ASSERT(sizeof(strata_shm_slot_meta_t) == 32, "ShmSlotMeta must be 32 bytes");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_slot_meta_t, sim_time) == 0, "meta.sim_time offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_slot_meta_t, step_count) == 8, "meta.step_count offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_slot_meta_t, series_valid_len) == 16, "meta.series_valid_len offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_slot_meta_t, tex_valid) == 20, "meta.tex_valid offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_slot_meta_t, flags) == 24, "meta.flags offset");

STRATA_SHM_STATIC_ASSERT(sizeof(strata_shm_rpc_slot_t) == STRATA_SHM_RPC_SLOT_BYTES, "RPC slot must be 64 bytes");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_rpc_slot_t, host_seq) == STRATA_SHM_RPC_OFF_HOST_SEQ, "rpc.host_seq offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_rpc_slot_t, req_id) == STRATA_SHM_RPC_OFF_REQ_ID, "rpc.req_id offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_rpc_slot_t, cmd_kind) == STRATA_SHM_RPC_OFF_CMD_KIND, "rpc.cmd_kind offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_rpc_slot_t, arg0) == STRATA_SHM_RPC_OFF_ARG0, "rpc.arg0 offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_rpc_slot_t, arg1) == STRATA_SHM_RPC_OFF_ARG1, "rpc.arg1 offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_rpc_slot_t, cancel_id) == STRATA_SHM_RPC_OFF_CANCEL_ID, "rpc.cancel_id offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_rpc_slot_t, resp_seq) == STRATA_SHM_RPC_OFF_RESP_SEQ, "rpc.resp_seq offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_rpc_slot_t, resp_req_id) == STRATA_SHM_RPC_OFF_RESP_REQ_ID, "rpc.resp_req_id offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_rpc_slot_t, status) == STRATA_SHM_RPC_OFF_STATUS, "rpc.status offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_rpc_slot_t, progress) == STRATA_SHM_RPC_OFF_PROGRESS, "rpc.progress offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_rpc_slot_t, result0) == STRATA_SHM_RPC_OFF_RESULT0, "rpc.result0 offset");
STRATA_SHM_STATIC_ASSERT(offsetof(strata_shm_rpc_slot_t, result1) == STRATA_SHM_RPC_OFF_RESULT1, "rpc.result1 offset");

/* -------------------------------------------------------------------------
 * Inline Layout, Validation & Recovery Helpers
 * ------------------------------------------------------------------------- */

static inline int strata_shm_checked_align64(int64_t n, int64_t *out) {
    if (n < 0 || n > INT64_MAX - 63) {
        return 0;
    }
    *out = (n + 63) & ~INT64_C(63);
    return 1;
}

static inline int strata_shm_checked_mul_add_align64(int64_t base, int64_t a, int64_t b, int64_t *out) {
    if (base < 0 || a < 0 || b < 0) {
        return 0;
    }
    if (a > 0 && b > (INT64_MAX - base) / a) {
        return 0;
    }
    return strata_shm_checked_align64(base + a * b, out);
}

static inline int64_t strata_shm_table_cell_stride(int32_t cell_bytes) {
    return ((int64_t)4 + (int64_t)cell_bytes + 3) & ~INT64_C(3);
}

static inline int strata_shm_valid_v1_spec(const strata_shm_spec_t *spec) {
    if (!spec) {
        return 0;
    }
    if (spec->n_scalars < 1 || spec->n_scalars > STRATA_SHM_MAX_SCALARS) return 0;
    if (spec->n_series < 0 || spec->n_series > STRATA_SHM_MAX_SERIES) return 0;
    if (spec->series_len < 1 || spec->series_len > STRATA_SHM_MAX_SERIES_LEN) return 0;
    if (spec->tex_w < 1 || spec->tex_w > STRATA_SHM_MAX_TEX_DIM) return 0;
    if (spec->tex_h < 1 || spec->tex_h > STRATA_SHM_MAX_TEX_DIM) return 0;
    if (spec->log_cap_bytes < 256 || spec->log_cap_bytes > STRATA_SHM_MAX_LOG_CAP_BYTES) return 0;
    if (spec->cmd_ring_cap < 8 || spec->cmd_ring_cap > STRATA_SHM_MAX_CMD_RING_CAP) return 0;
    if ((spec->cmd_ring_cap & (spec->cmd_ring_cap - 1)) != 0) return 0;
    if ((spec->log_cap_bytes & (spec->log_cap_bytes - 1)) != 0) return 0;
    return 1;
}

static inline int strata_shm_valid_v2_spec(const strata_shm_spec_t *spec) {
    if (!spec) {
        return 0;
    }
    if (spec->table_rows < 0 || spec->table_rows > STRATA_SHM_MAX_TABLE_ROWS) return 0;
    if (spec->table_cols < 0 || spec->table_cols > STRATA_SHM_MAX_TABLE_COLS) return 0;
    if (spec->rpc_slots < 0 || spec->rpc_slots > STRATA_SHM_MAX_RPC_SLOTS) return 0;
    if (spec->table_rows > 0 && spec->table_cols > 0) {
        if (spec->table_cell_bytes < STRATA_SHM_MIN_TABLE_CELL_BYTES ||
            spec->table_cell_bytes > STRATA_SHM_MAX_TABLE_CELL_BYTES) {
            return 0;
        }
    } else {
        if (spec->table_cell_bytes < 0 || spec->table_cell_bytes > STRATA_SHM_MAX_TABLE_CELL_BYTES) {
            return 0;
        }
    }
    return 1;
}

static inline int strata_shm_compute_layout(const strata_shm_spec_t *spec, strata_shm_layout_t *out) {
    int64_t cmd_off = 0, cmd_bytes = 0, log_off = 0, log_bytes = 0, slots_base = 0;
    int64_t scalars_rel = 0, xs_rel = 0, ys_stride = 0, ys_rel = 0, tex_rel = 0, tex_px = 0, slot_stride = 0;
    int64_t s1 = 0, s2 = 0, s3 = 0, cur_end = 0;
    int64_t table_off = 0, table_bytes = 0, rpc_off = 0, rpc_bytes = 0;

    if (!spec || !out) {
        return 0;
    }
    if (!strata_shm_checked_align64(STRATA_SHM_HEADER_BYTES, &cmd_off)) return 0;
    cmd_bytes = (int64_t)spec->cmd_ring_cap * (int64_t)sizeof(strata_shm_command_t);
    if (!strata_shm_checked_mul_add_align64(cmd_off, (int64_t)spec->cmd_ring_cap,
                                            (int64_t)sizeof(strata_shm_command_t), &log_off)) {
        return 0;
    }
    log_bytes = (int64_t)spec->log_cap_bytes;
    if (!strata_shm_checked_mul_add_align64(log_off, log_bytes, 1, &slots_base)) return 0;

    if (!strata_shm_checked_align64((int64_t)sizeof(strata_shm_slot_meta_t), &scalars_rel)) return 0;
    if (!strata_shm_checked_mul_add_align64(scalars_rel, (int64_t)spec->n_scalars, 8, &xs_rel)) return 0;
    if (!strata_shm_checked_mul_add_align64(0, (int64_t)spec->series_len, 8, &ys_stride)) return 0;
    if (!strata_shm_checked_mul_add_align64(xs_rel, (int64_t)spec->series_len, 8, &ys_rel)) return 0;
    if (!strata_shm_checked_mul_add_align64(ys_rel, (int64_t)spec->n_series, ys_stride, &tex_rel)) return 0;
    if ((int64_t)spec->tex_w > 0 && (int64_t)spec->tex_h > INT64_MAX / (int64_t)spec->tex_w) return 0;
    tex_px = (int64_t)spec->tex_w * (int64_t)spec->tex_h;
    if (!strata_shm_checked_mul_add_align64(tex_rel, tex_px, 4, &slot_stride)) return 0;

    s1 = slots_base;
    if (s1 > INT64_MAX - slot_stride) return 0;
    s2 = s1 + slot_stride;
    if (s2 > INT64_MAX - slot_stride) return 0;
    s3 = s2 + slot_stride;
    if (!strata_shm_checked_mul_add_align64(slots_base, 3, slot_stride, &cur_end)) return 0;

    if (spec->table_rows > 0 && spec->table_cols > 0) {
        int64_t rc = (int64_t)spec->table_rows * (int64_t)spec->table_cols;
        int64_t cell_stride = strata_shm_table_cell_stride(spec->table_cell_bytes);
        table_off = cur_end;
        if (rc > 0 && cell_stride > INT64_MAX / rc) return 0;
        table_bytes = rc * cell_stride;
        if (!strata_shm_checked_mul_add_align64(table_off, rc, cell_stride, &cur_end)) return 0;
    }
    if (spec->rpc_slots > 0) {
        rpc_off = cur_end;
        rpc_bytes = (int64_t)spec->rpc_slots * STRATA_SHM_RPC_SLOT_BYTES;
        if (!strata_shm_checked_mul_add_align64(rpc_off, (int64_t)spec->rpc_slots,
                                                STRATA_SHM_RPC_SLOT_BYTES, &cur_end)) {
            return 0;
        }
    }

    out->total_bytes = cur_end;
    out->cmd_ring_offset = cmd_off;
    out->cmd_ring_bytes = cmd_bytes;
    out->log_ring_offset = log_off;
    out->log_ring_bytes = log_bytes;
    out->slot_offsets[0] = s1;
    out->slot_offsets[1] = s2;
    out->slot_offsets[2] = s3;
    out->slot_stride = slot_stride;
    out->meta_rel = 0;
    out->scalars_rel = scalars_rel;
    out->xs_rel = xs_rel;
    out->ys_rel = ys_rel;
    out->ys_stride = ys_stride;
    out->tex_rel = tex_rel;
    out->table_off = table_off;
    out->table_bytes = table_bytes;
    out->rpc_off = rpc_off;
    out->rpc_bytes = rpc_bytes;
    return 1;
}

static inline int strata_shm_validate_header(uint64_t magic, uint64_t version, uint64_t total_bytes,
                                             const strata_shm_spec_t *spec) {
    strata_shm_layout_t lay;
    if (magic != STRATA_SHM_MAGIC) return 0;
    if (version != (uint64_t)STRATA_SHM_VERSION) return 0;
    if (!strata_shm_valid_v1_spec(spec)) return 0;
    if (!strata_shm_valid_v2_spec(spec)) return 0;
    if (!strata_shm_compute_layout(spec, &lay)) return 0;
    if (lay.total_bytes < STRATA_SHM_HEADER_BYTES) return 0;
    return total_bytes >= (uint64_t)lay.total_bytes ? 1 : 0;
}

static inline int strata_shm_recover_worker_slot(uint64_t read_slot_1b, uint64_t triple_state,
                                                 int32_t *out_write_idx_1b, uint64_t *out_seq) {
    uint64_t seq = (triple_state >> 2) & STRATA_SHM_SEQ_MASK;
    uint64_t m = 0, r0 = 0, w0 = 0;
    if (!out_write_idx_1b || !out_seq) {
        return 0;
    }
    if (read_slot_1b == 0) {
        *out_write_idx_1b = 1;
        *out_seq = seq;
        return 1;
    }
    m = triple_state & STRATA_SHM_IDX_MASK;
    if (read_slot_1b > 3 || m > 2) {
        *out_write_idx_1b = 0;
        *out_seq = 0;
        return 0;
    }
    r0 = read_slot_1b - 1;
    if (r0 == m) {
        *out_write_idx_1b = 0;
        *out_seq = 0;
        return 0;
    }
    w0 = 3 - r0 - m;
    *out_write_idx_1b = (int32_t)(w0 + 1);
    *out_seq = seq;
    return 1;
}

static inline int strata_shm_is_alive(uint64_t worker_hb_ns, uint64_t now_ns, uint64_t timeout_ns) {
    if (worker_hb_ns == 0) return 0;
    if (now_ns <= worker_hb_ns) return 1;
    return (now_ns - worker_hb_ns) <= timeout_ns ? 1 : 0;
}

/* -------------------------------------------------------------------------
 * Atomic Helpers (C11 <stdatomic.h> / C++17 <atomic>)
 * ------------------------------------------------------------------------- */

#ifdef __cplusplus
STRATA_SHM_STATIC_ASSERT(sizeof(std::atomic<uint64_t>) == sizeof(uint64_t), "atomic<uint64_t> size");
STRATA_SHM_STATIC_ASSERT(alignof(std::atomic<uint64_t>) == alignof(uint64_t), "atomic<uint64_t> align");
STRATA_SHM_STATIC_ASSERT(sizeof(std::atomic<uint32_t>) == sizeof(uint32_t), "atomic<uint32_t> size");
STRATA_SHM_STATIC_ASSERT(alignof(std::atomic<uint32_t>) == alignof(uint32_t), "atomic<uint32_t> align");

static inline uint64_t strata_shm_atomic_load_u64(const void *base, int64_t off) {
    const auto *p = reinterpret_cast<const std::atomic<uint64_t> *>(static_cast<const uint8_t *>(base) + off);
    return p->load(std::memory_order_acquire);
}

static inline void strata_shm_atomic_store_u64(void *base, int64_t off, uint64_t val) {
    auto *p = reinterpret_cast<std::atomic<uint64_t> *>(static_cast<uint8_t *>(base) + off);
    p->store(val, std::memory_order_release);
}

static inline uint64_t strata_shm_atomic_swap_u64(void *base, int64_t off, uint64_t val) {
    auto *p = reinterpret_cast<std::atomic<uint64_t> *>(static_cast<uint8_t *>(base) + off);
    return p->exchange(val, std::memory_order_seq_cst);
}

static inline uint32_t strata_shm_atomic_load_u32(const void *base, int64_t off) {
    const auto *p = reinterpret_cast<const std::atomic<uint32_t> *>(static_cast<const uint8_t *>(base) + off);
    return p->load(std::memory_order_acquire);
}

static inline void strata_shm_atomic_store_u32(void *base, int64_t off, uint32_t val) {
    auto *p = reinterpret_cast<std::atomic<uint32_t> *>(static_cast<uint8_t *>(base) + off);
    p->store(val, std::memory_order_release);
}
#else
STRATA_SHM_STATIC_ASSERT(sizeof(_Atomic uint64_t) == sizeof(uint64_t), "_Atomic uint64_t size");
STRATA_SHM_STATIC_ASSERT(_Alignof(_Atomic uint64_t) == _Alignof(uint64_t), "_Atomic uint64_t align");
STRATA_SHM_STATIC_ASSERT(sizeof(_Atomic uint32_t) == sizeof(uint32_t), "_Atomic uint32_t size");
STRATA_SHM_STATIC_ASSERT(_Alignof(_Atomic uint32_t) == _Alignof(uint32_t), "_Atomic uint32_t align");

static inline uint64_t strata_shm_atomic_load_u64(const void *base, int64_t off) {
    const _Atomic uint64_t *p = (const _Atomic uint64_t *)((const uint8_t *)base + off);
    return atomic_load_explicit(p, memory_order_acquire);
}

static inline void strata_shm_atomic_store_u64(void *base, int64_t off, uint64_t val) {
    _Atomic uint64_t *p = (_Atomic uint64_t *)((uint8_t *)base + off);
    atomic_store_explicit(p, val, memory_order_release);
}

static inline uint64_t strata_shm_atomic_swap_u64(void *base, int64_t off, uint64_t val) {
    _Atomic uint64_t *p = (_Atomic uint64_t *)((uint8_t *)base + off);
    return atomic_exchange_explicit(p, val, memory_order_seq_cst);
}

static inline uint32_t strata_shm_atomic_load_u32(const void *base, int64_t off) {
    const _Atomic uint32_t *p = (const _Atomic uint32_t *)((const uint8_t *)base + off);
    return atomic_load_explicit(p, memory_order_acquire);
}

static inline void strata_shm_atomic_store_u32(void *base, int64_t off, uint32_t val) {
    _Atomic uint32_t *p = (_Atomic uint32_t *)((uint8_t *)base + off);
    atomic_store_explicit(p, val, memory_order_release);
}
#endif

#ifdef __cplusplus
}
#endif

#endif /* STRATA_SHM_H */
