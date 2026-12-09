```@meta
CurrentModule = Strata
```

# `ShmBridge` Wire Format (v1) & C/C++ Header

Strata's [`ShmBridge`](@ref) shared-memory IPC protocol is specified in [`docs/specs/shm-wire-format-v1.md`](https://github.com/dustinthomas/Strata.jl/blob/master/docs/specs/shm-wire-format-v1.md) (Spec `1.0`, wire [`SHM_VERSION`](@ref) `= 1`, [`SHM_MAGIC`](@ref) `= 0x5347465853484d31` `"SGFXSHM1"`) and mirrored in the zero-dependency C11/C++17 single header [`bindings/c/strata_shm.h`](https://github.com/dustinthomas/Strata.jl/blob/master/bindings/c/strata_shm.h).

---

## 1. Region Layout

All sections and per-slot sub-arrays are 64-byte aligned (`align64(n) = (n + 63) & ~63`):

```text
[ Header (320 B) ]
[ CmdRing (cmd_ring_cap * 64 B) ]
[ LogRing (log_cap_bytes B) ]
[ Slot 0 (slot_stride B) ] [ Slot 1 (slot_stride B) ] [ Slot 2 (slot_stride B) ]
[ Table (optional: table_rows * table_cols * cell_stride B) ]
[ RPC (optional: rpc_slots * 64 B) ]
```

Use [`compute_shm_layout`](@ref) in Julia or `strata_shm_compute_layout` in C/C++ to compute exact offsets from [`ShmSpec`](@ref), and [`shm_validate_header`](@ref) / `strata_shm_validate_header` to validate the header after `acquire`-loading `magic` at offset `0`.

---

## 2. Key Wire Offsets & Structs

- **320-byte Header:**
  - `0`: `magic` (`uint64_t`, written last with `release` store)
  - `8`: `version` (`uint64_t`, `1`)
  - `16`: `total_bytes` (`uint64_t`)
  - `64`: `triple_state` (`uint64_t`: bit 63 = dirty, bits 2..62 = 61-bit `seq`, bits 0..1 = middle slot `0..2`)
  - `72`: `host_hb_ns` (`uint64_t`), `80`: `worker_hb_ns` (`uint64_t`), `88`: `worker_pid` (`uint64_t`), `96`: `worker_status` (`uint64_t`)
  - `104`: `host_read_slot` (`uint64_t`, `1..3` = host read slot, `0` = legacy pre-F4a host)
  - `128`: `cmd_head`, `136`: `cmd_tail` (`uint64_t`)
  - `192`: `log_head`, `200`: `log_tail` (`uint64_t`)
  - `256`: [`ShmSpec`](@ref) (`48 B`, `12 × int32_t`)
- **Wire Structs:**
  - [`ShmCommand`](@ref) (`64 B`) in `CmdRing`
  - [`ShmSlotMeta`](@ref) (`32 B`) at offset `0` of each triple-buffer slot
  - `64 B` single-writer RPC seqlock slots (`0..31` host, `32..63` worker; distinct from the 32-byte in-memory [`ShmRpcState`](@ref))

---

## 3. Using `bindings/c/strata_shm.h`

Include `bindings/c/strata_shm.h` in C11 (`-std=c11`) or C++17 (`-std=c++17`) with no external dependencies beyond `<stdint.h>`, `<stddef.h>`, and `<stdatomic.h>` / `<atomic>`:

```c
#include "bindings/c/strata_shm.h"

strata_shm_layout_t lay;
if (!strata_shm_compute_layout(&hdr->spec, &lay)) { /* invalid spec */ }
if (!strata_shm_validate_header(magic, hdr->version, hdr->total_bytes, &hdr->spec)) { /* invalid header */ }
```

Compile-time `_Static_assert` / `static_assert` checks verify every struct size and field offset against the Julia wire layout, and `test/test_shm_wire_abi.jl` checks the header directly from Julia on every `Pkg.test()` run.

---

## 4. Concurrency & Scope Notes

- **Worker Restart (F4a):** Workers recover `write_idx` and `prod_seq` from `host_read_slot` (`104`) and `triple_state` (`64`), retrying torn `r0 == m` observations and failing closed on out-of-range indices. Host-recreated region detection (automatic worker reattach) is **not** part of this protocol.
- **Table Channel:** Table cells have no seqlock or triple-buffer; synchronize table reads/writes externally via [`ShmSlotMeta`](@ref) `flags` or RPC completion.
- **Heartbeats:** [`shm_is_alive`](@ref) / `strata_shm_is_alive` compares monotonic nanosecond timestamps (`CLOCK_MONOTONIC` on Linux; Windows QPC parity is unverified in CI).
