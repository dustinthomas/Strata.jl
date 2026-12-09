using Test

# Issue #145. `Ensure-JuliaBinPath` must put Sys.BINDIR first on PATH, ahead of
# an older MinGW directory such as C:\Strawberry\c\bin, and it must stay
# idempotent. This file interprets that function's PATH statements as text so
# Linux CI can run it without pwsh.
#
# Named mutant, killed by assertion (not by a timeout or a crash):
# append Sys.BINDIR instead of prepending it. Either of these assignments
# leaves C:\Strawberry\c\bin ahead of C:\Julia\bin, so the entry-order @test
# fails:
#   $env:PATH = "$env:PATH;$($script:JuliaBinDir)"
#   $env:PATH = "$($kept -join ';');$($script:JuliaBinDir)"

struct _PsIf
    cond::String
    then_body::Vector{Any}
    else_body::Vector{Any}
end

struct _PsForeach
    header::String
    body::Vector{Any}
end

struct _PsLine
    text::String
end

mutable struct _PathSim
    path::String
    cached::Union{Nothing,String}
    probe::String
    kept::Union{Nothing,Vector{String}}
end

function _extract_ps_function(src::AbstractString, name::AbstractString)::String
    marker = "function " * name
    at = findfirst(marker, src)
    at === nothing && error("missing function $name")
    brace_at = findnext('{', src, last(at))
    brace_at === nothing && error("missing brace on function $name")
    i = brace_at
    depth = 0
    start_body = nextind(src, brace_at)
    while i <= lastindex(src)
        c = src[i]
        if c == '\''
            i = nextind(src, i)
            while i <= lastindex(src) && src[i] != '\''
                i = nextind(src, i)
            end
        elseif c == '"'
            i = nextind(src, i)
            while i <= lastindex(src) && src[i] != '"'
                if src[i] == '`'
                    i = nextind(src, i)
                end
                i <= lastindex(src) && (i = nextind(src, i))
            end
        elseif c == '#'
            while i <= lastindex(src) && src[i] != '\n'
                i = nextind(src, i)
            end
        elseif c == '{'
            depth += 1
        elseif c == '}'
            depth -= 1
            if depth == 0
                return src[start_body:prevind(src, i)]
            end
        end
        i <= lastindex(src) && (i = nextind(src, i))
    end
    error("unclosed function $name")
end

function _extract_if_cond(line::AbstractString)::String
    open_at = findfirst('(', line)
    open_at === nothing && error("if has no condition: $line")
    depth = 0
    i = open_at
    while i <= lastindex(line)
        if line[i] == '('
            depth += 1
        elseif line[i] == ')'
            depth -= 1
            if depth == 0
                return strip(line[nextind(line, open_at):prevind(line, i)])
            end
        end
        i = nextind(line, i)
    end
    error("unclosed if condition: $line")
end

function _parse_ps_block(lines::AbstractVector{<:AbstractString}, i::Int; stop_on_close::Bool)
    stmts = Any[]
    while i <= length(lines)
        line = strip(lines[i])
        if isempty(line) || startswith(line, "#")
            i += 1
            continue
        end
        if stop_on_close && (line == "}" || occursin(r"^}\s*else\s*\{$", line))
            return i, stmts
        end
        if startswith(line, "if ") || startswith(line, "if(")
            endswith(line, "{") || error("if must open its brace on the same line: $line")
            cond = _extract_if_cond(line)
            i += 1
            i, then_body = _parse_ps_block(lines, i; stop_on_close = true)
            close_line = strip(lines[i])
            else_body = Any[]
            if occursin(r"^}\s*else\s*\{$", close_line)
                i += 1
                i, else_body = _parse_ps_block(lines, i; stop_on_close = true)
                strip(lines[i]) == "}" || error("else did not close: $(lines[i])")
                i += 1
            elseif close_line == "}"
                i += 1
            else
                error("expected closing brace, got: $close_line")
            end
            push!(stmts, _PsIf(cond, then_body, else_body))
        elseif startswith(line, "foreach ")
            endswith(line, "{") || error("foreach must open its brace on the same line: $line")
            header = line
            i += 1
            i, body = _parse_ps_block(lines, i; stop_on_close = true)
            strip(lines[i]) == "}" || error("foreach did not close: $(lines[i])")
            i += 1
            push!(stmts, _PsForeach(header, body))
        else
            push!(stmts, _PsLine(line))
            i += 1
        end
    end
    stop_on_close && error("unclosed PowerShell block")
    return i, stmts
end

function _lookup_ps_var(varname::AbstractString, sim::_PathSim)::String
    if varname == raw"$env:PATH"
        return sim.path
    elseif varname == raw"$script:JuliaBinDir"
        sim.cached === nothing && error("JuliaBinDir used before the probe result was stored")
        return sim.cached
    else
        error("uninterpreted PowerShell variable: $varname")
    end
end

function _eval_ps_subexpr(sub::AbstractString, sim::_PathSim)::String
    if sub == raw"$script:JuliaBinDir" || sub == raw"$env:PATH"
        return _lookup_ps_var(sub, sim)
    end
    if sub == raw"$kept -join ';'"
        sim.kept === nothing && error("\$kept used before the dedupe loop")
        return join(sim.kept, ';')
    end
    error("uninterpreted PowerShell subexpression: $sub")
end

function _expand_ps_double_quoted(inner::AbstractString, sim::_PathSim)::String
    out = IOBuffer()
    i = firstindex(inner)
    last_i = lastindex(inner)
    while i <= last_i
        c = inner[i]
        if c == '$'
            n1 = nextind(inner, i)
            if n1 <= last_i && inner[n1] == '('
                depth = 1
                j = nextind(inner, n1)
                start = j
                while j <= last_i && depth > 0
                    if inner[j] == '('
                        depth += 1
                    elseif inner[j] == ')'
                        depth -= 1
                        depth == 0 && break
                    end
                    j = nextind(inner, j)
                end
                depth == 0 || error("unclosed subexpression in \"$inner\"")
                sub = inner[start:prevind(inner, j)]
                print(out, _eval_ps_subexpr(strip(sub), sim))
                i = nextind(inner, j)
            else
                j = n1
                while j <= last_i
                    ch = inner[j]
                    if isletter(ch) || isdigit(ch) || ch == ':' || ch == '_'
                        j = nextind(inner, j)
                    else
                        break
                    end
                end
                j > n1 || error("dangling \$ in \"$inner\"")
                print(out, _lookup_ps_var(inner[i:prevind(inner, j)], sim))
                i = j
            end
        else
            print(out, c)
            i = nextind(inner, i)
        end
    end
    return String(take!(out))
end

function _eval_path_rhs(rhs::AbstractString, sim::_PathSim)::String
    if rhs == raw"$script:JuliaBinDir"
        return _lookup_ps_var(rhs, sim)
    end
    if startswith(rhs, "\"") && endswith(rhs, "\"") && count(==('"'), rhs) == 2
        return _expand_ps_double_quoted(rhs[nextind(rhs, firstindex(rhs)):prevind(rhs, lastindex(rhs))], sim)
    end
    error("uninterpreted PATH assignment: $rhs")
end

function _ps_subject(expr::AbstractString, value::AbstractString)::String
    e = strip(expr)
    if e == raw"$seg" || e == raw"$script:JuliaBinDir"
        return value
    end
    m = match(r"^(?<base>\$seg|\$script:JuliaBinDir)\.TrimEnd\((?<args>.*)\)$", e)
    m === nothing && error("uninterpreted path expression: $e")
    chars = Char[]
    for tok in eachmatch(r"'(\\|/)'", m[:args])
        push!(chars, only(tok.captures[1]))
    end
    isempty(chars) && error("uninterpreted TrimEnd args: $(m[:args])")
    return rstrip(value, chars)
end

function _eval_compare_cond(cond::AbstractString, seg::AbstractString, sim::_PathSim)::Union{Nothing,Bool}
    m = match(r"^(?<left>.+?)\s+(?<op>-ieq|-eq)\s+(?<right>.+)$", strip(cond))
    m === nothing && return nothing
    occursin(raw"$seg", m[:left]) || error("compare left is not \$seg: $(m[:left])")
    occursin("JuliaBinDir", m[:right]) || error("compare right is not JuliaBinDir: $(m[:right])")
    insensitive = m[:op] == "-ieq"
    left = _ps_subject(m[:left], seg)
    right = _ps_subject(m[:right], _lookup_ps_var(raw"$script:JuliaBinDir", sim))
    if insensitive
        left = lowercase(left)
        right = lowercase(right)
    end
    return left == right
end

function _foreach_cond_true(cond::AbstractString, seg::AbstractString, sim::_PathSim)::Bool
    if strip(cond) == raw"[string]::IsNullOrEmpty($seg)"
        return isempty(seg)
    end
    cmp = _eval_compare_cond(cond, seg, sim)
    cmp === nothing && error("uninterpreted foreach condition: $cond")
    return cmp
end

function _is_continue(stmt::_PsIf)::Bool
    return length(stmt.then_body) == 1 &&
           stmt.then_body[1] isa _PsLine &&
           stmt.then_body[1].text == "continue" &&
           isempty(stmt.else_body)
end

function _exec_foreach!(sim::_PathSim, stmt::_PsForeach)
    header = replace(strip(stmt.header), r"\s+" => " ")
    header == "foreach (\$seg in (\$env:PATH -split ';')) {" ||
        error("uninterpreted foreach: $(stmt.header)")
    sim.kept === nothing && error("foreach runs before \$kept is created")
    empty!(sim.kept)
    for seg in split(sim.path, ';'; keepempty = true)
        for st in stmt.body
            if st isa _PsIf
                if _foreach_cond_true(st.cond, seg, sim)
                    _is_continue(st) || error("foreach if does not continue: $(st.cond)")
                    break
                end
            elseif st isa _PsLine
                st.text == raw"$kept.Add($seg)" || error("uninterpreted foreach line: $(st.text)")
                push!(sim.kept, seg)
            else
                error("uninterpreted foreach statement")
            end
        end
    end
    return nothing
end

function _exec_line!(sim::_PathSim, text::AbstractString)
    if startswith(text, raw"$jCmd ") || startswith(text, raw"$jExe ") ||
       startswith(text, raw"$jExtra ") || startswith(text, raw"$jBin ")
        return nothing
    end
    if text == raw"$script:JuliaBinDir = $jBin.Trim()"
        sim.cached = sim.probe
        return nothing
    end
    if text == raw"$kept = New-Object System.Collections.Generic.List[string]"
        sim.kept = String[]
        return nothing
    end
    m = match(r"^\$env:PATH\s*=\s*(.+)$", text)
    if m !== nothing
        sim.path = _eval_path_rhs(strip(only(m.captures)), sim)
        return nothing
    end
    error("uninterpreted statement: $text")
end

function _exec!(sim::_PathSim, stmt)
    if stmt isa _PsIf
        cond = strip(stmt.cond)
        if cond == raw"-not $script:JuliaBinDir"
            if sim.cached === nothing
                for st in stmt.then_body
                    _exec!(sim, st)
                end
            end
        elseif cond == raw"$env:STRATA_JULIA"
            return nothing
        elseif occursin(raw"$LASTEXITCODE", cond)
            for st in stmt.then_body
                _exec!(sim, st)
            end
        elseif cond == raw"$kept.Count -eq 0"
            branch = isempty(something(sim.kept, String[])) ? stmt.then_body : stmt.else_body
            for st in branch
                _exec!(sim, st)
            end
        else
            error("uninterpreted if: $cond")
        end
    elseif stmt isa _PsForeach
        _exec_foreach!(sim, stmt)
    elseif stmt isa _PsLine
        _exec_line!(sim, stmt.text)
    else
        error("uninterpreted statement type $(typeof(stmt))")
    end
    return nothing
end

function simulate_ensure_julia_bin_path(src::AbstractString, path::AbstractString, probe::AbstractString;
                                         cached::Union{Nothing,String} = nothing)
    body = _extract_ps_function(src, "Ensure-JuliaBinPath")
    lines = split(body, '\n')
    _, stmts = _parse_ps_block(lines, 1; stop_on_close = false)
    sim = _PathSim(String(path), cached, String(probe), nothing)
    for st in stmts
        _exec!(sim, st)
    end
    return sim
end

function _path_entries(path::AbstractString)
    return filter(!isempty, split(path, ';'))
end

const _RUN_PS1 = normpath(joinpath(@__DIR__, "..", "run.ps1"))
const _STRAWBERRY = raw"C:\Strawberry\c\bin"
const _WINDIR = raw"C:\Windows\System32"
const _JULIA_BIN = raw"C:\Julia\bin"

@testset "Ensure-JuliaBinPath prepends Sys.BINDIR ahead of MinGW (#145)" begin
    src = read(_RUN_PS1, String)
    mingw_first = "$_STRAWBERRY;$_WINDIR"
    sim = simulate_ensure_julia_bin_path(src, mingw_first, _JULIA_BIN)
    # Kills the append-instead-of-prepend mutant: Strawberry must not stay first.
    @test _path_entries(sim.path) == [_JULIA_BIN, _STRAWBERRY, _WINDIR]
    @test sim.cached == _JULIA_BIN

    already_mid = "$_STRAWBERRY;$_JULIA_BIN;$_WINDIR"
    sim_mid = simulate_ensure_julia_bin_path(src, already_mid, _JULIA_BIN)
    @test _path_entries(sim_mid.path) == [_JULIA_BIN, _STRAWBERRY, _WINDIR]

    case_mid = string(_STRAWBERRY, ";", raw"c:\julia\bin", ";", _WINDIR)
    sim_case = simulate_ensure_julia_bin_path(src, case_mid, _JULIA_BIN)
    @test _path_entries(sim_case.path) == [_JULIA_BIN, _STRAWBERRY, _WINDIR]

    slash_mid = string(_STRAWBERRY, ";", "C:\\Julia\\bin\\", ";", _WINDIR)
    sim_slash = simulate_ensure_julia_bin_path(src, slash_mid, _JULIA_BIN)
    @test _path_entries(sim_slash.path) == [_JULIA_BIN, _STRAWBERRY, _WINDIR]

    sim_empty = simulate_ensure_julia_bin_path(src, "", _JULIA_BIN)
    @test _path_entries(sim_empty.path) == [_JULIA_BIN]

    # Later call: cached BINDIR, probe would now report a different directory.
    # The helper must not prepend again and must not switch directories.
    sim_again = simulate_ensure_julia_bin_path(src, sim.path, raw"C:\OtherJulia\bin"; cached = sim.cached)
    @test sim_again.path == sim.path
    @test sim_again.cached == _JULIA_BIN
    @test !occursin("OtherJulia", sim_again.path)
end

const _SETUP_WIN_DEPS_PS1 = normpath(joinpath(@__DIR__, "..", "scripts", "setup_windows_deps.ps1"))
const _WIN_GAUNTLET_PS1 = normpath(joinpath(@__DIR__, "..", "scripts", "windows_gauntlet.ps1"))
const _CROSS_PLATFORM_YML = normpath(joinpath(@__DIR__, "..", ".github", "workflows", "cross-platform.yml"))

@testset "Resolve-JuliaCmd and -WithMesa in PowerShell scripts (F2)" begin
    run_src = read(_RUN_PS1, String)
    setup_src = read(_SETUP_WIN_DEPS_PS1, String)
    gauntlet_src = read(_WIN_GAUNTLET_PS1, String)

    for (label, src) in (("run.ps1", run_src), ("setup_windows_deps.ps1", setup_src), ("windows_gauntlet.ps1", gauntlet_src))
        fn_body = _extract_ps_function(src, "Resolve-JuliaCmd")
        @test occursin(raw"$env:STRATA_JULIA", fn_body)
        @test occursin("Get-Command juliaup", fn_body)
        @test occursin("@(\"+1.12\")", fn_body)
        @test occursin(raw"Args = @()", fn_body)
        @test !occursin(r"(?m)^\s*&\s*julia\s+\+1\.12\b", src)
    end

    @test occursin("[switch]\$WithMesa", setup_src)
    @test occursin("7b3235a70bf390d6b15cd3877fa63d3bd303117f162a329ce48f7af5068a4b3b", setup_src)
    @test occursin("08145a3717e0c1be0d97b74b53070f14eb39cb2f7de22f84fe20d1a581299c12", setup_src)
    @test occursin("https://github.com/mmozeiko/build-mesa/releases/download/\$mesaVer/mesa-llvmpipe-x64-\$mesaVer.7z", setup_src)
    @test occursin("opengl32.dll SHA-256 mismatch", setup_src)
    @test occursin("Existing opengl32.dll SHA-256 mismatch", setup_src)
    @test occursin(raw"$WithMesa -or $sideName -ne \"opengl32.dll\"", setup_src)
    @test occursin(raw"$env:SDL_OPENGL_LIBRARY = $mesaDll", setup_src)
    @test occursin(raw"if ($WithMesa) { $dlCheck += $mesaDll }", setup_src)
    @test !occursin(raw"if ($WithMesa) { $dlCheck += \"opengl32.dll\" }", setup_src)

    # Verify SHA-256 check + throw occur before Copy-Item in the Mesa download path
    idx_mesa_hash = findfirst(raw"$mesaHash = Get-Sha256 $foundMesa.FullName", setup_src)
    idx_mesa_throw = findfirst("throw \"opengl32.dll SHA-256 mismatch:", setup_src)
    idx_mesa_copy = findfirst(raw"Copy-Item -LiteralPath $foundMesa.FullName -Destination $mesaDll -Force", setup_src)
    @test idx_mesa_hash !== nothing && idx_mesa_throw !== nothing && idx_mesa_copy !== nothing
    @test first(idx_mesa_hash) < first(idx_mesa_throw) < first(idx_mesa_copy)

    @test !occursin(r"(?m)^\s*\$jVer\s*=\s*\"\+1\.12\"", run_src)
    ensure_body = _extract_ps_function(run_src, "Ensure-JuliaBinPath")
    invoke_body = _extract_ps_function(run_src, "Invoke-Julia")
    @test occursin("Resolve-JuliaCmd", ensure_body)
    @test occursin("Resolve-JuliaCmd", invoke_body)
    @test occursin(r"(?s)\"app\"\s*\{.*?Resolve-JuliaCmd", run_src)

    xp_txt = read(_CROSS_PLATFORM_YML, String)
    @test occursin("runs-on: windows-latest", xp_txt)
    @test occursin("continue-on-error: true", xp_txt)
    @test occursin("Informational", xp_txt)
    @test occursin("setup_windows_deps.ps1 -WithMesa", xp_txt)
    @test occursin(r"(?ms)^permissions:\s*\r?\n\s+contents:\s*read\b", xp_txt)
    @test length(collect(eachmatch(r"\"SDL_OPENGL_LIBRARY=\$mesaDll\"", xp_txt))) == 2
    @test occursin("github.event_name", xp_txt)
    for t in ("trim", "gallery-trim", "rga-trim", "vacuum-trim", "vtools-trim", "plife-trim", "hmi-trim", "studio-trim", "shm-lab-trim")
        @test occursin("\"$t\"", xp_txt)
    end
    # Every .\run.ps1 and .\scripts\setup_windows_deps.ps1 invocation must guard $LASTEXITCODE
    run_calls = length(collect(eachmatch(r"(?m)^\s*\.\\run\.ps1\b", xp_txt)))
    setup_calls = length(collect(eachmatch(r"(?m)^\s*\.\\scripts\\setup_windows_deps\.ps1\b", xp_txt)))
    guarded_calls = length(collect(eachmatch(r"(?m)^\s*\.\\(?:run\.ps1|scripts\\setup_windows_deps\.ps1)[^\r\n]*\r?\n\s*if \(\$LASTEXITCODE -ne 0\) \{ exit \$LASTEXITCODE \}", xp_txt)))
    @test run_calls == 4
    @test setup_calls == 2
    @test guarded_calls == run_calls + setup_calls
    for m in eachmatch(r"(?m)^\s*(?:-\s*)?uses:\s*([^\s#]+)", xp_txt)
        @test occursin(r"^[^@\s]+@[0-9a-f]{40}$", String(m.captures[1]))
    end

    pwsh = Sys.which("pwsh")
    if pwsh === nothing
        @info "pwsh not found: Resolve-JuliaCmd runtime PowerShell checks skipped"
        @test_skip "Resolve-JuliaCmd under pwsh (needs PowerShell 7)" == ""
    else
        fn_def = "function Resolve-JuliaCmd {\n" * _extract_ps_function(run_src, "Resolve-JuliaCmd") * "\n}"
        mktempdir() do td
            fake_bin = joinpath(td, "bin")
            mkpath(fake_bin)
            juliaup_shim = joinpath(fake_bin, Sys.iswindows() ? "juliaup.cmd" : "juliaup")
            write(juliaup_shim, Sys.iswindows() ? "@echo off\r\n" : "#!/bin/sh\nexit 0\n")
            Sys.isunix() && chmod(juliaup_shim, 0o755)

            ps_probe = joinpath(td, "probe.ps1")
            write(ps_probe, fn_def * "\n\$r = Resolve-JuliaCmd\nWrite-Output (\"EXE=\" + \$r.Exe)\nWrite-Output (\"ARGS=\" + (\$r.Args -join ','))\n")

            sep = Sys.iswindows() ? ";" : ":"
            out_env = read(setenv(`$pwsh -NoProfile -NonInteractive -File $ps_probe`, Dict("STRATA_JULIA" => "custom-julia --flag", "PATH" => ENV["PATH"])), String)
            @test occursin("EXE=custom-julia", out_env)
            @test occursin("ARGS=--flag", out_env)

            out_jup = read(setenv(`$pwsh -NoProfile -NonInteractive -File $ps_probe`, Dict("PATH" => fake_bin * sep * ENV["PATH"])), String)
            @test occursin("EXE=julia", out_jup)
            @test occursin("ARGS=+1.12", out_jup)

            out_plain = read(setenv(`$pwsh -NoProfile -NonInteractive -File $ps_probe`, Dict("PATH" => "/nonexistent")), String)
            @test occursin("EXE=julia", out_plain)
            @test occursin(r"(?m)^ARGS=\r?$", out_plain)
        end
    end
end
