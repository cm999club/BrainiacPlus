; The Windows installer (Inno Setup 6.7), built by build_setup.ps1.
; For the person alone, in %LOCALAPPDATA%\Programs: no administrator password,
; and an update installs over the version already there.
; Rules: .claude/rules/aggiornamenti.md

#ifndef AppVersion
  #error Run build_setup.ps1: it passes AppVersion, NumericVersion, AppFiles, WebView2Setup and OutDir
#endif

[Setup]
; Never change the AppId: Windows recognises the installed app by it.
AppId={{7B1E3C52-6B0C-4E0B-9C1D-9A9E5D2C7F41}
AppName=BrainiacPlus
AppVersion={#AppVersion}
AppVerName=BrainiacPlus {#AppVersion}
AppPublisher=cm999club
AppPublisherURL=https://github.com/cm999club/BrainiacPlus
AppUpdatesURL=https://github.com/cm999club/BrainiacPlus/releases
VersionInfoVersion={#NumericVersion}
PrivilegesRequired=lowest
DefaultDirName={localappdata}\Programs\BrainiacPlus
DisableProgramGroupPage=yes
DisableReadyPage=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
; An open BrainiacPlus is asked to close, never killed: it may be working.
CloseApplications=yes
RestartApplications=no
OutputDir={#OutDir}
OutputBaseFilename=brainiac-plus-windows-x64-setup
SetupIconFile=..\..\..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\brainiac_plus.exe
WizardStyle=modern dynamic
WizardImageFile=wizard.png
WizardSmallImageFile=wizard_small.png
Compression=lzma2/max
SolidCompression=yes

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"
Name: "it"; MessagesFile: "compiler:Languages\Italian.isl"
Name: "es"; MessagesFile: "compiler:Languages\Spanish.isl"
Name: "pt"; MessagesFile: "compiler:Languages\BrazilianPortuguese.isl"

[CustomMessages]
en.WebPart=Installing Microsoft's web component (WebView2)…
it.WebPart=Installo il componente web di Microsoft (WebView2)…
es.WebPart=Instalando el componente web de Microsoft (WebView2)…
pt.WebPart=Instalando o componente web da Microsoft (WebView2)…
en.WebPartMissing=Microsoft's web component (WebView2) could not be installed: maybe there is no internet. BrainiacPlus opens anyway, but the web pages inside the app won't show. Run this installer again to retry.
it.WebPartMissing=Il componente web di Microsoft (WebView2) non si è installato: forse manca internet. BrainiacPlus si apre lo stesso, ma le pagine web dentro l'app non si vedono. Per riprovare, riapri questo installer.
es.WebPartMissing=No se pudo instalar el componente web de Microsoft (WebView2): quizá no hay internet. BrainiacPlus se abre igualmente, pero las páginas web dentro de la app no se verán. Para reintentar, abre de nuevo este instalador.
pt.WebPartMissing=Não foi possível instalar o componente web da Microsoft (WebView2): talvez não haja internet. O BrainiacPlus abre mesmo assim, mas as páginas web dentro do app não aparecem. Para tentar de novo, abra este instalador outra vez.
en.MediaMissing=This Windows (an "N" edition) lacks Microsoft's media features, and BrainiacPlus won't open without them. Add "Media Feature Pack" in Settings > Optional features, restart, then open BrainiacPlus.%n%nInstall it anyway?
it.MediaMissing=A questo Windows (edizione "N") mancano i componenti multimediali di Microsoft, e senza BrainiacPlus non si apre. Aggiungi "Media Feature Pack" in Impostazioni > Funzionalità facoltative, riavvia e poi apri BrainiacPlus.%n%nInstallo lo stesso?
es.MediaMissing=A este Windows (edición "N") le faltan los componentes multimedia de Microsoft, y sin ellos BrainiacPlus no se abre. Añade "Media Feature Pack" en Configuración > Características opcionales, reinicia y abre BrainiacPlus.%n%n¿Instalar de todos modos?
pt.MediaMissing=Faltam neste Windows (edição "N") os componentes de mídia da Microsoft, e sem eles o BrainiacPlus não abre. Adicione o "Media Feature Pack" em Configurações > Recursos opcionais, reinicie e abra o BrainiacPlus.%n%nInstalar mesmo assim?

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"

[InstallDelete]
; What an older version had and this one doesn't.
Type: filesandordirs; Name: "{app}\data\flutter_assets"

[Files]
Source: "{#AppFiles}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "{#WebView2Setup}"; DestName: "MicrosoftEdgeWebview2Setup.exe"; Flags: dontcopy

[Icons]
Name: "{autoprograms}\BrainiacPlus"; Filename: "{app}\brainiac_plus.exe"
Name: "{autodesktop}\BrainiacPlus"; Filename: "{app}\brainiac_plus.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\brainiac_plus.exe"; Description: "{cm:LaunchProgram,BrainiacPlus}"; Flags: nowait postinstall skipifsilent

[UninstallDelete]
; The web component's own cache. ~\.brainiac and the projects stay.
Type: filesandordirs; Name: "{app}\brainiac_plus.exe.WebView2"

[Code]
const
  { Where Microsoft says to look for the Evergreen runtime. }
  WebView2Key = 'Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}';

function HasWebView2: Boolean;
var
  Version: String;
begin
  Result :=
    (RegQueryStringValue(HKLM32, 'SOFTWARE\' + WebView2Key, 'pv', Version) and
      (Version <> '') and (Version <> '0.0.0.0')) or
    (RegQueryStringValue(HKCU, 'Software\' + WebView2Key, 'pv', Version) and
      (Version <> '') and (Version <> '0.0.0.0'));
end;

function InitializeSetup: Boolean;
begin
  Result := FileExists(ExpandConstant('{sys}\mfplat.dll')) or
    (SuppressibleMsgBox(CustomMessage('MediaMissing'), mbConfirmation,
      MB_YESNO, IDYES) = IDYES);
end;

procedure CurStepChanged(CurStep: TSetupStep);
var
  Code: Integer;
begin
  if (CurStep <> ssPostInstall) or HasWebView2 then
    exit;
  WizardForm.StatusLabel.Caption := CustomMessage('WebPart');
  ExtractTemporaryFile('MicrosoftEdgeWebview2Setup.exe');
  if Exec(ExpandConstant('{tmp}\MicrosoftEdgeWebview2Setup.exe'),
    '/silent /install', '', SW_HIDE, ewWaitUntilTerminated, Code) then
    Log(Format('WebView2 setup: %d', [Code]))
  else
    Log('WebView2 setup did not start: ' + SysErrorMessage(Code));
end;

procedure CurPageChanged(CurPageID: Integer);
begin
  if (CurPageID = wpFinished) and not HasWebView2 then
  begin
    WizardForm.FinishedLabel.Caption := CustomMessage('WebPartMissing');
    WizardForm.AdjustLabelHeight(WizardForm.FinishedLabel);
    WizardForm.RunList.Top := WizardForm.FinishedLabel.Top +
      WizardForm.FinishedLabel.Height + ScaleY(12);
  end;
end;
