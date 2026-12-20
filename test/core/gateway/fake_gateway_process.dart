import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Un processo finto per i test del gateway: nessun processo vero, nessuna
/// porta, nessun percorso della macchina.
class FakeGatewayProcess implements Process {
  /// [brokenStdin]: lo stdin è già una pipe rotta (il figlio è morto): ogni
  /// scrittura fallisce in modo asincrono, su `stdin.done`.
  FakeGatewayProcess({bool brokenStdin = false}) : _brokenStdin = brokenStdin {
    _stdinC.stream.listen(
      (chunk) => _buffer += utf8.decode(chunk),
      onDone: () => stdinClosed = true,
    );
  }

  final stdoutC = StreamController<List<int>>();
  final stderrC = StreamController<List<int>>();
  final _stdinC = StreamController<List<int>>();
  final bool _brokenStdin;
  late final IOSink _stdin = IOSink(_brokenStdin ? _BrokenConsumer() : _stdinC);
  final _exit = Completer<int>();
  String _buffer = '';

  /// I segnali ricevuti da [kill].
  final signals = <ProcessSignal>[];
  bool stdinClosed = false;

  /// Le righe JSON scritte dal cuore sullo stdin del gateway.
  List<Map<String, Object?>> get written => [
    for (final l in const LineSplitter().convert(_buffer))
      jsonDecode(l) as Map<String, Object?>,
  ];

  /// Il gateway scrive una riga sul suo stdout (una richiesta verso il cuore).
  void say(Map<String, Object?> message) =>
      stdoutC.add(utf8.encode('${jsonEncode(message)}\n'));

  /// Il gateway scrive una riga di log su stderr.
  void logLine(String line) => stderrC.add(utf8.encode('$line\n'));

  void exit(int code) {
    if (!_exit.isCompleted) _exit.complete(code);
    unawaited(stdoutC.close());
    unawaited(stderrC.close());
  }

  @override
  int get pid => 4242;
  @override
  Future<int> get exitCode => _exit.future;
  @override
  IOSink get stdin => _stdin;
  @override
  Stream<List<int>> get stdout => stdoutC.stream;
  @override
  Stream<List<int>> get stderr => stderrC.stream;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    signals.add(signal);
    if (signal == ProcessSignal.sigkill) exit(137);
    return true;
  }
}

class _BrokenConsumer implements StreamConsumer<List<int>> {
  @override
  Future<void> addStream(Stream<List<int>> stream) =>
      Future.error(const SocketException('Broken pipe'));

  @override
  Future<void> close() => Future.value();
}
