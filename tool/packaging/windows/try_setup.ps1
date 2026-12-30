# Tries the installer for real on a throwaway Windows machine of GitHub:
# install, open, install over the open app, remove, then the wizard by hand
# with pictures. It removes WebView2 from the machine: never run it on a PC.
param(
  [Parameter(Mandatory)][string]$Setup,
  [Parameter(Mandatory)][string]$Pictures
)
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true') { throw 'Only on a GitHub machine: it removes programs.' }
$Setup = (Resolve-Path $Setup).Path
$Pictures = (New-Item -ItemType Directory -Force $Pictures).FullName
$app = "$env:LOCALAPPDATA\Programs\BrainiacPlus"
$exe = "$app\brainiac_plus.exe"
$link = "$([Environment]::GetFolderPath('Programs'))\BrainiacPlus.lnk"
$entry = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{7B1E3C52-6B0C-4E0B-9C1D-9A9E5D2C7F41}_is1'
$client = 'Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}'

function Assert($ok, $what) { if (-not $ok) { throw "NO: $what" }; Write-Host "ok: $what" }
function WebView2 {
  foreach ($k in "HKLM:\SOFTWARE\WOW6432Node\$client", "HKCU:\Software\$client") {
    $v = (Get-ItemProperty $k -ErrorAction Ignore).pv
    if ($v -and $v -ne '0.0.0.0') { return $v }
  }
}
function Run-Setup($file, $log) {
  $p = Start-Process $file "/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /LOG=`"$Pictures\$log`"" -PassThru
  if (-not $p.WaitForExit(300000)) { $p.Kill(); throw "$log`: still running after 5 minutes" }
  Assert ($p.ExitCode -eq 0) "$log ends with 0 (it said $($p.ExitCode))"
}
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
function Picture($name) {
  $b = [Windows.Forms.Screen]::PrimaryScreen.Bounds
  $bmp = [Drawing.Bitmap]::new($b.Width, $b.Height)
  [Drawing.Graphics]::FromImage($bmp).CopyFromScreen($b.Location, [Drawing.Point]::Empty, $b.Size)
  $bmp.Save("$Pictures\$name.png")
}

# A Windows without the web component.
$old = Get-ChildItem "${env:ProgramFiles(x86)}\Microsoft\EdgeWebView\Application\*\Installer\setup.exe" -ErrorAction Ignore | Select-Object -First 1
if ($old) { Start-Process $old.FullName '--uninstall --msedgewebview --system-level --force-uninstall' -Wait }
$before = WebView2
Write-Host "WebView2 before: $(if ($before) { $before } else { 'none' })"

Run-Setup $Setup 'install.log'
Assert (Test-Path $exe) 'the app is in the person''s own programs'
Assert (Test-Path $link) 'it is in the Start menu'
Assert ((Get-ItemProperty $entry).DisplayName -like 'BrainiacPlus*') 'Windows lists it among the apps'
Assert (WebView2) "WebView2 is there: $(WebView2)"

$p = Start-Process $exe -PassThru
Start-Sleep 25
$p.Refresh()
Picture 'app'
Assert (-not $p.HasExited) 'the app opens and stays open'
Assert ($p.MainWindowTitle -eq 'BrainiacPlus') "its window is there: «$($p.MainWindowTitle)»"
foreach ($dll in 'msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll') {
  $from = ($p.Modules | Where-Object ModuleName -eq $dll).FileName
  Assert ($from -and $from.StartsWith($app, 'OrdinalIgnoreCase')) "$dll comes from the app: $from"
}

# After the first run: the dashboard, with the Core on the desktop. On a real
# PC the app died here within seconds (2026-12-30): two Flutter engines in one
# process. So: it stays open, and the Core is a process of its own.
Add-Type -Namespace Try -Name Win -MemberDefinition @'
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindow(string type, string title);
[DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr window);
[DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr window, out uint process);
[DllImport("kernel32.dll")] public static extern IntPtr CreateRemoteThread(IntPtr process, IntPtr security, UIntPtr stack, IntPtr start, IntPtr argument, uint flags, IntPtr id);
'@
function Core-Process($seconds, $not = 0) {
  foreach ($i in 1..$seconds) {
    $id = [uint32]0
    $window = [Try.Win]::FindWindow('BRAINIACPLUS_CORE_WINDOW', [NullString]::Value)
    [void][Try.Win]::GetWindowThreadProcessId($window, [ref]$id)
    if ($id -and $id -ne $not -and [Try.Win]::IsWindowVisible($window)) { return [int]$id }
    Start-Sleep 1
  }
}
$logs = "$env:USERPROFILE\.brainiac\logs"
function Crash-Reports { @(Get-ChildItem "$logs\crash-*.txt" -ErrorAction Ignore) }

$p.Kill(); $p.WaitForExit()
$settings = New-Item -ItemType Directory -Force "$env:APPDATA\cm999club\BrainiacPlus"
[IO.File]::WriteAllText("$settings\shared_preferences.json", '{"flutter.setup_completed":true}')
$p = Start-Process $exe -PassThru
$core = Core-Process 40
Picture 'dashboard'
foreach ($i in 1..9) { if (-not $p.HasExited) { Start-Sleep 10 } }
Picture 'dashboard-after-90-seconds'
foreach ($r in Crash-Reports) { Write-Host $r.Name; Get-Content $r | Write-Host }
Assert (-not $p.HasExited) 'with the dashboard and the Core on the desktop the app stays open'
Assert $core 'the Core is on the desktop'
Assert ($core -ne $p.Id) "and is a process of its own ($core, the app is $($p.Id))"
Assert ((Crash-Reports).Count -eq 0) 'nothing crashed'

# The Core falls: the app does not, the reason is written, she comes back.
[void][Try.Win]::CreateRemoteThread((Get-Process -Id $core).Handle, 0, [UIntPtr]::Zero, 0x10, 0, 0, 0)
$again = Core-Process 30 $core
$report = Crash-Reports
if ($report) { Get-Content $report | Write-Host }
Assert ($report.Count -eq 1 -and (Get-Content $report -Raw) -match '0xc0000005') 'a crash leaves its report'
Assert ((Get-Content $report -Raw) -notmatch [regex]::Escape($env:USERNAME)) 'without the person''s name'
Assert (-not $p.HasExited) 'the app outlives the Core'
Assert $again "the Core comes back ($again)"
Start-Sleep 3
Picture 'core-again'

$p.Kill(); $p.WaitForExit()
Start-Sleep 3
Assert (-not (Get-Process brainiac_plus -ErrorAction Ignore)) 'an app that is killed leaves no Core behind'
$p = Start-Process $exe -PassThru
Assert (Core-Process 40) 'the Core is on the desktop when the update comes'

Set-Content "$app\data\flutter_assets\of-an-older-version" 'x'
$mine = New-Item -ItemType File -Force "$env:USERPROFILE\.brainiac\of-the-person"
Run-Setup $Setup 'update.log'
Assert ($p.WaitForExit(5000)) 'an update closes the open app'
Assert (-not (Get-Process brainiac_plus -ErrorAction Ignore)) 'and the Core'
Assert (-not (Test-Path "$app\data\flutter_assets\of-an-older-version")) 'old assets are gone'

Run-Setup "$app\unins000.exe" 'remove.log'
Start-Sleep 5
Assert (-not (Test-Path $exe)) 'the app is removed'
Assert (-not (Test-Path $link)) 'and its menu entry'
Assert (Test-Path $mine) 'the person''s files stay'

# The wizard as a person sees it, one Enter per page.
$w = Start-Process $Setup '/LANG=it' -PassThru
$keys = New-Object -ComObject WScript.Shell
Start-Sleep 8
foreach ($i in 1..2) {
  Picture "wizard-$i"
  [void]$keys.AppActivate('BrainiacPlus')
  $keys.SendKeys('{ENTER}')
  Start-Sleep 2
}
Picture 'wizard-3'
Start-Sleep 40
Picture 'wizard-4'
Write-Host "Installed by the wizard: $(Test-Path $exe)"
[void]$keys.AppActivate('BrainiacPlus')
$keys.SendKeys('{ENTER}')
Start-Sleep 25
Picture 'wizard-5'
