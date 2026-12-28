import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../services/process_runner.dart';
import '../app_update.dart';
import '../main_news.dart';

/// Un aggiornamento non riuscito, detto per la persona.
class UpdateFailure implements Exception {
  const UpdateFailure(this.message, {this.cancelled = false});

  final String message;

  /// La persona ha detto no (la password del sistema, «Ferma»): niente è
  /// cambiato, e non è un errore da mostrare in rosso.
  final bool cancelled;

  @override
  String toString() => message;
}

/// Avvia un processo staccato dall'app (il riavvio deve sopravviverle).
typedef DetachedStarter =
    Future<void> Function(String executable, List<String> arguments);

Future<void> _startDetachedProcess(
  String executable,
  List<String> arguments,
) async {
  await Process.start(executable, arguments, mode: ProcessStartMode.detached);
}

/// Il pacchetto più grande che si accetta: il bundle pesa meno di 200 MB.
const kMaxUpdateBytes = 1 << 30;

/// L'elenco delle release più lungo che si legge.
const kMaxReleaseListBytes = 8 << 20;

/// Il confronto col main più lungo che si legge: porta anche le differenze
/// dei file.
const kMaxCompareBytes = 24 << 20;

/// Controlla, scarica, verifica e installa una release, e fa ripartire
/// l'app. Solo argv fissi, mai una shell con testo che viene da fuori: il
/// tag ha la forma di una versione ([releaseFromLocation]) e i percorsi li
/// sceglie l'app.
///
/// - `.deb`: `pkexec apt-get install -y <file>` (apt porta le librerie nuove;
///   il sistema chiede la password, come «Installa (apt)» del wizard).
/// - `.tar.gz`: lo apre in una cartella sua e lancia l'`install.sh` della
///   versione nuova, lo stesso che la persona ha usato la prima volta:
///   sostituisce `~/.local/opt/brainiac_plus` con un rename, senza root.
///
/// I file aspettano in `~/.brainiac/updates/<tag>/` e si tolgono a
/// installazione finita.
class AppUpdater {
  AppUpdater({
    required this.kind,
    required this.home,
    required this.executable,
    HttpClient Function()? httpClient,
    ProcessRunner? runner,
    DetachedStarter? startDetached,
    int? processId,
    this.pkexecPath = '/usr/bin/pkexec',
    this.aptGetPath = '/usr/bin/apt-get',
    Uri Function(Uri url)? route,
    this.currentVersion,
  }) : _route = route ?? _same,
       _http = httpClient ?? HttpClient.new,
       _runner = runner ?? const SystemProcessRunner(),
       _startDetached = startDetached ?? _startDetachedProcess,
       _pid = processId ?? pid;

  final InstallKind kind;
  final String home;

  /// L'eseguibile che gira: dopo l'aggiornamento riparte lo stesso percorso.
  final String executable;

  /// La versione che gira: con lei la beta offerta porta le sue novità.
  final String? currentVersion;

  final String pkexecPath;
  final String aptGetPath;

  final HttpClient Function() _http;
  final ProcessRunner _runner;
  final DetachedStarter _startDetached;
  final int _pid;

  /// Dove va davvero una richiesta: sempre a GitHub, salvo nei test, che
  /// rimandano a un server sul loopback.
  final Uri Function(Uri url) _route;

  static Uri _same(Uri url) => url;

  String _dirOf(AppRelease r) => p.join(home, '.brainiac', 'updates', r.tag);

  HttpClient _client() => _http()
    ..userAgent = 'BrainiacPlus'
    ..connectionTimeout = const Duration(seconds: 15);

  /// L'ultima release di [channel]; null se la rete non risponde o la
  /// risposta non è una release di questo repository.
  Future<AppRelease?> latest([UpdateChannel channel = UpdateChannel.stable]) =>
      switch (channel) {
        UpdateChannel.stable => _latestStable(),
        UpdateChannel.beta => _latestBeta(),
      };

  /// Dall'elenco dell'API. Un rifiuto (il limite di richieste) è come essere
  /// offline: mai un ripiego sulla stabile, che farebbe sparire una beta già
  /// proposta.
  Future<AppRelease?> _latestBeta() async {
    try {
      final (_, body) = await _getApi(kReleaseListUrl, kMaxReleaseListBytes);
      if (body == null) return null;
      return newestOfReleaseList(
        utf8.decode(body),
        assetName: kind.assetName,
        since: currentVersion,
      );
    } on Object {
      return null;
    }
  }

  /// Una domanda anonima all'API di GitHub: lo stato e, solo con 200 e sotto
  /// [maxBytes], il corpo.
  Future<(int status, Uint8List? body)> _getApi(Uri url, int maxBytes) async {
    final client = _client();
    try {
      final req = await client
          .getUrl(_route(url))
          .timeout(const Duration(seconds: 20));
      req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      final res = await req.close().timeout(const Duration(seconds: 20));
      if (res.statusCode != HttpStatus.ok) return (res.statusCode, null);
      final body = BytesBuilder(copy: false);
      await for (final chunk in res.timeout(const Duration(seconds: 20))) {
        body.add(chunk);
        if (body.length > maxBytes) return (res.statusCode, null);
      }
      return (res.statusCode, body.takeBytes());
    } finally {
      client.close(force: true);
    }
  }

  /// Cosa ha il main in più della prima di [bases] che il repository
  /// conosce: una copia costruita altrove ha un commit che lì non c'è (404),
  /// e si passa al tag della sua versione. Null se GitHub non risponde o non
  /// ne conosce nessuna.
  Future<MainNews?> mainNews(List<String> bases) async {
    try {
      for (final base in bases) {
        final url = mainCompareUrl(base);
        if (url == null) continue;
        final (status, body) = await _getApi(url, kMaxCompareBytes);
        if (status == HttpStatus.notFound) continue;
        if (body == null) return null;
        // Anche qualche MB: fuori dal thread della finestra.
        return await Isolate.run(
          () => parseMainNews(utf8.decode(body), base: base),
        );
      }
      return null;
    } on Object {
      return null;
    }
  }

  /// Dal rimando di `releases/latest`.
  Future<AppRelease?> _latestStable() async {
    final client = _client();
    try {
      final req = await client
          .openUrl('HEAD', _route(kLatestReleaseUrl))
          .timeout(const Duration(seconds: 20));
      req.followRedirects = false;
      final res = await req.close().timeout(const Duration(seconds: 20));
      await res.drain<void>();
      if (!res.isRedirect) return null;
      return releaseFromLocation(res.headers.value(HttpHeaders.locationHeader));
    } on Object {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// Scarica il pacchetto di [release] per questa installazione.
  /// [onProgress] riceve da 0 a 1 se la dimensione è nota; [isCancelled]
  /// ferma a metà (il file parziale si toglie).
  Future<File> download(
    AppRelease release, {
    void Function(double? progress)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final name = kind.assetName;
    if (name == null) {
      throw const UpdateFailure(
        'Questa installazione non si aggiorna da sola: scarica la versione '
        'nuova dalla pagina della release.',
      );
    }
    final dir = Directory(_dirOf(release));
    await dir.create(recursive: true);
    final target = File(p.join(dir.path, name));
    final part = File('${target.path}.part');
    final client = _client();
    try {
      final req = await client.getUrl(_route(release.asset(name)));
      final res = await req.close();
      if (res.statusCode != HttpStatus.ok) {
        await res.drain<void>();
        throw UpdateFailure(
          'GitHub ha risposto ${res.statusCode} per $name: il pacchetto '
          'della ${release.version} non si trova.',
        );
      }
      final total = res.contentLength > 0 ? res.contentLength : null;
      if (total != null && total > kMaxUpdateBytes) {
        throw const UpdateFailure(
          'Il pacchetto è troppo grande: non lo scarico.',
        );
      }
      final sink = part.openWrite();
      var got = 0;
      try {
        await for (final chunk in res) {
          if (isCancelled?.call() ?? false) {
            throw const UpdateFailure('Scaricamento fermato.', cancelled: true);
          }
          got += chunk.length;
          if (got > kMaxUpdateBytes) {
            throw const UpdateFailure(
              'Il pacchetto è troppo grande: non lo scarico.',
            );
          }
          sink.add(chunk);
          onProgress?.call(total == null ? null : got / total);
        }
      } finally {
        await sink.close();
      }
      if (total != null && got != total) {
        throw const UpdateFailure(
          'Lo scaricamento si è interrotto a metà: riprova.',
        );
      }
      await part.rename(target.path);
      return target;
    } on UpdateFailure {
      if (part.existsSync()) await part.delete();
      rethrow;
    } on Object {
      if (part.existsSync()) await part.delete();
      throw const UpdateFailure(
        'Non riesco a scaricare l\'aggiornamento: controlla la connessione e '
        'riprova.',
      );
    } finally {
      client.close(force: true);
    }
  }

  /// Confronta l'impronta di [file] con quella di `SHA256SUMS` della
  /// stessa release. Un file diverso si butta: mai installato.
  Future<void> verify(AppRelease release, File file) async {
    final name = p.basename(file.path);
    final client = _client();
    String sums;
    try {
      final req = await client.getUrl(_route(release.asset(kSha256SumsAsset)));
      final res = await req.close();
      if (res.statusCode != HttpStatus.ok) {
        await res.drain<void>();
        throw const UpdateFailure(
          'La release non ha il file delle impronte: non installo un '
          'pacchetto che non posso controllare.',
        );
      }
      sums = await res
          .transform(const SystemEncoding().decoder)
          .join()
          .timeout(const Duration(seconds: 30));
    } on UpdateFailure {
      rethrow;
    } on Object {
      throw const UpdateFailure(
        'Non riesco a leggere le impronte della release: riprova.',
      );
    } finally {
      client.close(force: true);
    }
    final expected = parseSha256Sums(sums)[name];
    if (expected == null) {
      throw UpdateFailure(
        'Le impronte della release non nominano $name: non lo installo.',
      );
    }
    final actual = (await sha256.bind(file.openRead()).first).toString();
    if (actual != expected) {
      await file.delete();
      throw const UpdateFailure(
        'Il pacchetto scaricato non corrisponde all\'impronta della release: '
        'l\'ho buttato. Riprova più tardi.',
      );
    }
  }

  /// Installa [file] (già verificato).
  Future<void> install(AppRelease release, File file) async {
    switch (kind) {
      case InstallKind.deb:
        await _installDeb(file);
      case InstallKind.userTarball:
        await _installTarball(release, file);
      case InstallKind
          .androidApk: // Lo installa il sistema: android_update.dart
      case InstallKind.manual:
        throw const UpdateFailure(
          'Questa installazione non si aggiorna da sola.',
        );
    }
    try {
      await Directory(_dirOf(release)).delete(recursive: true);
    } on Object {
      // Resta un file in più in ~/.brainiac/updates: l'app gira lo stesso.
    }
  }

  Future<void> _installDeb(File file) async {
    if (!File(pkexecPath).existsSync()) {
      throw const UpdateFailure(
        'Manca pkexec: senza, l\'app non può chiedere la password per '
        'installare il pacchetto. Installa policykit-1, o aggiorna con '
        '«sudo apt install» dal terminale.',
      );
    }
    final ProcessRunResult r;
    try {
      r = await _runner.run(pkexecPath, [
        aptGetPath,
        'install',
        '-y',
        file.path,
      ], timeout: const Duration(minutes: 15));
    } on TimeoutException {
      throw const UpdateFailure(
        'L\'installazione non ha finito in 15 minuti: riprova.',
      );
    }
    if (r.exitCode == 126 || r.exitCode == 127) {
      throw const UpdateFailure(
        'Password non data: niente è cambiato.',
        cancelled: true,
      );
    }
    if (!r.ok) throw UpdateFailure(_tail('apt non ha installato', r));
  }

  Future<void> _installTarball(AppRelease release, File file) async {
    final unpacked = Directory(p.join(_dirOf(release), 'unpacked'));
    if (unpacked.existsSync()) await unpacked.delete(recursive: true);
    await unpacked.create(recursive: true);
    final tar = [
      '/usr/bin/tar',
      '/bin/tar',
    ].firstWhere((t) => File(t).existsSync(), orElse: () => '');
    if (tar.isEmpty) {
      throw const UpdateFailure('Manca tar: non posso aprire il pacchetto.');
    }
    final x = await _runner.run(tar, [
      '-xzf',
      file.path,
      '-C',
      unpacked.path,
      '--no-same-owner',
    ], timeout: const Duration(minutes: 5));
    if (!x.ok) {
      throw UpdateFailure(_tail('Non riesco ad aprire il pacchetto', x));
    }
    final roots = unpacked
        .listSync(followLinks: false)
        .whereType<Directory>()
        .where((d) => File(p.join(d.path, 'install.sh')).existsSync())
        .toList();
    if (roots.length != 1) {
      throw const UpdateFailure(
        'Il pacchetto non ha la forma attesa (manca install.sh).',
      );
    }
    final script = p.join(roots.single.path, 'install.sh');
    final r = await _runner.run('/bin/bash', [
      script,
    ], timeout: const Duration(minutes: 10));
    if (!r.ok) {
      throw UpdateFailure(_tail('install.sh non è andato a buon fine', r));
    }
  }

  /// Fa ripartire l'app appena questo processo è uscito (al più un minuto
  /// d'attesa), da un processo staccato. Il percorso e il pid passano come
  /// argomenti, mai dentro il testo dello script.
  Future<void> relaunchAfterExit() => _startDetached('/bin/sh', [
    '-c',
    r'i=0; while kill -0 "$1" 2>/dev/null && [ $i -lt 200 ]; do '
        r'sleep 0.3; i=$((i+1)); done; exec "$2"',
    'brainiac-relaunch',
    '$_pid',
    executable,
  ]);
}

/// Le ultime righe dell'output di un comando, dopo [what].
String _tail(String what, ProcessRunResult r) {
  final lines = r.combined
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .toList();
  final last = lines.length <= 3 ? lines : lines.sublist(lines.length - 3);
  return last.isEmpty
      ? '$what (uscita ${r.exitCode}).'
      : '$what (uscita ${r.exitCode}): ${last.join(' · ')}';
}
