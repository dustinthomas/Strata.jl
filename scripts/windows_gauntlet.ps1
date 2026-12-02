param(
    [switch]$CpuOnly
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

$runPs1 = Join-Path $Root "run.ps1"
$setupPs1 = Join-Path $PSScriptRoot "setup_windows_deps.ps1"
$gatesPassed = 0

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

Write-Host "`n=== [3/9] Documenter.jl Documentation ==="
Invoke-RunPs1 @("docs")
$gatesPassed++

Write-Host "`n=== [4/9] Example Suites ==="
& julia +1.12 --startup-file=no --project=. test/test_rga_example.jl
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
& julia +1.12 -t 4 --startup-file=no --project=. test/test_vacuum_example.jl
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
& julia +1.12 --startup-file=no --project=. test/test_vtools_example.jl
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
& julia +1.12 -t 4 --startup-file=no --project=. test/test_plife_example.jl
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
& julia +1.12 --startup-file=no --project=. test/test_hmi_example.jl
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
& julia +1.12 --startup-file=no --project=. test/test_studio_example.jl
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
& julia +1.12 --startup-file=no --project=. test/test_shm_example.jl
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
$gatesPassed++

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

Write-Host "`n=== [8/9] Full juliac --trim=safe Matrix ==="
foreach ($trimCmd in @("trim", "gallery-trim", "rga-trim", "vacuum-trim", "vtools-trim", "plife-trim", "hmi-trim", "studio-trim", "shm-lab-trim")) {
    Write-Host "`n--- run.ps1 $trimCmd ---"
    Invoke-RunPs1 @($trimCmd)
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
