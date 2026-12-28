<#
.SYNOPSIS
    One-line installer and uninstaller for Aorta on Windows x64.
.DESCRIPTION
    Downloads the latest (or specified) Aorta release from GitHub Releases,
    verifies its SHA-256 checksum against SHA256SUMS.txt, and installs,
    upgrades, or uninstalls per-user with no administrator rights / UAC prompt.
    User settings, editor state, and projects are always preserved.
.PARAMETER Version
    Install or upgrade to a specific release tag (for example v0.1.1 or 0.1.1).
.PARAMETER Portable
    Use the portable ZIP archive instead of the Inno Setup installer.
.PARAMETER AddToPath
    Add Aorta to the per-user PATH during Inno Setup installation.
.PARAMETER Quiet
    Use very silent installer/uninstaller flags and suppress tip messages.
.PARAMETER InstallDir
    Override the default installation directory.
.PARAMETER PreferPackageManager
    Try installing through winget or Scoop when available before falling back
    to the direct SHA-256-verified download. Never prompts for input.
.PARAMETER Uninstall
    Remove Aorta while preserving user data (%LOCALAPPDATA%\Aorta and any
    portable data\ folder) and projects.
.PARAMETER Force
    Reinstall even if the target version is already installed.
.EXAMPLE
    irm https://aarush.tech/Aorta/install.ps1 | iex
.EXAMPLE
    & ([scriptblock]::Create((irm https://aarush.tech/Aorta/install.ps1))) -AddToPath
.EXAMPLE
    & ([scriptblock]::Create((irm https://aarush.tech/Aorta/install.ps1))) -Portable -InstallDir "$env:USERPROFILE\Apps\Aorta"
.EXAMPLE
    & ([scriptblock]::Create((irm https://aarush.tech/Aorta/install.ps1))) -PreferPackageManager
.EXAMPLE
    & ([scriptblock]::Create((irm https://aarush.tech/Aorta/install.ps1))) -Uninstall
#>
param(
    [string]$Version = '',
    [switch]$Portable,
    [switch]$AddToPath,
    [switch]$Quiet,
    [string]$InstallDir = '',
    [switch]$PreferPackageManager,
    [switch]$Uninstall,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
$Repo = 'aarushvan/Aorta'
$ApiBase = "https://api.github.com/repos/$Repo/releases"
$InnoAppId = '{4C0D7A52-6E1B-4A95-9B2E-2F7C1D8E6A30}_is1'
$InnoUninstallKey = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\$InnoAppId"
$Headers = @{ 'User-Agent' = 'aorta-installer' }

if ($PSVersionTable.PSEdition -ne 'Core') {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
}

function Get-NormalizedVersion([string]$Value) {
    if (-not $Value) { return '' }
    return ($Value.Trim() -replace '^v', '')
}

function Test-ValidVersion([string]$Value) {
    if (-not $Value) { return $false }
    if ($Value.Contains('..')) { return $false }
    return ($Value -match '^v?[0-9][0-9A-Za-z._+-]*$')
}

function Test-HttpsUrl([string]$Url) {
    if (-not $Url) { return $false }
    if ($Url -match '\s') { return $false }
    return $Url.StartsWith('https://', [StringComparison]::OrdinalIgnoreCase)
}

function Get-FullNormalizedPath([string]$Path) {
    $trimmed = $Path.Trim()
    if ($trimmed.Length -ge 2 -and $trimmed.StartsWith('"') -and $trimmed.EndsWith('"')) {
        $trimmed = $trimmed.Substring(1, $trimmed.Length - 2).Trim()
    }
    $full = [IO.Path]::GetFullPath($trimmed)
    $root = [IO.Path]::GetPathRoot($full)
    if ($full -ne $root) {
        $full = $full.TrimEnd('\', '/')
    }
    return $full
}

function Test-SafeInstallDir([string]$Path) {
    if (-not $Path -or [string]::IsNullOrWhiteSpace($Path)) {
        throw 'InstallDir must not be empty.'
    }
    if ($Path.Contains('"')) {
        throw "InstallDir must not contain double quotes: $Path"
    }
    if ($Path -match '[\x00-\x1F]') {
        throw "InstallDir contains invalid control characters: $Path"
    }
    $full = Get-FullNormalizedPath $Path
    $root = [IO.Path]::GetPathRoot($full)
    if ([string]::Equals($full, $root.TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase) -or
        [string]::Equals($full, $root, [StringComparison]::OrdinalIgnoreCase)) {
        throw "Refusing to use drive root as InstallDir: $full"
    }
    $protected = @(
        $env:USERPROFILE,
        $env:LOCALAPPDATA,
        $env:APPDATA,
        $env:ProgramFiles,
        ${env:ProgramFiles(x86)},
        $env:SystemRoot
    ) | Where-Object { $_ } | ForEach-Object { Get-FullNormalizedPath $_ }
    foreach ($p in $protected) {
        if ([string]::Equals($full, $p, [StringComparison]::OrdinalIgnoreCase)) {
            throw "Refusing to use protected system/user directory as InstallDir: $full"
        }
    }
    return $full
}

function Get-HostArchitecture {
    try {
        return [string][System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture
    } catch {
        $arch = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
        switch ($arch.ToUpperInvariant()) {
            'AMD64' { return 'X64' }
            'ARM64' { return 'Arm64' }
            'X86'   { return 'X86' }
            default { return $arch }
        }
    }
}

function Get-ExpectedSha256([string]$AssetName, [string]$SumsPath) {
    $exactHash = $null
    $exactConflict = $false
    $baseHash = $null
    $baseConflict = $false

    foreach ($rawLine in (Get-Content -LiteralPath $SumsPath)) {
        $line = $rawLine.TrimEnd("`r")
        if ([string]::IsNullOrWhiteSpace($line) -or $line.TrimStart().StartsWith('#')) {
            continue
        }
        if ($line -match '^\s*([a-fA-F0-9]{64})\s+\*?(.+?)\s*$') {
            $hash = $Matches[1].ToUpperInvariant()
            $file = $Matches[2] -replace '^\.[\\/]', ''
            $base = [IO.Path]::GetFileName(($file -replace '/', '\'))
            if ([string]::Equals($file, $AssetName, [StringComparison]::Ordinal)) {
                if ($exactHash -and $exactHash -ne $hash) { $exactConflict = $true }
                $exactHash = $hash
            } elseif ([string]::Equals($base, $AssetName, [StringComparison]::Ordinal)) {
                if ($baseHash -and $baseHash -ne $hash) { $baseConflict = $true }
                $baseHash = $hash
            }
        }
    }

    if ($exactHash) {
        if ($exactConflict) {
            throw "Conflicting duplicate checksum entries for $AssetName in SHA256SUMS.txt; aborting."
        }
        return $exactHash
    }
    if ($baseHash) {
        if ($baseConflict) {
            throw "Conflicting duplicate checksum entries for $AssetName in SHA256SUMS.txt; aborting."
        }
        return $baseHash
    }
    throw "Could not find checksum for $AssetName in SHA256SUMS.txt."
}

function Get-InstalledInnoRecord {
    if (-not (Test-Path -LiteralPath $InnoUninstallKey)) {
        return $null
    }
    return Get-ItemProperty -LiteralPath $InnoUninstallKey -ErrorAction SilentlyContinue
}

function Split-CommandLine([string]$CommandLine) {
    $s = $CommandLine.Trim()
    if (-not $s) {
        throw 'Empty command line.'
    }
    if ($s.StartsWith('"')) {
        $endQuote = $s.IndexOf('"', 1)
        if ($endQuote -lt 0) {
            throw "Malformed quoted uninstall command: $CommandLine"
        }
        $exe = $s.Substring(1, $endQuote - 1)
        $rest = $s.Substring($endQuote + 1).Trim()
    } else {
        $space = $s.IndexOf(' ')
        if ($space -lt 0) {
            $exe = $s
            $rest = ''
        } else {
            $exe = $s.Substring(0, $space)
            $rest = $s.Substring($space + 1).Trim()
        }
    }
    return [pscustomobject]@{ FilePath = $exe; Arguments = $rest }
}

function Test-AortaRunningInDir([string]$Dir) {
    if (-not $Dir) { return $false }
    $normalizedDir = (Get-FullNormalizedPath $Dir).TrimEnd('\') + '\'
    $procs = Get-Process -Name 'Aorta' -ErrorAction SilentlyContinue
    foreach ($proc in $procs) {
        try {
            $procPath = $proc.Path
            if ($procPath -and $procPath.StartsWith($normalizedDir, [StringComparison]::OrdinalIgnoreCase)) {
                return $true
            }
        } catch {
            # Ignore processes whose path cannot be inspected.
        }
    }
    return $false
}

function Test-PathContainsDir([string]$Dir) {
    $target = (Get-FullNormalizedPath $Dir) -replace '/', '\'
    $target = $target.TrimEnd('\').ToLowerInvariant()
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    if (-not $userPath) { return $false }
    foreach ($part in ($userPath -split ';')) {
        $norm = $part.Trim().Trim('"').Trim() -replace '/', '\'
        if ($norm.Length -gt 3) { $norm = $norm.TrimEnd('\') }
        if ($norm.ToLowerInvariant() -eq $target) {
            return $true
        }
    }
    return $false
}

function Remove-DirectoryIfEmpty([string]$Dir) {
    if (-not (Test-Path -LiteralPath $Dir)) { return }
    $remaining = @(Get-ChildItem -LiteralPath $Dir -Force -ErrorAction SilentlyContinue)
    if ($remaining.Count -eq 0) {
        Remove-Item -LiteralPath $Dir -Force -ErrorAction SilentlyContinue
    }
}

function Expand-ZipSafely([string]$ZipPath, [string]$DestDir) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $fullDest = (Get-FullNormalizedPath $DestDir).TrimEnd('\') + '\'
    $archive = [System.IO.Compression.ZipFile]::OpenRead($ZipPath)
    try {
        foreach ($entry in $archive.Entries) {
            $entryName = $entry.FullName
            if (-not $entryName) { continue }
            $targetPath = [IO.Path]::GetFullPath((Join-Path $DestDir $entryName))
            if (-not $targetPath.StartsWith($fullDest, [StringComparison]::OrdinalIgnoreCase)) {
                throw "Unsafe archive entry path: $entryName"
            }
            if ($entryName.EndsWith('/') -or $entryName.EndsWith('\')) {
                if (-not (Test-Path -LiteralPath $targetPath)) {
                    New-Item -ItemType Directory -Force -Path $targetPath | Out-Null
                }
            } else {
                $parent = Split-Path -Parent $targetPath
                if ($parent -and -not (Test-Path -LiteralPath $parent)) {
                    New-Item -ItemType Directory -Force -Path $parent | Out-Null
                }
                [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $targetPath, $true)
            }
        }
    } finally {
        $archive.Dispose()
    }
}

function Remove-PortableFiles([string]$DestDir) {
    $safeDest = Test-SafeInstallDir $DestDir
    if (-not (Test-Path -LiteralPath $safeDest)) {
        return $false
    }
    $nestedDir = Join-Path $safeDest 'Aorta'
    $payloadDir = $null
    if ((Test-Path -LiteralPath (Join-Path $nestedDir 'Aorta.exe')) -and
        ((Test-Path -LiteralPath (Join-Path $nestedDir 'portable')) -or
         (Test-Path -LiteralPath (Join-Path $nestedDir 'Aorta.cmd')) -or
         (Test-Path -LiteralPath (Join-Path $safeDest '.aorta-version')))) {
        $payloadDir = $nestedDir
    } elseif ((Test-Path -LiteralPath (Join-Path $safeDest 'Aorta.exe')) -and
              ((Test-Path -LiteralPath (Join-Path $safeDest 'portable')) -or
               (Test-Path -LiteralPath (Join-Path $safeDest 'Aorta.cmd')) -or
               (Test-Path -LiteralPath (Join-Path $safeDest '.aorta-version')))) {
        $payloadDir = $safeDest
    }

    if (-not $payloadDir) {
        if (Test-Path -LiteralPath (Join-Path $safeDest '.aorta-version')) {
            Remove-Item -LiteralPath (Join-Path $safeDest '.aorta-version') -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath (Join-Path $safeDest '.aorta-sha256') -Force -ErrorAction SilentlyContinue
            Remove-DirectoryIfEmpty $safeDest
            return $true
        }
        Write-Warning "$safeDest does not look like a portable Aorta installation; leaving it untouched."
        return $false
    }

    if (Test-AortaRunningInDir $payloadDir) {
        throw "Aorta is currently running from $payloadDir; close Aorta and re-run with -Uninstall."
    }

    # Remove only known Aorta payload files; always preserve data\ and any user files.
    $knownFiles = @(
        'Aorta.exe',
        'Aorta.exe.bak',
        'Aorta.cmd',
        'Aorta.ico',
        'portable',
        'README.md',
        'CODE-OSS-NOTICES.md',
        'THIRD-PARTY-NOTICES.md',
        '.aorta-version',
        '.aorta-sha256'
    )
    $removedAny = $false
    foreach ($name in $knownFiles) {
        $candidate = Join-Path $payloadDir $name
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            Remove-Item -LiteralPath $candidate -Force
            $removedAny = $true
        }
    }
    foreach ($marker in @('.aorta-version', '.aorta-sha256')) {
        $candidate = Join-Path $safeDest $marker
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            Remove-Item -LiteralPath $candidate -Force
            $removedAny = $true
        }
    }

    if ($payloadDir -ne $safeDest) {
        Remove-DirectoryIfEmpty $payloadDir
    }
    Remove-DirectoryIfEmpty $safeDest
    return $removedAny
}

function Invoke-UninstallAorta {
    $removed = $false
    if ($Portable) {
        $dest = if ($InstallDir) { Test-SafeInstallDir $InstallDir } else { Join-Path $env:LOCALAPPDATA 'Programs\Aorta-Portable' }
        if (Remove-PortableFiles $dest) {
            Write-Host "Removed portable Aorta files from $dest." -ForegroundColor Green
            $removed = $true
        }
    } else {
        $record = Get-InstalledInnoRecord
        if ($record) {
            $loc = [string]$record.InstallLocation
            if ($loc -and (Test-AortaRunningInDir $loc)) {
                throw "Aorta is currently running from $loc; close Aorta and re-run with -Uninstall."
            }
            $cmdLine = if ($Quiet -and $record.QuietUninstallString) {
                [string]$record.QuietUninstallString
            } else {
                [string]$record.UninstallString
            }
            if (-not $cmdLine) {
                throw "Uninstall registry entry for Aorta ($InnoAppId) is missing UninstallString."
            }
            $parsed = Split-CommandLine $cmdLine
            if (-not (Test-Path -LiteralPath $parsed.FilePath -PathType Leaf)) {
                throw "Aorta uninstaller was not found at $($parsed.FilePath)."
            }
            $uninsArgs = if ($Quiet) {
                '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART'
            } elseif ($parsed.Arguments) {
                "$($parsed.Arguments) /NORESTART"
            } else {
                '/SILENT /NORESTART'
            }
            Write-Host 'Uninstalling Aorta (preserving user data and projects)...' -ForegroundColor Cyan
            $proc = Start-Process -FilePath $parsed.FilePath -ArgumentList $uninsArgs -Wait -PassThru
            if ($proc.ExitCode -ne 0) {
                throw "Uninstaller exited with code $($proc.ExitCode)."
            }
            Write-Host 'Uninstalled Aorta.' -ForegroundColor Green
            $removed = $true
        } elseif ($InstallDir) {
            $safeDir = Test-SafeInstallDir $InstallDir
            $uninsExe = Join-Path $safeDir 'unins000.exe'
            if (Test-Path -LiteralPath $uninsExe -PathType Leaf) {
                if (Test-AortaRunningInDir $safeDir) {
                    throw "Aorta is currently running from $safeDir; close Aorta and re-run with -Uninstall."
                }
                $uninsArgs = if ($Quiet) { '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART' } else { '/SILENT /NORESTART' }
                Write-Host "Uninstalling Aorta from $safeDir (preserving user data and projects)..." -ForegroundColor Cyan
                $proc = Start-Process -FilePath $uninsExe -ArgumentList $uninsArgs -Wait -PassThru
                if ($proc.ExitCode -ne 0) {
                    throw "Uninstaller exited with code $($proc.ExitCode)."
                }
                Write-Host 'Uninstalled Aorta.' -ForegroundColor Green
                $removed = $true
            } elseif (Remove-PortableFiles $safeDir) {
                Write-Host "Removed portable Aorta files from $safeDir." -ForegroundColor Green
                $removed = $true
            }
        }
    }

    if (-not $removed) {
        Write-Host 'Aorta is not installed; nothing to remove.' -ForegroundColor Yellow
        if ((Get-Command scoop -ErrorAction SilentlyContinue) -and (-not $Portable)) {
            Write-Host "If you installed via Scoop, run: scoop uninstall aorta" -ForegroundColor DarkGray
        }
        return
    }
    Write-Host "User data and settings were preserved ($env:LOCALAPPDATA\Aorta and any portable data\ folder)." -ForegroundColor Cyan
}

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

if ($Uninstall) {
    if ($PreferPackageManager) {
        throw '-PreferPackageManager cannot be combined with -Uninstall.'
    }
    if ($Force) {
        throw '-Force cannot be combined with -Uninstall.'
    }
    if ($Version) {
        throw '-Version cannot be combined with -Uninstall.'
    }
    if ($AddToPath) {
        throw '-AddToPath cannot be combined with -Uninstall.'
    }
    Invoke-UninstallAorta
    return
}

# Aorta.iss allows x64 only (ArchitecturesAllowed=x64compatible and not arm64).
# Is64BitOperatingSystem is true on ARM64 too, so check the actual OS architecture.
$osArchitecture = Get-HostArchitecture
if ($osArchitecture -ne 'X64') {
    if ($osArchitecture -eq 'Arm64') {
        throw "Aorta ships Windows x64 builds only; Windows on ARM64 is not supported (detected OS architecture: $osArchitecture). Use an x64 Windows 10+ PC or build from source."
    }
    throw "Aorta ships Windows x64 builds only (detected OS architecture: $osArchitecture)."
}

$Version = $Version.Trim()
if ($Version -and -not (Test-ValidVersion $Version)) {
    throw "Invalid -Version value: '$Version' (expected e.g. v0.1.1 or 0.1.1)."
}

$safeInstallDir = ''
if ($InstallDir) {
    $safeInstallDir = Test-SafeInstallDir $InstallDir
}

# Optional package-manager-first path. The default `irm ... | iex` flow never
# prompts on stdin; this only runs when -PreferPackageManager is requested.
$installedByPackageManager = $false
$hasDirectOptions = [bool]$Version -or [bool]$Portable -or [bool]$AddToPath -or [bool]$safeInstallDir -or [bool]$Force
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

if ($installedByPackageManager) {
    return
}

$requestedTag = ''
$releaseUrl = if ($Version) {
    $requestedTag = "v$(Get-NormalizedVersion $Version)"
    "$ApiBase/tags/$requestedTag"
} else {
    "$ApiBase/latest"
}

Write-Host "Fetching release metadata from $Repo..." -ForegroundColor Cyan
try {
    $release = Invoke-RestMethod -Uri $releaseUrl -Headers $Headers -ErrorAction Stop
} catch {
    $detail = $_.Exception.Message
    if (-not $Version) {
        throw "Could not find a published latest release for $Repo (GET $releaseUrl failed: $detail). Specify an explicit tag with -Version <tag>, for example -Version v0.1.1 (or -Version 0.1.1)."
    }
    throw "Could not fetch release metadata for '$requestedTag' from $Repo (GET $releaseUrl failed: $detail). Check that the tag exists and that you have network access."
}
if (-not $release -or -not $release.tag_name) {
    if (-not $Version) {
        throw "Release metadata from $Repo did not identify a latest release. Specify one with -Version <tag>, for example -Version v0.1.1 (or -Version 0.1.1)."
    }
    throw "Release metadata for '$requestedTag' did not include a tag name."
}

$tagName = [string]$release.tag_name
if (-not (Test-ValidVersion $tagName)) {
    throw "Release metadata returned an invalid tag name: '$tagName'."
}
$targetVersion = Get-NormalizedVersion $tagName
if ($requestedTag -and ("v$targetVersion" -ne $requestedTag)) {
    throw "Returned release tag '$tagName' does not match requested tag '$requestedTag'."
}

$assets = @($release.assets)
$sumsAsset = $assets | Where-Object { $_.name -eq 'SHA256SUMS.txt' } | Select-Object -First 1
if (-not $sumsAsset) {
    throw "Release $tagName does not include SHA256SUMS.txt; aborting."
}

$escapedVersion = [regex]::Escape($targetVersion)
$pattern = if ($Portable) {
    "^Aorta-$escapedVersion-windows-x64\.zip$"
} else {
    "^Aorta-Setup-$escapedVersion-x64\.exe$"
}
$targetAsset = $assets | Where-Object { $_.name -match $pattern } | Select-Object -First 1
if (-not $targetAsset) {
    throw "Release $tagName does not contain a matching x64 asset ($pattern)."
}
if (-not (Test-HttpsUrl ([string]$sumsAsset.browser_download_url))) {
    throw "Refusing non-HTTPS SHA256SUMS.txt URL: $($sumsAsset.browser_download_url)"
}
if (-not (Test-HttpsUrl ([string]$targetAsset.browser_download_url))) {
    throw "Refusing non-HTTPS asset download URL: $($targetAsset.browser_download_url)"
}

# Idempotent same-version check before downloading the binary payload.
if ($Portable) {
    $dest = if ($safeInstallDir) { $safeInstallDir } else { Join-Path $env:LOCALAPPDATA 'Programs\Aorta-Portable' }
    $versionFile = Join-Path $dest '.aorta-version'
    $installedVer = if (Test-Path -LiteralPath $versionFile -PathType Leaf) {
        Get-NormalizedVersion (Get-Content -LiteralPath $versionFile -TotalCount 1 -ErrorAction SilentlyContinue)
    } else { '' }
    $nestedExe = Join-Path (Join-Path $dest 'Aorta') 'Aorta.exe'
    $rootExe = Join-Path $dest 'Aorta.exe'
    $existingExe = if (Test-Path -LiteralPath $nestedExe -PathType Leaf) { $nestedExe } elseif (Test-Path -LiteralPath $rootExe -PathType Leaf) { $rootExe } else { '' }
    if (-not $Force -and $installedVer -eq $targetVersion -and $existingExe) {
        Write-Host "Aorta $targetVersion is already installed at $existingExe." -ForegroundColor Green
        return
    }
    if ($installedVer -and $installedVer -ne $targetVersion) {
        Write-Host "Updating portable Aorta from $installedVer to $targetVersion (data\ folder will be preserved)..." -ForegroundColor Cyan
    }
} else {
    $record = Get-InstalledInnoRecord
    $installedVer = if ($record -and $record.DisplayVersion) { Get-NormalizedVersion ([string]$record.DisplayVersion) } else { '' }
    $installedDir = if ($record -and $record.InstallLocation) { [string]$record.InstallLocation } else { '' }
    $expectedDir = if ($safeInstallDir) { $safeInstallDir } elseif ($installedDir) { $installedDir } else { Join-Path $env:LOCALAPPDATA 'Programs\Aorta' }
    $existingExe = Join-Path $expectedDir 'Aorta.exe'
    $needsPath = [bool]$AddToPath -and -not (Test-PathContainsDir $expectedDir)
    if (-not $Force -and -not $needsPath -and $installedVer -eq $targetVersion -and (Test-Path -LiteralPath $existingExe -PathType Leaf)) {
        Write-Host "Aorta $targetVersion is already installed at $existingExe." -ForegroundColor Green
        return
    }
    if ($installedVer -and $installedVer -ne $targetVersion) {
        Write-Host "Updating Aorta from $installedVer to $targetVersion (user data will be preserved)..." -ForegroundColor Cyan
    } elseif ($Force -and (Test-Path -LiteralPath $existingExe -PathType Leaf)) {
        Write-Host "Reinstalling Aorta $targetVersion (-Force; user data will be preserved)..." -ForegroundColor Cyan
    }
}

$tmp = Join-Path ([IO.Path]::GetTempPath()) ("aorta-install-" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $tmp | Out-Null

try {
    $sumsPath = Join-Path $tmp 'SHA256SUMS.txt'
    $filePath = Join-Path $tmp ([string]$targetAsset.name)

    Write-Host "Fetching SHA256SUMS.txt ($tagName)..." -ForegroundColor Cyan
    Invoke-WebRequest -Uri $sumsAsset.browser_download_url -OutFile $sumsPath -Headers $Headers -UseBasicParsing
    $expected = Get-ExpectedSha256 ([string]$targetAsset.name) $sumsPath

    Write-Host "Downloading $($targetAsset.name) ($tagName)..." -ForegroundColor Cyan
    Invoke-WebRequest -Uri $targetAsset.browser_download_url -OutFile $filePath -Headers $Headers -UseBasicParsing

    $actual = (Get-FileHash -LiteralPath $filePath -Algorithm SHA256).Hash.ToUpperInvariant()
    if ($actual -ne $expected) {
        throw "SHA-256 mismatch for $($targetAsset.name)! Expected $expected, got $actual."
    }
    Write-Host "SHA-256 verified: $actual" -ForegroundColor Green

    if ($Portable) {
        $dest = if ($safeInstallDir) { $safeInstallDir } else { Join-Path $env:LOCALAPPDATA 'Programs\Aorta-Portable' }
        $stage = Join-Path $tmp 'stage'
        New-Item -ItemType Directory -Force -Path $stage | Out-Null
        Expand-ZipSafely $filePath $stage

        $nestedStageExe = Join-Path (Join-Path $stage 'Aorta') 'Aorta.exe'
        $rootStageExe = Join-Path $stage 'Aorta.exe'
        if (Test-Path -LiteralPath $nestedStageExe -PathType Leaf) {
            $stagePayload = Join-Path $stage 'Aorta'
            $targetPayload = Join-Path $dest 'Aorta'
        } elseif (Test-Path -LiteralPath $rootStageExe -PathType Leaf) {
            $stagePayload = $stage
            $targetPayload = $dest
        } else {
            throw "Portable archive $($targetAsset.name) is missing Aorta.exe."
        }

        if ((Test-Path -LiteralPath $targetPayload) -and (Test-AortaRunningInDir $targetPayload)) {
            throw "Aorta is currently running from $targetPayload; close Aorta and re-run to upgrade."
        }

        New-Item -ItemType Directory -Force -Path $dest | Out-Null
        New-Item -ItemType Directory -Force -Path $targetPayload | Out-Null

        # Stage upgrade while preserving any existing user data\ folder.
        $targetExe = Join-Path $targetPayload 'Aorta.exe'
        $backupExe = Join-Path $targetPayload 'Aorta.exe.bak'
        if (Test-Path -LiteralPath $backupExe -PathType Leaf) {
            Remove-Item -LiteralPath $backupExe -Force
        }
        $hadExistingExe = Test-Path -LiteralPath $targetExe -PathType Leaf
        if ($hadExistingExe) {
            Copy-Item -LiteralPath $targetExe -Destination $backupExe -Force
        }
        try {
            foreach ($item in (Get-ChildItem -LiteralPath $stagePayload -Force)) {
                if ([string]::Equals($item.Name, 'data', [StringComparison]::OrdinalIgnoreCase)) {
                    $existingData = Join-Path $targetPayload 'data'
                    if (Test-Path -LiteralPath $existingData) {
                        continue
                    }
                }
                Copy-Item -LiteralPath $item.FullName -Destination $targetPayload -Recurse -Force
            }
            if ($hadExistingExe -and (Test-Path -LiteralPath $backupExe -PathType Leaf)) {
                Remove-Item -LiteralPath $backupExe -Force
            }
        } catch {
            if ($hadExistingExe -and (Test-Path -LiteralPath $backupExe -PathType Leaf)) {
                Move-Item -LiteralPath $backupExe -Destination $targetExe -Force -ErrorAction SilentlyContinue
            }
            throw
        }

        [IO.File]::WriteAllText((Join-Path $dest '.aorta-version'), "$targetVersion`r`n", (New-Object System.Text.UTF8Encoding($false)))
        [IO.File]::WriteAllText((Join-Path $dest '.aorta-sha256'), "$actual`r`n", (New-Object System.Text.UTF8Encoding($false)))
        $exe = Join-Path $targetPayload 'Aorta.exe'
        Write-Host "Installed portable Aorta $targetVersion to $dest (user data preserved)." -ForegroundColor Green
        Write-Host "Launch: $exe (portable launcher Aorta.cmd keeps data in data\ beside Aorta.exe)"
    } else {
        $sig = Get-AuthenticodeSignature -FilePath $filePath -ErrorAction SilentlyContinue
        if ($sig -and $sig.Status -ne 'Valid') {
            Write-Host "Note: $($targetAsset.name) is not Authenticode-signed (status: $($sig.Status)). Windows SmartScreen may warn on first launch." -ForegroundColor Yellow
        }

        $checkDir = if ($safeInstallDir) {
            $safeInstallDir
        } elseif ($record -and $record.InstallLocation) {
            [string]$record.InstallLocation
        } else {
            Join-Path $env:LOCALAPPDATA 'Programs\Aorta'
        }
        if ((Test-Path -LiteralPath $checkDir) -and (Test-AortaRunningInDir $checkDir)) {
            throw "Aorta is currently running from $checkDir; close Aorta and re-run to install/upgrade."
        }

        $argsList = [System.Collections.Generic.List[string]]::new()
        $argsList.Add($(if ($Quiet) { '/VERYSILENT' } else { '/SILENT' }))
        $argsList.Add('/NORESTART')
        if ($Quiet) { $argsList.Add('/SUPPRESSMSGBOXES') }
        if ($AddToPath) { $argsList.Add('/MERGETASKS=addtopath') }
        if ($safeInstallDir) {
            $innoDir = $safeInstallDir.TrimEnd('\')
            if ($innoDir -match '^[A-Za-z]:$') { $innoDir += '\' }
            # Inno Setup needs /DIR="path" quotes for paths containing spaces.
            $argsList.Add("/DIR=`"$innoDir`"")
        }

        Write-Host "Installing Aorta $targetVersion (per-user, no UAC; user data will be preserved)..." -ForegroundColor Cyan
        $proc = Start-Process -FilePath $filePath -ArgumentList $argsList.ToArray() -Wait -PassThru
        if ($proc.ExitCode -ne 0) {
            throw "Installer exited with code $($proc.ExitCode)."
        }

        $updatedRecord = Get-InstalledInnoRecord
        $installedExe = if ($updatedRecord -and $updatedRecord.InstallLocation) {
            Join-Path ([string]$updatedRecord.InstallLocation) 'Aorta.exe'
        } elseif ($safeInstallDir) {
            Join-Path $safeInstallDir 'Aorta.exe'
        } else {
            Join-Path $env:LOCALAPPDATA 'Programs\Aorta\Aorta.exe'
        }
        Write-Host "Installed Aorta $targetVersion to $installedExe" -ForegroundColor Green
        if ($AddToPath) {
            Write-Host "Added to your user PATH. Restart your terminal to run 'Aorta .'"
        }
    }
} finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
