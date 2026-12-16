param(
    [Parameter(Position = 0)]
    [string]$Subcommand = "help",
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$RestArgs
)

$ErrorActionPreference = "Stop"
$Root = $PSScriptRoot
Set-Location $Root

$winDeps = Join-Path $Root "build\win-deps"
if (Test-Path $winDeps) {
    $env:PATH = "$winDeps;$env:PATH"
    $ftDll = Join-Path $winDeps "freetype.dll"
    if (-not $env:STRATA_LIBFREETYPE -and (Test-Path $ftDll)) {
        $env:STRATA_LIBFREETYPE = $ftDll
    }
}

$script:JuliaBinDir = $null
function Ensure-JuliaBinPath {
    if (-not $script:JuliaBinDir) {
        if ($env:STRATA_JULIA) {
            $parts = @($env:STRATA_JULIA -split '\s+')
            $exe = $parts[0]
            $extra = if ($parts.Count -gt 1) { $parts[1..($parts.Count - 1)] } else { @() }
            $jBin = & $exe @extra --startup-file=no -e "println(Sys.BINDIR)"
        } else {
            $jBin = & julia +1.12 --startup-file=no -e "println(Sys.BINDIR)"
        }
        if ($LASTEXITCODE -eq 0 -and $jBin -and (Test-Path $jBin.Trim())) {
            $script:JuliaBinDir = $jBin.Trim()
            # Prepend, and drop any existing copy, so an older MinGW directory
            # already on PATH (for example C:\Strawberry\c\bin) cannot shadow
            # libjulia-codegen.dll. The cache above keeps later calls from repeating this.
            $kept = New-Object System.Collections.Generic.List[string]
            foreach ($seg in ($env:PATH -split ';')) {
                if ([string]::IsNullOrEmpty($seg)) {
                    continue
                }
                if ($seg.TrimEnd('\', '/') -ieq $script:JuliaBinDir.TrimEnd('\', '/')) {
                    continue
                }
                $kept.Add($seg)
            }
            if ($kept.Count -eq 0) {
                $env:PATH = $script:JuliaBinDir
            } else {
                $env:PATH = "$($script:JuliaBinDir);$($kept -join ';')"
            }
        }
    }
}

function Invoke-Julia {
    param([string[]]$JuliaArgs)
    $allArgs = New-Object System.Collections.Generic.List[string]
    if ($env:STRATA_JULIA) {
        $parts = @($env:STRATA_JULIA -split '\s+')
        $exe = $parts[0]
        for ($i = 1; $i -lt $parts.Count; $i++) { $allArgs.Add($parts[$i]) }
    } else {
        $exe = "julia"
        $allArgs.Add("+1.12")
    }
    foreach ($a in $JuliaArgs) { $allArgs.Add($a) }
    $argArr = $allArgs.ToArray()
    & $exe @argArr
    if ($LASTEXITCODE -ne 0) {
        exit $LASTEXITCODE
    }
}

function Capture-Command {
    param([string[]]$CmdParts)
    $exe = $CmdParts[0]
    $cmdArgs = if ($CmdParts.Length -gt 1) { $CmdParts[1..($CmdParts.Length - 1)] } else { @() }
    $out = & $exe @cmdArgs 2>&1
    $rc = $LASTEXITCODE
    $text = ($out | Out-String)
    Write-Host $text.TrimEnd()
    if ($rc -ne 0) {
        exit $rc
    }
    return $text
}

function Check-ZeroAllocHeadless {
    param([string]$Label, [string[]]$CmdParts)
    $out = Capture-Command -CmdParts $CmdParts
    if ($out -notmatch '(?m)^max_frame_alloc_bytes=0\r?$') {
        throw "ERROR: $Label failed zero-allocation gate (expected max_frame_alloc_bytes=0)"
    }
}

function Check-LiveHeadless {
    param([string]$Label, [int]$MinDelta, [bool]$RequireMoved, [string[]]$CmdParts)
    $out = Capture-Command -CmdParts $CmdParts
    if ($out -notmatch '(?m)^max_frame_alloc_bytes=0\r?$') {
        throw "ERROR: $Label failed zero-allocation gate (expected max_frame_alloc_bytes=0)"
    }
    $m = [regex]::Matches($out, '(?m)^sim_steps_delta=(\d+)\r?$')
    if ($m.Count -eq 0 -or [int]$m[$m.Count - 1].Groups[1].Value -lt $MinDelta) {
        throw "ERROR: $Label failed live progression gate (expected sim_steps_delta >= $MinDelta)"
    }
    if ($RequireMoved -and ($out -notmatch '(?m)^particles_moved=1\r?$')) {
        throw "ERROR: $Label failed particle motion gate (expected particles_moved=1)"
    }
}

function Invoke-DarkModeProbe {
    param(
        [string]$ProbeExe,
        [string]$StrataTheme,
        [string]$GtkTheme,
        [string[]]$ExtraArgs = @()
    )
    $hadStrata = Test-Path Env:STRATA_THEME
    $oldStrata = if ($hadStrata) { $env:STRATA_THEME } else { $null }
    $hadGtk = Test-Path Env:GTK_THEME
    $oldGtk = if ($hadGtk) { $env:GTK_THEME } else { $null }
    try {
        if ([string]::IsNullOrEmpty($StrataTheme)) {
            Remove-Item Env:STRATA_THEME -ErrorAction SilentlyContinue
        } else {
            $env:STRATA_THEME = $StrataTheme
        }
        if ([string]::IsNullOrEmpty($GtkTheme)) {
            Remove-Item Env:GTK_THEME -ErrorAction SilentlyContinue
        } else {
            $env:GTK_THEME = $GtkTheme
        }
        $out = & $ProbeExe @ExtraArgs 2>&1
        $rc = $LASTEXITCODE
        if ($rc -ne 0) {
            throw "ERROR: trimmed dark_mode probe exited with code $rc"
        }
        return (($out | Out-String).Trim())
    } finally {
        if ($hadStrata) { $env:STRATA_THEME = $oldStrata } else { Remove-Item Env:STRATA_THEME -ErrorAction SilentlyContinue }
        if ($hadGtk) { $env:GTK_THEME = $oldGtk } else { Remove-Item Env:GTK_THEME -ErrorAction SilentlyContinue }
    }
}

function Show-Usage {
    @"
Usage: .\run.ps1 <subcommand> [args...]

Subcommands:
  test            Run full unit, invariant, dependency-rule, and dispatch suite
  pkg-test        Run Pkg.test()
  app             Run golden visual regression + headless CPU zero-alloc checks
  e2e-ui          Run deterministic multi-frame synthetic InputState E2E UI replay
  visual-check    Render headless CPU & OpenGL 3.3 Core UI snapshots
  gauntlet        Run full local Windows verification gauntlet
  setup-deps      Stage SDL2.dll & freetype.dll in build\win-deps
  crap            Compute per-method CRAP scores (Core <= 30)
  mutate          Run scoped AST mutation testing on a pure-logic src\ file
  docs            Build and verify Documenter.jl HTML documentation
  bench           Run AOT vs Stock Julia TTFF & throughput benchmark
  bench-backends  Run CPU vs Tiled CPU vs OpenGL 3.3 GPU backend benchmark
  trim            Build juliac --trim=safe standalone binary and smoke-check it
  build-apps      Build standalone PackageCompiler demo apps + zip (all or <name>)
  gallery-trim / rga-trim / vacuum-trim / vtools-trim / plife-trim / hmi-trim / studio-trim / shm-lab-trim / starship-trim
  demo / gallery / rga / vacuum / vtools / plife / hmi / studio / shm-lab / starship
  help            Show this help message
"@ | Write-Host
}

$jExe = "julia"
$jVer = "+1.12"

switch ($Subcommand) {
    "test" {
        Invoke-Julia @("--startup-file=no", "--project=.", "test/runtests.jl")
    }
    "pkg-test" {
        Invoke-Julia @("--startup-file=no", "--project=.", "-e", "using Pkg; Pkg.test()")
    }
    "setup-deps" {
        & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Root "scripts\setup_windows_deps.ps1") @RestArgs
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    }
    "gauntlet" {
        & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Root "scripts\windows_gauntlet.ps1") @RestArgs
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    }
    "app" {
        Invoke-Julia @("--startup-file=no", "--project=.", "test/visual_regression.jl")
        Check-ZeroAllocHeadless "scene=1 cpu" @($jExe, $jVer, "--startup-file=no", "--project=.", "examples/demo.jl", "--headless", "--backend=cpu", "--scene=1", "--frames=30")
        Check-ZeroAllocHeadless "scene=4 cpu" @($jExe, $jVer, "--startup-file=no", "--project=.", "examples/demo.jl", "--headless", "--backend=cpu", "--scene=4", "--frames=20")
    }
    "e2e-ui" {
        Invoke-Julia (@("--startup-file=no", "--project=.", "scripts/e2e_ui_replay.jl") + $RestArgs)
    }
    "visual-check" {
        Invoke-Julia (@("--startup-file=no", "--project=.", "scripts/capture_ui_snapshots.jl") + $RestArgs)
    }
    "crap" {
        Invoke-Julia (@("--startup-file=no", "--project=.", "scripts/crap_score.jl", "--strict-core") + $RestArgs)
    }
    "mutate" {
        Invoke-Julia (@("--startup-file=no", "--project=.", "tools/mutate/mutate.jl") + $RestArgs)
    }
    "docs" {
        Invoke-Julia @("--startup-file=no", "--project=docs", "-e", "using Pkg; Pkg.develop(PackageSpec(path = pwd())); Pkg.instantiate()")
        Invoke-Julia (@("--startup-file=no", "--project=docs", "docs/make.jl") + $RestArgs)
    }
    "build-apps" {
        Invoke-Julia @("--startup-file=no", "--project=scripts/apps", "-e", "using Pkg; Pkg.instantiate()")
        $appArgs = @("--startup-file=no", "--project=scripts/apps", "scripts/build_apps.jl")
        if ($RestArgs) {
            $appArgs += @($RestArgs | Where-Object { -not [string]::IsNullOrEmpty($_) })
        }
        Invoke-Julia $appArgs
    }
    "bench" {
        Invoke-Julia @("--startup-file=no", "--project=.", "scripts/benchmark.jl")
    }
    "bench-backends" {
        Invoke-Julia @("--startup-file=no", "--project=.", "scripts/bench_backends.jl")
    }
    "trim" {
        # Finish Juliaup invocations before Sys.BINDIR shadows its launcher with julia.exe.
        Invoke-Julia @("--startup-file=no", "--project=.", "scripts/build_trimmed.jl")
        Invoke-Julia @("--startup-file=no", "--project=.", "scripts/build_dark_mode_probe.jl")
        Invoke-Julia @("--startup-file=no", "--project=.", "scripts/build_png_probe_trimmed.jl")
        Ensure-JuliaBinPath
        Check-ZeroAllocHeadless "trimmed binary scene=1 cpu" @((Join-Path $Root "build\strata_demo.exe"), "--headless", "--backend=cpu", "--scene=1", "--frames=10")
        & (Join-Path $Root "build\strata_demo.exe") --trim-probe
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
        $dmExe = Join-Path $Root "build\strata_dark_mode_probe.exe"
        $dmDark = Invoke-DarkModeProbe -ProbeExe $dmExe -StrataTheme "dark" -GtkTheme ""
        $dmLight = Invoke-DarkModeProbe -ProbeExe $dmExe -StrataTheme "light" -GtkTheme "Adwaita-dark"
        $dmGtk = Invoke-DarkModeProbe -ProbeExe $dmExe -StrataTheme "" -GtkTheme "Adwaita-dark"
        $dmDefault = Invoke-DarkModeProbe -ProbeExe $dmExe -StrataTheme "" -GtkTheme ""
        $dmT0 = Invoke-DarkModeProbe -ProbeExe $dmExe -StrataTheme "" -GtkTheme "" -ExtraArgs @("--timeout-zero")
        $dmT200 = Invoke-DarkModeProbe -ProbeExe $dmExe -StrataTheme "" -GtkTheme "" -ExtraArgs @("--timeout-200")
        Write-Host "dark_mode_probe: dark=$dmDark light=$dmLight gtk=$dmGtk default=$dmDefault t0=$dmT0 t200=$dmT200"
        if ($dmDark -ne "dark_mode=1" -or $dmLight -ne "dark_mode=0" -or $dmGtk -ne "dark_mode=1") {
            throw "ERROR: trimmed dark_mode probe failed env precedence check"
        }
        if ($dmDefault -ne "dark_mode=0" -and $dmDefault -ne "dark_mode=1") {
            throw "ERROR: trimmed dark_mode probe failed default probe check (got '$dmDefault')"
        }
        if ($dmT0 -ne "dark_mode=0") {
            throw "ERROR: trimmed dark_mode probe failed timeout_ms=0 check (got '$dmT0')"
        }
        if ($dmT200 -ne "dark_mode=0" -and $dmT200 -ne "dark_mode=1") {
            throw "ERROR: trimmed dark_mode probe failed timeout_ms=200 check (got '$dmT200')"
        }
        & (Join-Path $Root "build\strata_png_probe.exe")
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    }
    "gallery-trim" {
        Invoke-Julia @("--startup-file=no", "--project=.", "scripts/build_gallery_trimmed.jl")
        Ensure-JuliaBinPath
        Check-ZeroAllocHeadless "trimmed gallery cpu" @((Join-Path $Root "build\strata_gallery.exe"), "--headless", "--backend=cpu", "--frames=20")
        Check-ZeroAllocHeadless "trimmed gallery gl" @((Join-Path $Root "build\strata_gallery.exe"), "--headless", "--backend=gl", "--frames=20")
    }
    "rga-trim" {
        Invoke-Julia @("--startup-file=no", "--project=.", "scripts/build_rga_trimmed.jl")
        Ensure-JuliaBinPath
        Check-ZeroAllocHeadless "trimmed rga cpu" @((Join-Path $Root "build\strata_rga.exe"), "--headless", "--backend=cpu", "--frames=20")
        Check-ZeroAllocHeadless "trimmed rga gl" @((Join-Path $Root "build\strata_rga.exe"), "--headless", "--backend=gl", "--frames=20")
    }
    "vacuum-trim" {
        Invoke-Julia @("--startup-file=no", "--project=.", "scripts/build_vacuum_trimmed.jl")
        Ensure-JuliaBinPath
        Check-LiveHeadless "trimmed vacuum cpu" 20 $false @((Join-Path $Root "build\strata_vacuum.exe"), "--headless", "--backend=cpu", "--frames=20")
        Check-LiveHeadless "trimmed vacuum gl" 20 $false @((Join-Path $Root "build\strata_vacuum.exe"), "--headless", "--backend=gl", "--frames=20")
    }
    "vtools-trim" {
        Invoke-Julia @("--startup-file=no", "--project=.", "scripts/build_vtools_trimmed.jl")
        Ensure-JuliaBinPath
        Check-ZeroAllocHeadless "trimmed vtools cpu" @((Join-Path $Root "build\strata_vtools.exe"), "--headless", "--backend=cpu", "--frames=20")
        Check-ZeroAllocHeadless "trimmed vtools gl" @((Join-Path $Root "build\strata_vtools.exe"), "--headless", "--backend=gl", "--frames=20")
    }
    "plife-trim" {
        Invoke-Julia @("--startup-file=no", "--project=.", "scripts/build_plife_trimmed.jl")
        Ensure-JuliaBinPath
        Check-LiveHeadless "trimmed plife cpu" 20 $true @((Join-Path $Root "build\strata_plife.exe"), "--headless", "--backend=cpu", "--frames=20")
        Check-LiveHeadless "trimmed plife gl" 20 $true @((Join-Path $Root "build\strata_plife.exe"), "--headless", "--backend=gl", "--frames=20")
    }
    "hmi-trim" {
        Invoke-Julia @("--startup-file=no", "--project=.", "scripts/build_hmi_trimmed.jl")
        Ensure-JuliaBinPath
        Check-LiveHeadless "trimmed hmi cpu" 20 $false @((Join-Path $Root "build\strata_hmi.exe"), "--headless", "--backend=cpu", "--frames=20")
        Check-LiveHeadless "trimmed hmi gl" 20 $false @((Join-Path $Root "build\strata_hmi.exe"), "--headless", "--backend=gl", "--frames=20")
    }
    "studio-trim" {
        Invoke-Julia @("--startup-file=no", "--project=.", "scripts/build_studio_trimmed.jl")
        Ensure-JuliaBinPath
        Check-ZeroAllocHeadless "trimmed studio cpu" @((Join-Path $Root "build\strata_studio.exe"), "--headless", "--backend=cpu", "--frames=20")
        Check-ZeroAllocHeadless "trimmed studio gl" @((Join-Path $Root "build\strata_studio.exe"), "--headless", "--backend=gl", "--frames=20")
    }
    "shm-lab-trim" {
        Invoke-Julia @("--startup-file=no", "--project=.", "scripts/build_shm_trimmed.jl")
        Ensure-JuliaBinPath
        Check-ZeroAllocHeadless "trimmed shm-lab cpu" @((Join-Path $Root "build\strata_shm_workbench.exe"), "--headless", "--backend=cpu", "--frames=20")
        Check-ZeroAllocHeadless "trimmed shm-lab gl" @((Join-Path $Root "build\strata_shm_workbench.exe"), "--headless", "--backend=gl", "--frames=20")
        $prevPath = $env:PATH
        try {
            if ($script:JuliaBinDir) {
                $env:PATH = "$($script:JuliaBinDir);$env:PATH"
            }
            $out2p = Capture-Command @((Join-Path $Root "build\strata_shm_workbench.exe"), "--headless", "--with-worker", "--backend=cpu", "--frames=20")
        } finally {
            $env:PATH = $prevPath
        }
        if ($out2p -notmatch '(?m)^max_frame_alloc_bytes=0\r?$') {
            throw "ERROR: trimmed shm-lab 2-process failed zero-allocation gate"
        }
        $rxm = [regex]::Matches($out2p, '(?m)^worker_frames_received=(\d+)\r?$')
        if ($rxm.Count -eq 0 -or [int]$rxm[$rxm.Count - 1].Groups[1].Value -lt 2) {
            throw "ERROR: trimmed shm-lab 2-process failed worker IPC gate"
        }
        # UI only: the dropdown is selected, no stock-Julia worker is spawned.
        Check-ZeroAllocHeadless "trimmed shm-lab sim=lorenz" @((Join-Path $Root "build\strata_shm_workbench.exe"), "--headless", "--backend=cpu", "--frames=20", "--sim=lorenz")
        Check-ZeroAllocHeadless "trimmed shm-lab sim=gray-scott" @((Join-Path $Root "build\strata_shm_workbench.exe"), "--headless", "--backend=cpu", "--frames=20", "--sim=gray-scott")
        Check-ZeroAllocHeadless "trimmed shm-lab sim=spectrum" @((Join-Path $Root "build\strata_shm_workbench.exe"), "--headless", "--backend=cpu", "--frames=20", "--sim=spectrum")
    }
    "starship-trim" {
        Invoke-Julia @("--startup-file=no", "--project=.", "scripts/build_starship_trimmed.jl")
        Ensure-JuliaBinPath
        Check-LiveHeadless "trimmed starship cpu" 20 $false @((Join-Path $Root "build\strata_starship.exe"), "--headless", "--backend=cpu", "--frames=20")
        Check-LiveHeadless "trimmed starship gl" 20 $false @((Join-Path $Root "build\strata_starship.exe"), "--headless", "--backend=gl", "--frames=20")
    }
    "demo" {
        $bin = Join-Path $Root "build\strata_demo.exe"
        if (Test-Path $bin) { Ensure-JuliaBinPath; & $bin @RestArgs } else { Invoke-Julia (@("--startup-file=no", "--project=.", "examples/demo.jl") + $RestArgs) }
    }
    "gallery" {
        $bin = Join-Path $Root "build\strata_gallery.exe"
        if (Test-Path $bin) { Ensure-JuliaBinPath; & $bin --backend=gl --idle-wait @RestArgs } else { Invoke-Julia (@("--startup-file=no", "--project=.", "examples/widget_gallery.jl", "--backend=gl", "--idle-wait") + $RestArgs) }
    }
    "rga" {
        $bin = Join-Path $Root "build\strata_rga.exe"
        if (Test-Path $bin) { Ensure-JuliaBinPath; & $bin --backend=gl --idle-wait @RestArgs } else { Invoke-Julia (@("--startup-file=no", "--project=.", "examples/rga_viewer.jl", "--backend=gl", "--idle-wait") + $RestArgs) }
    }
    "vacuum" {
        $bin = Join-Path $Root "build\strata_vacuum.exe"
        if (Test-Path $bin) { Ensure-JuliaBinPath; & $bin --backend=gl @RestArgs } else { Invoke-Julia (@("--startup-file=no", "--project=.", "examples/vacuum_monitor.jl", "--backend=gl") + $RestArgs) }
    }
    "vtools" {
        $bin = Join-Path $Root "build\strata_vtools.exe"
        if (Test-Path $bin) { Ensure-JuliaBinPath; & $bin --backend=gl --idle-wait @RestArgs } else { Invoke-Julia (@("--startup-file=no", "--project=.", "examples/vacuum_tools.jl", "--backend=gl", "--idle-wait") + $RestArgs) }
    }
    "plife" {
        $bin = Join-Path $Root "build\strata_plife.exe"
        if (Test-Path $bin) { Ensure-JuliaBinPath; & $bin --backend=gl @RestArgs } else { Invoke-Julia (@("--startup-file=no", "--project=.", "examples/particle_life.jl", "--backend=gl") + $RestArgs) }
    }
    "hmi" {
        $bin = Join-Path $Root "build\strata_hmi.exe"
        if (Test-Path $bin) { Ensure-JuliaBinPath; & $bin --backend=gl @RestArgs } else { Invoke-Julia (@("--startup-file=no", "--project=.", "examples/process_hmi.jl", "--backend=gl") + $RestArgs) }
    }
    "studio" {
        $bin = Join-Path $Root "build\strata_studio.exe"
        if (Test-Path $bin) { Ensure-JuliaBinPath; & $bin --backend=gl --idle-wait @RestArgs } else { Invoke-Julia (@("--startup-file=no", "--project=.", "examples/studio_inspector.jl", "--backend=gl", "--idle-wait") + $RestArgs) }
    }
    "shm-lab" {
        $bin = Join-Path $Root "build\strata_shm_workbench.exe"
        if (Test-Path $bin) { Ensure-JuliaBinPath; & $bin --backend=gl @RestArgs } else { Invoke-Julia (@("--startup-file=no", "--project=.", "examples/shm_workbench.jl", "--backend=gl") + $RestArgs) }
    }
    "starship" {
        $bin = Join-Path $Root "build\strata_starship.exe"
        if (Test-Path $bin) { Ensure-JuliaBinPath; & $bin --backend=gl @RestArgs } else { Invoke-Julia (@("--startup-file=no", "--project=.", "examples/starship_console.jl", "--backend=gl") + $RestArgs) }
    }
    { $_ -in @("help", "-h", "--help") } {
        Show-Usage
    }
    default {
        Write-Error "Unknown subcommand: $Subcommand"
        Show-Usage
        exit 2
    }
}
