#requires -Version 5.1
<#
Guard-DesktopUiSmoke.ps1 - explicit opt-in guard for Aorta desktop UI smoke runs.

The desktop smoke scripts open real Aorta windows on the current desktop, so they must never run
just because a build, check or loop invoked them. They stay off unless this process or a parent
explicitly sets:

    $env:AORTA_UI_SMOKE_OPT_IN = '1'

The variable is inherited by child processes, so setting it once covers Run-AllSmoke.ps1, every
Smoke-*.ps1, Stability.ps1, Compare-Editors.ps1, windows\Test-Desktop.ps1 and
windows\Build-App.ps1 -Smoke. Default builds, headless native tests, CLI preview tests and the
-List switches do not call this guard.

See windows\SMOKE-TESTS.md ("Desktop UI smoke runs: explicit opt-in").
#>

$script:AortaUiSmokeOptInVariable = 'AORTA_UI_SMOKE_OPT_IN'

function Assert-AortaUiSmokeOptIn {
    <#
    .SYNOPSIS
    Throws unless AORTA_UI_SMOKE_OPT_IN=1 is set for this process.
    #>
    if ($env:AORTA_UI_SMOKE_OPT_IN -ceq '1') { return }
    throw @"
Desktop Aorta UI smoke tests are disabled by default because they open real Aorta windows on this PC.
To opt in for this shell and the child processes it starts, set AORTA_UI_SMOKE_OPT_IN=1 first:
    `$env:AORTA_UI_SMOKE_OPT_IN = '1'
Then rerun this command. Default builds, headless tests and -List do not need the opt-in.
"@
}
