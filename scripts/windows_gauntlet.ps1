param(
    [switch]$CpuOnly,
    [switch]$TrimCarryOver,
    [switch]$ParallelDocs
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

$runPs1 = Join-Path $Root "run.ps1"
$setupPs1 = Join-Path $PSScriptRoot "setup_windows_deps.ps1"
$gatesPassed = 0

function Resolve-JuliaCmd {
    if ($env:STRATA_JULIA) {
        $parts = @($env:STRATA_JULIA -split '\s+')
        $exe = $parts[0]
        $extra = if ($parts.Count -gt 1) { $parts[1..($parts.Count - 1)] } else { @() }
        return @{ Exe = $exe; Args = $extra }
    }
    if (Get-Command juliaup -ErrorAction SilentlyContinue) {
        return @{ Exe = "julia"; Args = @("+1.12") }
    }
    return @{ Exe = "julia"; Args = @() }
}

function Invoke-RunPs1 {
    param([string[]]$RunArgs)
    & powershell -NoProfile -ExecutionPolicy Bypass -File $runPs1 @RunArgs
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}

Write-Host "=== [1/9] Setup Windows native dependencies ==="
& powershell -NoProfile -ExecutionPolicy Bypass -File $setupPs1
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
$gatesPassed++

$winDeps = Join-Path $Root "build\win-deps"
if (Test-Path $winDeps) {
    $env:PATH = "$winDeps;$env:PATH"
    $ftDll = Join-Path $winDeps "freetype.dll"
    if (-not $env:STRATA_LIBFREETYPE -and (Test-Path $ftDll)) {
        $env:STRATA_LIBFREETYPE = $ftDll
    }
}

Write-Host "`n=== [2/9] Pkg.test() ==="
Invoke-RunPs1 @("pkg-test")
$gatesPassed++

if (-not $ParallelDocs) {
    Write-Host "`n=== [3/9] Documenter.jl Documentation ==="
    Invoke-RunPs1 @("docs")
    $gatesPassed++
} else {
    Write-Host "`n=== [3/9] Documenter.jl Documentation (deferred to run in parallel with [5/9]-[7/9]) ==="
}

Write-Host "`n=== [4/9] Example Suites ==="
$jCmd = Resolve-JuliaCmd
$jExe = $jCmd.Exe
$jExtra = $jCmd.Args
& $jExe @jExtra --startup-file=no --project=. test/test_rga_example.jl
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
& $jExe @jExtra -t 4 --startup-file=no --project=. test/test_vacuum_example.jl
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
& $jExe @jExtra --startup-file=no --project=. test/test_vtools_example.jl
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
& $jExe @jExtra -t 4 --startup-file=no --project=. test/test_plife_example.jl
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
& $jExe @jExtra --startup-file=no --project=. test/test_hmi_example.jl
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
& $jExe @jExtra --startup-file=no --project=. test/test_studio_example.jl
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
& $jExe @jExtra --startup-file=no --project=. test/test_shm_example.jl
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
$gatesPassed++

$docsProc = $null
$docsOut = $null
$docsErr = $null
try {
    if ($ParallelDocs) {
        $docsOut = [System.IO.Path]::GetTempFileName()
        $docsErr = [System.IO.Path]::GetTempFileName()
        Write-Host "`n=== [3/9] Documenter.jl Documentation (started in background) ==="
        $docsProc = Start-Process -FilePath "powershell" `
            -ArgumentList @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $runPs1, "docs") `
            -WorkingDirectory $Root -NoNewWindow -PassThru `
            -RedirectStandardOutput $docsOut -RedirectStandardError $docsErr
        # Windows PowerShell 5.1 only reports ExitCode for a Start-Process -PassThru
        # process whose handle was opened before it exited.
        $null = $docsProc.Handle
    }

    Write-Host "`n=== [5/9] Golden Visual Regression & Headless Zero-Alloc Gate ==="
    Invoke-RunPs1 @("app")
    $gatesPassed++

    Write-Host "`n=== [6/9] Visual Check (--cpu-only) ==="
    Invoke-RunPs1 @("visual-check", "--cpu-only")
    $gatesPassed++

    Write-Host "`n=== [7/9] E2E UI Replay ==="
    if ($CpuOnly) {
        Invoke-RunPs1 @("e2e-ui", "--cpu-only")
    } else {
        Invoke-RunPs1 @("e2e-ui")
    }
    $gatesPassed++

    if ($ParallelDocs -and $null -ne $docsProc) {
        $docsProc.WaitForExit()
        Write-Host "`n=== [3/9] Documenter.jl Documentation (parallel result) ==="
        if (Test-Path $docsOut) { Get-Content $docsOut | Write-Host }
        if (Test-Path $docsErr) {
            $errText = Get-Content $docsErr -Raw
            if ($errText) { Write-Host $errText }
        }
        $docsRc = $docsProc.ExitCode
        if ($null -eq $docsRc) { Write-Host "ERROR: could not read the docs exit code"; exit 1 }
        if ($docsRc -ne 0) { exit $docsRc }
        $gatesPassed++
    }
} finally {
    if ($null -ne $docsProc) {
        if (-not $docsProc.HasExited) {
            # taskkill /T also stops the julia docs build under the run.ps1 wrapper; Kill() alone
            # leaves it running with the redirected log open. Kill() stays as the fallback.
            try { & taskkill /PID $docsProc.Id /T /F | Out-Null } catch {}
            # Kill() throws for a process that is already exiting, so wait separately.
            try { $docsProc.Kill() } catch {}
        }
        # Wait even when it has exited: until WaitForExit() returns, PowerShell can still
        # hold the redirected stdout log open, and Remove-Item would silently leave it.
        try { $docsProc.WaitForExit() } catch {}
    }
    if ($null -ne $docsOut -and (Test-Path $docsOut)) { Remove-Item -Force -ErrorAction SilentlyContinue $docsOut }
    if ($null -ne $docsErr -and (Test-Path $docsErr)) { Remove-Item -Force -ErrorAction SilentlyContinue $docsErr }
}

Write-Host "`n=== [8/9] Full juliac --trim=safe Matrix ==="
$prevTrimCarry = $env:STRATA_TRIM_CARRYOVER
if ($TrimCarryOver) {
    $env:STRATA_TRIM_CARRYOVER = "1"
}
try {
    foreach ($trimCmd in @("trim", "gallery-trim", "rga-trim", "vacuum-trim", "vtools-trim", "plife-trim", "hmi-trim", "studio-trim", "shm-lab-trim")) {
        Write-Host "`n--- run.ps1 $trimCmd ---"
        Invoke-RunPs1 @($trimCmd)
    }
} finally {
    if ($null -eq $prevTrimCarry) {
        Remove-Item Env:STRATA_TRIM_CARRYOVER -ErrorAction SilentlyContinue
    } else {
        $env:STRATA_TRIM_CARRYOVER = $prevTrimCarry
    }
}
$gatesPassed++

Write-Host "`n=== [9/9] Core CRAP <= 30 Gate ==="
Invoke-RunPs1 @("crap")
$gatesPassed++

if (-not $CpuOnly -and $gatesPassed -eq 9) {
    Write-Host "`nALL WINDOWS GAUNTLET GATES PASSED."
} else {
    Write-Host "`nWINDOWS GAUNTLET CPU-ONLY SUBSET PASSED (GL E2E checks skipped)."
}
