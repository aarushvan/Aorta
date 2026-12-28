[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$ReleaseZip,
    [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9.-]{3,50}$')][string]$PackageName,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Publisher,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$PublisherDisplayName,
    [Parameter(Mandatory)][version]$PackageVersion,
    [Parameter(Mandatory)][string]$OutputPath,
    [string]$MakeAppxPath
)

$ErrorActionPreference = 'Stop'
if ($PackageVersion.Major -lt 1 -or $PackageVersion.Revision -ne 0 -or
    $PackageVersion.Major -gt 65535 -or $PackageVersion.Minor -gt 65535 -or
    $PackageVersion.Build -gt 65535) {
    throw 'Use a four-part Store package version with a nonzero major, fields at most 65535, and a zero revision.'
}

$zip = Get-Item -LiteralPath $ReleaseZip
if ($zip.PSIsContainer -or $zip.Extension -ine '.zip') {
    throw 'ReleaseZip must point to the Windows x64 release ZIP.'
}
$output = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputPath)
if ([IO.Path]::GetExtension($output) -ine '.msix' -or (Test-Path -LiteralPath $output)) {
    throw 'OutputPath must point to a new .msix file.'
}

if (-not $MakeAppxPath) {
    $command = Get-Command MakeAppx.exe -CommandType Application -ErrorAction SilentlyContinue
    if ($command) {
        $MakeAppxPath = $command.Source
    } else {
        $sdkBin = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\bin'
        if (Test-Path -LiteralPath $sdkBin -PathType Container) {
            $sdkTool = Get-ChildItem -LiteralPath $sdkBin -Directory |
                Where-Object { $_.Name -match '^\d+\.\d+\.\d+\.\d+$' } |
                Sort-Object { [version]$_.Name } -Descending |
                ForEach-Object { Join-Path $_.FullName 'x64\MakeAppx.exe' } |
                Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } |
                Select-Object -First 1
            $MakeAppxPath = $sdkTool
        }
    }
}
if (-not $MakeAppxPath -or -not (Test-Path -LiteralPath $MakeAppxPath -PathType Leaf)) {
    throw 'Install the Windows SDK or pass -MakeAppxPath with the path to MakeAppx.exe.'
}
$MakeAppxPath = (Get-Item -LiteralPath $MakeAppxPath).FullName

$work = Join-Path ([IO.Path]::GetTempPath()) ("aorta-msix-" + [guid]::NewGuid())
$stage = Join-Path $work 'stage'
try {
    [void][IO.Directory]::CreateDirectory($stage)
    $expanded = Join-Path $work 'release'
    Expand-Archive -LiteralPath $zip.FullName -DestinationPath $expanded
    $release = Join-Path $expanded 'Aorta'
    $exe = Join-Path $release 'Aorta.exe'
    if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) {
        throw 'Expected Aorta\Aorta.exe in the Windows x64 release ZIP.'
    }

    $reader = [IO.BinaryReader]::new([IO.File]::OpenRead($exe))
    try {
        $isMz = $reader.BaseStream.Length -ge 64 -and $reader.ReadUInt16() -eq 0x5A4D
        if (-not $isMz) { throw 'Aorta.exe is missing its DOS header.' }
        $reader.BaseStream.Position = 0x3C
        $peOffset = $reader.ReadUInt32()
        if ($peOffset -lt 64 -or $peOffset -gt ($reader.BaseStream.Length - 6)) {
            throw 'Aorta.exe has an invalid PE header offset.'
        }
        $reader.BaseStream.Position = $peOffset
        if ($reader.ReadUInt32() -ne 0x00004550 -or $reader.ReadUInt16() -ne 0x8664) {
            throw 'Aorta.exe must be an x64 PE executable.'
        }
    } finally {
        $reader.Dispose()
    }

    # Stage only installed payload files so Aorta uses its per-user data directory.
    Copy-Item -LiteralPath $exe -Destination $stage
    $repo = Join-Path $PSScriptRoot '..\..'
    foreach ($file in 'LICENSE-MIT', 'LICENSE-APACHE', 'THIRD-PARTY-NOTICES.md', 'CODE-OSS-NOTICES.md') {
        Copy-Item -LiteralPath (Join-Path $repo $file) -Destination $stage
    }
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Assets') -Destination $stage -Recurse

    $manifest = [xml]::new()
    $manifest.Load((Join-Path $PSScriptRoot 'AppxManifest.xml'))
    $manifest.Package.Identity.SetAttribute('Name', $PackageName)
    $manifest.Package.Identity.SetAttribute('Publisher', $Publisher)
    $manifest.Package.Identity.SetAttribute('Version', $PackageVersion.ToString())
    $manifest.Package.Properties.PublisherDisplayName = $PublisherDisplayName
    $manifest.Save((Join-Path $stage 'AppxManifest.xml'))

    $package = Join-Path $work 'Aorta.msix'
    & $MakeAppxPath pack /d $stage /p $package /no
    if ($LASTEXITCODE -ne 0) { throw "MakeAppx pack failed with exit code $LASTEXITCODE." }

    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($output))
    [IO.File]::Move($package, $output)
    Write-Output "Created unsigned MSIX: $output"
} finally {
    if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
}
