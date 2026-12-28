<#
.SYNOPSIS
    One-line installer for Aorta on Windows x64.
.DESCRIPTION
    Downloads the latest (or specified) Aorta release from GitHub Releases,
    verifies its SHA-256 checksum against SHA256SUMS.txt, and installs per-user
    with no administrator rights / UAC prompt.
.PARAMETER PreferPackageManager
    Try installing through winget or Scoop when available before falling back
    to the direct SHA-256-verified download. Never prompts for input.
.EXAMPLE
    irm https://aarush.tech/Aorta/install.ps1 | iex
.EXAMPLE
    & ([scriptblock]::Create((irm https://aarush.tech/Aorta/install.ps1))) -AddToPath
.EXAMPLE
    & ([scriptblock]::Create((irm https://aarush.tech/Aorta/install.ps1))) -Portable -InstallDir "$env:USERPROFILE\Apps\Aorta"
.EXAMPLE
    & ([scriptblock]::Create((irm https://aarush.tech/Aorta/install.ps1))) -PreferPackageManager
#>
param(
    [string]$Version = '',
    [switch]$Portable,
    [switch]$AddToPath,
    [switch]$Quiet,
    [string]$InstallDir = '',
    [switch]$PreferPackageManager
)

$ErrorActionPreference = 'Stop'
$Repo = 'aarushvan/Aorta'
$ApiBase = "https://api.github.com/repos/$Repo/releases"

# Aorta.iss allows x64 only (ArchitecturesAllowed=x64compatible and not arm64).
# Is64BitOperatingSystem is true on ARM64 too, so check the actual OS architecture.
$osArchitecture = [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture
if (-not ($osArchitecture -eq 'X64')) {
    if ($osArchitecture -eq 'Arm64') {
        throw "Aorta ships Windows x64 builds only; Windows on ARM64 is not supported (detected OS architecture: $osArchitecture). Use an x64 Windows 10+ PC or build from source."
    }
    throw "Aorta ships Windows x64 builds only (detected OS architecture: $osArchitecture)."
}

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$Headers = @{ 'User-Agent' = 'aorta-installer' }

function Get-AvailablePackageManagers {
    $found = @()
    if (Get-Command winget -ErrorAction SilentlyContinue) { $found += 'winget' }
    if (Get-Command scoop -ErrorAction SilentlyContinue) { $found += 'scoop' }
    return $found
}

function Invoke-PackageManagerInstall {
    $winget = Get-Command winget -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($winget) {
        Write-Host 'Trying package-manager install via winget (aarushvan.Aorta)...' -ForegroundColor Cyan
        $wingetArgs = @(
            'install', '--id', 'aarushvan.Aorta', '--exact', '--source', 'winget',
            '--accept-source-agreements', '--accept-package-agreements', '--silent'
        )
        try {
            $global:LASTEXITCODE = 0
            & winget @wingetArgs | Out-Host
            if ($global:LASTEXITCODE -eq 0) {
                Write-Host "Installed Aorta via winget ($($winget.Source))." -ForegroundColor Green
                return $true
            }
            Write-Warning "winget install failed (exit code $global:LASTEXITCODE)."
        } catch {
            Write-Warning "winget install failed: $($_.Exception.Message)"
        }
    }

    $scoop = Get-Command scoop -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($scoop) {
        Write-Host 'Trying package-manager install via Scoop (aorta/aorta)...' -ForegroundColor Cyan
        try {
            $bucketList = (& scoop bucket list 2>$null | Out-String)
            if ($bucketList -notmatch '(?m)^\s*aorta\b') {
                $global:LASTEXITCODE = 0
                & scoop bucket add aorta https://github.com/aarushvan/scoop-bucket | Out-Host
                if ($global:LASTEXITCODE -ne 0) {
                    Write-Warning "Could not add the aorta Scoop bucket (exit code $global:LASTEXITCODE); trying install anyway."
                }
            }
            $global:LASTEXITCODE = 0
            & scoop install aorta/aorta | Out-Host
            if ($global:LASTEXITCODE -eq 0) {
                Write-Host "Installed Aorta via Scoop ($($scoop.Source))." -ForegroundColor Green
                return $true
            }
            Write-Warning "Scoop install failed (exit code $global:LASTEXITCODE)."
        } catch {
            Write-Warning "Scoop install failed: $($_.Exception.Message)"
        }
    }

    return $false
}

# Optional package-manager-first path. The default `irm ... | iex` flow never
# prompts on stdin; this only runs when -PreferPackageManager is requested.
$installedByPackageManager = $false
$hasDirectOptions = [bool]$Version -or [bool]$Portable -or [bool]$AddToPath -or [bool]$InstallDir
if ($PreferPackageManager) {
    if ($hasDirectOptions) {
        Write-Host 'Note: -PreferPackageManager only applies to the default install; using the direct SHA-256-verified download for the requested options.' -ForegroundColor Yellow
    } else {
        $installedByPackageManager = Invoke-PackageManagerInstall
        if (-not $installedByPackageManager) {
            Write-Warning 'No usable package-manager install was available; falling back to the direct SHA-256-verified download.'
        }
    }
} elseif (-not $Quiet) {
    $availableManagers = @(Get-AvailablePackageManagers)
    if ($availableManagers.Count -gt 0) {
        Write-Host "Tip: $($availableManagers -join ' / ') is available. Re-run with -PreferPackageManager to use it, or continue with the direct SHA-256-verified download." -ForegroundColor DarkGray
    }
}

if (-not $installedByPackageManager) {
    $tag = ''
    $Version = $Version.Trim()
    $releaseUrl = if ($Version) {
        $tag = if ($Version.StartsWith('v')) { $Version } else { "v$Version" }
        "$ApiBase/tags/$tag"
    } else {
        "$ApiBase/latest"
    }

    Write-Host "Fetching release metadata from $Repo..." -ForegroundColor Cyan
    try {
        $release = Invoke-RestMethod -Uri $releaseUrl -Headers $Headers -ErrorAction Stop
    } catch {
        $detail = $_.Exception.Message
        if (-not $Version) {
            throw "Could not find a published latest release for $Repo (GET $releaseUrl failed: $detail). Specify an explicit tag with -Version <tag>, for example -Version v0.1.0 (or -Version 0.1.0)."
        }
        throw "Could not fetch release metadata for '$tag' from $Repo (GET $releaseUrl failed: $detail). Check that the tag exists and that you have network access."
    }
    if (-not $release -or -not $release.tag_name) {
        if (-not $Version) {
            throw "Release metadata from $Repo did not identify a latest release. Specify one with -Version <tag>, for example -Version v0.1.0 (or -Version 0.1.0)."
        }
        throw "Release metadata for '$tag' did not include a tag name."
    }

    $tagName = $release.tag_name
    $assets = @($release.assets)

    $sumsAsset = $assets | Where-Object { $_.name -eq 'SHA256SUMS.txt' } | Select-Object -First 1
    if (-not $sumsAsset) {
        throw "Release $tagName does not include SHA256SUMS.txt; aborting."
    }

    $pattern = if ($Portable) { '^Aorta-.*-windows-x64\.zip$' } else { '^Aorta-Setup-.*-x64\.exe$' }
    $targetAsset = $assets | Where-Object { $_.name -match $pattern } | Select-Object -First 1
    if (-not $targetAsset) {
        throw "Release $tagName does not contain a matching asset ($pattern)."
    }
    if (-not ([string]$sumsAsset.browser_download_url).StartsWith('https://', [StringComparison]::OrdinalIgnoreCase)) {
        throw "Refusing non-HTTPS SHA256SUMS.txt URL: $($sumsAsset.browser_download_url)"
    }
    if (-not ([string]$targetAsset.browser_download_url).StartsWith('https://', [StringComparison]::OrdinalIgnoreCase)) {
        throw "Refusing non-HTTPS asset download URL: $($targetAsset.browser_download_url)"
    }

    $tmp = Join-Path ([IO.Path]::GetTempPath()) ("aorta-install-" + [Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Force -Path $tmp | Out-Null

    try {
        $sumsPath = Join-Path $tmp 'SHA256SUMS.txt'
        $filePath = Join-Path $tmp $targetAsset.name

        Write-Host "Downloading $($targetAsset.name) ($tagName)..." -ForegroundColor Cyan
        Invoke-WebRequest -Uri $sumsAsset.browser_download_url -OutFile $sumsPath -Headers $Headers -UseBasicParsing
        Invoke-WebRequest -Uri $targetAsset.browser_download_url -OutFile $filePath -Headers $Headers -UseBasicParsing

        $expected = $null
        foreach ($line in (Get-Content -LiteralPath $sumsPath)) {
            if ($line -match '^\s*([a-fA-F0-9]{64})\s+\*?(?:.+[/\\])?(.+?)\s*$') {
                if ($Matches[2] -eq $targetAsset.name) {
                    $expected = $Matches[1].ToUpperInvariant()
                    break
                }
            }
        }
        if (-not $expected) {
            throw "Could not find checksum for $($targetAsset.name) in SHA256SUMS.txt."
        }

        $actual = (Get-FileHash -LiteralPath $filePath -Algorithm SHA256).Hash.ToUpperInvariant()
        if ($actual -ne $expected) {
            throw "SHA-256 mismatch for $($targetAsset.name)! Expected $expected, got $actual."
        }
        Write-Host "SHA-256 verified: $actual" -ForegroundColor Green

        if ($Portable) {
            $dest = if ($InstallDir) { $InstallDir } else { Join-Path $env:LOCALAPPDATA 'Programs\Aorta-Portable' }
            New-Item -ItemType Directory -Force -Path $dest | Out-Null
            Expand-Archive -LiteralPath $filePath -DestinationPath $dest -Force
            $exe = Join-Path $dest 'Aorta\Aorta.exe'
            if (-not (Test-Path -LiteralPath $exe)) { $exe = Join-Path $dest 'Aorta.exe' }
            Write-Host "Extracted portable Aorta $tagName to $dest" -ForegroundColor Green
            Write-Host "Launch: $exe (portable data auto-detected via sibling 'portable' marker or 'data\' folder)"
        } else {
            $argsList = [System.Collections.Generic.List[string]]::new()
            $argsList.Add($(if ($Quiet) { '/VERYSILENT' } else { '/SILENT' }))
            $argsList.Add('/NORESTART')
            if ($Quiet) { $argsList.Add('/SUPPRESSMSGBOXES') }
            if ($AddToPath) { $argsList.Add('/MERGETASKS=addtopath') }
            $innoDir = ''
            if ($InstallDir) {
                $innoDir = $InstallDir.Trim()
                if ($innoDir.Contains('"')) {
                    throw "InstallDir must not contain double quotes: $InstallDir"
                }
                $innoDir = $innoDir.TrimEnd('\')
                if ($innoDir -match '^[A-Za-z]:$') { $innoDir += '\' }
                # Inno Setup needs /DIR="path" quotes for paths containing spaces.
                $argsList.Add("/DIR=`"$innoDir`"")
            }

            Write-Host "Installing Aorta $tagName (per-user, no UAC)..." -ForegroundColor Cyan
            $proc = Start-Process -FilePath $filePath -ArgumentList $argsList.ToArray() -Wait -PassThru
            if ($proc.ExitCode -ne 0) {
                throw "Installer exited with code $($proc.ExitCode)."
            }
            $installedExe = if ($innoDir) { Join-Path $innoDir 'Aorta.exe' } else { Join-Path $env:LOCALAPPDATA 'Programs\Aorta\Aorta.exe' }
            Write-Host "Installed Aorta $tagName to $installedExe" -ForegroundColor Green
            if ($AddToPath) {
                Write-Host "Added to your user PATH. Restart your terminal to run 'Aorta .'"
            }
        }
    } finally {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}
