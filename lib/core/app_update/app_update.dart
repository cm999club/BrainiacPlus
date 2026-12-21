/// Gli aggiornamenti dell'app: da dove arrivano, chi può applicarli e come
/// si confrontano le versioni. Dart puro (niente rete, niente processi): l'IO
/// sta in `io/app_updater.dart`.
///
/// La fonte è una sola: l'ultima release (non pre-release) del repository
/// pubblico. `releases/latest` di github.com risponde con un rimando a
/// `releases/tag/<tag>`: leggere quel rimando costa una richiesta anonima e
/// non tocca l'API di GitHub (60 richieste l'ora senza token). I file della
/// release hanno nomi fissi, e `SHA256SUMS` dice l'impronta di ognuno.
library;

/// Il repository pubblico delle release.
const kReleaseRepo = 'cm999club/BrainiacPlus';

/// La pagina che rimanda all'ultima release.
final kLatestReleaseUrl = Uri.parse(
  'https://github.com/$kReleaseRepo/releases/latest',
);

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
    manual => null,
  };
}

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
  const AppRelease(this.tag);

  final String tag;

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

/// True se [candidate] è più nuova di [current]. Contano solo i tre numeri:
/// una release ricostruita con lo stesso numero non è un aggiornamento.
bool isNewerVersion(String candidate, String current) {
  final a = versionNumbers(candidate);
  final b = versionNumbers(current);
  if (a == null || b == null) return false;
  for (var i = 0; i < 3; i++) {
    if (a[i] != b[i]) return a[i] > b[i];
  }
  return false;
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

/// Cosa l'app sa degli aggiornamenti.
class AppUpdateState {
  const AppUpdateState({
    this.phase = UpdatePhase.none,
    this.release,
    this.kind = InstallKind.manual,
    this.progress,
    this.error,
  });

  final UpdatePhase phase;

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
  }) => AppUpdateState(
    phase: phase ?? this.phase,
    release: release ?? this.release,
    kind: kind ?? this.kind,
    progress: clearProgress ? null : (progress ?? this.progress),
    error: clearError ? null : (error ?? this.error),
  );
}
