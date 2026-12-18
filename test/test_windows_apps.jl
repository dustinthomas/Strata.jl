using Test
using TOML

const _WA_ROOT = normpath(joinpath(@__DIR__, ".."))
const _WA_BUILD_APPS_JL = joinpath(_WA_ROOT, "scripts", "build_apps.jl")
const _WA_APPS_PROJ = joinpath(_WA_ROOT, "scripts", "apps", "Project.toml")
const _WA_DEMOS_PROJ = joinpath(_WA_ROOT, "scripts", "apps", "StrataDemos", "Project.toml")
const _WA_DEMOS_SRC = joinpath(_WA_ROOT, "scripts", "apps", "StrataDemos", "src", "StrataDemos.jl")
const _WA_RUN_PS1 = joinpath(_WA_ROOT, "run.ps1")
const _WA_RELEASE_YML = joinpath(_WA_ROOT, ".github", "workflows", "release.yml")
const _WA_DOCS_PAGE = joinpath(_WA_ROOT, "docs", "src", "windows_demos.md")
const _WA_DOCS_MAKE = joinpath(_WA_ROOT, "docs", "make.jl")

function _wa_has_parse_error(ex)::Bool
    ex isa Expr || return false
    (ex.head === :error || ex.head === :incomplete) && return true
    for a in ex.args
        _wa_has_parse_error(a) && return true
    end
    return false
end

function _wa_load_build_apps_sandbox()
    src = read(_WA_BUILD_APPS_JL, String)
    ast = Meta.parseall(src; filename = _WA_BUILD_APPS_JL)
    @test ast isa Expr && ast.head === :toplevel
    trimmed = Any[]
    for arg in ast.args
        if arg isa Expr && arg.head === :if
            txt = string(arg)
            occursin("PROGRAM_FILE", txt) && continue
        end
        push!(trimmed, arg)
    end
    sb = Module(:_WindowsAppsSandbox)
    scripts_dir = dirname(_WA_BUILD_APPS_JL)
    Base.eval(sb, :(include(p::AbstractString) = Base.include($sb, isabspath(p) ? p : joinpath($scripts_dir, p))))
    Base.eval(sb, Expr(:toplevel, trimmed...))
    return sb
end

@testset "Issue #17: Standalone Windows Demo Apps" begin
    @testset "Isolated projects and zero root PackageCompiler dependency" begin
        root_toml = TOML.parsefile(joinpath(_WA_ROOT, "Project.toml"))
        root_deps = Set(keys(get(root_toml, "deps", Dict{String, Any}())))
        @test root_deps == Set(["FreeType2_jll", "SDL2_jll"])
        @test !("PackageCompiler" in root_deps)

        apps_toml = TOML.parsefile(_WA_APPS_PROJ)
        @test haskey(apps_toml["deps"], "PackageCompiler")
        @test apps_toml["compat"]["julia"] == "1.12"
        @test !isfile(joinpath(_WA_ROOT, "scripts", "apps", "LocalPreferences.toml"))

        demos_toml = TOML.parsefile(_WA_DEMOS_PROJ)
        @test demos_toml["name"] == "StrataDemos"
        @test Set(keys(demos_toml["deps"])) == Set(["Strata"])
        @test demos_toml["sources"]["Strata"]["path"] == "../../.."
        @test demos_toml["compat"]["julia"] == "1.12"
        @test !isfile(joinpath(_WA_ROOT, "scripts", "apps", "StrataDemos", "LocalPreferences.toml"))
    end

    @testset "Scripts parse cleanly" begin
        for path in (_WA_BUILD_APPS_JL, _WA_DEMOS_SRC)
            @test isfile(path)
            ast = Meta.parseall(read(path, String); filename = path)
            @test !_wa_has_parse_error(ast)
        end
    end

    @testset "build_apps.jl registry, planning, staging, env isolation, and zip" begin
        sb = _wa_load_build_apps_sandbox()
        demo_apps = getfield(sb, :DEMO_APPS)
        @test [s.name for s in demo_apps] == ["gallery", "studio", "hmi", "demo", "rga", "vacuum", "vtools", "plife"]
        for s in demo_apps
            @test isfile(joinpath(_WA_ROOT, s.entry_rel))
            @test startswith(s.exe_name, "strata_")
            @test startswith(s.entrypoint, "julia_main_")
        end

        parse_fn = getfield(sb, :parse_build_apps_args)
        plan_fn = getfield(sb, :plan_build_targets)
        write_pc_fn = getfield(sb, :write_precompile_workload)
        verify_art_fn = getfield(sb, :verify_bundled_artifacts)
        stage_fn = getfield(sb, :stage_bundle_extras!)
        iso_env_fn = getfield(sb, :_isolated_smoke_env)
        zip_fn = getfield(sb, :zip_bundle!)

        cfg_all = Base.invokelatest(parse_fn, String[])
        @test cfg_all.names == ["gallery", "studio", "hmi", "demo", "rga", "vacuum", "vtools", "plife"]
        @test !cfg_all.separate
        @test !cfg_all.no_zip
        @test !cfg_all.no_smoke

        cfg_one = Base.invokelatest(parse_fn, String["gallery", "--no-zip", "--cpu-target=generic"])
        @test cfg_one.names == ["gallery"]
        @test cfg_one.no_zip
        @test cfg_one.cpu_target == "generic"

        cfg_empty = Base.invokelatest(parse_fn, String[""])
        @test cfg_empty.names == ["gallery", "studio", "hmi", "demo", "rga", "vacuum", "vtools", "plife"]
        cfg_empty2 = Base.invokelatest(parse_fn, String["", ""])
        @test cfg_empty2.names == ["gallery", "studio", "hmi", "demo", "rga", "vacuum", "vtools", "plife"]
        cfg_empty_gal = Base.invokelatest(parse_fn, String["", "gallery"])
        @test cfg_empty_gal.names == ["gallery"]
        cfg_empty_dry = Base.invokelatest(parse_fn, String["--dry-run", ""])
        @test cfg_empty_dry.dry_run
        @test cfg_empty_dry.names == ["gallery", "studio", "hmi", "demo", "rga", "vacuum", "vtools", "plife"]

        @test_throws ErrorException Base.invokelatest(parse_fn, String["nonexistent_demo"])
        @test_throws ErrorException Base.invokelatest(parse_fn, String["--unknown-flag"])
        @test_throws ErrorException Base.invokelatest(parse_fn, String["--cpu-target="])

        specs_all = collect(demo_apps)
        t_shared = Base.invokelatest(plan_fn, specs_all; separate = false, os_tag = "windows", arch_tag = "x86_64", out_dir = "apps", dist_dir = "dist")
        @test length(t_shared) == 1
        @test t_shared[1].bundle_name == "strata-demos-windows-x86_64"
        @test length(t_shared[1].executables) == 8
        @test t_shared[1].zip_path == joinpath("dist", "strata-demos-windows-x86_64.zip")

        t_single = Base.invokelatest(plan_fn, specs_all[1:1]; separate = false, os_tag = "windows", arch_tag = "x86_64", out_dir = "apps", dist_dir = "dist")
        @test length(t_single) == 1
        @test t_single[1].bundle_name == "strata_gallery-windows-x86_64"
        @test t_single[1].executables == ["strata_gallery" => "julia_main_gallery"]

        t_sep = Base.invokelatest(plan_fn, specs_all; separate = true, os_tag = "windows", arch_tag = "x86_64", out_dir = "apps", dist_dir = "dist")
        @test length(t_sep) == 8
        @test [t.bundle_name for t in t_sep] == ["$(s.exe_name)-windows-x86_64" for s in specs_all]

        win_env = Base.invokelatest(iso_env_fn, _WA_ROOT;
            base_env = Dict(
                "SystemRoot" => raw"C:\Windows",
                "PATH" => raw"C:\Julia\bin;C:\repo\build\win-deps;C:\Windows\System32",
                "STRATA_LIBFREETYPE" => raw"C:\repo\build\win-deps\freetype.dll",
                "JULIA_DEPOT_PATH" => raw"C:\Users\u\.julia",
                "JULIA_LOAD_PATH" => raw"@",
                "JULIA_PROJECT" => raw"C:\repo",
                "FOO" => "bar",
            ),
            is_windows = true,
            julia_bindir = raw"C:\Julia\bin",
        )
        @test win_env["PATH"] == raw"C:\Windows\System32;C:\Windows"
        @test win_env["FOO"] == "bar"
        for k in ("STRATA_LIBFREETYPE", "JULIA_DEPOT_PATH", "JULIA_LOAD_PATH", "JULIA_PROJECT")
            @test !haskey(win_env, k)
        end

        posix_root = "/opt/strata"
        posix_env = Base.invokelatest(iso_env_fn, posix_root;
            base_env = Dict(
                "PATH" => "/opt/julia/bin:/opt/strata/build/win-deps:/usr/bin:/bin",
                "STRATA_LIBFREETYPE" => "/tmp/libfreetype.so",
                "LD_LIBRARY_PATH" => "/opt/julia/lib",
                "JULIA_DEPOT_PATH" => "/tmp/depot",
            ),
            is_windows = false,
            julia_bindir = "/opt/julia/bin",
        )
        @test posix_env["PATH"] == "/usr/bin:/bin"
        @test !haskey(posix_env, "STRATA_LIBFREETYPE")
        @test !haskey(posix_env, "LD_LIBRARY_PATH")
        @test !haskey(posix_env, "JULIA_DEPOT_PATH")

        mktempdir() do td
            wl_path = joinpath(td, "precompile.jl")
            Base.invokelatest(write_pc_fn, wl_path, specs_all)
            wl_ast = Meta.parseall(read(wl_path, String); filename = wl_path)
            @test !_wa_has_parse_error(wl_ast)
            wl_txt = read(wl_path, String)
            @test occursin("StrataDemos.GalleryApp.main", wl_txt)
            @test occursin("StrataDemos.PLifeApp.main", wl_txt)

            # Artifact verification: Windows fixture
            win_bundle = joinpath(td, "strata-demos-windows-x86_64")
            art_win = joinpath(win_bundle, "share", "julia", "artifacts")
            mkpath(joinpath(art_win, "sdl", "bin"))
            mkpath(joinpath(art_win, "ft", "bin"))
            write(joinpath(art_win, "sdl", "bin", "SDL2.dll"), "stub")
            @test_throws ErrorException Base.invokelatest(verify_art_fn, win_bundle; is_windows = true, is_apple = false)
            write(joinpath(art_win, "ft", "bin", "libfreetype-6.dll"), "stub")
            res_win = Base.invokelatest(verify_art_fn, win_bundle; is_windows = true, is_apple = false)
            @test length(res_win.sdl2) == 1
            @test length(res_win.freetype) == 1

            # Artifact verification: Linux fixture
            lin_bundle = joinpath(td, "strata-demos-linux-x86_64")
            art_lin = joinpath(lin_bundle, "share", "julia", "artifacts")
            mkpath(joinpath(art_lin, "sdl", "lib"))
            mkpath(joinpath(art_lin, "ft", "lib"))
            write(joinpath(art_lin, "sdl", "lib", "libSDL2-2.0.so.0"), "stub")
            write(joinpath(art_lin, "ft", "lib", "libfreetype.so.6"), "stub")
            res_lin = Base.invokelatest(verify_art_fn, lin_bundle; is_windows = false, is_apple = false)
            @test length(res_lin.sdl2) == 1
            @test length(res_lin.freetype) == 1

            Base.invokelatest(stage_fn, _WA_ROOT, win_bundle, specs_all; is_windows = true)
            @test isfile(joinpath(win_bundle, "assets", "fonts", "DejaVuSans.ttf"))
            @test isfile(joinpath(win_bundle, "assets", "fonts", "DejaVuSansMono.ttf"))
            readme_txt = read(joinpath(win_bundle, "README.txt"), String)
            for s in specs_all
                @test occursin("bin\\$(s.exe_name).exe", readme_txt)
            end

            zip_out = joinpath(td, "dist", "strata-demos-windows-x86_64.zip")
            Base.invokelatest(zip_fn, win_bundle, zip_out)
            @test isfile(zip_out)
            @test filesize(zip_out) > 100
            @test read(zip_out, 2) == UInt8['P', 'K']
        end
    end

    @testset "StrataDemos submodules load and run headlessly" begin
        sb = Module(:_StrataDemosLoadTest)
        Base.include(sb, _WA_DEMOS_SRC)
        demos_mod = getfield(sb, :StrataDemos)
        for fn in (
            :julia_main_gallery, :julia_main_studio, :julia_main_hmi, :julia_main_demo,
            :julia_main_rga, :julia_main_vacuum, :julia_main_vtools, :julia_main_plife,
        )
            @test isdefined(demos_mod, fn)
        end
        for sub in (:GalleryApp, :StudioApp, :HMIApp, :DemoApp, :RGAApp, :VacuumApp, :VToolsApp, :PLifeApp)
            @test isdefined(demos_mod, sub)
            sub_mod = getfield(demos_mod, sub)
            @test isdefined(sub_mod, :main)
        end
        @test Base.invokelatest(demos_mod.GalleryApp.main, String["--headless", "--backend=cpu", "--frames=2"]) == Cint(0)
        @test Base.invokelatest(demos_mod.DemoApp.main, String["--headless", "--backend=cpu", "--scene=1", "--frames=2"]) == Cint(0)
    end

    @testset "run.ps1 build-apps, release.yml, and docs" begin
        ps1_txt = read(_WA_RUN_PS1, String)
        @test occursin("build-apps", ps1_txt)
        @test occursin("\"build-apps\" {", ps1_txt)
        @test occursin("scripts/apps", ps1_txt)
        @test occursin("scripts/build_apps.jl", ps1_txt)
        @test occursin("IsNullOrEmpty", ps1_txt)
        @test !occursin("scripts/build_apps.jl\") + \$RestArgs", ps1_txt)
        for trim_target in ("trim", "gallery-trim", "studio-trim", "hmi-trim", "rga-trim", "vacuum-trim", "vtools-trim", "plife-trim")
            @test occursin("\"$trim_target\"", ps1_txt)
        end

        rel_txt = read(_WA_RELEASE_YML, String)
        linux_job = first(split(rel_txt, "  build-windows:"))
        @test occursin("JULIA_CC: gcc -Wl,--push-state,--no-as-needed -lm -Wl,--pop-state", linux_job)
        @test occursin(r"JULIA_CPU_TARGET: generic\s+run: \|\s+\./run\.sh package demo --rebuild", linux_job)
        @test occursin("build-windows:", rel_txt)
        @test occursin("runs-on: windows-latest", rel_txt)
        @test occursin("scripts/build_apps.jl all", rel_txt)
        @test occursin("build/dist/*.zip", rel_txt)
        @test occursin("needs: [build, build-windows]", rel_txt)
        @test occursin("dist/*.zip", rel_txt)
        @test occursin("build_ref:", rel_txt)
        @test occursin("Verify build ref matches tag version", rel_txt)
        @test !occursin("pull_request_target", rel_txt)

        @test isfile(_WA_DOCS_PAGE)
        doc_txt = read(_WA_DOCS_PAGE, String)
        @test occursin("PackageCompiler", doc_txt)
        @test occursin("run.ps1 build-apps", doc_txt)
        @test occursin("strata-demos-windows-x86_64.zip", doc_txt)
        @test occursin("windows_demos.md", read(_WA_DOCS_MAKE, String))
    end

    @testset "Dynamic PackageCompiler loader & Windows PowerShell zip hardening" begin
        build_src = read(_WA_BUILD_APPS_JL, String)
        @test !occursin("@eval using PackageCompiler", build_src)
        @test occursin("Add-Type -AssemblyName System.IO.Compression;", build_src)
        @test occursin("Add-Type -AssemblyName System.IO.Compression.FileSystem;", build_src)
        @test occursin("materialize_symlinks!", build_src)
        @test occursin("ReparsePoint", build_src)

        sb = _wa_load_build_apps_sandbox()
        load_pc_fn = getfield(sb, :load_package_compiler_api)
        mktempdir() do td
            pkg_dir = joinpath(td, "FakePC")
            mkpath(joinpath(pkg_dir, "src"))
            fake_uuid = "11111111-2222-3333-4444-555555555555"
            write(joinpath(pkg_dir, "Project.toml"), """
            name = "FakePC"
            uuid = "$fake_uuid"
            version = "0.1.0"
            """)
            write(joinpath(pkg_dir, "src", "FakePC.jl"), """
            module FakePC
            default_app_cpu_target() = "generic"
            function create_app(src::String, dst::String; kwargs...)
                return (src = src, dst = dst, nkw = length(kwargs))
            end
            end
            """)
            pushfirst!(LOAD_PATH, td)
            try
                pc = Base.invokelatest(load_pc_fn; pkgid = Base.PkgId(Base.UUID(fake_uuid), "FakePC"))
                @test pc.default_cpu_target == "generic"
                res = Base.invokelatest(pc.create_app, "in_dir", "out_dir"; force = true)
                @test res.src == "in_dir"
                @test res.dst == "out_dir"
                @test res.nkw == 1
            finally
                filter!(!=(td), LOAD_PATH)
            end
        end
    end

    @testset "materialize_symlinks! and Windows zip diagnostics" begin
        sb = _wa_load_build_apps_sandbox()
        mat_fn = getfield(sb, :materialize_symlinks!)
        zip_fn = getfield(sb, :zip_bundle!)
        extract_err_fn = getfield(sb, :_extract_zip_error_path)

        sample_err = "Exception calling \"CreateFromDirectory\" with \"4\" argument(s): \"Access to the path 'D:\\a\\Strata.jl\\Strata.jl\\build\\apps\\strata-demos-windows-x86_64\\share\\julia\\artifacts\\abc\\include\\ncurses' is denied.\""
        @test Base.invokelatest(extract_err_fn, sample_err) == "D:\\a\\Strata.jl\\Strata.jl\\build\\apps\\strata-demos-windows-x86_64\\share\\julia\\artifacts\\abc\\include\\ncurses"
        @test Base.invokelatest(extract_err_fn, "unrelated failure without path") == ""

        mktempdir() do td
            bundle = joinpath(td, "bundle")
            ro_dir = joinpath(bundle, "orig_ro_dir")
            mkpath(ro_dir)
            ro_file = joinpath(ro_dir, "header.h")
            write(ro_file, "#pragma once\n")
            chmod(ro_file, 0o444)

            ext_dir = joinpath(td, "external_dir")
            mkpath(ext_dir)
            ext_file = joinpath(ext_dir, "lib.txt")
            write(ext_file, "external-data\n")

            orig_file = joinpath(bundle, "orig.txt")
            write(orig_file, "hello-file\n")

            rel_dir_link = joinpath(bundle, "rel_dir_link")
            abs_dir_link = joinpath(bundle, "abs_dir_link")
            file_link = joinpath(bundle, "file_link.txt")
            dangling_link = joinpath(bundle, "dangling_link")
            sub_dir = joinpath(bundle, "sub")
            mkpath(sub_dir)
            loop_link = joinpath(sub_dir, "loop_to_parent")

            links_created = false
            try
                symlink("orig_ro_dir", rel_dir_link)
                symlink(ext_dir, abs_dir_link)
                symlink("orig.txt", file_link)
                symlink(joinpath(bundle, "does_not_exist"), dangling_link)
                symlink("..", loop_link)
                links_created = true
            catch
                @test_skip "Symlink creation unsupported on this platform"
            end

            try
                if links_created
                    n_mat = @test_logs (:warn, r"dangling"i) (:warn, r"loop"i) match_mode = :any Base.invokelatest(mat_fn, bundle)
                    @test n_mat == 3

                    for (rpath, dirs, files) in walkdir(bundle; follow_symlinks = false)
                        for d in dirs
                            @test !islink(joinpath(rpath, d))
                        end
                        for f in files
                            @test !islink(joinpath(rpath, f))
                        end
                    end

                    @test isdir(rel_dir_link) && !islink(rel_dir_link)
                    @test read(joinpath(rel_dir_link, "header.h"), String) == "#pragma once\n"
                    @test isdir(abs_dir_link) && !islink(abs_dir_link)
                    @test read(joinpath(abs_dir_link, "lib.txt"), String) == "external-data\n"
                    @test isfile(file_link) && !islink(file_link)
                    @test read(file_link, String) == "hello-file\n"

                    @test !ispath(dangling_link) && !islink(dangling_link)
                    @test !ispath(loop_link) && !islink(loop_link)

                    @test read(ro_file, String) == "#pragma once\n"
                    @test read(orig_file, String) == "hello-file\n"
                    @test read(ext_file, String) == "external-data\n"

                    @test Base.invokelatest(mat_fn, bundle) == 0
                end

                if !Sys.iswindows() && links_created
                    posix_bundle = joinpath(td, "posix_bundle")
                    mkpath(posix_bundle)
                    write(joinpath(posix_bundle, "real.txt"), "posix-zip-test\n")
                    symlink("real.txt", joinpath(posix_bundle, "link.txt"))
                    zip_out = joinpath(td, "dist", "posix_bundle.zip")
                    Base.invokelatest(zip_fn, posix_bundle, zip_out)
                    @test isfile(zip_out)
                    @test filesize(zip_out) > 50
                    @test read(zip_out, 2) == UInt8['P', 'K']
                    @test islink(joinpath(posix_bundle, "link.txt"))
                end
            finally
                isfile(ro_file) && chmod(ro_file, 0o644)
                copied_ro = joinpath(rel_dir_link, "header.h")
                isfile(copied_ro) && chmod(copied_ro, 0o644)
            end
        end
    end
end
