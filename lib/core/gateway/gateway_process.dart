/// Il processo figlio `brainiac-gateway`: avvio, controllo e arresto (Dart
/// puro, `dart:io` ammesso, nessun import di Flutter).
///
/// Il gateway non è un servizio di sistema: è figlio dell'app. `Process.start`
/// normale (non `detached`), così quando l'app finisce il suo stdin si chiude
/// e il gateway esce da solo. Qui sta la politica di ciclo di vita; il
/// cablaggio con le impostazioni è in
/// `features/connections/gateway/gateway_providers.dart`. Design:
/// `docs/superpowers/specs/2026-11-22-go-gateway-design.md`, «Ciclo di vita».
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'gateway_rpc_channel.dart';

/// La porta loopback del gateway.
const kGatewayPort = 9466;

/// Attese fra i riavvii dopo un crash, in secondi.
const kGatewayRestartWaits = [1, 2, 4, 8, 16];

/// Riavvii consentiti dentro [kGatewayCrashWindow]: al crash successivo (il
/// sesto) il gateway si arrende.
const kGatewayMaxRestarts = 5;

/// La finestra in cui si contano i crash.
const kGatewayCrashWindow = Duration(minutes: 10);

/// Oltre questa dimensione il file di log si svuota prima di scrivere.
const kGatewayLogMaxBytes = 1 << 20;

const _exitProtocol = 3;
const _exitPortBusy = 4;

/// Avvia il gateway. Iniettabile: i test restituiscono un processo finto.
typedef GatewayStarter =
    Future<Process> Function(String exe, List<String> args);

/// Dove sta il binario: `BRAINIAC_GATEWAY_BIN` se c'è, altrimenti
/// `libexec/brainiac-gateway` accanto alla cartella dell'eseguibile.
String gatewayBinaryPath({
  required String resolvedExecutable,
  Map<String, String> env = const {},
}) {
  final override = env['BRAINIAC_GATEWAY_BIN'];
  if (override != null && override.isNotEmpty) return override;
  final slash = resolvedExecutable.lastIndexOf('/');
  final dir = slash < 0 ? '.' : resolvedExecutable.substring(0, slash);
  return '$dir/libexec/brainiac-gateway';
}

/// Dove si trova il gateway adesso.
sealed class GatewayState {
  const GatewayState();
}

/// Fermo (mai avviato, o fermato di proposito).
class GatewayStopped extends GatewayState {
  const GatewayStopped();
}

/// Il processo si sta avviando.
class GatewayStarting extends GatewayState {
  const GatewayStarting();
}

/// Il processo c'è e il canale è collegato.
class GatewayRunning extends GatewayState {
  const GatewayRunning();
}

/// Il processo è morto; riparte fra poco ([attempt] è il numero del crash
/// nella finestra).
class GatewayCrashed extends GatewayState {
  const GatewayCrashed(this.reason, this.attempt);
  final String reason;
  final int attempt;
}

/// Non riparte più da solo; [reason] è la frase per la persona o, per un
/// guasto, il testo grezzo (che la card non mostra: sta nel log).
/// [canRetry] è falso quando riprovare non può servire (un'altra versione).
class GatewayGivenUp extends GatewayState {
  const GatewayGivenUp(this.reason, {this.canRetry = true});
  final String reason;
  final bool canRetry;
}

/// Il binario non c'è in [path].
class GatewayMissing extends GatewayState {
  const GatewayMissing(this.path);
  final String path;
}

/// La porta [kGatewayPort] è occupata; [ours] dice se a tenerla è un
/// gateway nostro (un orfano di un'esecuzione precedente): `/health` ha la
/// nostra forma **e** chi ascolta è il nostro uid. [foreignUid] è l'uid di
/// un altro utente del computer che la tiene, quando si è visto.
class GatewayPortBusy extends GatewayState {
  const GatewayPortBusy(this.ours, {this.foreignUid});
  final bool ours;
  final int? foreignUid;
}

/// Il gateway figlio, con la sua politica di riavvio.
class GatewayProcess {
  GatewayProcess({
    required GatewayStarter start,
    required String binaryPath,
    required void Function(GatewayRpcChannel) attach,
    required File log,
    DateTime Function()? clock,
    Future<bool> Function()? healthIsOurs,
    Future<int?> Function()? listenerUid,
    int? Function()? ownUid,
  }) : _start = start,
       _binaryPath = binaryPath,
       _attach = attach,
       _log = log,
       _clock = clock ?? DateTime.now,
       _healthIsOurs = healthIsOurs ?? gatewayHealthIsOurs,
       _listenerUid = listenerUid ?? (() => loopbackListenerUid(kGatewayPort)),
       _ownUid = ownUid ?? currentUid;

  final GatewayStarter _start;
  final String _binaryPath;
  final void Function(GatewayRpcChannel) _attach;
  final File _log;
  final DateTime Function() _clock;
  final Future<bool> Function() _healthIsOurs;
  final Future<int?> Function() _listenerUid;
  final int? Function() _ownUid;

  final _controller = StreamController<GatewayState>.broadcast();
  GatewayState _state = const GatewayStopped();
  Process? _process;
  GatewayRpcChannel? _channel;
  final _subs = <StreamSubscription<Object?>>[];
  final _crashes = <DateTime>[];
  Timer? _restartTimer;
  bool _stopping = false;
  bool _disposed = false;
  Future<void>? _launching;
  Future<void>? _stopFuture;
  String _lastStderr = '';
  Future<void> _stderrDone = Future.value();
  Completer<void>? _stderrDoneCompleter;

  /// Ogni cambio di stato (non l'iniziale).
  Stream<GatewayState> get states => _controller.stream;

  GatewayState get state => _state;

  /// Il canale del processo che gira adesso, se c'è.
  GatewayRpcChannel? get channel => _channel;

  void _set(GatewayState s) {
    _state = s;
    if (!_controller.isClosed) _controller.add(s);
  }

  /// Avvia il gateway se non gira già (né sta per ripartire). Dopo una resa
  /// o una porta occupata è anche il «riprova» della persona.
  Future<void> ensureRunning() {
    if (_disposed) return Future.value();
    // Uno `stop()` in corso: lo stato è ancora «acceso» ma il processo sta
    // per uscire. Si aspetta la fine e poi si riparte.
    final stopping = _stopFuture;
    if (stopping != null) return stopping.then((_) => ensureRunning());
    switch (_state) {
      case GatewayStarting() || GatewayRunning() || GatewayCrashed():
        return _launching ?? Future.value();
      case GatewayStopped() ||
          GatewayGivenUp() ||
          GatewayMissing() ||
          GatewayPortBusy():
        break;
    }
    // Un «riprova» ricomincia da capo: la tabella dei riavvii (1·2·4·8·16 s,
    // resa al sesto crash in 10 minuti) non porta i crash di prima.
    _crashes.clear();
    _stopping = false;
    return _launch();
  }

  Future<void> _launch() {
    final running = _launching;
    if (running != null) return running;
    final f = _doLaunch().whenComplete(() => _launching = null);
    _launching = f;
    return f;
  }

  Future<void> _doLaunch() async {
    _restartTimer?.cancel();
    _restartTimer = null;
    if (!File(_binaryPath).existsSync()) {
      _set(GatewayMissing(_binaryPath));
      return;
    }
    _set(const GatewayStarting());
    final Process p;
    try {
      p = await _start(_binaryPath, ['--port', '$kGatewayPort']);
    } on Object catch (e) {
      final reason = 'Non riesco ad avviare il gateway: $e';
      _writeLog('[app] $reason');
      _set(GatewayGivenUp(reason));
      return;
    }
    if (_disposed || _stopping) {
      p.kill(ProcessSignal.sigkill);
      return;
    }
    _process = p;
    _lastStderr = '';
    // Gli errori di scrittura dopo la morte del figlio arrivano qui: non
    // devono diventare errori non gestiti dell'app.
    unawaited(p.stdin.done.then<void>((_) {}, onError: (Object _) {}));
    final channel = GatewayRpcChannel(p.stdout, p.stdin);
    _channel = channel;
    final errDone = Completer<void>();
    _stderrDoneCompleter = errDone;
    _stderrDone = errDone.future;
    _subs.add(
      p.stderr
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
            _logLine,
            onError: (Object _) {},
            onDone: () {
              if (!errDone.isCompleted) errDone.complete();
            },
          ),
    );
    _attach(channel);
    unawaited(p.exitCode.then((code) => _onExit(p, code)));
  }

  void _cancelSubs() {
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    _subs.clear();
    // Una lettura cancellata non finirà mai: chi aspetta lo stderr non
    // aspetta più.
    final d = _stderrDoneCompleter;
    if (d != null && !d.isCompleted) d.complete();
  }

  void _logLine(String line) {
    if (line.trim().isNotEmpty) _lastStderr = line.trim();
    _writeLog(line);
  }

  void _writeLog(String line) {
    try {
      final dir = _log.parent;
      if (!dir.existsSync()) dir.createSync(recursive: true);
      if (_log.existsSync() && _log.lengthSync() > kGatewayLogMaxBytes) {
        _log.writeAsStringSync('');
      }
      _log.writeAsStringSync('$line\n', mode: FileMode.append);
    } on Object {
      // Un log che non si scrive non ferma il gateway.
    }
  }

  /// Il cuore ha risposto a `hello`: da qui il gateway è «acceso». Prima è
  /// [GatewayStarting], così un gateway che esce con 3 o 4 non appare mai
  /// acceso.
  void markHello() {
    if (_state is GatewayStarting && _process != null) {
      _set(const GatewayRunning());
    }
  }

  Future<void> _onExit(Process p, int code) async {
    if (!identical(p, _process)) return;
    // exitCode può arrivare prima delle ultime righe di stderr: si
    // scaricano (al massimo 500 ms) prima di leggerle per il motivo.
    try {
      await _stderrDone.timeout(const Duration(milliseconds: 500));
    } on Object {
      // Chiuso senza finire di leggere: si va avanti con quel che c'è.
    }
    if (!identical(p, _process)) return;
    final channel = _channel;
    _process = null;
    _channel = null;
    _cancelSubs();
    if (channel != null) unawaited(channel.close());
    if (_stopping || _disposed) {
      if (!_disposed) _set(const GatewayStopped());
      return;
    }
    switch (code) {
      case _exitPortBusy:
        // «Nostro» vuole due prove: la forma di /health (la imita chiunque)
        // e l'uid di chi ascolta, uguale al nostro. Un uid che non si legge
        // non è mai nostro: nel dubbio non si chiude niente e non ci si fida.
        bool health;
        try {
          health = await _healthIsOurs();
        } on Object {
          health = false;
        }
        int? listener;
        int? mine;
        try {
          listener = await _listenerUid();
          mine = _ownUid();
        } on Object {
          listener = null;
          mine = null;
        }
        if (_disposed || _stopping) return;
        final known = listener != null && mine != null;
        final ours = health && known && listener == mine;
        final foreign = known && listener != mine ? listener : null;
        _set(GatewayPortBusy(ours, foreignUid: foreign));
        return;
      case _exitProtocol:
        _set(
          const GatewayGivenUp(
            'Il gateway non è della stessa versione dell\'app',
            canRetry: false,
          ),
        );
        return;
    }
    _onCrash(code);
  }

  void _onCrash(int code) {
    final now = _clock();
    _crashes
      ..add(now)
      ..removeWhere((t) => now.difference(t) > kGatewayCrashWindow);
    final detail = _lastStderr.isEmpty ? '' : ': $_lastStderr';
    final reason = 'Il gateway è uscito (codice $code)$detail';
    _writeLog('[app] $reason');
    if (_crashes.length > kGatewayMaxRestarts) {
      _set(
        GatewayGivenUp(
          '$reason. Troppi crash in ${kGatewayCrashWindow.inMinutes} minuti: '
          'non lo riavvio più.',
        ),
      );
      return;
    }
    final attempt = _crashes.length;
    _set(GatewayCrashed(reason, attempt));
    _restartTimer = Timer(
      Duration(seconds: kGatewayRestartWaits[attempt - 1]),
      () {
        _restartTimer = null;
        if (_disposed || _stopping) return;
        unawaited(_launch());
      },
    );
  }

  /// Ferma il gateway: `shutdown` (5 s), poi l'uscita (7 s se ha risposto,
  /// 2 s se no), poi SIGKILL.
  Future<void> stop() {
    final running = _stopFuture;
    if (running != null) return running;
    final f = _doStop().whenComplete(() => _stopFuture = null);
    _stopFuture = f;
    return f;
  }

  Future<void> _doStop() async {
    _stopping = true;
    _restartTimer?.cancel();
    _restartTimer = null;
    await _launching;
    final p = _process;
    final channel = _channel;
    if (p == null) {
      if (!_disposed) _set(const GatewayStopped());
      return;
    }
    // Con la risposta a `shutdown` il gateway sta chiudendo con calma: 7 s
    // (spec §6.6). Senza risposta restano i 2 s di prima (7 s in tutto).
    var exitWait = const Duration(seconds: 2);
    if (channel != null) {
      try {
        await channel.call('shutdown').timeout(const Duration(seconds: 5));
        exitWait = const Duration(seconds: 7);
      } on Object {
        // Senza risposta si passa all'attesa dell'uscita e, se serve, al kill.
      }
    }
    try {
      await p.exitCode.timeout(exitWait);
    } on TimeoutException {
      p.kill(ProcessSignal.sigkill);
      try {
        await p.exitCode.timeout(const Duration(seconds: 2));
      } on Object {
        // Ucciso: più di così non si può.
      }
    }
    // _onExit può essere già passato; se no, lo stato lo dice questa chiamata.
    if (identical(p, _process)) {
      _process = null;
      _channel = null;
      _cancelSubs();
      if (channel != null) unawaited(channel.close());
    }
    if (!_disposed) _set(const GatewayStopped());
  }

  /// Chiude il flusso degli stati e fa uscire il figlio (quando l'app o il
  /// provider finiscono). Non aspetta.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _restartTimer?.cancel();
    final p = _process;
    if (p != null) p.kill(ProcessSignal.sigterm);
    _process = null;
    final channel = _channel;
    _channel = null;
    if (channel != null) unawaited(channel.close());
    _cancelSubs();
    unawaited(_controller.close());
  }
}

/// Vero se su `127.0.0.1:9466` risponde un gateway nostro: `/health` con
/// `gateway` e `protocol` uguale a [kGatewayProtocol]. Un secondo di tempo.
Future<bool> gatewayHealthIsOurs() async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 1)
    ..findProxy = (_) => 'DIRECT';
  try {
    final req = await client
        .getUrl(Uri.parse('http://127.0.0.1:$kGatewayPort/health'))
        .timeout(const Duration(seconds: 1));
    final res = await req.close().timeout(const Duration(seconds: 1));
    final body = await res
        .transform(utf8.decoder)
        .join()
        .timeout(const Duration(seconds: 1));
    final json = jsonDecode(body);
    return json is Map &&
        json['gateway'] is String &&
        json['protocol'] == kGatewayProtocol;
  } on Object {
    return false;
  } finally {
    client.close(force: true);
  }
}

/// L'uid di chi ascolta su `127.0.0.1:[port]`, letto dalla riga LISTEN
/// (stato `0A`) di [procNetTcp]; null se nessuno ascolta o la tabella non
/// si legge. Colonne di `/proc/net/tcp`: 1 indirizzo locale, 3 stato, 7 uid.
Future<int?> loopbackListenerUid(
  int port, {
  String procNetTcp = '/proc/net/tcp',
}) async {
  final String table;
  try {
    table = await File(procNetTcp).readAsString();
  } on Object {
    return null;
  }
  final local =
      '0100007F:${port.toRadixString(16).toUpperCase().padLeft(4, '0')}';
  for (final line in const LineSplitter().convert(table).skip(1)) {
    final f = line.trim().split(RegExp(r'\s+'));
    if (f.length > 7 && f[1] == local && f[3] == '0A') {
      return int.tryParse(f[7]);
    }
  }
  return null;
}

/// Il nostro uid, dalla riga `Uid:` di [procStatus]; null se non si legge.
int? currentUid({String procStatus = '/proc/self/status'}) {
  try {
    for (final line in File(procStatus).readAsLinesSync()) {
      if (line.startsWith('Uid:')) {
        return int.tryParse(
          line.substring(4).trim().split(RegExp(r'\s+')).first,
        );
      }
    }
  } on Object {
    // Nessun /proc: l'uid resta ignoto e la porta non è mai «nostra».
  }
  return null;
}

/// Chiude un gateway nostro rimasto in ascolto su `127.0.0.1:9466` (un
/// orfano di un'esecuzione precedente). Trova il socket in
/// `<procRoot>/net/tcp`, risale al pid dai link `<procRoot>/<pid>/fd/*` e
/// manda SIGTERM solo se `<procRoot>/<pid>/exe` finisce in
/// `/brainiac-gateway`: un altro programma sulla porta non si tocca. Aspetta
/// fino a 2 s; vero se alla fine la porta è libera.
///
/// [kill] e [isPortFree] sono iniettabili per i test.
Future<bool> closeOrphanGateway({
  String procRoot = '/proc',
  bool Function(int pid, ProcessSignal signal)? kill,
  Future<bool> Function()? isPortFree,
}) async {
  final free = isPortFree ?? _loopbackPortIsFree;
  final killer = kill ?? Process.killPid;
  final pid = _pidListeningOnGatewayPort(procRoot);
  if (pid == null) return free();
  if (!_exeIsGateway(procRoot, pid)) return free();
  killer(pid, ProcessSignal.sigterm);
  for (var i = 0; i < 20; i++) {
    if (await free()) return true;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  return free();
}

Future<bool> _loopbackPortIsFree() async {
  try {
    final s = await ServerSocket.bind(
      InternetAddress.loopbackIPv4,
      kGatewayPort,
    );
    await s.close();
    return true;
  } on Object {
    return false;
  }
}

// 127.0.0.1:[kGatewayPort] come lo scrive /proc/net/tcp: l'indirizzo in
// little endian, la porta in esadecimale a quattro cifre (9466 = 24FA).
final _gatewayLocalAddress =
    '0100007F:${kGatewayPort.toRadixString(16).toUpperCase().padLeft(4, '0')}';

int? _pidListeningOnGatewayPort(String procRoot) {
  final String table;
  try {
    table = File('$procRoot/net/tcp').readAsStringSync();
  } on Object {
    return null;
  }
  String? inode;
  for (final line in const LineSplitter().convert(table).skip(1)) {
    final f = line.trim().split(RegExp(r'\s+'));
    // f[1] indirizzo locale, f[3] stato (0A = LISTEN), f[9] inode.
    if (f.length > 9 && f[1] == _gatewayLocalAddress && f[3] == '0A') {
      inode = f[9];
      break;
    }
  }
  if (inode == null || inode == '0') return null;
  final target = 'socket:[$inode]';
  try {
    for (final e in Directory(procRoot).listSync(followLinks: false)) {
      final pid = int.tryParse(
        e.uri.pathSegments.where((s) => s.isNotEmpty).last,
      );
      if (pid == null || e is! Directory) continue;
      try {
        for (final fd in Directory(
          '${e.path}/fd',
        ).listSync(followLinks: false)) {
          if (fd is Link && fd.targetSync() == target) return pid;
        }
      } on Object {
        continue; // un processo altrui: fd illeggibile
      }
    }
  } on Object {
    return null;
  }
  return null;
}

bool _exeIsGateway(String procRoot, int pid) {
  try {
    var exe = Link('$procRoot/$pid/exe').targetSync();
    // Un binario sostituito (aggiornamento) è «... (deleted)».
    if (exe.endsWith(' (deleted)')) {
      exe = exe.substring(0, exe.length - ' (deleted)'.length);
    }
    return exe.endsWith('/brainiac-gateway');
  } on Object {
    return false;
  }
}
