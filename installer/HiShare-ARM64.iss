#define MyAppName "HiShare"
#define MyAppVersion "1.8.6"
#define MyAppPublisher "LCH (Windows ARM64 Port)"
#define MyAppURL "https://github.com/SoulLinkIly/HiShare"
#define MyAppExeName "hishare.exe"
#define MyCliExeName "hishare-cli.exe"

[Setup]
AppId={{6D69386B-5E62-4C32-A9F5-9B7C5E8A1860}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppVerName={#MyAppName} {#MyAppVersion} (Windows ARM64)
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppSupportURL={#MyAppURL}
AppUpdatesURL={#MyAppURL}
DefaultDirName={autopf}\{#MyAppName}
DefaultGroupName={#MyAppName}
AllowNoIcons=yes
LicenseFile=..\LICENSE
OutputDir=C:\Users\胡天泽\Downloads
OutputBaseFilename=HiShare-{#MyAppVersion}-windows-arm64-setup
SetupIconFile=..\src\assets\hishare.ico
UninstallDisplayIcon={app}\bin\{#MyAppExeName}
UninstallDisplayName={#MyAppName} {#MyAppVersion} (ARM64)
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=arm64
ArchitecturesInstallIn64BitMode=arm64
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ChangesEnvironment=yes
CloseApplications=force
RestartApplications=no

[Languages]
Name: "chinesesimplified"; MessagesFile: "compiler:Languages\ChineseSimplified.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"
Name: "addtopath"; Description: "将命令行工具 (hishare-cli) 目录添加到用户 PATH 环境变量"; GroupDescription: "附加任务:"
Name: "autostart"; Description: "开机自动启动 HiShare"; GroupDescription: "附加任务:"; Flags: unchecked

[Files]
Source: "..\bin\{#MyAppExeName}"; DestDir: "{app}\bin"; Flags: ignoreversion
Source: "..\bin\{#MyCliExeName}"; DestDir: "{app}\bin"; Flags: ignoreversion
Source: "..\README.md"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\使用说明.md"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\版本说明.md"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\LICENSE"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\NOTICE.md"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\bin\{#MyAppExeName}"
Name: "{group}\使用说明"; Filename: "{app}\使用说明.md"
Name: "{group}\{cm:UninstallProgram,{#MyAppName}}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\bin\{#MyAppExeName}"; Tasks: desktopicon

[Registry]
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: string; ValueName: "HiShare"; ValueData: """{app}\bin\{#MyAppExeName}"""; Flags: uninsdeletevalue; Tasks: autostart

[Run]
Filename: "{app}\bin\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#StringChange(MyAppName, '&', '&&')}}"; Flags: nowait postinstall skipifsilent

[Code]
const
  EnvKey = 'Environment';

procedure AddToUserPath(DirToAdd: string);
var
  Paths: string;
begin
  if not RegQueryStringValue(HKEY_CURRENT_USER, EnvKey, 'Path', Paths) then
    Paths := '';

  if Pos(';' + Uppercase(DirToAdd) + ';', ';' + Uppercase(Paths) + ';') = 0 then
  begin
    if (Length(Paths) > 0) and (Paths[Length(Paths)] <> ';') then
      Paths := Paths + ';';
    Paths := Paths + DirToAdd;
    RegWriteExpandStringValue(HKEY_CURRENT_USER, EnvKey, 'Path', Paths);
  end;
end;

procedure RemoveFromUserPath(DirToRemove: string);
var
  Paths, NewPaths, Part: string;
  P: Integer;
begin
  if not RegQueryStringValue(HKEY_CURRENT_USER, EnvKey, 'Path', Paths) then
    Exit;

  NewPaths := '';
  while Length(Paths) > 0 do
  begin
    P := Pos(';', Paths);
    if P = 0 then
    begin
      Part := Paths;
      Paths := '';
    end
    else
    begin
      Part := Copy(Paths, 1, P - 1);
      Delete(Paths, 1, P);
    end;

    if (Part <> '') and (Uppercase(Part) <> Uppercase(DirToRemove)) then
    begin
      if NewPaths <> '' then
        NewPaths := NewPaths + ';';
      NewPaths := NewPaths + Part;
    end;
  end;

  RegWriteExpandStringValue(HKEY_CURRENT_USER, EnvKey, 'Path', NewPaths);
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if (CurStep = ssPostInstall) and WizardIsTaskSelected('addtopath') then
    AddToUserPath(ExpandConstant('{app}\bin'));
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usPostUninstall then
    RemoveFromUserPath(ExpandConstant('{app}\bin'));
end;
