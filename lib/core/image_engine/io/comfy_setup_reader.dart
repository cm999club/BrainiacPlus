import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// How `~/ai` sets ComfyUI up, as its card says it (spec
/// 2026-11-23-image-engine-deck, §7.2): where the images go, whether every
/// start updates ComfyUI, which packs sit in `custom_nodes`. Read, never
/// written; the defaults when a file is not there.
class ComfySetup {
  const ComfySetup({
    this.updatesOnStart = false,
    this.outputsPath,
    this.customNodeFolders = const [],
  });

  /// Every start updates ComfyUI from the Internet: the compose's `command`
  /// runs `comfyui_entrypoint.sh`, and that script pulls ComfyUI's code
  /// (`git -C /comfyui pull`, then its dependencies).
  final bool updatesOnStart;

  /// The folder of this machine where ComfyUI's images land: the host side
  /// of the compose's volume on `/comfyui/output`. Null when the compose
  /// does not say.
  final String? outputsPath;

  /// The folders of `~/ai/comfyui-app/custom_nodes`, and its links counted
  /// by name, sorted; neither hidden ones nor Python's `__pycache__`.
  final List<String> customNodeFolders;
}

/// The script the compose of this machine starts ComfyUI with.
const _entrypoint = 'comfyui_entrypoint.sh';

/// The line of that script that updates ComfyUI at every start.
const _pull = 'git -C /comfyui pull';

/// Where ComfyUI writes its images, inside the container.
const _outputTarget = '/comfyui/output';

/// A compose file or a start script larger than this is not the one the
/// card knows: it is not read.
const _maxTextBytes = 256 * 1024;

/// Reads, under [home]: `ai/compose/comfy.yml`,
/// `ai/scripts/comfyui_entrypoint.sh` and the names in
/// `ai/comfyui-app/custom_nodes`. Writes nothing, creates nothing, and
/// never throws: a file missing, unreadable or too big gives its default.
/// With no [home], or a relative one, nothing is read.
///
/// Nothing under `~/ai` is followed through a link (ruling R37): ComfyUI's
/// container writes in `~/ai/comfyui-app`, and a link there could lead the
/// app to a FIFO that never ends a read, or to a device that never stops
/// giving bytes. The two files are read only as regular files reached with
/// no link on the way below `~/ai` (where `~/ai` itself lives is the
/// user's), at most [_maxTextBytes] + 1 bytes; `custom_nodes` is listed
/// only when it is a folder reached the same way, and its entries are
/// counted by name. A file swapped between the check and the read is not
/// caught: dart:io opens by path.
Future<ComfySetup> readComfySetup({required String home}) async {
  final root = home.trim();
  if (root.isEmpty || !p.isAbsolute(root)) return const ComfySetup();
  final ai = p.join(root, 'ai');
  final compose = await _text(ai, p.join(ai, 'compose', 'comfy.yml'));
  final script = await _text(ai, p.join(ai, 'scripts', _entrypoint));
  return ComfySetup(
    updatesOnStart:
        compose != null &&
        script != null &&
        composeRunsEntrypoint(compose) &&
        scriptPullsComfy(script),
    outputsPath: compose == null
        ? null
        : composeOutputsPath(compose, home: root),
    customNodeFolders: await _folders(
      ai,
      p.join(ai, 'comfyui-app', 'custom_nodes'),
    ),
  );
}

/// The host side of the volume the compose mounts on `/comfyui/output`, in
/// the short syntax this machine uses (`- ${HOME}/ai/outputs:/comfyui/output`,
/// quoted or not, with or without a mode): `${HOME}`, `$HOME` and a leading
/// `~` are [home], a relative folder is the compose folder's
/// (`<home>/ai/compose`). Null without such a volume, or for a folder named
/// by another variable.
String? composeOutputsPath(String yaml, {required String home}) {
  for (final raw in const LineSplitter().convert(yaml)) {
    final line = _withoutComment(raw).trim();
    if (!line.startsWith('-')) continue;
    var item = line.substring(1).trim();
    if (item.length >= 2 &&
        (item.startsWith('"') && item.endsWith('"') ||
            item.startsWith("'") && item.endsWith("'"))) {
      item = item.substring(1, item.length - 1);
    }
    final parts = item.split(':');
    if (parts.length < 2) continue;
    final target = parts[1].replaceFirst(RegExp(r'/+$'), '');
    if (target != _outputTarget) continue;
    var host = parts[0].trim();
    if (host.startsWith(r'${HOME}')) {
      host = '$home${host.substring(r'${HOME}'.length)}';
    } else if (host == r'$HOME' || host.startsWith(r'$HOME/')) {
      host = '$home${host.substring(r'$HOME'.length)}';
    } else if (host == '~' || host.startsWith('~/')) {
      host = '$home${host.substring(1)}';
    }
    if (host.isEmpty || host.contains(r'$')) return null;
    if (!p.isAbsolute(host)) host = p.join(home, 'ai', 'compose', host);
    return p.normalize(host);
  }
  return null;
}

/// Whether the compose's `command` runs [_entrypoint]: on the key's own
/// line (`command: ["bash", "/opt/scripts/comfyui_entrypoint.sh"]`) or in
/// the block under it (a list, or a folded string). A comment never counts,
/// nor another key that names the script.
bool composeRunsEntrypoint(String yaml) {
  final lines = const LineSplitter().convert(yaml);
  final key = RegExp(r'^(\s*)command:\s*(.*)$');
  final blockScalar = RegExp(r'^[>|][-+]?$');
  for (var i = 0; i < lines.length; i++) {
    final m = key.firstMatch(_withoutComment(lines[i]));
    if (m == null) continue;
    final inline = m.group(2)!.trim();
    if (inline.contains(_entrypoint)) return true;
    if (inline.isNotEmpty && !blockScalar.hasMatch(inline)) continue;
    final indent = m.group(1)!.length;
    for (var j = i + 1; j < lines.length; j++) {
      final next = _withoutComment(lines[j]);
      if (next.trim().isEmpty) continue;
      final at = next.length - next.trimLeft().length;
      // The block ends at the next key of the same level or above; a list
      // may sit at the key's own level.
      if (at < indent || at == indent && !next.trimLeft().startsWith('-')) {
        break;
      }
      if (next.contains(_entrypoint)) return true;
    }
  }
  return false;
}

/// Whether the start [script] pulls ComfyUI's code ([_pull]) on a line that
/// runs: a commented-out pull does not count.
bool scriptPullsComfy(String script) {
  for (final raw in const LineSplitter().convert(script)) {
    final line = _withoutComment(raw).replaceAll(RegExp(r'\s+'), ' ');
    if (line.contains(_pull)) return true;
  }
  return false;
}

/// [line] without its comment: all of it when it starts with `#`, else
/// what comes before a ` #`. Quotes are not followed: no line the card
/// reads puts a `#` inside a string.
String _withoutComment(String line) {
  if (line.trimLeft().startsWith('#')) return '';
  final at = line.indexOf(' #');
  return at < 0 ? line : line.substring(0, at);
}

/// Whether [path] is reached from [ai] with no link on the way: no step
/// below [ai], [path] included, is a link. [ai] itself is not judged.
Future<bool> _noLinkBelow(String ai, String path) async {
  var at = ai;
  for (final step in p.split(p.relative(path, from: ai))) {
    at = p.join(at, step);
    if (await FileSystemEntity.isLink(at)) return false;
  }
  return true;
}

/// The text of [path], a regular file below [ai] reached with no link
/// ([_noLinkBelow]), read with at most [_maxTextBytes] + 1 bytes; null when
/// it is anything else (a link, a FIFO, a device, a folder), missing,
/// larger than [_maxTextBytes], not UTF-8 or unreadable. Nothing that is
/// not a regular file is ever opened.
Future<String?> _text(String ai, String path) async {
  try {
    if (!await _noLinkBelow(ai, path)) return null;
    final type = await FileSystemEntity.type(path, followLinks: false);
    if (type != FileSystemEntityType.file) return null;
    final bytes = <int>[];
    await for (final chunk in File(path).openRead(0, _maxTextBytes + 1)) {
      bytes.addAll(chunk);
      if (bytes.length > _maxTextBytes) return null;
    }
    return utf8.decode(bytes);
  } on FileSystemException {
    return null;
  } on FormatException {
    return null;
  }
}

/// The names in [path] that are folders or links, sorted without regard to
/// case: a link is counted by its name, never followed nor looked at
/// (ComfyUI loads linked packs too). Not hidden ones, nor `__pycache__`.
/// None when [path] is not a folder below [ai] reached with no link
/// ([_noLinkBelow]).
Future<List<String>> _folders(String ai, String path) async {
  final names = <String>[];
  try {
    if (!await _noLinkBelow(ai, path)) return const [];
    final type = await FileSystemEntity.type(path, followLinks: false);
    if (type != FileSystemEntityType.directory) return const [];
    await for (final e in Directory(path).list(followLinks: false)) {
      final name = p.basename(e.path);
      if (name.startsWith('.') || name.startsWith('__')) continue;
      if (e is Directory || e is Link) names.add(name);
    }
  } on FileSystemException {
    return const [];
  }
  return names..sort((a, b) {
    final byCase = a.toLowerCase().compareTo(b.toLowerCase());
    return byCase != 0 ? byCase : a.compareTo(b);
  });
}
