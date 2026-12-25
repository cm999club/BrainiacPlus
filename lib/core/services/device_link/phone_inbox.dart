import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'dart:convert';

import 'device_link_server.dart' show SessionRequestError;
import 'link_upload.dart';

/// La cartella del progetto dove arrivano i file mandati dal telefono e il
/// materiale aggiunto creando il progetto dal computer.
const phoneInboxDir = 'inbox';

/// Il `.gitignore` della cartella: i video del telefono pesano GB e non
/// devono finire in un commit (né in un `git add -A` dell'agente). Chi li
/// vuole nel repository toglie questo file.
const phoneInboxGitignore =
    '# File aggiunti con BrainiacPlus, dal telefono o dal computer: fuori '
    'da git.\n'
    '*\n'
    '!.gitignore\n';

/// Un parziale fermo da più di questo si butta al prossimo invio.
const phoneInboxPartMaxAge = Duration(days: 7);

/// [raw] come nome di file sicuro: solo l'ultimo pezzo del percorso, senza
/// caratteri di controllo né caratteri che non si vedono (un nome con
/// U+202E si legge al contrario), senza punti in testa (niente file
/// nascosti, niente `.gitignore` sovrascritto) e al più 120 caratteri, con
/// l'estensione salva. Vuoto diventa `file`.
String safeUploadName(String raw) {
  final last = raw.split(RegExp(r'[/\\]')).last;
  final out = StringBuffer();
  for (final r in last.runes) {
    out.write(_unsafeRune(r) ? '_' : String.fromCharCode(r));
  }
  var name = out.toString().trim();
  name = name.replaceFirst(RegExp(r'^[.\s_]+'), '');
  name = name.replaceFirst(RegExp(r'[.\s]+$'), '');
  if (name.isEmpty) return 'file';
  final runes = name.runes.toList();
  if (runes.length > 120) {
    final ext = p.extension(name);
    final extRunes = ext.runes.length <= 16 ? ext.runes.length : 0;
    final keep = String.fromCharCodes(runes.take(120 - extRunes));
    name = extRunes == 0 ? keep : '$keep$ext';
  }
  return name;
}

bool _unsafeRune(int r) =>
    r < 0x20 ||
    r == 0x7f ||
    (r >= 0x80 && r < 0xa0) ||
    r == 0x00ad ||
    r == 0x061c ||
    (r >= 0x200b && r <= 0x200f) ||
    (r >= 0x2028 && r <= 0x202e) ||
    (r >= 0x2060 && r <= 0x2069) ||
    r == 0xfeff ||
    '/\\:*?"<>|'.codeUnits.contains(r);

/// [name] in [dir] senza toccare un file che c'è già: `video.mp4`, poi
/// `video (2).mp4`, `video (3).mp4`…
String freeNameIn(String dir, String name) {
  bool taken(String n) =>
      FileSystemEntity.typeSync(p.join(dir, n), followLinks: false) !=
      FileSystemEntityType.notFound;
  if (!taken(name)) return name;
  final ext = p.extension(name);
  final base = ext.isEmpty ? name : name.substring(0, name.length - ext.length);
  for (var i = 2; i < 10000; i++) {
    final candidate = '$base ($i)$ext';
    if (!taken(candidate)) return candidate;
  }
  throw const SessionRequestError(
    'refused',
    'Nella cartella inbox ci sono troppi file con questo nome.',
  );
}

/// `<progetto>/inbox`, una cartella vera dentro il progetto vero. Con
/// [create] la crea (col suo `.gitignore`) se manca. Un link, un file al
/// suo posto o un progetto che non c'è: rifiutato, mai seguito.
String resolveProjectInbox(String projectPath, {bool create = true}) {
  final String root;
  try {
    root = Directory(projectPath).resolveSymbolicLinksSync();
  } on FileSystemException {
    throw const SessionRequestError(
      'badProject',
      'La cartella del progetto non c\'è più sul computer.',
    );
  }
  final inbox = p.join(root, phoneInboxDir);
  final type = FileSystemEntity.typeSync(inbox, followLinks: false);
  if (type == FileSystemEntityType.notFound) {
    if (!create) return inbox;
    Directory(inbox).createSync();
    final ignore = File(p.join(inbox, '.gitignore'));
    try {
      ignore.createSync(exclusive: true);
      ignore.writeAsStringSync(phoneInboxGitignore);
    } on FileSystemException {
      // Già scritto da un altro invio: va bene così.
    }
  } else if (type != FileSystemEntityType.directory) {
    throw const SessionRequestError(
      'refused',
      'Nel progetto «inbox» non è una cartella vera (un collegamento o un '
          'file): i file non ci vanno. Toglilo dal computer.',
    );
  }
  if (Directory(inbox).resolveSymbolicLinksSync() != inbox) {
    throw const SessionRequestError(
      'refused',
      'La cartella inbox del progetto porta altrove: file rifiutati.',
    );
  }
  return inbox;
}

/// I file mandati dai telefoni: i byte aspettano in un parziale dentro
/// [partsDir] (in `~/.brainiac`, dove gli agenti non scrivono: un `run`
/// non può piantare un link al posto del parziale e far scrivere i byte
/// altrove), e alla fine passano in `<progetto>/inbox/` con una rinomina.
class PhoneInbox {
  /// Dove aspettano i parziali (`~/.brainiac/uploads`).
  final String partsDir;

  /// Lo spazio libero sul disco di una cartella, in byte; null se non si sa.
  final Future<int?> Function(String path) freeBytes;

  /// Il rifiuto a parole quando [missing] byte non stanno in [free], o null.
  final String? Function({required int missingBytes, required int? freeBytes})
  verdict;

  final DateTime Function() clock;

  PhoneInbox({
    required this.partsDir,
    required this.freeBytes,
    required this.verdict,
    this.clock = DateTime.now,
  });

  /// Apre il posto di un file: riprende il parziale dello stesso file dello
  /// stesso telefono, se c'è. [projectPath] è già un progetto del computer
  /// (chi chiama l'ha controllato).
  Future<LinkUploadSink> open({
    required String deviceId,
    required String projectPath,
    required String name,
    required int size,
  }) async {
    final safe = safeUploadName(name);
    // La cartella del progetto si controlla subito: un invio da GB che
    // scopre alla fine di non avere dove andare è tempo buttato.
    resolveInbox(projectPath, create: false);

    final dir = Directory(partsDir);
    _mustBeRealDir(dir.path, create: true);
    _sweepOldParts(dir);
    final key = sha256
        .convert(utf8.encode('$deviceId\n$projectPath\n$name\n$size'))
        .toString()
        .substring(0, 32);
    final part = File(p.join(dir.path, '$key.part'));
    final type = FileSystemEntity.typeSync(part.path, followLinks: false);
    if (type != FileSystemEntityType.notFound &&
        type != FileSystemEntityType.file) {
      throw const SessionRequestError(
        'refused',
        'Il file parziale sul computer non è un file: invio rifiutato.',
      );
    }
    var offset = type == FileSystemEntityType.file ? part.lengthSync() : 0;
    if (offset > size) {
      // Un parziale più lungo del file non è di questo file.
      part.deleteSync();
      offset = 0;
    }
    final noRoom = verdict(
      missingBytes: size - offset,
      freeBytes: await freeBytes(dir.path),
    );
    if (noRoom != null) throw SessionRequestError('noSpace', noRoom);
    if (offset == 0) {
      if (type == FileSystemEntityType.file) part.deleteSync();
      // Esclusivo: un nome che c'è già (un link compreso) non si apre.
      part.createSync(exclusive: true);
    }
    final file = await part.open(mode: FileMode.append);
    return _InboxSink(
      inbox: this,
      file: file,
      part: part,
      projectPath: projectPath,
      name: safe,
      size: size,
      offset: offset,
    );
  }

  /// La cartella del progetto dove finisce il file ([resolveProjectInbox]).
  String resolveInbox(String projectPath, {bool create = true}) =>
      resolveProjectInbox(projectPath, create: create);

  void _mustBeRealDir(String path, {required bool create}) {
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    if (type == FileSystemEntityType.notFound && create) {
      Directory(path).createSync(recursive: true);
      return;
    }
    if (type != FileSystemEntityType.directory) {
      throw const SessionRequestError(
        'refused',
        'La cartella degli invii sul computer non è una cartella vera.',
      );
    }
  }

  void _sweepOldParts(Directory dir) {
    final now = clock();
    try {
      for (final e in dir.listSync(followLinks: false)) {
        if (e is! File || !e.path.endsWith('.part')) continue;
        if (now.difference(e.statSync().modified) > phoneInboxPartMaxAge) {
          e.deleteSync();
        }
      }
    } on FileSystemException {
      // Pulizia di cortesia: se non riesce, riesce la prossima volta.
    }
  }
}

class _InboxSink implements LinkUploadSink {
  _InboxSink({
    required this.inbox,
    required this.file,
    required this.part,
    required this.projectPath,
    required this.name,
    required this.size,
    required this.offset,
  }) : _length = offset;

  final PhoneInbox inbox;
  final RandomAccessFile file;
  final File part;
  final String projectPath;
  final String name;
  final int size;
  @override
  final int offset;
  int _length;
  var _closed = false;

  @override
  Future<void> write(List<int> bytes) async {
    if (_length + bytes.length > size) {
      throw const SessionRequestError(
        'tooBig',
        'Il telefono ha mandato più byte di quelli annunciati.',
      );
    }
    await file.writeFrom(bytes);
    _length += bytes.length;
  }

  @override
  Future<String> finish() async {
    await _close(flush: true);
    if (part.lengthSync() != size) {
      throw const SessionRequestError(
        'incomplete',
        'Sul computer il file non è arrivato intero: rimandalo.',
      );
    }
    final dir = inbox.resolveInbox(projectPath);
    final finalName = freeNameIn(dir, name);
    final dest = p.join(dir, finalName);
    try {
      part.renameSync(dest);
    } on FileSystemException catch (e) {
      // 18 = EXDEV: il progetto sta su un altro disco. Copia in un nome
      // creato apposta (esclusivo), poi rinomina dentro la cartella.
      if (e.osError?.errorCode != 18) rethrow;
      final temp = File(p.join(dir, '.$finalName.incoming'));
      temp.createSync(exclusive: true);
      await part.openRead().pipe(temp.openWrite());
      temp.renameSync(dest);
      part.deleteSync();
    }
    return '$phoneInboxDir/$finalName';
  }

  @override
  Future<void> abandon() => _close(flush: false);

  Future<void> _close({required bool flush}) async {
    if (_closed) return;
    _closed = true;
    try {
      if (flush) await file.flush();
    } finally {
      await file.close();
    }
  }
}
