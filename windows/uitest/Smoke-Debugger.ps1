#requires -Version 5.1
<#
Smoke-Debugger.ps1 - real debugger UI smoke test for Aorta using lldb-dap on a small C program.

Run from the repo root after building .blood\aorta-app.exe:
    powershell -NoProfile -ExecutionPolicy Bypass -File Aorta\windows\uitest\Smoke-Debugger.ps1

What it does:
  * Compiles a small C fixture with the llvm-mingw clang next to lldb-dap.exe.
  * Writes .vscode/launch.json pointing at that program and starts Aorta with
    AORTA_LLDB_DAP set to lldb-dap.exe.
  * Opens the C file through Quick Open, toggles a breakpoint with F9, opens the Run and Debug
    sidebar, starts with F5 and checks that the session stops on the breakpoint with readable
    locals (a = 40, b = 2). F10 steps over; sum = 42 and the call stack line moves. The Debug
    Console evaluates `sum`; F5 continues to the program's output and exit code 0.
  * Closes the window and asserts no lldb-dap or fixture process was left behind.

Options: -Exe <path>, -Test <names>, -List, -Keep.
#>
[CmdletBinding()]
param(
    [string]$Exe,
    [string[]]$Test = @(),
    [switch]$List,
    [switch]$Keep
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'AortaUiDriver.ps1')

$script:AllCases = @('debug-lldb-dap')
if ($List) { $script:AllCases | ForEach-Object { Write-Output $_ }; return }

Assert-AortaUiSmokeOptIn

if ([string]::IsNullOrWhiteSpace($Exe)) { $Exe = Join-Path $PSScriptRoot '..\..\.blood\aorta-app.exe' }
if (-not (Test-Path -LiteralPath $Exe -PathType Leaf)) {
    throw "Editor executable not found: $Exe. Build aorta-app.exe first or pass -Exe <path>."
}
$script:Exe = (Resolve-Path -LiteralPath $Exe).Path

$selected = if ($Test.Count -gt 0) { $Test } else { $script:AllCases }
foreach ($name in $selected) {
    if ($script:AllCases -notcontains $name) { throw "Unknown test '$name'. Known: $($script:AllCases -join ', ')" }
}

$script:RepoRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..')).Path
$script:ScratchRoot = Split-Path -Parent $script:RepoRoot
$script:LlvmBin = Join-Path $script:ScratchRoot '.tools\llvm-full\llvm-mingw-20261215-ucrt-x86_64\bin'
$script:LldbDap = Join-Path $script:LlvmBin 'lldb-dap.exe'
$script:Clang = Join-Path $script:LlvmBin 'clang.exe'
if (-not (Test-Path -LiteralPath $script:LldbDap -PathType Leaf)) { throw "lldb-dap.exe not found at $($script:LldbDap)" }
if (-not (Test-Path -LiteralPath $script:Clang -PathType Leaf)) { throw "clang.exe not found at $($script:Clang)" }

$script:Utf8 = New-Object System.Text.UTF8Encoding($false)
$script:Source = @'
#include <stdio.h>

int add(int a, int b) {
    int sum = a + b;
    return sum;
}

int main(void) {
    int result = add(40, 2);
    printf("result=%d\n", result);
    return 0;
}
'@
$script:LaunchJson = @'
{
  "version": "0.2.0",
  "configurations": [
    {
      "name": "Debug C fixture",
      "type": "lldb-dap",
      "request": "launch",
      "program": "${workspaceFolder}/main.exe",
      "args": [],
      "cwd": "${workspaceFolder}",
      "stopOnEntry": false
    }
  ]
}
'@

function Get-Title {
    param([Parameter(Mandatory)]$Session)
    return [string](Get-AortaWindowInfo -Session $Session).Title
}

function Wait-Title {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Expected, [int]$TimeoutMs = 8000)
    [void](Wait-UiUntil -TimeoutMs $TimeoutMs -What "window title [$Expected]" -Condition {
        if ((Get-Title -Session $Session) -ceq $Expected) { return $true }
        return $false
    })
    Assert-NoForeground -Session $Session
}

function Assert-NoForeground {
    param([Parameter(Mandatory)]$Session)
    $fg = [AortaUiNative]::GetForegroundWindow()
    if ($fg -eq $Session.Hwnd) { throw "Focus check failed: the editor window (pid $($Session.Pid)) became the foreground window." }
}

function Wait-Node {
    param([Parameter(Mandatory)]$Session, [string]$Name, [string]$Pattern, [string]$ControlType = '', [int]$TimeoutMs = 8000)
    $find = @{ Session = $Session; AllowMissing = $true }
    if ($PSBoundParameters.ContainsKey('Name')) { $find.Name = $Name }
    if ($PSBoundParameters.ContainsKey('Pattern')) { $find.Pattern = $Pattern }
    if ($ControlType) { $find.ControlType = $ControlType }
    $what = if ($PSBoundParameters.ContainsKey('Name')) { "UIA node [$Name]" } else { "UIA node matching /$Pattern/" }
    return (Wait-UiUntil -TimeoutMs $TimeoutMs -What $what -Condition {
        $n = Find-AortaNode @find
        if ($null -ne $n) { return $n }
        return $false
    })
}

function Wait-NodeGone {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Name, [string]$ControlType = '', [int]$TimeoutMs = 5000)
    [void](Wait-UiUntil -TimeoutMs $TimeoutMs -What "UIA node [$Name] to disappear" -Condition {
        $find = @{ Session = $Session; Name = $Name; AllowMissing = $true }
        if ($ControlType) { $find.ControlType = $ControlType }
        $n = Find-AortaNode @find
        return ($null -eq $n)
    })
}

function Wait-StatusText {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Text, [int]$TimeoutMs = 5000)
    [void](Wait-UiUntil -TimeoutMs $TimeoutMs -What "status [$Text]" -Condition {
        $t = Find-AortaNode -Session $Session -Name $Text -ControlType 'Text' -AllowMissing
        if ($null -ne $t) { return $t }
        $b = Find-AortaNode -Session $Session -Name $Text -ControlType 'Button' -AllowMissing
        if ($null -ne $b) { return $b }
        return $false
    })
}

function Invoke-Button {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Name, [int]$Index = 0)
    $node = Wait-UiUntil -TimeoutMs 8000 -What "button [$Name] #$Index" -Condition {
        $n = Find-AortaNode -Session $Session -Name $Name -ControlType 'Button' -Index $Index -AllowMissing
        if ($null -ne $n) { return $n }
        return $false
    }
    [void](Invoke-AortaNode -Session $Session -Node $node)
}

function Get-Orphans {
    param([string]$Root, [int[]]$KnownLldb)
    $out = @()
    try {
        $procs = @(Get-CimInstance Win32_Process -ErrorAction Stop | Where-Object {
            ($_.Name -ieq 'lldb-dap.exe' -and ($KnownLldb -notcontains [int]$_.ProcessId)) -or
            ($_.Name -ieq 'main.exe' -and $_.ExecutablePath -and $_.ExecutablePath.StartsWith($Root, [StringComparison]::OrdinalIgnoreCase))
        })
        foreach ($p in $procs) { $out += "$($p.Name) pid=$($p.ProcessId)" }
    } catch { }
    return $out
}

# ---------------------------------------------------------------------------------------------
# Cases
# ---------------------------------------------------------------------------------------------

function Test-DebugLldbDap {
    $stamp = [Guid]::NewGuid().ToString('N').Substring(0, 10)
    $dir = Join-Path ([IO.Path]::GetTempPath()) "aorta-uitest-debug-$stamp"
    [void](New-Item -ItemType Directory -Force -Path (Join-Path $dir '.vscode'))
    $dataDir = Join-Path ([IO.Path]::GetTempPath()) "aorta-uitest-debug-data-$stamp"
    [void](New-Item -ItemType Directory -Force -Path $dataDir)
    # Workspace Trust: the fixture folder is trusted in this disposable data folder, as a user
    # who trusts the folder would have it; otherwise F5 would stop at the trust dialog.
    $escapedDir = $dir.Replace('\', '\\')
    $trustJson = '{"version":1,"entries":[{"scheme":"file","authority":"","path":"' + $escapedDir + '","query":"","fragment":""}],"window_key":"","has_empty_answer":false,"empty_answer":false,"banner_dismissed":false,"startup_prompt_shown":false,"accepts_out_of_workspace_files":false}'
    [IO.File]::WriteAllText((Join-Path $dataDir 'trust.json'), $trustJson, (New-Object System.Text.UTF8Encoding($false)))
    $s = $null
    $knownLldb = @()
    try {
        $src = Join-Path $dir 'main.c'
        $exe = Join-Path $dir 'main.exe'
        [IO.File]::WriteAllText($src, $script:Source, $script:Utf8)
        [IO.File]::WriteAllText((Join-Path $dir '.vscode\launch.json'), $script:LaunchJson, $script:Utf8)
        $compileOut = & $script:Clang '-g' '-O0' '-o' $exe $src 2>&1
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $exe -PathType Leaf)) {
            throw "clang failed ($LASTEXITCODE): $($compileOut -join ' ')"
        }
        $knownLldb = @(Get-Process -Name 'lldb-dap' -ErrorAction SilentlyContinue | ForEach-Object { $_.Id })

        $s = Start-AortaApp -Exe $script:Exe -Arguments @($dir) -WorkingDirectory $dir -TimeoutMs 20000 -ReadyTimeoutMs 6000 -NoActivate -Environment @{ AORTA_LLDB_DAP = $script:LldbDap; AORTA_DATA_DIR = $dataDir }
        Wait-Title $s 'Welcome - Aorta'
        Assert-NoForeground $s

        # Open main.c through Quick Open.
        Send-AortaChord -Session $s -Key 'p' -Modifiers @('ctrl')
        [void](Wait-Node $s -Name 'Find' -ControlType 'Edit')
        Send-AortaText -Session $s -Text 'main.c'
        [void](Wait-Node $s -Name 'main.c' -ControlType 'Button')
        Send-AortaKey -Session $s -Key 'Enter'
        Wait-NodeGone $s -Name 'Find' -ControlType 'Edit'
        Wait-Title $s 'main.c - Aorta'
        Wait-StatusText $s 'Ln 1, Col 1'

        # Go to line 4 (int sum = a + b;) and toggle a breakpoint with F9.
        Send-AortaChord -Session $s -Key 'g' -Modifiers @('ctrl')
        [void](Wait-Node $s -Name 'Find' -ControlType 'Edit')
        Send-AortaText -Session $s -Text '4'
        Send-AortaKey -Session $s -Key 'Enter'
        Wait-StatusText $s 'Ln 4, Col 1'
        Send-AortaChord -Session $s -Key 'F9' -Modifiers @()
        Wait-StatusText $s 'Breakpoint added at line 4'

        # Run and Debug side bar: launch config picker and Start are visible.
        Invoke-Button $s 'Run and Debug'
        [void](Wait-Node $s -Name 'Debug C fixture' -ControlType 'Button' -TimeoutMs 6000)
        [void](Wait-Node $s -Name 'Start' -ControlType 'Button' -TimeoutMs 6000)
        [void](Wait-Node $s -Pattern 'main\.c:4' -TimeoutMs 6000)

        # F5 starts the real lldb-dap session and stops on the breakpoint.
        Send-AortaChord -Session $s -Key 'F5' -Modifiers @()
        [void](Wait-Node $s -Name 'Continue' -ControlType 'Button' -TimeoutMs 20000)
        # Locals are drawn as separate name / = / value / type cells: a = 40, b = 2.
        [void](Wait-Node $s -Name 'a' -ControlType 'Text' -TimeoutMs 20000)
        [void](Wait-Node $s -Name '40' -ControlType 'Text' -TimeoutMs 15000)
        [void](Wait-Node $s -Name 'b' -ControlType 'Text' -TimeoutMs 15000)
        [void](Wait-Node $s -Name '2' -ControlType 'Text' -TimeoutMs 15000)
        [void](Wait-Node $s -Pattern 'add, main\.c:4' -ControlType 'Button' -TimeoutMs 15000)
        [void](Wait-Node $s -Name 'Step Over' -ControlType 'Button' -TimeoutMs 5000)
        [void](Wait-Node $s -Name 'Step Into' -ControlType 'Button' -TimeoutMs 5000)
        [void](Wait-Node $s -Name 'Stop' -ControlType 'Button' -TimeoutMs 5000)
        [void](Wait-Node $s -Name 'Debug Console' -ControlType 'Button' -TimeoutMs 5000)

        # Step over: sum becomes 42 and the call stack line moves to main.c:5.
        Send-AortaChord -Session $s -Key 'F10' -Modifiers @()
        [void](Wait-Node $s -Name 'sum' -ControlType 'Text' -TimeoutMs 15000)
        [void](Wait-Node $s -Name '42' -ControlType 'Text' -TimeoutMs 15000)
        [void](Wait-Node $s -Pattern 'add, main\.c:5' -ControlType 'Button' -TimeoutMs 15000)

        # Debug console: evaluate `sum + 1` while stopped inside add (`sum` is still in scope).
        $field = Wait-Node $s -Name 'Evaluate expression' -ControlType 'Edit' -TimeoutMs 5000
        Send-AortaClick -Session $s -Node $field
        Send-AortaText -Session $s -Text 'sum + 1'
        Send-AortaKey -Session $s -Key 'Enter'
        [void](Wait-Node $s -Pattern '= 43' -ControlType 'Text' -TimeoutMs 10000)

        # F11 is Step Into while a session is active, not full screen: from `return sum;` in add
        # lldb returns to the caller line main.c:9 and the window keeps its Minimize button.
        Send-AortaChord -Session $s -Key 'F11' -Modifiers @()
        [void](Wait-Node $s -Pattern 'main, main\.c:9' -ControlType 'Button' -TimeoutMs 15000)
        [void](Wait-Node $s -Name 'Minimize' -ControlType 'Button' -TimeoutMs 3000)

        # Continue to exit: program stdout and exit code are shown in the debug console.
        Send-AortaChord -Session $s -Key 'F5' -Modifiers @()
        [void](Wait-Node $s -Pattern 'result=42' -TimeoutMs 20000)
        [void](Wait-Node $s -Pattern 'Exited with code 0' -TimeoutMs 20000)

        # Closing the window must take the debug adapter and debuggee down with it.
        $stop = Stop-AortaApp -Session $s -GraceMs 4000
        $s = $null
        if (-not $stop.Stopped) { throw 'Aorta did not close after the debug session.' }
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $orphans = @()
        while ($sw.ElapsedMilliseconds -lt 4000) {
            $orphans = @(Get-Orphans -Root $dir -KnownLldb $knownLldb)
            if ($orphans.Count -eq 0) { break }
            Start-Sleep -Milliseconds 150
        }
        if ($orphans.Count -gt 0) { throw "Orphan processes left behind: $($orphans -join ', ')" }
    } finally {
        if ($null -ne $s) { try { Stop-AortaApp -Session $s -Force | Out-Null } catch { } }
        if (-not $Keep) {
            try { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction Stop } catch { Write-Warning "Could not remove $dir : $($_.Exception.Message)" }
            try { Remove-Item -LiteralPath $dataDir -Recurse -Force -ErrorAction Stop } catch { Write-Warning "Could not remove $dataDir : $($_.Exception.Message)" }
        } else { Write-Output "Kept fixtures: $dir (data: $dataDir)" }
    }
}

$cases = [ordered]@{ 'debug-lldb-dap' = { Test-DebugLldbDap } }
$results = New-Object System.Collections.Generic.List[object]
$runSw = [System.Diagnostics.Stopwatch]::StartNew()
Write-Output ("Aorta debugger UI smoke | exe={0} | pid-host={1}" -f $script:Exe, $PID)
try {
    foreach ($name in $selected) {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $status = 'PASS'
        $detail = ''
        try { & $cases[$name] } catch {
            $status = 'FAIL'
            $detail = $_.Exception.Message
            $ln = $_.InvocationInfo.ScriptLineNumber
            if ($ln) { $detail += " (line $ln)" }
        }
        $sw.Stop()
        $results.Add([pscustomobject]@{ Name = $name; Status = $status; Ms = [int]$sw.ElapsedMilliseconds; Detail = $detail })
        if ($status -eq 'PASS') { Write-Output ("{0,-18} PASS  {1,6} ms" -f $name, $sw.ElapsedMilliseconds) }
        else { Write-Output ("{0,-18} FAIL  {1,6} ms" -f $name, $sw.ElapsedMilliseconds); Write-Output ("                   {0}" -f $detail) }
    }
} finally { }
$passed = @($results | Where-Object { $_.Status -eq 'PASS' }).Count
$failed = @($results | Where-Object { $_.Status -eq 'FAIL' }).Count
$runSw.Stop()
Write-Output ("Summary: {0} passed, {1} failed, {2} total in {3} ms" -f $passed, $failed, $results.Count, $runSw.ElapsedMilliseconds)
if ($failed -gt 0) { exit 1 }
