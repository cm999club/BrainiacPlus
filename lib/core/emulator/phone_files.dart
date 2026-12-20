import 'dart:io';

import 'emulator_controller.dart' show RunProcess;
import 'phone_device.dart' show isUsableSerial;
import 'phone_process.dart';

/// What an install, pull or push ended with: [ok], and the result line the
/// panel shows under the action.
class PhoneFileOutcome {
  final bool ok;
  final String message;

  const PhoneFileOutcome._(this.ok, this.message);

  factory PhoneFileOutcome.success(String message) =>
      PhoneFileOutcome._(true, message);

  factory PhoneFileOutcome.failure(String message) =>
      PhoneFileOutcome._(false, message);

  @override
  String toString() => 'PhoneFileOutcome(ok: $ok, $message)';
}

/// Receives a line of progress text before adb starts.
typedef PhoneFileProgress = void Function(String text);

final _controlChar = RegExp(r'[\x00-\x1F\x7F]');
final _transferredPulled = RegExp(r'\b[1-9]\d* files? pulled\b');
final _transferredPushed = RegExp(r'\b[1-9]\d* files? pushed\b');
final _failureReason = RegExp(r'Failure \[([^\]]+)\]');

/// An absolute path on this computer, with no line break or NUL in it. A
/// leading `/` also means adb can never read it as an option.
bool _isAbsoluteLocal(String p) =>
    p.startsWith('/') && p.length > 1 && !_controlChar.hasMatch(p);

/// Whether [path] is an APK to install: an absolute path ending in `.apk`
/// (any case).
bool isValidApkPath(String path) =>
    _isAbsoluteLocal(path) && path.toLowerCase().endsWith('.apk');

/// Whether [path] is an absolute path on this computer, for `adb pull` or
/// `adb push`.
bool isValidLocalPath(String path) => _isAbsoluteLocal(path);

/// Whether [path] is an absolute path on the phone (`/sdcard/Download`),
/// with no control character in it.
bool isValidPhonePath(String path) => _isAbsoluteLocal(path);

String _baseName(String path) {
  final parts = path.split('/').where((s) => s.isNotEmpty);
  return parts.isEmpty ? path : parts.last;
}

String _text(ProcessResult r) => '${r.stdout}\n${r.stderr}';

String _firstLine(String text) {
  for (final raw in text.split('\n')) {
    final line = raw.trim();
    if (line.isNotEmpty) return line;
  }
  return '';
}

/// File transfer and installs for one physical phone, over adb: install an
/// APK, pull a file from the phone, push a file to it.
///
/// Every command is an argument list with the serial passed as `-s SERIAL`
/// and each path passed as one argument; nothing goes through a shell on
/// this side. A path that is not absolute is refused before adb runs. No
/// file is read for its content here: adb copies the bytes, and only the
/// file names and adb's result line come back. The calls never throw: a
/// failure is an outcome with `ok` false.
class PhoneFiles {
  final String serial;
  final String adb;
  final RunProcess _run;

  PhoneFiles({required this.serial, this.adb = 'adb', RunProcess? run})
    : _run = run ?? Process.run {
    if (!isUsableSerial(serial)) {
      throw ArgumentError.value(serial, 'serial', 'not a usable adb serial');
    }
  }

  /// Every file call is a transfer (install, pull, push): it copies bytes,
  /// so it gets [kTransferTimeout] rather than the 20 s of an ordinary call.
  Future<ProcessResult?> _adb(List<String> args) async {
    try {
      return await withAdbTimeout(
        () => _run(adb, ['-s', serial, ...args]),
        timeout: kTransferTimeout,
      );
    } catch (_) {
      return null;
    }
  }

  /// Installs [apkPath] over the app already there (`adb install -r`), so an
  /// update keeps the app's data. `Success` on its own line is the only
  /// success; a `Failure [REASON]` line gives the reason.
  Future<PhoneFileOutcome> install(
    String apkPath, {
    PhoneFileProgress? onProgress,
  }) async {
    if (!isValidApkPath(apkPath)) {
      return PhoneFileOutcome.failure(
        'Scegli un file .apk con percorso assoluto.',
      );
    }
    final name = _baseName(apkPath);
    onProgress?.call(
      'Installazione di $name in corso… può richiedere un minuto.',
    );
    final r = await _adb(['install', '-r', apkPath]);
    if (r == null) {
      return PhoneFileOutcome.failure(
        'Installazione non riuscita: adb non risponde.',
      );
    }
    final succeeded =
        r.exitCode == 0 &&
        '${r.stdout}'.split('\n').any((l) => l.trim() == 'Success');
    if (succeeded) {
      return PhoneFileOutcome.success('$name installata sul telefono.');
    }
    final reason = _failureReason.firstMatch(_text(r))?.group(1);
    final detail = reason ?? _firstLine(_text(r));
    return PhoneFileOutcome.failure(
      'Installazione non riuscita: ${detail.isEmpty ? 'adb non ha confermato' : detail}.',
    );
  }

  /// Copies [phonePath] from the phone to [localPath] (`adb pull`). A file
  /// adb reports as pulled is a success; exit 0 with nothing pulled is not.
  Future<PhoneFileOutcome> pull(
    String phonePath,
    String localPath, {
    PhoneFileProgress? onProgress,
  }) async {
    if (!isValidPhonePath(phonePath) || !isValidLocalPath(localPath)) {
      return PhoneFileOutcome.failure(
        'Scegli un percorso assoluto sul telefono e sul computer.',
      );
    }
    onProgress?.call(
      'Scaricamento di ${_baseName(phonePath)} dal telefono in corso…',
    );
    final r = await _adb(['pull', phonePath, localPath]);
    if (r == null) {
      return PhoneFileOutcome.failure(
        'Scaricamento non riuscito: adb non risponde.',
      );
    }
    final text = _text(r);
    if (r.exitCode == 0 && _transferredPulled.hasMatch(text)) {
      return PhoneFileOutcome.success('File scaricato in $localPath.');
    }
    final detail = _firstLine(text);
    return PhoneFileOutcome.failure(
      'Scaricamento non riuscito: ${detail.isEmpty ? 'nessun file copiato' : detail}.',
    );
  }

  /// Copies the computer file [localPath] into the phone directory
  /// [phoneDir] (`adb push`). The directory is sent with a trailing slash:
  /// adb then never makes a file named like a directory that does not
  /// exist. An existing file of the same name on the phone is replaced by
  /// adb, so the panel asks before it calls this.
  Future<PhoneFileOutcome> push(
    String localPath,
    String phoneDir, {
    PhoneFileProgress? onProgress,
  }) async {
    if (!isValidLocalPath(localPath) || !isValidPhonePath(phoneDir)) {
      return PhoneFileOutcome.failure(
        'Scegli un file con percorso assoluto e una cartella sul telefono.',
      );
    }
    final dir = phoneDir.endsWith('/') ? phoneDir : '$phoneDir/';
    onProgress?.call(
      'Caricamento di ${_baseName(localPath)} sul telefono in corso…',
    );
    final r = await _adb(['push', localPath, dir]);
    if (r == null) {
      return PhoneFileOutcome.failure(
        'Caricamento non riuscito: adb non risponde.',
      );
    }
    final text = _text(r);
    if (r.exitCode == 0 && _transferredPushed.hasMatch(text)) {
      return PhoneFileOutcome.success('File caricato in $dir.');
    }
    final detail = _firstLine(text);
    return PhoneFileOutcome.failure(
      'Caricamento non riuscito: ${detail.isEmpty ? 'nessun file copiato' : detail}.',
    );
  }
}
