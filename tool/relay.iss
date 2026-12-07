; Standalone Windows installer for the 1元中转 edition.
#ifndef BundleDir
  #error BundleDir is not defined
#endif
#ifndef AppVersion
  #error AppVersion is not defined
#endif
#ifndef OutDir
  #error OutDir is not defined
#endif
#ifndef Arch
  #define Arch "x64"
#endif
#if Arch == "arm64"
  #define ArchSuffix "-arm64"
#else
  #define ArchSuffix ""
#endif
#define VersionNumber Copy(AppVersion, 1, Pos("+", AppVersion) - 1)
#if Pos("+", AppVersion) == 0
  #undef VersionNumber
  #define VersionNumber AppVersion
#endif

[Setup]
AppId={{e61181c5-473c-41fd-baf7-5dbbb270d92a}
AppName=1元中转
AppVersion={#VersionNumber}
AppPublisher=1元中转
AppVerName=1元中转 {#VersionNumber}
DefaultDirName={autopf}\1元中转
DefaultGroupName=1元中转
UninstallDisplayName=1元中转
UninstallDisplayIcon={app}\mxouai-relay.exe
OutputBaseFilename=1元中转-{#VersionNumber}-setup{#ArchSuffix}
OutputDir={#OutDir}
VersionInfoVersion={#VersionNumber}.0
VersionInfoDescription=1元中转 Installer
VersionInfoProductName=1元中转
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
#if Arch == "arm64"
ArchitecturesAllowed=arm64
ArchitecturesInstallIn64BitMode=arm64
#else
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
#endif
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
DisableProgramGroupPage=yes
CloseApplications=force
SetupLogging=yes

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Files]
Source: "{#BundleDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\1元中转"; Filename: "{app}\mxouai-relay.exe"
Name: "{group}\{cm:UninstallProgram,1元中转}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\1元中转"; Filename: "{app}\mxouai-relay.exe"; Tasks: desktopicon

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; Flags: unchecked
