; Pocket NAS - Windows installer (Inno Setup 6.3 or newer)
;
; Built by .github/workflows/release.yml. To build it by hand on Windows:
;   iscc /DAppVersion=1.2.3 /DAppVersionNumeric=1.2.3.0 /DSourceExe=C:\path\to\pocket-nas-server.exe /DOutputDir=C:\out pocket-nas.iss
;
; What it installs: the server program, a launcher, shortcuts, the licence and a short readme.
; What it never installs or removes: your data. The database lives in %APPDATA%\PocketNAS
; and your shared folders are wherever you chose them. The uninstaller leaves both alone.

#if VER < EncodeVer(6, 3, 0)
  #error Inno Setup 6.3 or newer is required.
#endif

#ifndef AppVersion
  #define AppVersion "0.0.0-dev"
#endif
; Windows file version must be four plain numbers, so a tag like 1.2.3-rc1 needs 1.2.3.0 here.
#ifndef AppVersionNumeric
  #define AppVersionNumeric "0.0.0.0"
#endif
#ifndef SourceExe
  #error Pass /DSourceExe=path\to\pocket-nas-server.exe
#endif
#ifndef OutputDir
  #define OutputDir "..\..\dist"
#endif
#ifndef OutputName
  #define OutputName "pocket-nas-setup"
#endif

#define AppName "Pocket NAS"
#define AppExe "pocket-nas-server.exe"
#define FirewallRule "Pocket NAS (private networks)"

[Setup]
; Fixed identifier so upgrades replace the old install. Not a secret.
AppId={{54E2F3FA-2E86-49F5-B144-E0F9D8FCC6E5}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher=Pocket NAS contributors
AppPublisherURL=https://github.com/all3n2601/pocket-nas
AppSupportURL=https://github.com/all3n2601/pocket-nas/issues
AppUpdatesURL=https://github.com/all3n2601/pocket-nas/releases
DefaultDirName={autopf}\{#AppName}
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
; Program Files and the optional firewall rule both need administrator rights.
PrivilegesRequired=admin
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
LicenseFile=..\..\LICENSE
InfoAfterFile=first-run.txt
OutputDir={#OutputDir}
OutputBaseFilename={#OutputName}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
UninstallDisplayName={#AppName}
UninstallDisplayIcon={app}\{#AppExe}
VersionInfoVersion={#AppVersionNumeric}
VersionInfoDescription={#AppName} setup
; Ask the user to close a running server before files are replaced.
CloseApplications=yes
CloseApplicationsFilter={#AppExe}
RestartApplications=no

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "autostart"; Description: "Start Pocket NAS when I sign in to Windows"; Flags: unchecked
Name: "firewall"; Description: "Allow phones and other computers on my home network to connect (adds a Windows Firewall rule for private networks only)"; Flags: unchecked
Name: "desktopicon"; Description: "Create a desktop shortcut"; Flags: unchecked

[Files]
Source: "{#SourceExe}"; DestDir: "{app}"; Flags: ignoreversion
Source: "start-pocket-nas.cmd"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\..\LICENSE"; DestDir: "{app}"; DestName: "LICENSE.txt"; Flags: ignoreversion
Source: "first-run.txt"; DestDir: "{app}"; DestName: "README.txt"; Flags: ignoreversion

[INI]
Filename: "{app}\Open Pocket NAS in browser.url"; Section: "InternetShortcut"; Key: "URL"; String: "http://127.0.0.1:8787"

[Icons]
Name: "{group}\Start Pocket NAS"; Filename: "{app}\start-pocket-nas.cmd"; WorkingDir: "{app}"; IconFilename: "{app}\{#AppExe}"; Comment: "Start the Pocket NAS server"
Name: "{group}\Open Pocket NAS in browser"; Filename: "{app}\Open Pocket NAS in browser.url"
Name: "{group}\Read me first"; Filename: "{app}\README.txt"
Name: "{group}\Uninstall Pocket NAS"; Filename: "{uninstallexe}"
Name: "{userdesktop}\Start Pocket NAS"; Filename: "{app}\start-pocket-nas.cmd"; WorkingDir: "{app}"; IconFilename: "{app}\{#AppExe}"; Tasks: desktopicon
Name: "{userstartup}\Pocket NAS"; Filename: "{app}\start-pocket-nas.cmd"; WorkingDir: "{app}"; IconFilename: "{app}\{#AppExe}"; Flags: runminimized; Tasks: autostart

[Run]
; Only private networks (home or work Wi-Fi). Never the Public profile.
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall delete rule name=""{#FirewallRule}"""; Flags: runhidden waituntilterminated; Tasks: firewall
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall add rule name=""{#FirewallRule}"" dir=in action=allow program=""{app}\{#AppExe}"" enable=yes profile=private"; Flags: runhidden waituntilterminated; Tasks: firewall; StatusMsg: "Adding firewall rule for private networks..."
Filename: "{app}\start-pocket-nas.cmd"; Description: "Start Pocket NAS now"; WorkingDir: "{app}"; Flags: postinstall nowait skipifsilent

[UninstallRun]
; Harmless if the rule was never added.
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall delete rule name=""{#FirewallRule}"""; Flags: runhidden waituntilterminated; RunOnceId: "RemovePocketNasFirewallRule"

[UninstallDelete]
; Only the shortcut file we created. The data folder is never listed here on purpose.
Type: files; Name: "{app}\Open Pocket NAS in browser.url"

[Code]
procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usPostUninstall then
  begin
    if not UninstallSilent then
      MsgBox('Pocket NAS was removed.' + #13#10 + #13#10 +
        'Your data was not touched. The database is in:' + #13#10 +
        ExpandConstant('{userappdata}\PocketNAS') + #13#10 + #13#10 +
        'Your shared folders and files were not touched either. ' +
        'Delete that folder yourself if you want to start from scratch.',
        mbInformation, MB_OK);
  end;
end;
