; Inno Setup script for Kotone PC Edition (GPL-3.0, based on grapedjuice/ytm-rs).
; Build: cargo build --release --manifest-path pc/Cargo.toml, then
;   iscc pc\installer\kotone.iss
; Output: pc\installer\Output\kotone-setup-<version>.exe
; ARM64: cargo build --release --target aarch64-pc-windows-msvc --manifest-path pc/Cargo.toml, then
;   iscc /DArm64 pc\installer\kotone.iss  ->  kotone-setup-<version>-arm64.exe

#define AppName "Kotone"
#ifndef AppVersion
  #define AppVersion "0.2.0"
#endif
#define AppExe "kotone.exe"
#ifdef Arm64
  #define Arch "arm64"
  #define Suffix "-arm64"
  #define BinDir "..\target\aarch64-pc-windows-msvc\release"
#else
  #define Arch "x64compatible"
  #define Suffix ""
  #define BinDir "..\target\release"
#endif

[Setup]
AppId={{9A6E4D12-5C8B-4E73-A10F-3B8E2C6D1A09}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher=Kotone (based on grapedjuice/ytm-rs)
AppPublisherURL=https://github.com/Hisame1119/ytm-lyrics-ios
AppSupportURL=https://github.com/Hisame1119/ytm-lyrics-ios/issues
DefaultDirName={autopf}\{#AppName}
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
; Per-user install by default (no UAC prompt); the user can pick all-users instead.
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed={#Arch}
ArchitecturesInstallIn64BitMode={#Arch}
MinVersion=10.0
OutputBaseFilename=kotone-setup-{#AppVersion}{#Suffix}
Compression=lzma2/ultra
SolidCompression=yes
WizardStyle=modern
SetupIconFile=..\assets\icon\icon.ico
UninstallDisplayIcon={app}\{#AppExe}
CloseApplications=yes
LicenseFile=..\LICENSE

#ifdef Arm64
[Messages]
WindowsVersionNotSupported=This is the Kotone installer for Windows on ARM PCs, and this PC has an Intel or AMD processor.%n%nDownload kotone-setup-{#AppVersion}.exe instead, the one without -arm64 in its name.
#endif

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#BinDir}\{#AppExe}"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\README.md"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\LICENSE"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\NOTICE"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{group}\{#AppName}"; Filename: "{app}\{#AppExe}"
Name: "{group}\Uninstall {#AppName}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon

[Registry]
; kotone:// links (jam invites / show). HKA is HKCU for per-user installs, HKLM for all-users.
; The installed app also re-registers itself under HKCU on launch.
Root: HKA; Subkey: "Software\Classes\kotone"; ValueType: string; ValueName: ""; ValueData: "URL:Kotone Protocol"; Flags: uninsdeletekey
Root: HKA; Subkey: "Software\Classes\kotone"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKA; Subkey: "Software\Classes\kotone\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: """{app}\{#AppExe}"",0"
Root: HKA; Subkey: "Software\Classes\kotone\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#AppExe}"" ""%1"""
; Settings > General > Open when you sign in writes this value; it goes with the app.
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: none; ValueName: "kotone"; Flags: uninsdeletevalue dontcreatekey

[UninstallDelete]
; Installers downloaded by the in-app updater.
Type: filesandordirs; Name: "{userappdata}\kotone\data\updates"
; The app's own Start menu shortcut on an all-users install, for a custom app icon.
Type: files; Name: "{userprograms}\{#AppName}\{#AppName}.lnk"
Type: dirifempty; Name: "{userprograms}\{#AppName}"

[Run]
Filename: "{app}\{#AppExe}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent
