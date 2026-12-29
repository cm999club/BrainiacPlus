/// The person's `~/.ssh`: which keys they have, which servers this computer
/// already knows, and whether a server lets them in. The app reads the `.pub`
/// files and `known_hosts`, never a private key, and writes only on a click:
/// a new key where there is none, one line of `known_hosts`.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../services/private_file.dart';
import '../../services/process_runner.dart';
import '../../services/trusted_tools.dart';
import '../ssh/known_hosts.dart';
import '../ssh/official_host_keys.dart';
import '../ssh/ssh_public_key.dart';

/// A key pair of the person's, seen from its public half.
class SshKeyFile {
  const SshKeyFile({
    required this.name,
    required this.key,
    required this.hasPrivate,
    required this.isDefault,
  });

  /// The file's name without `.pub`.
  final String name;
  final SshPublicKey key;

  /// Whether the private half is beside it: without it the key opens nothing
  /// from this computer.
  final bool hasPrivate;

  /// Whether ssh tries it by itself, without a line in `~/.ssh/config`.
  final bool isDefault;
}

/// How this computer stands with a server.
enum SshTrust {
  /// Never met: the first connection is refused, the app never says yes on
  /// its own.
  unknown,
  known,

  /// The key written here is not among the ones the service publishes, or was
  /// revoked: somebody could be in the middle, or the service changed it.
  wrong,
}

/// How a try at entering ended.
enum SshTryOutcome {
  /// In: [SshTry.name] says as who, when the server does.
  welcome,

  /// The server is not in `known_hosts`.
  unknownServer,

  /// The server shows another key than the one in `known_hosts`.
  changedServer,

  /// The server does not know any of the keys.
  refused,

  /// No answer: name, network or port.
  unreachable,

  /// ssh is not installed.
  noSsh,
  other,
}

class SshTry {
  const SshTry(this.outcome, {this.name, this.detail = ''});
  final SshTryOutcome outcome;

  /// The account the server greeted.
  final String? name;

  /// ssh's last line, for [SshTryOutcome.other].
  final String detail;
}

/// Why a key was not made or a server not added.
enum SshFolderProblem { alreadyThere, noTool, notWritten }

class SshFolderException implements Exception {
  const SshFolderException(this.problem, [this.detail = '']);
  final SshFolderProblem problem;
  final String detail;
  @override
  String toString() => 'SshFolderException(${problem.name}) $detail';
}

class SshFolder {
  SshFolder(
    this.home, {
    ProcessRunner runner = const KillOnTimeoutProcessRunner(
      allowMalformed: true,
    ),
    String? Function(String name) tool = trustedTool,
  }) : _run = runner,
       _tool = tool;

  final String home;
  final ProcessRunner _run;
  final String? Function(String name) _tool;

  String get path => p.join(home, '.ssh');
  File get knownHosts => File(p.join(path, 'known_hosts'));

  /// The keys ssh tries by itself (ssh_config(5), IdentityFile), in its
  /// order.
  static const _defaults = [
    'id_ed25519',
    'id_ecdsa',
    'id_ed25519_sk',
    'id_ecdsa_sk',
    'id_rsa',
  ];

  /// The key pairs with a `.pub`, the ones ssh tries by itself first.
  List<SshKeyFile> keys() {
    final List<FileSystemEntity> files;
    try {
      files = Directory(path).listSync();
    } on FileSystemException {
      return const [];
    }
    final out = <SshKeyFile>[];
    for (final f in files) {
      final file = p.basename(f.path);
      if (!file.endsWith('.pub')) continue;
      final key = _publicKey(f.path);
      if (key == null) continue;
      final name = file.substring(0, file.length - '.pub'.length);
      out.add(
        SshKeyFile(
          name: name,
          key: key,
          hasPrivate: File(p.join(path, name)).existsSync(),
          isDefault: _defaults.contains(name),
        ),
      );
    }
    int rank(SshKeyFile k) {
      final at = _defaults.indexOf(k.name);
      return at < 0 ? _defaults.length : at;
    }

    return out..sort((a, b) {
      final by = rank(a).compareTo(rank(b));
      return by != 0 ? by : a.name.compareTo(b.name);
    });
  }

  /// The key in a `.pub`: a small plain file of one line. A file by that
  /// name with a private key in it is not one, and none of it is kept.
  static SshPublicKey? _publicKey(String path) {
    try {
      if (FileSystemEntity.typeSync(path) != FileSystemEntityType.file) {
        return null;
      }
      final file = File(path);
      if (file.lengthSync() > 16 * 1024) return null;
      return SshPublicKey.tryParse(
        file.readAsStringSync().trimRight().split('\n').first,
      );
    } on FileSystemException {
      return null;
    }
  }

  /// Makes `id_ed25519`, without a passphrase: the app runs git with nobody
  /// to ask. Never over a file that is there. The comment names the app, not
  /// the person: servers show it.
  Future<SshKeyFile> createKey() async {
    final file = p.join(path, 'id_ed25519');
    for (final f in [file, '$file.pub']) {
      if (FileSystemEntity.typeSync(f, followLinks: false) !=
          FileSystemEntityType.notFound) {
        throw const SshFolderException(SshFolderProblem.alreadyThere);
      }
    }
    final keygen = _tool('ssh-keygen');
    if (keygen == null) {
      throw const SshFolderException(SshFolderProblem.noTool);
    }
    _makeFolder();
    final r = await _spawn(keygen, [
      '-q',
      '-t',
      'ed25519',
      '-N',
      '',
      '-C',
      'brainiacplus',
      '-f',
      file,
    ]);
    final made = keys().where((k) => k.name == 'id_ed25519').firstOrNull;
    if (r == null || !r.ok || made == null || !made.hasPrivate) {
      throw SshFolderException(
        SshFolderProblem.notWritten,
        _lastLine(r?.combined ?? ''),
      );
    }
    return made;
  }

  void _makeFolder() {
    final dir = Directory(path);
    if (dir.existsSync()) return;
    try {
      dir.createSync(recursive: true);
      narrowToOwnerSync(path, '700');
    } on FileSystemException catch (e) {
      throw SshFolderException(SshFolderProblem.notWritten, e.message);
    }
  }

  /// The keys written here for [place].
  List<KnownHostKey> knownKeys(SshPlace place) =>
      knownKeysOf(_knownHostsText(), place);

  String _knownHostsText() {
    try {
      final f = knownHosts;
      return f.lengthSync() > 8 << 20
          ? ''
          : utf8.decode(f.readAsBytesSync(), allowMalformed: true);
    } on FileSystemException {
      return '';
    }
  }

  SshTrust trustOf(SshPlace place) {
    final known = knownKeys(place);
    if (known.isEmpty) return SshTrust.unknown;
    final official = officialKeysOf(place);
    return known.any(
          (k) => k.revoked || (official != null && !official.isTheirs(k.key)),
        )
        ? SshTrust.wrong
        : SshTrust.known;
  }

  /// The keys [place] shows now, asked over the network and not to be
  /// believed on their own: the fingerprints are for the person to compare.
  Future<List<SshPublicKey>> ask(SshPlace place) async {
    final keyscan = _tool('ssh-keyscan');
    if (keyscan == null) {
      throw const SshFolderException(SshFolderProblem.noTool);
    }
    final r = await _spawn(keyscan, [
      '-T',
      '8',
      '-p',
      '${place.port}',
      place.host,
    ], limit: const Duration(seconds: 25));
    final out = <SshPublicKey>[];
    for (final line in const LineSplitter().convert(r?.stdout ?? '')) {
      final space = line.indexOf(' ');
      if (line.startsWith('#') || space < 0) continue;
      final key = SshPublicKey.tryParse(line.substring(space));
      if (key != null && !out.contains(key)) out.add(key);
    }
    return out..sort((a, b) => _strength(a.type).compareTo(_strength(b.type)));
  }

  static int _strength(String type) => switch (type) {
    'ssh-ed25519' => 0,
    'ssh-rsa' => 2,
    _ => 1,
  };

  /// Writes that [place] is who shows [keys]. What was there for it is taken
  /// out first when [replacing] it (ssh-keygen keeps a copy, `.old`).
  Future<void> trust(
    SshPlace place,
    List<SshPublicKey> keys, {
    bool replacing = false,
  }) async {
    if (replacing) {
      final keygen = _tool('ssh-keygen');
      if (keygen == null) {
        throw const SshFolderException(SshFolderProblem.noTool);
      }
      final r = await _spawn(keygen, [
        '-R',
        place.filed,
        '-f',
        knownHosts.path,
      ]);
      if (r == null || !r.ok || knownKeys(place).isNotEmpty) {
        throw SshFolderException(
          SshFolderProblem.notWritten,
          _lastLine(r?.combined ?? ''),
        );
      }
    }
    _makeFolder();
    try {
      final text = _knownHostsText();
      final fresh = !knownHosts.existsSync();
      knownHosts.writeAsStringSync(
        '${text.isEmpty || text.endsWith('\n') ? '' : '\n'}'
        '${knownHostsLines(place, keys)}',
        mode: FileMode.append,
        flush: true,
      );
      if (fresh) narrowToOwnerSync(knownHosts.path, '600');
    } on FileSystemException catch (e) {
      throw SshFolderException(SshFolderProblem.notWritten, e.message);
    }
  }

  /// Knocks at [place] with the person's keys, the way the app's git does:
  /// nothing is asked, an unknown server is refused.
  Future<SshTry> tryEntering(SshPlace place) async {
    final ssh = _tool('ssh');
    if (ssh == null) return const SshTry(SshTryOutcome.noSsh);
    final r = await _spawn(ssh, [
      '-T',
      '-o',
      'BatchMode=yes',
      '-o',
      'StrictHostKeyChecking=yes',
      '-o',
      'ConnectTimeout=8',
      if (place.port != 22) ...['-p', '${place.port}'],
      '${place.user}@${place.host}',
    ], limit: const Duration(seconds: 25));
    return r == null ? const SshTry(SshTryOutcome.unreachable) : readSshTry(r);
  }

  Future<ProcessRunResult?> _spawn(
    String tool,
    List<String> args, {
    Duration limit = const Duration(seconds: 20),
  }) async {
    try {
      return await _run.run(
        tool,
        args,
        timeout: limit,
        // Nobody is there to answer a window that asks.
        environment: const {'SSH_ASKPASS_REQUIRE': 'never', 'LC_ALL': 'C'},
      );
    } on TimeoutException {
      return null;
    } on ProcessException {
      return null;
    }
  }
}

String _lastLine(String text) =>
    const LineSplitter()
        .convert(text)
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .lastOrNull ??
    '';

/// What the end of `ssh -T git@host` says. ssh itself fails with 255; any
/// other code comes from the server, which let the person in and refused
/// only a shell.
SshTry readSshTry(ProcessRunResult r) {
  final text = r.combined;
  if (r.exitCode != 255) {
    final name = _greetings
        .map((g) => g.firstMatch(text)?.group(1))
        .nonNulls
        .firstOrNull;
    return SshTry(SshTryOutcome.welcome, name: name);
  }
  final has = text.contains;
  if (has('REMOTE HOST IDENTIFICATION HAS CHANGED') ||
      has('REVOKED HOST KEY')) {
    return const SshTry(SshTryOutcome.changedServer);
  }
  if (has('Host key verification failed') || has('host key is known for')) {
    return const SshTry(SshTryOutcome.unknownServer);
  }
  if (has('Permission denied') || has('Too many authentication failures')) {
    return const SshTry(SshTryOutcome.refused);
  }
  if (_silence.any(has)) return const SshTry(SshTryOutcome.unreachable);
  return SshTry(SshTryOutcome.other, detail: _lastLine(text));
}

/// GitHub «Hi name!», GitLab «Welcome to GitLab, @name!», Gitea and Forgejo
/// «Hi there, name!», Bitbucket «logged in as name».
final _greetings = [
  RegExp(r'Welcome to GitLab, @?([^!\s]+)!'),
  RegExp(r'Hi there, ([^!\s]+)!'),
  RegExp(r'Hi ([^!\s]+)!'),
  RegExp(r'logged in as ([^\s.]+)'),
];

const _silence = [
  'Could not resolve hostname',
  'Connection refused',
  'Connection timed out',
  'Operation timed out',
  'No route to host',
  'Network is unreachable',
  'Connection closed by',
  'Connection reset by',
];
