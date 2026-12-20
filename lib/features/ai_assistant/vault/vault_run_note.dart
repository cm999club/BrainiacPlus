import '../knowledge/agent_run_info.dart';
import '../knowledge/knowledge_graph.dart';
import '../knowledge/run_touches.dart';
import '../models/run_tone.dart';
import '../models/run_verdict.dart';
import '../services/agent_registry.dart';
import 'vault_names.dart';
import 'vault_opt_ins.dart';
import 'vault_privacy.dart';
import 'vault_text.dart';

// The note of one run (F6 spec §4.1). Pure Dart (D20).
//
// In the frontmatter only what Bases and the graph query: twelve keys at
// most, words as the app shows them (`RunToneInfo`), numbers with a point.
// The rest in the body, numbers the Italian way and days with the month in
// letters. Nothing private by default (D7, §11): a summary only for a run
// that passed, a failed run's error only behind «Testo degli errori», the
// request and the command lines only behind their opt-ins, each in a block
// a later export can take out (§8.4). Every free text is scrubbed, cut and
// neutralised.

/// The opt-ins of the notes (§10, §11): all off by default.
class VaultNoteOptions {
  const VaultNoteOptions({
    this.requests = false,
    this.commands = false,
    this.errors = false,
    this.projectMemory = false,
  });

  /// «Testo delle richieste»: the first 80 characters of the request.
  final bool requests;

  /// «Comandi»: the first line of each command, at most 120.
  final bool commands;

  /// «Testo degli errori»: the first line of a failed or blocked run's
  /// error, at most 200.
  final bool errors;

  /// «Memoria dei progetti»: the text of `.brainiac/memory.md` in the
  /// project's note, at most 4,000 characters; without it, a link.
  final bool projectMemory;

  /// The opt-ins that are off: their blocks leave every intact note of the
  /// app, the archive's too (§8.4).
  Set<VaultOptIn> get withheld => {
    if (!requests) VaultOptIn.requests,
    if (!commands) VaultOptIn.commands,
    if (!errors) VaultOptIn.errors,
    if (!projectMemory) VaultOptIn.projectMemory,
  };
}

/// A note of the vault, as a link to it shows it: its whole path and the
/// text of the link.
class VaultRef {
  const VaultRef(String this.path, this.text);

  /// A note the plan does not write (yet): named, never linked, so no link
  /// of the vault points to a file that is not there.
  const VaultRef.unlinked(this.text) : path = null;

  final String? path;
  final String text;

  /// `[[<path>|<text>]]` ([vaultLink]); for an unlinked note its text, as
  /// Markdown.
  String get link => switch (path) {
    final path? => vaultLink(path, text),
    null => mdText(text),
  };

  /// What a property of the frontmatter holds: the link, or the bare text
  /// — for a note not written, and for one no wikilink can carry: in a
  /// property Obsidian reads only a wikilink as a link, and a Markdown
  /// link there would be text showing a percent-encoded path.
  String get property => switch (path) {
    final path? when wikilinkCarries(path) => link,
    _ => text,
  };
}

/// Where a run's note links to. The plan hands it over from the frozen
/// names (D6): the note never works out a path on its own.
class RunNoteLinks {
  const RunNoteLinks({
    required this.project,
    this.files = const {},
    this.runs = const {},
  });

  /// The note of the run's project, or of the sandbox.
  final VaultRef project;

  /// The note of each file the run wrote or proposed, by [fileSource].
  final Map<String, VaultRef> files;

  /// The note of each run, by its id: for a team's parent and parts.
  final Map<String, String> runs;
}

/// The manifest's source of a file a run touched (§8.1): `file:` and its
/// absolute path, or `rel:` and the path as recorded, for a legacy file
/// whose folder is unknown.
String fileSource(RunTouch touch) => touch.absolutePath != null
    ? 'file:${touch.absolutePath}'
    : 'rel:${touch.recordedPath}';

/// The tone of a run as a word of the frontmatter (`tono`) and of its tag.
const Map<RunTone, String> runToneWords = {
  RunTone.passed: 'passata',
  RunTone.attention: 'attenzione',
  RunTone.failed: 'fallita',
  RunTone.external: 'esterno',
  RunTone.unknown: 'senza-verdetto',
};

/// What the memory knows of one run, gathered once for its note.
class RunFacts {
  const RunFacts({
    required this.info,
    this.planMode = false,
    this.commands = const [],
    this.parent,
    this.parts = const [],
  });

  final AgentRunInfo info;

  /// Recorded in Plan mode: what it «wrote» are proposals (F4 D3).
  final bool planMode;

  /// The commands it ran, whole, in the order they were recorded.
  final List<String> commands;

  /// The team run this run is a part of.
  final AgentRunInfo? parent;

  /// A team's parts, by start.
  final List<AgentRunInfo> parts;

  /// A team's parent: its parts own the files, the tokens and the energy
  /// (F4 D15). Recorded with `subtasks`, or, for the teams of before, with
  /// parts pointing at it.
  bool get isContainer => info.isContainer || parts.isNotEmpty;
}

/// [RunFacts] of every run in [graph], by id, in one pass over its edges:
/// the commands from `ran`, the team from `partOf`.
Map<String, RunFacts> runFactsOf(KnowledgeGraph graph) {
  final nodes = {for (final n in graph.nodesOfType(NodeType.task)) n.id: n};
  final infos = {
    for (final e in nodes.entries) e.key: AgentRunInfo.fromNode(e.value),
  };
  final commands = <String, List<String>>{};
  final parentOf = <String, String>{};
  final partsOf = <String, List<String>>{};
  const commandPrefix = 'command:';
  for (final e in graph.edges) {
    if (!infos.containsKey(e.from)) continue;
    if (e.relation == EdgeRelation.ran && e.to.startsWith(commandPrefix)) {
      commands
          .putIfAbsent(e.from, () => [])
          .add(e.to.substring(commandPrefix.length));
    } else if (e.relation == EdgeRelation.partOf && infos.containsKey(e.to)) {
      parentOf[e.from] = e.to;
      partsOf.putIfAbsent(e.to, () => []).add(e.from);
    }
  }
  return {
    for (final MapEntry(key: id, value: info) in infos.entries)
      id: RunFacts(
        info: info,
        planMode: nodes[id]!.props['planMode'] == 'true',
        commands: List.unmodifiable(commands[id] ?? const <String>[]),
        parent: infos[parentOf[id]],
        parts: List.unmodifiable(
          [for (final part in partsOf[id] ?? const <String>[]) infos[part]!]
            ..sort(
              (a, b) => compareRunsForNaming(
                a.startedAt,
                a.nodeId,
                b.startedAt,
                b.nodeId,
              ),
            ),
        ),
      ),
  };
}

const int _requestMax = 80;
const int _summaryMax = 600;
const int _rationaleMax = 300;

/// The note of [run] (§4.1): its frontmatter and its body, the same bytes
/// for the same inputs. [touches] gives its files and proposals; [links]
/// the notes it links to; [wallClock] the local time its days and hours
/// are shown in.
String renderRunNote(
  RunFacts run, {
  required RunTouches touches,
  required RunNoteLinks links,
  VaultNoteOptions options = const VaultNoteOptions(),
  WallClock wallClock = localWallClock,
  List<String> known = const [],
}) {
  final info = run.info;
  // The project's `.env` rule applies to what the run says.
  final projectPath = info.root ?? info.project;
  final tone = runToneOfInfo(info);
  final container = run.isContainer;
  // A container's files are its parts': its own list is empty (D15).
  final writes = container ? const <RunTouch>[] : touches.ofRun(info.nodeId);
  final proposals = container
      ? const <RunTouch>[]
      : touches.proposedOf(info.nodeId);
  final toneWord = runToneWords[tone.tone]!;

  final startedAt = info.startedAt;
  final ms = info.durationMs;
  final hasDuration = ms != null && ms >= 0;
  final start = startedAt == null ? null : wallClock(startedAt);
  final end = startedAt == null || !hasDuration
      ? null
      : wallClock(startedAt.add(Duration(milliseconds: ms)));

  final head = frontmatter({
    'tipo': 'esecuzione',
    'progetto': links.project.property,
    'inizio': start,
    'fine': end,
    'durata_s': hasDuration ? (ms + 500) ~/ 1000 : null,
    'esito': tone.word,
    'motivo': tone.reason,
    'tono': toneWord,
    'file_scritti': writes.length,
    // A container's tokens are its parts' sum: in the frontmatter they
    // would count twice in a Bases sum. Its energy is never measured.
    'token_out': container ? null : info.completionTokens,
    'energia_gpu_wh': container ? null : info.energyWh,
    'tags': ['brainiac/esecuzione', 'brainiac/tono/$toneWord'],
  });

  String runLink(AgentRunInfo r) {
    final at = r.startedAt;
    final text = at == null ? 'senza data' : itDayMonthTime(wallClock(at));
    final path = links.runs[r.nodeId];
    return path == null ? mdText(text) : vaultLink(path, text);
  }

  String fileLink(RunTouch t) =>
      links.files[fileSource(t)]?.link ?? mdText(t.recordedPath);

  String? agentOf(AgentRunInfo r) {
    final agent = r.agent;
    if (agent == null || agent.isEmpty) return null;
    return 'agente: ${mdText(AgentRegistry.displayName(agent))}';
  }

  final blocks = <String>[];

  // The first line: word, reason, day and hours, project.
  final first = StringBuffer('**${mdText(tone.word)}**');
  if (tone.reason case final reason?) first.write(' · ${mdText(reason)}');
  if (tone.tone == RunTone.unknown) first.write(' (prima dei verdetti)');
  if (start != null) first.write(' · ${_span(start, end)}');
  first.write(' · ${links.project.link}');
  blocks.add(first.toString());

  // Only where an outside cause may have left a file half written.
  if (tone.hint case final hint? when touches.ofRun(info.nodeId).isNotEmpty) {
    blocks.add('> [!warning] ${mdText(_sentence(hint))}');
  }

  final team = [
    if (run.parent case final parent?) 'Parte di ${runLink(parent)}',
    ?agentOf(info),
  ];
  if (team.isNotEmpty) blocks.add(team.join(' · '));

  // The texts behind an opt-in are scrubbed as command lines: a request
  // can quote one (§11: no secret, even behind an opt-in).
  if (options.requests) {
    final request = mdText(
      scrubbedExcerpt(
        info.prompt,
        _requestMax,
        commandShapes: true,
        known: known,
        projectPath: projectPath,
      ),
    );
    if (request.isNotEmpty) {
      blocks.add(
        '%% brainiac:richiesta %%\n'
        '> [!quote] Richiesta\n'
        '> $request\n'
        '%% brainiac:fine %%',
      );
    }
  }

  // The summary of a run that passed; never a failed one's, which is the
  // raw text of an exception (§11), nor one the app copied from a tool or
  // a failed part ([_summaryIsItsOwn]).
  final verdict = info.verdict;
  if (verdict == RunVerdict.passed ||
      verdict == RunVerdict.passedWithConditions) {
    final paragraphs = <String>[];
    final rationale = info.rationale;
    if (rationale != null && _saysMore(rationale, tone)) {
      paragraphs.add(
        mdText(
          scrubbedExcerpt(
            rationale.trim(),
            _rationaleMax,
            known: known,
            projectPath: projectPath,
          ),
        ),
      );
    }
    final summary = info.summary?.trim();
    if (summary != null &&
        summary.isNotEmpty &&
        summary != rationale?.trim() &&
        _summaryIsItsOwn(run)) {
      paragraphs.add(
        mdText(
          scrubbedExcerpt(
            summary,
            _summaryMax,
            known: known,
            projectPath: projectPath,
          ),
        ),
      );
    }
    paragraphs.removeWhere((p) => p.isEmpty);
    if (paragraphs.isNotEmpty) {
      blocks.add('## Riassunto\n${paragraphs.join('\n\n')}');
    }
  }

  if (container) {
    final lines = [
      for (final part in run.parts)
        [
          '- ${runLink(part)}',
          ?agentOf(part),
          mdText(runToneOfInfo(part).text),
        ].join(' · '),
    ];
    final missing = (info.subtasks ?? 0) - run.parts.length;
    if (missing == 1) {
      lines.add('- un\'altra parte non è più in memoria');
    } else if (missing > 1) {
      lines.add('- altre $missing parti non sono più in memoria');
    }
    if (lines.isNotEmpty) blocks.add('## Parti\n${lines.join('\n')}');
  }

  if (writes.isNotEmpty) {
    blocks.add(
      '## File scritti\n${[for (final t in writes) '- ${fileLink(t)}'].join('\n')}',
    );
  }
  if (proposals.isNotEmpty) {
    blocks.add(
      '## File proposti (modalità Piano)\n'
      '${[for (final t in proposals) '- ${fileLink(t)}'].join('\n')}',
    );
  }

  if (run.commands.isNotEmpty) {
    final n = run.commands.length;
    final programs = [
      for (final c in commandPrograms(run.commands))
        c.count > 1 ? '`${c.program}` ×${c.count}' : '`${c.program}`',
    ].join(', ');
    final section = StringBuffer(
      '## Comandi\n- ${_count(n, 'comando', 'comandi')}: $programs',
    );
    if (options.commands) {
      final lines = [
        for (final c in run.commands)
          if (mdText(
                commandFirstLine(c, known: known, projectPath: projectPath),
              )
              case final line when line.isNotEmpty)
            '- $line',
      ];
      if (lines.isNotEmpty) {
        section.write(
          '\n%% brainiac:comandi %%\n${lines.join('\n')}\n%% brainiac:fine %%',
        );
      }
    }
    blocks.add(section.toString());
  }

  // A failed or blocked run's error: its rationale, or a summary that is
  // the same text. Only its first line, only behind the opt-in.
  final failedOrBlocked =
      verdict == RunVerdict.failed ||
      verdict == RunVerdict.blocked ||
      (verdict == null && info.outcome == 'failed');
  if (options.errors && failedOrBlocked) {
    final text = (info.rationale?.trim().isNotEmpty ?? false)
        ? info.rationale!
        : (info.summary ?? '');
    final line = mdText(
      errorFirstLine(text, known: known, projectPath: projectPath),
    );
    if (line.isNotEmpty) {
      blocks.add(
        '%% brainiac:errore %%\n## Errore\n$line\n%% brainiac:fine %%',
      );
    }
  }

  blocks.add('## Numeri\n${_numbers(run).join('\n')}');

  return '$head\n${blocks.join('\n\n')}\n';
}

/// Whether the summary of a run that passed, with or without conditions,
/// is its own account of the work, the only summary a note shows (D7). The
/// verdict alone does not say so: two summaries of runs «passata con
/// riserva» are text the app copied.
/// - A team's summary is made of its parts' lines, and a failed part's line
///   is `ERRORE: <the exception>`: only when every part finished are those
///   lines the parts' own summaries. A team that ended `done` or answered
///   says so (the orchestrator reaches them only then); any other stop code
///   does not — a team that changed nothing is `noOp` whether a part failed
///   or not — and then its parts must: every one of them still in memory,
///   and each [_finished].
/// - After two stuck segments the autopilot's question is the summary
///   (`noProgress`), and it quotes the red verify's first message: the
///   output of a tool, never in a note (§11).
bool _summaryIsItsOwn(RunFacts run) {
  final code = run.info.stopCode;
  if (code == StopCode.noProgress) return false;
  if (!run.isContainer) return true;
  if (code == StopCode.done || code == StopCode.answered) return true;
  final subtasks = run.info.subtasks;
  return subtasks != null &&
      run.parts.length == subtasks &&
      run.parts.every(_finished);
}

/// Whether a team's part finished with a summary of its own: completed,
/// passed with or without conditions, not stopped to ask.
bool _finished(AgentRunInfo part) =>
    part.outcome == 'completed' &&
    (part.verdict == RunVerdict.passed ||
        part.verdict == RunVerdict.passedWithConditions) &&
    part.stopCode != StopCode.noProgress;

/// `11 ott 2026, 18:12–18:31`; across midnight `11 ott 2026, 23:50 – 12 ott
/// 2026, 00:20`; without an end, or within one minute, only the start.
String _span(DateTime start, DateTime? end) {
  final from = '${itDayMonthYear(start)}, ${itTime(start)}';
  if (end == null) return from;
  final sameDay =
      end.year == start.year &&
      end.month == start.month &&
      end.day == start.day;
  if (!sameDay) return '$from – ${itDayMonthYear(end)}, ${itTime(end)}';
  return itTime(end) == itTime(start) ? from : '$from–${itTime(end)}';
}

/// [text] as a sentence: a capital first, a full stop last.
String _sentence(String text) {
  final t = text.trim();
  if (t.isEmpty) return t;
  final capital = '${t[0].toUpperCase()}${t.substring(1)}';
  return capital.endsWith('.') ? capital : '$capital.';
}

String _count(int n, String one, String many) => n == 1 ? '1 $one' : '$n $many';

/// The lines of «## Numeri»: who ran it and how, how long, the tokens, the
/// energy of the GPU in its window.
List<String> _numbers(RunFacts run) {
  final info = run.info;
  final container = run.isContainer;
  final who = ['Esecuzione ${mdText(runIdText(info.nodeId))}'];
  // A run recorded before RunMeta has neither a mode nor a source.
  if (info.source != null || run.planMode) {
    who.add(run.planMode ? 'piano' : 'agente');
  }
  switch (info.source) {
    case 'inline':
      who.add('dalla chat');
    case 'background':
      who.add('in background');
  }
  final lines = ['- ${who.join(' · ')}'];

  final how = <String>[];
  final ms = info.durationMs;
  if (ms != null && ms >= 0) how.add(itDuration(Duration(milliseconds: ms)));
  if (info.steps case final steps?) {
    final failed = info.failedSteps ?? 0;
    how.add(
      failed > 0
          ? '${_count(steps, 'passo', 'passi')} '
                '(${_count(failed, 'fallito', 'falliti')})'
          : _count(steps, 'passo', 'passi'),
    );
  }
  if (info.iterations case final iterations?) {
    how.add(_count(iterations, 'iterazione', 'iterazioni'));
  }
  if (run.commands.isNotEmpty) {
    how.add(_count(run.commands.length, 'comando', 'comandi'));
  }
  if (how.isNotEmpty) lines.add('- ${how.join(' · ')}');

  final tokensIn = info.promptTokens;
  final tokensOut = info.completionTokens;
  if (tokensIn != null || tokensOut != null) {
    final parts = [
      if (tokensIn != null) '${itNumber(tokensIn)} in ingresso',
      if (tokensOut != null) '${itNumber(tokensOut)} in uscita',
    ];
    lines.add(
      '- ${container ? 'Token delle parti' : 'Token'}: ${parts.join(', ')}',
    );
  }

  if (info.energyWh case final wh? when !container) {
    lines.add(
      '- Energia GPU nella finestra: ${itNumber(wh)} Wh (un massimo: '
      'comprende altro lavoro della GPU)',
    );
  }
  return lines;
}

/// Whether [rationale] says more than the tone's word and reason (often it
/// is the reason itself): the run detail's rule.
bool _saysMore(String rationale, RunToneInfo tone) {
  String plain(String s) {
    final t = s.trim().toLowerCase();
    return t.endsWith('.') ? t.substring(0, t.length - 1) : t;
  }

  if (rationale.trim().isEmpty) return false;
  final r = plain(rationale);
  return r != plain(tone.word) &&
      (tone.reason == null || r != plain(tone.reason!));
}
