# Host query ?idle=full|slow|pause. Codes match targets/web/host/idle.mjs.
# 0 full, 1 slow (10 Hz while idle), 2 pause. Any other code is full.
# The host owns the clock and passes dt. This flag lets a GL frame hold
# the last picture when that clock did not step.

const IDLE_FULL = Int32(0)
const IDLE_SLOW = Int32(1)
const IDLE_PAUSE = Int32(2)

function idle_code(raw::Int32)::Int32
    raw == IDLE_SLOW && return IDLE_SLOW
    raw == IDLE_PAUSE && return IDLE_PAUSE
    return IDLE_FULL
end
