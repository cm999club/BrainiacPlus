import '../../features/settings/settings_paths.dart';

/// What a local model server's log says, in one or two Italian lines.
///
/// The Qwen log is mostly llama-server progress ticks — one every three
/// seconds while it writes — and the line that matters (how the last
/// answer went) scrolled away under them. This reads the tail the panel
/// already has and says: is it generating now and how fast, how the last
/// answer went, and for DS4 since when it listens.
class ServerLogDigest {
  /// «Sta generando: …», when the last line about a request is progress.
  final String? generating;

  /// «Ultima risposta: …», from llama-server's timing summary.
  final String? lastAnswer;

  /// ds4-server's own state: listening since, or stopped at.
  final String? state;

  /// Finished requests, newest first.
  final List<LogRequest> requests;

  const ServerLogDigest({
    this.generating,
    this.lastAnswer,
    this.state,
    this.requests = const [],
  });

  bool get isEmpty =>
      generating == null &&
      lastAnswer == null &&
      state == null &&
      requests.isEmpty;

  /// Whether a reply of [generated] tokens was cut at one of [caps]: the
  /// total of any profile's call (`replyTotals`). An answer exactly that
  /// long was cut there, usually a reasoning loop. The caps come from the
  /// profiles as they are now, so a log read after the user raised a length
  /// still names the totals the requests were really asked with.
  static bool hitCap(int generated, Set<int> caps) => caps.contains(generated);

  static final _progress = RegExp(
    r'n_gen\s*=\s*(\d+),\s*tg\s*=\s*([\d.]+)\s*t/s,\s*tg_3s\s*=\s*([\d.]+)',
  );
  static final _reading = RegExp(
    r'prompt processing, n_tokens\s*=\s*(\d+), progress\s*=\s*([\d.]+).*?'
    r'([\d.]+) tokens per second',
  );
  static final _promptEval = RegExp(
    r'prompt eval time\s*=\s*([\d.]+)\s*ms\s*/\s*(\d+)\s*tokens',
  );
  static final _release = RegExp(r'stop processing: n_tokens\s*=\s*(\d+)');
  static final _task = RegExp(r'\| task (\d+) \|');
  static final _stamp = RegExp(r'^(\d+)\.(\d+)\.(\d+)\.(\d+) ');
  static final _eval = RegExp(
    r'(?<!prompt )eval time\s*=\s*([\d.]+)\s*ms\s*/\s*(\d+)\s*tokens.*?'
    r'([\d.]+)\s*tokens per second',
  );
  static final _draft = RegExp(r'draft acceptance\s*=\s*([\d.]+)');
  static final _ds4Stamp = RegExp(r'^(\d{2})(\d{2}) (\d{2}):(\d{2}):\d{2} ');
  static final _listening = RegExp(r'listening on (\S+)');

  /// A llama-server progress tick (writing or reading the prompt): the
  /// panel hides them unless asked.
  static bool isProgress(String line) =>
      _progress.hasMatch(line) || _reading.hasMatch(line);

  /// llama-server's stamp — minutes.seconds.ms.µs since it started — in
  /// seconds; null on any other line.
  static double? _seconds(String line) {
    final m = _stamp.firstMatch(line);
    if (m == null) return null;
    return int.parse(m[1]!) * 60 +
        int.parse(m[2]!) +
        int.parse(m[3]!) / 1000 +
        int.parse(m[4]!) / 1e6;
  }

  /// [lastWrite] is when the file was last written: llama-server stamps
  /// lines with its uptime, and the last line was written then, so each
  /// request can be dated back from it.
  static ServerLogDigest parse(String log, {DateTime? lastWrite}) {
    final lines = log.split('\n');
    int lastProgress = -1, lastEval = -1;
    for (var i = 0; i < lines.length; i++) {
      if (isProgress(lines[i])) lastProgress = i;
      if (_eval.hasMatch(lines[i])) lastEval = i;
    }

    String? generating;
    if (lastProgress > lastEval) {
      final line = lines[lastProgress];
      final w = _progress.firstMatch(line);
      if (w != null) {
        generating =
            'Sta generando: ${_thousands(int.parse(w[1]!))} token finora, '
            'ora ${_rate(double.parse(w[3]!))} tok/s';
      } else {
        final r = _reading.firstMatch(line)!;
        final done = int.parse(r[1]!);
        final share = double.parse(r[2]!);
        final total = share > 0 ? (done / share).round() : done;
        generating =
            'Sta leggendo il prompt: ${(share * 100).round()}% di '
            '${_thousands(total)} token, ${_rate(double.parse(r[3]!))} tok/s';
      }
    }

    String? lastAnswer;
    if (lastEval >= 0) {
      final m = _eval.firstMatch(lines[lastEval])!;
      final ms = double.parse(m[1]!);
      final tokens = int.parse(m[2]!);
      final tps = double.parse(m[3]!);
      final parts = [
        'Ultima risposta: ${_thousands(tokens)} token in ${_duration(ms)}',
        '${_rate(tps)} tok/s',
      ];
      // The acceptance line follows the timing summary of the same request.
      for (var i = lastEval + 1; i < lines.length && i <= lastEval + 4; i++) {
        final d = _draft.firstMatch(lines[i]);
        if (d != null) {
          parts.add('bozza accettata ${(double.parse(d[1]!) * 100).round()}%');
          break;
        }
      }
      lastAnswer = parts.join(' · ');
    }

    String? state;
    for (final line in lines.reversed) {
      final stamp = _ds4Stamp.firstMatch(line);
      if (stamp == null || !line.contains('ds4-server')) continue;
      final day = '${stamp[2]}/${stamp[1]}';
      final time = '${stamp[3]}:${stamp[4]}';
      if (line.contains('shutdown requested')) {
        state = 'Fermato il $day alle $time';
        break;
      }
      final listen = _listening.firstMatch(line);
      if (listen != null) {
        state = 'In ascolto su ${listen[1]} dal $day alle $time';
        break;
      }
    }

    return ServerLogDigest(
      generating: generating,
      lastAnswer: lastAnswer,
      state: state,
      requests: _requests(lines, lastWrite),
    );
  }

  /// Every finished request in the tail, newest first: a task id with its
  /// generation summary.
  static List<LogRequest> _requests(List<String> lines, DateTime? lastWrite) {
    double? lastStamp;
    for (final l in lines.reversed) {
      lastStamp = _seconds(l);
      if (lastStamp != null) break;
    }
    final byTask = <int, _Partial>{};
    final order = <int>[];
    for (final line in lines) {
      final t = _task.firstMatch(line);
      if (t == null) continue;
      final id = int.parse(t[1]!);
      final p = byTask.putIfAbsent(id, () {
        order.add(id);
        return _Partial();
      });
      final pe = _promptEval.firstMatch(line);
      if (pe != null) {
        p.promptTokens = int.parse(pe[2]!);
        continue;
      }
      final ev = _eval.firstMatch(line);
      if (ev != null) {
        p.evalMs = double.parse(ev[1]!);
        p.generated = int.parse(ev[2]!);
        p.tps = double.parse(ev[3]!);
        continue;
      }
      final d = _draft.firstMatch(line);
      if (d != null) {
        p.acceptance = double.parse(d[1]!);
        continue;
      }
      final r = _release.firstMatch(line);
      if (r != null) {
        p.contextTokens = int.parse(r[1]!);
        p.endStamp = _seconds(line);
      }
    }
    final out = <LogRequest>[];
    for (final id in order.reversed) {
      final p = byTask[id]!;
      if (p.generated == null) continue;
      DateTime? at;
      if (lastWrite != null && lastStamp != null && p.endStamp != null) {
        at = lastWrite.subtract(
          Duration(milliseconds: ((lastStamp - p.endStamp!) * 1000).round()),
        );
      }
      out.add(
        LogRequest(
          task: id,
          generated: p.generated!,
          evalMs: p.evalMs!,
          tokensPerSecond: p.tps!,
          promptTokens: p.promptTokens,
          contextTokens: p.contextTokens,
          draftAcceptance: p.acceptance,
          at: at,
        ),
      );
    }
    return out;
  }

  /// What a problem line means, in Italian, with what to do; null for a
  /// line with nothing known to say.
  static String? explain(String line) {
    final l = line.toLowerCase();
    if (l.contains('out of memory') ||
        l.contains('outofmemory') ||
        l.contains('failed to allocate') ||
        l.contains('arena alloc failed')) {
      // Il registro ha una pagina sua, che si apre anche da Sistema: le card
      // dei motori non sono «qui sopra», e «scheda» ora è una scheda delle
      // impostazioni. Il posto per nome, e i pulsanti che liberano la GPU.
      return 'La GPU ha finito la memoria: un altro motore o un modello di '
          'Ollama la occupa. Liberala in $kSettingsEngine, dalla card del '
          'motore che la tiene («Ferma …» o «Togli … da Ollama»).';
    }
    if (l.contains('exceeds cache size limit')) {
      return 'La cache dei prompt di llama-server è piena: questo prompt non '
          'viene tenuto, e una richiesta simile lo rileggerà da capo, più '
          'lenta. Non è un guasto.';
    }
    if (l.contains('address already in use')) {
      return 'La porta è già occupata: lo stesso server è già acceso, o un '
          'altro programma la tiene.';
    }
    if (l.contains('failed to load model') ||
        l.contains('error loading model') ||
        l.contains('no such file')) {
      return 'Il file del modello non si apre: controlla il percorso nello '
          'script del server.';
    }
    if (l.contains('truncated = 1') ||
        (l.contains('context') &&
            (l.contains('exceed') || l.contains('too long')))) {
      return 'La richiesta non stava nel contesto del modello ed è stata '
          'tagliata: la chat la riprova accorciata.';
    }
    return null;
  }

  /// «16.384»: a count with the Italian thousands separator.
  static String grouped(int n) => _thousands(n);

  static String _thousands(int n) {
    final s = n.toString();
    final out = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) out.write('.');
      out.write(s[i]);
    }
    return out.toString();
  }

  /// «44,6» below 50 keeps a decimal where it tells something; «53» and
  /// «1.169» above.
  static String _rate(double r) => r >= 50 || r == r.roundToDouble()
      ? _thousands(r.round())
      : r.toStringAsFixed(1).replaceAll('.', ',');

  static String _duration(double ms) {
    final s = ms / 1000;
    if (s < 60) return '${s.toStringAsFixed(1).replaceAll('.', ',')} s';
    final whole = s.round();
    return '${whole ~/ 60} min ${whole % 60} s';
  }
}

class _Partial {
  int? promptTokens, generated, contextTokens;
  double? evalMs, tps, acceptance, endStamp;
}

/// One finished llama-server request.
class LogRequest {
  final int task;
  final int generated;
  final double evalMs;
  final double tokensPerSecond;
  final int? promptTokens;

  /// How much of the context the conversation filled when it ended.
  final int? contextTokens;
  final double? draftAcceptance;

  /// When it ended, when the file's last write time was known.
  final DateTime? at;

  const LogRequest({
    required this.task,
    required this.generated,
    required this.evalMs,
    required this.tokensPerSecond,
    this.promptTokens,
    this.contextTokens,
    this.draftAcceptance,
    this.at,
  });

  /// Cut at one of the profiles' totals ([caps]): usually a reasoning that
  /// did not end.
  bool hitCap(Set<int> caps) => ServerLogDigest.hitCap(generated, caps);

  /// «16.384 token in 6 min 8 s · 44,6 tok/s · prompt 4 token · contesto
  /// 30.223 · al tetto».
  String summary(Set<int> caps) => [
    '${ServerLogDigest._thousands(generated)} token in '
        '${ServerLogDigest._duration(evalMs)}',
    '${ServerLogDigest._rate(tokensPerSecond)} tok/s',
    if (promptTokens != null)
      'prompt ${ServerLogDigest._thousands(promptTokens!)} token',
    if (contextTokens != null)
      'contesto ${ServerLogDigest._thousands(contextTokens!)}',
    if (hitCap(caps)) 'al tetto',
  ].join(' · ');
}
