<#
.SYNOPSIS
    Package a side-by-side Aorta Nightly Windows folder (and optional portable ZIP
    and Start Menu shortcut) from an already-built stable portable ZIP or folder
    WITHOUT modifying the original.

.DESCRIPTION
    Follows the Windows nightly markers in wip/v0.1.1-native-integration (app/release.blood):
      - Independent folder (default: <OutputDir>\Aorta Nightly)
      - Nightly marker file `nightly` beside Aorta.exe
      - Portable mode (default): keeps `portable` marker and rewrites the copied launcher
        (Aorta-Nightly.cmd and Aorta.cmd) to set AORTA_CHANNEL=nightly and
        AORTA_DATA_DIR=%~dp0data-nightly (inside setlocal so nothing leaks)
      - Non-portable mode (-NoPortable): omits `portable` marker so Aorta uses
        %LOCALAPPDATA%\Aorta Nightly, and clears any inherited AORTA_DATA_DIR inside
        the launcher's setlocal scope
      - Optional Start Menu shortcut with a distinct System.AppUserModel.ID
        (default: com.aorta.editor.nightly) via COM IPropertyStore
      - Never modifies the source archive/folder, never writes to %LOCALAPPDATA%\Aorta,
        and never overrides user/machine environment variables.

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File tools\Build-Nightly.ps1 `
        -Source dist\verified-011\Aorta-0.1.1-windows-x64.zip `
        -OutputDir dist\nightly\windows-x64

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File tools\Build-Nightly.ps1 `
        -Source dist\verified-011\Aorta-0.1.1-windows-x64.zip `
        -OutputDir "$env:LOCALAPPDATA\Programs" `
        -CreateStartMenuShortcut -Force
#>
[CmdletBinding()]
param(
    [string]$Source = '',

    [string]$OutputDir = '',

    [ValidateNotNullOrEmpty()]
    [string]$FolderName = 'Aorta Nightly',

    [ValidatePattern('^[A-Za-z0-9][A-Za-z0-9._-]*$')]
    [string]$AppUserModelId = 'com.aorta.editor.nightly',

    [ValidateNotNullOrEmpty()]
    [string]$ShortcutName = 'Aorta Nightly',

    [string]$ShortcutPath = '',

    [string]$Version = '',

    [switch]$NoPortable,

    [switch]$NoZip,

    [switch]$CreateStartMenuShortcut,

    [switch]$Force
)

$ErrorActionPreference = 'Stop'

$onWindows = ($PSVersionTable.PSEdition -ne 'Core') -or [bool]$IsWindows
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

$stableFolderNames = @('Aorta')
$stableAppUserModelIds = @('com.aorta.editor', 'Aorta', 'aarushvan.Aorta')

function Test-PathEqualOrChild {
    param(
        [Parameter(Mandatory = $true)][string]$Candidate,
        [Parameter(Mandatory = $true)][string]$Base
    )
    $cmp = if ($onWindows) { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
    $candFull = [IO.Path]::GetFullPath($Candidate).TrimEnd('\', '/')
    $baseFull = [IO.Path]::GetFullPath($Base).TrimEnd('\', '/')
    if ([string]::Equals($candFull, $baseFull, $cmp)) { return $true }
    $sep = [IO.Path]::DirectorySeparatorChar
    $altSep = [IO.Path]::AltDirectorySeparatorChar
    return $candFull.StartsWith($baseFull + $sep, $cmp) -or $candFull.StartsWith($baseFull + $altSep, $cmp)
}

function Get-FileSha256Hex {
    param([Parameter(Mandatory = $true)][string]$Path)
    $stream = [IO.File]::OpenRead($Path)
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $bytes = $sha.ComputeHash($stream)
        return ([BitConverter]::ToString($bytes) -replace '-', '').ToUpperInvariant()
    } finally {
        $sha.Dispose()
        $stream.Dispose()
    }
}

function Get-StreamSha256Hex {
    param([Parameter(Mandatory = $true)][IO.Stream]$Stream)
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $bytes = $sha.ComputeHash($Stream)
        return ([BitConverter]::ToString($bytes) -replace '-', '').ToUpperInvariant()
    } finally {
        $sha.Dispose()
    }
}

function Move-DirectorySafe {
    param(
        [Parameter(Mandatory = $true)][string]$SourcePath,
        [Parameter(Mandatory = $true)][string]$DestinationPath
    )
    try {
        Move-Item -LiteralPath $SourcePath -Destination $DestinationPath
    } catch [IO.IOException] {
        Copy-Item -LiteralPath $SourcePath -Destination $DestinationPath -Recurse -Force
        Remove-Item -LiteralPath $SourcePath -Recurse -Force
    }
}

function New-NightlyShortcut {
    param(
        [Parameter(Mandatory = $true)][string]$LinkPath,
        [Parameter(Mandatory = $true)][string]$TargetExe,
        [Parameter(Mandatory = $true)][string]$WorkingDirectory,
        [Parameter(Mandatory = $true)][string]$Description,
        [Parameter(Mandatory = $true)][string]$IconLocation,
        [Parameter(Mandatory = $true)][int]$IconIndex,
        [Parameter(Mandatory = $true)][string]$Aumid
    )

    if (-not ('AortaNightly.ShortcutWriter' -as [type])) {
        $shortcutSource = @'
using System;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;
using System.Text;

namespace AortaNightly {
    [ComImport]
    [Guid("00021401-0000-0000-C000-000000000046")]
    internal class ShellLink { }

    [ComImport]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    [Guid("000214F9-0000-0000-C000-000000000046")]
    internal interface IShellLinkW {
        void GetPath([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder pszFile, int cch, IntPtr pfd, uint fFlags);
        void GetIDList(out IntPtr ppidl);
        void SetIDList(IntPtr pidl);
        void GetDescription([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder pszName, int cch);
        void SetDescription([MarshalAs(UnmanagedType.LPWStr)] string pszName);
        void GetWorkingDirectory([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder pszDir, int cch);
        void SetWorkingDirectory([MarshalAs(UnmanagedType.LPWStr)] string pszDir);
        void GetArguments([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder pszArgs, int cch);
        void SetArguments([MarshalAs(UnmanagedType.LPWStr)] string pszArgs);
        void GetHotkey(out ushort pwHotkey);
        void SetHotkey(ushort wHotkey);
        void GetShowCmd(out int piShowCmd);
        void SetShowCmd(int iShowCmd);
        void GetIconLocation([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder pszIconPath, int cch, out int piIcon);
        void SetIconLocation([MarshalAs(UnmanagedType.LPWStr)] string pszIconPath, int iIcon);
        void SetRelativePath([MarshalAs(UnmanagedType.LPWStr)] string pszPathRel, uint dwReserved);
        void Resolve(IntPtr hwnd, uint fFlags);
        void SetPath([MarshalAs(UnmanagedType.LPWStr)] string pszFile);
    }

    [StructLayout(LayoutKind.Sequential, Pack = 4)]
    internal struct PropertyKey {
        public Guid FormatId;
        public uint PropertyId;

        public PropertyKey(Guid formatId, uint propertyId) {
            FormatId = formatId;
            PropertyId = propertyId;
        }
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct PropVariant {
        public ushort vt;
        public ushort wReserved1;
        public ushort wReserved2;
        public ushort wReserved3;
        public IntPtr ptr;
        public IntPtr ptr2;
    }

    [ComImport]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    [Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99")]
    internal interface IPropertyStore {
        [PreserveSig] int GetCount(out uint cProps);
        [PreserveSig] int GetAt(uint iProp, out PropertyKey pkey);
        [PreserveSig] int GetValue(ref PropertyKey key, out PropVariant pv);
        [PreserveSig] int SetValue(ref PropertyKey key, ref PropVariant pv);
        [PreserveSig] int Commit();
    }

    public static class ShortcutWriter {
        private const ushort VT_LPWSTR = 31;
        private static readonly PropertyKey PKEY_AppUserModel_ID =
            new PropertyKey(new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3"), 5);

        [DllImport("ole32.dll")]
        private static extern int PropVariantClear(ref PropVariant pvar);

        private static void ThrowIfFailed(int hr, string operation) {
            if (hr < 0) {
                throw new COMException(operation + " failed (0x" + hr.ToString("X8") + ").", hr);
            }
        }

        public static void CreateWithAppUserModelId(
            string linkPath,
            string targetExe,
            string workingDirectory,
            string description,
            string iconLocation,
            int iconIndex,
            string appUserModelId
        ) {
            object raw = new ShellLink();
            try {
                IShellLinkW link = (IShellLinkW)raw;
                link.SetPath(targetExe);
                link.SetWorkingDirectory(workingDirectory);
                link.SetDescription(description);
                if (!string.IsNullOrEmpty(iconLocation)) {
                    link.SetIconLocation(iconLocation, iconIndex);
                }

                IPropertyStore store = (IPropertyStore)raw;
                PropertyKey key = PKEY_AppUserModel_ID;
                PropVariant pv = new PropVariant();
                pv.vt = VT_LPWSTR;
                pv.ptr = Marshal.StringToCoTaskMemUni(appUserModelId);
                try {
                    ThrowIfFailed(store.SetValue(ref key, ref pv), "IPropertyStore.SetValue(AppUserModel.ID)");
                } finally {
                    PropVariantClear(ref pv);
                }
                ThrowIfFailed(store.Commit(), "IPropertyStore.Commit");

                IPersistFile persist = (IPersistFile)raw;
                persist.Save(linkPath, true);
            } finally {
                Marshal.ReleaseComObject(raw);
            }
        }

        public static string ReadAppUserModelId(string linkPath) {
            object raw = new ShellLink();
            try {
                IPersistFile persist = (IPersistFile)raw;
                persist.Load(linkPath, 0);

                IPropertyStore store = (IPropertyStore)raw;
                PropertyKey key = PKEY_AppUserModel_ID;
                PropVariant pv = new PropVariant();
                ThrowIfFailed(store.GetValue(ref key, out pv), "IPropertyStore.GetValue(AppUserModel.ID)");
                try {
                    if (pv.vt != VT_LPWSTR || pv.ptr == IntPtr.Zero) {
                        return string.Empty;
                    }
                    return Marshal.PtrToStringUni(pv.ptr) ?? string.Empty;
                } finally {
                    PropVariantClear(ref pv);
                }
            } finally {
                Marshal.ReleaseComObject(raw);
            }
        }
    }
}
'@
        Add-Type -TypeDefinition $shortcutSource -Language CSharp
    }

    $parent = Split-Path -Parent $LinkPath
    if ($parent -and -not (Test-Path -LiteralPath $parent -PathType Container)) {
        New-Item -ItemType Directory -Force -Path $parent | Out-Null
    }

    [AortaNightly.ShortcutWriter]::CreateWithAppUserModelId(
        $LinkPath,
        $TargetExe,
        $WorkingDirectory,
        $Description,
        $IconLocation,
        $IconIndex,
        $Aumid
    )

    $roundTrip = [AortaNightly.ShortcutWriter]::ReadAppUserModelId($LinkPath)
    if ($roundTrip -ne $Aumid) {
        throw "Shortcut AppUserModelID verification failed: expected '$Aumid', got '$roundTrip'."
    }
}

# Validate folder name, shortcut name, and AppUserModelID stay distinct from stable.
if ($FolderName -eq '.' -or $FolderName -eq '..' -or $FolderName -match '[\\/:*?"<>|]') {
    throw "Invalid -FolderName '$FolderName'. Must be a single directory name."
}
foreach ($stableName in $stableFolderNames) {
    if ($FolderName -ieq $stableName) {
        throw "-FolderName must be distinct from stable '$stableName'."
    }
}
if ($ShortcutName -match '[\\/:*?"<>|]' -or $ShortcutName -ieq 'Aorta') {
    throw "-ShortcutName must be a valid filename distinct from stable 'Aorta' (got: '$ShortcutName')."
}
foreach ($stableId in $stableAppUserModelIds) {
    if ($AppUserModelId -ieq $stableId) {
        throw "-AppUserModelId must be distinct from stable '$stableId'."
    }
}

if (-not $OutputDir) {
    $OutputDir = Join-Path (Join-Path (Join-Path $repoRoot 'dist') 'nightly') 'windows-x64'
}

if (-not $Source) {
    $candidates = New-Object System.Collections.Generic.List[string]
    foreach ($dir in @(
        (Join-Path (Join-Path $repoRoot 'dist') 'verified-011'),
        (Join-Path $repoRoot 'dist')
    )) {
        if (Test-Path -LiteralPath $dir -PathType Container) {
            Get-ChildItem -LiteralPath $dir -Filter 'Aorta-*-windows-x64.zip' -File -ErrorAction SilentlyContinue |
                Sort-Object Name -Descending |
                ForEach-Object { $candidates.Add($_.FullName) }
        }
    }
    $fallbackDir = Join-Path (Join-Path $repoRoot 'dist') 'windows-x64'
    if (Test-Path -LiteralPath (Join-Path $fallbackDir 'Aorta.exe') -PathType Leaf) {
        $candidates.Add($fallbackDir)
    }
    if ($candidates.Count -gt 0) {
        $Source = $candidates[0]
    }
}

if (-not $Source) {
    throw 'No stable portable ZIP or folder found. Pass -Source <path-to-zip-or-dir>.'
}
if (-not (Test-Path -LiteralPath $Source)) {
    throw "Source path does not exist: $Source"
}

$sourceResolved = (Resolve-Path -LiteralPath $Source).Path
$outputDirFull = [IO.Path]::GetFullPath($OutputDir)
$targetDir = Join-Path $outputDirFull $FolderName

# Guard against touching the source or any stable installation/data directory.
if (Test-PathEqualOrChild -Candidate $targetDir -Base $sourceResolved) {
    throw "Target directory '$targetDir' overlaps source '$sourceResolved'; refusing to modify original."
}
if (Test-PathEqualOrChild -Candidate $sourceResolved -Base $targetDir) {
    throw "Source '$sourceResolved' is inside target directory '$targetDir'; refusing to modify original."
}

$protectedDirs = New-Object System.Collections.Generic.List[string]
if ($env:LOCALAPPDATA) {
    $protectedDirs.Add((Join-Path $env:LOCALAPPDATA 'Aorta'))
    $protectedDirs.Add((Join-Path (Join-Path $env:LOCALAPPDATA 'Programs') 'Aorta'))
}
if ($env:APPDATA) {
    $protectedDirs.Add((Join-Path $env:APPDATA 'Aorta'))
}
if ($env:ProgramFiles) {
    $protectedDirs.Add((Join-Path $env:ProgramFiles 'Aorta'))
}
if (${env:ProgramFiles(x86)}) {
    $protectedDirs.Add((Join-Path ${env:ProgramFiles(x86)} 'Aorta'))
}
foreach ($protected in $protectedDirs) {
    if ($protected -and (Test-PathEqualOrChild -Candidate $targetDir -Base $protected)) {
        throw "Refusing to write nightly package inside stable directory: $protected"
    }
}

# Validate existing target directory before doing any work.
$existingNightlyDataBackup = $null
if (Test-Path -LiteralPath $targetDir) {
    if (-not (Test-Path -LiteralPath $targetDir -PathType Container)) {
        throw "Target path exists and is not a directory: $targetDir"
    }
    $existingItems = @(Get-ChildItem -LiteralPath $targetDir -Force)
    if ($existingItems.Count -gt 0) {
        if (-not $Force) {
            throw "Target folder already exists and is not empty: $targetDir (pass -Force to replace)"
        }
        $existingMarker = Join-Path $targetDir 'nightly'
        if (-not (Test-Path -LiteralPath $existingMarker -PathType Leaf)) {
            throw "Refusing to replace '$targetDir' without an existing 'nightly' marker file."
        }
    }
}

if (-not $Version) {
    $sourceLeaf = [IO.Path]::GetFileName($sourceResolved)
    if ($sourceLeaf -match '^Aorta-([0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z.\-]+)?)-windows-') {
        $Version = $Matches[1]
    } else {
        $pkgPath = Join-Path $repoRoot 'package.blood'
        if (Test-Path -LiteralPath $pkgPath -PathType Leaf) {
            $pkgText = Get-Content -LiteralPath $pkgPath -Raw
            if ($pkgText -match 'version\s*=\s*"([^"]+)"') {
                $Version = $Matches[1]
            }
        }
    }
    if (-not $Version) { $Version = '0.0.0' }
}

$workRoot = Join-Path ([IO.Path]::GetTempPath()) ('aorta-nightly-' + [Guid]::NewGuid().ToString('N'))
$extractRoot = Join-Path $workRoot 'extract'
$stageRoot = Join-Path $workRoot 'stage'
$stageApp = Join-Path $stageRoot $FolderName

Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

try {
    New-Item -ItemType Directory -Force -Path $extractRoot, $stageApp | Out-Null

    $sourceIsDir = Test-Path -LiteralPath $sourceResolved -PathType Container
    if ($sourceIsDir) {
        Write-Output "Copying stable app directory (read-only): $sourceResolved"
        Get-ChildItem -LiteralPath $sourceResolved -Force | ForEach-Object {
            Copy-Item -LiteralPath $_.FullName -Destination $extractRoot -Recurse -Force
        }
    } elseif ($sourceResolved.EndsWith('.zip', [StringComparison]::OrdinalIgnoreCase)) {
        Write-Output "Extracting stable portable ZIP (read-only): $sourceResolved"
        $zip = [IO.Compression.ZipFile]::OpenRead($sourceResolved)
        try {
            $extractFull = [IO.Path]::GetFullPath($extractRoot)
            foreach ($entry in $zip.Entries) {
                $rel = $entry.FullName.Replace('\', '/')
                if (-not $rel -or $rel.StartsWith('/') -or $rel -match '^[A-Za-z]:') {
                    throw "Unsafe absolute entry in source ZIP: $($entry.FullName)"
                }
                $segments = $rel.Split('/')
                if ($segments -contains '..') {
                    throw "Unsafe parent traversal entry in source ZIP: $($entry.FullName)"
                }
                $destPath = [IO.Path]::GetFullPath((Join-Path $extractRoot ($rel.Replace('/', [IO.Path]::DirectorySeparatorChar))))
                if (-not (Test-PathEqualOrChild -Candidate $destPath -Base $extractFull)) {
                    throw "ZIP entry escapes staging directory: $($entry.FullName)"
                }
                if ($rel.EndsWith('/')) {
                    New-Item -ItemType Directory -Force -Path $destPath | Out-Null
                    continue
                }
                $destParent = Split-Path -Parent $destPath
                if ($destParent -and -not (Test-Path -LiteralPath $destParent -PathType Container)) {
                    New-Item -ItemType Directory -Force -Path $destParent | Out-Null
                }
                [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $destPath, $true)
            }
        } finally {
            $zip.Dispose()
        }
    } else {
        throw "Unsupported -Source '$sourceResolved'. Expected a .zip archive or a folder containing Aorta.exe."
    }

    # Locate Aorta.exe inside the extracted payload (root or single top-level wrapper folder).
    $payloadDir = $null
    if (Test-Path -LiteralPath (Join-Path $extractRoot 'Aorta.exe') -PathType Leaf) {
        $payloadDir = $extractRoot
    } elseif (Test-Path -LiteralPath (Join-Path (Join-Path $extractRoot 'Aorta') 'Aorta.exe') -PathType Leaf) {
        $payloadDir = Join-Path $extractRoot 'Aorta'
    } else {
        $exeMatches = @(Get-ChildItem -LiteralPath $extractRoot -Filter 'Aorta.exe' -File -Recurse)
        if ($exeMatches.Count -ne 1) {
            throw "Expected exactly one Aorta.exe in source payload (found $($exeMatches.Count))."
        }
        $payloadDir = $exeMatches[0].Directory.FullName
    }

    Get-ChildItem -LiteralPath $payloadDir -Force | ForEach-Object {
        Copy-Item -LiteralPath $_.FullName -Destination $stageApp -Recurse -Force
    }

    $portableMode = -not $NoPortable
    $dataMode = if ($portableMode) { 'portable' } else { 'localappdata' }
    $dataDesc = if ($portableMode) { 'data-nightly' } else { '%LOCALAPPDATA%\Aorta Nightly' }

    # Write the `nightly` marker recognized by app/release.blood.
    $nightlyMarker = @(
        'Aorta Nightly side-by-side package',
        '',
        'channel=nightly',
        "app_user_model_id=$AppUserModelId",
        "data_mode=$dataMode",
        "data_dir=$dataDesc",
        "version=$Version",
        "source=$([IO.Path]::GetFileName($sourceResolved))",
        '',
        'This file marks this folder as the Aorta Nightly channel so it never shares',
        'settings, sessions, or recovery snapshots with stable Aorta.',
        ''
    ) -join "`r`n"
    [IO.File]::WriteAllText((Join-Path $stageApp 'nightly'), $nightlyMarker, $utf8NoBom)

    # Configure portable marker and launchers without overriding stable user data.
    $portableMarkerPath = Join-Path $stageApp 'portable'
    if ($portableMode) {
        $portableNote = @(
            'Aorta Nightly portable package',
            '',
            'Run Aorta.exe (or Aorta-Nightly.cmd) to start Aorta Nightly with settings,',
            'session state and recovery snapshots kept in the "data-nightly" folder beside',
            'the executable. Stable %LOCALAPPDATA%\Aorta is never modified or overridden.',
            'Keep this folder writable.',
            ''
        ) -join "`r`n"
        [IO.File]::WriteAllText($portableMarkerPath, $portableNote, $utf8NoBom)

        $launcher = @(
            '@echo off',
            'setlocal',
            'rem Aorta Nightly side-by-side launcher: isolated channel and data directory.',
            'set "AORTA_CHANNEL=nightly"',
            'set "AORTA_DATA_DIR=%~dp0data-nightly"',
            'start "" "%~dp0Aorta.exe" %*',
            'endlocal',
            ''
        ) -join "`r`n"
    } else {
        if (Test-Path -LiteralPath $portableMarkerPath -PathType Leaf) {
            Remove-Item -LiteralPath $portableMarkerPath -Force
        }

        $launcher = @(
            '@echo off',
            'setlocal',
            'rem Aorta Nightly side-by-side launcher: uses %LOCALAPPDATA%\Aorta Nightly.',
            'rem Clear AORTA_DATA_DIR inside setlocal so a stable override cannot leak in.',
            'set "AORTA_CHANNEL=nightly"',
            'set "AORTA_DATA_DIR="',
            'start "" "%~dp0Aorta.exe" %*',
            'endlocal',
            ''
        ) -join "`r`n"
    }

    [IO.File]::WriteAllText((Join-Path $stageApp 'Aorta-Nightly.cmd'), $launcher, $utf8NoBom)
    # Replace copied stable Aorta.cmd so it cannot point at %~dp0data either.
    $legacyLauncherPath = Join-Path $stageApp 'Aorta.cmd'
    if (Test-Path -LiteralPath $legacyLauncherPath -PathType Leaf) {
        [IO.File]::WriteAllText($legacyLauncherPath, $launcher, $utf8NoBom)
    }

    # Verify required nightly markers and that no launcher points to stable data.
    if (-not (Test-Path -LiteralPath (Join-Path $stageApp 'Aorta.exe') -PathType Leaf)) {
        throw 'Staged nightly folder is missing Aorta.exe.'
    }
    if (-not (Test-Path -LiteralPath (Join-Path $stageApp 'nightly') -PathType Leaf)) {
        throw 'Staged nightly folder is missing the nightly marker file.'
    }
    foreach ($cmdFile in @(Get-ChildItem -LiteralPath $stageApp -Filter '*.cmd' -File)) {
        $cmdText = [IO.File]::ReadAllText($cmdFile.FullName)
        if ($cmdText -match 'AORTA_DATA_DIR=%~dp0data"' -or $cmdText -match 'LOCALAPPDATA%\\Aorta"') {
            throw "Launcher '$($cmdFile.Name)' still references stable data directory."
        }
        if ($cmdText -notmatch 'set "AORTA_CHANNEL=nightly"') {
            throw "Launcher '$($cmdFile.Name)' is missing AORTA_CHANNEL=nightly."
        }
    }

    # Build and verify the portable nightly ZIP before swapping into OutputDir.
    New-Item -ItemType Directory -Force -Path $outputDirFull | Out-Null
    $stagedZip = $null
    $finalZip = $null
    if (-not $NoZip) {
        $zipName = "Aorta-Nightly-$Version-windows-x64.zip"
        $finalZip = Join-Path $outputDirFull $zipName
        if ([string]::Equals(
            [IO.Path]::GetFullPath($finalZip),
            $sourceResolved,
            $(if ($onWindows) { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal })
        )) {
            throw 'Output ZIP path matches -Source; refusing to overwrite original.'
        }
        if ((Test-Path -LiteralPath $finalZip) -and -not $Force) {
            throw "Output ZIP already exists: $finalZip (pass -Force to replace)"
        }
        $stagedZip = Join-Path $workRoot $zipName
        $entries = @(Get-ChildItem -LiteralPath $stageRoot -Recurse -File | Sort-Object FullName | ForEach-Object {
            $_.FullName.Substring($stageRoot.Length + 1).Replace('\', '/')
        })
        $outArchive = [IO.Compression.ZipFile]::Open($stagedZip, [IO.Compression.ZipArchiveMode]::Create)
        try {
            foreach ($entryName in $entries) {
                $full = Join-Path $stageRoot ($entryName.Replace('/', [IO.Path]::DirectorySeparatorChar))
                [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
                    $outArchive,
                    $full,
                    $entryName,
                    [IO.Compression.CompressionLevel]::Optimal
                )
            }
        } finally {
            $outArchive.Dispose()
        }

        # Verify every ZIP entry hash matches the staged directory.
        $verifyArchive = [IO.Compression.ZipFile]::OpenRead($stagedZip)
        try {
            if ($verifyArchive.Entries.Count -ne $entries.Count) {
                throw "Nightly ZIP entry count mismatch: expected $($entries.Count), got $($verifyArchive.Entries.Count)."
            }
            foreach ($entryName in $entries) {
                $entry = $verifyArchive.GetEntry($entryName)
                if (-not $entry) { throw "Missing nightly ZIP entry: $entryName" }
                $stream = $entry.Open()
                try { $actualHash = Get-StreamSha256Hex -Stream $stream }
                finally { $stream.Dispose() }
                $expectedHash = Get-FileSha256Hex -Path (Join-Path $stageRoot ($entryName.Replace('/', [IO.Path]::DirectorySeparatorChar)))
                if ($actualHash -ne $expectedHash) {
                    throw "Nightly ZIP content mismatch for entry: $entryName"
                }
            }
        } finally {
            $verifyArchive.Dispose()
        }
    }

    # Commit staged folder, preserving any existing data-nightly directory on -Force upgrades.
    if (Test-Path -LiteralPath $targetDir) {
        $existingDataNightly = Join-Path $targetDir 'data-nightly'
        if (Test-Path -LiteralPath $existingDataNightly -PathType Container) {
            $existingNightlyDataBackup = Join-Path $workRoot 'preserved-data-nightly'
            Move-DirectorySafe -SourcePath $existingDataNightly -DestinationPath $existingNightlyDataBackup
        }
        Remove-Item -LiteralPath $targetDir -Recurse -Force
    }
    Move-DirectorySafe -SourcePath $stageApp -DestinationPath $targetDir
    if ($existingNightlyDataBackup -and (Test-Path -LiteralPath $existingNightlyDataBackup -PathType Container)) {
        Move-DirectorySafe -SourcePath $existingNightlyDataBackup -DestinationPath (Join-Path $targetDir 'data-nightly')
        $existingNightlyDataBackup = $null
    }

    Write-Output "Packaged folder: $targetDir"
    Write-Output "  Nightly marker:    $(Join-Path $targetDir 'nightly')"
    Write-Output "  Data mode:         $dataMode ($dataDesc)"
    Write-Output "  AppUserModelID:    $AppUserModelId"

    if ($stagedZip -and $finalZip) {
        if (Test-Path -LiteralPath $finalZip) { Remove-Item -LiteralPath $finalZip -Force }
        try {
            Move-Item -LiteralPath $stagedZip -Destination $finalZip
        } catch [IO.IOException] {
            Copy-Item -LiteralPath $stagedZip -Destination $finalZip -Force
            Remove-Item -LiteralPath $stagedZip -Force
        }
        Write-Output "Packaged ZIP:    $finalZip"
    }

    # Optional Start Menu shortcut with distinct AppUserModelID.
    if ($CreateStartMenuShortcut -or $ShortcutPath) {
        if (-not $onWindows) {
            Write-Warning 'Skipping Start Menu shortcut creation: COM ShellLink/IPropertyStore requires Windows.'
        } else {
            $resolvedShortcut = if ($ShortcutPath) {
                [IO.Path]::GetFullPath($ShortcutPath)
            } else {
                $programs = [Environment]::GetFolderPath('Programs')
                if (-not $programs) { throw 'Could not resolve the current user Start Menu Programs folder.' }
                Join-Path $programs "$ShortcutName.lnk"
            }
            $exePath = Join-Path $targetDir 'Aorta.exe'
            $icoPath = Join-Path $targetDir 'Aorta.ico'
            $iconFile = if (Test-Path -LiteralPath $icoPath -PathType Leaf) { $icoPath } else { $exePath }
            New-NightlyShortcut `
                -LinkPath $resolvedShortcut `
                -TargetExe $exePath `
                -WorkingDirectory $targetDir `
                -Description "Aorta Nightly ($Version)" `
                -IconLocation $iconFile `
                -IconIndex 0 `
                -Aumid $AppUserModelId
            Write-Output "Shortcut:        $resolvedShortcut (AppUserModelID=$AppUserModelId)"
        }
    }
} finally {
    if ($existingNightlyDataBackup -and (Test-Path -LiteralPath $existingNightlyDataBackup -PathType Container)) {
        try {
            $restoreTarget = Join-Path $targetDir 'data-nightly'
            if ((Test-Path -LiteralPath $targetDir -PathType Container) -and -not (Test-Path -LiteralPath $restoreTarget)) {
                Move-Item -LiteralPath $existingNightlyDataBackup -Destination $restoreTarget
            }
        } catch {
            Write-Warning "Preserved data-nightly remains at: $existingNightlyDataBackup"
        }
    }
    if ((-not $existingNightlyDataBackup) -and (Test-Path -LiteralPath $workRoot)) {
        Remove-Item -LiteralPath $workRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}
