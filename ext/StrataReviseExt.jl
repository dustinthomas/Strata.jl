# Optional Revise extension. Loaded only when both Strata and Revise are in use.
# The trimmed binary never loads this file.

module StrataReviseExt

using Revise
using Strata

"""
Per-frame Revise hook. Applies queued file edits before `step_fn` / `render_fn`.
Bookkeeping fields are for tests; a steady frame with an empty queue only
checks `isempty`.
"""
function _revise_before_frame!(handle)::Nothing
    if !isempty(Revise.revision_queue)
        handle.last_queue_n[] = length(Revise.revision_queue)
        handle.queue_was_nonempty[] = true
        Revise.revise()
        handle.revise_calls[] += 1
    end
    return nothing
end

function Strata.run_live!(state, render_fn;
                          config::Strata.AppConfig = Strata.AppConfig(),
                          step_fn = Strata._default_app_step!,
                          metrics::Strata.AppMetrics = Strata.AppMetrics())
    return Strata._start_live!(
        state, render_fn;
        config = config,
        step_fn = step_fn,
        before_frame! = _revise_before_frame!,
        metrics = metrics,
    )
end

end
