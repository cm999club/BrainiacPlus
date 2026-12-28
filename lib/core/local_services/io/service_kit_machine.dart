import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

import '../../platform/docker_locator.dart';
import '../../platform/host_os_kind.dart';
import '../../gateway/gateway_token_file.dart';
import '../../services/process_runner.dart';
import '../../whatsapp/whatsapp_store.dart';
import '../service_kit.dart';

/// How a step of the kit ended: ok, and what to show the person.
typedef KitOutcome = ({bool ok, String message});

/// Where a kit service stands on this machine.
enum KitState {
  /// No compose file: «Prepara e avvia» writes it.
  missing,

  /// The kit's own file is there: «Avvia» starts it.
  ours,

  /// A compose file the person wrote: the app leaves it alone.
  theirs,
}

/// Writes the kit's files under `<home>/ai/compose` and starts them with
/// Docker (fixed argv, no shell, Docker only from the folders its
/// installer uses on this system). Works the same on Linux, macOS and
/// Windows; only the secret file's permissions differ (see [_writeNew]).
class ServiceKitMachine {
  ServiceKitMachine({
    required this.home,
    required this.os,
    required ProcessRunner runner,
    bool Function(String path)? exists,
    Map<String, String>? env,
    Random? random,
  }) : _runner = runner,
       _exists = exists ?? ((f) => File(f).existsSync()),
       _env = env,
       _random = random ?? Random.secure();

  final String home;
  final HostOs os;
  final ProcessRunner _runner;
  final bool Function(String path) _exists;
  final Map<String, String>? _env;
  final Random _random;

  String get composeDir => p.join(home, 'ai', 'compose');

  String composeFile(KitService s) => p.join(composeDir, kitComposeName(s));

  String _path(String relative) =>
      p.joinAll([composeDir, ...relative.split('/')]);

  String? get dockerPath {
    for (final c in dockerCandidates(os: os, env: _env)) {
      if (_exists(c)) return c;
    }
    return null;
  }

  KitState state(KitService s) {
    final f = File(composeFile(s));
    if (!f.existsSync()) return KitState.missing;
    return isKitFile(_firstLine(f)) ? KitState.ours : KitState.theirs;
  }

  /// Writes the files of [s] that are missing, the secret one included.
  /// Never rewrites a file that is there, ours or not: the person may have
  /// changed it. Refuses when a folder on the way is a link.
  Future<KitOutcome> prepare(KitService s) async {
    try {
      if (state(s) == KitState.theirs) {
        return (
          ok: false,
          message:
              '${composeFile(s)} non è stato scritto dall\'app: '
              'non lo tocco.',
        );
      }
      final files = {
        ...kitFiles(s),
        if (s != KitService.whatsapp)
          kitSecretName(s): kitSecretText(kitSecrets(s, _hex)),
      };
      if (s == KitService.whatsapp) {
        final refusal = await _prepareWhatsappKey();
        if (refusal != null) return (ok: false, message: refusal);
      }
      for (final e in files.entries) {
        final target = File(_path(e.key));
        final refusal = _linkOnTheWay(target.parent.path);
        if (refusal != null) return (ok: false, message: refusal);
        await target.parent.create(recursive: true);
        if (target.existsSync()) continue;
        await _writeNew(target, e.value, secret: e.key == kitSecretName(s));
      }
      return (ok: true, message: 'File pronti in $composeDir.');
    } on GatewayTokenFileException catch (e) {
      return (ok: false, message: e.message);
    } on FileSystemException catch (e) {
      return (ok: false, message: '${e.message}: ${e.path ?? ''}');
    }
  }

  /// OpenWA's first admin key, twice in the app's secret folder: for the
  /// container (`openwa.env`) and for the WhatsApp card (`admin.key`). A key
  /// that is already there is kept, so an OpenWA that knows it still opens.
  Future<String?> _prepareWhatsappKey() async {
    final store = WhatsappStore(home);
    final refusal = _linkOnTheWay(store.dir.path);
    if (refusal != null) return refusal;
    final env = p.basename(kitSecretName(KitService.whatsapp));
    final file = File(p.join(store.dir.path, env));
    final known = store.readKey(WhatsappStore.adminKeyFile);
    final inEnv = _masterKeyIn(file);
    final key =
        known ??
        inEnv ??
        kitSecrets(KitService.whatsapp, _hex)['API_MASTER_KEY']!;
    if (known == null) await store.writeKey(WhatsappStore.adminKeyFile, key);
    if (inEnv != key) {
      await writeGatewayTokenFile(
        env,
        kitSecretText({'API_MASTER_KEY': key}),
        root: store.dir,
      );
    }
    return null;
  }

  static String? _masterKeyIn(File f) {
    if (FileSystemEntity.typeSync(f.path, followLinks: false) !=
        FileSystemEntityType.file) {
      return null;
    }
    final line = RegExp(
      r'^API_MASTER_KEY=(\S+)$',
      multiLine: true,
    ).firstMatch(f.readAsStringSync());
    return line?[1];
  }

  /// `docker compose -f <file> up -d`, only for the kit's own file.
  Future<KitOutcome> start(KitService s) async {
    final docker = dockerPath;
    if (docker == null) return (ok: false, message: 'Docker non è installato.');
    if (state(s) != KitState.ours) {
      return (ok: false, message: 'Il file di avvio non è dell\'app.');
    }
    try {
      final r = await _runner.run(
        docker,
        kitUpArgs(composeFile(s)),
        timeout: const Duration(minutes: 20),
      );
      return (ok: r.ok, message: _tail(r.combined));
    } catch (e) {
      return (ok: false, message: 'Docker non risponde: $e');
    }
  }

  /// Prepares and starts [s]: the one click of the row.
  Future<KitOutcome> prepareAndStart(KitService s) async {
    final prepared = await prepare(s);
    if (!prepared.ok) return prepared;
    return start(s);
  }

  /// A refusal when [dir], or a folder between it and [home], is a link:
  /// the kit writes only into real folders of the person's home.
  String? _linkOnTheWay(String dir) {
    var d = p.normalize(dir);
    final top = p.normalize(home);
    while (d.length > top.length && p.isWithin(top, d)) {
      if (FileSystemEntity.isLinkSync(d)) return '$d è un link: non ci scrivo.';
      d = p.dirname(d);
    }
    return null;
  }

  /// Creates [f] exclusively (never over a file that appeared meanwhile).
  /// A secret is made private before its text goes in: `chmod 600` on
  /// Linux and macOS; on Windows the person's profile folder is already
  /// readable only by them and the administrators, and there is no chmod.
  Future<void> _writeNew(File f, String text, {required bool secret}) async {
    await f.create(exclusive: true);
    if (secret && os != HostOs.windows) {
      final r = await _runner.run('/bin/chmod', [
        '0600',
        f.path,
      ], timeout: const Duration(seconds: 10));
      if (!r.ok) {
        await f.delete();
        throw FileSystemException('chmod 600 non riuscito', f.path);
      }
    }
    await f.writeAsString(text, flush: true);
  }

  String _hex(int bytes) => [
    for (var i = 0; i < bytes; i++)
      _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();

  static String? _firstLine(File f) {
    try {
      final lines = f.readAsLinesSync();
      return lines.isEmpty ? null : lines.first;
    } catch (_) {
      return null;
    }
  }

  static String _tail(String text, {int lines = 20}) {
    final all = text.trim().split('\n');
    return all.length <= lines
        ? all.join('\n')
        : all.sublist(all.length - lines).join('\n');
  }
}
