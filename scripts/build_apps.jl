#!/usr/bin/env julia
# Build standalone PackageCompiler.jl demo applications (all 8 demos or a named subset)
# into build/apps/ and release zip archives into build/dist/.
#
# Usage:
#   julia --startup-file=no --project=scripts/apps scripts/build_apps.jl [all|<name>...] [flags]
#
# Flags:
#   --list                List available demo names and exit
#   --dry-run             Print planned build targets and exit without building
#   --separate            Build one standalone bundle per demo instead of a shared bundle
#   --no-zip              Skip creating release .zip archives in build/dist/
#   --no-smoke            Skip clean-environment headless smoke verification
#   --force               Overwrite existing target directories
#   --out-dir=DIR         Output directory for app bundles (default: build/apps)
#   --dist-dir=DIR        Output directory for zip archives (default: build/dist)
#   --cpu-target=TARGET   Override PackageCompiler cpu_target
#   -h, --help            Show this help message

include(joinpath(@__DIR__, "trim_build_helper.jl"))

const ROOT = normpath(joinpath(@__DIR__, ".."))
const DEFAULT_APP_PKG_DIR = joinpath(@__DIR__, "apps", "StrataDemos")

struct DemoAppSpec
    name::String
    exe_name::String
    entrypoint::String
    submodule::String
    entry_rel::String
    title::String
    smoke_args::Vector{String}
    precompile_args::Vector{String}
end

const DEMO_APPS = DemoAppSpec[
    DemoAppSpec(
        "gallery",
        "strata_gallery",
        "julia_main_gallery",
        "GalleryApp",
        "examples/widget_gallery.jl",
        "Interactive Widget Gallery",
        ["--headless", "--backend=cpu", "--frames=10"],
        ["--headless", "--backend=cpu", "--frames=3"],
    ),
    DemoAppSpec(
        "studio",
        "strata_studio",
        "julia_main_studio",
        "StudioApp",
        "examples/studio_inspector.jl",
        "Strata Studio / Inspector",
        ["--headless", "--backend=cpu", "--frames=10"],
        ["--headless", "--backend=cpu", "--frames=3"],
    ),
    DemoAppSpec(
        "hmi",
        "strata_hmi",
        "julia_main_hmi",
        "HMIApp",
        "examples/process_hmi.jl",
        "Vacuum & Thermal Process HMI",
        ["--headless", "--backend=cpu", "--frames=10"],
        ["--headless", "--backend=cpu", "--frames=3"],
    ),
    DemoAppSpec(
        "demo",
        "strata_demo",
        "julia_main_demo",
        "DemoApp",
        "examples/demo.jl",
        "Core Strata Demo",
        ["--headless", "--backend=cpu", "--scene=1", "--frames=10"],
        ["--headless", "--backend=cpu", "--scene=1", "--frames=3"],
    ),
    DemoAppSpec(
        "rga",
        "strata_rga",
        "julia_main_rga",
        "RGAApp",
        "examples/rga_viewer.jl",
        "RGA Spectrum Analyzer",
        ["--headless", "--backend=cpu", "--frames=10"],
        ["--headless", "--backend=cpu", "--frames=3"],
    ),
    DemoAppSpec(
        "vacuum",
        "strata_vacuum",
        "julia_main_vacuum",
        "VacuumApp",
        "examples/vacuum_monitor.jl",
        "Live Vacuum Telemetry Monitor",
        ["--headless", "--backend=cpu", "--frames=10"],
        ["--headless", "--backend=cpu", "--frames=3"],
    ),
    DemoAppSpec(
        "vtools",
        "strata_vtools",
        "julia_main_vtools",
        "VToolsApp",
        "examples/vacuum_tools.jl",
        "Vacuum Units & Gauge Utility",
        ["--headless", "--backend=cpu", "--frames=10"],
        ["--headless", "--backend=cpu", "--frames=3"],
    ),
    DemoAppSpec(
        "plife",
        "strata_plife",
        "julia_main_plife",
        "PLifeApp",
        "examples/particle_life.jl",
        "ParticleLife 2D Simulation",
        ["--headless", "--backend=cpu", "--frames=10"],
        ["--headless", "--backend=cpu", "--frames=3"],
    ),
]

const DEMO_APP_BY_NAME = Dict{String, DemoAppSpec}(s.name => s for s in DEMO_APPS)

struct BuildAppsConfig
    names::Vector{String}
    list_only::Bool
    dry_run::Bool
    separate::Bool
    no_zip::Bool
    no_smoke::Bool
    force::Bool
    show_help::Bool
    out_dir::String
    dist_dir::String
    cpu_target::String
end

struct BuildTarget
    bundle_name::String
    app_dir::String
    zip_path::String
    specs::Vector{DemoAppSpec}
    executables::Vector{Pair{String, String}}
end

function _resolve_path_arg(raw::AbstractString, root::String)::String
    s = String(raw)
    isempty(s) && error("Path argument cannot be empty")
    return isabspath(s) ? normpath(s) : normpath(joinpath(root, s))
end

function parse_build_apps_args(args::Vector{String}; root::String = ROOT)::BuildAppsConfig
    names = String[]
    list_only = false
    dry_run = false
    separate = false
    no_zip = false
    no_smoke = false
    force = false
    show_help = false
    out_dir = joinpath(root, "build", "apps")
    dist_dir = joinpath(root, "build", "dist")
    cpu_target = ""

    for a in args
        isempty(a) && continue
        if a == "--list"
            list_only = true
        elseif a == "--dry-run"
            dry_run = true
        elseif a == "--separate"
            separate = true
        elseif a == "--no-zip"
            no_zip = true
        elseif a == "--no-smoke"
            no_smoke = true
        elseif a == "--force"
            force = true
        elseif a == "-h" || a == "--help"
            show_help = true
        elseif startswith(a, "--out-dir=")
            out_dir = _resolve_path_arg(SubString(a, 11), root)
        elseif startswith(a, "--dist-dir=")
            dist_dir = _resolve_path_arg(SubString(a, 12), root)
        elseif startswith(a, "--cpu-target=")
            cpu_target = String(SubString(a, 14))
            isempty(cpu_target) && error("--cpu-target= cannot be empty")
        elseif startswith(a, "-")
            error("Unknown flag '$a'. Run with --help for usage.")
        elseif a == "all"
            for spec in DEMO_APPS
                (spec.name in names) || push!(names, spec.name)
            end
        elseif haskey(DEMO_APP_BY_NAME, a)
            (a in names) || push!(names, a)
        else
            valid = join([s.name for s in DEMO_APPS], ", ")
            error("Unknown demo name '$a'. Valid names: all, $valid")
        end
    end

    if isempty(names)
        names = String[s.name for s in DEMO_APPS]
    end

    return BuildAppsConfig(
        names,
        list_only,
        dry_run,
        separate,
        no_zip,
        no_smoke,
        force,
        show_help,
        out_dir,
        dist_dir,
        cpu_target,
    )
end

function _default_os_tag(; is_windows::Bool = Sys.iswindows(), is_apple::Bool = Sys.isapple())::String
    return is_windows ? "windows" : (is_apple ? "macos" : "linux")
end

function plan_build_targets(
    specs::Vector{DemoAppSpec};
    separate::Bool = false,
    os_tag::String = _default_os_tag(),
    arch_tag::String = string(Sys.ARCH),
    out_dir::String = joinpath(ROOT, "build", "apps"),
    dist_dir::String = joinpath(ROOT, "build", "dist"),
)::Vector{BuildTarget}
    isempty(specs) && error("At least one demo spec is required")
    targets = BuildTarget[]
    if length(specs) == 1 || separate
        for spec in specs
            bundle_name = "$(spec.exe_name)-$(os_tag)-$(arch_tag)"
            push!(targets, BuildTarget(
                bundle_name,
                joinpath(out_dir, bundle_name),
                joinpath(dist_dir, bundle_name * ".zip"),
                DemoAppSpec[spec],
                Pair{String, String}[spec.exe_name => spec.entrypoint],
            ))
        end
    else
        bundle_name = "strata-demos-$(os_tag)-$(arch_tag)"
        push!(targets, BuildTarget(
            bundle_name,
            joinpath(out_dir, bundle_name),
            joinpath(dist_dir, bundle_name * ".zip"),
            copy(specs),
            Pair{String, String}[s.exe_name => s.entrypoint for s in specs],
        ))
    end
    return targets
end

function write_precompile_workload(path::String, specs::Vector{DemoAppSpec})::String
    open(path, "w") do io
        println(io, "using StrataDemos")
        println(io)
        for spec in specs
            args_lit = join(repr.(spec.precompile_args), ", ")
            println(io, "let rc = StrataDemos.$(spec.submodule).main(String[$(args_lit)])")
            println(io, "    rc == Cint(0) || error(\"Precompile workload failed for $(spec.name): rc=\$rc\")")
            println(io, "end")
        end
    end
    return path
end

function _is_sdl2_lib_name(fname::String; is_windows::Bool, is_apple::Bool)::Bool
    low = lowercase(fname)
    if is_windows
        return low == "sdl2.dll"
    elseif is_apple
        return startswith(low, "libsdl2") && endswith(low, ".dylib")
    else
        return startswith(low, "libsdl2") && (endswith(low, ".so") || contains(low, ".so."))
    end
end

function _is_freetype_lib_name(fname::String; is_windows::Bool, is_apple::Bool)::Bool
    low = lowercase(fname)
    if is_windows
        return low == "libfreetype-6.dll" || low == "freetype.dll"
    elseif is_apple
        return startswith(low, "libfreetype") && endswith(low, ".dylib")
    else
        return startswith(low, "libfreetype") && (endswith(low, ".so") || contains(low, ".so."))
    end
end

function verify_bundled_artifacts(
    app_dir::String;
    is_windows::Bool = Sys.iswindows(),
    is_apple::Bool = Sys.isapple(),
)::NamedTuple{(:sdl2, :freetype), Tuple{Vector{String}, Vector{String}}}
    art_dir = joinpath(app_dir, "share", "julia", "artifacts")
    isdir(art_dir) || error("Bundled artifacts directory missing: $art_dir")

    sdl2_hits = String[]
    ft_hits = String[]
    for (rpath, _, files) in walkdir(art_dir; follow_symlinks = false)
        for f in files
            full = joinpath(rpath, f)
            if _is_sdl2_lib_name(f; is_windows = is_windows, is_apple = is_apple)
                push!(sdl2_hits, full)
            elseif _is_freetype_lib_name(f; is_windows = is_windows, is_apple = is_apple)
                push!(ft_hits, full)
            end
        end
    end

    isempty(sdl2_hits) && error("SDL2 shared library not found in bundled artifacts under $art_dir")
    isempty(ft_hits) && error("FreeType shared library not found in bundled artifacts under $art_dir")
    return (sdl2 = sort!(sdl2_hits), freetype = sort!(ft_hits))
end

function stage_bundle_extras!(
    root::String,
    app_dir::String,
    specs::Vector{DemoAppSpec};
    is_windows::Bool = Sys.iswindows(),
)::Nothing
    fonts_src = joinpath(root, "assets", "fonts")
    isdir(fonts_src) || error("Missing fallback fonts directory: $fonts_src")
    fonts_dst = joinpath(app_dir, "assets", "fonts")
    mkpath(dirname(fonts_dst))
    cp(fonts_src, fonts_dst; force = true)

    ext = is_windows ? ".exe" : ""
    readme_path = joinpath(app_dir, "README.txt")
    open(readme_path, "w") do io
        println(io, "Strata.jl Standalone Demo Applications")
        println(io, "======================================")
        println(io)
        println(io, "No Julia installation or external SDL2/FreeType setup is required.")
        println(io, "Executables are located in the bin$(is_windows ? "\\" : "/") directory:")
        println(io)
        for spec in specs
            println(io, "  bin$(is_windows ? "\\" : "/")$(spec.exe_name)$(ext)   - $(spec.title)")
        end
        println(io)
        println(io, "Common flags:")
        println(io, "  --backend=gl    OpenGL 3.3 Core GPU backend (default for most demos)")
        println(io, "  --backend=cpu   Pure-Julia CPU software rasterizer (no GPU required)")
        println(io, "  --help          Print application-specific options")
    end
    return nothing
end

function _norm_path_entry(p::AbstractString; is_windows::Bool)::String
    s = String(rstrip(String(p), ('/', '\\')))
    return is_windows ? lowercase(replace(s, '/' => '\\')) : s
end

function _isolated_smoke_env(
    root::String;
    base_env = ENV,
    is_windows::Bool = Sys.iswindows(),
    julia_bindir::String = Sys.BINDIR,
)::Dict{String, String}
    out = Dict{String, String}()
    strip_keys = Set{String}([
        "STRATA_LIBFREETYPE",
        "JULIA_DEPOT_PATH",
        "JULIA_LOAD_PATH",
        "JULIA_PROJECT",
        "JULIA_BINDIR",
        "JULIA_NUM_THREADS",
        "LD_LIBRARY_PATH",
        "DYLD_LIBRARY_PATH",
        "PATH",
    ])
    for (k, v) in base_env
        ks = String(k)
        (ks in strip_keys || (is_windows && uppercase(ks) in strip_keys)) && continue
        out[ks] = String(v)
    end

    if is_windows
        sysroot = String(rstrip(get(base_env, "SystemRoot", get(base_env, "SYSTEMROOT", "C:\\Windows")), ('/', '\\')))
        out["PATH"] = "$(sysroot)\\System32;$(sysroot)"
    else
        raw_path = String(get(base_env, "PATH", "/usr/bin:/bin"))
        win_deps = _norm_path_entry(string(rstrip(replace(root, '\\' => '/'), '/'), "/build/win-deps"); is_windows = false)
        jbin = _norm_path_entry(julia_bindir; is_windows = false)
        kept = String[]
        for seg in split(raw_path, ':'; keepempty = false)
            nseg = _norm_path_entry(seg; is_windows = false)
            (nseg == jbin || nseg == win_deps) && continue
            push!(kept, String(seg))
        end
        out["PATH"] = isempty(kept) ? "/usr/bin:/bin" : join(kept, ':')
    end
    return out
end

function smoke_check_bundle!(app_dir::String, specs::Vector{DemoAppSpec}, root::String)::Nothing
    ext = Sys.iswindows() ? ".exe" : ""
    env_map = _isolated_smoke_env(root)
    for spec in specs
        exe_path = joinpath(app_dir, "bin", spec.exe_name * ext)
        isfile(exe_path) || error("Expected built executable missing: $exe_path")
        cmd = Cmd(`$exe_path $(spec.smoke_args)`; dir = app_dir, env = env_map)
        buf = IOBuffer()
        proc = run(pipeline(ignorestatus(cmd); stdout = buf, stderr = buf); wait = true)
        out = String(take!(buf))
        print(out)
        proc.exitcode == 0 || error("Smoke test failed for $(spec.exe_name) (exit=$(proc.exitcode))")
        occursin(r"(?m)^max_frame_alloc_bytes=0\r?$", out) ||
            error("Smoke test for $(spec.exe_name) did not report max_frame_alloc_bytes=0")
    end
    return nothing
end

function _find_symlinks(root::AbstractString)::Vector{String}
    links = String[]
    for (rpath, dirs, files) in walkdir(root; follow_symlinks = false)
        for d in dirs
            p = joinpath(rpath, d)
            islink(p) && push!(links, p)
        end
        for f in files
            p = joinpath(rpath, f)
            islink(p) && push!(links, p)
        end
    end
    return sort!(links)
end

function _is_same_or_ancestor(ancestor::AbstractString, descendant::AbstractString)::Bool
    a_parts = splitpath(normpath(String(ancestor)))
    d_parts = splitpath(normpath(String(descendant)))
    if Sys.iswindows()
        a_parts = lowercase.(a_parts)
        d_parts = lowercase.(d_parts)
    end
    length(a_parts) <= length(d_parts) || return false
    return view(d_parts, 1:length(a_parts)) == a_parts
end

function materialize_symlinks!(root::AbstractString; max_passes::Int = 10)::Int
    isdir(root) || error("Cannot materialize symlinks in missing directory: $root")
    materialized = 0
    for _ in 1:max_passes
        links = _find_symlinks(root)
        isempty(links) && return materialized
        for link in links
            islink(link) || continue
            raw_target = readlink(link)
            link_dir = dirname(link)
            resolved_raw = isabspath(raw_target) ? normpath(raw_target) : normpath(joinpath(link_dir, raw_target))
            target_real = try
                ispath(resolved_raw) ? realpath(resolved_raw) : ""
            catch
                ""
            end
            if isempty(target_real)
                rm(link; force = true)
                @warn "Removing dangling symlink in bundle" link target = raw_target
                continue
            end
            link_parent_real = realpath(link_dir)
            if _is_same_or_ancestor(target_real, link_parent_real)
                rm(link; force = true)
                @warn "Removing loop symlink in bundle (target is parent or ancestor)" link target = raw_target resolved = target_real
                continue
            end
            rm(link; force = true)
            cp(target_real, link; force = true, follow_symlinks = true)
            materialized += 1
        end
    end
    remaining = _find_symlinks(root)
    isempty(remaining) || error("materialize_symlinks! exceeded $max_passes passes; remaining symlinks: $(join(remaining, ", "))")
    return materialized
end

function _extract_zip_error_path(msg::AbstractString)::String
    m = match(r"Access to the path '([^']+)'"i, msg)
    m === nothing && (m = match(r"path '([^']+)'"i, msg))
    return m === nothing ? "" : String(m.captures[1])
end

function _diagnose_windows_zip_failure(ps::String, app_dir_abs::String, zip_out::String)::Nothing
    err_path = _extract_zip_error_path(zip_out)
    diag_script = raw"""
$ErrorActionPreference = 'Continue'
Write-Output '--- ReparsePoint entries under STRATA_ZIP_SRC ---'
$rps = Get-ChildItem -LiteralPath $env:STRATA_ZIP_SRC -Recurse -Force -Attributes ReparsePoint -ErrorAction SilentlyContinue
if ($rps) {
    foreach ($item in $rps) {
        $tgt = if ($item.Target) { ($item.Target -join ', ') } else { '(none)' }
        Write-Output ("{0} | LinkType={1} | Target={2}" -f $item.FullName, $item.LinkType, $tgt)
    }
} else {
    Write-Output '(none)'
}
if (-not [string]::IsNullOrWhiteSpace($env:STRATA_ZIP_ERR_PATH)) {
    Write-Output "--- Failing path diagnostics: $($env:STRATA_ZIP_ERR_PATH) ---"
    if (Test-Path -LiteralPath $env:STRATA_ZIP_ERR_PATH) {
        $it = Get-Item -LiteralPath $env:STRATA_ZIP_ERR_PATH -Force -ErrorAction SilentlyContinue
        $tgt = if ($it.Target) { ($it.Target -join ', ') } else { '(none)' }
        Write-Output ("Attributes={0} | LinkType={1} | Target={2}" -f $it.Attributes, $it.LinkType, $tgt)
        try {
            $sddl = (Get-Acl -LiteralPath $env:STRATA_ZIP_ERR_PATH).Sddl
            Write-Output ("Sddl={0}" -f $sddl)
        } catch {
            Write-Output ("Get-Acl failed: {0}" -f $_.Exception.Message)
        }
    } else {
        Write-Output '(path does not exist)'
    }
}
"""
    diag_buf = IOBuffer()
    try
        diag_cmd = addenv(
            `$ps -NoProfile -NonInteractive -Command $diag_script`,
            "STRATA_ZIP_SRC" => app_dir_abs,
            "STRATA_ZIP_ERR_PATH" => err_path,
        )
        run(pipeline(ignorestatus(diag_cmd); stdout = diag_buf, stderr = diag_buf); wait = true)
    catch e
        println(stderr, "Windows zip diagnostics failed: ", e)
    end
    diag_out = String(take!(diag_buf))
    isempty(diag_out) || println(stderr, diag_out)
    return nothing
end

function zip_bundle!(app_dir::String, zip_path::String)::String
    isdir(app_dir) || error("Cannot zip missing bundle directory: $app_dir")
    mkpath(dirname(zip_path))
    tmp_zip = zip_path * ".tmp." * string(getpid()) * ".zip"
    rm(tmp_zip; force = true)
    try
        if Sys.iswindows()
            n_mat = materialize_symlinks!(app_dir)
            n_mat > 0 && println("  materialized $n_mat symlink(s) before Windows zip")
            ps = Sys.which("pwsh")
            ps === nothing && (ps = Sys.which("powershell"))
            ps === nothing && error("PowerShell (pwsh or powershell) is required to create release zip on Windows")
            ps_script = "\$ErrorActionPreference = 'Stop'; Add-Type -AssemblyName System.IO.Compression; Add-Type -AssemblyName System.IO.Compression.FileSystem; [System.IO.Compression.ZipFile]::CreateFromDirectory(\$env:STRATA_ZIP_SRC, \$env:STRATA_ZIP_DST, [System.IO.Compression.CompressionLevel]::Optimal, \$true)"
            cmd = addenv(
                `$ps -NoProfile -NonInteractive -Command $ps_script`,
                "STRATA_ZIP_SRC" => abspath(app_dir),
                "STRATA_ZIP_DST" => abspath(tmp_zip),
            )
            buf = IOBuffer()
            try
                run(pipeline(cmd; stdout = buf, stderr = buf))
            catch
                zip_out = String(take!(buf))
                isempty(zip_out) || println(stderr, zip_out)
                _diagnose_windows_zip_failure(ps, abspath(app_dir), zip_out)
                rethrow()
            end
        elseif Sys.which("zip") !== nothing
            parent_dir = dirname(abspath(app_dir))
            folder = basename(abspath(app_dir))
            run(Cmd(`zip -rq $(abspath(tmp_zip)) $folder`; dir = parent_dir))
        elseif Sys.which("python3") !== nothing
            py_code = """
import os, sys, zipfile
src_dir = os.path.abspath(sys.argv[1])
dst_zip = os.path.abspath(sys.argv[2])
base_parent = os.path.dirname(src_dir)
with zipfile.ZipFile(dst_zip, 'w', compression=zipfile.ZIP_DEFLATED) as zf:
    for root, dirs, files in os.walk(src_dir):
        if not dirs and not files:
            zf.write(root, os.path.relpath(root, base_parent))
        for fn in files:
            full = os.path.join(root, fn)
            zf.write(full, os.path.relpath(full, base_parent))
"""
            run(`python3 -c $py_code $(abspath(app_dir)) $(abspath(tmp_zip))`)
        else
            error("No zip utility found (tried zip and python3)")
        end
        isfile(tmp_zip) || error("Zip archive was not created at $tmp_zip")
        mv(tmp_zip, zip_path; force = true)
    finally
        rm(tmp_zip; force = true)
    end
    return zip_path
end

function ensure_app_package_ready!(app_pkg_dir::String)::Nothing
    setup_code = "using Pkg; Pkg.resolve(; io=devnull); Pkg.instantiate(; io=devnull)"
    cmd = addenv(
        `$(Base.julia_cmd()) --startup-file=no --project=$app_pkg_dir -e $setup_code`,
        "JULIA_PKG_PRECOMPILE_AUTO" => "0",
    )
    run_in_clean_tmpdir(cmd; prefix = "strata_apps_pkg_")

    probe_code = "using Strata; println(\"STRATA_LIB_SOURCE=\", Strata._LIB_SOURCE)"
    probe_cmd = `$(Base.julia_cmd()) --startup-file=no --project=$app_pkg_dir -e $probe_code`
    probe_out = read(probe_cmd, String)
    m = match(r"(?m)^STRATA_LIB_SOURCE=([^\r\n]+)", probe_out)
    lib_src = m === nothing ? "" : strip(String(m.captures[1]))
    lib_src == "jll" || error("StrataDemos must resolve Strata with lib_source = \"jll\" (got '$lib_src'). Remove any lib_source = \"system\" LocalPreferences.toml override before building standalone apps.")
    return nothing
end

const _PACKAGECOMPILER_PKGID = Base.PkgId(Base.UUID("9b87118b-4619-50d2-8e1e-99f35a4d4d9d"), "PackageCompiler")

function load_package_compiler_api(; pkgid::Base.PkgId = _PACKAGECOMPILER_PKGID)
    pc_mod = Base.require(pkgid)
    create_app_fn = Base.invokelatest(getfield, pc_mod, :create_app)
    default_cpu_fn = Base.invokelatest(getfield, pc_mod, :default_app_cpu_target)
    default_cpu = String(Base.invokelatest(default_cpu_fn))
    return (
        mod = pc_mod,
        create_app = create_app_fn,
        default_cpu_target_fn = default_cpu_fn,
        default_cpu_target = default_cpu,
    )
end

function build_target!(
    target::BuildTarget,
    cfg::BuildAppsConfig,
    root::String,
    app_pkg_dir::String,
)::Nothing
    mkpath(dirname(target.app_dir))
    pc = load_package_compiler_api()
    cpu_target = isempty(cfg.cpu_target) ? pc.default_cpu_target : cfg.cpu_target

    println("Building PackageCompiler bundle '$(target.bundle_name)' ($(length(target.specs)) executable(s))...")
    println("  app_dir    : $(target.app_dir)")
    println("  cpu_target : $cpu_target")
    t0 = time()

    with_clean_tempdir(; prefix = "strata_apps_") do workdir
        precompile_file = joinpath(workdir, "precompile_apps.jl")
        write_precompile_workload(precompile_file, target.specs)
        withenv("TMPDIR" => workdir, "TMP" => workdir, "TEMP" => workdir) do
            Base.invokelatest(
                pc.create_app,
                app_pkg_dir,
                target.app_dir;
                executables = target.executables,
                precompile_execution_file = precompile_file,
                force = true,
                include_preferences = false,
                cpu_target = cpu_target,
            )
        end
    end

    arts = verify_bundled_artifacts(target.app_dir)
    println("  verified SDL2     : $(length(arts.sdl2)) file(s)")
    println("  verified FreeType : $(length(arts.freetype)) file(s)")

    stage_bundle_extras!(root, target.app_dir, target.specs)

    if !cfg.no_smoke
        println("Running isolated smoke checks for '$(target.bundle_name)'...")
        smoke_check_bundle!(target.app_dir, target.specs, root)
        println("  smoke checks PASSED")
    end

    if !cfg.no_zip
        zip_bundle!(target.app_dir, target.zip_path)
        sz_mb = round(filesize(target.zip_path) / (1024 * 1024); digits = 2)
        println("Created release archive: $(target.zip_path) ($(sz_mb) MiB)")
    end

    dt = round(time() - t0; digits = 1)
    println("Finished '$(target.bundle_name)' in $(dt)s.")
    return nothing
end

function _print_usage()::Nothing
    println("""
    Usage: julia --startup-file=no --project=scripts/apps scripts/build_apps.jl [all|<name>...] [flags]

    Available demos: $(join([s.name for s in DEMO_APPS], ", "))

    Flags:
      --list                List available demo names and exit
      --dry-run             Print planned build targets and exit without building
      --separate            Build one standalone bundle per demo instead of a shared bundle
      --no-zip              Skip creating release .zip archives in build/dist/
      --no-smoke            Skip clean-environment headless smoke verification
      --force               Overwrite existing target directories
      --out-dir=DIR         Output directory for app bundles (default: build/apps)
      --dist-dir=DIR        Output directory for zip archives (default: build/dist)
      --cpu-target=TARGET   Override PackageCompiler cpu_target
      -h, --help            Show this help message
    """)
    return nothing
end

function main(args::Vector{String}; root::String = ROOT, app_pkg_dir::String = DEFAULT_APP_PKG_DIR)::Cint
    cfg = parse_build_apps_args(args; root = root)
    if cfg.show_help
        _print_usage()
        return Cint(0)
    end
    if cfg.list_only
        for s in DEMO_APPS
            println("$(rpad(s.name, 8)) -> $(s.exe_name) ($(s.entry_rel))")
        end
        return Cint(0)
    end

    specs = DemoAppSpec[DEMO_APP_BY_NAME[n] for n in cfg.names]
    targets = plan_build_targets(
        specs;
        separate = cfg.separate,
        out_dir = cfg.out_dir,
        dist_dir = cfg.dist_dir,
    )

    if cfg.dry_run
        cpu_target = cfg.cpu_target
        if isempty(cpu_target) && Base.find_package("PackageCompiler") !== nothing
            cpu_target = load_package_compiler_api().default_cpu_target
        end
        println("Dry run: $(length(targets)) target(s) planned")
        for t in targets
            println("  bundle : $(t.bundle_name)")
            println("  app_dir: $(t.app_dir)")
            cfg.no_zip || println("  zip    : $(t.zip_path)")
            isempty(cpu_target) || println("  cpu    : $cpu_target")
            println("  exes   : $(join([p.first for p in t.executables], ", "))")
        end
        return Cint(0)
    end

    ensure_app_package_ready!(app_pkg_dir)
    for t in targets
        build_target!(t, cfg, root, app_pkg_dir)
    end
    return Cint(0)
end

if abspath(PROGRAM_FILE) == @__FILE__
    exit(main(ARGS))
end
