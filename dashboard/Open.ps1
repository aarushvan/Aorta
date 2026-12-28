$ErrorActionPreference = 'Stop'
$url = 'http://127.0.0.1:47136'
function Test-AortaDashboard {
    try { return (Invoke-RestMethod "$url/status" -TimeoutSec 2).checks.Count -gt 0 } catch { return $false }
}
if (!(Test-AortaDashboard)) {
    Start-Process -WindowStyle Hidden -FilePath (Get-Command node.exe).Source -ArgumentList 'server.mjs' -WorkingDirectory $PSScriptRoot
    Start-Sleep -Milliseconds 650
}
if (!(Test-AortaDashboard)) { throw 'Unable to start the Aorta dashboard.' }
Start-Process $url
