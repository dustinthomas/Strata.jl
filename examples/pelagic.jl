include("pelagic/view.jl")
function (@main)(args::Vector{String})::Cint
    cfg=AppConfig(title="Pelagic - Strata sonar survey",width=1320,height=820,backend=BACKEND_GL,
                  idle_wait=false,vsync=true,drawlist_cap=16384)
    return run_app!(Survey(),render!;config=cfg,step_fn=advance!,args=args)
end
