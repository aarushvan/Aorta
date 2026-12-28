# Aorta Microsoft Store package

On Windows x64, install the Windows SDK with MakeAppx and use PowerShell.
Build from the Windows x64 ZIP produced by `windows/Build-Release.ps1` or download the
versioned ZIP from [Aorta releases](https://github.com/aarushvan/Aorta/releases)
and verify it against the release's `SHA256SUMS.txt`.

Copy the **Package/Identity/Name**, **Package/Identity/Publisher** and
**Package/Properties/PublisherDisplayName** values from the app's Product identity
page in Partner Center. Use those values for the three variables below. Choose a
four-part package version higher than any previously submitted x64 build.
For example, `1.0.0.0` is a valid initial MSIX version for Aorta 0.1.2.
Microsoft Store reserves the fourth component, so leave it at zero.

```powershell
.\windows\store\Build-Msix.ps1 `
    -ReleaseZip .\dist\Aorta-0.1.2-windows-x64.zip `
    -PackageName $packageName -Publisher $publisher -PublisherDisplayName $publisherDisplayName `
    -PackageVersion 1.0.0.0 -OutputPath .\dist\Aorta-Store-1.0.0.0-x64.msix
```

Pass `-MakeAppxPath` if the SDK is installed in a custom location. A successful
build includes MakeAppx's default manifest and package validation. The output is
an unsigned x64 `.msix` for Partner Center. Store certification reviews the
restricted `runFullTrust` capability used to launch the native editor.

The default package launches `Aorta.exe` directly and uses Aorta's per-user
application data location. The editor can open files from its own UI. This
package does not register a URL scheme or claim file extensions.

To opt in to the Windows 11 modern File Explorer context menu (`Open with Aorta`
for files, folders, and folder backgrounds), pass `-IncludeContextMenu`. That
compiles `windows\store\ExplorerCommand\AortaExplorerCommand.cpp` (a static-CRT
x64 `IExplorerCommand` COM surrogate DLL; pass `-ContextMenuDllPath` to reuse a
prebuilt DLL), stages `AortaExplorerCommand.dll` and `Aorta.ico`, and adds the
`windows.fileExplorerContextMenus` and `windows.comServer` declarations to the
packaged `AppxManifest.xml`. Invocations launch `Aorta.exe` directly via
`CreateProcessW` with `--` before quoted paths so special characters, trailing
backslashes, leading dashes, and `:line` suffixes are passed safely.

The logos are scale-100 PNGs resized from `brand/aorta-512.png` to the required
50×50, 44×44 and 150×150 canvas sizes. For example, regenerate the Store logo
on macOS with `sips -z 50 50 brand/aorta-512.png --out windows/store/Assets/StoreLogo.png`.

The **Test Windows MSIX packaging** workflow uses a dedicated test identity.
It verifies the selected release ZIP's checksum, runs MakeAppx on Windows, and
checks both the default package payload and the opt-in `-IncludeContextMenu`
package payload and manifest extensions. It defaults to `v0.1.2` and accepts
another published tag through manual dispatch.

Status: the workflow passed for `v0.1.2` in run
[`52309542070`](https://github.com/aarushvan/Aorta/actions/runs/52309542070).
That is unsigned MakeAppx packaging with the test-only identity; no Aorta Store
submission exists yet. The actual Windows 11 modern context menu remains
untested in a signed, registered package.
