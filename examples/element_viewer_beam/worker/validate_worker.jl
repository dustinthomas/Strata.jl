# Worker-side Physics Validation Script (NeXLCore Liljequist1989 + JoyLuo).
# Validates against stated tolerances and exits non-zero (exit 1) on any failure:
#   1. C (Z=6), Al (Z=13), Cu (Z=29), Au (Z=79) at 20 keV (N = 2000 each):
#      - Monotonic backscatter: eta(C) < eta(Al) < eta(Cu) < eta(Au)
#      - Backscatter coefficient eta vs experimental/CASINO reference:
#          C: 0.06 +/- 0.025, Al: 0.15 +/- 0.03, Cu: 0.30 +/- 0.04, Au: 0.50 +/- 0.05
#      - Penetration depth vs Kanaya-Okayama R_KO:
#          0.40 * R_KO <= p95_z <= 1.15 * R_KO and 0.60 * R_KO <= max_z <= 1.25 * R_KO
#   2. 20 keV electron in dry Air (mass fractions N 0.7553, O 0.2318, Ar 0.0128,
#      C 0.0001; rho = 0.001204 g/cm^3, N = 1000):
#      - Practical-range proxy: 95th-percentile penetration depth (p95_z) compared
#        like-for-like against CASINO v2.48 (~6.25 mm, 200-electron plot max)
#        within +/- 15% ([5.31, 7.19] mm). `max_z` of 1000 electrons is also printed
#        (extreme tail is expectedly larger than CASINO's 200-electron plot max).
#
# Usage:
#   julia --startup-file=no --project=examples/element_viewer_beam/worker \
#       examples/element_viewer_beam/worker/validate_worker.jl

using NeXLCore
using Printf
using Random
using Statistics

include(joinpath(@__DIR__, "..", "beam_elements.jl"))

function _sim_material(mat::Material, r_ko_um::Float64, energy_kev::Float64, n_electrons::Int)
    r_ko_cm = max(r_ko_um * 1.0e-4, 1.0e-4)
    box_cm = max(0.2, 5.0 * r_ko_cm)
    ch_cm = max(100.0, 20.0 * r_ko_cm)
    ch = NeXLCore.chamber(ch_cm)
    NeXLCore.Region(
        NeXLCore.RectangularShape([-box_cm, -box_cm, 0.0], [2.0 * box_cm, 2.0 * box_cm, box_cm]),
        mat, ch, "Bulk",
    )
    e0_ev = energy_kev * 1000.0
    max_depths_um = Vector{Float64}(undef, n_electrons)
    max_radii_um  = Vector{Float64}(undef, n_electrons)
    n_bse = 0
    for i in 1:n_electrons
        p0 = NeXLCore.Electron(NeXLCore.Position(0.0, 0.0, -2.0e-6), NeXLCore.Position(0.0, 0.0, -1.0e-6), e0_ev)
        mz = 0.0
        mr = 0.0
        bse = false
        entered_bulk = false
        steps = 0
        scf = (pc, m) -> NeXLCore.transport(pc, m, NeXLCore.Liljequist1989, NeXLCore.JoyLuo)
        term = (pc, _reg) -> (pc.energy < 50.0 || (entered_bulk && NeXLCore.position(pc)[3] < 0.0) || steps >= 4096)
        NeXLCore.trajectory(p0, ch, scf, term) do pc, prevr
            steps += 1
            pos = NeXLCore.position(pc)
            z_um = pos[3] * 1.0e4
            r_um = sqrt(pos[1]^2 + pos[2]^2 + pos[3]^2) * 1.0e4
            if prevr !== ch
                entered_bulk = true
                z_um > mz && (mz = z_um)
                r_um > mr && (mr = r_um)
                z_um < 0.0 && (bse = true)
            end
        end
        max_depths_um[i] = mz
        max_radii_um[i]  = mr
        bse && (n_bse += 1)
    end
    return (
        eta = n_bse / n_electrons,
        mean_depth_um = mean(max_depths_um),
        p95_depth_um = quantile(max_depths_um, 0.95),
        max_depth_um = maximum(max_depths_um),
        max_radius_um = maximum(max_radii_um),
    )
end

function _check!(counts::Vector{Int}, ok::Bool, label::String, detail::String)
    if ok
        counts[1] += 1
        @printf("  [PASS] %-36s %s\n", label, detail)
    else
        counts[2] += 1
        @printf("  [FAIL] %-36s %s\n", label, detail)
    end
end

function main()
    Random.seed!(42)
    counts = [0, 0] # [pass, fail]

    println("=== NeXLCore Worker Validation (Liljequist1989 + JoyLuo @ 20 keV) ===")
    @printf("%-4s %8s %10s %10s %10s %10s %8s %8s\n",
            "Elem", "rho", "R_KO(um)", "mean_z", "p95_z", "max_z", "eta", "ref_eta")
    targets = [
        (6,  "C",  0.06, 0.025),
        (13, "Al", 0.15, 0.030),
        (29, "Cu", 0.30, 0.040),
        (79, "Au", 0.50, 0.050),
    ]
    etas = Float64[]
    for (z, sym, ref_eta, eta_tol) in targets
        d = BEAM_ELEMENT_DATA[z]
        elm = NeXLCore.elements[z]
        mat = NeXLCore.Material(sym, Dict(elm => 1.0), Dict(elm => d.atomic_mass),
                                Dict{Symbol, Any}(:Density => d.density_g_cm3))
        r_ko = beam_kanaya_okayama_um(d, 20.0)
        res = _sim_material(mat, r_ko, 20.0, 2000)
        push!(etas, res.eta)
        @printf("%-4s %8.3f %10.3f %10.3f %10.3f %10.3f %8.3f %8.2f\n",
                sym, d.density_g_cm3, r_ko, res.mean_depth_um, res.p95_depth_um,
                res.max_depth_um, res.eta, ref_eta)

        _check!(counts, abs(res.eta - ref_eta) <= eta_tol,
                "$(sym) eta @ 20 keV",
                @sprintf("eta=%.3f vs %.2f +/- %.3f", res.eta, ref_eta, eta_tol))
        _check!(counts, 0.40 * r_ko <= res.p95_depth_um <= 1.15 * r_ko,
                "$(sym) p95_z vs R_KO",
                @sprintf("p95_z=%.3f um vs [%.3f, %.3f] um", res.p95_depth_um, 0.40 * r_ko, 1.15 * r_ko))
        _check!(counts, 0.60 * r_ko <= res.max_depth_um <= 1.25 * r_ko,
                "$(sym) max_z vs R_KO",
                @sprintf("max_z=%.3f um vs [%.3f, %.3f] um", res.max_depth_um, 0.60 * r_ko, 1.25 * r_ko))
    end

    _check!(counts, etas[1] < etas[2] < etas[3] < etas[4],
            "eta monotonic C < Al < Cu < Au",
            @sprintf("%.3f < %.3f < %.3f < %.3f", etas[1], etas[2], etas[3], etas[4]))

    # Dry Air benchmark: N 0.7553 / O 0.2318 / Ar 0.0128 / C 0.0001 by mass, rho = 0.001204 g/cm^3, 20 keV (CASINO 2.48 ref ~6.25 mm)
    air_mat = NeXLCore.Material(
        "Air",
        Dict(
            NeXLCore.elements[7]  => 0.7553,
            NeXLCore.elements[8]  => 0.2318,
            NeXLCore.elements[18] => 0.0128,
            NeXLCore.elements[6]  => 0.0001,
        ),
        Dict(
            NeXLCore.elements[7]  => BEAM_ELEMENT_DATA[7].atomic_mass,
            NeXLCore.elements[8]  => BEAM_ELEMENT_DATA[8].atomic_mass,
            NeXLCore.elements[18] => BEAM_ELEMENT_DATA[18].atomic_mass,
            NeXLCore.elements[6]  => BEAM_ELEMENT_DATA[6].atomic_mass,
        ),
        Dict{Symbol, Any}(:Density => 0.001204),
    )
    air_r_ko_um = beam_kanaya_okayama_um(Int32(7), 14.44, 0.001204, 20.0)
    air_res = _sim_material(air_mat, air_r_ko_um, 20.0, 1000)
    p95_mm = air_res.p95_depth_um / 1000.0
    max_mm = air_res.max_depth_um / 1000.0
    mean_mm = air_res.mean_depth_um / 1000.0
    casino_mm = 6.25
    rel_diff = (p95_mm - casino_mm) / casino_mm

    println("\n=== 20 keV Electron in Dry Air (N=1000, rho=0.001204 g/cm^3, N 0.7553 / O 0.2318 / Ar 0.0128 / C 0.0001) ===")
    @printf("  Practical-range proxy (p95_z) = %.3f mm (%+.1f%% vs CASINO 2.48 %.2f mm)\n",
            p95_mm, 100.0 * rel_diff, casino_mm)
    @printf("  Mean max-depth (mean_z)       = %.3f mm\n", mean_mm)
    @printf("  Extreme tail (max_z, N=1000)  = %.3f mm (max 3D radius = %.3f mm)\n",
            max_mm, air_res.max_radius_um / 1000.0)
    _check!(counts, abs(rel_diff) <= 0.15,
            "Air p95_z vs CASINO 6.25 mm",
            @sprintf("%.3f mm vs %.2f mm +/- 15%% ([5.31, 7.19] mm)", p95_mm, casino_mm))

    println("\nValidation summary: $(counts[1]) passed, $(counts[2]) failed")
    counts[2] > 0 && exit(1)
    return nothing
end

main()
