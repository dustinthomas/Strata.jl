"""
    Strata.Shm

Shared-memory wire layout. Application code uses the `shm_create` / `shm_publish!` calls exported from `Strata`. These names stay available as `Strata.name`.
"""
module Shm

import ..Strata: SHM_MAGIC, ShmCommand, ShmSlotMeta, ShmLayout,
    compute_shm_layout, shm_validate_header, shm_is_alive, ShmRpcState

export SHM_MAGIC, ShmCommand, ShmSlotMeta, ShmLayout,
    compute_shm_layout, shm_validate_header, shm_is_alive, ShmRpcState

end
