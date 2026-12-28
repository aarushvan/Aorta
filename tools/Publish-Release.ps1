#requires -Version 5.1
<#
Publish-Release.ps1 - gather, verify, list, and (optionally) publish Aorta release artifacts.

By default this script is a DRY RUN: it gathers the Windows and macOS artifacts from dist\,
validates each one against its build checksum, prints a Markdown asset table, and stages the
release-level SHA256SUMS.txt and generated notes under the gitignored
.blood\release-publish\<tag>\ folder. It makes no network calls and touches no tracked files.

Artifacts gathered from -DistDir (default: <repo>\dist):
    installer/Aorta-Setup-<version>-x64.exe                 -> Aorta-Setup-<version>-x64.exe
    Aorta-<version>-windows-x64.zip                         -> Aorta-<version>-windows-x64.zip
    windows-x64/Aorta.exe                                   -> Aorta.exe
    macos-arm64/Aorta-<version>-macos-arm64.dmg (optional)  -> Aorta-<version>-macos-arm64.dmg
A release-level SHA256SUMS.txt covering the uploaded assets is generated in the staging folder
(<repo>/.blood/release-publish/<tag>/) and uploaded with them.

Checksums: every artifact must match its build's SHA256SUMS.txt (dist\SHA256SUMS.txt for the
Windows files, dist\macos-arm64\SHA256SUMS.txt for the DMG), and every entry in each consulted
checksum file is verified too. Windows artifacts are gathered only when
dist\windows-x64\build-info.txt records signed=true (written by windows\Build-Release.ps1 when
AORTA_SIGN_THUMBPRINT is set). Unsigned Windows builds and builds without build-info.txt are
excluded with a loud warning and never uploaded unless the explicit -AllowUnsignedWindows
override is passed. A macOS DMG is gathered only when dist\macos-arm64\build-info.txt records
release_kind=public and notarized=true (written by mac/build-dmg.sh). Ad-hoc / unsigned builds
and DMGs without build-info.txt are excluded with a loud warning and never uploaded.
Nothing is uploaded when any check fails.

Publishing (-Publish):
  * Requires the GitHub CLI (gh) on PATH and authenticated (gh auth login or GH_TOKEN).
  * New tag: creates a DRAFT release by default (use -NoDraft to publish immediately).
    Without -Target the tag is created at the current HEAD commit, or verified with
    --verify-tag when the tag already exists on origin.
  * Existing release: uploads only assets that are missing. An existing asset with a different
    SHA-256 is never overwritten unless -ReplaceAssets is passed, which deletes and re-uploads
    the conflicting assets. Assets whose remote digest already matches are left untouched.
  * A draft release is published only when -NoDraft is passed on a later run.
  * This script never commits, tags locally, pushes, or deletes a release.

Usage:
    powershell -NoProfile -ExecutionPolicy Bypass -File tools\Publish-Release.ps1
    powershell -NoProfile -ExecutionPolicy Bypass -File tools\Publish-Release.ps1 -Publish
    pwsh ./tools/Publish-Release.ps1 -Publish -Tag v0.1.0 -NoDraft -NotesFile release-notes.md
    pwsh ./tools/Publish-Release.ps1 -Publish -ReplaceAssets
    pwsh ./tools/Publish-Release.ps1 -AllowUnsignedWindows

Exit codes: 0 on success (or a clean dry run), 1 on any validation or gh failure.
#>
[CmdletBinding()]
param(
    [string]$Version,
    [string]$DistDir,
    [string]$Tag,
    [string]$Title,
    [string]$NotesFile,
    [string]$Target,
    [string]$Repo,
    [switch]$Publish,
    [switch]$NoDraft,
    [switch]$Prerelease,
    [switch]$Latest,
    [switch]$ReplaceAssets,
    [switch]$AllowPartial,
    [Alias('AllowUnsigned')]
    [switch]$AllowUnsignedWindows,
    [string]$MarkdownOut
)

$ErrorActionPreference = 'Stop'

function Stop-WithError {
    param([string]$Message)
    Write-Host ''
    Write-Host "Publish-Release: error: $Message" -ForegroundColor Red
    exit 1
}

function Format-Size {
    param([long]$Bytes)
    if ($Bytes -ge 1MB) { return ('{0:N2} MiB' -f ($Bytes / 1MB)) }
    if ($Bytes -ge 1KB) { return ('{0:N1} KiB' -f ($Bytes / 1KB)) }
    return "$Bytes B"
}

function Read-ChecksumFile {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    $entries = @{}
    $lineNo = 0
    foreach ($raw in [IO.File]::ReadAllLines($Path)) {
        $lineNo++
        $line = $raw.Trim()
        if (-not $line -or $line.StartsWith('#')) { continue }
        if ($line -notmatch '^([0-9A-Fa-f]{64})\s+\*?(.+)$') {
            Stop-WithError "Malformed checksum line $lineNo in '$Path': $raw"
        }
        $hash = $Matches[1].ToUpperInvariant()
        $rel = $Matches[2].Trim().Replace('\', '/')
        if ($rel.StartsWith('./')) { $rel = $rel.Substring(2) }
        if ($entries.ContainsKey($rel)) { Stop-WithError "Duplicate checksum entry '$rel' in '$Path'." }
        $entries[$rel] = $hash
    }
    return $entries
}

function Read-BuildInfo {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    $info = @{}
    foreach ($raw in [IO.File]::ReadAllLines($Path)) {
        $line = $raw.Trim()
        if (-not $line -or $line.StartsWith('#')) { continue }
        if ($line -match '^([A-Za-z0-9_]+)=(.*)$') { $info[$Matches[1]] = $Matches[2].Trim() }
    }
    return $info
}

function ConvertTo-MarkdownTable {
    param([object[]]$Assets)
    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add('| Asset | Platform | Kind | Size | SHA-256 |')
    $lines.Add('| --- | --- | --- | ---: | --- |')
    foreach ($a in $Assets) {
        $lines.Add("| ``$($a.Asset)`` | $($a.Platform) | $($a.Kind) | $($a.Size) | ``$($a.Sha256)`` |")
    }
    return ($lines -join "`n")
}

function Format-Command {
    param([string]$Exe, [string[]]$Arguments)
    $parts = @($Exe)
    foreach ($arg in $Arguments) {
        if ($arg -match '[\s"]') { $parts += '"' + ($arg -replace '"', '\"') + '"' } else { $parts += $arg }
    }
    return ($parts -join ' ')
}

function Get-AssetSha256 {
    param($Asset)
    if ($null -eq $Asset) { return $null }
    $prop = $Asset.PSObject.Properties['digest']
    if ($null -eq $prop -or -not $prop.Value) { return $null }
    $text = [string]$prop.Value
    if ($text -match '^(?i)sha256:([0-9a-fA-F]{64})$') { return $Matches[1].ToUpperInvariant() }
    return $null
}

$script:GhPath = $null
function Invoke-Gh {
    param([string[]]$Arguments, [switch]$TolerateFailure)
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $output = @(& $script:GhPath @Arguments 2>&1 | ForEach-Object { "$_" })
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prev
    }
    $text = ($output -join "`n").Trim()
    if ($code -ne 0 -and -not $TolerateFailure) {
        Stop-WithError "gh $($Arguments -join ' ') failed with exit code ${code}:`n$text"
    }
    return [pscustomobject]@{ ExitCode = $code; Output = $text }
}

function Invoke-Git {
    param([string[]]$Arguments)
    $git = Get-Command 'git' -ErrorAction SilentlyContinue
    if (-not $git) { return [pscustomobject]@{ ExitCode = 127; Output = '' } }
    $gitExe = if ($git.Source) { $git.Source } else { $git.Definition }
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $output = @(& $gitExe @Arguments 2>&1 | ForEach-Object { "$_" })
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prev
    }
    return [pscustomobject]@{ ExitCode = $code; Output = (($output -join "`n").Trim()) }
}

function New-ReleaseNotes {
    param([string]$Version, [object[]]$Assets)
    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add("## Aorta $Version")
    $lines.Add('')
    $lines.Add('Download the files below and verify them against `SHA256SUMS.txt` before installing.')
    $lines.Add('')
    $lines.Add('### Assets')
    $lines.Add('')
    foreach ($line in ((ConvertTo-MarkdownTable -Assets $Assets) -split "`n")) { $lines.Add($line) }
    $lines.Add('')
    $lines.Add('### Verify downloads')
    $lines.Add('')
    $lines.Add('```sh')
    $lines.Add('# macOS / Linux, in the folder holding every downloaded asset')
    $lines.Add('shasum -a 256 -c SHA256SUMS.txt')
    $lines.Add('```')
    $lines.Add('')
    $lines.Add('```powershell')
    $lines.Add('# Windows PowerShell')
    $lines.Add('Get-FileHash -Algorithm SHA256 .\Aorta-Setup-' + $Version + '-x64.exe')
    $lines.Add('```')
    $lines.Add('')
    foreach ($a in $Assets) {
        if ($a.Asset -like 'Aorta-Setup-*-x64.exe') {
            $lines.Add("- **Windows x64 installer:** ``$($a.Asset)`` - per-user install, no administrator prompt.")
        } elseif ($a.Asset -like 'Aorta-*-windows-x64.zip') {
            $lines.Add("- **Windows x64 portable:** ``$($a.Asset)`` - extract and run ``Aorta.cmd`` to keep settings and recovery data in ``data\`` beside the executable.")
        } elseif ($a.Asset -eq 'Aorta.exe') {
            $lines.Add("- **Windows x64 standalone executable:** ``Aorta.exe`` - the same stripped release binary used by the installer and portable ZIP.")
        } elseif ($a.Asset -like 'Aorta-*-macos-arm64.dmg') {
            $lines.Add("- **macOS (Apple silicon, macOS 15 or newer):** ``$($a.Asset)`` - signed and notarized; open the DMG and drag ``Aorta.app`` to Applications.")
        } elseif ($a.Asset -eq 'SHA256SUMS.txt') {
            $lines.Add('- **`SHA256SUMS.txt`** - SHA-256 checksums for every asset in this release.')
        }
    }
    return (($lines -join "`n") + "`n")
}

# ---------------------------------------------------------------------------
# Inputs
# ---------------------------------------------------------------------------
$root = Split-Path -Parent $PSScriptRoot

if (-not $Version) {
    $pkgPath = Join-Path $root 'package.blood'
    if (-not (Test-Path -LiteralPath $pkgPath -PathType Leaf)) {
        Stop-WithError "package.blood was not found at '$pkgPath'; pass -Version explicitly."
    }
    $m = [regex]::Match([IO.File]::ReadAllText($pkgPath), '(?m)^\s*version:\s*"([^"]+)"')
    if (-not $m.Success) { Stop-WithError "Could not read 'version: \"...\"' from '$pkgPath'; pass -Version explicitly." }
    $Version = $m.Groups[1].Value
}
if ($Version -notmatch '^[0-9A-Za-z][0-9A-Za-z._+-]*$') {
    Stop-WithError "Version '$Version' contains unsupported characters."
}

if (-not $Tag) { $Tag = "v$Version" }
if ($Tag -notmatch '^[A-Za-z0-9][0-9A-Za-z._+-]*$') {
    Stop-WithError "Tag '$Tag' contains unsupported characters."
}

$titleSpecified = $PSBoundParameters.ContainsKey('Title')
if (-not $Title) { $Title = "Aorta $Version" }

if (-not $DistDir) { $DistDir = Join-Path $root 'dist' }
if (-not (Test-Path -LiteralPath $DistDir -PathType Container)) {
    Stop-WithError "Dist directory not found: '$DistDir'. Build the Windows release (windows\Build-Release.ps1) and the macOS DMG (mac/build-dmg.sh) first, or pass -DistDir."
}
$DistDir = (Resolve-Path -LiteralPath $DistDir).Path

$notesProvided = $false
if ($NotesFile) {
    if (-not (Test-Path -LiteralPath $NotesFile -PathType Leaf)) {
        Stop-WithError "Notes file not found: '$NotesFile'."
    }
    $NotesFile = (Resolve-Path -LiteralPath $NotesFile).Path
    $notesProvided = $true
}

if ($MarkdownOut) {
    $MarkdownOut = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($MarkdownOut)
}

# ---------------------------------------------------------------------------
# Gather artifacts and validate their checksums
# ---------------------------------------------------------------------------
$specs = @(
    [pscustomobject]@{
        Key = 'setup'; Asset = "Aorta-Setup-$Version-x64.exe"; Rel = "installer/Aorta-Setup-$Version-x64.exe"
        Platform = 'Windows x64'; Kind = 'Installer (per-user Inno Setup)'; Required = $true; Optional = $false
        SumsFile = 'SHA256SUMS.txt'; SumsKey = "installer/Aorta-Setup-$Version-x64.exe"
    }
    [pscustomobject]@{
        Key = 'portable'; Asset = "Aorta-$Version-windows-x64.zip"; Rel = "Aorta-$Version-windows-x64.zip"
        Platform = 'Windows x64'; Kind = 'Portable ZIP'; Required = $true; Optional = $false
        SumsFile = 'SHA256SUMS.txt'; SumsKey = "Aorta-$Version-windows-x64.zip"
    }
    [pscustomobject]@{
        Key = 'exe'; Asset = 'Aorta.exe'; Rel = 'windows-x64/Aorta.exe'
        Platform = 'Windows x64'; Kind = 'Standalone executable'; Required = $true; Optional = $false
        SumsFile = 'SHA256SUMS.txt'; SumsKey = 'windows-x64/Aorta.exe'
    }
    [pscustomobject]@{
        Key = 'dmg'; Asset = "Aorta-$Version-macos-arm64.dmg"; Rel = "macos-arm64/Aorta-$Version-macos-arm64.dmg"
        Platform = 'macOS arm64'; Kind = 'Drag-to-Applications DMG'; Required = $false; Optional = $true
        SumsFile = 'macos-arm64/SHA256SUMS.txt'; SumsKey = "Aorta-$Version-macos-arm64.dmg"
    }
)

$checksumCache = @{}
function Get-ChecksumEntries {
    param([string]$RelativeSumsPath)
    if (-not $checksumCache.ContainsKey($RelativeSumsPath)) {
        $sumsFull = Join-Path $DistDir ($RelativeSumsPath.Replace('/', [IO.Path]::DirectorySeparatorChar))
        $checksumCache[$RelativeSumsPath] = Read-ChecksumFile -Path $sumsFull
    }
    return $checksumCache[$RelativeSumsPath]
}

function Get-SumsArtifactPath {
    param([string]$RelativeSumsPath, [string]$Key)
    if ($RelativeSumsPath -match '/') {
        $rel = $RelativeSumsPath.Substring(0, $RelativeSumsPath.LastIndexOf('/') + 1) + $Key
    } else {
        $rel = $Key
    }
    return (Join-Path $DistDir ($rel.Replace('/', [IO.Path]::DirectorySeparatorChar)))
}

Write-Host "Aorta release $Version (tag $Tag)"
Write-Host "  dist: $DistDir"

$artifacts = [System.Collections.Generic.List[object]]::new()
$skipped = [System.Collections.Generic.List[string]]::new()
$excluded = [System.Collections.Generic.List[string]]::new()

$windowsBuildInfoPath = Join-Path $DistDir ('windows-x64/build-info.txt'.Replace('/', [IO.Path]::DirectorySeparatorChar))
$windowsBuildInfo = Read-BuildInfo -Path $windowsBuildInfoPath
$windowsSignedValue = ''
if ($null -ne $windowsBuildInfo -and $windowsBuildInfo.ContainsKey('signed')) {
    $windowsSignedValue = [string]$windowsBuildInfo['signed']
}
$windowsSigned = $windowsSignedValue.ToLowerInvariant() -eq 'true'

foreach ($spec in $specs) {
    $full = Join-Path $DistDir ($spec.Rel.Replace('/', [IO.Path]::DirectorySeparatorChar))
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) {
        if ($spec.Required -and -not $AllowPartial) {
            Stop-WithError "Required artifact is missing: '$full'. Build it first (windows\Build-Release.ps1) or pass -AllowPartial to publish only the artifacts that are present."
        }
        $skipped.Add("$($spec.Key): $($spec.Rel) is not present")
        continue
    }

    if ($spec.Platform -eq 'Windows x64' -and -not $windowsSigned) {
        # Windows artifacts are only gathered when their build record proves an Authenticode-signed
        # release (signed=true). Unsigned builds and unknown provenance are excluded with a loud
        # warning and never uploaded unless the explicit -AllowUnsignedWindows override is passed.
        if (-not $AllowUnsignedWindows) {
            if ($null -eq $windowsBuildInfo) {
                $excluded.Add("Windows artifact '$($spec.Rel)' excluded: '$windowsBuildInfoPath' is missing, so it cannot be confirmed as a signed build (signed=true). Rebuild with windows\Build-Release.ps1 and AORTA_SIGN_THUMBPRINT set, or pass -AllowUnsignedWindows to publish an unsigned build.")
            } else {
                $excluded.Add("Windows artifact '$($spec.Rel)' excluded: build-info.txt records signed='$windowsSignedValue'. Unsigned builds are never published by default; rebuild with AORTA_SIGN_THUMBPRINT (and optionally AORTA_TIMESTAMP_URL) set, or pass -AllowUnsignedWindows to publish an unsigned build.")
            }
            continue
        }
        Write-Host "  WARNING: Windows artifact '$($spec.Rel)' is not confirmed signed (build-info.txt signed='$windowsSignedValue'); including it because -AllowUnsignedWindows was passed." -ForegroundColor Yellow
    }

    if ($spec.Key -eq 'dmg') {
        # A DMG is only gathered when its build record proves it is a signed + notarized public build.
        # Anything else (ad-hoc internal build, unknown provenance) is left out of the release with
        # a warning; it is never uploaded.
        $buildInfoPath = Join-Path $DistDir ('macos-arm64/build-info.txt'.Replace('/', [IO.Path]::DirectorySeparatorChar))
        if (-not (Test-Path -LiteralPath $buildInfoPath -PathType Leaf)) {
            $excluded.Add("macOS DMG '$($spec.Rel)' excluded: '$buildInfoPath' is missing, so it cannot be confirmed as a signed public build (release_kind=public, notarized=true). Copy build-info.txt beside the DMG or rebuild with mac/build-dmg.sh and signing variables set.")
            continue
        }
        $info = @{}
        foreach ($line in [IO.File]::ReadAllLines($buildInfoPath)) {
            if ($line -match '^([A-Za-z0-9_]+)=(.*)$') { $info[$Matches[1]] = $Matches[2].Trim() }
        }
        $kindValue = if ($info.ContainsKey('release_kind')) { $info['release_kind'] } else { '' }
        $notarizedValue = if ($info.ContainsKey('notarized')) { $info['notarized'] } else { '' }
        $isNotarized = @('true', 'yes') -contains $notarizedValue.ToLowerInvariant()
        if ($kindValue.ToLowerInvariant() -ne 'public' -or -not $isNotarized) {
            $excluded.Add("macOS DMG '$($spec.Rel)' excluded: build-info.txt records release_kind='$kindValue' and notarized='$notarizedValue'. Internal ad-hoc / unsigned builds are never published; build with AORTA_SIGN_APP and AORTA_NOTARY_PROFILE set to include macOS in the release.")
            continue
        }
        $artifactValue = ''
        if ($info.ContainsKey('artifact')) { $artifactValue = $info['artifact'] } elseif ($info.ContainsKey('dmg')) { $artifactValue = $info['dmg'] }
        if ($artifactValue -and $artifactValue -ne $spec.Asset) {
            Stop-WithError "build-info.txt describes artifact '$artifactValue' but the DMG found is '$($spec.Asset)'. The files do not belong together; rebuild or copy the matching set."
        }
        Write-Host "  macOS DMG records release_kind=public and notarized=true (signed + notarized)"
    }

    $sums = Get-ChecksumEntries -RelativeSumsPath $spec.SumsFile
    if ($null -eq $sums) {
        Stop-WithError "Checksum file '$($spec.SumsFile)' was not found in '$DistDir'. It is written by the build script; copy it along with the artifacts."
    }
    if (-not $sums.ContainsKey($spec.SumsKey)) {
        Stop-WithError "No checksum entry for '$($spec.SumsKey)' in '$($spec.SumsFile)'. Refusing to publish an artifact that is not covered by the build checksums."
    }

    $actualHash = (Get-FileHash -LiteralPath $full -Algorithm SHA256).Hash.ToUpperInvariant()
    $expectedHash = $sums[$spec.SumsKey]
    if ($actualHash -ne $expectedHash) {
        Stop-WithError "Checksum mismatch for '$($spec.Rel)': '$($spec.SumsFile)' says $expectedHash but the file hashes to $actualHash. The artifact was modified or the checksum file is stale; rebuild before publishing."
    }

    $item = Get-Item -LiteralPath $full
    $artifacts.Add([pscustomobject]@{
        Key = $spec.Key
        Asset = $spec.Asset
        SourcePath = $item.FullName
        Rel = $spec.Rel
        Platform = $spec.Platform
        Kind = $spec.Kind
        Bytes = $item.Length
        Size = Format-Size $item.Length
        Sha256 = $actualHash
        SumsFile = $spec.SumsFile
        SumsKey = $spec.SumsKey
        Generated = $false
    })
    Write-Host "  checksum OK  $($spec.Rel)  [$actualHash]"
}

if ($artifacts.Count -eq 0) {
    foreach ($s in $skipped) { Write-Host "  skipped: $s" }
    foreach ($e in $excluded) { Write-Host "  WARNING: $e" -ForegroundColor Yellow }
    Stop-WithError "No release artifacts were found in '$DistDir' for version $Version."
}

# Verify every other entry in each checksum file we consulted, so a stale SHA256SUMS.txt is caught.
foreach ($sumsRel in @($artifacts | ForEach-Object { $_.SumsFile } | Select-Object -Unique)) {
    $entries = Get-ChecksumEntries -RelativeSumsPath $sumsRel
    foreach ($key in @($entries.Keys | Sort-Object)) {
        $other = Get-SumsArtifactPath -RelativeSumsPath $sumsRel -Key $key
        if (-not (Test-Path -LiteralPath $other -PathType Leaf)) {
            Stop-WithError "Checksum file '$sumsRel' lists '$key', but that file is missing at '$other'. The checksum file is stale; rebuild or copy the complete artifact set."
        }
        $otherHash = (Get-FileHash -LiteralPath $other -Algorithm SHA256).Hash.ToUpperInvariant()
        if ($otherHash -ne $entries[$key]) {
            Stop-WithError "Checksum file '$sumsRel' lists '$key' as $($entries[$key]), but the file hashes to $otherHash. Refusing to publish."
        }
    }
}

$dmgItem = $artifacts | Where-Object { $_.Key -eq 'dmg' } | Select-Object -First 1
if (-not $dmgItem) {
    $unsignedDmg = Join-Path $DistDir ("macos-arm64/unsigned/Aorta-$Version-macos-arm64-unsigned.dmg".Replace('/', [IO.Path]::DirectorySeparatorChar))
    if (Test-Path -LiteralPath $unsignedDmg -PathType Leaf) {
        Write-Host "  note: an internal ad-hoc DMG exists at '$unsignedDmg' and is intentionally NOT gathered or published."
    }
    $candidateDmg = Join-Path $DistDir ("macos-arm64/Aorta-$Version-macos-arm64.dmg".Replace('/', [IO.Path]::DirectorySeparatorChar))
    if (Test-Path -LiteralPath $candidateDmg -PathType Leaf) {
        Write-Host '  note: the macOS DMG was excluded (see warnings below); the release will contain Windows artifacts only.'
    } else {
        Write-Host '  note: macOS DMG not present; the release will contain Windows artifacts only.'
    }
}

foreach ($s in $skipped) { Write-Host "  skipped: $s" }
foreach ($e in $excluded) { Write-Host "  WARNING: $e" -ForegroundColor Yellow }

# ---------------------------------------------------------------------------
# Build the Markdown asset list and the release-level SHA256SUMS.txt
# ---------------------------------------------------------------------------
$sumsLines = [System.Collections.Generic.List[string]]::new()
foreach ($a in $artifacts) { $sumsLines.Add("$($a.Sha256)  $($a.Asset)") }
$releaseSumsText = (($sumsLines -join "`n") + "`n")
$releaseSumsBytes = [Text.Encoding]::UTF8.GetBytes($releaseSumsText)
$sha256 = [Security.Cryptography.SHA256]::Create()
try {
    $releaseSumsSha = ([BitConverter]::ToString($sha256.ComputeHash($releaseSumsBytes))).Replace('-', '').ToUpperInvariant()
} finally {
    $sha256.Dispose()
}

$checksumAsset = [pscustomobject]@{
    Key = 'checksums'
    Asset = 'SHA256SUMS.txt'
    SourcePath = $null
    Rel = 'SHA256SUMS.txt'
    Platform = 'All'
    Kind = 'Release checksums (SHA-256)'
    Bytes = $releaseSumsBytes.LongLength
    Size = Format-Size $releaseSumsBytes.LongLength
    Sha256 = $releaseSumsSha
    SumsFile = ''
    SumsKey = ''
    Generated = $true
}

$uploadPlan = [System.Collections.Generic.List[object]]::new()
foreach ($a in $artifacts) { $uploadPlan.Add($a) }
$uploadPlan.Add($checksumAsset)
$planArray = $uploadPlan.ToArray()

$markdown = ConvertTo-MarkdownTable -Assets $planArray

Write-Host ''
Write-Host "Release assets for $Tag ($($planArray.Count) files):"
foreach ($a in $planArray) {
    $origin = if ($a.Generated) { 'generated' } else { $a.Rel }
    Write-Host ("  {0,-42} {1,10}  {2}  ({3})" -f $a.Asset, $a.Size, $a.Sha256, $origin)
}
Write-Host ''
Write-Output $markdown

if ($MarkdownOut) {
    $parent = Split-Path -Parent $MarkdownOut
    if ($parent -and -not (Test-Path -LiteralPath $parent -PathType Container)) {
        New-Item -ItemType Directory -Force -Path $parent | Out-Null
    }
    [IO.File]::WriteAllText($MarkdownOut, $markdown + "`n", (New-Object System.Text.UTF8Encoding($false)))
    Write-Host ''
    Write-Host "Markdown asset list written to: $MarkdownOut"
}

# Stage the release-level checksum file and (when not supplied) generated notes under the
# gitignored .blood\release-publish\<tag>\ folder. Nothing here touches tracked files.
$stageName = ($Tag -replace '[^0-9A-Za-z._+-]', '_')
$stagingDir = Join-Path $root (".blood\release-publish\" + $stageName)
if (Test-Path -LiteralPath $stagingDir) { Remove-Item -LiteralPath $stagingDir -Recurse -Force }
New-Item -ItemType Directory -Force -Path $stagingDir | Out-Null
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

$sumsPathForUpload = Join-Path $stagingDir 'SHA256SUMS.txt'
[IO.File]::WriteAllText($sumsPathForUpload, $releaseSumsText, $utf8NoBom)
$checksumAsset.SourcePath = $sumsPathForUpload
$writtenSumsHash = (Get-FileHash -LiteralPath $sumsPathForUpload -Algorithm SHA256).Hash.ToUpperInvariant()
if ($writtenSumsHash -ne $releaseSumsSha) {
    Stop-WithError "Internal error: staged '$sumsPathForUpload' hashed to $writtenSumsHash, expected $releaseSumsSha."
}

if ($notesProvided) {
    $notesPathForUpload = $NotesFile
    $notesOrigin = "notes file $NotesFile"
} else {
    $notesPathForUpload = Join-Path $stagingDir 'notes.md'
    [IO.File]::WriteAllText($notesPathForUpload, (New-ReleaseNotes -Version $Version -Assets $planArray), $utf8NoBom)
    $notesOrigin = 'generated notes'
}
Write-Host ''
Write-Host "Staging: $stagingDir"
Write-Host "Release notes: $notesOrigin"

if (-not $Publish) {
    Write-Host ''
    Write-Host 'DRY RUN complete: checksums verified, nothing was uploaded; only the gitignored staging folder was written.'
    if ($artifacts.Count -lt 4) {
        Write-Host 'Note: fewer than four artifacts were gathered; see skipped/excluded items above.'
    }
    $previewArgs = [System.Collections.Generic.List[string]]::new()
    $previewArgs.Add('release'); $previewArgs.Add('create'); $previewArgs.Add($Tag)
    foreach ($a in $planArray) { $previewArgs.Add($a.Asset) }
    $previewArgs.Add('--title'); $previewArgs.Add($Title)
    $previewArgs.Add('--notes-file')
    if ($notesProvided) { $previewArgs.Add($NotesFile) } else { $previewArgs.Add('<generated notes.md>') }
    if (-not $NoDraft) { $previewArgs.Add('--draft') }
    if ($Prerelease) { $previewArgs.Add('--prerelease') }
    if ($Latest) { $previewArgs.Add('--latest') }
    if ($Target) { $previewArgs.Add('--target'); $previewArgs.Add($Target) } else { $previewArgs.Add('--target'); $previewArgs.Add('<HEAD or --verify-tag>') }
    if ($Repo) { $previewArgs.Add('--repo'); $previewArgs.Add($Repo) }
    Write-Host ''
    Write-Host 'Planned command if the release does not exist yet (asset paths abbreviated to names):'
    Write-Host ("  " + (Format-Command -Exe 'gh' -Arguments $previewArgs.ToArray()))
    Write-Host 'If the release already exists, only missing assets are uploaded; differing assets are never overwritten without -ReplaceAssets.'
    Write-Host 'Re-run with -Publish to create or update the release.'
    exit 0
}

# ---------------------------------------------------------------------------
# Publish with the GitHub CLI
# ---------------------------------------------------------------------------
$ghCommand = Get-Command 'gh' -ErrorAction SilentlyContinue
if (-not $ghCommand) {
    Stop-WithError 'GitHub CLI (gh) was not found on PATH. Install it from https://cli.github.com/ and run gh auth login, or omit -Publish to validate and list assets only.'
}
$script:GhPath = if ($ghCommand.Source) { $ghCommand.Source } else { $ghCommand.Definition }

$auth = Invoke-Gh -Arguments @('auth', 'status') -TolerateFailure
if ($auth.ExitCode -ne 0) {
    Stop-WithError "GitHub CLI is not authenticated. Run 'gh auth login' (or set GH_TOKEN) and retry.`n$($auth.Output)"
}

$repoArgs = @()
if ($Repo) { $repoArgs = @('--repo', $Repo) }

Push-Location -LiteralPath $root
try {
    $viewArgs = @('release', 'view', $Tag, '--json', 'assets,isDraft,isPrerelease,name,tagName,url') + $repoArgs
    $view = Invoke-Gh -Arguments $viewArgs -TolerateFailure
    $existingRelease = $null
    if ($view.ExitCode -ne 0) {
        if ($view.Output -match '(?i)release not found|not found') {
            $existingRelease = $null
        } else {
            Stop-WithError "gh release view '$Tag' failed with exit code $($view.ExitCode). Check the repository, tag, and authentication.`n$($view.Output)"
        }
    } else {
        try {
            $existingRelease = $view.Output | ConvertFrom-Json
        } catch {
            Stop-WithError "Could not parse 'gh release view $Tag' output: $($_.Exception.Message)`n$($view.Output)"
        }
    }

    if ($null -eq $existingRelease) {
        # ---------- create a new release, at the current commit unless -Target says otherwise ----------
        if ($Target) {
            $targetValue = $Target
            $tagArgs = @('--target', $targetValue)
        } else {
            $remoteCheck = Invoke-Git -Arguments @('ls-remote', '--tags', 'origin', "refs/tags/$Tag")
            if ($remoteCheck.ExitCode -eq 0 -and $remoteCheck.Output) {
                $tagArgs = @('--verify-tag')
                Write-Host "Tag $Tag already exists on origin; the release will be attached to it (--verify-tag)."
            } else {
                $head = Invoke-Git -Arguments @('rev-parse', 'HEAD')
                if ($head.ExitCode -ne 0 -or -not $head.Output) {
                    Stop-WithError "Could not determine the current commit for the new tag '$Tag' (git rev-parse HEAD failed). Pass -Target <commit-or-branch> explicitly."
                }
                $targetValue = ($head.Output -split "`n")[0].Trim()
                $tagArgs = @('--target', $targetValue)
                Write-Host "Tag $Tag does not exist on origin; it will be created at $targetValue (current HEAD)."
            }
        }

        $createArgs = [System.Collections.Generic.List[string]]::new()
        $createArgs.Add('release'); $createArgs.Add('create'); $createArgs.Add($Tag)
        foreach ($a in $planArray) { $createArgs.Add($a.SourcePath) }
        $createArgs.Add('--title'); $createArgs.Add($Title)
        $createArgs.Add('--notes-file'); $createArgs.Add($notesPathForUpload)
        if (-not $NoDraft) { $createArgs.Add('--draft') }
        if ($Prerelease) { $createArgs.Add('--prerelease') }
        if ($Latest) { $createArgs.Add('--latest') }
        foreach ($t in $tagArgs) { $createArgs.Add($t) }
        foreach ($r in $repoArgs) { $createArgs.Add($r) }

        Write-Host ("  " + (Format-Command -Exe 'gh' -Arguments $createArgs.ToArray()))
        $created = Invoke-Gh -Arguments $createArgs.ToArray()
        Write-Host ''
        if ($NoDraft) {
            Write-Host "Published release $Tag." -ForegroundColor Green
        } else {
            Write-Host "Created DRAFT release $Tag. Review the assets and notes on GitHub, then publish the draft (or re-run with -NoDraft)." -ForegroundColor Green
        }
        if ($created.Output) { Write-Host $created.Output }
    } else {
        # ---------- update an existing release: upload missing assets, never overwrite silently ----------
        $draftNote = if ($existingRelease.isDraft) { 'draft' } else { 'published' }
        Write-Host "Release $Tag already exists ($draftNote): $($existingRelease.url)"

        $remoteByName = @{}
        foreach ($ra in @($existingRelease.assets)) {
            if ($null -ne $ra -and $ra.name) { $remoteByName[[string]$ra.name] = $ra }
        }

        $toUpload = [System.Collections.Generic.List[object]]::new()
        $unchanged = [System.Collections.Generic.List[object]]::new()
        $conflicts = [System.Collections.Generic.List[object]]::new()
        foreach ($item in $planArray) {
            if ($remoteByName.ContainsKey($item.Asset)) {
                $remoteSha = Get-AssetSha256 -Asset $remoteByName[$item.Asset]
                if ($remoteSha -and $remoteSha -eq $item.Sha256) {
                    $unchanged.Add($item)
                } else {
                    $conflicts.Add([pscustomobject]@{ Item = $item; RemoteSha = $remoteSha })
                }
            } else {
                $toUpload.Add($item)
            }
        }

        if ($conflicts.Count -gt 0 -and -not $ReplaceAssets) {
            $details = ($conflicts | ForEach-Object {
                $remoteLabel = if ($_.RemoteSha) { $_.RemoteSha } else { 'unknown digest' }
                "  - $($_.Item.Asset): local $($_.Item.Sha256), remote $remoteLabel"
            }) -join "`n"
            Stop-WithError "Release '$Tag' already has asset(s) that differ from the local files:`n$details`nRefusing to overwrite existing release assets. Re-run with -ReplaceAssets to delete and re-upload them, or use a different -Tag."
        }

        foreach ($u in $unchanged) { Write-Host "  unchanged (remote digest matches): $($u.Asset)" }

        if ($ReplaceAssets) {
            foreach ($c in $conflicts) {
                $delArgs = @('release', 'delete-asset', $Tag, $c.Item.Asset, '--yes') + $repoArgs
                Write-Host ("  " + (Format-Command -Exe 'gh' -Arguments $delArgs))
                [void](Invoke-Gh -Arguments $delArgs)
                $toUpload.Add($c.Item)
            }
        }

        foreach ($u in $toUpload) {
            $upArgs = @('release', 'upload', $Tag, $u.SourcePath) + $repoArgs
            Write-Host ("  " + (Format-Command -Exe 'gh' -Arguments $upArgs))
            [void](Invoke-Gh -Arguments $upArgs)
            Write-Host "  uploaded: $($u.Asset)"
        }

        $editArgsList = [System.Collections.Generic.List[string]]::new()
        $editArgsList.Add('release'); $editArgsList.Add('edit'); $editArgsList.Add($Tag)
        if ($existingRelease.isDraft -and $NoDraft) { $editArgsList.Add('--draft=false') }
        if ($Prerelease) { $editArgsList.Add('--prerelease=true') }
        if ($Latest) { $editArgsList.Add('--latest=true') }
        if ($titleSpecified) { $editArgsList.Add('--title'); $editArgsList.Add($Title) }
        if ($notesProvided) { $editArgsList.Add('--notes-file'); $editArgsList.Add($NotesFile) }
        if ($editArgsList.Count -gt 3) {
            foreach ($r in $repoArgs) { $editArgsList.Add($r) }
            Write-Host ("  " + (Format-Command -Exe 'gh' -Arguments $editArgsList.ToArray()))
            [void](Invoke-Gh -Arguments $editArgsList.ToArray())
        }

        Write-Host ''
        $uploadedCount = $toUpload.Count
        if ($existingRelease.isDraft -and -not $NoDraft) {
            Write-Host "Updated DRAFT release $Tag ($uploadedCount asset(s) uploaded). Re-run with -NoDraft to publish the draft." -ForegroundColor Green
        } elseif ($existingRelease.isDraft -and $NoDraft) {
            Write-Host "Published release $Tag ($uploadedCount asset(s) uploaded)." -ForegroundColor Green
        } else {
            Write-Host "Release $Tag is up to date ($uploadedCount asset(s) uploaded, $($unchanged.Count) unchanged)." -ForegroundColor Green
        }
        Write-Host $existingRelease.url
    }
} finally {
    Pop-Location
}

exit 0
