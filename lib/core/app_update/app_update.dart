/// Gli aggiornamenti dell'app: da dove arrivano, chi può applicarli e come
/// si confrontano le versioni. Dart puro (niente rete, niente processi): l'IO
/// sta in `io/app_updater.dart`.
///
/// La fonte è una sola, le release del repository pubblico, con due canali
/// ([UpdateChannel]):
///
/// - **stabile**: l'ultima release che non è una pre-release.
///   `releases/latest` di github.com risponde con un rimando a
///   `releases/tag/<tag>`: leggere quel rimando costa una richiesta anonima e
///   non tocca l'API di GitHub (60 richieste l'ora senza token).
/// - **beta**: le pre-release `vX.Y.Z-beta.N` che il workflow `beta-release`
///   pubblica a ogni merge sul main. Il rimando non le vede, quindi l'elenco
///   si chiede all'API, solo per chi ha scelto questo canale. Una stabile più
///   nuova dell'ultima beta vince.
///
/// I file della release hanno nomi fissi, e `SHA256SUMS` dice l'impronta di
/// ognuno.
library;

import 'dart:convert';

import 'main_news.dart';

/// Il repository pubblico delle release.
const kReleaseRepo = 'cm999club/BrainiacPlus';

/// La pagina che rimanda all'ultima release.
final kLatestReleaseUrl = Uri.parse(
  'https://github.com/$kReleaseRepo/releases/latest',
);

/// L'elenco delle release, pre-release comprese (canale beta). Trenta
/// bastano: il workflow tiene solo le ultime beta.
final kReleaseListUrl = Uri.parse(
  'https://api.github.com/repos/$kReleaseRepo/releases?per_page=30',
);

/// Da dove si prendono gli aggiornamenti: lo sceglie la persona in
/// Impostazioni → Sistema → «AGGIORNAMENTI».
enum UpdateChannel {
  /// Solo le versioni pubblicate a mano.
  stable,

  /// Anche i pacchetti di prova costruiti a ogni novità.
  beta;

  /// Un valore sconosciuto o mancante è [stable].
  static UpdateChannel fromName(String? name) =>
      name == beta.name ? beta : stable;
}

/// Il file delle impronte che ogni release porta.
const kSha256SumsAsset = 'SHA256SUMS';

/// Dove `.deb` mette l'eseguibile (tool/packaging/linux/package.sh).
const kDebExecutable = '/opt/brainiac-plus/brainiac_plus';

/// Dove `install.sh` del `.tar.gz` mette l'app, sotto la home.
const kUserInstallDir = '.local/opt/brainiac_plus';

/// Come è stata installata l'app che gira: dice se e come si aggiorna.
enum InstallKind {
  /// Dal `.deb`, in `/opt/brainiac-plus`: si aggiorna con apt, che chiede
  /// la password del sistema (pkexec).
  deb,

  /// Dal `.tar.gz` con `install.sh`, in `~/.local/opt/brainiac_plus`: si
  /// aggiorna senza password, rifacendo `install.sh` della versione nuova.
  userTarball,

  /// L'APK per i tester ([kAndroidTesterBuild]): scarica l'APK nuovo e lo
  /// passa al sistema, che lo installa solo se ha la stessa firma.
  androidApk,

  /// Costruita dal sorgente, o un sistema dove l'app non sa ancora
  /// aggiornarsi da sola (macOS, Windows): l'aggiornamento si mostra, ma lo
  /// fa la persona (la pagina della release).
  manual;

  /// Si aggiorna dal dialogo, senza che la persona faccia altro.
  bool get selfUpdating => this != manual;

  /// Il file della release che serve; null per [manual].
  String? get assetName => switch (this) {
    deb => 'brainiac-plus_amd64.deb',
    userTarball => 'brainiac-plus-linux-x64.tar.gz',
    androidApk => 'brainiac-plus-android-arm64.apk',
    manual => null,
  };
}

/// L'APK dei tester, quello delle beta su GitHub: è l'unica app Android che si
/// aggiorna da sé. Google Play lo vieta alle app che distribuisce, quindi una
/// build senza questa define (quella per Play) non ha né la pagina né il
/// permesso d'installare. La mette `tool/packaging/android/build_tester_apk.sh`
/// insieme al manifesto dei tester.
const kAndroidTesterBuild = bool.fromEnvironment('BRAINIAC_ANDROID_TESTER');

/// [InstallKind] dall'eseguibile che gira ([executable], il percorso vero)
/// e dalla home della persona. Solo su Linux ([linux]) l'app si aggiorna
/// da sola: i pacchetti per macOS e Windows sono zip da rimettere a mano.
InstallKind installKindOf({
  required String executable,
  required String? home,
  required bool linux,
}) {
  if (!linux) return InstallKind.manual;
  if (executable == kDebExecutable) return InstallKind.deb;
  if (home != null && home.isNotEmpty) {
    final base = home.endsWith('/') ? home : '$home/';
    if (executable == '$base$kUserInstallDir/brainiac_plus') {
      return InstallKind.userTarball;
    }
  }
  return InstallKind.manual;
}

/// Un tag di release accettabile: «v2.2.0», «2.2.0-beta», «v2.2.0-rc.1».
/// Niente altro finisce in un indirizzo.
final _tagShape = RegExp(r'^v?\d+\.\d+\.\d+(?:[-+][0-9A-Za-z.-]+)?$');

/// Una release pubblicata.
class AppRelease {
  const AppRelease(this.tag, {this.changes = const [], this.downloadBytes});

  final String tag;

  /// Cosa porta, una voce per riga, se l'elenco delle release lo dice.
  final List<String> changes;

  /// Quanto pesa il pacchetto di questa installazione, se si sa.
  final int? downloadBytes;

  /// «2.2.0-beta» per «v2.2.0-beta».
  String get version => tag.startsWith('v') ? tag.substring(1) : tag;

  /// La pagina della release, con le note.
  Uri get page =>
      Uri.parse('https://github.com/$kReleaseRepo/releases/tag/$tag');

  /// Un file della release.
  Uri asset(String name) => Uri.parse(
    'https://github.com/$kReleaseRepo/releases/download/$tag/$name',
  );

  @override
  bool operator ==(Object other) => other is AppRelease && other.tag == tag;

  @override
  int get hashCode => tag.hashCode;

  @override
  String toString() => 'AppRelease($tag)';
}

/// La release a cui rimanda `releases/latest` ([location], l'intestazione
/// `Location`, assoluta o relativa). Null se non è un tag di questo
/// repository o non ha la forma di una versione.
AppRelease? releaseFromLocation(String? location) {
  if (location == null || location.isEmpty) return null;
  final uri = Uri.tryParse(location);
  if (uri == null) return null;
  if (uri.hasScheme && (uri.scheme != 'https' || uri.host != 'github.com')) {
    return null;
  }
  final segments = uri.pathSegments;
  final repo = kReleaseRepo.split('/');
  if (segments.length != 5 ||
      segments[0].toLowerCase() != repo[0].toLowerCase() ||
      segments[1].toLowerCase() != repo[1].toLowerCase() ||
      segments[2] != 'releases' ||
      segments[3] != 'tag') {
    return null;
  }
  final tag = segments[4];
  return _tagShape.hasMatch(tag) ? AppRelease(tag) : null;
}

/// I tre numeri di una versione («v2.2.0-beta» → [2, 2, 0]); null se non
/// cominciano così.
List<int>? versionNumbers(String version) {
  final m = RegExp(r'^v?(\d+)\.(\d+)\.(\d+)').firstMatch(version.trim());
  if (m == null) return null;
  return [for (var i = 1; i <= 3; i++) int.parse(m.group(i)!)];
}

/// Il numero di una beta («2.2.1-beta.57» → 57); null se [version] non è una
/// beta del canale. «2.1.0-beta», senza numero, era una release stabile.
int? betaNumber(String version) {
  final m = RegExp(r'^v?\d+\.\d+\.\d+-beta\.(\d+)$').firstMatch(version.trim());
  return m == null ? null : int.tryParse(m.group(1)!);
}

/// True se [candidate] è più nuova di [current]. Contano i tre numeri e, a
/// parità, quello della beta: 2.2.0 < 2.2.1-beta.56 < 2.2.1-beta.57 < 2.2.1.
/// Una release ricostruita con lo stesso numero non è un aggiornamento.
bool isNewerVersion(String candidate, String current) {
  final a = versionNumbers(candidate);
  final b = versionNumbers(current);
  if (a == null || b == null) return false;
  for (var i = 0; i < 3; i++) {
    if (a[i] != b[i]) return a[i] > b[i];
  }
  final betaA = betaNumber(candidate);
  final betaB = betaNumber(current);
  if (betaB == null) return false;
  return betaA == null || betaA > betaB;
}

/// La release più nuova dell'elenco [json] dell'API di GitHub, per il canale
/// beta: le stabili e le pre-release `-beta.N`. Le bozze, le altre
/// pre-release, i tag di forma strana e, se serve un pacchetto
/// ([assetName]), le release che non lo portano con le sue impronte si
/// saltano. Null se non ne resta nessuna; [FormatException] se [json] non è
/// un elenco. Con [since], la versione che gira, la release porta anche le
/// novità di tutte le beta saltate, dalla più nuova.
AppRelease? newestOfReleaseList(
  String json, {
  String? assetName,
  String? since,
}) {
  final list = jsonDecode(json);
  if (list is! List) throw const FormatException('non è un elenco di release');
  AppRelease? best;
  final notes = <(String version, List<String> changes)>[];
  for (final item in list) {
    if (item is! Map || item['draft'] == true) continue;
    final tag = item['tag_name'];
    if (tag is! String || !_tagShape.hasMatch(tag)) continue;
    if (item['prerelease'] == true && betaNumber(tag) == null) continue;
    int? bytes;
    if (assetName != null) {
      final assets = item['assets'];
      final sizes = {
        if (assets is List)
          for (final a in assets)
            if (a is Map) a['name']: a['size'],
      };
      if (!sizes.containsKey(assetName) ||
          !sizes.containsKey(kSha256SumsAsset)) {
        continue;
      }
      if (sizes[assetName] case final int size when size > 0) bytes = size;
    }
    final release = AppRelease(tag, downloadBytes: bytes);
    if (since != null && isNewerVersion(release.version, since)) {
      notes.add((release.version, releaseChanges(item['body'])));
    }
    if (best == null || isNewerVersion(release.version, best.version)) {
      best = release;
    }
  }
  if (best == null || notes.isEmpty) return best;
  notes.sort((a, b) => isNewerVersion(a.$1, b.$1) ? -1 : 1);
  return AppRelease(
    best.tag,
    downloadBytes: best.downloadBytes,
    changes: {for (final n in notes) ...n.$2}.take(kMaxChanges).toList(),
  );
}

/// Quante novità si tengono al più.
const kMaxChanges = 30;

/// Le voci puntate del testo di una release ([body]): il workflow
/// `beta-release` ne scrive una per ogni pull request.
List<String> releaseChanges(Object? body) {
  if (body is! String) return const [];
  return [
    for (final line in body.split('\n').map((l) => l.trim()))
      if (line.startsWith('- ') && line.length > 2)
        line.length > 202 ? '${line.substring(2, 200)}…' : line.substring(2),
  ];
}

/// Le impronte di `SHA256SUMS` (`<64 hex>  <nome>`, anche `*<nome>` della
/// modalità binaria), nome → impronta minuscola. Le righe storte si saltano.
Map<String, String> parseSha256Sums(String text) {
  final out = <String, String>{};
  final line = RegExp(r'^([0-9a-fA-F]{64}) [ *]?(.+)$');
  for (final raw in text.split('\n')) {
    final m = line.firstMatch(raw.trim());
    if (m == null) continue;
    out[m.group(2)!.trim()] = m.group(1)!.toLowerCase();
  }
  return out;
}

/// A che punto è l'aggiornamento.
enum UpdatePhase {
  /// Nessuna versione nuova conosciuta (o non ancora controllato).
  none,

  /// C'è una versione nuova; niente è stato scaricato.
  available,

  /// Scarica il pacchetto ([AppUpdateState.progress]).
  downloading,

  /// Controlla l'impronta del pacchetto.
  verifying,

  /// Installa (per il `.deb` il sistema chiede la password).
  installing,

  /// Installata: l'app si chiude e riparte.
  installed,

  /// Qualcosa è andato storto ([AppUpdateState.error]); si può riprovare.
  failed;

  /// Lavora adesso: il dialogo non si chiude e non esce.
  bool get busy =>
      this == downloading || this == verifying || this == installing;
}

/// Com'è andato l'ultimo controllo, per la riga di stato delle Impostazioni.
enum UpdateCheck {
  /// Non ancora controllato (o il canale è appena cambiato).
  never,

  /// Sta chiedendo a GitHub.
  checking,

  /// GitHub ha risposto.
  done,

  /// Nessuna risposta: resta quello che si sapeva.
  unreachable,
}

/// Cosa l'app sa degli aggiornamenti.
class AppUpdateState {
  const AppUpdateState({
    this.phase = UpdatePhase.none,
    this.release,
    this.kind = InstallKind.manual,
    this.progress,
    this.error,
    this.lastCheck = UpdateCheck.never,
    this.main,
    this.mainUnreachable = false,
  });

  final UpdatePhase phase;

  /// Com'è andato l'ultimo controllo.
  final UpdateCheck lastCheck;

  /// Cosa ha il main in più della release offerta o, senza offerta, della
  /// versione che gira. Null: non si sa.
  final MainNews? main;

  /// L'ultima domanda sul main non ha avuto risposta.
  final bool mainUnreachable;

  /// La release nuova; null con [UpdatePhase.none].
  final AppRelease? release;

  /// Come si aggiorna questa installazione.
  final InstallKind kind;

  /// Da 0 a 1 mentre scarica, se la dimensione è nota.
  final double? progress;

  /// Perché non è andata, in parole per la persona.
  final String? error;

  /// Il dialogo di chiusura ha qualcosa da offrire.
  bool get offered => phase != UpdatePhase.none && release != null;

  AppUpdateState copyWith({
    UpdatePhase? phase,
    AppRelease? release,
    InstallKind? kind,
    double? progress,
    bool clearProgress = false,
    String? error,
    bool clearError = false,
    UpdateCheck? lastCheck,
    MainNews? main,
    bool? mainUnreachable,
  }) => AppUpdateState(
    phase: phase ?? this.phase,
    release: release ?? this.release,
    kind: kind ?? this.kind,
    progress: clearProgress ? null : (progress ?? this.progress),
    error: clearError ? null : (error ?? this.error),
    lastCheck: lastCheck ?? this.lastCheck,
    main: main ?? this.main,
    mainUnreachable: mainUnreachable ?? this.mainUnreachable,
  );
}
