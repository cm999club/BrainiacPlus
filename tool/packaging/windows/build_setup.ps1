# Makes the Windows installer from a finished `flutter build windows --release`.
#   build_setup.ps1 -Version 2.3.1-beta.90 -OutDir release
# Needs Inno Setup 6 (GitHub's Windows machines have it) and internet.
param(
  [Parameter(Mandatory)][string]$Version,
  [Parameter(Mandatory)][string]$OutDir
)
$ErrorActionPreference = 'Stop'
if ($Version -notmatch '^(\d+\.\d+\.\d+)(?:-beta\.(\d+))?$') { throw "Odd version: $Version" }
$numeric = "$($Matches[1]).$(if ($Matches[2]) { $Matches[2] } else { 0 })"

$app = (Resolve-Path "$PSScriptRoot/../../../build/windows/x64/runner/Release").Path
# Without these a clean Windows doesn't open the app (windows/CMakeLists.txt).
foreach ($f in 'brainiac_plus.exe', 'msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll') {
  if (-not (Test-Path "$app/$f")) { throw "$f is not in the build" }
}

# Microsoft's own small installer of WebView2, from Microsoft's fixed link. It
# changes with time, so what is checked is Microsoft's signature.
$web = Join-Path ([IO.Path]::GetTempPath()) 'MicrosoftEdgeWebview2Setup.exe'
Invoke-WebRequest 'https://go.microsoft.com/fwlink/p/?LinkId=2124703' -OutFile $web
$sig = Get-AuthenticodeSignature $web
if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'O=Microsoft Corporation') {
  throw "WebView2 setup is not signed by Microsoft: $($sig.Status) $($sig.SignerCertificate.Subject)"
}

$out = (New-Item -ItemType Directory -Force $OutDir).FullName
$iscc = "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe"
& $iscc /Qp "/DAppVersion=$Version" "/DNumericVersion=$numeric" "/DAppFiles=$app" `
  "/DWebView2Setup=$web" "/DOutDir=$out" "$PSScriptRoot/brainiac-plus.iss"
if ($LASTEXITCODE) { throw "Inno Setup: $LASTEXITCODE" }
Get-Item "$out/brainiac-plus-windows-x64-setup.exe" | Format-List FullName, Length
