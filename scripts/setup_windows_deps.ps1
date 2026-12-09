param(
    [string]$DestDir = (Join-Path (Split-Path -Parent $PSScriptRoot) "build\win-deps"),
    [string]$CacheDir = $(if ($env:STRATA_WIN_DEPS_CACHE) { $env:STRATA_WIN_DEPS_CACHE } elseif ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA "strata\win-deps-cache" } else { "" }),
    [switch]$NoCache,
    [switch]$Force,
    [switch]$WithMesa,
    # SHA-256 of the expected DLLs. Only DLLs with these contents are restored from or
    # saved to the cache under the SDL2/FreeType names; override only for another build.
    [string]$Sdl2Sha256 = "9f4c17a07638b711f13704adcb0847e2227099f899fa810bfa5b34dd2ad20ec9",
    [string]$FreetypeSha256 = "48267df7f4619ab4b12a8ee75d513c4c378a30bfec5c48cbabcb678b72f8f697",
    [string]$MesaSha256 = "7b3235a70bf390d6b15cd3877fa63d3bd303117f162a329ce48f7af5068a4b3b",
    # SHA-256 of SDL2-2.30.11-win32-x64.zip from the libsdl-org/SDL release-2.30.11 assets.
    # A previously downloaded archive in $env:TEMP is reused when it matches.
    [string]$Sdl2ZipSha256 = "865fbaf672d864b86351715603140a0166fb358c30ccb7f8b0b32a65bf1c8659",
    [string]$MesaZipSha256 = "08145a3717e0c1be0d97b74b53070f14eb39cb2f7de22f84fe20d1a581299c12",
    # Download locations, as http(s) or file:// URLs. Empty means the upstream release
    # for the versions below. Downloads are checked against the pins either way.
    [string]$Sdl2ZipUrl = "",
    [string]$FreetypeZipUrl = "",
    [string]$MesaZipUrl = ""
)

$ErrorActionPreference = "Stop"

$sdlVer = "2.30.11"
$ftVer = "2.13.3"
$mesaVer = "26.3.1"
if (-not $Sdl2ZipUrl) { $Sdl2ZipUrl = "https://github.com/libsdl-org/SDL/releases/download/release-$sdlVer/SDL2-$sdlVer-win32-x64.zip" }
if (-not $FreetypeZipUrl) { $FreetypeZipUrl = "https://github.com/ubawurinna/freetype-windows-binaries/archive/refs/tags/v$ftVer.zip" }
if (-not $MesaZipUrl) { $MesaZipUrl = "https://github.com/mmozeiko/build-mesa/releases/download/$mesaVer/mesa-llvmpipe-x64-$mesaVer.7z" }

# .NET directly rather than Get-FileHash: Windows PowerShell started from PowerShell 7
# can inherit a module path under which Get-FileHash is unavailable.
function Get-Sha256 {
    param([string]$Path)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $stream = [System.IO.File]::OpenRead($Path)
    try {
        $bytes = $sha.ComputeHash($stream)
    } finally {
        $stream.Dispose()
        $sha.Dispose()
    }
    return -join ($bytes | ForEach-Object { $_.ToString("x2") })
}

# System.IO.Compression rather than Expand-Archive, for the same module-path reason.
function Expand-ZipFile {
    param([string]$ZipPath, [string]$DestinationPath)
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    if (Test-Path -LiteralPath $DestinationPath) {
        Remove-Item -LiteralPath $DestinationPath -Recurse -Force
    }
    [System.IO.Compression.ZipFile]::ExtractToDirectory($ZipPath, $DestinationPath)
}

function Expand-MesaArchive {
    param([string]$ArchivePath, [string]$DestinationPath)
    if (Test-Path -LiteralPath $DestinationPath) {
        Remove-Item -LiteralPath $DestinationPath -Recurse -Force
    }
    if ($ArchivePath -match '\.zip$') {
        Expand-ZipFile -ZipPath $ArchivePath -DestinationPath $DestinationPath
        return
    }
    New-Item -ItemType Directory -Force -Path $DestinationPath | Out-Null
    $sevenZip = Get-Command 7z -ErrorAction SilentlyContinue
    if (-not $sevenZip -and (Test-Path -LiteralPath "C:\Program Files\7-Zip\7z.exe")) {
        $sevenZip = "C:\Program Files\7-Zip\7z.exe"
    }
    if ($sevenZip) {
        & $sevenZip x "-o$DestinationPath" -y $ArchivePath | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "7z failed extracting $ArchivePath (exit $LASTEXITCODE)." }
        return
    }
    if (Get-Command tar -ErrorAction SilentlyContinue) {
        & tar -xf $ArchivePath -C $DestinationPath
        if ($LASTEXITCODE -ne 0) { throw "tar failed extracting $ArchivePath (exit $LASTEXITCODE)." }
        return
    }
    throw "No 7z or tar extractor found to extract $ArchivePath."
}

# Fetches $Uri to $OutFile. A file:// URL is copied directly; [System.IO.File]::Copy, like
# Invoke-WebRequest, fails rather than writing into an existing directory at $OutFile.
function Save-Download {
    param([string]$Uri, [string]$OutFile)
    $parsed = [System.Uri]$Uri
    if ($parsed.IsFile) {
        [System.IO.File]::Copy($parsed.LocalPath, $OutFile, $true)
    } else {
        Invoke-WebRequest -Uri $Uri -OutFile $OutFile -UseBasicParsing
    }
}

# libfreetype-6.dll of the Windows x86_64 artifact of an installed FreeType2_jll whose
# version is $Version, or $null. Only that artifact is used, never another FreeType build.
function Find-ArtifactFreetype {
    param([string]$Version)
    $julia = Join-Path $env:USERPROFILE ".julia"
    $jllRoot = Join-Path (Join-Path $julia "packages") "FreeType2_jll"
    $artifactsDir = Join-Path $julia "artifacts"
    if (-not (Test-Path -LiteralPath $jllRoot -PathType Container)) { return $null }
    foreach ($pkg in @(Get-ChildItem -LiteralPath $jllRoot -Directory | Sort-Object Name)) {
        $proj = Join-Path $pkg.FullName "Project.toml"
        $arts = Join-Path $pkg.FullName "Artifacts.toml"
        if (-not ((Test-Path -LiteralPath $proj -PathType Leaf) -and (Test-Path -LiteralPath $arts -PathType Leaf))) { continue }
        $pkgVer = $null
        foreach ($line in (Get-Content -LiteralPath $proj)) {
            if ($line -match '^\s*version\s*=\s*"([0-9.]+)(\+[0-9]+)?"') { $pkgVer = $Matches[1]; break }
        }
        if ($pkgVer -ne $Version) { continue }
        $block = $null
        $blocks = New-Object System.Collections.ArrayList
        foreach ($line in (Get-Content -LiteralPath $arts)) {
            if ($line -match '^\s*\[\[FreeType2\]\]\s*$') {
                $block = @{}
                [void]$blocks.Add($block)
            } elseif (($null -ne $block) -and ($line -match '^\s*([A-Za-z0-9_-]+)\s*=\s*"([^"]*)"')) {
                if (-not $block.ContainsKey($Matches[1])) { $block[$Matches[1]] = $Matches[2] }
            }
        }
        foreach ($b in $blocks) {
            if ($b["os"] -eq "windows" -and $b["arch"] -eq "x86_64" -and ($b["git-tree-sha1"] -cmatch '^[0-9a-f]{40}$')) {
                $dll = Join-Path (Join-Path (Join-Path $artifactsDir $b["git-tree-sha1"]) "bin") "libfreetype-6.dll"
                if (Test-Path -LiteralPath $dll -PathType Leaf) { return (Get-Item -LiteralPath $dll) }
            }
        }
    }
    return $null
}

New-Item -ItemType Directory -Force -Path $DestDir | Out-Null
$DestDir = (Resolve-Path -LiteralPath $DestDir).Path

# Every cache location, including an explicit -CacheDir or STRATA_WIN_DEPS_CACHE, gets a
# versioned subdirectory; entries inside it are checked against cache-manifest.txt.
$useCache = (-not $NoCache) -and (-not [string]::IsNullOrWhiteSpace($CacheDir))
if ($useCache) {
    $CacheDir = Join-Path $CacheDir "sdl2-$($sdlVer)_ft-$($ftVer)"
    New-Item -ItemType Directory -Force -Path $CacheDir | Out-Null
    $CacheDir = (Resolve-Path -LiteralPath $CacheDir).Path
}
$manifestName = "cache-manifest.txt"

function Read-CacheManifest {
    $entries = @{}
    if (-not $useCache) { return $entries }
    $manifest = Join-Path $CacheDir $manifestName
    if (Test-Path -LiteralPath $manifest -PathType Leaf) {
        foreach ($line in (Get-Content -LiteralPath $manifest)) {
            if ($line -cmatch '^([0-9a-f]{64})  (.+)$') { $entries[$Matches[2]] = $Matches[1] }
        }
    }
    return $entries
}

# Returns $true only when the cached copy exists, is non-empty, matches the manifest
# and, when given, the expected SHA-256.
function Test-CachedDll {
    param([string]$Name, [string]$ExpectedSha256 = "")
    $cached = Join-Path $CacheDir $Name
    if (-not ((Test-Path -LiteralPath $cached -PathType Leaf) -and ((Get-Item -LiteralPath $cached).Length -gt 0))) { return $false }
    $recorded = (Read-CacheManifest)[$Name]
    if (-not $recorded) { return $false }
    $actual = Get-Sha256 $cached
    if ($actual -ne $recorded) {
        Write-Host "Ignoring cached $($Name): contents do not match the cache manifest."
        return $false
    }
    if ($ExpectedSha256 -and ($actual -ne $ExpectedSha256.ToLowerInvariant())) {
        Write-Host "Ignoring cached $($Name): contents do not match the expected SHA-256."
        return $false
    }
    return $true
}

function Restore-CachedDll {
    param([string]$Name, [string]$DestPath, [string]$ExpectedSha256 = "")
    if (-not $useCache -or $Force) { return $false }
    if (-not (Test-CachedDll -Name $Name -ExpectedSha256 $ExpectedSha256)) { return $false }
    $cached = Join-Path $CacheDir $Name
    Copy-Item -LiteralPath $cached -Destination $DestPath -Force
    Write-Host "Restored $Name from cache: $cached"
    return $true
}

# Saves are queued and only written after the dlopen verification below succeeds.
$pendingSaves = New-Object System.Collections.ArrayList
function Add-PendingSave {
    param([string]$SrcPath, [string]$Name)
    if (-not $useCache -or -not (Test-Path -LiteralPath $SrcPath -PathType Leaf)) { return }
    [void]$pendingSaves.Add(@{ Src = $SrcPath; Name = $Name })
}

function Save-CachedDll {
    param([string]$SrcPath, [string]$Name)
    $cached = Join-Path $CacheDir $Name
    $tmp = "$cached.tmp.$PID"
    Copy-Item -LiteralPath $SrcPath -Destination $tmp -Force
    Move-Item -LiteralPath $tmp -Destination $cached -Force
    return (Get-Sha256 $cached)
}

$sdlDll = Join-Path $DestDir "SDL2.dll"
if ($Force -or (-not (Test-Path -LiteralPath $sdlDll) -and -not (Restore-CachedDll -Name "SDL2.dll" -DestPath $sdlDll -ExpectedSha256 $Sdl2Sha256))) {
    $zipPath = Join-Path $env:TEMP "SDL2-$sdlVer-win32-x64.zip"
    $extractDir = Join-Path $env:TEMP "strata_sdl2_$sdlVer"
    if ((Test-Path -LiteralPath $zipPath -PathType Leaf) -and ((Get-Sha256 $zipPath) -eq $Sdl2ZipSha256.ToLowerInvariant())) {
        Write-Host "Using verified SDL2 archive: $zipPath"
    } else {
        Write-Host "Downloading SDL2 $sdlVer (win32-x64)..."
        Save-Download -Uri $Sdl2ZipUrl -OutFile $zipPath
        $zipHash = Get-Sha256 $zipPath
        if ($zipHash -ne $Sdl2ZipSha256.ToLowerInvariant()) {
            throw "SDL2 archive SHA-256 mismatch: expected $Sdl2ZipSha256, got $zipHash."
        }
    }
    Expand-ZipFile -ZipPath $zipPath -DestinationPath $extractDir
    $found = Get-ChildItem -LiteralPath $extractDir -Filter "SDL2.dll" -Recurse | Select-Object -First 1
    if (-not $found) {
        throw "SDL2.dll not found in downloaded archive."
    }
    $sdlHash = Get-Sha256 $found.FullName
    if ($Sdl2Sha256 -and ($sdlHash -ne $Sdl2Sha256.ToLowerInvariant())) {
        throw "SDL2.dll SHA-256 mismatch: expected $Sdl2Sha256, got $sdlHash."
    }
    Copy-Item -LiteralPath $found.FullName -Destination $sdlDll -Force
    Add-PendingSave -SrcPath $sdlDll -Name "SDL2.dll"
} elseif (Test-Path -LiteralPath $sdlDll) {
    if ($Sdl2Sha256 -and ((Get-Sha256 $sdlDll) -eq $Sdl2Sha256.ToLowerInvariant())) {
        Add-PendingSave -SrcPath $sdlDll -Name "SDL2.dll"
    } else {
        Write-Host "Not caching $($sdlDll): contents do not match SDL2 $sdlVer."
    }
}

$ftDll = Join-Path $DestDir "freetype.dll"
$ft6Dll = Join-Path $DestDir "libfreetype-6.dll"
$ftPresent = (Test-Path -LiteralPath $ftDll) -or (Test-Path -LiteralPath $ft6Dll)
$ftRestored = $false
if (-not $ftPresent) {
    $ftRestored = Restore-CachedDll -Name "freetype.dll" -DestPath $ftDll -ExpectedSha256 $FreetypeSha256
}
if ($Force -or (-not $ftPresent -and -not $ftRestored)) {
    $ftCandidate = Find-ArtifactFreetype -Version $ftVer
    if ($ftCandidate) {
        Write-Host "Using FreeType $ftVer from Julia artifact: $($ftCandidate.FullName)"
        # Cached only when the DLL matches the FreeType pin, like a DLL already in DestDir.
        $ftPinned = $FreetypeSha256 -and ((Get-Sha256 $ftCandidate.FullName) -eq $FreetypeSha256.ToLowerInvariant())
        if (-not $ftPinned) {
            Write-Host "Not caching FreeType artifact DLLs: contents do not match FreeType $ftVer pin."
        }
        $srcBin = $ftCandidate.Directory.FullName
        Get-ChildItem -LiteralPath $srcBin -Filter "*.dll" | ForEach-Object {
            Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $DestDir $_.Name) -Force
            if ($ftPinned) { Add-PendingSave -SrcPath $_.FullName -Name $_.Name }
        }
        Copy-Item -LiteralPath $ftCandidate.FullName -Destination $ftDll -Force
        if ($ftPinned) { Add-PendingSave -SrcPath $ftDll -Name "freetype.dll" }
    } else {
        $ftZip = Join-Path $env:TEMP "freetype-windows-binaries-$ftVer.zip"
        $ftExtract = Join-Path $env:TEMP "strata_ft_$ftVer"
        Write-Host "Downloading FreeType Windows x64 binary..."
        Save-Download -Uri $FreetypeZipUrl -OutFile $ftZip
        Expand-ZipFile -ZipPath $ftZip -DestinationPath $ftExtract
        $foundFt = Get-ChildItem -LiteralPath $ftExtract -Filter "freetype.dll" -Recurse | Where-Object { $_.FullName -match 'x64|win64' } | Select-Object -First 1
        if (-not $foundFt) {
            throw "freetype.dll (x64) not found in downloaded archive."
        }
        # The archive is a generated tag snapshot, so the extracted DLL is what gets pinned.
        $ftHash = Get-Sha256 $foundFt.FullName
        if ($FreetypeSha256 -and ($ftHash -ne $FreetypeSha256.ToLowerInvariant())) {
            throw "freetype.dll SHA-256 mismatch: expected $FreetypeSha256, got $ftHash."
        }
        Copy-Item -LiteralPath $foundFt.FullName -Destination $ftDll -Force
        Add-PendingSave -SrcPath $ftDll -Name "freetype.dll"
    }
} else {
    if ($useCache) {
        $manifestEntries = Read-CacheManifest
        foreach ($sideName in @($manifestEntries.Keys | Sort-Object)) {
            if ($sideName -ne "SDL2.dll" -and $sideName -ne "freetype.dll" -and ($WithMesa -or $sideName -ne "opengl32.dll")) {
                $dstSide = Join-Path $DestDir $sideName
                if (-not (Test-Path -LiteralPath $dstSide)) {
                    if (Test-CachedDll -Name $sideName) {
                        Copy-Item -LiteralPath (Join-Path $CacheDir $sideName) -Destination $dstSide -Force
                    }
                }
            }
        }
    }
    if (-not $ftRestored -and (Test-Path -LiteralPath $ftDll)) {
        if ($FreetypeSha256 -and ((Get-Sha256 $ftDll) -eq $FreetypeSha256.ToLowerInvariant())) {
            Add-PendingSave -SrcPath $ftDll -Name "freetype.dll"
        } else {
            Write-Host "Not caching $($ftDll): contents do not match FreeType $ftVer."
        }
    }
}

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

if ($WithMesa) {
    $mesaDll = Join-Path $DestDir "opengl32.dll"
    if ($Force -or (-not (Test-Path -LiteralPath $mesaDll) -and -not (Restore-CachedDll -Name "opengl32.dll" -DestPath $mesaDll -ExpectedSha256 $MesaSha256))) {
        $mesaExt = if ($MesaZipUrl -match '\.zip$') { "zip" } else { "7z" }
        $mesaArchive = Join-Path $env:TEMP "mesa-llvmpipe-x64-$mesaVer.$mesaExt"
        $mesaExtract = Join-Path $env:TEMP "strata_mesa_$mesaVer"
        if ((Test-Path -LiteralPath $mesaArchive -PathType Leaf) -and $MesaZipSha256 -and ((Get-Sha256 $mesaArchive) -eq $MesaZipSha256.ToLowerInvariant())) {
            Write-Host "Using verified Mesa3D archive: $mesaArchive"
        } else {
            Write-Host "Downloading Mesa3D $mesaVer (llvmpipe x64)..."
            Save-Download -Uri $MesaZipUrl -OutFile $mesaArchive
            if ($MesaZipSha256) {
                $mesaArchiveHash = Get-Sha256 $mesaArchive
                if ($mesaArchiveHash -ne $MesaZipSha256.ToLowerInvariant()) {
                    throw "Mesa3D archive SHA-256 mismatch: expected $MesaZipSha256, got $mesaArchiveHash."
                }
            }
        }
        Expand-MesaArchive -ArchivePath $mesaArchive -DestinationPath $mesaExtract
        $foundMesa = Get-ChildItem -LiteralPath $mesaExtract -Filter "opengl32.dll" -Recurse | Select-Object -First 1
        if (-not $foundMesa) {
            throw "opengl32.dll not found in downloaded Mesa3D archive."
        }
        $mesaHash = Get-Sha256 $foundMesa.FullName
        if ($MesaSha256 -and ($mesaHash -ne $MesaSha256.ToLowerInvariant())) {
            throw "opengl32.dll SHA-256 mismatch: expected $MesaSha256, got $mesaHash."
        }
        Copy-Item -LiteralPath $foundMesa.FullName -Destination $mesaDll -Force
        Add-PendingSave -SrcPath $mesaDll -Name "opengl32.dll"
    } elseif (Test-Path -LiteralPath $mesaDll) {
        $existingMesaHash = Get-Sha256 $mesaDll
        if (-not $MesaSha256 -or ($existingMesaHash -eq $MesaSha256.ToLowerInvariant())) {
            Add-PendingSave -SrcPath $mesaDll -Name "opengl32.dll"
        } else {
            throw "Existing opengl32.dll SHA-256 mismatch: expected $MesaSha256, got $existingMesaHash. Remove it or re-run with -Force."
        }
    }
    $env:SDL_OPENGL_LIBRARY = $mesaDll
}

$env:PATH = $DestDir + [IO.Path]::PathSeparator + $env:PATH
$jCmd = Resolve-JuliaCmd
$jExe = $jCmd.Exe
$jExtra = $jCmd.Args
$dlCheck = @("SDL2.dll", "freetype.dll")
if ($WithMesa) { $dlCheck += $mesaDll }
& $jExe @jExtra --startup-file=no -e 'using Libdl; for f in ARGS; dlclose(dlopen(f)); end; println(:Windows_native_deps_OK)' @dlCheck
if ($LASTEXITCODE -ne 0) {
    throw "Failed to verify SDL2.dll / freetype.dll load in Julia."
}

# Verified: now record the DLLs in the cache.
if ($useCache -and $pendingSaves.Count -gt 0) {
    $entries = Read-CacheManifest
    foreach ($save in $pendingSaves) {
        $entries[$save.Name] = Save-CachedDll -SrcPath $save.Src -Name $save.Name
        Write-Host "Cached $($save.Name) -> $(Join-Path $CacheDir $save.Name)"
    }
    $manifest = Join-Path $CacheDir $manifestName
    $manifestTmp = "$manifest.tmp.$PID"
    $lines = @($entries.Keys | Sort-Object | ForEach-Object { "$($entries[$_])  $_" })
    Set-Content -LiteralPath $manifestTmp -Value $lines -Encoding Ascii
    Move-Item -LiteralPath $manifestTmp -Destination $manifest -Force
}
