<#
.SYNOPSIS
Builds the Windows link adapter from local tools, then tests and builds Aorta.
.DESCRIPTION
Downloads and installs nothing. See README.md in this directory.
.PARAMETER BloodHome
Directory holding bin\blood.exe and share\blood. Default: $env:AORTA_BLOOD_HOME.
.PARAMETER LlvmHome
llvm-mingw directory holding bin\clang.exe. Default: $env:AORTA_LLVM_HOME.
.PARAMETER Go
Go command. Default: go from PATH.
.PARAMETER Test
Test engines to run: all (native, then vm), native, vm or none.
.PARAMETER Output
Executable to write. Relative paths start at the repository root.
.PARAMETER AdapterOnly
Build the adapter, print its path and stop.
.PARAMETER AllowUnpinned
Warn instead of failing when the Blood or clang version differs from the tested one.
#>
[CmdletBinding()]
param(
    [string]$BloodHome = $env:AORTA_BLOOD_HOME,
    [string]$LlvmHome = $env:AORTA_LLVM_HOME,
    [string]$Go = 'go',
    [ValidateSet('all', 'native', 'vm', 'none')][string]$Test = 'all',
    [string]$Output = '.blood/aorta.exe',
    [switch]$AdapterOnly,
    [switch]$AllowUnpinned
)
$ErrorActionPreference = 'Stop'
$bloodPin = 'blood 0.0.23 (#5451f8f8, store vintage #ce5d0f30)'
$clangPin = 'clang version 23.1.8 '

function Resolve-Tool($Root, $Relative, $Parameter, $Variable) {
    if (!$Root) { throw "Pass -$Parameter or set $Variable. See windows\toolchain\README.md." }
    $path = Join-Path $Root $Relative
    if (!(Test-Path -LiteralPath $path)) { throw "-$Parameter is wrong: $path does not exist." }
    (Resolve-Path -LiteralPath $path).ProviderPath
}

function Assert-Version($Name, $Actual, $Pin) {
    Write-Host "${Name}: $Actual"
    if ("$Actual".StartsWith($Pin)) { return }
    $message = "$Name differs from the tested version '$($Pin.Trim())'."
    if (!$AllowUnpinned) { throw "$message Pass -AllowUnpinned to try it anyway." }
    Write-Warning $message
}

function Invoke-BloodTest($Engine) {
    Write-Host "Testing with the $Engine engine"
    # Windows PowerShell turns redirected native stderr into error records.
    $ErrorActionPreference = 'Continue'
    $lines = & $blood test --engine $Engine 2>&1 | ForEach-Object {
        $line = if ($_ -is [Management.Automation.ErrorRecord]) { $_.TargetObject } else { $_ }
        "$line"
        Write-Host "$line"
    }
    $code = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    $pattern = 'picked=\d+ executed=(\d+) passed=(\d+) failed=(\d+) skipped=\d+ refused=(\d+)'
    $summary = [regex]::Match(($lines -join "`n"), $pattern)
    if (!$summary.Success) { throw "$Engine tests gave no summary (exit $code)." }
    $executed, $passed, $failed, $refused = 1..4 | ForEach-Object { [int]$summary.Groups[$_].Value }
    if (!$executed -or $failed -or $passed -ne $executed) { throw "$Engine tests failed (exit $code)." }
    # The VM exits nonzero for tests that need native code. Allow only those:
    # Blood also reports tests that do not compile as refused.
    $expected = 0
    if ($Engine -eq 'vm') {
        $expected = @($lines -match '^refused .*: host effects require native execution$').Count
    }
    if ($refused -ne $expected) {
        $other = @($lines -match '^refused ' -notmatch ': host effects require native execution$') -join "`n"
        throw "$Engine tests: $($refused - $expected) unexpected refusals (exit $code).`n$other"
    }
    if ($code -and !$refused) { throw "$Engine tests exited $code." }
}

$blood = Resolve-Tool $BloodHome 'bin\blood.exe' 'BloodHome' 'AORTA_BLOOD_HOME'
$clang = Resolve-Tool $LlvmHome 'bin\clang.exe' 'LlvmHome' 'AORTA_LLVM_HOME'
if (!(Get-Command $Go -ErrorAction SilentlyContinue)) { throw "Go was not found. Install it or pass -Go." }

$repo = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..')).ProviderPath
$adapterDir = Join-Path $repo '.blood\toolchain'
$adapter = Join-Path $adapterDir 'link.exe'

# Settings from the calling shell must not change the result. All are restored.
$saved = @{}
$clear = @(Get-ChildItem Env: | Where-Object Name -like 'BLOOD_*' | ForEach-Object Name)
$clear += 'COMPILER_PATH', 'GCC_EXEC_PREFIX', 'CPATH', 'LIBRARY_PATH', 'SDKROOT'
$set = @{
    GOTOOLCHAIN = 'local'; GOPROXY = 'off'; GO111MODULE = 'off'
    GOOS = 'windows'; GOARCH = 'amd64'; CGO_ENABLED = '0'
}
foreach ($name in @($clear) + @($set.Keys) + 'BLOOD_CC') {
    $saved[$name] = [Environment]::GetEnvironmentVariable($name)
}
Push-Location -LiteralPath $repo
try {
    foreach ($name in $clear) { [Environment]::SetEnvironmentVariable($name, $null) }
    foreach ($name in $set.Keys) { [Environment]::SetEnvironmentVariable($name, $set[$name]) }

    Assert-Version 'Blood' (& $blood --version | Select-Object -First 1) $bloodPin
    Assert-Version 'clang' (& $clang --version | Select-Object -First 1) $clangPin

    New-Item -ItemType Directory -Force $adapterDir | Out-Null
    & $clang --target=x86_64-w64-windows-gnu -c (Join-Path $PSScriptRoot 'abi.s') -o (Join-Path $adapterDir 'abi.o')
    if ($LASTEXITCODE) { throw 'ABI bridge failed.' }
    & $Go build -trimpath -o $adapter (Join-Path $PSScriptRoot 'link.go')
    if ($LASTEXITCODE) { throw 'Link adapter failed.' }
    Copy-Item -Recurse -Force (Join-Path $PSScriptRoot 'include') $adapterDir
    # WriteAllText writes UTF-8 without a byte order mark.
    [IO.File]::WriteAllText((Join-Path $adapterDir 'clang.path'), $clang)
    Write-Host "Link adapter: $adapter"
    if ($AdapterOnly) { return }

    $env:BLOOD_CC = $adapter
    if ($Test -in 'all', 'native') { Invoke-BloodTest 'native' }
    if ($Test -in 'all', 'vm') { Invoke-BloodTest 'vm' }

    $target = [IO.Path]::GetFullPath([IO.Path]::Combine($repo, $Output))
    New-Item -ItemType Directory -Force (Split-Path $target) | Out-Null
    & $blood build aorta.main --dev -o $Output
    if ($LASTEXITCODE) { throw 'Aorta build failed.' }
    Write-Host "Built $target"
    Write-Host "SHA-256 $((Get-FileHash -LiteralPath $target).Hash)"
} finally {
    Pop-Location
    foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
}
