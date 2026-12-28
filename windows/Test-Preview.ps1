# Smoke tests for the existing Aorta CLI preview (no build, no source writes).
# Run from anywhere: powershell -NoProfile -ExecutionPolicy Bypass -File Aorta\windows\Test-Preview.ps1
[CmdletBinding()]
param(
    [string]$Exe
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

if ([string]::IsNullOrEmpty($Exe)) {
    $Exe = Join-Path $PSScriptRoot '..\.blood\aorta.exe'
}
if (-not (Test-Path -LiteralPath $Exe -PathType Leaf)) {
    throw "Aorta executable not found: $Exe"
}
$exePath = (Resolve-Path -LiteralPath $Exe).Path
$utf8 = New-Object System.Text.UTF8Encoding($false)
$script:Passed = 0
$script:Failed = 0
$script:Failures = New-Object System.Collections.Generic.List[string]

function ConvertTo-NativeArgument {
    param([Parameter(Mandatory = $true)][AllowEmptyString()][string]$Value)

    if ($Value.Length -gt 0 -and $Value -notmatch '[\s"]') {
        return $Value
    }

    $builder = New-Object System.Text.StringBuilder
    [void]$builder.Append([char]'"')
    $backslashes = 0
    foreach ($character in $Value.ToCharArray()) {
        if ($character -eq [char]'\') {
            $backslashes++
            continue
        }
        if ($character -eq [char]'"') {
            [void]$builder.Append([char]'\', (2 * $backslashes) + 1)
            [void]$builder.Append([char]'"')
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
        [void]$builder.Append([char]'\', 2 * $backslashes)
    }
    [void]$builder.Append([char]'"')
    return $builder.ToString()
}

function Invoke-AortaPreview {
    param(
        [Parameter(Mandatory = $true)][string]$ExePath,
        [Parameter(Mandatory = $true)][string[]]$Arguments,
        [Parameter(Mandatory = $true)][string]$WorkingDirectory
    )

    $quoted = foreach ($argument in $Arguments) {
        ConvertTo-NativeArgument -Value ([string]$argument)
    }

    $startInfo = New-Object System.Diagnostics.ProcessStartInfo
    $startInfo.FileName = $ExePath
    $startInfo.Arguments = @($quoted) -join ' '
    $startInfo.WorkingDirectory = $WorkingDirectory
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true

    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $startInfo
    $stdout = New-Object System.IO.MemoryStream
    try {
        if (-not $process.Start()) {
            throw "Could not start $ExePath"
        }
        # Read the raw stdout stream so no PowerShell text decoding can alter bytes.
        $stderrTask = $process.StandardError.ReadToEndAsync()
        $stdoutTask = $process.StandardOutput.BaseStream.CopyToAsync($stdout)
        $process.WaitForExit()
        $stdoutTask.Wait()
        $stderrTask.Wait()

        return [pscustomobject]@{
            ExitCode = $process.ExitCode
            Stdout   = $stdout.ToArray()
            Stderr   = [string]$stderrTask.Result
        }
    }
    finally {
        $stdout.Dispose()
        $process.Dispose()
    }
}

function Format-Bytes {
    param([byte[]]$Bytes)
    if ($null -eq $Bytes -or $Bytes.Length -eq 0) { return '<empty>' }
    return [System.BitConverter]::ToString($Bytes)
}

function Assert-BytesEqual {
    param(
        [byte[]]$Expected,
        [byte[]]$Actual,
        [string]$Label
    )
    if ($null -eq $Actual) { $Actual = [byte[]]@() }
    if ($Expected.Length -ne $Actual.Length) {
        throw "$Label length mismatch: expected $($Expected.Length) bytes, got $($Actual.Length). Expected $(Format-Bytes $Expected) Actual $(Format-Bytes $Actual)"
    }
    for ($i = 0; $i -lt $Expected.Length; $i++) {
        if ($Expected[$i] -ne $Actual[$i]) {
            throw "$Label differs at byte $i. Expected $(Format-Bytes $Expected) Actual $(Format-Bytes $Actual)"
        }
    }
}

function Assert-SourceUnchanged {
    param([string]$Path, [byte[]]$Before)
    Assert-BytesEqual -Expected $Before -Actual ([System.IO.File]::ReadAllBytes($Path)) -Label "Source file after run"
}

function Assert-Success {
    param([pscustomobject]$Result, [string]$Label)
    if ($Result.ExitCode -ne 0) {
        throw "$Label exited with $($Result.ExitCode). Stderr: $($Result.Stderr)"
    }
    if ($Result.Stderr.Length -ne 0) {
        throw "$Label wrote unexpected stderr: $($Result.Stderr)"
    }
}

function Test-Case {
    param([string]$Name, [scriptblock]$Body)
    try {
        $null = & $Body
        $script:Passed++
        Write-Host "[PASS] $Name"
    }
    catch {
        $script:Failed++
        $message = $_.Exception.Message
        $script:Failures.Add("$Name`: $message")
        Write-Host "[FAIL] $Name`: $message"
    }
}

$tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('Aorta Preview café 世界 ' + [guid]::NewGuid().ToString('N'))
[void][System.IO.Directory]::CreateDirectory($tempRoot)

Write-Host "Executable: $exePath"
Write-Host "Temporary directory: $tempRoot"

try {
    Test-Case -Name 'Unicode path, UTF-8 CRLF: first match only, byte-exact stdout, source unchanged' -Body {
        $file = Join-Path $tempRoot 'première 世界 🌲\café note.txt'
        [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($file))
        $originalBytes = $utf8.GetBytes("// café 世界 🌲`r`nlet value = `"beta`"`r`nbeta = true`r`n")
        $expectedBytes = $utf8.GetBytes("// café 世界 🌲`r`nlet value = `"gamma`"`r`nbeta = true`r`n")
        [System.IO.File]::WriteAllBytes($file, $originalBytes)

        $result = Invoke-AortaPreview -ExePath $exePath -Arguments @($file, 'beta', 'gamma') -WorkingDirectory $tempRoot
        Assert-Success -Result $result -Label 'preview'
        Assert-BytesEqual -Expected $expectedBytes -Actual $result.Stdout -Label 'stdout'
        Assert-SourceUnchanged -Path $file -Before $originalBytes
    }

    Test-Case -Name 'Unicode content and replacement with spaces, CRLF preserved, source unchanged' -Body {
        $file = Join-Path $tempRoot 'données 日本語\नमस्ते 🌍.txt'
        [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($file))
        $originalBytes = $utf8.GetBytes("पहली पंक्ति é`r`n🌲 दूसरी पंक्ति`r`n")
        $expectedBytes = $utf8.GetBytes("पहली पंक्ति é`r`nवृक्ष 🌳 दूसरी पंक्ति`r`n")
        [System.IO.File]::WriteAllBytes($file, $originalBytes)

        $result = Invoke-AortaPreview -ExePath $exePath -Arguments @($file, '🌲', 'वृक्ष 🌳') -WorkingDirectory $tempRoot
        Assert-Success -Result $result -Label 'preview'
        Assert-BytesEqual -Expected $expectedBytes -Actual $result.Stdout -Label 'stdout'
        Assert-SourceUnchanged -Path $file -Before $originalBytes
    }

    Test-Case -Name 'No match: stdout is unchanged source bytes, stderr reports No change, source unchanged' -Body {
        $file = Join-Path $tempRoot 'ascii and café\no match.txt'
        [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($file))
        $originalBytes = $utf8.GetBytes("alpha café`r`nbeta`r`n")
        [System.IO.File]::WriteAllBytes($file, $originalBytes)

        $result = Invoke-AortaPreview -ExePath $exePath -Arguments @($file, 'zzz-not-present', 'replacement') -WorkingDirectory $tempRoot
        if ($result.ExitCode -ne 0) {
            throw "preview exited with $($result.ExitCode). Stderr: $($result.Stderr)"
        }
        Assert-BytesEqual -Expected $originalBytes -Actual $result.Stdout -Label 'stdout'
        if ($result.Stderr.Trim() -ne 'No change') {
            throw "unexpected stderr: $($result.Stderr)"
        }
        Assert-SourceUnchanged -Path $file -Before $originalBytes
    }
}
finally {
    if ([System.IO.Directory]::Exists($tempRoot)) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force
    }
}

Write-Host "Summary: $($script:Passed) passed, $($script:Failed) failed"
if ($script:Failed -gt 0) {
    foreach ($failure in $script:Failures) {
        Write-Host "  $failure"
    }
    exit 1
}
exit 0
