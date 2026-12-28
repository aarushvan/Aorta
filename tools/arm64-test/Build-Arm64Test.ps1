#requires -Version 5.1
<#
.SYNOPSIS
Builds a Windows ARM64 test executable of Aorta with pinned Blood and llvm-mingw.

.DESCRIPTION
Test-only, isolated build recipe. It does not change the checkout's live build
scripts or toolchain: the link adapter, ABI object, headers, compiler cache and
database all go under -OutputDirectory. The generated executable is a --dev
build targeting aarch64-pc-windows-msvc, linked against the aarch64 MinGW
runtime and the Windows system libraries Blood asks for.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Source,
    [Parameter(Mandatory)][string]$Harness,
    [Parameter(Mandatory)][string]$BloodHome,
    [Parameter(Mandatory)][string]$LlvmHome,
    [Parameter(Mandatory)][string]$OutputDirectory,
    [string]$ExpectedVersion = '0.1.2',
    [string]$Go = 'go'
)
$ErrorActionPreference = 'Stop'

$bloodPin = 'blood 0.0.23 '
$clangPin = 'clang version 23.1.8 '

function Resolve-Required($Path, $Label) {
    if (!$Path -or !(Test-Path -LiteralPath $Path)) { throw "$Label not found: '$Path'" }
    (Resolve-Path -LiteralPath $Path).ProviderPath
}

$source = Resolve-Required $Source 'Source directory'
$harness = Resolve-Required $Harness 'Harness directory'
$bloodHome = Resolve-Required $BloodHome 'BloodHome'
$llvmHome = Resolve-Required $LlvmHome 'LlvmHome'
$blood = Resolve-Required (Join-Path $bloodHome 'bin\blood.exe') 'Blood compiler'
$clang = Resolve-Required (Join-Path $llvmHome 'bin\clang.exe') 'ARM64 clang'
if (!(Get-Command $Go -ErrorAction SilentlyContinue)) { throw "Go was not found ('$Go'); it is needed only to build the link adapter." }

$package = Get-Content -Raw -LiteralPath (Join-Path $source 'package.blood')
$match = [regex]::Match($package, '(?m)^\s*version:\s*"([^"]+)"')
if (!$match.Success) { throw 'Could not read version from source package.blood' }
if ($match.Groups[1].Value -ne $ExpectedVersion) {
    throw "Source package version is '$($match.Groups[1].Value)', expected '$ExpectedVersion'."
}

$output = [IO.Path]::GetFullPath($OutputDirectory)
$adapterDir = Join-Path $output 'toolchain'
$cacheDir = Join-Path $output 'cache'
$dbDir = Join-Path $output 'db'
$exe = Join-Path $output 'Aorta-arm64-test.exe'
New-Item -ItemType Directory -Force $adapterDir, $cacheDir, $dbDir | Out-Null
if (Test-Path -LiteralPath $exe) { Remove-Item -LiteralPath $exe -Force }

$bloodVersion = (& $blood --version 2>&1 | Select-Object -First 1 | ForEach-Object { "$_" }).Trim()
$clangVersion = (& $clang --version 2>&1 | Select-Object -First 1 | ForEach-Object { "$_" }).Trim()
Write-Host "Blood: $bloodVersion"
Write-Host "clang: $clangVersion"
if (!$bloodVersion.StartsWith($bloodPin)) { throw "Blood differs from the pinned '$($bloodPin.Trim())': $bloodVersion" }
if (!$clangVersion.StartsWith($clangPin)) { throw "clang differs from the pinned '$($clangPin.Trim())': $clangVersion" }

$adapter = Join-Path $adapterDir 'link.exe'
$abi = Join-Path $adapterDir 'abi.o'
$goEnv = @{
    GOOS = 'windows'; GOARCH = 'arm64'; CGO_ENABLED = '0'
    GO111MODULE = 'off'; GOPROXY = 'off'; GOTOOLCHAIN = 'local'
}
$savedGo = @{}
foreach ($name in $goEnv.Keys) { $savedGo[$name] = [Environment]::GetEnvironmentVariable($name) }
try {
    foreach ($name in $goEnv.Keys) { [Environment]::SetEnvironmentVariable($name, $goEnv[$name]) }
    & $clang --target=aarch64-w64-windows-gnu -c (Join-Path $harness 'abi.s') -o $abi
    if ($LASTEXITCODE) { throw "ARM64 ABI bridge failed (exit $LASTEXITCODE)." }
    & $Go build -trimpath -o $adapter (Join-Path $harness 'link.go')
    if ($LASTEXITCODE) { throw "ARM64 link adapter build failed (exit $LASTEXITCODE)." }
} finally {
    foreach ($name in $savedGo.Keys) { [Environment]::SetEnvironmentVariable($name, $savedGo[$name]) }
}
Copy-Item -Recurse -Force (Join-Path $harness 'include') $adapterDir
[IO.File]::WriteAllText((Join-Path $adapterDir 'clang.path'), $clang)
Write-Host "Link adapter: $adapter"

# Start from a clean Blood environment; inherited flags must not change the result.
foreach ($name in @(Get-ChildItem Env: | Where-Object Name -like 'BLOOD_*' | ForEach-Object Name)) {
    Remove-Item "Env:$name" -ErrorAction SilentlyContinue
}
$env:BLOOD_CC = $adapter
$env:BLOOD_CACHE_DIR = $cacheDir

Push-Location -LiteralPath $source
try {
    Write-Host 'Building aorta.app.main for aarch64-pc-windows-msvc (--dev)...'
    & $blood build aorta.app.main --dev --target=aarch64-pc-windows-msvc --db $dbDir -o $exe
    $code = $LASTEXITCODE
} finally {
    Pop-Location
}
if ($code) { throw "Blood ARM64 build failed (exit $code)." }
if (!(Test-Path -LiteralPath $exe -PathType Leaf)) { throw "Blood reported success but '$exe' is missing." }

$file = Get-Item -LiteralPath $exe
$sha = (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash.ToLowerInvariant()
Write-Host "Built: $($file.FullName)"
Write-Host "Size: $($file.Length) bytes"
Write-Host "SHA-256: $sha"
