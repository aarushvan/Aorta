<#
.SYNOPSIS
    Updates Aorta version strings (and optional release SHA-256 hashes) across
    packaging manifests and scripts from one place.

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File tools\Set-Version.ps1 -Version 0.1.2-byte -NumericVersion 0.1.2.0 -DryRun

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File tools\Set-Version.ps1 -Version 0.1.2 -NumericVersion 0.1.2.0 `
        -WinZipSha256 <64-hex> -WinSetupSha256 <64-hex> -MacDmgSha256 <64-hex>
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidatePattern('^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.\-]+)?$')]
    [string]$Version,

    [ValidatePattern('^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$')]
    [string]$NumericVersion,

    [ValidatePattern('^$|^[0-9a-fA-F]{64}$')]
    [string]$WinZipSha256 = '',

    [ValidatePattern('^$|^[0-9a-fA-F]{64}$')]
    [string]$WinSetupSha256 = '',

    [ValidatePattern('^$|^[0-9a-fA-F]{64}$')]
    [string]$MacDmgSha256 = '',

    [switch]$UpdateReadmeLinks,
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

if (-not $NumericVersion) {
    $core = ($Version -split '-', 2)[0]
    $NumericVersion = "$core.0"
}

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

function Update-TextFile {
    param(
        [string]$RelPath,
        [scriptblock]$Transform
    )
    $full = Join-Path $repoRoot $RelPath
    if (-not (Test-Path -LiteralPath $full)) {
        Write-Host "  skip (missing): $RelPath"
        return
    }
    $orig = [IO.File]::ReadAllText($full, $utf8NoBom)
    $next = & $Transform $orig
    if ($next -eq $orig) {
        Write-Host "  unchanged:      $RelPath"
        return
    }
    if ($DryRun) {
        Write-Host "  would update:   $RelPath"
    } else {
        [IO.File]::WriteAllText($full, $next, $utf8NoBom)
        Write-Host "  updated:        $RelPath"
    }
}

Write-Host "Setting Aorta version to $Version (numeric $NumericVersion)$(if ($DryRun) { ' [DRY RUN]' })"

# 1. windows/Build-Release.ps1
Update-TextFile 'windows/Build-Release.ps1' {
    param($t)
    $t = [regex]::Replace($t, "(\[string\]\`$Version\s*=\s*')[^']+(')", "`${1}$Version`${2}")
    $t = [regex]::Replace($t, "(\[string\]\`$NumericVersion\s*=\s*')[^']+(')", "`${1}$NumericVersion`${2}")
    $t
}

# 2. windows/Aorta.iss
Update-TextFile 'windows/Aorta.iss' {
    param($t)
    $t = [regex]::Replace($t, '(#define AppVersion ")[^"]+(")', "`${1}$Version`${2}")
    $t = [regex]::Replace($t, '(#define AppNumericVersion ")[^"]+(")', "`${1}$NumericVersion`${2}")
    $t
}

# 3. windows/scoop/aorta.json
Update-TextFile 'windows/scoop/aorta.json' {
    param($t)
    $t = [regex]::Replace($t, '("version":\s*")[^"]+(")', "`${1}$Version`${2}")
    # Match only the pinned download URL (a literal digit-led version); leave the
    # autoupdate template `.../v$version/Aorta-$version-windows-x64.zip` untouched.
    $t = [regex]::Replace($t, 'releases/download/v[0-9][^/]*/Aorta-[0-9][^/]*-windows-x64\.zip', "releases/download/v$Version/Aorta-$Version-windows-x64.zip")
    if ($WinZipSha256) {
        $lower = $WinZipSha256.ToLowerInvariant()
        $t = [regex]::Replace($t, '("hash":\s*")(?:[0-9a-fA-F]{64}|__AORTA_WIN_ZIP_SHA256__)(")', "`${1}$lower`${2}")
    }
    $t
}

# 4. windows/winget/aarushvan.Aorta.{yaml,installer.yaml,locale.en-US.yaml}
Update-TextFile 'windows/winget/aarushvan.Aorta.yaml' {
    param($t)
    [regex]::Replace($t, '(?m)^(PackageVersion:\s*)\S+', "`${1}$Version")
}

Update-TextFile 'windows/winget/aarushvan.Aorta.locale.en-US.yaml' {
    param($t)
    [regex]::Replace($t, '(?m)^(PackageVersion:\s*)\S+', "`${1}$Version")
}

Update-TextFile 'windows/winget/aarushvan.Aorta.installer.yaml' {
    param($t)
    $t = [regex]::Replace($t, '(?m)^(PackageVersion:\s*)\S+', "`${1}$Version")
    $t = [regex]::Replace($t, 'releases/download/v[^/\s]+/Aorta-Setup-[^/\s]+-x64\.exe', "releases/download/v$Version/Aorta-Setup-$Version-x64.exe")
    if ($WinSetupSha256) {
        $upper = $WinSetupSha256.ToUpperInvariant()
        $t = [regex]::Replace($t, '(?m)^(\s*InstallerSha256:\s*)(?:[0-9a-fA-F]{64}|__AORTA_WIN_SETUP_SHA256__)', "`${1}$upper")
    }
    $t
}

# 5. mac/homebrew/aorta.rb
Update-TextFile 'mac/homebrew/aorta.rb' {
    param($t)
    $t = [regex]::Replace($t, '(?m)^(\s*version\s+")[^"]+(")', "`${1}$Version`${2}")
    if ($MacDmgSha256) {
        $lower = $MacDmgSha256.ToLowerInvariant()
        $t = [regex]::Replace($t, '(?m)^(\s*sha256\s+")(?:[0-9a-fA-F]{64}|__AORTA_MAC_DMG_SHA256__)(")', "`${1}$lower`${2}")
    }
    $t
}

# 6. package.blood, mac/Info.plist, and CLI version constant (keep them all in step)
Update-TextFile 'package.blood' {
    param($t)
    [regex]::Replace($t, '(?m)^(\s*version:\s*")[^"]+(")', "`${1}$Version`${2}")
}

Update-TextFile 'mac/Info.plist' {
    param($t)
    [regex]::Replace($t, '(<key>CFBundleShortVersionString</key>\s*<string>)[^<]+(</string>)', "`${1}$Version`${2}")
}

Update-TextFile 'mods/cli/cli.blood' {
    param($t)
    [regex]::Replace($t, '(?m)^(pub const VERSION: str = ")[^"]+(")', "`${1}$Version`${2}")
}

Update-TextFile 'mods/cli/cli_tests.blood' {
    param($t)
    $t = [regex]::Replace($t, '(?m)(assert VERSION == ")[^"]+(")', "`${1}$Version`${2}")
    $t = [regex]::Replace($t, '(?m)(assert version_text\(\) == "Aorta )[^\\]+(\\n")', "`${1}$Version`${2}")
    $t = [regex]::Replace($t, '(?m)(assert h\.starts_with\("Aorta )[^\\]+(\\n\\nUsage: Aorta")', "`${1}$Version`${2}")
    $t
}

Update-TextFile 'app/cli_launch_tests.blood' {
    param($t)
    $t = [regex]::Replace($t, '(?m)(assert vout == "Aorta )[^\\]+(\\n")', "`${1}$Version`${2}")
    $t = [regex]::Replace($t, '(?m)(assert hout\.starts_with\("Aorta )[^\\]+(\\n")', "`${1}$Version`${2}")
    $t
}

# 7. Optional README manual download links
if ($UpdateReadmeLinks) {
    Update-TextFile 'README.md' {
        param($t)
        $t = [regex]::Replace($t, 'releases/download/v[^/]+/Aorta-Setup-[^/]+-x64\.exe', "releases/download/v$Version/Aorta-Setup-$Version-x64.exe")
        $t = [regex]::Replace($t, 'Aorta-Setup-[0-9A-Za-z.\-]+-x64\.exe', "Aorta-Setup-$Version-x64.exe")
        $t = [regex]::Replace($t, 'releases/download/v[^/]+/Aorta-[^/]+-windows-x64\.zip', "releases/download/v$Version/Aorta-$Version-windows-x64.zip")
        $t = [regex]::Replace($t, 'Aorta-[0-9A-Za-z.\-]+-windows-x64\.zip', "Aorta-$Version-windows-x64.zip")
        $t = [regex]::Replace($t, 'releases/download/v[^/]+/Aorta-[^/]+-macos-arm64\.dmg', "releases/download/v$Version/Aorta-$Version-macos-arm64.dmg")
        $t = [regex]::Replace($t, 'Aorta-[0-9A-Za-z.\-]+-macos-arm64\.dmg', "Aorta-$Version-macos-arm64.dmg")
        $t = [regex]::Replace($t, '<sub>v[0-9A-Za-z.\-]+ preview on Releases', "<sub>v$Version preview on Releases")
        $t
    }
}

Write-Host 'Done. Review git diff before committing and sync homebrew-tap / scoop-bucket after publishing the GitHub Release.'
