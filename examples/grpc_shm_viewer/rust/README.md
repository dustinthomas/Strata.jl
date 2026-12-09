# Optional Rust gRPC Sidecar & ShmBridge Client

> **Optional example component — NOT part of the Strata.jl package build.**
> Strata.jl, `Pkg.test()`, CI, and `juliac --trim=safe` have **zero** dependency on Rust or Cargo.

## Prerequisites

- Rust toolchain (`cargo`, `rustc`)
- Protocol Buffers compiler (`protoc`, e.g. `/usr/bin/protoc` on Ubuntu/Debian/Arch)

## Build

```bash
cargo build --release
```

## Run (in order!)

1. Start the synthetic gRPC sidecar:
   ```bash
   ./target/release/grpc-sidecar --listen 127.0.0.1:50061
   ```
2. Start the Strata Julia viewer (creates the `ShmBridge` region as host):
   ```bash
   ./build/strata_grpc_viewer --shm=/strata_grpc_example
   ```
3. Start the gRPC-to-ShmBridge client (attaches as worker):
   ```bash
   ./target/release/grpc-shm-client --endpoint http://127.0.0.1:50061 --shm /strata_grpc_example
   ```

> **Restart rule:** Always restart `grpc-shm-client` if the viewer or sidecar restarts. The viewer unlinks and recreates the shared-memory region on startup, so an older client would keep writing to the unlinked region.
