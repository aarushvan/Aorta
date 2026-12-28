<#
.SYNOPSIS
Benchmarks the Aorta CLI literal-replacement preview on a deterministic temporary file.

.DESCRIPTION
Creates a temporary fixture, runs `aorta.exe FILE FIND REPLACEMENT` once per
warm-up and measured run, and reports wall time and peak working set for each
run. Every run must exit 0, write nothing to stderr, produce the exact expected
output bytes, and leave the input file unchanged. Temporary files are removed
before the script exits. Nothing is written to the repository.

.PARAMETER Executable
Path to aorta.exe. Defaults to ..\.blood\aorta.exe relative to this script.

.PARAMETER SizeBytes
Fixture size in bytes. Defaults to 1 MiB (1048576).

.PARAMETER Iterations
Number of measured runs. Defaults to 5.

.PARAMETER Warmup
Number of validated warm-up runs excluded from the statistics. Defaults to 1.

.PARAMETER Find
Literal text to replace. Defaults to "alpha".

.PARAMETER Replacement
Replacement text. Defaults to "omega-7".

.EXAMPLE
.\Measure-Preview.ps1

.EXAMPLE
.\Measure-Preview.ps1 -SizeBytes 64KB -Iterations 3 -Warmup 1
#>
[CmdletBinding()]
param(
    [string]$Executable = (Join-Path (Split-Path -Parent $PSScriptRoot) '.blood\aorta.exe'),
    [ValidateRange(1, 1073741824)]
    [long]$SizeBytes = 1MB,
    [ValidateRange(1, 1000)]
    [int]$Iterations = 5,
    [ValidateRange(0, 1000)]
    [int]$Warmup = 1,
    [ValidateNotNullOrEmpty()]
    [string]$Find = 'alpha',
    [AllowEmptyString()]
    [string]$Replacement = 'omega-7'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$invariant = [System.Globalization.CultureInfo]::InvariantCulture

# Process.PeakWorkingSet64 was unavailable in testing, so read the same
# high-water mark directly from the process handle while it is still open.
if ($null -eq ('AortaPreviewBench.NativeMemory' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;

namespace AortaPreviewBench {
    public static class NativeMemory {
        [StructLayout(LayoutKind.Sequential)]
        private struct PROCESS_MEMORY_COUNTERS {
            public uint cb;
            public uint PageFaultCount;
            public UIntPtr PeakWorkingSetSize;
            public UIntPtr WorkingSetSize;
            public UIntPtr QuotaPeakPagedPoolUsage;
            public UIntPtr QuotaPagedPoolUsage;
            public UIntPtr QuotaPeakNonPagedPoolUsage;
            public UIntPtr QuotaNonPagedPoolUsage;
            public UIntPtr PagefileUsage;
            public UIntPtr PeakPagefileUsage;
        }

        [DllImport("psapi.dll", SetLastError = true)]
        private static extern bool GetProcessMemoryInfo(
            IntPtr hProcess,
            out PROCESS_MEMORY_COUNTERS counters,
            uint size);

        public static long GetPeakWorkingSetBytes(IntPtr processHandle) {
            PROCESS_MEMORY_COUNTERS counters;
            counters.cb = (uint)Marshal.SizeOf(typeof(PROCESS_MEMORY_COUNTERS));
            if (!GetProcessMemoryInfo(processHandle, out counters, counters.cb)) {
                throw new Win32Exception(Marshal.GetLastWin32Error());
            }
            return (long)counters.PeakWorkingSetSize.ToUInt64();
        }
    }
}
'@
}

function Format-ByteAt {
    param(
        [byte[]]$Bytes,
        [int]$Index
    )
    if ($Index -lt 0 -or $Index -ge $Bytes.Length) { return 'end' }
    return '0x' + $Bytes[$Index].ToString('X2', $invariant)
}

function Get-BytesSha256 {
    param([byte[]]$Bytes)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $hash = $sha.ComputeHash($Bytes)
        return ([System.BitConverter]::ToString($hash)).Replace('-', '').ToLowerInvariant()
    } finally {
        $sha.Dispose()
    }
}

function Get-FileSha256 {
    param([string]$Path)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $stream = [System.IO.File]::OpenRead($Path)
    try {
        $hash = $sha.ComputeHash($stream)
        return ([System.BitConverter]::ToString($hash)).Replace('-', '').ToLowerInvariant()
    } finally {
        $stream.Dispose()
        $sha.Dispose()
    }
}

function Find-FirstBytes {
    param(
        [byte[]]$Haystack,
        [byte[]]$Needle
    )
    if ($Needle.Length -eq 0 -or $Haystack.Length -lt $Needle.Length) { return -1 }
    $lastStart = $Haystack.Length - $Needle.Length
    for ($i = 0; $i -le $lastStart; $i++) {
        if ($Haystack[$i] -ne $Needle[0]) { continue }
        $matched = $true
        for ($j = 1; $j -lt $Needle.Length; $j++) {
            if ($Haystack[$i + $j] -ne $Needle[$j]) {
                $matched = $false
                break
            }
        }
        if ($matched) { return $i }
    }
    return -1
}

function ConvertTo-NativeArgument {
    param([AllowEmptyString()][string]$Value)
    if ($Value.Length -gt 0 -and $Value -notmatch '[\s"]') { return $Value }

    $builder = New-Object System.Text.StringBuilder
    [void]$builder.Append('"')
    $backslashes = 0
    foreach ($character in $Value.ToCharArray()) {
        if ($character -eq [char]'\') {
            $backslashes++
            continue
        }
        if ($character -eq [char]'"') {
            if ($backslashes -gt 0) {
                [void]$builder.Append([char]'\', $backslashes * 2 + 1)
            }
            [void]$builder.Append('"')
            $backslashes = 0
            continue
        }
        if ($backslashes -gt 0) {
            [void]$builder.Append([char]'\', $backslashes)
            $backslashes = 0
        }
        [void]$builder.Append($character)
    }
    if ($backslashes -gt 0) {
        [void]$builder.Append([char]'\', $backslashes * 2)
    }
    [void]$builder.Append('"')
    return $builder.ToString()
}

function Get-Stats {
    param([double[]]$Values)
    $sorted = [double[]]@($Values | Sort-Object)
    $count = $sorted.Length
    if ($count % 2 -eq 1) {
        $median = $sorted[($count - 1) / 2]
    } else {
        $median = ($sorted[$count / 2 - 1] + $sorted[$count / 2]) / 2.0
    }
    $sum = 0.0
    foreach ($value in $sorted) { $sum += $value }
    return [pscustomobject]@{
        Min = $sorted[0]
        Median = $median
        Max = $sorted[$count - 1]
        Mean = $sum / $count
    }
}

function Invoke-PreviewRun {
    param(
        [string]$ExecutablePath,
        [string]$WorkingDirectory,
        [string]$InputPath,
        [string]$OutputPath,
        [string]$FindText,
        [string]$ReplacementText,
        [byte[]]$ExpectedBytes,
        [string]$ExpectedHash,
        [string]$InputHash,
        [int]$Index
    )

    $arguments = @(
        (ConvertTo-NativeArgument $InputPath),
        (ConvertTo-NativeArgument $FindText),
        (ConvertTo-NativeArgument $ReplacementText)
    ) -join ' '

    $startInfo = New-Object System.Diagnostics.ProcessStartInfo
    $startInfo.FileName = $ExecutablePath
    $startInfo.Arguments = $arguments
    $startInfo.WorkingDirectory = $WorkingDirectory
    $startInfo.UseShellExecute = $false
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true

    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $startInfo
    $outputStream = $null
    try {
        $outputStream = [System.IO.FileStream]::new(
            $OutputPath,
            [System.IO.FileMode]::Create,
            [System.IO.FileAccess]::Write,
            [System.IO.FileShare]::Read
        )

        $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
        if (-not $process.Start()) {
            throw "Could not start $ExecutablePath"
        }
        $processHandle = $process.Handle
        $stdoutTask = $process.StandardOutput.BaseStream.CopyToAsync($outputStream)
        $stderrTask = $process.StandardError.ReadToEndAsync()

        $process.WaitForExit()
        [void]$stdoutTask.GetAwaiter().GetResult()
        $stderr = $stderrTask.GetAwaiter().GetResult()
        $stopwatch.Stop()

        $exitCode = $process.ExitCode
        $peakBytes = [AortaPreviewBench.NativeMemory]::GetPeakWorkingSetBytes($processHandle)

        $outputStream.Dispose()
        $outputStream = $null

        if ($exitCode -ne 0) {
            throw "Run $Index exited with code $exitCode. stderr: $stderr"
        }
        if (-not [string]::IsNullOrEmpty($stderr)) {
            throw "Run $Index wrote to stderr: $stderr"
        }

        $actualBytes = [System.IO.File]::ReadAllBytes($OutputPath)
        $actualHash = Get-BytesSha256 $actualBytes
        if ($actualBytes.Length -ne $ExpectedBytes.Length -or $actualHash -ne $ExpectedHash) {
            $shorterLength = [Math]::Min($actualBytes.Length, $ExpectedBytes.Length)
            $firstDifference = -1
            for ($i = 0; $i -lt $shorterLength; $i++) {
                if ($actualBytes[$i] -ne $ExpectedBytes[$i]) {
                    $firstDifference = $i
                    break
                }
            }
            if ($firstDifference -lt 0) { $firstDifference = $shorterLength }
            $expectedByte = Format-ByteAt $ExpectedBytes $firstDifference
            $actualByte = Format-ByteAt $actualBytes $firstDifference
            throw ("Run {0} output validation failed: expected {1} bytes (SHA-256 {2}), got {3} bytes (SHA-256 {4}); first difference at byte {5} (expected {6}, actual {7})." -f `
                $Index,
                $ExpectedBytes.Length.ToString('N0', $invariant),
                $ExpectedHash,
                $actualBytes.Length.ToString('N0', $invariant),
                $actualHash,
                $firstDifference.ToString('N0', $invariant),
                $expectedByte,
                $actualByte)
        }

        $inputHashAfter = Get-FileSha256 $InputPath
        if ($inputHashAfter -ne $InputHash) {
            throw "Run $Index changed the input file (SHA-256 $InputHash -> $inputHashAfter)."
        }

        return [pscustomobject]@{
            Index = $Index
            TimeMs = $stopwatch.Elapsed.TotalMilliseconds
            PeakBytes = $peakBytes
            PeakMiB = $peakBytes / 1MB
        }
    } finally {
        if ($null -ne $outputStream) { $outputStream.Dispose() }
        $process.Dispose()
    }
}

$executablePath = [System.IO.Path]::GetFullPath($Executable)
if (-not [System.IO.File]::Exists($executablePath)) {
    throw "Aorta CLI not found: $executablePath. Build it with: ..\.tools\bin\blood.exe build aorta.main --dev -o .blood\aorta.exe"
}
$workingDirectory = [System.IO.Path]::GetDirectoryName($executablePath)

# A 64-byte ASCII line repeated to the exact requested size. The content is
# fixed across runs and machines, and every full line contains two matches.
$block = 'aorta preview 0123456789 alpha beta gamma delta alpha zeta'.PadRight(63, '.') + "`n"
if ([System.Text.Encoding]::ASCII.GetByteCount($block) -ne 64) {
    throw 'Internal error: fixture block must be exactly 64 ASCII bytes.'
}
$fullBlocks = [int][Math]::Floor([double]$SizeBytes / $block.Length)
$tailLength = [int]($SizeBytes % $block.Length)
$inputText = ($block * $fullBlocks) + $block.Substring(0, $tailLength)
$inputBytes = [System.Text.Encoding]::UTF8.GetBytes($inputText)
$inputText = $null
if ($inputBytes.Length -ne $SizeBytes) {
    throw "Internal error: generated $($inputBytes.Length) bytes instead of $SizeBytes."
}

$findBytes = [System.Text.Encoding]::UTF8.GetBytes($Find)
$replacementBytes = [System.Text.Encoding]::UTF8.GetBytes($Replacement)
$matchIndex = Find-FirstBytes $inputBytes $findBytes
if ($matchIndex -lt 0) {
    throw "The generated $SizeBytes-byte fixture does not contain the literal text '$Find'. Use a different -Find or a larger -SizeBytes."
}

$expectedLength = $inputBytes.Length - $findBytes.Length + $replacementBytes.Length
$expectedBytes = [byte[]]::new($expectedLength)
if ($matchIndex -gt 0) {
    [System.Array]::Copy($inputBytes, 0, $expectedBytes, 0, $matchIndex)
}
if ($replacementBytes.Length -gt 0) {
    [System.Array]::Copy($replacementBytes, 0, $expectedBytes, $matchIndex, $replacementBytes.Length)
}
$suffixLength = $inputBytes.Length - ($matchIndex + $findBytes.Length)
if ($suffixLength -gt 0) {
    [System.Array]::Copy($inputBytes, $matchIndex + $findBytes.Length, $expectedBytes, $matchIndex + $replacementBytes.Length, $suffixLength)
}
$expectedHash = Get-BytesSha256 $expectedBytes
$inputHash = Get-BytesSha256 $inputBytes

$tempDirectory = Join-Path ([System.IO.Path]::GetTempPath()) ('aorta-preview-' + [System.Guid]::NewGuid().ToString('N'))
[void][System.IO.Directory]::CreateDirectory($tempDirectory)
$inputPath = Join-Path $tempDirectory 'input-deterministic.txt'
$outputPath = Join-Path $tempDirectory 'preview-output.bin'

try {
    [System.IO.File]::WriteAllBytes($inputPath, $inputBytes)

    for ($run = 1; $run -le $Warmup; $run++) {
        [void](Invoke-PreviewRun -ExecutablePath $executablePath -WorkingDirectory $workingDirectory `
            -InputPath $inputPath -OutputPath $outputPath -FindText $Find -ReplacementText $Replacement `
            -ExpectedBytes $expectedBytes -ExpectedHash $expectedHash -InputHash $inputHash -Index $run)
    }

    $results = New-Object System.Collections.Generic.List[object]
    for ($run = 1; $run -le $Iterations; $run++) {
        $results.Add((Invoke-PreviewRun -ExecutablePath $executablePath -WorkingDirectory $workingDirectory `
            -InputPath $inputPath -OutputPath $outputPath -FindText $Find -ReplacementText $Replacement `
            -ExpectedBytes $expectedBytes -ExpectedHash $expectedHash -InputHash $inputHash -Index $run))
    }
} finally {
    if ([System.IO.Directory]::Exists($tempDirectory)) {
        Remove-Item -LiteralPath $tempDirectory -Recurse -Force -ErrorAction SilentlyContinue
    }
}

$times = [double[]]@($results | ForEach-Object { $_.TimeMs })
$peakMiB = [double[]]@($results | ForEach-Object { $_.PeakMiB })
$timeStats = Get-Stats $times
$peakStats = Get-Stats $peakMiB

Write-Output 'Aorta CLI preview benchmark'
Write-Output ('Executable : ' + $executablePath)
Write-Output ('Fixture    : {0} bytes ({1} MiB), deterministic, literal "{2}" -> "{3}", first match only' -f `
    ([long]$inputBytes.Length).ToString('N0', $invariant),
    ([double]$inputBytes.Length / 1MB).ToString('N3', $invariant),
    $Find,
    $Replacement)
Write-Output ('Warm-up    : {0} validated run(s), excluded from statistics' -f $Warmup)
Write-Output ('Measured   : {0} run(s); output bytes and unchanged input validated on every run' -f $Iterations)
Write-Output ''

Write-Output ('{0,3}  {1,15}  {2,22}' -f 'Run', 'Wall time (ms)', 'Peak working set (MiB)')
Write-Output ('{0,3}  {1,15}  {2,22}' -f '---', '-------------', '----------------------')
foreach ($result in $results) {
    Write-Output ('{0,3}  {1,15}  {2,22}' -f `
        $result.Index,
        $result.TimeMs.ToString('N3', $invariant),
        $result.PeakMiB.ToString('N3', $invariant))
}
Write-Output ''

Write-Output ('{0,-24} {1,11} {2,11} {3,11} {4,11}' -f 'Summary', 'Min', 'Median', 'Max', 'Mean')
Write-Output ('{0,-24} {1,11} {2,11} {3,11} {4,11}' -f 'Wall time (ms)', `
    $timeStats.Min.ToString('N3', $invariant),
    $timeStats.Median.ToString('N3', $invariant),
    $timeStats.Max.ToString('N3', $invariant),
    $timeStats.Mean.ToString('N3', $invariant))
Write-Output ('{0,-24} {1,11} {2,11} {3,11} {4,11}' -f 'Peak working set (MiB)', `
    $peakStats.Min.ToString('N3', $invariant),
    $peakStats.Median.ToString('N3', $invariant),
    $peakStats.Max.ToString('N3', $invariant),
    $peakStats.Mean.ToString('N3', $invariant))
Write-Output ''

Write-Output ('Expected output : {0} bytes, SHA-256 {1}' -f `
    ([long]$expectedBytes.Length).ToString('N0', $invariant), $expectedHash)
Write-Output ('Input unchanged : SHA-256 {0}' -f $inputHash)
Write-Output ('PASS: {0} measured run(s) and {1} warm-up run(s) validated.' -f $Iterations, $Warmup)
