#requires -Version 5.1
<#
Smoke-Snippets.ps1 - non-activating UI smoke tests for snippet sessions, tab stops, choices,
picker commands and snippet files.

Cases:
  insert-tab-linked-escape  Insert Snippet from the palette picker, linked mirror typing, Tab,
                            typing, Escape, save exact text.
  undo-insertion            One Ctrl+Z removes the whole snippet insertion.
  choice-list               A choice snippet opens a list; picking fills the choice and advances.
  surround                  Surround with Snippet... uses SELECTION and replaces the selection.
  configure                 Configure Snippets creates a new language snippet file from the
                            template in Aorta's data folder and opens it.

Options: -Exe <path> (default ..\..\.blood\aorta-app.exe), -Test <names>, -List, -Keep.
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

$script:AllCases = @('insert-tab-linked-escape', 'undo-insertion', 'choice-list', 'surround', 'configure')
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
$script:Root = Join-Path ([IO.Path]::GetTempPath()) "aorta-uitest-snippets-$stamp"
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

function Get-DiskText { param([Parameter(Mandatory)][string]$Path) [IO.File]::ReadAllText($Path, $script:Utf8) }

function Assert-DiskText {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][AllowEmptyString()][string]$Expected, [Parameter(Mandatory)][string]$Label)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Assertion failed: $Label - file is missing: $Path" }
    $actual = [IO.File]::ReadAllText($Path, $script:Utf8)
    if ($actual -cne $Expected) {
        $a = $actual.Replace("`r", '\r').Replace("`n", '\n')
        $e = $Expected.Replace("`r", '\r').Replace("`n", '\n')
        throw "Assertion failed: $Label - disk text expected [$e], got [$a]"
    }
}

function New-UserSnippets {
    param([Parameter(Mandatory)][string]$DataDir)
    $snipDir = Join-Path $DataDir 'snippets'
    [void](New-Item -ItemType Directory -Force -Path $snipDir)
    $json = @'
{
  // user snippets for the smoke suite
  "Greet": {
    "prefix": "hello",
    "body": "hi ${1:there} and ${1}${2:end}$0",
    "description": "greet"
  },
  "Choice": {
    "prefix": "pick",
    /* a choice snippet */
    "body": "${1|red,blue|} ${2:tail}$0",
    "description": "choice"
  },
  "Wrap": {
    "prefix": "wrap",
    "body": "<b>${SELECTION}</b>",
    "description": "wrap it"
  }
}
'@
    [IO.File]::WriteAllText((Join-Path $snipDir 'blood.json'), $json, $script:Utf8)
}

function Start-Editor {
    param([Parameter(Mandatory)][string]$Dir, [Parameter(Mandatory)][string]$File, [Parameter(Mandatory)][string]$DataDir)
    $session = Start-AortaApp -Exe $script:Exe -Arguments @($File) -WorkingDirectory $Dir -TimeoutMs 20000 -ReadyTimeoutMs 5000 -NoActivate -Environment @{ AORTA_DATA_DIR = $DataDir }
    try {
        $expected = (Split-Path -Leaf $File) + ' - Aorta'
        Wait-Title -Session $session -Expected $expected
        Assert-NoForeground -Session $session
        return $session
    } catch {
        try { Stop-AortaApp -Session $session -Force | Out-Null } catch { }
        throw
    }
}
function Stop-Editor { param($Session) if ($null -ne $Session) { try { Stop-AortaApp -Session $Session -Force | Out-Null } catch { } } }
function Assert-NoForeground { param([Parameter(Mandatory)]$Session) if ([AortaUiNative]::GetForegroundWindow() -eq $Session.Hwnd) { throw "Focus check failed: the editor became foreground." } }
function Get-Title { param([Parameter(Mandatory)]$Session) [string](Get-AortaWindowInfo -Session $Session).Title }
function Wait-Title {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Expected, [int]$TimeoutMs = 5000)
    [void](Wait-UiUntil -TimeoutMs $TimeoutMs -What "window title [$Expected]" -Condition { if ((Get-Title -Session $Session) -ceq $Expected) { return $true }; return $false })
}
function Wait-StatusText {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Text, [int]$TimeoutMs = 5000)
    [void](Wait-UiUntil -TimeoutMs $TimeoutMs -What "status [$Text]" -Condition {
        $n = Find-AortaNode -Session $Session -Name $Text -ControlType 'Text' -AllowMissing
        if ($null -ne $n) { return $n }
        $b = Find-AortaNode -Session $Session -Name $Text -ControlType 'Button' -AllowMissing
        if ($null -ne $b) { return $b }
        return $false
    })
}
function Wait-StatusPattern {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Pattern, [int]$TimeoutMs = 5000)
    [void](Wait-UiUntil -TimeoutMs $TimeoutMs -What "status matching /$Pattern/" -Condition {
        $n = Find-AortaNode -Session $Session -Pattern $Pattern -ControlType 'Text' -AllowMissing
        if ($null -ne $n) { return $n }
        $n = Find-AortaNode -Session $Session -Pattern $Pattern -ControlType 'Button' -AllowMissing
        if ($null -ne $n) { return $n }
        return $false
    })
}
function Wait-ButtonPattern {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Pattern, [int]$TimeoutMs = 5000)
    return (Wait-UiUntil -TimeoutMs $TimeoutMs -What "button /$Pattern/" -Condition {
        $n = Find-AortaNode -Session $Session -Pattern $Pattern -ControlType 'Button' -AllowMissing
        if ($null -ne $n) { return $n }
        return $false
    })
}
function Wait-NodeGonePattern {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Pattern, [int]$TimeoutMs = 5000)
    [void](Wait-UiUntil -TimeoutMs $TimeoutMs -What "button /$Pattern/ gone" -Condition {
        $n = Find-AortaNode -Session $Session -Pattern $Pattern -ControlType 'Button' -AllowMissing
        return ($null -eq $n)
    })
}
function Wait-TabState {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$TabName, [Parameter(Mandatory)][bool]$Dirty, [int]$TimeoutMs = 5000)
    [void](Wait-UiUntil -TimeoutMs $TimeoutMs -What "tab [$TabName] dirty=$Dirty" -Condition {
        foreach ($n in @(Get-AortaTree -Session $Session)) {
            if ($n.ControlType -eq 'Button' -and $n.Name -ceq $TabName -and ($n.Patterns -contains 'Invoke')) {
                $isDirty = ([string]$n.HelpText -match '(^|, )modified(,|$)')
                return ($isDirty -eq $Dirty)
            }
        }
        return $false
    })
}
function Open-CommandPalette {
    param([Parameter(Mandatory)]$Session)
    Send-AortaChord -Session $Session -Key 'p' -Modifiers @('ctrl', 'shift')
    $field = Wait-UiUntil -TimeoutMs 5000 -What "palette Edit" -Condition {
        $f = Find-AortaNode -Session $Session -Name 'Find' -ControlType 'Edit' -AllowMissing
        if ($null -ne $f) { return $f }
        return $false
    }
    Assert-UiEqual ([string]$field.Value) '>' 'command palette opens with > prefix'
}
function Invoke-PaletteCommand {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$Filter, [Parameter(Mandatory)][string]$Title)
    Open-CommandPalette -Session $Session
    Send-AortaText -Session $Session -Text $Filter
    $row = Wait-ButtonPattern -Session $Session -Pattern ('^' + [regex]::Escape($Title) + '$')
    [void](Invoke-AortaNode -Session $Session -Node $row)
    [void](Wait-UiUntil -TimeoutMs 5000 -What "palette gone" -Condition {
        $f = Find-AortaNode -Session $Session -Name 'Find' -ControlType 'Edit' -AllowMissing
        return ($null -eq $f)
    })
    Assert-NoForeground -Session $Session
}
function Save-AndVerify {
    param([Parameter(Mandatory)]$Session, [Parameter(Mandatory)][string]$FileName, [Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][AllowEmptyString()][string]$ExpectedText, [Parameter(Mandatory)][string]$Label)
    Send-AortaChord -Session $Session -Key 's' -Modifiers @('ctrl')
    Wait-StatusText $Session "Saved $FileName"
    [void](Wait-AortaFileText -Path $Path -ExpectedText $ExpectedText -TimeoutMs 4000 -What "saved bytes of $FileName")
    Wait-TabState $Session $FileName $false
    Assert-DiskText $Path $ExpectedText $Label
    Assert-NoForeground -Session $Session
}

function Test-InsertTabLinkedEscape {
    $dir = New-CaseDir 'insert-tab-linked-escape'
    $data = New-CaseDir 'insert-tab-linked-escape-data'
    New-UserSnippets $data
    $file = Write-Fixture $dir 'demo.blood' "say "
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -File $file -DataDir $data
        Wait-TabState $s 'demo.blood' $false
        Wait-StatusText $s 'Ln 1, Col 1'
        Send-AortaKey -Session $s -Key 'End'
        Wait-StatusText $s 'Ln 1, Col 5'
        Invoke-PaletteCommand -Session $s -Filter 'insert snippet' -Title 'Insert Snippet'
        $row = Wait-ButtonPattern -Session $s -Pattern 'hello'
        [void](Invoke-AortaNode -Session $s -Node $row)
        Wait-StatusPattern $s '\(5 selected\)'   # first stop "there"
        # Typing replaces every linked occurrence of ${1}.
        Send-AortaText -Session $s -Text 'world'
        Wait-StatusText $s 'Ln 1, Col 13'
        Send-AortaKey -Session $s -Key 'Tab'
        Wait-StatusPattern $s '\(3 selected\)'   # $2 "end"
        Send-AortaText -Session $s -Text 'ok'
        Wait-StatusText $s 'Ln 1, Col 25'
        Send-AortaKey -Session $s -Key 'Escape'
        Save-AndVerify $s 'demo.blood' $file 'say hi world and worldok' 'insert snippet: linked stops, Tab, Escape'
    } finally { Stop-Editor $s }
}

function Test-UndoInsertion {
    $dir = New-CaseDir 'undo-insertion'
    $data = New-CaseDir 'undo-insertion-data'
    New-UserSnippets $data
    $file = Write-Fixture $dir 'demo.blood' "say "
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -File $file -DataDir $data
        Wait-StatusText $s 'Ln 1, Col 1'
        Send-AortaKey -Session $s -Key 'End'
        Invoke-PaletteCommand -Session $s -Filter 'insert snippet' -Title 'Insert Snippet'
        $row = Wait-ButtonPattern -Session $s -Pattern 'hello'
        [void](Invoke-AortaNode -Session $s -Node $row)
        Wait-StatusPattern $s '\(5 selected\)'
        Save-AndVerify $s 'demo.blood' $file 'say hi there and thereend' 'inserted snippet saved before undo'
        Send-AortaKey -Session $s -Key 'Escape'
        Send-AortaChord -Session $s -Key 'z' -Modifiers @('ctrl')
        Save-AndVerify $s 'demo.blood' $file 'say ' 'one undo removes the snippet insertion'
    } finally { Stop-Editor $s }
}

function Test-ChoiceList {
    $dir = New-CaseDir 'choice-list'
    $data = New-CaseDir 'choice-list-data'
    New-UserSnippets $data
    $file = Write-Fixture $dir 'demo.blood' "pick "
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -File $file -DataDir $data
        Wait-StatusText $s 'Ln 1, Col 1'
        Send-AortaKey -Session $s -Key 'End'
        Invoke-PaletteCommand -Session $s -Filter 'insert snippet' -Title 'Insert Snippet'
        $row = Wait-ButtonPattern -Session $s -Pattern 'pick'
        [void](Invoke-AortaNode -Session $s -Node $row)
        Wait-StatusPattern $s '\(3 selected\)'   # default choice "red"
        $blue = Wait-ButtonPattern -Session $s -Pattern '^blue$'
        [void](Invoke-AortaNode -Session $s -Node $blue)
        Wait-StatusPattern $s '\(4 selected\)'   # advanced to $2 "tail"
        Send-AortaText -Session $s -Text 'X'
        Send-AortaKey -Session $s -Key 'Escape'
        Save-AndVerify $s 'demo.blood' $file 'pick blue X' 'choice list fills and advances'
    } finally { Stop-Editor $s }
}

function Test-Surround {
    $dir = New-CaseDir 'surround'
    $data = New-CaseDir 'surround-data'
    New-UserSnippets $data
    $file = Write-Fixture $dir 'demo.blood' "alpha"
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -File $file -DataDir $data
        Wait-StatusText $s 'Ln 1, Col 1'
        Send-AortaChord -Session $s -Key 'a' -Modifiers @('ctrl')
        Wait-StatusPattern $s '\(5 selected\)'
        Invoke-PaletteCommand -Session $s -Filter 'surround' -Title 'Surround with Snippet...'
        $row = Wait-ButtonPattern -Session $s -Pattern 'wrap'
        [void](Invoke-AortaNode -Session $s -Node $row)
        Wait-UiUntil -TimeoutMs 4000 -What 'surround applied' -Condition {
            $n = Find-AortaNode -Session $s -Pattern '^Ln 1, Col 13$' -AllowMissing
            if ($null -ne $n) { return $true }
            # the selection placeholder may be selected first; accept either state once picker closed
            $b = Find-AortaNode -Session $s -Pattern 'Surround with Snippet' -AllowMissing
            return $false
        } | Out-Null
        Send-AortaKey -Session $s -Key 'Escape'
        Save-AndVerify $s 'demo.blood' $file '<b>alpha</b>' 'surround uses SELECTION'
    } finally { Stop-Editor $s }
}

function Test-Configure {
    $dir = New-CaseDir 'configure'
    $data = New-CaseDir 'configure-data'
    New-UserSnippets $data
    $file = Write-Fixture $dir 'demo.blood' "x"
    $s = $null
    try {
        $s = Start-Editor -Dir $dir -File $file -DataDir $data
        Wait-StatusText $s 'Ln 1, Col 1'
        Invoke-PaletteCommand -Session $s -Filter 'configure snippets' -Title 'Configure Snippets'
        $row = Wait-ButtonPattern -Session $s -Pattern '^c\s+\(c\)$'
        [void](Invoke-AortaNode -Session $s -Node $row)
        Wait-Title -Session $s -Expected 'c.json - Aorta'
        $created = Join-Path (Join-Path $data 'snippets') 'c.json'
        if (-not (Test-Path -LiteralPath $created -PathType Leaf)) { throw "Configure Snippets did not create $created" }
        $text = Get-DiskText $created
        if ($text -notmatch 'Place your c snippets here') { throw "Configure Snippets template was not written: $text" }
        if ($text -notmatch 'Print to console') { throw "Configure Snippets template example missing: $text" }
        Assert-NoForeground -Session $s
    } finally { Stop-Editor $s }
}

$cases = [ordered]@{
    'insert-tab-linked-escape' = { Test-InsertTabLinkedEscape }
    'undo-insertion'           = { Test-UndoInsertion }
    'choice-list'              = { Test-ChoiceList }
    'surround'                 = { Test-Surround }
    'configure'                = { Test-Configure }
}

$results = New-Object System.Collections.Generic.List[object]
$runSw = [System.Diagnostics.Stopwatch]::StartNew()
Write-Output ("Aorta snippets UI smoke | exe={0} | pid-host={1}" -f $script:Exe, $PID)
Write-Output ("Disposable fixtures: {0}" -f $script:Root)
try {
    foreach ($name in $selected) {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $status = 'PASS'
        $detail = ''
        try {
            & $cases[$name]
            if ((Get-DiskText $script:SentinelPath) -cne $script:SentinelText) { throw 'Sentinel file was modified.' }
        } catch {
            $status = 'FAIL'
            $detail = $_.Exception.Message
            $ln = $_.InvocationInfo.ScriptLineNumber
            if ($ln) { $detail += " (line $ln)" }
        }
        $sw.Stop()
        $results.Add([pscustomobject]@{ Name = $name; Status = $status; Ms = [int]$sw.ElapsedMilliseconds; Detail = $detail })
        if ($status -eq 'PASS') { Write-Output ("{0,-26} PASS  {1,5} ms" -f $name, $sw.ElapsedMilliseconds) }
        else {
            Write-Output ("{0,-26} FAIL  {1,5} ms" -f $name, $sw.ElapsedMilliseconds)
            Write-Output ("                           {0}" -f $detail)
        }
    }
} finally {
    if (-not $Keep) {
        try { Remove-Item -LiteralPath $script:Root -Recurse -Force -ErrorAction Stop } catch { Write-Warning "Could not remove disposable directory $($script:Root): $($_.Exception.Message)" }
    } else { Write-Output ("Kept fixtures: {0}" -f $script:Root) }
}
$passed = @($results | Where-Object { $_.Status -eq 'PASS' }).Count
$failed = @($results | Where-Object { $_.Status -eq 'FAIL' }).Count
$runSw.Stop()
Write-Output ("Summary: {0} passed, {1} failed, {2} total in {3} ms" -f $passed, $failed, $results.Count, $runSw.ElapsedMilliseconds)
if ($failed -gt 0) { exit 1 }
