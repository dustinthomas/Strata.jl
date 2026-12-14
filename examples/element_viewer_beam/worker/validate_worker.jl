# Worker-side Physics Validation Script (NeXLCore Liljequist1989 + JoyLuo).
# Validates:
#   1. C (Z=6), Al (Z=13), Cu (Z=29), Au (Z=79) at 20 keV:
#      Kanaya-Okayama R_KO vs NeXLCore simulated depth & backscatter coefficient eta.
#   2. 20 keV electron in Air (78% N / 22% O, rho = 0.001204 g/cm^3):
#      CASINO 2.48 reference ~6.25 mm (6,256,136 nm) max penetration depth.
#
# Usage:
#   julia --startup-file=no --project=examples/element_viewer_beam/worker \
#       examples/element_viewer_beam/worker/validate_worker.jl

using NeXLCore
using Printf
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

function main()
    println("=== NeXLCore Worker Validation (Liljequist1989 + JoyLuo @ 20 keV) ===")
    @printf("%-4s %8s %10s %10s %10s %10s %8s %8s\n",
            "Elem", "rho", "R_KO(um)", "mean_z", "p95_z", "max_z", "eta", "ref_eta")
    targets = [
        (6,  "C",  0.06),
        (13, "Al", 0.15),
        (29, "Cu", 0.30),
        (79, "Au", 0.50),
    ]
    for (z, sym, ref_eta) in targets
        d = BEAM_ELEMENT_DATA[z]
        elm = NeXLCore.elements[z]
        mat = NeXLCore.Material(sym, Dict(elm => 1.0), Dict(elm => d.atomic_mass),
                                Dict{Symbol, Any}(:Density => d.density_g_cm3))
        r_ko = beam_kanaya_okayama_um(d, 20.0)
        res = _sim_material(mat, r_ko, 20.0, 2000)
        @printf("%-4s %8.3f %10.3f %10.3f %10.3f %10.3f %8.3f %8.2f\n",
                sym, d.density_g_cm3, r_ko, res.mean_depth_um, res.p95_depth_um,
                res.max_depth_um, res.eta, ref_eta)
    end

    # Air benchmark: 78% N / 22% O, rho = 0.001204 g/cm^3, 20 keV (CASINO 2.48 ref ~6.25 mm)
    air_mat = NeXLCore.Material(
        "Air",
        Dict(NeXLCore.elements[7] => 0.78, NeXLCore.elements[8] => 0.22),
        Dict(NeXLCore.elements[7] => BEAM_ELEMENT_DATA[7].atomic_mass,
             NeXLCore.elements[8] => BEAM_ELEMENT_DATA[8].atomic_mass),
        Dict{Symbol, Any}(:Density => 0.001204),
    )
    # Approximate R_KO for air (effective Z~7.22, A~14.44, rho=0.001204)
    air_r_ko_um = beam_kanaya_okayama_um(Int32(7), 14.44, 0.001204, 20.0)
    air_res = _sim_material(air_mat, air_r_ko_um, 20.0, 1000)
    println("\n=== 20 keV Electron in Air (N=1000, rho=0.001204 g/cm^3, 78% N / 22% O) ===")
    @printf("  Definition: max penetration depth (max z) = %.3f mm (p95 = %.3f mm, mean = %.3f mm)\n",
            air_res.max_depth_um / 1000.0, air_res.p95_depth_um / 1000.0, air_res.mean_depth_um / 1000.0)
    @printf("  Max 3D radial distance from origin      = %.3f mm\n", air_res.max_radius_um / 1000.0)
    @printf("  CASINO 2.48 reference max range         = ~6.25 mm (6,256,136 nm)\n")
end

main()
