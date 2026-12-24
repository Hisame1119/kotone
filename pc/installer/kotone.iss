; Inno Setup script for Kotone PC Edition (GPL-3.0; credits are in pc/NOTICE).
; Needs Inno Setup 6.7.1. Languages, images and checks: pc/installer/README.md.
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
#define IssuesUrl "https://github.com/Hisame1119/kotone/issues"
#define X64Setup "kotone-setup-" + AppVersion + ".exe"
; BinDir can be given on the command line (/DBinDir=...) to package a build from elsewhere.
#ifdef Arm64
  #define Arch "arm64"
  #define Suffix "-arm64"
  #ifndef BinDir
    #define BinDir "..\target\aarch64-pc-windows-msvc\release"
  #endif
#else
  #define Arch "x64compatible"
  #define Suffix ""
  #ifndef BinDir
    #define BinDir "..\target\release"
  #endif
#endif

[Setup]
AppId={{9A6E4D12-5C8B-4E73-A10F-3B8E2C6D1A09}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher=Kotone
AppPublisherURL=https://github.com/Hisame1119/kotone
AppSupportURL={#IssuesUrl}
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
; Follows Windows' light or dark mode, with Kotone's sunset images and color in both.
WizardStyle=modern dynamic
WizardImageFile=assets\wizard-banner-light.png
WizardImageFileDynamicDark=assets\wizard-banner-dark.png
WizardImageBackColor=#FFF7F2
WizardImageBackColorDynamicDark=#26110D
WizardSmallImageFile=assets\wizard-small.png
WizardSmallImageFileDynamicDark=assets\wizard-small.png
SetupIconFile=..\assets\icon\kotone.ico
UninstallDisplayIcon={app}\{#AppExe}
CloseApplications=yes
LicenseFile=..\LICENSE

; The wizard opens in Windows' display language. If it isn't offered here, the user picks
; one from a list that starts on English.
LanguageDetectionMethod=uilanguage
ShowLanguageDialog=auto

; The app's locales (pc/locales) and their installer languages; the first is the fallback.
; hi-IN, id-ID and ro-RO have no complete message file for Inno Setup 6.7.1, so they fall
; back to English. The full table is in pc/installer/README.md.
[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"
Name: "ar"; MessagesFile: "compiler:Languages\Arabic.isl"
Name: "de"; MessagesFile: "compiler:Languages\German.isl"
Name: "es"; MessagesFile: "compiler:Languages\Spanish.isl"
Name: "fr"; MessagesFile: "compiler:Languages\French.isl"
Name: "he"; MessagesFile: "compiler:Languages\Hebrew.isl"
Name: "it"; MessagesFile: "compiler:Languages\Italian.isl"
Name: "ja"; MessagesFile: "compiler:Languages\Japanese.isl"
Name: "ko"; MessagesFile: "compiler:Languages\Korean.isl"
Name: "nl"; MessagesFile: "compiler:Languages\Dutch.isl"
Name: "pl"; MessagesFile: "compiler:Languages\Polish.isl"
Name: "ptbr"; MessagesFile: "compiler:Languages\BrazilianPortuguese.isl"
Name: "pt"; MessagesFile: "compiler:Languages\Portuguese.isl"
Name: "ru"; MessagesFile: "compiler:Languages\Russian.isl"
Name: "th"; MessagesFile: "compiler:Languages\Thai.isl"
Name: "tr"; MessagesFile: "compiler:Languages\Turkish.isl"
Name: "uk"; MessagesFile: "compiler:Languages\Ukrainian.isl"
Name: "vi"; MessagesFile: "languages\Vietnamese.isl"
Name: "zhcn"; MessagesFile: "languages\ChineseSimplified.isl"
Name: "zhtw"; MessagesFile: "languages\ChineseTraditional.isl"

#include "messages.iss"
[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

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

[Code]
{ The usage notes come before the license. Inno Setup's own information page
  (InfoBeforeFile) would come after it, so this is a page of our own. }
procedure InitializeWizard;
var
  NotesPage: TOutputMsgMemoWizardPage;
begin
  NotesPage := CreateOutputMsgMemoPage(wpWelcome, CustomMessage('UsageNotesCaption'),
    CustomMessage('UsageNotesDescription'), CustomMessage('UsageNotesSub'), '');
  { The page's text parameter is an AnsiString; set here, it keeps every script. }
  NotesPage.RichEditViewer.UseRichEdit := False;
  NotesPage.RichEditViewer.Text := CustomMessage('UsageNotesBody');
end;
