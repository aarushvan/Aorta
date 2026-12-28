[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$ReleaseZip,
    [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9.-]{3,50}$')][string]$PackageName,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Publisher,
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$PublisherDisplayName,
    [Parameter(Mandatory)][version]$PackageVersion,
    [Parameter(Mandatory)][string]$OutputPath,
    [string]$MakeAppxPath,
    [switch]$IncludeContextMenu,
    [string]$ContextMenuDllPath
)

$ErrorActionPreference = 'Stop'
$ExplorerCommandClsid = '2e7c2739-a1f2-41c7-b44e-5ea0f8f483ac'
$ExplorerCommandDllName = 'AortaExplorerCommand.dll'

function Test-PeX64Binary {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][bool]$ExpectDll,
        [Parameter(Mandatory)][string]$Label
    )
    $reader = [IO.BinaryReader]::new([IO.File]::OpenRead($Path))
    try {
        $isMz = $reader.BaseStream.Length -ge 64 -and $reader.ReadUInt16() -eq 0x5A4D
        if (-not $isMz) { throw "$Label is missing its DOS header." }
        $reader.BaseStream.Position = 0x3C
        $peOffset = $reader.ReadUInt32()
        if ($peOffset -lt 64 -or $peOffset -gt ($reader.BaseStream.Length - 24)) {
            throw "$Label has an invalid PE header offset."
        }
        $reader.BaseStream.Position = $peOffset
        if ($reader.ReadUInt32() -ne 0x00004550 -or $reader.ReadUInt16() -ne 0x8664) {
            throw "$Label must be an x64 PE binary."
        }
        $reader.BaseStream.Position = $peOffset + 22
        $characteristics = $reader.ReadUInt16()
        $isDll = ($characteristics -band 0x2000) -ne 0
        if ($ExpectDll -and -not $isDll) { throw "$Label must be an x64 PE DLL." }
        if (-not $ExpectDll -and $isDll) { throw "$Label must be an x64 PE executable, not a DLL." }
    } finally {
        $reader.Dispose()
    }
}

function Build-ExplorerCommandDll {
    param(
        [Parameter(Mandatory)][string]$SourceDir,
        [Parameter(Mandatory)][string]$WorkDir
    )
    $cpp = Join-Path $SourceDir 'AortaExplorerCommand.cpp'
    $def = Join-Path $SourceDir 'AortaExplorerCommand.def'
    if (-not (Test-Path -LiteralPath $cpp -PathType Leaf) -or -not (Test-Path -LiteralPath $def -PathType Leaf)) {
        throw "Missing ExplorerCommand sources under $SourceDir."
    }

    $sourceText = Get-Content -LiteralPath $cpp -Raw
    $parts = $ExplorerCommandClsid.Split('-')
    $expectedGuid = "0x$($parts[0]), 0x$($parts[1]), 0x$($parts[2]), { 0x$($parts[3].Substring(0,2)), 0x$($parts[3].Substring(2,2)), 0x$($parts[4].Substring(0,2)), 0x$($parts[4].Substring(2,2)), 0x$($parts[4].Substring(4,2)), 0x$($parts[4].Substring(6,2)), 0x$($parts[4].Substring(8,2)), 0x$($parts[4].Substring(10,2)) }"
    if ($sourceText -notmatch [regex]::Escape($expectedGuid)) {
        throw "ExplorerCommand CLSID in $cpp does not match manifest CLSID $ExplorerCommandClsid."
    }

    $obj = Join-Path $WorkDir 'AortaExplorerCommand.obj'
    $lib = Join-Path $WorkDir 'AortaExplorerCommand.lib'
    $dll = Join-Path $WorkDir $ExplorerCommandDllName
    $clArgs = @(
        '/nologo', '/LD', '/O2', '/MT', '/std:c++17', '/EHsc', '/W4', '/WX', '/guard:cf',
        '/DUNICODE', '/D_UNICODE', '/DWIN32_LEAN_AND_MEAN', '/DNOMINMAX', '/DSTRICT',
        "/Fo$obj", "/Fe$dll", $cpp,
        '/link', "/DEF:$def", "/IMPLIB:$lib",
        '/DYNAMICBASE', '/NXCOMPAT', '/HIGHENTROPYVA', '/GUARD:CF', '/OPT:REF', '/OPT:ICF',
        'ole32.lib', 'shell32.lib', 'shlwapi.lib', 'user32.lib', 'uuid.lib'
    )

    $cl = Get-Command cl.exe -CommandType Application -ErrorAction SilentlyContinue
    if ($cl) {
        & $cl.Source @clArgs | Out-Host
        if ($LASTEXITCODE -ne 0) { throw "cl.exe failed compiling $ExplorerCommandDllName with exit code $LASTEXITCODE." }
    } else {
        $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
        if (-not (Test-Path -LiteralPath $vswhere -PathType Leaf)) {
            throw 'Install Visual Studio Build Tools (VC++ x64) or pass -ContextMenuDllPath.'
        }
        $vsPath = (& $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath | Select-Object -First 1)
        if (-not $vsPath) {
            throw 'Visual Studio VC++ x64 tools were not found. Install them or pass -ContextMenuDllPath.'
        }
        $vcvars = Join-Path $vsPath 'VC\Auxiliary\Build\vcvars64.bat'
        if (-not (Test-Path -LiteralPath $vcvars -PathType Leaf)) {
            throw "Could not find vcvars64.bat at $vcvars."
        }
        $quotedArgs = ($clArgs | ForEach-Object { '"' + ($_ -replace '"', '""') + '"' }) -join ' '
        $buildCmd = Join-Path $WorkDir 'build-explorer-command.cmd'
        $cmdLines = @(
            '@echo off',
            "call `"$vcvars`" >nul || exit /b %ERRORLEVEL%",
            "cl.exe $quotedArgs || exit /b %ERRORLEVEL%"
        )
        Set-Content -LiteralPath $buildCmd -Value $cmdLines -Encoding ASCII
        & cmd.exe /d /c $buildCmd | Out-Host
        if ($LASTEXITCODE -ne 0) { throw "Building $ExplorerCommandDllName failed with exit code $LASTEXITCODE." }
    }

    if (-not (Test-Path -LiteralPath $dll -PathType Leaf)) {
        throw "Compiler did not produce $dll."
    }
    return $dll
}

function Add-ExplorerContextMenuManifest {
    param(
        [Parameter(Mandatory)][xml]$Manifest
    )
    $desktop4Ns = 'http://schemas.microsoft.com/appx/manifest/desktop/windows10/4'
    $desktop5Ns = 'http://schemas.microsoft.com/appx/manifest/desktop/windows10/5'
    $comNs = 'http://schemas.microsoft.com/appx/manifest/com/windows10'

    $package = $Manifest.DocumentElement
    $package.SetAttribute('xmlns:desktop4', $desktop4Ns)
    $package.SetAttribute('xmlns:desktop5', $desktop5Ns)
    $package.SetAttribute('xmlns:com', $comNs)

    $ignorable = @($package.GetAttribute('IgnorableNamespaces') -split '\s+' | Where-Object { $_ })
    foreach ($prefix in 'desktop4', 'desktop5', 'com') {
        if ($prefix -notin $ignorable) { $ignorable += $prefix }
    }
    $package.SetAttribute('IgnorableNamespaces', ($ignorable -join ' '))

    $foundationNs = $package.NamespaceURI
    $app = $Manifest.Package.Applications.Application | Where-Object { $_.Id -eq 'Aorta' } | Select-Object -First 1
    if (-not $app) {
        throw 'Expected Application Id="Aorta" in AppxManifest.xml.'
    }
    $extensions = $app.Extensions
    if (-not $extensions) {
        $extensions = $Manifest.CreateElement('Extensions', $foundationNs)
        [void]$app.AppendChild($extensions)
    }

    $ctxExt = $Manifest.CreateElement('desktop4', 'Extension', $desktop4Ns)
    $ctxExt.SetAttribute('Category', 'windows.fileExplorerContextMenus')
    $ctxMenus = $Manifest.CreateElement('desktop4', 'FileExplorerContextMenus', $desktop4Ns)
    $entries = @(
        @{ Type = '*'; Id = 'OpenWithAortaFile' },
        @{ Type = 'Directory'; Id = 'OpenWithAortaDirectory' },
        @{ Type = 'Directory\Background'; Id = 'OpenWithAortaBackground' }
    )
    foreach ($entry in $entries) {
        $itemType = $Manifest.CreateElement('desktop5', 'ItemType', $desktop5Ns)
        $itemType.SetAttribute('Type', $entry.Type)
        $verb = $Manifest.CreateElement('desktop5', 'Verb', $desktop5Ns)
        $verb.SetAttribute('Id', $entry.Id)
        $verb.SetAttribute('Clsid', $ExplorerCommandClsid)
        [void]$itemType.AppendChild($verb)
        [void]$ctxMenus.AppendChild($itemType)
    }
    [void]$ctxExt.AppendChild($ctxMenus)
    [void]$extensions.AppendChild($ctxExt)

    $comExt = $Manifest.CreateElement('com', 'Extension', $comNs)
    $comExt.SetAttribute('Category', 'windows.comServer')
    $comServer = $Manifest.CreateElement('com', 'ComServer', $comNs)
    $surrogate = $Manifest.CreateElement('com', 'SurrogateServer', $comNs)
    $surrogate.SetAttribute('DisplayName', 'Aorta Explorer Command')
    $comClass = $Manifest.CreateElement('com', 'Class', $comNs)
    $comClass.SetAttribute('Id', $ExplorerCommandClsid)
    $comClass.SetAttribute('Path', $ExplorerCommandDllName)
    $comClass.SetAttribute('ThreadingModel', 'STA')
    [void]$surrogate.AppendChild($comClass)
    [void]$comServer.AppendChild($surrogate)
    [void]$comExt.AppendChild($comServer)
    [void]$extensions.AppendChild($comExt)
}

if ($ContextMenuDllPath -and -not $IncludeContextMenu) {
    throw 'Pass -IncludeContextMenu when specifying -ContextMenuDllPath.'
}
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

    Test-PeX64Binary -Path $exe -ExpectDll:$false -Label 'Aorta.exe'

    # Stage only installed payload files so Aorta uses its per-user data directory.
    Copy-Item -LiteralPath $exe -Destination $stage
    $repo = Join-Path $PSScriptRoot '..\..'
    foreach ($file in 'LICENSE-MIT', 'LICENSE-APACHE', 'THIRD-PARTY-NOTICES.md', 'CODE-OSS-NOTICES.md') {
        Copy-Item -LiteralPath (Join-Path $repo $file) -Destination $stage
    }
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Assets') -Destination $stage -Recurse

    if ($IncludeContextMenu) {
        if ($ContextMenuDllPath) {
            $dllItem = Get-Item -LiteralPath $ContextMenuDllPath
            if ($dllItem.PSIsContainer -or $dllItem.Extension -ine '.dll') {
                throw 'ContextMenuDllPath must point to a compiled x64 .dll.'
            }
            $dllPath = $dllItem.FullName
        } else {
            $dllPath = Build-ExplorerCommandDll -SourceDir (Join-Path $PSScriptRoot 'ExplorerCommand') -WorkDir $work
        }
        Test-PeX64Binary -Path $dllPath -ExpectDll:$true -Label $ExplorerCommandDllName
        Copy-Item -LiteralPath $dllPath -Destination (Join-Path $stage $ExplorerCommandDllName)

        $iconSource = Join-Path $repo 'brand\aorta.ico'
        if (Test-Path -LiteralPath $iconSource -PathType Leaf) {
            Copy-Item -LiteralPath $iconSource -Destination (Join-Path $stage 'Aorta.ico')
        }
    }

    $manifest = [xml]::new()
    $manifest.Load((Join-Path $PSScriptRoot 'AppxManifest.xml'))
    $manifest.Package.Identity.SetAttribute('Name', $PackageName)
    $manifest.Package.Identity.SetAttribute('Publisher', $Publisher)
    $manifest.Package.Identity.SetAttribute('Version', $PackageVersion.ToString())
    $manifest.Package.Properties.PublisherDisplayName = $PublisherDisplayName
    if ($IncludeContextMenu) {
        Add-ExplorerContextMenuManifest -Manifest $manifest
    }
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
