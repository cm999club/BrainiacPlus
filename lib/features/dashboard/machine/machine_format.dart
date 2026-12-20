/// How the machine pages write numbers: Italian decimal comma, units after a
/// thin space, «—» for what is not known. Pure functions, tested on their
/// own — a number written wrong is read wrong.
library;

/// `1.6` → «1,6». [digits] decimals, the comma the reader expects.
String itDecimal(double value, [int digits = 1]) =>
    value.toStringAsFixed(digits).replaceAll('.', ',');

/// A share, rounded: «23 %». Above 10 no decimals, below one — «0,4 %»
/// is information, «0 %» on a process that is running is not.
String itPercent(double value) =>
    value >= 10 || value == 0 ? '${value.round()} %' : '${itDecimal(value)} %';

/// Megabytes as the largest unit that keeps a short number: «4,4 TB»,
/// «17,2 GB», «812 MB».
String itBytesFromMB(num mb) {
  if (mb >= 1024 * 1024) {
    return '${itDecimal(mb / (1024 * 1024))}\u202fTB';
  }
  if (mb >= 1024) {
    final gb = mb / 1024;
    return '${itDecimal(gb, gb >= 100 ? 0 : 1)} GB';
  }
  return '${mb.round()} MB';
}

/// Kilobytes (the RSS of `ps`) the same way.
String itBytesFromKB(num kb) =>
    kb < 1024 ? '${kb.round()} kB' : itBytesFromMB(kb / 1024);

/// The load in words, so the state is never told by colour alone. The bands
/// are those of `HudTheme.statusColor`: below 50, to 85, above.
String loadWord(double percent) {
  if (percent >= 85) return 'al limite';
  if (percent >= 50) return 'impegnato';
  return 'tranquillo';
}

/// Bands for something that fills up (memory, disk, VRAM) rather than
/// works: a disk at 60 % or a VRAM holding a model is normal, not a load to
/// worry about. Attention from 70 %, alarm from 90 %.
const fillAttention = 70.0;
const fillAlarm = 90.0;

String fillWord(double percent) {
  if (percent >= fillAlarm) return 'quasi piena';
  if (percent >= fillAttention) return 'si sta riempiendo';
  return 'spazio ampio';
}

/// A size as `df -h` or `du -h` write it («1.8T», «412G», «6.2M») the way
/// the page writes every other size: «1,8 TB», «412 GB».
String itDfSize(String size) {
  final match = RegExp(r'^([\d.,]+)([KMGTP]?)$').firstMatch(size.trim());
  if (match == null) return size;
  final unit = match.group(2)!;
  final value = match.group(1)!.replaceAll('.', ',');
  return '$value\u202f${unit.isEmpty
      ? 'B'
      : unit == 'K'
      ? 'kB'
      : '${unit}B'}';
}

/// A process's `%CPU` from `ps` in hardware threads: 160 % is one and a
/// half threads busy, not a bar past its end.
String threadsFromPercent(double percent) {
  final threads = percent / 100;
  if (threads >= 10) return '${threads.round()} thread';
  return '${itDecimal(threads)} thread';
}
