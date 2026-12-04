param(
    [string]$DestDir = (Join-Path (Split-Path -Parent $PSScriptRoot) "build\win-deps"),
    [string]$CacheDir = $(if ($env:STRATA_WIN_DEPS_CACHE) { $env:STRATA_WIN_DEPS_CACHE } elseif ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA "strata\win-deps-cache\sdl2-2.30.11_ft-2.13.3" } else { "" }),
    [switch]$NoCache,
    [switch]$Force
)

$ErrorActionPreference = "Stop"

New-Item -ItemType Directory -Force -Path $DestDir | Out-Null
$DestDir = (Resolve-Path $DestDir).Path

$useCache = (-not $NoCache) -and (-not [string]::IsNullOrWhiteSpace($CacheDir))
if ($useCache) {
    New-Item -ItemType Directory -Force -Path $CacheDir | Out-Null
    $CacheDir = (Resolve-Path $CacheDir).Path
}

function Restore-CachedDll {
    param([string]$Name, [string]$DestPath)
    if (-not $useCache -or $Force) { return $false }
    $cached = Join-Path $CacheDir $Name
    if ((Test-Path $cached) -and ((Get-Item $cached).Length -gt 0)) {
        Copy-Item $cached $DestPath -Force
        Write-Host "Restored $Name from cache: $cached"
        return $true
    }
    return $false
}

function Save-CachedDll {
    param([string]$SrcPath, [string]$Name)
    if (-not $useCache -or -not (Test-Path $SrcPath)) { return }
    $cached = Join-Path $CacheDir $Name
    $tmp = "$cached.tmp.$PID"
    Copy-Item $SrcPath $tmp -Force
    Move-Item -Path $tmp -Destination $cached -Force
}

$sdlDll = Join-Path $DestDir "SDL2.dll"
if ($Force -or (-not (Test-Path $sdlDll) -and -not (Restore-CachedDll -Name "SDL2.dll" -DestPath $sdlDll))) {
    $sdlVer = "2.30.11"
    $zipUrl = "https://github.com/libsdl-org/SDL/releases/download/release-$sdlVer/SDL2-$sdlVer-win32-x64.zip"
    $zipPath = Join-Path $env:TEMP "SDL2-$sdlVer-win32-x64.zip"
    $extractDir = Join-Path $env:TEMP "strata_sdl2_$sdlVer"
    Write-Host "Downloading SDL2 $sdlVer (win32-x64)..."
    Invoke-WebRequest -Uri $zipUrl -OutFile $zipPath -UseBasicParsing
    Expand-Archive -Path $zipPath -DestinationPath $extractDir -Force
    $found = Get-ChildItem -Path $extractDir -Filter "SDL2.dll" -Recurse | Select-Object -First 1
    if (-not $found) {
        throw "SDL2.dll not found in downloaded archive."
    }
    Copy-Item $found.FullName $sdlDll -Force
    Save-CachedDll -SrcPath $sdlDll -Name "SDL2.dll"
} elseif (Test-Path $sdlDll) {
    Save-CachedDll -SrcPath $sdlDll -Name "SDL2.dll"
}

$ftDll = Join-Path $DestDir "freetype.dll"
$ft6Dll = Join-Path $DestDir "libfreetype-6.dll"
if ($Force -or (-not (Test-Path $ftDll) -and -not (Test-Path $ft6Dll) -and -not (Restore-CachedDll -Name "freetype.dll" -DestPath $ftDll))) {
    $artifactsDir = Join-Path $env:USERPROFILE ".julia\artifacts"
    $ftCandidate = $null
    if (Test-Path $artifactsDir) {
        $ftCandidate = Get-ChildItem -Path $artifactsDir -Filter "libfreetype-6.dll" -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
    }
    if ($ftCandidate) {
        $srcBin = $ftCandidate.Directory.FullName
        Get-ChildItem -Path $srcBin -Filter "*.dll" | ForEach-Object {
            Copy-Item $_.FullName (Join-Path $DestDir $_.Name) -Force
            Save-CachedDll -SrcPath $_.FullName -Name $_.Name
        }
        Copy-Item $ftCandidate.FullName $ftDll -Force
        Save-CachedDll -SrcPath $ftDll -Name "freetype.dll"
    } else {
        $ftUrl = "https://github.com/ubawurinna/freetype-windows-binaries/archive/refs/tags/v2.13.3.zip"
        $ftZip = Join-Path $env:TEMP "freetype-windows-binaries-2.13.3.zip"
        $ftExtract = Join-Path $env:TEMP "strata_ft_2.13.3"
        Write-Host "Downloading FreeType Windows x64 binary..."
        Invoke-WebRequest -Uri $ftUrl -OutFile $ftZip -UseBasicParsing
        Expand-Archive -Path $ftZip -DestinationPath $ftExtract -Force
        $foundFt = Get-ChildItem -Path $ftExtract -Filter "freetype.dll" -Recurse | Where-Object { $_.FullName -match 'x64|win64' } | Select-Object -First 1
        if (-not $foundFt) {
            throw "freetype.dll (x64) not found in downloaded archive."
        }
        Copy-Item $foundFt.FullName $ftDll -Force
        Save-CachedDll -SrcPath $ftDll -Name "freetype.dll"
    }
} else {
    if ($useCache -and (Test-Path $CacheDir)) {
        Get-ChildItem -Path $CacheDir -Filter "*.dll" | ForEach-Object {
            if ($_.Name -ne "SDL2.dll") {
                $dstSide = Join-Path $DestDir $_.Name
                if (-not (Test-Path $dstSide)) {
                    Copy-Item $_.FullName $dstSide -Force
                }
            }
        }
    }
}

$env:PATH = "$DestDir;$env:PATH"
& julia +1.12 --startup-file=no -e 'using Libdl; for f in ARGS; dlclose(dlopen(f)); end; println(:Windows_native_deps_OK)' "SDL2.dll" "freetype.dll"
if ($LASTEXITCODE -ne 0) {
    throw "Failed to verify SDL2.dll / freetype.dll load in Julia."
}
