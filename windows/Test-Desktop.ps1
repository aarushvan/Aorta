. (Join-Path $PSScriptRoot 'uitest\Guard-DesktopUiSmoke.ps1')
Assert-AortaUiSmokeOptIn
Add-Type @'
using System;
using System.Text;
using System.Runtime.InteropServices;
public class ScratchTest {
 [DllImport("user32.dll")] public static extern IntPtr GetLastActivePopup(IntPtr parent);
 [DllImport("user32.dll")] public static extern bool PostMessageW(IntPtr w,uint m,IntPtr p,IntPtr s);
 [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr SendMessageW(IntPtr w,uint m,IntPtr p,StringBuilder s);
 [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr SendMessageW(IntPtr w,uint m,IntPtr p,string s);
}
'@
Add-Type -AssemblyName UIAutomationClient
$ErrorActionPreference='Stop'
Push-Location (Split-Path $PSScriptRoot)
try {
$f=[IO.Path]::GetTempFileName()
[IO.File]::WriteAllText($f,"namespace aorta`nline 2`n")
$proc=Start-Process -FilePath .blood/Aorta-Scratch.exe -ArgumentList ('"'+$f+'"') -WindowStyle Hidden -PassThru
Start-Sleep -Milliseconds 600
$proc.Refresh()
$proc | Select-Object MainWindowHandle,MainWindowTitle,HasExited,ExitCode
if($proc.MainWindowHandle -ne [IntPtr]::Zero){
$root=[System.Windows.Automation.AutomationElement]::FromHandle($proc.MainWindowHandle)
$child=$root.FindFirst([System.Windows.Automation.TreeScope]::Children,[System.Windows.Automation.PropertyCondition]::new([System.Windows.Automation.AutomationElement]::ClassNameProperty,'Edit'))
if(!$child){throw 'Edit control missing'}
if($child){
$h=[IntPtr]$child.Current.NativeWindowHandle
$b=[Text.StringBuilder]::new(16384)
[ScratchTest]::SendMessageW($h,13,[IntPtr]16384,$b)
if($b.ToString() -cne "namespace aorta`r`nline 2`r`n"){throw "Initial text mismatch"}
[ScratchTest]::SendMessageW($h,12,[IntPtr]0,"Aorta test $([char]::ConvertFromUtf32(0x1f332))")
[ScratchTest]::SendMessageW($h,13,[IntPtr]16384,$b)
$b.ToString()
[ScratchTest]::PostMessageW($h,258,[IntPtr]19,[IntPtr]0)
Start-Sleep -Milliseconds 320
$proc.Refresh(); $proc.MainWindowTitle
if([IO.File]::ReadAllText($f) -cne $b.ToString()){throw "Save failed"}
[IO.File]::WriteAllText($f,"external")
[ScratchTest]::SendMessageW($h,12,[IntPtr]0,"edit again")
[ScratchTest]::PostMessageW($h,258,[IntPtr]19,[IntPtr]0)
Start-Sleep -Milliseconds 320
$proc.Refresh(); $proc.MainWindowTitle
if([IO.File]::ReadAllText($f) -cne "external"){throw "Conflict failed"}
}
[ScratchTest]::SendMessageW($h,185,[IntPtr]1,[string]$null)
[ScratchTest]::PostMessageW($proc.MainWindowHandle,161,[IntPtr]20,[IntPtr]0)
Start-Sleep -Milliseconds 250
$popup=[ScratchTest]::GetLastActivePopup($proc.MainWindowHandle)
if($popup -ne $proc.MainWindowHandle -and $popup -ne [IntPtr]::Zero){
"Prompt visible"
[ScratchTest]::PostMessageW($popup,273,[IntPtr]2,[IntPtr]0)
Start-Sleep -Milliseconds 200
if($proc.HasExited){throw "Cancel closed editor"}
} else {throw "No prompt"}
$proc.CloseMainWindow();$proc.WaitForExit(1200)
} else {throw "Missing window"}
} finally {
if($proc -and !$proc.HasExited){Stop-Process -Id $proc.Id}
Remove-Item -LiteralPath $f
Pop-Location
}
