#requires -Version 5.1
<#
Smoke-Suggest.ps1 - suggestions popup (IntelliSense list) smoke test.

Run from anywhere:
    powershell -NoProfile -ExecutionPolicy Bypass -File Aorta\windows\uitest\Smoke-Suggest.ps1

Cases:
  suggest-flow : type a prefix, the list opens from buffer words, typing narrows it, Down+Enter
                 inserts the focused item, Ctrl+Z removes the insertion in one undo step,
                 Ctrl+Space opens and Escape closes the list, disk stays untouched.
  suggest-emoji : an emoji before the caret stays in the line when a word is accepted.
  suggest-extra-edits : a server item with an additionalTextEdit applies both edits in one
                 undo step (save shows both; Ctrl+Z restores the original text).
  suggest-details : Ctrl+Space opens the documentation box and Ctrl+Space closes it.

Options: -Exe <path>  -Test <names>  -List  -Keep  -Verbose
Exit code 0 only when every selected case passes.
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

$script:AllCases = @('suggest-flow', 'suggest-emoji', 'suggest-extra-edits', 'suggest-details')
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

$script:Utf8 = New-Object System.Text.UTF8Encoding($false)
$stamp = [Guid]::NewGuid().ToString('N').Substring(0, 12)
$script:Root = Join-Path ([IO.Path]::GetTempPath()) "aorta-uitest-$stamp"
[void](New-Item -ItemType Directory -Force -Path $script:Root)
$script:SentinelPath = Join-Path $script:Root 'sentinel-not-opened.txt'
$script:SentinelText = "belongs to the user; must never be opened or rewritten`n"
[IO.File]::WriteAllText($script:SentinelPath, $script:SentinelText, $script:Utf8)

function New-CaseDir {
    param([Parameter(Mandatory)][string]$Name)
    $dir = Join-Path $script:Root $Name
    [void](New-Item -ItemType Directory -Force -Path $dir)
    return $dir
}

function Write-Fixture {
    param([Parameter(Mandatory)][string]$Dir, [Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][AllowEmptyString()][string]$Text)
    $path = Join-Path $Dir $Name
    [IO.File]::WriteAllText($path, $Text, $script:Utf8)
    return $path
}

function Assert-NoForeground {
    param([Parameter(Mandatory)]$Session)
    $fg = [AortaUiNative]::GetForegroundWindow()
    if ($fg -eq $Session.Hwnd) {
        throw "Focus check failed: the editor window (pid $($Session.Pid)) became the foreground window."
    }
}

function Get-Title {
    param([Parameter(Mandatory)]$Session)
    return [string](Get-AortaWindowInfo -Session $Session).Title
}

function Wait-Title {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Expected, [int]$TimeoutMs = 5000)
    [void](Wait-UiUntil -TimeoutMs $TimeoutMs -What "window title [$Expected]" -Condition {
        if ((Get-Title -Session $Session) -ceq $Expected) { return $true }
        return $false
    })
    Assert-NoForeground -Session $Session
}

function Start-Editor {
    param([Parameter(Mandatory)][string]$Dir, [Parameter(Mandatory)][string[]]$Files)
    $session = Start-AortaApp -Exe $script:Exe -Arguments $Files -WorkingDirectory $Dir -TimeoutMs 20000 -ReadyTimeoutMs 5000 -NoActivate
    try {
        $expected = (Split-Path -Leaf $Files[$Files.Count - 1]) + ' - Aorta'
        Wait-Title -Session $session -Expected $expected
        Assert-NoForeground -Session $session
        return $session
    } catch {
        try { Stop-AortaApp -Session $session -Force | Out-Null } catch { }
        throw
    }
}

function Stop-Editor {
    param($Session)
    if ($null -eq $Session) { return }
    try { Stop-AortaApp -Session $Session | Out-Null } catch { }
}

function Get-SuggestButtons {
    param([Parameter(Mandatory)]$Session)
    $tree = @(Get-AortaTree -Session $Session)
    $out = @()
    foreach ($n in $tree) {
        if ($n.ControlType -eq 'Button' -and $n.Name -match '^(alpha_one|alpha_two|alpine),') { $out += $n.Name }
    }
    return @($out | Sort-Object)
}

function Wait-SuggestRows {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string[]]$Names, [int]$TimeoutMs = 6000)
    $want = (@($Names | Sort-Object) -join '|')
    [void](Wait-UiUntil -TimeoutMs $TimeoutMs -What "suggestion rows [$want]" -Condition {
        $got = (Get-SuggestButtons -Session $Session) -join '|'
        return ($got -ceq $want)
    })
}

function Wait-SuggestGone {
    param([Parameter(Mandatory)]$Session, [int]$TimeoutMs = 6000)
    [void](Wait-UiUntil -TimeoutMs $TimeoutMs -What 'suggestion list closed' -Condition {
        return (@(Get-SuggestButtons -Session $Session).Count -eq 0)
    })
}

function Wait-StatusText {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Text, [int]$TimeoutMs = 6000)
    [void](Wait-UiUntil -TimeoutMs $TimeoutMs -What "status [$Text]" -Condition {
        $t = Find-AortaNode -Session $Session -Name $Text -ControlType 'Text' -AllowMissing
        if ($null -ne $t) { return $t }
        return $false
    })
}

function Wait-SuggestButton {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Name, [int]$TimeoutMs = 6000)
    [void](Wait-UiUntil -TimeoutMs $TimeoutMs -What "suggestion row [$Name]" -Condition {
        $n = Find-AortaNode -Session $Session -Name $Name -ControlType 'Button' -AllowMissing
        return ($null -ne $n)
    })
}

function Wait-FileText {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][AllowEmptyString()][string]$Expected, [int]$TimeoutMs = 5000)
    [void](Wait-UiUntil -TimeoutMs $TimeoutMs -What "disk text [$Expected]" -Condition {
        try { if ([IO.File]::ReadAllText($Path, $script:Utf8) -ceq $Expected) { return $true } } catch { }
        return $false
    })
}

function Send-Save {
    param([Parameter(Mandatory)]$Session)
    Send-AortaChord -Session $Session -Key 's' -Modifiers @('ctrl')
}

function Test-SuggestEmoji {
    $dir = New-CaseDir 'suggest-emoji'
    $emoji = [char]::ConvertFromUtf32(0x1F600)
    $body = "fn alpha_one() {}`n$emoji"
    $path = Write-Fixture $dir 'emoji.blood' $body
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($path)
        Wait-StatusText $s 'Ln 1, Col 1'
        Start-Sleep -Milliseconds 400
        Sync-AortaWindow -Session $s -SettleMs 200
        Send-AortaChord -Session $s -Key 'End' -Modifiers @('ctrl')
        Wait-StatusText $s 'Ln 2, Col 2'
        Send-AortaText -Session $s -Text 'a'
        Wait-SuggestButton -Session $s -Name 'alpha_one, fn'
        Send-AortaKey -Session $s -Key 'Enter'
        Wait-SuggestGone -Session $s
        Wait-StatusText $s 'Ln 2, Col 11'
        Send-Save $s
        Wait-FileText -Path $path -Expected ("fn alpha_one() {}`n" + $emoji + "alpha_one")
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}
function Test-SuggestExtraEdits {
    $dir = New-CaseDir 'suggest-extra-edits'
    $body = "use old;`nfo"
    $path = Write-Fixture $dir 'extra.blood' $body
    $tsv = Join-Path $dir 'items.tsv'
    [IO.File]::WriteAllText($tsv, "foo_extra`tfoo_extra`tfn foo_extra()`tServer documentation.`t2`t`t`t0`t0`t0`t0`t// added import\n", $script:Utf8)
    $oldEnv = $env:AORTA_SUGGEST_SMOKE_ITEMS
    $s = $null
    try {
        $env:AORTA_SUGGEST_SMOKE_ITEMS = $tsv
        $s = Start-Editor -Dir $dir -Files @($path)
        Wait-StatusText $s 'Ln 1, Col 1'
        Start-Sleep -Milliseconds 400
        Sync-AortaWindow -Session $s -SettleMs 200
        Send-AortaChord -Session $s -Key 'End' -Modifiers @('ctrl')
        Wait-StatusText $s 'Ln 2, Col 3'
        Send-AortaText -Session $s -Text 'o'
        Wait-SuggestButton -Session $s -Name 'foo_extra, fn foo_extra()'
        Send-AortaKey -Session $s -Key 'Enter'
        Wait-SuggestGone -Session $s
        Send-Save $s
        # The item text and the additional import edit are both on disk after one commit.
        Wait-FileText -Path $path -Expected "// added import`nuse old;`nfoo_extra"
        # One Ctrl+Z undoes both edits together.
        Send-AortaChord -Session $s -Key 'z' -Modifiers @('ctrl')
        Send-Save $s
        Wait-FileText -Path $path -Expected "use old;`nfoo"
        Assert-NoForeground $s
    } finally {
        Stop-Editor $s
        if ($null -eq $oldEnv) { Remove-Item Env:AORTA_SUGGEST_SMOKE_ITEMS -ErrorAction SilentlyContinue }
        else { $env:AORTA_SUGGEST_SMOKE_ITEMS = $oldEnv }
    }
}

function Wait-DetailsBox {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][bool]$Present, [int]$TimeoutMs = 6000)
    [void](Wait-UiUntil -TimeoutMs $TimeoutMs -What "documentation box present=$Present" -Condition {
        $tree = @(Get-AortaTree -Session $Session)
        $found = $false
        foreach ($n in $tree) { if ($n.Name -eq 'Close documentation') { $found = $true; break } }
        return ($found -eq $Present)
    })
}

function Test-SuggestDetails {
    $dir = New-CaseDir 'suggest-details'
    $body = "fn alpha_one() {}`nfn alpha_two() {}`nfn alpine() {}`n"
    $path = Write-Fixture $dir 'details.blood' $body
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($path)
        Wait-StatusText $s 'Ln 1, Col 1'
        Start-Sleep -Milliseconds 400
        Sync-AortaWindow -Session $s -SettleMs 200
        Send-AortaChord -Session $s -Key 'End' -Modifiers @('ctrl')
        Wait-StatusText $s 'Ln 4, Col 1'
        Send-AortaText -Session $s -Text 'al'
        Wait-SuggestRows -Session $s -Names @('alpha_one, fn', 'alpha_two, fn', 'alpine, fn')
        # Ctrl+Space toggles the documentation box while the list stays open.
        Send-AortaChord -Session $s -Key 'Space' -Modifiers @('ctrl')
        Wait-DetailsBox -Session $s -Present $true
        Assert-UiEqual (([IO.File]::ReadAllText($path, $script:Utf8)) -ceq $body) $true 'fixture unchanged'
        Send-AortaChord -Session $s -Key 'Space' -Modifiers @('ctrl')
        Wait-DetailsBox -Session $s -Present $false
        Send-AortaKey -Session $s -Key 'Escape'
        Wait-SuggestGone -Session $s
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}
function Test-SuggestFlow {
    $dir = New-CaseDir 'suggest-flow'
    $body = "fn alpha_one() {}`nfn alpha_two() {}`nfn alpine() {}`nfn beta_three() {}`n"
    $path = Write-Fixture $dir 'suggest.blood' $body
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -Files @($path)
        Wait-StatusText $s 'Ln 1, Col 1'
        Start-Sleep -Milliseconds 400
        Sync-AortaWindow -Session $s -SettleMs 200
        # Caret at the end of the file, on the empty fifth line.
        Send-AortaChord -Session $s -Key 'End' -Modifiers @('ctrl')
        Wait-StatusText $s 'Ln 5, Col 1'
        # Type the prefix "al": the list opens with the three matching buffer words.
        Send-AortaText -Session $s -Text 'al'
        Wait-SuggestRows -Session $s -Names @('alpha_one, fn', 'alpha_two, fn', 'alpine, fn')
        # Typing narrows it: "ali" leaves only alpine.
        Send-AortaText -Session $s -Text 'i'
        Wait-SuggestRows -Session $s -Names @('alpine, fn')
        # Backspace reopens the wider list, then typing more keeps all three.
        Send-AortaKey -Session $s -Key 'Backspace'
        Wait-SuggestRows -Session $s -Names @('alpha_one, fn', 'alpha_two, fn', 'alpine, fn')
        Send-AortaText -Session $s -Text 'p'
        Start-Sleep -Milliseconds 150
        $rows = @(Get-SuggestButtons -Session $s)
        Assert-UiEqual ($rows -join '|') 'alpha_one, fn|alpha_two, fn|alpine, fn' 'three rows for alp'
        # Down selects the second row (alpha_two); Enter inserts it in place of "alp".
        Send-AortaKey -Session $s -Key 'Down'
        Send-AortaKey -Session $s -Key 'Enter'
        Wait-SuggestGone -Session $s
        Wait-StatusText $s 'Ln 5, Col 10'
        # One undo removes the whole insertion, leaving the typed prefix.
        Send-AortaChord -Session $s -Key 'z' -Modifiers @('ctrl')
        Wait-StatusText $s 'Ln 5, Col 4'
        # Ctrl+Space opens the list again; Escape closes it.
        Send-AortaChord -Session $s -Key 'Space' -Modifiers @('ctrl')
        Wait-SuggestRows -Session $s -Names @('alpha_one, fn', 'alpha_two, fn', 'alpine, fn')
        Send-AortaKey -Session $s -Key 'Escape'
        Wait-SuggestGone -Session $s
        # Nothing was saved and the file on disk is untouched.
        Assert-UiEqual ([IO.File]::ReadAllText($path, $script:Utf8)) $body 'fixture unchanged on disk'
        Assert-NoForeground $s
    } finally { Stop-Editor $s }
}

$cases = @{ 'suggest-flow' = { Test-SuggestFlow }; 'suggest-emoji' = { Test-SuggestEmoji }; 'suggest-extra-edits' = { Test-SuggestExtraEdits }; 'suggest-details' = { Test-SuggestDetails } }

$results = New-Object System.Collections.Generic.List[object]
$runSw = [System.Diagnostics.Stopwatch]::StartNew()
Write-Output ("Aorta suggest UI smoke | exe={0} | pid-host={1}" -f $script:Exe, $PID)
Write-Output ("Disposable fixtures: {0}" -f $script:Root)
try {
    foreach ($name in $selected) {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $status = 'PASS'
        $detail = ''
        try {
            & $cases[$name]
            if ([IO.File]::ReadAllText($script:SentinelPath, $script:Utf8) -cne $script:SentinelText) { throw 'Sentinel file was modified.' }
        } catch {
            $status = 'FAIL'
            $detail = $_.Exception.Message
            $ln = $_.InvocationInfo.ScriptLineNumber
            if ($ln) { $detail += " (line $ln)" }
        }
        $sw.Stop()
        $results.Add([pscustomobject]@{ Name = $name; Status = $status; Ms = [int]$sw.ElapsedMilliseconds; Detail = $detail })
        if ($status -eq 'PASS') {
            Write-Output ("{0,-13} PASS  {1,5} ms" -f $name, $sw.ElapsedMilliseconds)
        } else {
            Write-Output ("{0,-13} FAIL  {1,5} ms" -f $name, $sw.ElapsedMilliseconds)
            Write-Output ("                {0}" -f $detail)
        }
    }
} finally {
    if (-not $Keep) {
        try { Remove-Item -LiteralPath $script:Root -Recurse -Force -ErrorAction Stop } catch { Write-Warning "Could not remove disposable directory $($script:Root): $($_.Exception.Message)" }
    } else {
        Write-Output ("Kept fixtures: {0}" -f $script:Root)
    }
}
$passed = @($results | Where-Object { $_.Status -eq 'PASS' }).Count
$failed = @($results | Where-Object { $_.Status -eq 'FAIL' }).Count
$runSw.Stop()
Write-Output ("Summary: {0} passed, {1} failed, {2} total in {3} ms" -f $passed, $failed, $results.Count, $runSw.ElapsedMilliseconds)
if ($failed -gt 0) { exit 1 }
