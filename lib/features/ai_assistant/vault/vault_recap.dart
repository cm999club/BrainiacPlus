import '../models/run_tone.dart';
import 'vault_ledger.dart';
import 'vault_names.dart';
import 'vault_run_note.dart';
import 'vault_text.dart';

// One recap per local day (F6 spec §4.4, D14). Pure Dart (D20): not the
// app's `summariseDay`, whose window is 24 hours and which is not pure.
//
// A day is local midnight to local midnight: 25 hours on the last Sunday of
// October, 23 on the last of March. Runs count on the day they started, and
// so do their tokens and energy, from the memory: a run that crosses
// midnight is all in its start day, which grows when it ends. From the
// ledger, one per machine, only the chat answers. A recap only grows: the
// plan does not rewrite one whose runs the memory no longer all has.

/// The agents' dashboard on the workstation's Grafana: the app's
/// `grafanaAgentsDashboard`, here as text (a Flutter test keeps the two
/// equal), for the plan's input and the preview tool.
const String defaultGrafanaAgentsDashboard =
    'http://localhost:3001/d/brainiacplus-agents';

/// How many days Prometheus keeps (its default, the workstation's setting):
/// a day's dashboard is empty after.
const int prometheusRetentionDays = 15;

/// The instant [clock] shows as the midnight that starts [year]-[month]-
/// [day]: found by asking the clock its offset, then again at the guess
/// (the offset there may be another, across a change of time).
DateTime localMidnight(WallClock clock, int year, int month, int day) {
  final target = DateTime.utc(year, month, day);
  Duration offsetAt(DateTime instant) {
    final w = clock(instant);
    return DateTime.utc(
      w.year,
      w.month,
      w.day,
      w.hour,
      w.minute,
      w.second,
      w.millisecond,
    ).difference(instant.toUtc());
  }

  var t = target.subtract(offsetAt(target));
  for (var i = 0; i < 3; i++) {
    final next = target.subtract(offsetAt(t));
    if (next == t) break;
    t = next;
  }
  return t;
}

/// One local day with something in it.
class VaultDay {
  const VaultDay({
    required this.day,
    required this.from,
    required this.to,
    this.runs = const [],
    this.chats = const [],
  });

  /// The day: only its year, month and day count.
  final DateTime day;

  /// Its first instant and the first of the next day, in UTC.
  final DateTime from;
  final DateTime to;

  /// The runs that started in it, by start.
  final List<RunFacts> runs;

  /// The chat answers that ended in it.
  final List<LedgerRow> chats;

  /// 24 hours, or 23 or 25 on a change of time.
  Duration get length => to.difference(from);

  /// The manifest's source of its recap.
  String get source => 'recap:${isoDate(day)}';

  /// The ids of its runs, sorted: what the manifest keeps (D14).
  List<String> get runIds => [for (final r in runs) r.info.nodeId]..sort();
}

/// Every local day of [clock] in which a run of [runs] started or a chat
/// answer of [ledger] ended, by day. A run without a start has no day.
List<VaultDay> daysOf(
  Iterable<RunFacts> runs, {
  Iterable<LedgerRow> ledger = const [],
  WallClock wallClock = localWallClock,
}) {
  final runsOf = <DateTime, List<RunFacts>>{};
  final chatsOf = <DateTime, List<LedgerRow>>{};
  DateTime dayOf(DateTime instant) {
    final w = wallClock(instant);
    return DateTime.utc(w.year, w.month, w.day);
  }

  for (final r in runs) {
    final at = r.info.startedAt;
    if (at == null) continue;
    runsOf.putIfAbsent(dayOf(at), () => []).add(r);
  }
  for (final row in ledger) {
    if (!row.isChat) continue;
    chatsOf.putIfAbsent(dayOf(row.at), () => []).add(row);
  }
  final days = {...runsOf.keys, ...chatsOf.keys}.toList()..sort();
  return [
    for (final d in days)
      VaultDay(
        day: d,
        from: localMidnight(wallClock, d.year, d.month, d.day),
        to: localMidnight(wallClock, d.year, d.month, d.day + 1),
        runs: List.unmodifiable(
          (runsOf[d] ?? <RunFacts>[])..sort(
            (a, b) => compareRunsForNaming(
              a.info.startedAt,
              a.info.nodeId,
              b.info.startedAt,
              b.info.nodeId,
            ),
          ),
        ),
        chats: List.unmodifiable(chatsOf[d] ?? const <LedgerRow>[]),
      ),
  ];
}

/// The agents' [dashboard] on [day]: `from` and `to` its two local
/// midnights, in milliseconds since the epoch. Null for a dashboard that is
/// not http(s) (§3.4: no other scheme leaves the vault).
String? grafanaDayLink(String dashboard, VaultDay day) {
  final uri = Uri.tryParse(dashboard);
  if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
    return null;
  }
  final sep = dashboard.contains('?') ? '&' : '?';
  return '$dashboard${sep}from=${day.from.millisecondsSinceEpoch}'
      '&to=${day.to.millisecondsSinceEpoch}';
}

/// The five tones, in the order a recap counts them, with the words of
/// its frontmatter and of its first sentence (one, many). The same words
/// name the columns of the kanban «Per stato» and count a board's runs.
const List<(RunTone, String, String, String)> runToneCounts = [
  (RunTone.passed, 'passate', 'passata', 'passate'),
  (RunTone.attention, 'da_guardare', 'da guardare', 'da guardare'),
  (RunTone.failed, 'fallite', 'fallita', 'fallite'),
  (
    RunTone.external,
    'fermate_da_fuori',
    'fermata da fuori',
    'fermate da fuori',
  ),
  (
    RunTone.unknown,
    'prima_dei_verdetti',
    'prima dei verdetti',
    'prima dei verdetti',
  ),
];

/// The recap of [day] (§4.4). [run] gives the note of a run by its id;
/// [grafana] is the agents' dashboard, for the day's link.
String renderRecapNote(
  VaultDay day, {
  required VaultRef Function(String runId) run,
  String? grafana,
}) {
  final tones = {
    for (final r in day.runs) r.info.nodeId: runToneOfInfo(r.info),
  };
  final counts = {for (final t in RunTone.values) t: 0};
  for (final t in tones.values) {
    counts[t.tone] = counts[t.tone]! + 1;
  }

  // The most frequent reason; on a tie, the one that came first.
  final reasons = <String, int>{};
  for (final r in day.runs) {
    final reason = tones[r.info.nodeId]!.reason;
    if (reason != null) reasons[reason] = (reasons[reason] ?? 0) + 1;
  }
  MapEntry<String, int>? top;
  for (final e in reasons.entries) {
    if (top == null || e.value > top.value) top = e;
  }

  // Tokens and energy from the memory, never twice: a team's container
  // has its parts' (F4 D15), and no energy of its own.
  int? tokensIn;
  int? tokensOut;
  double? energy;
  for (final r in day.runs) {
    if (r.isContainer) continue;
    final info = r.info;
    if (info.promptTokens case final n?) tokensIn = (tokensIn ?? 0) + n;
    if (info.completionTokens case final n?) tokensOut = (tokensOut ?? 0) + n;
    if (info.energyWh case final wh?) energy = (energy ?? 0) + wh;
  }
  if (energy != null) energy = (energy * 10).round() / 10;
  final chatIn = day.chats.fold<int?>(
    null,
    (sum, c) => c.promptTokens == null ? sum : (sum ?? 0) + c.promptTokens!,
  );
  final chatOut = day.chats.fold(0, (sum, c) => sum + c.completionTokens);

  final head = frontmatter({
    'tipo': 'riepilogo',
    'giorno': isoDate(day.day),
    'esecuzioni': day.runs.length,
    for (final (tone, key, _, _) in runToneCounts) key: counts[tone],
    'motivo_principale': top?.key,
    'token_in': tokensIn,
    'token_out': tokensOut,
    'energia_gpu_wh': energy,
    'risposte_chat': day.chats.length,
    'tags': ['brainiac/riepilogo'],
  });

  final first = StringBuffer('**${itLongDate(day.day)}** · ');
  final n = day.runs.length;
  if (n == 0) {
    first.write('nessuna esecuzione.');
  } else {
    final parts = [
      for (final (tone, _, one, many) in runToneCounts)
        if (counts[tone]! > 0)
          '${counts[tone]} ${counts[tone] == 1 ? one : many}',
    ];
    first.write(
      '${n == 1 ? '1 esecuzione' : '$n esecuzioni'}: ${parts.join(', ')}.',
    );
    if (top != null) {
      first.write(
        ' Motivo più frequente: ${mdText(top.key)} '
        '(${top.value == 1 ? '1 volta' : '${top.value} volte'}).',
      );
    }
  }
  final blocks = <String>[first.toString()];

  if (day.runs.isNotEmpty) {
    blocks.add(
      '## Esecuzioni\n${[for (final r in day.runs) '- ${run(r.info.nodeId).link} · ${mdText(tones[r.info.nodeId]!.text)}'].join('\n')}',
    );
  }

  final use = <String>[
    if (tokensIn != null || tokensOut != null)
      '- Token delle esecuzioni: ${[if (tokensIn != null) '${itNumber(tokensIn)} in ingresso', if (tokensOut != null) '${itNumber(tokensOut)} in uscita'].join(', ')}',
    if (energy != null)
      '- Energia GPU nelle finestre delle esecuzioni: ${itNumber(energy)} Wh '
          '(un massimo: comprende altro lavoro della GPU)',
    if (day.chats.isNotEmpty)
      '- Risposte in chat su questa macchina: ${day.chats.length} (token: '
          '${[if (chatIn != null) '${itNumber(chatIn)} in ingresso', '${itNumber(chatOut)} in uscita'].join(', ')})',
  ];
  if (use.isNotEmpty) blocks.add('## Consumi\n${use.join('\n')}');

  if (grafana != null) {
    if (grafanaDayLink(grafana, day) case final link?) {
      final empty = day.day.add(const Duration(days: prometheusRetentionDays));
      blocks.add(
        '[Apri il dashboard degli agenti su Grafana per questo giorno]'
        '($link)\n'
        'Prometheus tiene $prometheusRetentionDays giorni: dal '
        '${itDayLongMonth(empty)} questo dashboard sarà vuoto.',
      );
    }
  }

  return '$head\n${blocks.join('\n\n')}\n';
}
