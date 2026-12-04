# Windows laptop gate environment helper (lives outside repo, on laptop).
# Configures persistent warm depot + win-deps cache + Manifest-keyed sysimage cache
# across detached worktrees (g3-pr26a, g3-pr26b, etc.).
param(
    [string]$CacheRoot = "C:\Git\Projects\.strata-cache",
    [string]$WorktreeRoot = (Get-Location).Path
)

$ErrorActionPreference = "Stop"

$warmDepot = Join-Path $CacheRoot "julia-depot"
$winDepsCache = Join-Path $CacheRoot "win-deps\sdl2-2.30.11_ft-2.13.3"
$sysimageCache = Join-Path $CacheRoot "sysimages"

New-Item -ItemType Directory -Force -Path $warmDepot, $winDepsCache, $sysimageCache | Out-Null

# Keep worktree-private first depot? No: a shared persistent warm depot eliminates
# the 1,180 s cold instantiate and ~1,832 s cold worker precompile across worktrees,
# while still testing fresh Manifest.toml resolution in a clean temp project.
$env:JULIA_DEPOT_PATH = "$warmDepot;"
$env:STRATA_WIN_DEPS_CACHE = $winDepsCache
$env:STRATA_SYSIMAGE_CACHE = $sysimageCache

Write-Host "Configured Windows warm caches:"
Write-Host "  JULIA_DEPOT_PATH=$env:JULIA_DEPOT_PATH"
Write-Host "  STRATA_WIN_DEPS_CACHE=$env:STRATA_WIN_DEPS_CACHE"
Write-Host "  STRATA_SYSIMAGE_CACHE=$env:STRATA_SYSIMAGE_CACHE"
Write-Host "Reminder: keep 1x fresh temp-dir Pkg.instantiate() + 1x stock-Julia worker smoke check."
