# Self-contained 118-Element Periodic Table Element Viewer (0 B/frame steady-state).
# Physical constants (melting/boiling/sublimation points in K, first ionization
# energy in eV) are standard public IUPAC/NIST reference data.

using Strata

@enum ElementPhase::UInt8 begin
    PHASE_SOLID  = 1
    PHASE_LIQUID = 2
    PHASE_GAS    = 3
    PHASE_PLASMA = 4
end

struct ElementSpec
    number::Int32
    symbol::String
    name::String
    category::String
    group::Int32
    period::Int32
    column::Int32
    row::Int32
    melt_k::Float64
    boil_k::Float64
    sublime_k::Float64
    no_solid::Bool
    ionization_ev::Float64
    metal::Bool
    estimated::Bool
end

# All 118 elements (Z = 1..118); standard IUPAC/NIST physical constants.
# Lanthanides (57..71) sit on grid row 8 (cols 4..18); Actinides (89..103) on row 9 (cols 4..18).
# Predicted/unmeasured values (e.g. Z >= 104, Fr, At, heavy actinides) are marked estimated = true.
const ELEMENT_TABLE = ElementSpec[
    # Period 1
    ElementSpec(1,   "H",  "Hydrogen",      "nonmetal",         1,  1,  1, 1, 13.99,   20.271,  NaN,    false, 13.5984, false, false),
    ElementSpec(2,   "He", "Helium",        "noble gas",        18, 1, 18, 1, NaN,     4.222,   NaN,    true,  24.5874, false, false),
    # Period 2
    ElementSpec(3,   "Li", "Lithium",       "alkali metal",     1,  2,  1, 2, 453.65,  1603.0,  NaN,    false, 5.3917,  true,  false),
    ElementSpec(4,   "Be", "Beryllium",     "alkaline earth",   2,  2,  2, 2, 1560.0,  2742.0,  NaN,    false, 9.3227,  true,  false),
    ElementSpec(5,   "B",  "Boron",         "metalloid",        13, 2, 13, 2, 2349.0,  4200.0,  NaN,    false, 8.2980,  false, false),
    ElementSpec(6,   "C",  "Carbon",        "nonmetal",         14, 2, 14, 2, NaN,     NaN,     3915.0, false, 11.2603, false, false),
    ElementSpec(7,   "N",  "Nitrogen",      "nonmetal",         15, 2, 15, 2, 63.15,   77.355,  NaN,    false, 14.5341, false, false),
    ElementSpec(8,   "O",  "Oxygen",        "nonmetal",         16, 2, 16, 2, 54.36,   90.188,  NaN,    false, 13.6181, false, false),
    ElementSpec(9,   "F",  "Fluorine",      "halogen",          17, 2, 17, 2, 53.48,   85.03,   NaN,    false, 17.4228, false, false),
    ElementSpec(10,  "Ne", "Neon",          "noble gas",        18, 2, 18, 2, 24.56,   27.104,  NaN,    false, 21.5645, false, false),
    # Period 3
    ElementSpec(11,  "Na", "Sodium",        "alkali metal",     1,  3,  1, 3, 370.94,  1156.09, NaN,    false, 5.1391,  true,  false),
    ElementSpec(12,  "Mg", "Magnesium",     "alkaline earth",   2,  3,  2, 3, 923.0,   1363.0,  NaN,    false, 7.6462,  true,  false),
    ElementSpec(13,  "Al", "Aluminum",      "post-transition",  13, 3, 13, 3, 933.47,  2743.0,  NaN,    false, 5.9858,  true,  false),
    ElementSpec(14,  "Si", "Silicon",       "metalloid",        14, 3, 14, 3, 1687.0,  3538.0,  NaN,    false, 8.1517,  false, false),
    ElementSpec(15,  "P",  "Phosphorus",    "nonmetal",         15, 3, 15, 3, 317.3,   553.7,   NaN,    false, 10.4867, false, false),
    ElementSpec(16,  "S",  "Sulfur",        "nonmetal",         16, 3, 16, 3, 388.36,  717.8,   NaN,    false, 10.3600, false, false),
    ElementSpec(17,  "Cl", "Chlorine",      "halogen",          17, 3, 17, 3, 171.6,   239.11,  NaN,    false, 12.9676, false, false),
    ElementSpec(18,  "Ar", "Argon",         "noble gas",        18, 3, 18, 3, 83.81,   87.302,  NaN,    false, 15.7596, false, false),
    # Period 4
    ElementSpec(19,  "K",  "Potassium",     "alkali metal",     1,  4,  1, 4, 336.7,   1032.0,  NaN,    false, 4.3407,  true,  false),
    ElementSpec(20,  "Ca", "Calcium",       "alkaline earth",   2,  4,  2, 4, 1115.0,  1757.0,  NaN,    false, 6.1132,  true,  false),
    ElementSpec(21,  "Sc", "Scandium",      "transition metal", 3,  4,  3, 4, 1814.0,  3109.0,  NaN,    false, 6.5615,  true,  false),
    ElementSpec(22,  "Ti", "Titanium",      "transition metal", 4,  4,  4, 4, 1941.0,  3560.0,  NaN,    false, 6.8281,  true,  false),
    ElementSpec(23,  "V",  "Vanadium",      "transition metal", 5,  4,  5, 4, 2183.0,  3680.0,  NaN,    false, 6.7462,  true,  false),
    ElementSpec(24,  "Cr", "Chromium",      "transition metal", 6,  4,  6, 4, 2180.0,  2944.0,  NaN,    false, 6.7665,  true,  false),
    ElementSpec(25,  "Mn", "Manganese",     "transition metal", 7,  4,  7, 4, 1519.0,  2334.0,  NaN,    false, 7.4340,  true,  false),
    ElementSpec(26,  "Fe", "Iron",          "transition metal", 8,  4,  8, 4, 1811.0,  3134.0,  NaN,    false, 7.9024,  true,  false),
    ElementSpec(27,  "Co", "Cobalt",        "transition metal", 9,  4,  9, 4, 1768.0,  3200.0,  NaN,    false, 7.8810,  true,  false),
    ElementSpec(28,  "Ni", "Nickel",        "transition metal", 10, 4, 10, 4, 1728.0,  3003.0,  NaN,    false, 7.6398,  true,  false),
    ElementSpec(29,  "Cu", "Copper",        "transition metal", 11, 4, 11, 4, 1357.77, 2835.0,  NaN,    false, 7.7264,  true,  false),
    ElementSpec(30,  "Zn", "Zinc",          "transition metal", 12, 4, 12, 4, 692.68,  1180.0,  NaN,    false, 9.3942,  true,  false),
    ElementSpec(31,  "Ga", "Gallium",       "post-transition",  13, 4, 13, 4, 302.91,  2673.0,  NaN,    false, 5.9993,  true,  false),
    ElementSpec(32,  "Ge", "Germanium",     "metalloid",        14, 4, 14, 4, 1211.4,  3106.0,  NaN,    false, 7.8994,  false, false),
    ElementSpec(33,  "As", "Arsenic",       "metalloid",        15, 4, 15, 4, NaN,     NaN,     887.0,  false, 9.7886,  false, false),
    ElementSpec(34,  "Se", "Selenium",      "nonmetal",         16, 4, 16, 4, 494.0,   958.0,   NaN,    false, 9.7524,  false, false),
    ElementSpec(35,  "Br", "Bromine",       "halogen",          17, 4, 17, 4, 265.8,   332.0,   NaN,    false, 11.8138, false, false),
    ElementSpec(36,  "Kr", "Krypton",       "noble gas",        18, 4, 18, 4, 115.78,  119.93,  NaN,    false, 13.9996, false, false),
    # Period 5
    ElementSpec(37,  "Rb", "Rubidium",      "alkali metal",     1,  5,  1, 5, 312.45,  961.0,   NaN,    false, 4.1771,  true,  false),
    ElementSpec(38,  "Sr", "Strontium",     "alkaline earth",   2,  5,  2, 5, 1050.0,  1650.0,  NaN,    false, 5.6949,  true,  false),
    ElementSpec(39,  "Y",  "Yttrium",       "transition metal", 3,  5,  3, 5, 1799.0,  3203.0,  NaN,    false, 6.2173,  true,  false),
    ElementSpec(40,  "Zr", "Zirconium",     "transition metal", 4,  5,  4, 5, 2128.0,  4650.0,  NaN,    false, 6.6339,  true,  false),
    ElementSpec(41,  "Nb", "Niobium",       "transition metal", 5,  5,  5, 5, 2750.0,  5017.0,  NaN,    false, 6.7589,  true,  false),
    ElementSpec(42,  "Mo", "Molybdenum",    "transition metal", 6,  5,  6, 5, 2896.0,  4912.0,  NaN,    false, 7.0924,  true,  false),
    ElementSpec(43,  "Tc", "Technetium",    "transition metal", 7,  5,  7, 5, 2430.0,  4538.0,  NaN,    false, 7.2800,  true,  false),
    ElementSpec(44,  "Ru", "Ruthenium",     "transition metal", 8,  5,  8, 5, 2607.0,  4423.0,  NaN,    false, 7.3605,  true,  false),
    ElementSpec(45,  "Rh", "Rhodium",       "transition metal", 9,  5,  9, 5, 2237.0,  3968.0,  NaN,    false, 7.4589,  true,  false),
    ElementSpec(46,  "Pd", "Palladium",     "transition metal", 10, 5, 10, 5, 1828.05, 3236.0,  NaN,    false, 8.3369,  true,  false),
    ElementSpec(47,  "Ag", "Silver",        "transition metal", 11, 5, 11, 5, 1234.93, 2435.0,  NaN,    false, 7.5762,  true,  false),
    ElementSpec(48,  "Cd", "Cadmium",       "transition metal", 12, 5, 12, 5, 594.22,  1040.0,  NaN,    false, 8.9938,  true,  false),
    ElementSpec(49,  "In", "Indium",        "post-transition",  13, 5, 13, 5, 429.75,  2345.0,  NaN,    false, 5.7864,  true,  false),
    ElementSpec(50,  "Sn", "Tin",           "post-transition",  14, 5, 14, 5, 505.08,  2875.0,  NaN,    false, 7.3439,  true,  false),
    ElementSpec(51,  "Sb", "Antimony",      "metalloid",        15, 5, 15, 5, 903.78,  1908.0,  NaN,    false, 8.6084,  false, false),
    ElementSpec(52,  "Te", "Tellurium",     "metalloid",        16, 5, 16, 5, 722.66,  1261.0,  NaN,    false, 9.0096,  false, false),
    ElementSpec(53,  "I",  "Iodine",        "halogen",          17, 5, 17, 5, 386.85,  457.4,   NaN,    false, 10.4513, false, false),
    ElementSpec(54,  "Xe", "Xenon",         "noble gas",        18, 5, 18, 5, 161.40,  165.051, NaN,    false, 12.1298, false, false),
    # Period 6 (main + Lanthanides 57..71 on row 8, cols 4..18)
    ElementSpec(55,  "Cs", "Cesium",        "alkali metal",     1,  6,  1, 6, 301.59,  944.0,   NaN,    false, 3.8939,  true,  false),
    ElementSpec(56,  "Ba", "Barium",        "alkaline earth",   2,  6,  2, 6, 1000.0,  2118.0,  NaN,    false, 5.2117,  true,  false),
    ElementSpec(57,  "La", "Lanthanum",     "lanthanide",       3,  6,  4, 8, 1193.0,  3737.0,  NaN,    false, 5.5769,  true,  false),
    ElementSpec(58,  "Ce", "Cerium",        "lanthanide",       3,  6,  5, 8, 1068.0,  3716.0,  NaN,    false, 5.5387,  true,  false),
    ElementSpec(59,  "Pr", "Praseodymium",  "lanthanide",       3,  6,  6, 8, 1208.0,  3403.0,  NaN,    false, 5.4730,  true,  false),
    ElementSpec(60,  "Nd", "Neodymium",     "lanthanide",       3,  6,  7, 8, 1297.0,  3347.0,  NaN,    false, 5.5250,  true,  false),
    ElementSpec(61,  "Pm", "Promethium",    "lanthanide",       3,  6,  8, 8, 1315.0,  3273.0,  NaN,    false, 5.5820,  true,  true),
    ElementSpec(62,  "Sm", "Samarium",      "lanthanide",       3,  6,  9, 8, 1345.0,  2173.0,  NaN,    false, 5.6437,  true,  false),
    ElementSpec(63,  "Eu", "Europium",      "lanthanide",       3,  6, 10, 8, 1099.0,  1802.0,  NaN,    false, 5.6704,  true,  false),
    ElementSpec(64,  "Gd", "Gadolinium",    "lanthanide",       3,  6, 11, 8, 1585.0,  3273.0,  NaN,    false, 6.1498,  true,  false),
    ElementSpec(65,  "Tb", "Terbium",       "lanthanide",       3,  6, 12, 8, 1629.0,  3396.0,  NaN,    false, 5.8638,  true,  false),
    ElementSpec(66,  "Dy", "Dysprosium",    "lanthanide",       3,  6, 13, 8, 1680.0,  2840.0,  NaN,    false, 5.9389,  true,  false),
    ElementSpec(67,  "Ho", "Holmium",       "lanthanide",       3,  6, 14, 8, 1734.0,  2873.0,  NaN,    false, 6.0215,  true,  false),
    ElementSpec(68,  "Er", "Erbium",        "lanthanide",       3,  6, 15, 8, 1802.0,  3141.0,  NaN,    false, 6.1077,  true,  false),
    ElementSpec(69,  "Tm", "Thulium",       "lanthanide",       3,  6, 16, 8, 1818.0,  2223.0,  NaN,    false, 6.1843,  true,  false),
    ElementSpec(70,  "Yb", "Ytterbium",     "lanthanide",       3,  6, 17, 8, 1097.0,  1469.0,  NaN,    false, 6.2542,  true,  false),
    ElementSpec(71,  "Lu", "Lutetium",      "lanthanide",       3,  6, 18, 8, 1925.0,  3675.0,  NaN,    false, 5.4259,  true,  false),
    ElementSpec(72,  "Hf", "Hafnium",       "transition metal", 4,  6,  4, 6, 2506.0,  4876.0,  NaN,    false, 6.8251,  true,  false),
    ElementSpec(73,  "Ta", "Tantalum",      "transition metal", 5,  6,  5, 6, 3290.0,  5731.0,  NaN,    false, 7.5496,  true,  false),
    ElementSpec(74,  "W",  "Tungsten",      "transition metal", 6,  6,  6, 6, 3695.0,  5828.0,  NaN,    false, 7.8640,  true,  false),
    ElementSpec(75,  "Re", "Rhenium",       "transition metal", 7,  6,  7, 6, 3459.0,  5869.0,  NaN,    false, 7.8335,  true,  false),
    ElementSpec(76,  "Os", "Osmium",        "transition metal", 8,  6,  8, 6, 3306.0,  5285.0,  NaN,    false, 8.4382,  true,  false),
    ElementSpec(77,  "Ir", "Iridium",       "transition metal", 9,  6,  9, 6, 2719.0,  4403.0,  NaN,    false, 8.9670,  true,  false),
    ElementSpec(78,  "Pt", "Platinum",      "transition metal", 10, 6, 10, 6, 2041.4,  4098.0,  NaN,    false, 8.9587,  true,  false),
    ElementSpec(79,  "Au", "Gold",          "transition metal", 11, 6, 11, 6, 1337.33, 3243.0,  NaN,    false, 9.2255,  true,  false),
    ElementSpec(80,  "Hg", "Mercury",       "transition metal", 12, 6, 12, 6, 234.32,  629.88,  NaN,    false, 10.4375, true,  false),
    ElementSpec(81,  "Tl", "Thallium",      "post-transition",  13, 6, 13, 6, 577.0,   1746.0,  NaN,    false, 6.1082,  true,  false),
    ElementSpec(82,  "Pb", "Lead",          "post-transition",  14, 6, 14, 6, 600.61,  2022.0,  NaN,    false, 7.4167,  true,  false),
    ElementSpec(83,  "Bi", "Bismuth",       "post-transition",  15, 6, 15, 6, 544.7,   1837.0,  NaN,    false, 7.2855,  true,  false),
    ElementSpec(84,  "Po", "Polonium",      "post-transition",  16, 6, 16, 6, 527.0,   1235.0,  NaN,    false, 8.4170,  true,  false),
    ElementSpec(85,  "At", "Astatine",      "halogen",          17, 6, 17, 6, 575.0,   610.0,   NaN,    false, 9.3175,  false, true),
    ElementSpec(86,  "Rn", "Radon",         "noble gas",        18, 6, 18, 6, 202.0,   211.5,   NaN,    false, 10.7485, false, false),
    # Period 7 (main + Actinides 89..103 on row 9, cols 4..18)
    ElementSpec(87,  "Fr", "Francium",      "alkali metal",     1,  7,  1, 7, 300.0,   950.0,   NaN,    false, 4.0727,  true,  true),
    ElementSpec(88,  "Ra", "Radium",        "alkaline earth",   2,  7,  2, 7, 973.0,   2010.0,  NaN,    false, 5.2784,  true,  false),
    ElementSpec(89,  "Ac", "Actinium",      "actinide",         3,  7,  4, 9, 1323.0,  3471.0,  NaN,    false, 5.1700,  true,  false),
    ElementSpec(90,  "Th", "Thorium",       "actinide",         3,  7,  5, 9, 2023.0,  5061.0,  NaN,    false, 6.3067,  true,  false),
    ElementSpec(91,  "Pa", "Protactinium",  "actinide",         3,  7,  6, 9, 1841.0,  4300.0,  NaN,    false, 5.8900,  true,  true),
    ElementSpec(92,  "U",  "Uranium",       "actinide",         3,  7,  7, 9, 1405.3,  4404.0,  NaN,    false, 6.1941,  true,  false),
    ElementSpec(93,  "Np", "Neptunium",     "actinide",         3,  7,  8, 9, 912.0,   4273.0,  NaN,    false, 6.2657,  true,  false),
    ElementSpec(94,  "Pu", "Plutonium",     "actinide",         3,  7,  9, 9, 912.5,   3501.0,  NaN,    false, 6.0260,  true,  false),
    ElementSpec(95,  "Am", "Americium",     "actinide",         3,  7, 10, 9, 1449.0,  2880.0,  NaN,    false, 5.9738,  true,  false),
    ElementSpec(96,  "Cm", "Curium",        "actinide",         3,  7, 11, 9, 1613.0,  3383.0,  NaN,    false, 5.9915,  true,  false),
    ElementSpec(97,  "Bk", "Berkelium",     "actinide",         3,  7, 12, 9, 1259.0,  2900.0,  NaN,    false, 6.1979,  true,  true),
    ElementSpec(98,  "Cf", "Californium",   "actinide",         3,  7, 13, 9, 1173.0,  1743.0,  NaN,    false, 6.2817,  true,  true),
    ElementSpec(99,  "Es", "Einsteinium",   "actinide",         3,  7, 14, 9, 1133.0,  1269.0,  NaN,    false, 6.4200,  true,  true),
    ElementSpec(100, "Fm", "Fermium",       "actinide",         3,  7, 15, 9, 1800.0,  2800.0,  NaN,    false, 6.5000,  true,  true),
    ElementSpec(101, "Md", "Mendelevium",   "actinide",         3,  7, 16, 9, 1100.0,  2200.0,  NaN,    false, 6.5800,  true,  true),
    ElementSpec(102, "No", "Nobelium",      "actinide",         3,  7, 17, 9, 1100.0,  2200.0,  NaN,    false, 6.6500,  true,  true),
    ElementSpec(103, "Lr", "Lawrencium",    "actinide",         3,  7, 18, 9, 1900.0,  3100.0,  NaN,    false, 4.9000,  true,  true),
    ElementSpec(104, "Rf", "Rutherfordium", "transition metal", 4,  7,  4, 7, 2400.0,  5800.0,  NaN,    false, 6.0100,  true,  true),
    ElementSpec(105, "Db", "Dubnium",       "transition metal", 5,  7,  5, 7, 2600.0,  5500.0,  NaN,    false, 6.8900,  true,  true),
    ElementSpec(106, "Sg", "Seaborgium",    "transition metal", 6,  7,  6, 7, 2800.0,  5200.0,  NaN,    false, 7.8500,  true,  true),
    ElementSpec(107, "Bh", "Bohrium",       "transition metal", 7,  7,  7, 7, 2700.0,  4900.0,  NaN,    false, 7.7000,  true,  true),
    ElementSpec(108, "Hs", "Hassium",       "transition metal", 8,  7,  8, 7, 2600.0,  4600.0,  NaN,    false, 7.6000,  true,  true),
    ElementSpec(109, "Mt", "Meitnerium",    "transition metal", 9,  7,  9, 7, 2300.0,  4200.0,  NaN,    false, 8.3000,  true,  true),
    ElementSpec(110, "Ds", "Darmstadtium",  "transition metal", 10, 7, 10, 7, 1900.0,  3700.0,  NaN,    false, 9.6000,  true,  true),
    ElementSpec(111, "Rg", "Roentgenium",   "transition metal", 11, 7, 11, 7, 1500.0,  3200.0,  NaN,    false, 10.600,  true,  true),
    ElementSpec(112, "Cn", "Copernicium",   "transition metal", 12, 7, 12, 7, 283.0,   340.0,   NaN,    false, 11.970,  true,  true),
    ElementSpec(113, "Nh", "Nihonium",      "post-transition",  13, 7, 13, 7, 700.0,   1430.0,  NaN,    false, 7.3060,  true,  true),
    ElementSpec(114, "Fl", "Flerovium",     "post-transition",  14, 7, 14, 7, 284.0,   380.0,   NaN,    false, 8.5390,  true,  true),
    ElementSpec(115, "Mc", "Moscovium",     "post-transition",  15, 7, 15, 7, 670.0,   1400.0,  NaN,    false, 5.5800,  true,  true),
    ElementSpec(116, "Lv", "Livermorium",   "post-transition",  16, 7, 16, 7, 709.0,   1085.0,  NaN,    false, 7.5000,  true,  true),
    ElementSpec(117, "Ts", "Tennessine",    "halogen",          17, 7, 17, 7, 723.0,   883.0,   NaN,    false, 7.6400,  false, true),
    ElementSpec(118, "Og", "Oganesson",     "noble gas",        18, 7, 18, 7, 325.0,   450.0,   NaN,    false, 8.9140,  false, true),
]

const EV_ATOMIC_LABELS = String[string(i) for i in 1:118]
const DIATOMIC_NUMBERS = (Int32(1), Int32(7), Int32(8), Int32(9), Int32(17), Int32(35), Int32(53))

const EV_ATM_PA       = 101_325.0
const EV_BOLTZMANN    = 1.380649e-23
const EV_PLANCK       = 6.62607015e-34
const EV_E_MASS       = 9.1093837139e-31
const EV_E_CHARGE     = 1.602176634e-19

function ev_ionized_fraction(el::ElementSpec, kelvin::Float64)::Float64
    (!isfinite(kelvin) || kelvin <= 0.0 || !isfinite(el.ionization_ev) || el.ionization_ev <= 0.0) && return 0.0
    kT = EV_BOLTZMANN * kelvin
    base_val = 2.0 * pi * EV_E_MASS * kT / (EV_PLANCK * EV_PLANCK)
    saha = 2.0 * (base_val * sqrt(base_val)) *
           exp(-el.ionization_ev * EV_E_CHARGE / kT)
    !isfinite(saha) && return (saha > 0.0 ? 1.0 : 0.0)
    denom = saha + EV_ATM_PA / kT
    return denom > 0.0 ? sqrt(clamp(saha / denom, 0.0, 1.0)) : 0.0
end

function ev_phase_at(el::ElementSpec, kelvin::Float64)::ElementPhase
    if !isfinite(kelvin)
        return (isnan(kelvin) || kelvin < 0.0) ? (el.no_solid ? PHASE_LIQUID : PHASE_SOLID) : PHASE_PLASMA
    elseif (isfinite(el.boil_k) && kelvin >= el.boil_k) || (isfinite(el.sublime_k) && kelvin >= el.sublime_k)
        return ev_ionized_fraction(el, kelvin) >= 0.10 ? PHASE_PLASMA : PHASE_GAS
    elseif (isfinite(el.sublime_k) && kelvin < el.sublime_k) || (isfinite(el.melt_k) && kelvin < el.melt_k)
        return PHASE_SOLID
    elseif el.no_solid
        return PHASE_LIQUID
    elseif isfinite(el.melt_k) || isfinite(el.boil_k)
        return PHASE_LIQUID
    end
    return ev_ionized_fraction(el, kelvin) >= 0.10 ? PHASE_PLASMA : PHASE_LIQUID
end

# Visual palette
const EV_BG          = rgba(11, 17, 27)
const EV_PANEL       = rgba(16, 26, 40)
const EV_EDGE        = rgba(43, 60, 82)
const EV_INK         = rgba(238, 244, 250)
const EV_MUTED       = rgba(158, 178, 198)
const EV_QUIET       = rgba(112, 134, 158)
const EV_HEAT        = rgba(255, 173, 107)

const EV_PHASE_COLORS = (
    rgba(110, 226, 192), # Solid
    rgba(92, 200, 255),  # Liquid
    rgba(182, 160, 255), # Gas
    rgba(255, 132, 192), # Plasma
)
const EV_PHASE_FILLS = (
    rgba(20, 50, 46),
    rgba(14, 52, 78),
    rgba(36, 33, 70),
    rgba(58, 26, 58),
)
const EV_PHASE_NAMES = ("Solid", "Liquid", "Gas", "Plasma")

# Virtual 16:10 workspace (1440 x 900 -> 2160 x 1350 at 1.5x HiDPI)
const EV_VIEW_W      = 1440.0f0
const EV_VIEW_H      = 900.0f0
const EV_MAX_TEMP    = 30_000.0
const EV_TRACK_SPLIT = 0.62
const EV_SPLIT_TEMP  = 6500.0
const EV_PAUSE_BTN   = Rect(1272.0f0, 26.0f0, 148.0f0, 34.0f0)
const EV_TRACK       = Rect(248.0f0, 114.0f0, 1150.0f0, 6.0f0)

const EV_PRESETS = (
    ("77 K Liquid N2",    77.36),
    ("298 K Room Temp",   298.15),
    ("1811 K Iron Melts", 1811.0),
    ("5772 K Solar",      5772.0),
    ("25000 K Plasma",    25_000.0),
)
const EV_PRESET_BTNS = ntuple(
    i -> Rect(248.0f0 + 160.0f0 * Float32(i - 1), 145.0f0, 152.0f0, 24.0f0),
    length(EV_PRESETS),
)
const EV_PHASE_DESCS = (
    "Ordered vibrating lattice",
    "Flowing mobile surface",
    "Free / diatomic motion",
    "Saha ionization >= 10%",
)
const EV_GROUP_LABELS  = ntuple(i -> string(i), 18)
const EV_PERIOD_LABELS = ntuple(i -> string(i), 7)

# Periodic table grid box (inside left table panel Rect(20, 186, 1128, 682))
const EV_GRID_BOX    = Rect(50.0f0, 254.0f0, 1082.0f0, 598.0f0)
const EV_TILE_GAP    = 5.0f0
const EV_FBLOCK_GAP  = 25.0f0

function ev_grid_metrics(box::Rect)
    tile_w = (box.w - 17.0f0 * EV_TILE_GAP) / 18.0f0
    tile_h = (box.h - 8.0f0 * EV_TILE_GAP - EV_FBLOCK_GAP) / 9.0f0
    tile = floor(min(tile_w, tile_h))
    grid_w = 18.0f0 * tile + 17.0f0 * EV_TILE_GAP
    grid_h = 9.0f0 * tile + 8.0f0 * EV_TILE_GAP + EV_FBLOCK_GAP
    x0 = box.x + (box.w - grid_w) * 0.5f0
    y0 = box.y + (box.h - grid_h) * 0.5f0
    return (tile = tile, x0 = x0, y0 = y0, grid_w = grid_w, grid_h = grid_h)
end

const EV_GRID = ev_grid_metrics(EV_GRID_BOX)

function _ev_fmt_fixed(val::Float64, decimals::Int)::String
    !isfinite(val) && return "N/A"
    neg = val < 0.0
    av = abs(val)
    scale = decimals == 2 ? 100.0 : (decimals == 1 ? 10.0 : 1.0)
    rounded = round(Int64, av * scale)
    ip = div(rounded, Int64(scale))
    fp = mod(rounded, Int64(scale))
    s = (neg ? "-" : "") * string(ip)
    decimals == 0 && return s
    fstr = string(fp)
    while ncodeunits(fstr) < decimals
        fstr = "0" * fstr
    end
    return s * "." * fstr
end

function ev_viewport(w::Float32, h::Float32)::Tuple{Float32, Float32, Float32}
    scale = min(w / EV_VIEW_W, h / EV_VIEW_H)
    left = max(0.0f0, (w - EV_VIEW_W * scale) * 0.5f0)
    top  = max(0.0f0, (h - EV_VIEW_H * scale) * 0.5f0)
    return (scale, left, top)
end

function ev_slider_pos(kelvin::Float64)::Float64
    k = clamp(kelvin, 0.0, EV_MAX_TEMP)
    if k <= EV_SPLIT_TEMP
        return EV_TRACK_SPLIT * (k / EV_SPLIT_TEMP)
    end
    return EV_TRACK_SPLIT + (1.0 - EV_TRACK_SPLIT) * ((k - EV_SPLIT_TEMP) / (EV_MAX_TEMP - EV_SPLIT_TEMP))
end

function ev_slider_temp(pos::Float64)::Float64
    f = clamp(pos, 0.0, 1.0)
    if f <= EV_TRACK_SPLIT
        return EV_SPLIT_TEMP * (f / EV_TRACK_SPLIT)
    end
    return EV_SPLIT_TEMP + (EV_MAX_TEMP - EV_SPLIT_TEMP) * ((f - EV_TRACK_SPLIT) / (1.0 - EV_TRACK_SPLIT))
end

@inline ev_col_x(col::Int32)::Float32 = EV_GRID.x0 + Float32(col - 1) * (EV_GRID.tile + EV_TILE_GAP)

@inline function ev_row_y(row::Int32)::Float32
    extra = row >= Int32(8) ? EV_FBLOCK_GAP : 0.0f0
    return EV_GRID.y0 + Float32(row - 1) * (EV_GRID.tile + EV_TILE_GAP) + extra
end

@inline function ev_tile_bounds(col::Int32, row::Int32)::Rect
    return Rect(ev_col_x(col), ev_row_y(row), EV_GRID.tile, EV_GRID.tile)
end

function ev_tile_screen_rect(w::Float32, h::Float32, col::Int32, row::Int32)::Rect
    scale, left, top = ev_viewport(w, h)
    r = ev_tile_bounds(col, row)
    return Rect(left + r.x * scale, top + r.y * scale, r.w * scale, r.h * scale)
end

function ev_tile_rect(w::Float32, h::Float32, idx::Int)::Rect
    el = ELEMENT_TABLE[idx]
    return ev_tile_screen_rect(w, h, el.column, el.row)
end

function ev_tile_center(w::Float32, h::Float32, idx::Int)::Tuple{Float32, Float32}
    r = ev_tile_rect(w, h, idx)
    return (r.x + r.w * 0.5f0, r.y + r.h * 0.5f0)
end

function ev_preset_center(w::Float32, h::Float32, idx::Int)::Tuple{Float32, Float32}
    scale, left, top = ev_viewport(w, h)
    r = EV_PRESET_BTNS[idx]
    return (left + (r.x + r.w * 0.5f0) * scale, top + (r.y + r.h * 0.5f0) * scale)
end

function ev_slider_point(w::Float32, h::Float32, kelvin::Float64)::Tuple{Float32, Float32}
    scale, left, top = ev_viewport(w, h)
    pos = Float32(ev_slider_pos(kelvin))
    vx = EV_TRACK.x + pos * EV_TRACK.w
    vy = EV_TRACK.y + EV_TRACK.h * 0.5f0
    return (left + vx * scale, top + vy * scale)
end

function ev_pause_center(w::Float32, h::Float32)::Tuple{Float32, Float32}
    scale, left, top = ev_viewport(w, h)
    return (left + (EV_PAUSE_BTN.x + EV_PAUSE_BTN.w * 0.5f0) * scale,
            top  + (EV_PAUSE_BTN.y + EV_PAUSE_BTN.h * 0.5f0) * scale)
end

mutable struct ElementViewerState
    elements::Vector{ElementSpec}
    temperature::Float64
    time::Float32
    selected::Int32
    hovered::Int32
    paused::Bool
    dragging::Bool
    phases::Vector{ElementPhase}
    counts::Vector{Int32}
    temp_str::String
    phase_count_strs::Vector{String}
    phase_count_only_strs::Vector{String}
    sel_meta_str::String
    sel_melt_str::String
    sel_boil_str::String
    sel_ie_str::String
    sel_ion_str::String
    default_metrics::AppMetrics
end

function _ev_refresh_labels!(st::ElementViewerState)::Nothing
    st.temp_str = _ev_fmt_fixed(st.temperature, 1) * " K"
    for i in 1:4
        cstr = string(st.counts[i])
        st.phase_count_strs[i] = EV_PHASE_NAMES[i] * " " * cstr
        st.phase_count_only_strs[i] = cstr
    end
    el = st.elements[st.selected]
    st.sel_meta_str = "Z=" * string(el.number) * "  |  " * el.category
    est = el.estimated ? " (est.)" : ""
    if isfinite(el.sublime_k)
        st.sel_melt_str = "Sublimation: " * _ev_fmt_fixed(el.sublime_k, 1) * " K"
        st.sel_boil_str = "Triple pt < 1 atm"
    else
        st.sel_melt_str = el.no_solid ? "Melting: None (1 atm)" : "Melting: " * _ev_fmt_fixed(el.melt_k, 1) * " K" * est
        st.sel_boil_str = "Boiling: " * _ev_fmt_fixed(el.boil_k, 1) * " K" * est
    end
    st.sel_ie_str = "1st IE:  " * _ev_fmt_fixed(el.ionization_ev, 2) * " eV"
    frac = ev_ionized_fraction(el, st.temperature)
    st.sel_ion_str = "Ionization: " * _ev_fmt_fixed(100.0 * frac, 1) * "%"
    return nothing
end

function ev_update_phases!(st::ElementViewerState)::Nothing
    fill!(st.counts, Int32(0))
    for i in 1:length(st.elements)
        ph = ev_phase_at(st.elements[i], st.temperature)
        st.phases[i] = ph
        st.counts[Int(ph)] += Int32(1)
    end
    _ev_refresh_labels!(st)
    return nothing
end

function ev_set_temperature!(st::ElementViewerState, kelvin::Float64)::Nothing
    t = round(clamp(kelvin, 0.0, EV_MAX_TEMP) * 100.0) * 0.01
    if t != st.temperature
        st.temperature = t
        ev_update_phases!(st)
    end
    return nothing
end

function ev_set_selected!(st::ElementViewerState, idx::Int32)::Nothing
    c = clamp(idx, Int32(1), Int32(length(st.elements)))
    if c != st.selected
        st.selected = c
        _ev_refresh_labels!(st)
    end
    return nothing
end

function ElementViewerState(; temperature::Float64 = 298.15, selected::Int32 = Int32(26))
    els = copy(ELEMENT_TABLE)
    n = length(els)
    st = ElementViewerState(
        els,
        temperature,
        0.0f0,
        clamp(selected, Int32(1), Int32(n)),
        Int32(0),
        false,
        false,
        fill(PHASE_SOLID, n),
        zeros(Int32, 4),
        "",
        String["", "", "", ""],
        String["", "", "", ""],
        "",
        "",
        "",
        "",
        "",
        AppMetrics(),
    )
    ev_update_phases!(st)
    return st
end

function step_element_viewer!(st::ElementViewerState, input::InputState, dt::Float32, w::Float32, h::Float32)::Nothing
    scale, left, top = ev_viewport(w, h)
    scale > 0.0f0 || return nothing

    mx = (input.mouse_x - left) / scale
    my = (input.mouse_y - top) / scale
    mouse = Vec2(mx, my)

    st.hovered = Int32(0)
    @inbounds for i in 1:length(st.elements)
        el = st.elements[i]
        if hit_test(ev_tile_bounds(el.column, el.row), mouse)
            st.hovered = Int32(i)
            break
        end
    end

    if input.mouse_clicked
        track_hit = Rect(EV_TRACK.x - 10.0f0, EV_TRACK.y - 14.0f0, EV_TRACK.w + 20.0f0, 36.0f0)
        if hit_test(track_hit, mouse)
            st.dragging = true
        elseif hit_test(EV_PAUSE_BTN, mouse)
            st.paused = !st.paused
        elseif st.hovered > Int32(0)
            ev_set_selected!(st, st.hovered)
        else
            for i in 1:length(EV_PRESETS)
                if hit_test(EV_PRESET_BTNS[i], mouse)
                    ev_set_temperature!(st, EV_PRESETS[i][2])
                    break
                end
            end
        end
    end

    if st.dragging
        if input.mouse_down || input.mouse_clicked
            ev_set_temperature!(st, ev_slider_temp(Float64((mx - EV_TRACK.x) / EV_TRACK.w)))
        else
            st.dragging = false
        end
    end

    key = input.last_key
    step_k = (input.key_mod & MOD_SHIFT) == UInt16(0) ? 25.0 : 250.0
    if key == KEY_LEFT
        ev_set_temperature!(st, st.temperature - step_k)
    elseif key == KEY_RIGHT
        ev_set_temperature!(st, st.temperature + step_k)
    elseif key == KEY_HOME
        ev_set_temperature!(st, 0.0)
    elseif key == KEY_END
        ev_set_temperature!(st, EV_MAX_TEMP)
    elseif key == KEY_SPACE
        st.paused = !st.paused
    end

    if !st.paused
        st.time += clamp(dt, 0.0f0, 0.05f0)
    end
    return nothing
end

# ---------------------------------------------------------------------------
# Rendering Helpers (0 B/frame)
# ---------------------------------------------------------------------------

struct _EVCanvas
    list::DrawList
    atlas::SDFFontAtlas
    scale::Float32
    x::Float32
    y::Float32
end

@inline _ev_bounce(x::Float32)::Float32 = 1.0f0 - abs(mod(x, 2.0f0) - 1.0f0)

@inline function _ev_is_diatomic(num::Int32)::Bool
    return num == Int32(1) || num == Int32(7) || num == Int32(8) ||
           num == Int32(9) || num == Int32(17) || num == Int32(35) || num == Int32(53)
end

@inline function _ev_metal_color(num::Int32)::ColorRGBA
    num == Int32(29) && return rgba(244, 162, 114)
    num == Int32(79) && return rgba(255, 214, 102)
    num == Int32(55) && return rgba(242, 224, 148)
    return rgba(206, 226, 246)
end

@inline function _ev_box!(c::_EVCanvas, r::Rect, col::ColorRGBA; radius::Float32 = 0.0f0, border::Bool = false)::Nothing
    rr = RoundedRect(c.x + r.x * c.scale, c.y + r.y * c.scale, r.w * c.scale, r.h * c.scale, radius * c.scale)
    draw!(c.list, rr, border ? Stroke(col, max(1.0f0, c.scale)) : Fill(col))
    return nothing
end

@inline function _ev_dot!(c::_EVCanvas, x::Float32, y::Float32, rad::Float32, col::ColorRGBA)::Nothing
    draw!(c.list, Circle(c.x + x * c.scale, c.y + y * c.scale, rad * c.scale), Fill(col))
    return nothing
end

@inline function _ev_line!(c::_EVCanvas, x1::Float32, y1::Float32, x2::Float32, y2::Float32, col::ColorRGBA, w::Float32 = 1.0f0)::Nothing
    draw!(c.list, Line(c.x + x1 * c.scale, c.y + y1 * c.scale, c.x + x2 * c.scale, c.y + y2 * c.scale), Stroke(col, w * c.scale))
    return nothing
end

@inline function _ev_text!(c::_EVCanvas, x::Float32, y::Float32, txt::String, sz::Float32, col::ColorRGBA = EV_INK;
                           bold::Bool = false, mono::Bool = false, max_w::Float32 = Inf32)::Nothing
    draw_sdf_text_ellipsis!(c.list, c.atlas, c.x + x * c.scale, c.y + y * c.scale, txt,
                            sz * c.scale, col, max_w * c.scale; bold = bold, mono = mono)
    return nothing
end

function _ev_metallic!(c::_EVCanvas, r::Rect, num::Int32, t::Float32)::Nothing
    tint = _ev_metal_color(num)
    alphas = (UInt8(18), UInt8(30), UInt8(14))
    @inbounds for s in 0:2
        _ev_box!(c, Rect(r.x + 2.0f0, r.y + 3.0f0 + Float32(s) * 0.17f0 * r.h, r.w - 4.0f0, 0.14f0 * r.h),
                 with_alpha(tint, alphas[s + 1]); radius = 2.0f0)
    end
    sx = r.x + 8.0f0 + (r.w - 16.0f0) * _ev_bounce(t * 0.24f0 + Float32(num) * 0.19f0)
    _ev_line!(c, sx - 3.0f0, r.y + 4.0f0, sx + 2.0f0, r.y + 13.0f0, with_alpha(tint, UInt8(64)), 1.3f0)
    return nothing
end

function _ev_lattice!(c::_EVCanvas, r::Rect, t::Float32, seed::Float32, col::ColorRGBA, large::Bool)::Nothing
    cols = large ? 6 : 4
    rows = large ? 4 : 2
    start_x = large ? 0.18f0 : 0.14f0
    span_x  = large ? 0.64f0 : 0.72f0
    start_y = large ? 0.24f0 : 0.28f0
    span_y  = large ? 0.50f0 : 0.44f0
    rad = large ? 3.6f0 : 1.45f0
    amp = large ? 0.7f0 : 0.45f0
    for row in 0:(rows - 1), col_i in 0:(cols - 1)
        beat = t * 5.0f0 + seed + Float32(row) * 0.8f0 + Float32(col_i) * 0.55f0
        px = r.x + r.w * (start_x + Float32(col_i) * span_x / Float32(cols - 1)) + amp * cos(beat)
        py = r.y + r.h * (start_y + Float32(row) * span_y / Float32(rows - 1)) + amp * sin(beat)
        if col_i < cols - 1
            _ev_line!(c, px, py, px + r.w * span_x / Float32(cols - 1), py, with_alpha(col, UInt8(80)))
        end
        if row < rows - 1
            _ev_line!(c, px, py, px, py + r.h * span_y / Float32(rows - 1), with_alpha(col, UInt8(70)))
        end
        _ev_dot!(c, px, py, rad + 0.15f0 * sin(beat), with_alpha(col, UInt8(185)))
        if large
            _ev_dot!(c, px - 0.3f0 * rad, py - 0.3f0 * rad, 0.33f0 * rad, EV_INK)
        end
    end
    return nothing
end

function _ev_liquid!(c::_EVCanvas, r::Rect, t::Float32, seed::Float32, col::ColorRGBA, large::Bool)::Nothing
    segs = large ? 28 : 8
    pad = large ? 3.0f0 : 1.0f0
    dx = (r.w - 2.0f0 * pad) / Float32(segs)
    top_frac = large ? 0.50f0 : 0.36f0
    amp = large ? 0.08f0 : 0.12f0
    bottom = r.y + r.h - (large ? 3.0f0 : 1.0f0)
    for s in 0:(segs - 1)
        x = r.x + pad + Float32(s) * dx
        wave = sin(t * 3.0f0 + seed + Float32(s) * 0.55f0) + 0.4f0 * cos(t * 4.4f0 - Float32(s) * 0.65f0)
        y = r.y + r.h * (top_frac + amp * wave)
        _ev_box!(c, Rect(x, y, dx + 0.4f0, max(1.0f0, bottom - y)), with_alpha(col, UInt8(68)))
        _ev_box!(c, Rect(x, y, dx + 0.4f0, large ? 1.5f0 : 1.2f0), with_alpha(col, UInt8(200)))
    end
    np = large ? 10 : 3
    for i in 1:np
        px = r.x + r.w * (0.14f0 + 0.72f0 * _ev_bounce(t * 0.45f0 + seed + Float32(i) * 0.31f0))
        py = r.y + r.h * ((large ? 0.60f0 : 0.56f0) + 0.24f0 * _ev_bounce(t * 0.77f0 + Float32(i) * 0.73f0))
        _ev_dot!(c, px, py, large ? 2.8f0 : 1.25f0, with_alpha(col, UInt8(190)))
    end
    return nothing
end

function _ev_gas_plasma!(c::_EVCanvas, r::Rect, el::ElementSpec, ph::ElementPhase, t::Float32, seed::Float32, col::ColorRGBA, large::Bool)::Nothing
    plasma = ph == PHASE_PLASMA
    paired = !plasma && _ev_is_diatomic(el.number)
    speed = plasma ? 1.65f0 : 0.68f0
    rad = large ? 3.2f0 : 1.45f0
    np = large ? 14 : (paired ? 3 : 4)
    y_min = large ? 6.0f0 : 3.0f0
    y_span = max(6.0f0, r.h - 2.0f0 * y_min)
    x_pad = large ? 5.0f0 : 3.0f0
    x_span = max(6.0f0, r.w - 2.0f0 * x_pad)
    for i in 1:np
        fi = Float32(i)
        xpos = _ev_bounce(t * speed * (0.53f0 + 0.13f0 * fi) + seed * 0.17f0 + fi * 0.57f0)
        ypos = _ev_bounce(t * speed * (0.41f0 + 0.10f0 * fi) + seed * 0.26f0 + fi * 0.71f0)
        px = r.x + x_pad + x_span * xpos
        py = r.y + y_min + y_span * ypos
        if plasma
            chg = iseven(i) ? rgba(136, 213, 255) : col
            _ev_dot!(c, px, py, rad * (large ? 2.3f0 : 1.9f0), with_alpha(chg, UInt8(48)))
            _ev_line!(c, px, py, px + (xpos < 0.5f0 ? (large ? 5.0f0 : 3.5f0) : (large ? -5.0f0 : -3.5f0)), py - (large ? 3.0f0 : 2.0f0), with_alpha(chg, UInt8(145)), 1.1f0)
            _ev_dot!(c, px, py, iseven(i) ? rad * 0.7f0 : rad, chg)
        elseif paired
            ang = t * 2.2f0 + fi
            dx = 0.85f0 * rad * cos(ang)
            dy = 0.85f0 * rad * sin(ang)
            _ev_dot!(c, px - dx, py - dy, rad, with_alpha(col, UInt8(165)))
            _ev_dot!(c, px + dx, py + dy, rad, col)
        else
            _ev_dot!(c, px, py, rad, with_alpha(col, UInt8(190)))
        end
    end
    return nothing
end

function _ev_sample!(c::_EVCanvas, r::Rect, el::ElementSpec, ph::ElementPhase, t::Float32; large::Bool = false)::Nothing
    pidx = Int(ph)
    col = EV_PHASE_COLORS[pidx]
    _ev_box!(c, r, EV_PHASE_FILLS[pidx]; radius = 5.0f0)
    if (ph == PHASE_SOLID || ph == PHASE_LIQUID) && el.metal
        _ev_metallic!(c, r, el.number, t)
    end
    seed = Float32(el.number) * 0.43f0
    anim_r = large ? r : Rect(r.x + 3.0f0, r.y + 34.0f0, r.w - 6.0f0, r.h - 37.0f0)
    if ph == PHASE_SOLID
        _ev_lattice!(c, anim_r, t, seed, el.metal ? _ev_metal_color(el.number) : col, large)
    elseif ph == PHASE_LIQUID
        _ev_liquid!(c, anim_r, t, seed, el.metal ? _ev_metal_color(el.number) : col, large)
    else
        set_clip!(c.list, c.x + anim_r.x * c.scale, c.y + anim_r.y * c.scale, anim_r.w * c.scale, anim_r.h * c.scale)
        _ev_gas_plasma!(c, anim_r, el, ph, t, seed, col, large)
        reset_clip!(c.list)
    end
    _ev_box!(c, r, with_alpha(col, UInt8(135)); radius = 5.0f0, border = true)
    return nothing
end

function _ev_button!(c::_EVCanvas, r::Rect, txt::String; active::Bool = false)::Nothing
    _ev_box!(c, r, active ? rgba(58, 40, 34) : rgba(24, 36, 52); radius = 5.0f0)
    _ev_box!(c, r, active ? rgba(145, 96, 68) : EV_EDGE; radius = 5.0f0, border = true)
    _ev_text!(c, r.x + 8.0f0, r.y + (r.h - 13.0f0) * 0.5f0, txt, 11.5f0, active ? EV_HEAT : EV_MUTED; max_w = r.w - 14.0f0)
    return nothing
end

function _ev_render_controls!(c::_EVCanvas, st::ElementViewerState)::Nothing
    _ev_box!(c, Rect(20.0f0, 80.0f0, 1400.0f0, 96.0f0), EV_PANEL; radius = 10.0f0)
    _ev_box!(c, Rect(20.0f0, 80.0f0, 1400.0f0, 96.0f0), EV_EDGE; radius = 10.0f0, border = true)
    _ev_text!(c, 40.0f0, 91.0f0, "TEMPERATURE", 10.0f0, EV_HEAT; mono = true)
    _ev_text!(c, 40.0f0, 108.0f0, st.temp_str, 26.0f0, EV_INK; bold = true)
    _ev_text!(c, 40.0f0, 148.0f0, "PRESSURE   1 ATM", 10.0f0, EV_MUTED; mono = true)

    _ev_box!(c, EV_TRACK, rgba(55, 62, 78); radius = 3.0f0)
    filled = Float32(ev_slider_pos(st.temperature)) * EV_TRACK.w
    for seg in 0:19
        off = Float32(seg) * EV_TRACK.w / 20.0f0
        segw = min(filled - off, EV_TRACK.w / 20.0f0)
        segw > 0.0f0 || break
        hot = rgba(235 + div(seg, 2), 185 - 4 * seg, 112 + 4 * seg)
        _ev_box!(c, Rect(EV_TRACK.x + off, EV_TRACK.y, segw + 0.2f0, EV_TRACK.h), hot)
    end
    kx = EV_TRACK.x + filled
    ky = EV_TRACK.y + EV_TRACK.h * 0.5f0
    _ev_dot!(c, kx, ky, 9.0f0, rgba(112, 72, 58))
    _ev_dot!(c, kx, ky, 6.5f0, EV_HEAT)
    _ev_dot!(c, kx, ky, 2.5f0, rgba(255, 238, 215))

    _ev_text!(c, EV_TRACK.x, 126.0f0, "0 K", 10.0f0, EV_MUTED; mono = true)
    sx = EV_TRACK.x + Float32(EV_TRACK_SPLIT) * EV_TRACK.w
    _ev_line!(c, sx, 121.0f0, sx, 125.0f0, EV_QUIET)
    _ev_text!(c, sx - 22.0f0, 126.0f0, "6,500 K", 10.0f0, EV_MUTED; mono = true)
    _ev_text!(c, EV_TRACK.x + EV_TRACK.w - 56.0f0, 126.0f0, "30,000 K", 10.0f0, EV_MUTED; mono = true)

    for i in 1:length(EV_PRESETS)
        _ev_button!(c, EV_PRESET_BTNS[i], EV_PRESETS[i][1]; active = st.temperature == EV_PRESETS[i][2])
    end
    _ev_text!(c, 1080.0f0, 150.0f0, "← / → temp  •  Shift ×10  •  Space pause", 10.5f0, EV_MUTED; max_w = 320.0f0)
    return nothing
end

function _ev_render_placeholder!(c::_EVCanvas, col::Int32, row::Int32, rng_lbl::String, sym_lbl::String)::Nothing
    b = ev_tile_bounds(col, row)
    _ev_box!(c, b, rgba(20, 31, 47); radius = 5.0f0)
    _ev_box!(c, b, EV_EDGE; radius = 5.0f0, border = true)
    _ev_text!(c, b.x + 5.0f0, b.y + 8.0f0, rng_lbl, 8.5f0, EV_QUIET; mono = true, max_w = b.w - 10.0f0)
    _ev_text!(c, b.x + 5.0f0, b.y + 24.0f0, sym_lbl, 12.5f0, EV_MUTED; bold = true, max_w = b.w - 10.0f0)
    return nothing
end

function _ev_render_table!(c::_EVCanvas, st::ElementViewerState)::Nothing
    _ev_box!(c, Rect(20.0f0, 186.0f0, 1128.0f0, 682.0f0), EV_PANEL; radius = 10.0f0)
    _ev_box!(c, Rect(20.0f0, 186.0f0, 1128.0f0, 682.0f0), EV_EDGE; radius = 10.0f0, border = true)
    _ev_text!(c, 40.0f0, 200.0f0, "Elements (1–118)", 18.0f0, EV_INK; bold = true)

    for i in 1:4
        lx = 640.0f0 + Float32(i - 1) * 124.0f0
        _ev_dot!(c, lx, 210.0f0, 3.6f0, EV_PHASE_COLORS[i])
        _ev_text!(c, lx + 10.0f0, 203.0f0, st.phase_count_strs[i], 11.0f0, EV_MUTED; mono = true)
    end
    for i in 1:18
        _ev_text!(c, ev_col_x(Int32(i)) + EV_GRID.tile * 0.5f0 - 6.0f0, 234.0f0, EV_GROUP_LABELS[i], 10.0f0, EV_QUIET; mono = true)
    end
    for i in 1:7
        r1 = ev_tile_bounds(Int32(1), Int32(i))
        _ev_text!(c, 32.0f0, r1.y + EV_GRID.tile * 0.5f0 - 6.0f0, EV_PERIOD_LABELS[i], 10.0f0, EV_QUIET; mono = true)
    end

    # Subtle separator between main table (row 7) and f-block (row 8)
    sep_y = ev_row_y(Int32(8)) - EV_FBLOCK_GAP * 0.5f0 - EV_TILE_GAP * 0.5f0
    _ev_line!(c, ev_col_x(Int32(4)), sep_y, ev_col_x(Int32(18)) + EV_GRID.tile, sep_y, with_alpha(EV_EDGE, UInt8(160)))

    # Lanthanide & Actinide row labels in cols 1..3 space to the left of col 4
    f_lbl_x = ev_col_x(Int32(1)) + 8.0f0
    f_lbl_w = ev_col_x(Int32(4)) - f_lbl_x - 14.0f0
    y_la = ev_row_y(Int32(8))
    y_ac = ev_row_y(Int32(9))
    _ev_text!(c, f_lbl_x, y_la + 11.0f0, "Lanthanides", 11.5f0, EV_MUTED; bold = true, max_w = f_lbl_w)
    _ev_text!(c, f_lbl_x, y_la + 28.0f0, "57–71", 10.0f0, EV_QUIET; mono = true, max_w = f_lbl_w)
    _ev_text!(c, f_lbl_x, y_ac + 11.0f0, "Actinides", 11.5f0, EV_MUTED; bold = true, max_w = f_lbl_w)
    _ev_text!(c, f_lbl_x, y_ac + 28.0f0, "89–103", 10.0f0, EV_QUIET; mono = true, max_w = f_lbl_w)

    # Group 3 placeholders in Period 6 & 7
    _ev_render_placeholder!(c, Int32(3), Int32(6), "57–71",  "La–Lu")
    _ev_render_placeholder!(c, Int32(3), Int32(7), "89–103", "Ac–Lr")

    @inbounds for i in 1:length(st.elements)
        el = st.elements[i]
        b = ev_tile_bounds(el.column, el.row)
        ph = st.phases[i]
        _ev_sample!(c, b, el, ph, st.time)
        _ev_text!(c, b.x + 4.5f0, b.y + 3.0f0, EV_ATOMIC_LABELS[el.number], 8.5f0, EV_MUTED; mono = true)
        _ev_dot!(c, b.x + b.w - 7.5f0, b.y + 7.5f0, 2.2f0, EV_PHASE_COLORS[Int(ph)])
        _ev_text!(c, b.x + 4.5f0, b.y + 13.5f0, el.symbol, 16.0f0, EV_INK; bold = true, max_w = b.w - 9.0f0)
        if Int32(i) == st.selected || Int32(i) == st.hovered
            _ev_box!(c, b, Int32(i) == st.selected ? EV_HEAT : EV_INK; radius = 5.0f0, border = true)
        end
    end
    return nothing
end

function _ev_render_detail!(c::_EVCanvas, st::ElementViewerState)::Nothing
    # Selected Element inspector card
    _ev_box!(c, Rect(1160.0f0, 186.0f0, 260.0f0, 456.0f0), EV_PANEL; radius = 10.0f0)
    _ev_box!(c, Rect(1160.0f0, 186.0f0, 260.0f0, 456.0f0), EV_EDGE; radius = 10.0f0, border = true)
    el = st.elements[st.selected]
    ph = st.phases[st.selected]
    pidx = Int(ph)
    col = EV_PHASE_COLORS[pidx]

    _ev_text!(c, 1176.0f0, 198.0f0, "SELECTED ELEMENT", 10.5f0, EV_MUTED; mono = true)
    _ev_sample!(c, Rect(1176.0f0, 220.0f0, 228.0f0, 134.0f0), el, ph, st.time; large = true)
    _ev_box!(c, Rect(1184.0f0, 228.0f0, 44.0f0, 26.0f0), with_alpha(EV_BG, UInt8(220)); radius = 4.0f0)
    _ev_text!(c, 1192.0f0, 233.0f0, el.symbol, 14.0f0, EV_INK; bold = true)

    _ev_text!(c, 1176.0f0, 368.0f0, el.name, 23.0f0, EV_INK; bold = true, max_w = 228.0f0)
    _ev_text!(c, 1176.0f0, 397.0f0, st.sel_meta_str, 12.0f0, EV_MUTED; max_w = 228.0f0)

    _ev_box!(c, Rect(1176.0f0, 424.0f0, 228.0f0, 28.0f0), EV_PHASE_FILLS[pidx]; radius = 5.0f0)
    _ev_dot!(c, 1190.0f0, 438.0f0, 3.5f0, col)
    _ev_text!(c, 1200.0f0, 431.0f0, EV_PHASE_NAMES[pidx], 13.0f0, col; bold = true)
    _ev_text!(c, 1304.0f0, 432.0f0, st.temp_str, 11.0f0, EV_MUTED; mono = true, max_w = 94.0f0)

    _ev_text!(c, 1176.0f0, 466.0f0, st.sel_melt_str, 11.5f0, EV_INK; mono = true, max_w = 228.0f0)
    _ev_text!(c, 1176.0f0, 488.0f0, st.sel_boil_str, 11.5f0, EV_INK; mono = true, max_w = 228.0f0)
    _ev_text!(c, 1176.0f0, 510.0f0, st.sel_ie_str, 11.5f0, EV_MUTED; mono = true, max_w = 228.0f0)
    _ev_line!(c, 1176.0f0, 536.0f0, 1404.0f0, 536.0f0, EV_EDGE)
    if ph == PHASE_GAS || ph == PHASE_PLASMA
        _ev_text!(c, 1176.0f0, 548.0f0, st.sel_ion_str, 12.0f0, col; mono = true, max_w = 228.0f0)
    end
    _ev_text!(c, 1176.0f0, 616.0f0, "Select any tile to inspect an element.", 11.0f0, EV_QUIET; max_w = 228.0f0)

    # Phase States legend card
    _ev_box!(c, Rect(1160.0f0, 654.0f0, 260.0f0, 214.0f0), EV_PANEL; radius = 10.0f0)
    _ev_box!(c, Rect(1160.0f0, 654.0f0, 260.0f0, 214.0f0), EV_EDGE; radius = 10.0f0, border = true)
    _ev_text!(c, 1176.0f0, 666.0f0, "PHASE STATES AT 1 ATM", 10.0f0, EV_MUTED; mono = true)
    for i in 1:4
        cy = 688.0f0 + Float32(i - 1) * 42.0f0
        cr = Rect(1176.0f0, cy, 228.0f0, 36.0f0)
        pcol = EV_PHASE_COLORS[i]
        _ev_box!(c, cr, EV_PHASE_FILLS[i]; radius = 5.0f0)
        _ev_box!(c, cr, with_alpha(pcol, UInt8(105)); radius = 5.0f0, border = true)
        _ev_dot!(c, 1188.0f0, cy + 12.0f0, 3.2f0, pcol)
        _ev_text!(c, 1197.0f0, cy + 5.0f0, EV_PHASE_NAMES[i], 11.5f0, pcol; bold = true)
        _ev_text!(c, 1368.0f0, cy + 6.0f0, st.phase_count_only_strs[i], 11.0f0, EV_INK; mono = true, max_w = 30.0f0)
        _ev_text!(c, 1188.0f0, cy + 20.0f0, EV_PHASE_DESCS[i], 9.5f0, EV_MUTED; max_w = 204.0f0)
    end
    return nothing
end

function build_element_viewer_frame!(list::DrawList, st::ElementViewerState, ui::UIContext,
                                     w::Float32, h::Float32, metrics::AppMetrics)::Nothing
    reset!(list)
    draw!(list, Rect(0.0f0, 0.0f0, w, h), Fill(EV_BG))
    scale, ox, oy = ev_viewport(w, h)
    c = _EVCanvas(list, ui.atlas, scale, ox, oy)

    _ev_line!(c, 22.0f0, 18.0f0, 38.0f0, 13.0f0, EV_HEAT, 2.0f0)
    _ev_line!(c, 22.0f0, 23.0f0, 35.0f0, 19.0f0, EV_HEAT, 2.0f0)
    _ev_line!(c, 22.0f0, 28.0f0, 32.0f0, 25.0f0, EV_HEAT, 2.0f0)
    _ev_text!(c, 46.0f0, 13.0f0, "STRATA  /  ELEMENT VIEWER", 10.5f0, EV_HEAT; mono = true)
    _ev_text!(c, 20.0f0, 27.0f0, "Periodic Table", 30.0f0, EV_INK; bold = true)
    _ev_text!(c, 260.0f0, 42.0f0, "Heat all 118 elements and watch their particles change motion.", 12.0f0, EV_MUTED)
    _ev_button!(c, EV_PAUSE_BTN, st.paused ? "Resume Motion" : "Pause Motion"; active = st.paused)

    _ev_render_controls!(c, st)
    _ev_render_table!(c, st)
    _ev_render_detail!(c, st)
    _ev_text!(c, 22.0f0, 876.0f0, "Phase estimates at 1 atm (Saha ionization >= 10% shown as Plasma). Particle motion is illustrative.", 10.5f0, EV_MUTED)
    return nothing
end

build_element_viewer_frame!(list::DrawList, st::ElementViewerState, ui::UIContext, w::Float32, h::Float32)::Nothing =
    build_element_viewer_frame!(list, st, ui, w, h, st.default_metrics)
