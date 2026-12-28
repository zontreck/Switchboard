; Makes build\windows-installer\switchboardbot-windows-setup.exe, the installer
; of the Discord bot, with Inno Setup. Run tools\windows-installer.ps1 -Bot,
; which passes:
;   MyAppVersion  the version, as in pubspec.yaml
;   ReleaseDir    the folder with the bot that was built
;
; With /PORTABLE=1 it only copies the files to /DIR. That is how the bot updates
; itself, see bot\Main\Updating\AtlantisReleases.cs.

#define MyAppName "Switchboard Bot"
#define MyAppExeName "switchboardbot.exe"
#define MyAppURL "https://git.zontreck.com/Astara/Switchboard"
; Identifies the bot to Windows: never change it, or updates install twice.
#define MyAppGuid "79A59E5A-B044-4F60-9C4D-311AA301F118"

[Setup]
AppId={{{#MyAppGuid}}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher=Astara Studios
AppPublisherURL={#MyAppURL}
AppSupportURL={#MyAppURL}
AppUpdatesURL={#MyAppURL}
SourceDir=..\..
OutputDir=build\windows-installer
OutputBaseFilename=switchboardbot-windows-setup
SetupIconFile=bot\Icon\switchboardbot.ico
UninstallDisplayIcon={app}\{#MyAppExeName}
DefaultDirName={autopf}\{#MyAppName}
DisableProgramGroupPage=yes
; Also Windows 11 on Arm, which can run it.
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
; Installs for one person without asking for an administrator, or for everyone.
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
Uninstallable=not IsPortable
CreateUninstallRegKey=not IsPortable
CloseApplications=yes
Compression=lzma2
SolidCompression=yes
WizardStyle=modern

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#ReleaseDir}\{#MyAppExeName}"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{autoprograms}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Check: not IsPortable
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon; Check: not IsPortable

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#MyAppName}}"; Flags: nowait postinstall skipifsilent

[Code]
function IsPortable: Boolean;
begin
  Result := ExpandConstant('{param:PORTABLE|0}') = '1';
end;

{ Starts the bot if exactly this version is installed. }
function StartInstalled(Root: Integer): Boolean;
var
  Key, Version, Folder, Exe: String;
  Code: Integer;
begin
  Key := 'Software\Microsoft\Windows\CurrentVersion\Uninstall\{{#MyAppGuid}}_is1';
  Result := RegQueryStringValue(Root, Key, 'DisplayVersion', Version) and
    (Version = '{#MyAppVersion}') and
    RegQueryStringValue(Root, Key, 'InstallLocation', Folder);
  if Result then
  begin
    Exe := AddBackslash(Folder) + '{#MyAppExeName}';
    Result := FileExists(Exe) and Exec(Exe, '', Folder, SW_SHOWNORMAL, ewNoWait, Code);
  end;
end;

{ Atlantis starts this program each time somebody starts the bot there. It only
  has to install once, and otherwise passes that on. }
function InitializeSetup: Boolean;
begin
  Result := IsPortable or (GetEnv('ATLANTIS_PRODUCT') = '') or
    not (StartInstalled(HKCU) or StartInstalled(HKLM));
end;
