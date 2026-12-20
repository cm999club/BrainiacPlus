import 'dart:convert';
import 'dart:io';

/// Runs a fixed system tool and returns its stdout, or null on any failure.
typedef WindowsToolRunner =
    Future<String?> Function(String executable, List<String> args);

/// One reading of a Windows PC. Null fields were not read.
class WindowsSnapshot {
  const WindowsSnapshot({
    this.cpuPercent,
    this.logicalCpus,
    this.cpuModel,
    this.totalMemoryMB,
    this.freeMemoryMB,
    this.pageFileTotalMB,
    this.pageFileUsedMB,
    this.diskTotalGB,
    this.diskFreeGB,
  });

  final double? cpuPercent;
  final int? logicalCpus;
  final String? cpuModel;
  final int? totalMemoryMB;
  final int? freeMemoryMB;
  final int? pageFileTotalMB;
  final int? pageFileUsedMB;
  final int? diskTotalGB;
  final int? diskFreeGB;
}

/// What [WindowsMetricsReader] asks PowerShell: the classes of CIM every
/// Windows since 8 has, as one compact JSON object. Sums and averages are
/// done there so a PC with two processors or two page files gives one
/// number.
const kWindowsMetricsScript = r'''
$ErrorActionPreference='SilentlyContinue'
$os=Get-CimInstance Win32_OperatingSystem
$cpu=@(Get-CimInstance Win32_Processor)
$pf=@(Get-CimInstance Win32_PageFileUsage)
$d=Get-CimInstance Win32_LogicalDisk -Filter ("DeviceID='"+$env:SystemDrive+"'")
[pscustomobject]@{
cpu=($cpu|Measure-Object LoadPercentage -Average).Average
cores=($cpu|Measure-Object NumberOfLogicalProcessors -Sum).Sum
model=$cpu[0].Name
memTotalKB=$os.TotalVisibleMemorySize
memFreeKB=$os.FreePhysicalMemory
pageTotalMB=($pf|Measure-Object AllocatedBaseSize -Sum).Sum
pageUsedMB=($pf|Measure-Object CurrentUsage -Sum).Sum
diskSize=$d.Size
diskFree=$d.FreeSpace
}|ConvertTo-Json -Compress
''';

/// Reads the JSON [kWindowsMetricsScript] prints; null when it is not one.
/// Numbers arrive as numbers or as strings (64-bit sizes), both are read.
WindowsSnapshot? parseWindowsMetrics(String out) {
  final Object? decoded;
  try {
    decoded = jsonDecode(out.trim());
  } on FormatException {
    return null;
  }
  if (decoded is! Map) return null;
  final Map json = decoded;
  num? n(String key) {
    final v = json[key];
    if (v is num) return v;
    if (v is String) return num.tryParse(v.trim());
    return null;
  }

  int? scaled(String key, num unit) {
    final v = n(key);
    return v == null || v < 0 ? null : (v / unit).round();
  }

  final cpu = n('cpu');
  final cores = n('cores');
  final model = json['model'];
  return WindowsSnapshot(
    cpuPercent: cpu?.toDouble().clamp(0.0, 100.0).toDouble(),
    logicalCpus: cores == null || cores <= 0 ? null : cores.round(),
    cpuModel: model is String && model.trim().isNotEmpty ? model.trim() : null,
    totalMemoryMB: scaled('memTotalKB', 1024),
    freeMemoryMB: scaled('memFreeKB', 1024),
    pageFileTotalMB: scaled('pageTotalMB', 1),
    pageFileUsedMB: scaled('pageUsedMB', 1),
    diskTotalGB: scaled('diskSize', 1024 * 1024 * 1024),
    diskFreeGB: scaled('diskFree', 1024 * 1024 * 1024),
  );
}

/// Where Windows keeps its own PowerShell 5.1: under the system folder,
/// asked by absolute path, never by name.
String windowsPowerShellPath(Map<String, String> env) {
  String? root;
  for (final e in env.entries) {
    final k = e.key.toUpperCase();
    if ((k == 'SYSTEMROOT' || k == 'WINDIR') && e.value.isNotEmpty) {
      root = e.value;
      if (k == 'SYSTEMROOT') break;
    }
  }
  return '${root ?? r'C:\Windows'}'
      r'\System32\WindowsPowerShell\v1.0\powershell.exe';
}

/// Reads a Windows PC: there is no `/proc` there, and the fallback showed
/// a processor load guessed from the core count and no disk.
///
/// One PowerShell start costs a few hundred milliseconds, so a reading is
/// kept for [maxAge] and the pages that ask every two seconds get the same
/// one in between. A failed reading keeps the last good one.
class WindowsMetricsReader {
  WindowsMetricsReader({
    WindowsToolRunner? run,
    Map<String, String>? env,
    this.maxAge = const Duration(seconds: 5),
    DateTime Function()? now,
  }) : _run = run ?? _runTool,
       _powershell = windowsPowerShellPath(env ?? Platform.environment),
       _now = now ?? DateTime.now;

  final WindowsToolRunner _run;
  final String _powershell;
  final Duration maxAge;
  final DateTime Function() _now;

  WindowsSnapshot? _last;
  DateTime? _at;

  Future<WindowsSnapshot?> read() async {
    final at = _at;
    final now = _now();
    if (_last != null && at != null && now.difference(at) < maxAge) {
      return _last;
    }
    final out = await _run(_powershell, const [
      '-NoProfile',
      '-NonInteractive',
      '-ExecutionPolicy',
      'Bypass',
      '-Command',
      kWindowsMetricsScript,
    ]);
    final snap = out == null ? null : parseWindowsMetrics(out);
    if (snap != null) {
      _last = snap;
      _at = now;
    }
    return _last;
  }

  static Future<String?> _runTool(String executable, List<String> args) async {
    try {
      final r = await Process.run(
        executable,
        args,
      ).timeout(const Duration(seconds: 8));
      return r.exitCode == 0 ? r.stdout as String : null;
    } catch (_) {
      return null;
    }
  }
}
