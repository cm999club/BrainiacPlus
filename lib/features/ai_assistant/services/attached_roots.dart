import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/execution_policy.dart';
import 'credential_file_guard.dart';

/// Una cartella allegata a una conversazione oltre al suo progetto: un altro
/// progetto o una cartella del PC. Per scelta della persona (2026-12-03)
/// prima la lettura, poi la scrittura cartella per cartella: l'agente le
/// legge (`read_file`, `list_dir`, `grep`) e scrive (`write_file`,
/// `edit_file`) solo in quelle che la persona ha aperto con [writable].
/// I comandi (`run`) restano nel progetto della chat.
///
/// Il modello le nomina con `@<alias>/percorso`; un percorso assoluto
/// dentro una di loro vale uguale per leggere.
class AttachedRoot {
  /// Assoluto e normalizzato.
  final String path;

  /// Il nome breve, unico nella conversazione: la cartella, con un numero
  /// se due cartelle si chiamano uguale.
  final String alias;

  /// La persona ha acceso la scrittura su questa cartella.
  final bool writable;

  const AttachedRoot({
    required this.path,
    required this.alias,
    this.writable = false,
  });

  @override
  bool operator ==(Object other) =>
      other is AttachedRoot &&
      other.path == path &&
      other.alias == alias &&
      other.writable == writable;

  @override
  int get hashCode => Object.hash(path, alias, writable);
}

/// I nomi brevi per [paths], nell'ordine dato: il nome della cartella,
/// ridotto a lettere, cifre, `-`, `_` e `.`; `cartella` se non resta nulla;
/// `-2`, `-3` ai doppioni.
/// [writable]: le cartelle (fra [paths]) in cui l'agente può scrivere.
List<AttachedRoot> attachedRootsOf(
  List<String> paths, {
  Iterable<String> writable = const [],
}) {
  final open = {for (final w in writable) p.normalize(w)};
  final used = <String>{};
  final out = <AttachedRoot>[];
  for (final raw in paths) {
    final path = p.normalize(raw);
    var base = p
        .basename(path)
        .replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '-')
        .replaceAll(RegExp(r'^[-.]+|-+$'), '');
    if (base.isEmpty) base = 'cartella';
    var alias = base;
    for (var n = 2; used.contains(alias.toLowerCase()); n++) {
      alias = '$base-$n';
    }
    used.add(alias.toLowerCase());
    out.add(
      AttachedRoot(path: path, alias: alias, writable: open.contains(path)),
    );
  }
  return out;
}

/// Le cartelle di sistema: allegarne una (o una dentro) aprirebbe al modello
/// configurazioni e segreti della macchina.
const _systemRoots = [
  '/bin',
  '/boot',
  '/dev',
  '/etc',
  '/lib',
  '/lib32',
  '/lib64',
  '/libx32',
  '/proc',
  '/root',
  '/run',
  '/sbin',
  '/snap',
  '/srv',
  '/sys',
  '/usr',
  '/var',
];

/// Le cartelle con credenziali, per nome di un pezzo del percorso: dentro
/// una cartella allegata non si leggono mai. Il `run` della sandbox le
/// copre con un tmpfs; qui gli strumenti di lettura non passano dalla
/// sandbox, quindi la regola sta nel percorso.
const _credentialSegments = {
  '.ssh',
  '.gnupg',
  '.password-store',
  '.aws',
  '.azure',
  '.kube',
  '.docker',
  '.supabase',
  '.1password',
  '.pki',
  'keyrings',
  'kwallet',
  '.mozilla',
  'google-chrome',
  'chromium',
  'brainiac',
};

/// I file con credenziali che stanno fuori da una cartella di credenziali.
const _credentialFiles = {
  '.netrc',
  '.git-credentials',
  '.pgpass',
  '.npmrc',
  '.pypirc',
  'id_rsa',
  'id_ed25519',
  'id_ecdsa',
  'hosts.yml',
};

String _physical(String path) {
  // La parte che esiste, risolta come la risolve il sistema; il resto
  // (un file che non c'è ancora) aggiunto com'è.
  var head = path;
  final tail = <String>[];
  while (true) {
    final type = FileSystemEntity.typeSync(head, followLinks: false);
    if (type != FileSystemEntityType.notFound) {
      try {
        final real = type == FileSystemEntityType.directory
            ? Directory(head).resolveSymbolicLinksSync()
            : File(head).resolveSymbolicLinksSync();
        return p.normalize(p.joinAll([real, ...tail.reversed]));
      } on FileSystemException {
        return p.normalize(path);
      }
    }
    final parent = p.dirname(head);
    if (parent == head) return p.normalize(path);
    tail.add(p.basename(head));
    head = parent;
  }
}

/// Perché [path] non si può allegare, o null se si può. [home] è la home
/// della persona.
String? attachRootRefusal(String path, {required String home}) {
  if (!p.isAbsolute(path)) return 'Serve un percorso assoluto.';
  final norm = p.normalize(path);
  if (!Directory(norm).existsSync()) return 'La cartella non esiste.';
  final physical = _physical(norm);
  final homePhysical = _physical(p.normalize(home));
  for (final candidate in {norm, physical}) {
    if (candidate == '/' ||
        p.equals(candidate, homePhysical) ||
        p.equals(candidate, p.normalize(home)) ||
        p.isWithin(candidate, homePhysical) ||
        p.isWithin(candidate, p.normalize(home))) {
      return 'Troppo larga: allega una cartella dentro la home, non la home '
          'o una che la contiene.';
    }
    for (final sys in _systemRoots) {
      if (p.equals(candidate, sys) || p.isWithin(sys, candidate)) {
        return 'Le cartelle di sistema non si allegano.';
      }
    }
    if (_credentialSegmentIn(candidate, home: homePhysical) != null) {
      return 'È una cartella di credenziali: non si allega.';
    }
  }
  if (appSecretRefusal(physical, home: home) != null ||
      isAppStatePath(physical, home: home)) {
    return 'Le cartelle dell\'app (~/.brainiac) non si allegano.';
  }
  // Una cartella che contiene ~/.brainiac (o un suo link): i lettori
  // arriverebbero ai token.
  final brainiac = _physical(p.join(home, '.brainiac'));
  if (p.isWithin(physical, brainiac)) {
    return 'Contiene le cartelle dell\'app (~/.brainiac): non si allega.';
  }
  return null;
}

/// Il primo pezzo di [path] che è una cartella di credenziali, o null.
/// `.config/gh` e `.local/share/keyrings` sono riconosciuti col genitore.
String? _credentialSegmentIn(String path, {required String home}) {
  final parts = p.split(path);
  for (var i = 0; i < parts.length; i++) {
    final s = parts[i].toLowerCase();
    if (_credentialSegments.contains(s)) {
      // `brainiac` solo come cartella dei dati dell'app (`.brainiac`), non
      // un progetto che si chiama così.
      if (s == 'brainiac') continue;
      return parts[i];
    }
    if (s == 'gh' && i > 0 && parts[i - 1] == '.config') return parts[i];
    if (s == '.brainiac' && i > 0) {
      final here = p.joinAll(parts.sublist(0, i + 1));
      if (p.equals(here, p.join(home, '.brainiac'))) return parts[i];
    }
  }
  return null;
}

/// Una lettura in una cartella allegata: dove sta davvero e come mostrarla.
class AttachedTarget {
  final AttachedRoot root;

  /// Assoluto, sul percorso vero (link risolti).
  final String physical;

  /// Come lo si mostra al modello: `@alias/relativo`.
  final String shown;

  const AttachedTarget({
    required this.root,
    required this.physical,
    required this.shown,
  });
}

/// Se [raw] nomina una cartella allegata: `@alias`, `@alias/…`, o un
/// percorso assoluto dentro una di [roots]. Null quando non ne nomina
/// nessuna (resta al progetto); un [AttachedRefusal] quando la nomina ma
/// non si può leggere.
Object? resolveAttachedPath(
  String raw,
  List<AttachedRoot> roots, {
  required String home,
}) {
  final r = raw.trim();
  if (roots.isEmpty || r.isEmpty) return null;
  AttachedRoot? root;
  String rel;
  if (r.startsWith('@')) {
    final slash = r.indexOf('/');
    final alias = slash < 0 ? r.substring(1) : r.substring(1, slash);
    rel = slash < 0 ? '' : r.substring(slash + 1);
    for (final c in roots) {
      if (c.alias.toLowerCase() == alias.toLowerCase()) root = c;
    }
    if (root == null) {
      return AttachedRefusal(
        'Nessuna cartella allegata si chiama @$alias. Allegate: '
        '${roots.map((c) => '@${c.alias}').join(', ')}.',
      );
    }
  } else if (p.isAbsolute(r)) {
    final norm = p.normalize(r);
    for (final c in roots) {
      if (p.equals(c.path, norm) || p.isWithin(c.path, norm)) root = c;
    }
    if (root == null) return null;
    rel = p.relative(norm, from: root.path);
    if (rel == '.') rel = '';
  } else {
    return null;
  }

  final joined = p.normalize(p.join(root.path, rel));
  if (!p.equals(joined, root.path) && !p.isWithin(root.path, joined)) {
    return AttachedRefusal('Refused: "$raw" is outside @${root.alias}.');
  }
  // Un link dentro la cartella allegata non porta fuori.
  final physicalRoot = _physical(root.path);
  final physical = _physical(joined);
  if (!p.equals(physical, physicalRoot) &&
      !p.isWithin(physicalRoot, physical)) {
    return AttachedRefusal(
      'Refused: "$raw" leads outside @${root.alias} through a link.',
    );
  }
  // Le regole valgono sul percorso vero.
  final why = attachedReadRefusal(physical, home: home);
  if (why != null) return AttachedRefusal(why);
  final relShown = p.relative(joined, from: root.path);
  return AttachedTarget(
    root: root,
    physical: physical,
    shown: relShown == '.' ? '@${root.alias}' : '@${root.alias}/$relShown',
  );
}

/// Perché un file o una cartella dentro una cartella allegata non si legge,
/// o null. Vale anche per ogni file che `grep` e `list_dir` attraversano.
String? attachedReadRefusal(String physical, {required String home}) {
  if (appSecretRefusal(physical, home: home, resolveLinks: false)
      case final why?) {
    return why;
  }
  if (isAppStatePath(physical, home: home)) return appStateWriteRefusal;
  if (_credentialSegmentIn(physical, home: home) != null) {
    return 'Refused: credentials folder, not readable from an attached '
        'folder.';
  }
  final name = p.basename(physical).toLowerCase();
  if (_credentialFiles.contains(name) || isCredentialFileName(name)) {
    return 'Refused: "${p.basename(physical)}" looks like a credentials '
        'file.';
  }
  return null;
}

/// Una cartella allegata nominata, ma che non si legge: il motivo va al
/// modello come risultato fallito.
class AttachedRefusal {
  final String message;
  const AttachedRefusal(this.message);
}

/// Una scrittura in una cartella allegata che non ha la scrittura accesa.
const attachedWriteRefusal =
    'Refused: this attached folder is read-only in this chat (the person can '
    'turn on writing on its chip). Write only inside the chat\'s project or '
    'in a folder marked "read and write".';

/// Una scrittura con un percorso assoluto in una cartella allegata: il
/// perimetro della run è il progetto, la strada è `@nome/…`.
String attachedAbsoluteWriteRefusal(AttachedRoot root) =>
    'Refused: write into an attached folder as "@${root.alias}/<path>", not '
    'with an absolute path.';

/// Perché una scrittura in [target] (già passato da [resolveAttachedPath])
/// non si fa, o null. Oltre alle regole di lettura: mai la cartella `.git`
/// né la `.brainiac` della cartella allegata (le regole, i sottoagenti e
/// la memoria di un altro progetto li cambia la persona da quel progetto),
/// mai la cartella stessa come file.
String? attachedWriteRefusalFor(AttachedTarget target) {
  if (!target.root.writable) return attachedWriteRefusal;
  final physicalRoot = _physical(target.root.path);
  if (p.equals(target.physical, physicalRoot)) {
    return 'Refused: "${target.shown}" is the attached folder itself.';
  }
  final rel = p.split(p.relative(target.physical, from: physicalRoot));
  if (rel.contains('.git')) {
    return 'Refused: "${target.shown}" is inside .git: git\'s own files are '
        'not written by hand.';
  }
  if (rel.first == '.brainiac') {
    return 'Refused: "${target.shown}" is that project\'s own bookkeeping '
        '(.brainiac): the person changes it from that project.';
  }
  return null;
}

/// Il blocco del prompt che dice al modello cosa è allegato, come nominarlo
/// e dove può scrivere. Vuoto senza cartelle.
String attachedRootsPromptBlock(List<AttachedRoot> roots) {
  if (roots.isEmpty) return '';
  final anyWritable = roots.any((r) => r.writable);
  final lines = [
    'ATTACHED FOLDERS (the person attached them to this chat)',
    for (final r in roots)
      '- @${r.alias} → ${r.path} '
          '(${r.writable ? 'read and write' : 'read-only'})',
    'Read them with read_file, list_dir and grep using "@name/path" '
        '(e.g. "@${roots.first.alias}/README.md").',
    anyWritable
        ? 'Write with write_file and edit_file using "@name/path", only in '
              'the folders marked "read and write". Commands (run) still run '
              'only in the chat\'s project.'
        : 'You cannot write, edit or run commands in them: work only in the '
              'chat\'s project.',
  ];
  return lines.join('\n');
}
