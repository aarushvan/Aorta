; Aorta per-user installer for Windows x64.
;
; Declarative Inno Setup 6.3+ definition with a small [Code] section only for the
; optional per-user PATH entry (HKCU\Environment\Path) and its clean removal.
;
; Build with windows\Build-Release.ps1, or directly (defaults expect
; ..\dist\windows-x64\Aorta.exe from Build-Release.ps1):
;   iscc Aorta.iss
;
; Override the local binary, version, name, or output directory with ISCC /D values:
;   iscc /DAppVersion=0.2.0 /DAppNumericVersion=0.2.0.0 ^
;     /DSourceExe=C:\path\to\Aorta.exe /DOutputDir=C:\path\to\out Aorta.iss
;
; The default paths below are relative to this script's directory.
; Authenticode signing is optional: without /DSignUninstaller this produces an unsigned setup.
; Build-Release.ps1 defines SignUninstaller and the aortasign sign tool (via ISCC /Saortasign=...)
; when AORTA_SIGN_THUMBPRINT is set, which also signs the generated uninstaller.

#ifndef AppName
  #define AppName "Aorta"
#endif

#ifndef AppPublisher
  #define AppPublisher "Aorta"
#endif

#ifndef AppVersion
  #define AppVersion "0.1.0"
#endif

; Must contain four numeric components for VersionInfoVersion.
#ifndef AppNumericVersion
  #define AppNumericVersion "0.1.0.0"
#endif

#ifndef SourceExe
  #define SourceExe "..\dist\windows-x64\Aorta.exe"
#endif

#ifndef ExeName
  #define ExeName "Aorta.exe"
#endif

#ifndef IconSource
  #define IconSource "..\brand\aorta.ico"
#endif

#ifndef OutputDir
  #define OutputDir "..\dist\installer"
#endif

[Setup]
; Stable identity: upgrades and uninstalls must keep this value unchanged.
AppId={{4C0D7A52-6E1B-4A95-9B2E-2F7C1D8E6A30}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher={#AppPublisher}
VersionInfoVersion={#AppNumericVersion}
VersionInfoProductVersion={#AppNumericVersion}
VersionInfoTextVersion={#AppVersion}
VersionInfoProductTextVersion={#AppVersion}
VersionInfoProductName={#AppName}
VersionInfoDescription={#AppName} Setup

; Windows x64 only. The bundled Aorta.exe is a native 64-bit executable.
ArchitecturesAllowed=x64compatible and not arm64
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0

; Fixed per-user installation: no elevation, no UAC prompt and no machine-wide mode.
PrivilegesRequired=lowest
DefaultDirName={localappdata}\Programs\{#AppName}
DisableDirPage=auto
DisableProgramGroupPage=yes
UsePreviousAppDir=yes

; Start Menu entry, optional desktop shortcut, and a per-user Installed Apps entry.
AllowNoIcons=yes
Uninstallable=yes
UninstallDisplayName={#AppName}
UninstallDisplayIcon={app}\Aorta.ico
CreateUninstallRegKey=yes
SetupIconFile={#IconSource}

; Optional Authenticode signing of Setup and the generated uninstaller. Build-Release.ps1 passes
; /DSignUninstaller=yes and /Saortasign=... only when signing is enabled with AORTA_SIGN_THUMBPRINT.
#ifdef SignUninstaller
SignedUninstaller=yes
SignTool=aortasign
#endif

; Upgrades: replace the executable, keep the existing directory, prompt to close
; a running Aorta.exe through Restart Manager, and never relaunch it.
CloseApplications=yes
CloseApplicationsFilter={#ExeName}
RestartApplications=no

; This package owns no default file associations, services, or machine-wide registry
; values. Optional Explorer "Open with Aorta" verbs write only to HKCU\Software\Classes
; and never change existing defaults. The optional PATH task edits only the per-user
; HKCU\Environment Path value; ChangesEnvironment=yes broadcasts the change.
ChangesAssociations=no
ChangesEnvironment=yes

OutputDir={#OutputDir}
OutputBaseFilename={#AppName}-Setup-{#AppVersion}-x64
; LZMA1 at max level with the 8 MiB dictionary and longest match search compresses the
; payload smaller than lzma2/max on this solid stream; ultra64 also compresses Inno's own
; Setup program harder. Measured ~11.7 KiB smaller setup than lzma2/max (no extra files).
Compression=lzma/max
LZMANumFastBytes=273
InternalCompressLevel=ultra64
SolidCompression=yes
WizardStyle=modern
SetupLogging=yes

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked
Name: "openwith"; Description: "Add Open with Aorta to the Explorer right-click menu for files and folders"; GroupDescription: "Explorer integration:"; Flags: unchecked
Name: "addtopath"; Description: "Add Aorta to PATH (start it from any terminal with 'Aorta')"; GroupDescription: "Shell integration:"; Flags: unchecked

[Files]
; Start the solid stream with the executable, then its icon and the text files together.
Source: "{#SourceExe}"; DestDir: "{app}"; DestName: "{#ExeName}"; Flags: ignoreversion
Source: "{#IconSource}"; DestDir: "{app}"; DestName: "Aorta.ico"; Flags: ignoreversion
Source: "..\THIRD-PARTY-NOTICES.md"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\README.md"; DestDir: "{app}"; DestName: "README.md"; Flags: ignoreversion
Source: "..\CODE-OSS-NOTICES.md"; DestDir: "{app}"; DestName: "CODE-OSS-NOTICES.md"; Flags: ignoreversion

[Icons]
Name: "{autoprograms}\{#AppName}"; Filename: "{app}\{#ExeName}"; IconFilename: "{app}\Aorta.ico"; WorkingDir: "{app}"; Comment: "{#AppName}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#ExeName}"; IconFilename: "{app}\Aorta.ico"; WorkingDir: "{app}"; Comment: "{#AppName}"; Tasks: desktopicon

; Optional per-user Explorer integration, all under HKCU\Software\Classes only.
; The top key of each tree carries uninsdeletekey so uninstall removes every value
; and subkey this package created. Existing file associations/defaults are untouched.
[Registry]
Root: HKCU; Subkey: "Software\Classes\*\shell\Aorta"; ValueType: string; ValueName: ""; ValueData: "Open with Aorta"; Flags: uninsdeletekey; Tasks: openwith
Root: HKCU; Subkey: "Software\Classes\*\shell\Aorta"; ValueType: string; ValueName: "Icon"; ValueData: "{app}\Aorta.ico"; Tasks: openwith
Root: HKCU; Subkey: "Software\Classes\*\shell\Aorta\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#ExeName}"" ""%1"""; Tasks: openwith
Root: HKCU; Subkey: "Software\Classes\Directory\shell\Aorta"; ValueType: string; ValueName: ""; ValueData: "Open with Aorta"; Flags: uninsdeletekey; Tasks: openwith
Root: HKCU; Subkey: "Software\Classes\Directory\shell\Aorta"; ValueType: string; ValueName: "Icon"; ValueData: "{app}\Aorta.ico"; Tasks: openwith
Root: HKCU; Subkey: "Software\Classes\Directory\shell\Aorta\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#ExeName}"" ""%1"""; Tasks: openwith
Root: HKCU; Subkey: "Software\Classes\Applications\Aorta.exe"; ValueType: string; ValueName: ""; ValueData: "Aorta"; Flags: uninsdeletekey; Tasks: openwith
Root: HKCU; Subkey: "Software\Classes\Applications\Aorta.exe"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "Aorta"; Tasks: openwith
Root: HKCU; Subkey: "Software\Classes\Applications\Aorta.exe\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: "{app}\Aorta.ico"; Tasks: openwith
Root: HKCU; Subkey: "Software\Classes\Applications\Aorta.exe\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#ExeName}"" ""%1"""; Tasks: openwith

[Run]
Filename: "{app}\{#ExeName}"; WorkingDir: "{app}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent

; Uninstall deliberately has no [UninstallDelete] entry. Inno Setup removes only files,
; shortcuts, registry keys and the uninstaller that this package installed, and removes
; {app} only when it is empty. Editor settings, session state and recovery snapshots live
; under %LOCALAPPDATA%\Aorta (outside {app}) and user projects are never touched.

[Code]
// Optional per-user PATH entry. ChangesEnvironment=yes makes Inno Setup broadcast
// WM_SETTINGCHANGE after install/uninstall so new terminals see the updated Path.
// Entries are compared case-insensitively with slash and surrounding-quote/trailing-slash
// normalization so repeated installs never add a duplicate.

function NormalizePathEntry(const Entry: String): String;
var
  S: String;
begin
  S := Trim(Entry);
  if (Length(S) >= 2) and (S[1] = '"') and (S[Length(S)] = '"') then
    S := Copy(S, 2, Length(S) - 2);
  S := Trim(S);
  StringChangeEx(S, '/', '\', True);
  while (Length(S) > 3) and (S[Length(S)] = '\') do
    Delete(S, Length(S), 1);
  Result := LowerCase(S);
end;

function PathContainsEntry(const Path, Entry: String): Boolean;
var
  Wanted, Rest, Part: String;
  P: Integer;
begin
  Result := False;
  Wanted := NormalizePathEntry(Entry);
  if Wanted = '' then
    Exit;
  Rest := Path;
  while Rest <> '' do
  begin
    P := Pos(';', Rest);
    if P = 0 then
    begin
      Part := Rest;
      Rest := '';
    end
    else
    begin
      Part := Copy(Rest, 1, P - 1);
      Rest := Copy(Rest, P + 1, Length(Rest) - P);
    end;
    if NormalizePathEntry(Part) = Wanted then
    begin
      Result := True;
      Exit;
    end;
  end;
end;

function AppendPathEntry(const Path, Entry: String): String;
begin
  if Trim(Path) = '' then
    Result := Entry
  else if Path[Length(Path)] = ';' then
    Result := Path + Entry
  else
    Result := Path + ';' + Entry;
end;

function RemovePathEntry(const Path, Entry: String; var Changed: Boolean): String;
var
  Wanted, Rest, Part, Joined: String;
  P: Integer;
begin
  Changed := False;
  Wanted := NormalizePathEntry(Entry);
  Joined := '';
  Rest := Path;
  while Rest <> '' do
  begin
    P := Pos(';', Rest);
    if P = 0 then
    begin
      Part := Rest;
      Rest := '';
    end
    else
    begin
      Part := Copy(Rest, 1, P - 1);
      Rest := Copy(Rest, P + 1, Length(Rest) - P);
    end;
    if (Wanted <> '') and (NormalizePathEntry(Part) = Wanted) then
      Changed := True
    else if Joined = '' then
      Joined := Part
    else
      Joined := Joined + ';' + Part;
  end;
  Result := Joined;
end;

procedure AddAppToUserPath;
var
  Path, AppDir: String;
begin
  AppDir := ExpandConstant('{app}');
  if not RegQueryStringValue(HKCU, 'Environment', 'Path', Path) then
    Path := '';
  if not PathContainsEntry(Path, AppDir) then
    RegWriteExpandStringValue(HKCU, 'Environment', 'Path', AppendPathEntry(Path, AppDir));
end;

procedure RemoveAppFromUserPath;
var
  Path, AppDir, Updated: String;
  Changed: Boolean;
begin
  AppDir := ExpandConstant('{app}');
  if RegQueryStringValue(HKCU, 'Environment', 'Path', Path) then
  begin
    Updated := RemovePathEntry(Path, AppDir, Changed);
    if Changed then
    begin
      if Updated = '' then
        RegDeleteValue(HKCU, 'Environment', 'Path')
      else
        RegWriteExpandStringValue(HKCU, 'Environment', 'Path', Updated);
    end;
  end;
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if (CurStep = ssPostInstall) and WizardIsTaskSelected('addtopath') then
    AddAppToUserPath;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usUninstall then
    RemoveAppFromUserPath;
end;
