import 'dart:io';

import '../platform/host_os_kind.dart';
import '../platform/user_home.dart';

/// Dove si scarica Ollama: la pagina ufficiale, per Linux uno script solo.
const kOllamaDownloadUrl = 'https://ollama.com/download';

/// Dove può stare il programma `ollama` su [os], oltre al PATH.
///
/// Linux: l'installatore ufficiale (/usr/local/bin), i pacchetti delle
/// distro (/usr/bin) e snap (/snap/bin). macOS: l'app in /Applications (o
/// in quella della persona) e Homebrew, che un'app aperta dal Finder non ha
/// nel PATH. Windows: l'installatore mette `ollama.exe` in
/// `%LOCALAPPDATA%\Programs\Ollama`.
List<String> ollamaCandidates(HostOs os, Map<String, String> env) {
  final home = userHomeFrom(env);
  switch (os) {
    case HostOs.macos:
      return [
        '/Applications/Ollama.app/Contents/Resources/ollama',
        if (home != null)
          '$home/Applications/Ollama.app/Contents/Resources/ollama',
        '/opt/homebrew/bin/ollama',
        '/usr/local/bin/ollama',
      ];
    case HostOs.windows:
      final local = env['LOCALAPPDATA'];
      final programs = env['ProgramFiles'];
      return [
        if (local != null && local.isNotEmpty)
          '$local\\Programs\\Ollama\\ollama.exe',
        if (programs != null && programs.isNotEmpty)
          '$programs\\Ollama\\ollama.exe',
      ];
    case HostOs.linux:
    case HostOs.android:
    case HostOs.other:
      return const [
        '/usr/local/bin/ollama',
        '/usr/bin/ollama',
        '/snap/bin/ollama',
      ];
  }
}

/// Vero se il programma `ollama` c'è su questa macchina: nel PATH o in uno
/// dei posti di [ollamaCandidates].
///
/// Serve solo a scegliere le parole quando Ollama non risponde: su un
/// computer appena installato «avvialo» non aiuta chi non l'ha mai
/// scaricato. Vale su Linux, macOS e Windows.
bool isOllamaInstalled({
  Map<String, String>? environment,
  bool Function(String path)? isFile,
  HostOs? os,
}) {
  final env = environment ?? Platform.environment;
  final host = os ?? hostOsFrom(Platform.operatingSystem);
  final exists = isFile ?? (p) => File(p).existsSync();
  final windows = host == HostOs.windows;
  final path = env[pathVariableName(env)] ?? '';
  final sep = windows ? '\\' : '/';
  final name = windows ? 'ollama.exe' : 'ollama';
  return {
    for (final d in splitPathList(path, windows: windows)) '$d$sep$name',
    ...ollamaCandidates(host, env),
  }.any(exists);
}
