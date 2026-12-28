# Puts an .ico into a Windows program as icon group 1, so Explorer, the taskbar and the window
# (pkg/ui/win/shell_win.c) show it. Run it after stripping and before signing.
# Refuses to modify a PE that already carries an Authenticode signature (non-empty Security Directory).
#   tools\Set-ExeIcon.ps1 -Exe .blood\aorta-app.exe -Icon brand\aorta.ico
param([Parameter(Mandatory)][string]$Exe, [Parameter(Mandatory)][string]$Icon, [string]$VersionResource)
$ErrorActionPreference = 'Stop'
$exePath = (Resolve-Path -LiteralPath $Exe).ProviderPath
$ico = [IO.File]::ReadAllBytes((Resolve-Path -LiteralPath $Icon).ProviderPath)
if ($ico.Length -lt 6 -or [BitConverter]::ToUInt16($ico, 0) -ne 0 -or [BitConverter]::ToUInt16($ico, 2) -ne 1) {
    throw "Not an icon file: $Icon"
}
$count = [BitConverter]::ToUInt16($ico, 4)
if ($count -lt 1) { throw "Icon file contains no images: $Icon" }
$directoryEnd = [long]6 + [long]16 * [long]$count
if ($directoryEnd -gt $ico.Length) { throw "Icon directory is truncated: $Icon" }

# Refuse to modify a PE that already has a non-empty Authenticode Security Directory (data
# directory index 4): adding resources would invalidate the existing signature. Signing must run
# after Set-ExeIcon, never before it.
$pe = [IO.File]::ReadAllBytes($exePath)
if ($pe.Length -lt 0x40 -or [BitConverter]::ToUInt16($pe, 0) -ne 0x5A4D) {
    throw "Not a PE executable: $exePath"
}
$peOffset = [long][BitConverter]::ToInt32($pe, 0x3C)
if ($peOffset -lt 0x40 -or ($peOffset + 24) -gt $pe.Length) { throw "Invalid PE header offset in: $exePath" }
if ([BitConverter]::ToUInt32($pe, [int]$peOffset) -ne 0x00004550) { throw "Not a PE executable (missing PE signature): $exePath" }
$optionalHeaderOffset = $peOffset + 24
if (($optionalHeaderOffset + 2) -gt $pe.Length) { throw "PE optional header is truncated: $exePath" }
$optionalMagic = [BitConverter]::ToUInt16($pe, [int]$optionalHeaderOffset)
if ($optionalMagic -eq 0x10B) {
    $numberOfRvaOffset = $optionalHeaderOffset + 92
    $dataDirectoryOffset = $optionalHeaderOffset + 96
} elseif ($optionalMagic -eq 0x20B) {
    $numberOfRvaOffset = $optionalHeaderOffset + 108
    $dataDirectoryOffset = $optionalHeaderOffset + 112
} else {
    throw ("Unsupported PE optional-header magic 0x{0:X} in: {1}" -f $optionalMagic, $exePath)
}
if (($numberOfRvaOffset + 4) -gt $pe.Length) { throw "PE optional header is truncated: $exePath" }
$numberOfRvaAndSizes = [BitConverter]::ToUInt32($pe, [int]$numberOfRvaOffset)
if ($numberOfRvaAndSizes -gt 4) {
    $securityDirectoryOffset = $dataDirectoryOffset + (4 * 8)
    if (($securityDirectoryOffset + 8) -gt $pe.Length) { throw "PE data directories are truncated: $exePath" }
    $certificateOffset = [BitConverter]::ToUInt32($pe, [int]$securityDirectoryOffset)
    $certificateSize = [BitConverter]::ToUInt32($pe, [int]($securityDirectoryOffset + 4))
    if ($certificateOffset -ne 0 -or $certificateSize -ne 0) {
        throw "Refusing to modify '$exePath': it already has an Authenticode signature (Security Directory offset=$certificateOffset, size=$certificateSize)."
    }
}

if (-not ('Aorta.ExeResource' -as [type])) {
    Add-Type -Namespace Aorta -Name ExeResource -MemberDefinition @'
[DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
public static extern IntPtr BeginUpdateResourceW(string file, bool deleteExisting);
[DllImport("kernel32.dll", SetLastError = true)]
public static extern bool UpdateResourceW(IntPtr update, IntPtr type, IntPtr name, ushort language, byte[] data, uint size);
[DllImport("kernel32.dll", SetLastError = true)]
public static extern bool EndUpdateResourceW(IntPtr update, bool discard);
'@
}
function Assert-Win32 {
    param($Ok, [string]$What, [int]$ErrorCode)
    if (-not $Ok) {
        $message = $null
        try { $message = (New-Object ComponentModel.Win32Exception($ErrorCode)).Message } catch { $message = $null }
        if (-not $message) { $message = "Win32 error $ErrorCode" }
        throw "$What failed (Win32 error ${ErrorCode}): $message"
    }
}

# llvm-rc writes a 32-byte null header followed by the numeric RT_VERSION/1 record.
$versionBytes = $null
if ($VersionResource) {
    $res = [IO.File]::ReadAllBytes($VersionResource)
    if ($res.Length -lt 64 -or [BitConverter]::ToUInt32($res, 0) -ne 0 -or
        [BitConverter]::ToUInt32($res, 4) -ne 32 -or
        [BitConverter]::ToUInt32($res, 40) -ne 0x0010FFFF -or
        [BitConverter]::ToUInt32($res, 44) -ne 0x0001FFFF) {
        throw "Unexpected VERSIONINFO resource format: $VersionResource"
    }
    $versionSize = [BitConverter]::ToUInt32($res, 32)
    $versionOffset = 32L + [BitConverter]::ToUInt32($res, 36)
    $versionLanguage = [BitConverter]::ToUInt16($res, 54)
    if ($versionOffset -lt 64 -or $versionSize -eq 0 -or $versionOffset + $versionSize -gt $res.Length) {
        throw "Truncated VERSIONINFO resource: $VersionResource"
    }
    $versionBytes = New-Object byte[] -ArgumentList ([int]$versionSize)
    [Array]::Copy($res, [int]$versionOffset, $versionBytes, 0, [int]$versionSize)
}

$rtIcon = [IntPtr]3; $rtGroupIcon = [IntPtr]14
# The group is the .ico directory with each 4-byte file offset replaced by a 2-byte resource id.
$group = New-Object IO.MemoryStream
try {
    $group.Write($ico, 0, 6)
    $update = [Aorta.ExeResource]::BeginUpdateResourceW($exePath, $false)
    $beginError = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
    Assert-Win32 ($update -ne [IntPtr]::Zero) 'BeginUpdateResource' $beginError
    $done = $false
    try {
        for ($i = 0; $i -lt $count; $i++) {
            $entry = 6 + 16 * $i
            $size = [BitConverter]::ToUInt32($ico, $entry + 8)
            $offset = [BitConverter]::ToUInt32($ico, $entry + 12)
            if ($size -eq 0) { throw "Icon image $i has an empty payload: $Icon" }
            if ([uint64]$offset + [uint64]$size -gt [uint64]$ico.Length) {
                throw "Icon image $i (offset $offset, size $size) extends past the end of '$Icon' ($($ico.Length) bytes)."
            }
            $image = New-Object byte[] -ArgumentList ([int]$size)
            [Array]::Copy($ico, [int]$offset, $image, 0, [int]$size)
            $updatedImage = [Aorta.ExeResource]::UpdateResourceW($update, $rtIcon, [IntPtr]($i + 1), 0, $image, [uint32]$size)
            $imageError = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
            Assert-Win32 $updatedImage 'UpdateResource (image)' $imageError
            $group.Write($ico, $entry, 12)
            $group.Write([BitConverter]::GetBytes([uint16]($i + 1)), 0, 2)
        }
        $bytes = $group.ToArray()
        $updatedGroup = [Aorta.ExeResource]::UpdateResourceW($update, $rtGroupIcon, [IntPtr]1, 0, $bytes, [uint32]$bytes.Length)
        $groupError = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
        Assert-Win32 $updatedGroup 'UpdateResource (group)' $groupError
        if ($versionBytes) {
            $updatedVersion = [Aorta.ExeResource]::UpdateResourceW($update, [IntPtr]16, [IntPtr]1,
                $versionLanguage, $versionBytes, [uint32]$versionBytes.Length)
            $versionError = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
            Assert-Win32 $updatedVersion 'UpdateResource (version)' $versionError
        }
        $done = $true
    } finally {
        $ended = [Aorta.ExeResource]::EndUpdateResourceW($update, -not $done)
        $endError = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
        if ($done) { Assert-Win32 $ended 'EndUpdateResource' $endError }
    }
} finally {
    $group.Dispose()
}
Write-Output "Icon set: $exePath ($count sizes)"
