$ErrorActionPreference = 'Continue'
New-Item -ItemType Directory -Force out | Out-Null
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type @'
using System;
using System.Text;
using System.Threading;
using System.Collections.Generic;
using System.Runtime.InteropServices;
public static class W {
  public struct RECT { public int L, T, R, B; }
  public struct POINT { public int X, Y; }
  delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc p, IntPtr l);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr h, ref POINT p);
  [DllImport("user32.dll")] public static extern bool IsZoomed(IntPtr h);
  [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr h, int x, int y, int w, int hh, bool r);
  [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] static extern void mouse_event(uint f, uint x, uint y, uint d, UIntPtr e);
  [DllImport("user32.dll")] static extern void keybd_event(byte k, byte s, uint f, UIntPtr e);
  [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  public static List<string> Windows() {
    var all = new List<string>();
    EnumWindows((h, l) => { if (IsWindowVisible(h)) {
      var c = new StringBuilder(200); GetClassName(h, c, 200);
      var t = new StringBuilder(200); GetWindowText(h, t, 200);
      uint pid; GetWindowThreadProcessId(h, out pid); RECT r; GetWindowRect(h, out r);
      all.Add(string.Format("{0} pid={1} [{2}] '{3}' {4},{5} {6}x{7}", h, pid, c, t, r.L, r.T, r.R-r.L, r.B-r.T)); }
      return true; }, IntPtr.Zero);
    return all;
  }
  public static int Hit(IntPtr h, int x, int y) { return (int)SendMessage(h, 0x84, IntPtr.Zero, (IntPtr)((y << 16) | (x & 0xFFFF))); }
  public static void To(int x, int y) { SetCursorPos(x, y); mouse_event(1, 0, 0, 0, UIntPtr.Zero); mouse_event(1, 1, 0, 0, UIntPtr.Zero); Thread.Sleep(80); }
  public static void Down() { mouse_event(2, 0, 0, 0, UIntPtr.Zero); Thread.Sleep(70); }
  public static void Up() { mouse_event(4, 0, 0, 0, UIntPtr.Zero); Thread.Sleep(70); }
  public static void Click(int x, int y) { To(x, y); Down(); Up(); }
  public static void Double(int x, int y) { To(x, y); mouse_event(2,0,0,0,UIntPtr.Zero); Thread.Sleep(30); mouse_event(4,0,0,0,UIntPtr.Zero); Thread.Sleep(60); mouse_event(2,0,0,0,UIntPtr.Zero); Thread.Sleep(30); mouse_event(4,0,0,0,UIntPtr.Zero); }
  public static void Right(int x, int y) { To(x, y); mouse_event(8,0,0,0,UIntPtr.Zero); Thread.Sleep(60); mouse_event(16,0,0,0,UIntPtr.Zero); }
  public static void Drag(int x, int y, int x2, int y2) { To(x, y); Down();
    for (int i = 1; i <= 24; i++) { SetCursorPos(x + (x2-x)*i/24, y + (y2-y)*i/24); mouse_event(1, 0, 0, 0, UIntPtr.Zero); Thread.Sleep(25); }
    Thread.Sleep(500); Up(); }
  public static void Key(byte k) { keybd_event(k, 0, 0, UIntPtr.Zero); Thread.Sleep(50); keybd_event(k, 0, 2, UIntPtr.Zero); }
}
'@
[W]::SetProcessDPIAware() | Out-Null
try { Set-DisplayResolution -Width 1920 -Height 1080 -Force } catch { "resolution: $_" }
Start-Sleep 3
$n = 0
function Shot($name) {
  $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
  $m = New-Object System.Drawing.Bitmap $b.Width, $b.Height
  $g = [System.Drawing.Graphics]::FromImage($m)
  $g.CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size)
  $script:n++; $m.Save("$pwd/out/{0:d2}-$name.png" -f $script:n); $g.Dispose(); $m.Dispose()
}
function Rect { $r = New-Object W+RECT; [W]::GetWindowRect($h, [ref]$r) | Out-Null; $r }
function Say($t) { $r = Rect; $line = "$t | rect $($r.L),$($r.T) $($r.R-$r.L)x$($r.B-$r.T) zoomed=$([W]::IsZoomed($h)) iconic=$([W]::IsIconic($h))"; $line; Add-Content out/log.txt $line }
$bad = @()
function Want($ok, $what) { $line = "$(if ($ok) {'OK  '} else {'FAIL'}) $what"; $line; Add-Content out/log.txt $line; if (-not $ok) { $script:bad += $what } }

$prefs = "$env:APPDATA\cm999club\BrainiacPlus"
New-Item -ItemType Directory -Force $prefs | Out-Null
'{"flutter.setup_completed":true,"flutter.app_language":"it"}' | Set-Content "$prefs\shared_preferences.json" -NoNewline
"screen: $([System.Windows.Forms.Screen]::PrimaryScreen.Bounds)  os: $([Environment]::OSVersion.Version)" | Tee-Object out/log.txt -Append
$exe = Get-Item build/windows/x64/runner/Release/brainiac_plus.exe
$p = Start-Process $exe.FullName -PassThru -RedirectStandardError out/err.txt -RedirectStandardOutput out/std.txt
$h = [IntPtr]::Zero
foreach ($i in 1..40) { Start-Sleep 1; $p.Refresh(); if ($p.MainWindowHandle -ne 0) { $h = $p.MainWindowHandle; break } }
if ($h -eq 0) { "no window"; exit 1 }
Start-Sleep 15
# The runner leaves its own console on top.
[W]::Windows() | Tee-Object out/windows.txt
[W]::ShowWindow($h, 9) | Out-Null; [W]::MoveWindow($h, 200, 120, 1280, 800, $true) | Out-Null
[W]::SetForegroundWindow($h) | Out-Null
Start-Sleep 3
Say "start"; Shot start
$c = New-Object W+POINT; [W]::ClientToScreen($h, [ref]$c) | Out-Null
$r = Rect
Want ($c.Y -eq $r.T) "no title bar of Windows above the app (client top $($c.Y), window top $($r.T))"
Want ([W]::Hit($h, $r.L + 600, $r.T + 2) -eq 12) "top border resizes (HTTOP): $([W]::Hit($h, $r.L + 600, $r.T + 2))"

function Zone {
  $r = Rect; $y = $r.T + 40 * [W]::GetDpiForWindow($h) / 96; if ([W]::IsZoomed($h)) { $y += 8 }
  $xs = @(); for ($x = $r.L + 100; $x -lt $r.R; $x += 2) { if ([W]::Hit($h, $x, [int]$y) -eq 9) { $xs += $x } }
  if ($xs.Count -eq 0) { return $null }
  [pscustomobject]@{ A = $xs[0]; B = $xs[-1]; X = [int](($xs[0] + $xs[-1]) / 2); Y = [int]$y; W = $xs[-1] - $xs[0] + 2 }
}
$z = Zone
Want ($null -ne $z) "the square answers HTMAXBUTTON: $($z | ConvertTo-Json -Compress)"
if ($null -eq $z) { Shot nozone; exit 1 }

# The square: lit, the panel with the layouts, one click and back.
[W]::To($z.X, $z.Y + 6); [W]::To($z.X, $z.Y); Start-Sleep 2; Shot square-hover
[W]::Windows() | Set-Content out/windows-hover.txt
[W]::To($r.L + 640, $r.T + 500); Start-Sleep 1
[W]::Click($z.X, $z.Y); Start-Sleep 2; Say "click on the square"; Shot maximized
Want ([W]::IsZoomed($h)) "the square maximizes"
$c = New-Object W+POINT; [W]::ClientToScreen($h, [ref]$c) | Out-Null
$cr = New-Object W+RECT; [W]::GetClientRect($h, [ref]$cr) | Out-Null
$wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
Want ($c.X -eq $wa.X -and $c.Y -eq $wa.Y -and $cr.R -eq $wa.Width -and $cr.B -eq $wa.Height) "maximized fills the work area: client $($c.X),$($c.Y) $($cr.R)x$($cr.B), area $wa"
$z2 = Zone; Want ($null -ne $z2) "the square is still there maximized"
if ($z2) { [W]::Click($z2.X, $z2.Y); Start-Sleep 2; Say "click again"; Want (-not [W]::IsZoomed($h)) "the square restores" }

# The empty stretch beside the Isola.
$r = Rect; $ex = $r.L + 260; $ey = $r.T + 40
[W]::Drag($ex, $ey, $ex + 150, $ey + 90); Start-Sleep 1; $r2 = Rect; Say "drag"; Shot dragged
Want ([Math]::Abs($r2.L - $r.L - 150) -lt 30 -and [Math]::Abs($r2.T - $r.T - 90) -lt 30) "drag moves the window: $($r2.L - $r.L),$($r2.T - $r.T)"
$r = Rect; [W]::Double($r.L + 260, $r.T + 40); Start-Sleep 2; Say "double click"; Shot doubled
Want ([W]::IsZoomed($h)) "a double click maximizes"
[W]::Double(260, 48); Start-Sleep 2; Say "double click again"
Want (-not [W]::IsZoomed($h)) "a double click restores"
if ([W]::IsZoomed($h)) { [W]::ShowWindow($h, 9) | Out-Null; Start-Sleep 1 }

# The menu of the window.
$r = Rect; [W]::Right($r.L + 260, $r.T + 40); Start-Sleep 1; Shot menu
$menu = [W]::Windows() | Where-Object { $_ -match '#32768' }
Want ($null -ne $menu) "the other button opens the menu of the window: $menu"
[W]::Key(0x1B); Start-Sleep 1

# Up to the top edge: the whole screen; pulled down: back.
$r = Rect; [W]::Drag($r.L + 260, $r.T + 40, $r.L + 300, 0); Start-Sleep 2; Say "to the top"; Shot top
Want ([W]::IsZoomed($h)) "dragged to the top edge it maximizes"
if ([W]::IsZoomed($h)) { [W]::Drag(300, 48, 700, 400); Start-Sleep 2; Say "pulled down"; Shot pulled; Want (-not [W]::IsZoomed($h)) "pulled down it comes back" }
$r = Rect; [W]::Drag($r.L + 260, $r.T + 40, 0, 500); Start-Sleep 2; Say "to the left"; Shot left
[W]::Key(0x1B); Start-Sleep 1
$r = Rect; Want ($r.R - $r.L -lt 1100 -and $r.L -le 0) "dragged to the left edge it takes half"
[W]::MoveWindow($h, 200, 120, 1280, 800, $true) | Out-Null; Start-Sleep 1

# The Isola: a click opens it, a drag moves the window.
$r = Rect; $mid = $r.L + 108 + (1280 - 108) / 2
[W]::Click([int]$mid, $r.T + 40); Start-Sleep 2; Shot isola
$z = Zone; Want ($null -ne $z) "with the Isola open the square is still there"
[W]::Key(0x1B); Start-Sleep 1

# The smallest window.
[W]::MoveWindow($h, 200, 120, 816, 609, $true) | Out-Null; Start-Sleep 2; Say "smallest"; Shot smallest
$z = Zone; Want ($null -ne $z) "the square is there at 800x600"
[W]::MoveWindow($h, 200, 120, 1280, 800, $true) | Out-Null; Start-Sleep 1

# Minus and times, at the sides of the square.
$z = Zone
if ($z) {
  [W]::Click($z.X - $z.W, $z.Y); Start-Sleep 2; Say "minus"; Want ([W]::IsIconic($h)) "minus minimizes"
  [W]::ShowWindow($h, 9) | Out-Null; [W]::SetForegroundWindow($h) | Out-Null; Start-Sleep 2; Shot restored
  $z = Zone
  [W]::To($z.X + $z.W, $z.Y); Start-Sleep 1; Shot close-hover
  [W]::Click($z.X + $z.W, $z.Y); Start-Sleep 5; Shot closed; $p.Refresh()
  Add-Content out/log.txt "after x: exited=$($p.HasExited)"
  "after x: exited=$($p.HasExited)"
}
if (-not $p.HasExited) { Stop-Process $p }
if ($bad.Count) { "::error::$($bad.Count) gestures failed: $($bad -join '; ')"; exit 1 }
