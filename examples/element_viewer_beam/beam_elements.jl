# Atomic mass and standard-state density (298.15 K, 1 atm) for all 118 elements,
# plus allocation-free Kanaya-Okayama range calculation for the Electron Beam variant.
#
# Sources:
# - Atomic weights: IUPAC / CIAAW Standard Atomic Weights of the Elements 2021
#   (Prohaska et al., Pure Appl. Chem. 94(5), 573-600, 2022) conventional values;
#   AME2020 mass number of the longest-lived isotope for elements without a standard
#   atomic weight (flagged mass_estimated = true: Tc, Pm, Po..Ac, Np..Og).
# - Densities (298.15 K, 1 atm): NIST Chemistry WebBook / CRC Handbook of Chemistry
#   and Physics. Conventions:
#     * Carbon (Z=6): graphite (2.267 g/cm^3)
#     * Phosphorus (Z=15): white phosphorus (1.823 g/cm^3)
#     * Sulfur (Z=16): alpha-orthorhombic (2.07 g/cm^3)
#     * Tin (Z=50): white beta-Sn (7.265 g/cm^3)
#     * Gases at 298.15 K, 1 atm (H, He, N, O, F, Ne, Cl, Ar, Kr, Xe, Rn): gas density
#     * Liquids at 298.15 K, 1 atm (Br, Hg): liquid density
#     * Unmeasured/predicted densities (At, Fr, Fm..Lr, Rf..Og): theoretical DFT/
#       relativistic solid-state predictions, flagged density_estimated = true.

struct BeamElementData
    number::Int32
    atomic_mass::Float64
    density_g_cm3::Float64
    mass_estimated::Bool
    density_estimated::Bool
end

const BEAM_ELEMENT_DATA = BeamElementData[
    # Period 1
    BeamElementData(1,   1.008,    0.0000824, false, false), # H (gas, 298 K 1 atm)
    BeamElementData(2,   4.0026,   0.000164,  false, false), # He (gas)
    # Period 2
    BeamElementData(3,   6.94,     0.534,     false, false), # Li
    BeamElementData(4,   9.0122,   1.85,      false, false), # Be
    BeamElementData(5,   10.81,    2.34,      false, false), # B
    BeamElementData(6,   12.011,   2.267,     false, false), # C (graphite)
    BeamElementData(7,   14.007,   0.001145,  false, false), # N (gas)
    BeamElementData(8,   15.999,   0.001308,  false, false), # O (gas)
    BeamElementData(9,   18.998,   0.001553,  false, false), # F (gas)
    BeamElementData(10,  20.180,   0.000825,  false, false), # Ne (gas)
    # Period 3
    BeamElementData(11,  22.990,   0.968,     false, false), # Na
    BeamElementData(12,  24.305,   1.738,     false, false), # Mg
    BeamElementData(13,  26.982,   2.70,      false, false), # Al
    BeamElementData(14,  28.085,   2.3296,    false, false), # Si
    BeamElementData(15,  30.974,   1.823,     false, false), # P (white)
    BeamElementData(16,  32.06,    2.07,      false, false), # S (alpha)
    BeamElementData(17,  35.45,    0.00290,   false, false), # Cl (gas)
    BeamElementData(18,  39.948,   0.001633,  false, false), # Ar (gas)
    # Period 4
    BeamElementData(19,  39.098,   0.862,     false, false), # K
    BeamElementData(20,  40.078,   1.55,      false, false), # Ca
    BeamElementData(21,  44.956,   2.985,     false, false), # Sc
    BeamElementData(22,  47.867,   4.506,     false, false), # Ti
    BeamElementData(23,  50.942,   6.00,      false, false), # V
    BeamElementData(24,  51.996,   7.15,      false, false), # Cr
    BeamElementData(25,  54.938,   7.21,      false, false), # Mn
    BeamElementData(26,  55.845,   7.874,     false, false), # Fe
    BeamElementData(27,  58.933,   8.90,      false, false), # Co
    BeamElementData(28,  58.693,   8.908,     false, false), # Ni
    BeamElementData(29,  63.546,   8.96,      false, false), # Cu
    BeamElementData(30,  65.38,    7.14,      false, false), # Zn
    BeamElementData(31,  69.723,   5.91,      false, false), # Ga
    BeamElementData(32,  72.630,   5.323,     false, false), # Ge
    BeamElementData(33,  74.922,   5.727,     false, false), # As
    BeamElementData(34,  78.971,   4.81,      false, false), # Se
    BeamElementData(35,  79.904,   3.1028,    false, false), # Br (liquid)
    BeamElementData(36,  83.798,   0.003425,  false, false), # Kr (gas)
    # Period 5
    BeamElementData(37,  85.468,   1.532,     false, false), # Rb
    BeamElementData(38,  87.62,    2.64,      false, false), # Sr
    BeamElementData(39,  88.906,   4.472,     false, false), # Y
    BeamElementData(40,  91.224,   6.52,      false, false), # Zr
    BeamElementData(41,  92.906,   8.57,      false, false), # Nb
    BeamElementData(42,  95.95,    10.28,     false, false), # Mo
    BeamElementData(43,  98.0,     11.0,      true,  false), # Tc (longest-lived isotope 98)
    BeamElementData(44,  101.07,   12.45,     false, false), # Ru
    BeamElementData(45,  102.91,   12.41,     false, false), # Rh
    BeamElementData(46,  106.42,   12.023,    false, false), # Pd
    BeamElementData(47,  107.87,   10.49,     false, false), # Ag
    BeamElementData(48,  112.41,   8.65,      false, false), # Cd
    BeamElementData(49,  114.82,   7.31,      false, false), # In
    BeamElementData(50,  118.71,   7.265,     false, false), # Sn (white)
    BeamElementData(51,  121.76,   6.697,     false, false), # Sb
    BeamElementData(52,  127.60,   6.24,      false, false), # Te
    BeamElementData(53,  126.90,   4.933,     false, false), # I
    BeamElementData(54,  131.29,   0.005366,  false, false), # Xe (gas)
    # Period 6
    BeamElementData(55,  132.91,   1.93,      false, false), # Cs
    BeamElementData(56,  137.33,   3.51,      false, false), # Ba
    BeamElementData(57,  138.91,   6.162,     false, false), # La
    BeamElementData(58,  140.12,   6.770,     false, false), # Ce
    BeamElementData(59,  140.91,   6.77,      false, false), # Pr
    BeamElementData(60,  144.24,   7.01,      false, false), # Nd
    BeamElementData(61,  145.0,    7.26,      true,  false), # Pm
    BeamElementData(62,  150.36,   7.52,      false, false), # Sm
    BeamElementData(63,  151.96,   5.244,     false, false), # Eu
    BeamElementData(64,  157.25,   7.90,      false, false), # Gd
    BeamElementData(65,  158.93,   8.23,      false, false), # Tb
    BeamElementData(66,  162.50,   8.540,     false, false), # Dy
    BeamElementData(67,  164.93,   8.79,      false, false), # Ho
    BeamElementData(68,  167.26,   9.066,     false, false), # Er
    BeamElementData(69,  168.93,   9.32,      false, false), # Tm
    BeamElementData(70,  173.05,   6.90,      false, false), # Yb
    BeamElementData(71,  174.97,   9.841,     false, false), # Lu
    BeamElementData(72,  178.49,   13.31,     false, false), # Hf
    BeamElementData(73,  180.95,   16.69,     false, false), # Ta
    BeamElementData(74,  183.84,   19.25,     false, false), # W
    BeamElementData(75,  186.21,   21.02,     false, false), # Re
    BeamElementData(76,  190.23,   22.59,     false, false), # Os
    BeamElementData(77,  192.22,   22.56,     false, false), # Ir
    BeamElementData(78,  195.08,   21.45,     false, false), # Pt
    BeamElementData(79,  196.97,   19.32,     false, false), # Au
    BeamElementData(80,  200.59,   13.534,    false, false), # Hg (liquid)
    BeamElementData(81,  204.38,   11.85,     false, false), # Tl
    BeamElementData(82,  207.2,    11.34,     false, false), # Pb
    BeamElementData(83,  208.98,   9.78,      false, false), # Bi
    BeamElementData(84,  209.0,    9.196,     true,  false), # Po
    BeamElementData(85,  210.0,    6.4,       true,  true),  # At (estimated solid density)
    BeamElementData(86,  222.0,    0.009074,  true,  false), # Rn (gas)
    # Period 7
    BeamElementData(87,  223.0,    2.48,      true,  true),  # Fr (estimated solid density)
    BeamElementData(88,  226.0,    5.5,       true,  false), # Ra
    BeamElementData(89,  227.0,    10.07,     true,  false), # Ac
    BeamElementData(90,  232.04,   11.724,    false, false), # Th
    BeamElementData(91,  231.04,   15.37,     false, false), # Pa
    BeamElementData(92,  238.03,   19.1,      false, false), # U
    BeamElementData(93,  237.0,    20.45,     true,  false), # Np
    BeamElementData(94,  244.0,    19.816,    true,  false), # Pu
    BeamElementData(95,  243.0,    13.67,     true,  false), # Am
    BeamElementData(96,  247.0,    13.51,     true,  false), # Cm
    BeamElementData(97,  247.0,    14.78,     true,  false), # Bk
    BeamElementData(98,  251.0,    15.1,      true,  false), # Cf
    BeamElementData(99,  252.0,    8.84,      true,  false), # Es
    BeamElementData(100, 257.0,    9.7,       true,  true),  # Fm (estimated)
    BeamElementData(101, 258.0,    10.3,      true,  true),  # Md (estimated)
    BeamElementData(102, 259.0,    9.9,       true,  true),  # No (estimated)
    BeamElementData(103, 266.0,    14.4,      true,  true),  # Lr (estimated)
    BeamElementData(104, 267.0,    23.2,      true,  true),  # Rf (estimated)
    BeamElementData(105, 268.0,    29.3,      true,  true),  # Db (estimated)
    BeamElementData(106, 269.0,    35.0,      true,  true),  # Sg (estimated)
    BeamElementData(107, 270.0,    37.1,      true,  true),  # Bh (estimated)
    BeamElementData(108, 277.0,    40.7,      true,  true),  # Hs (estimated)
    BeamElementData(109, 278.0,    37.4,      true,  true),  # Mt (estimated)
    BeamElementData(110, 281.0,    34.8,      true,  true),  # Ds (estimated)
    BeamElementData(111, 282.0,    28.7,      true,  true),  # Rg (estimated)
    BeamElementData(112, 285.0,    14.0,      true,  true),  # Cn (estimated)
    BeamElementData(113, 286.0,    16.0,      true,  true),  # Nh (estimated)
    BeamElementData(114, 289.0,    14.0,      true,  true),  # Fl (estimated)
    BeamElementData(115, 290.0,    13.5,      true,  true),  # Mc (estimated)
    BeamElementData(116, 293.0,    12.9,      true,  true),  # Lv (estimated)
    BeamElementData(117, 294.0,    7.2,       true,  true),  # Ts (estimated)
    BeamElementData(118, 294.0,    5.0,       true,  true),  # Og (estimated)
]

"""
    beam_kanaya_okayama_um(z::Int32, atomic_mass::Float64, density_g_cm3::Float64, energy_kev::Float64) -> Float64

Kanaya-Okayama electron penetration range in micrometers:
`R_KO = 0.0276 * A * E_0^1.67 / (Z^0.889 * rho)` (`E_0` in keV, `A` in g/mol, `rho` in g/cm^3).
Uses `exp(p * log(x))` instead of `Base.:^` for `--trim=safe` / WasmGC cleanliness and allocates 0 bytes.
"""
@inline function beam_kanaya_okayama_um(z::Int32, atomic_mass::Float64,
                                        density_g_cm3::Float64, energy_kev::Float64)::Float64
    (z > Int32(0) && isfinite(atomic_mass) && atomic_mass > 0.0 &&
     isfinite(density_g_cm3) && density_g_cm3 > 0.0 &&
     isfinite(energy_kev) && energy_kev > 0.0) || return NaN
    e_term = exp(1.67 * log(energy_kev))
    z_term = exp(0.889 * log(Float64(z)))
    return 0.0276 * atomic_mass * e_term / (z_term * density_g_cm3)
end

@inline function beam_kanaya_okayama_um(d::BeamElementData, energy_kev::Float64)::Float64
    return beam_kanaya_okayama_um(d.number, d.atomic_mass, d.density_g_cm3, energy_kev)
end
