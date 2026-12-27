import '../models/agent_tool_call.dart';

/// What a run has done, step by step, in a few words per tool call: the
/// note that takes the place of the steps a long run drops to fit the
/// context window.
///
/// Before this the dropped steps left one line, «N earlier steps omitted»,
/// and a local model past its budget forgot which files it had written and
/// which commands had already failed, then did them again. Anthropic's
/// «Effective context engineering for AI agents» (2025-09-29) names the
/// remedy: compaction and structured notes that survive the cut. A summary
/// written by the model would cost one more inference on a GPU that runs one
/// at a time, so this note is the harness's own: built from the results,
/// deterministic, free.
///
/// One per run, in memory only: a resumed run starts empty and keeps the
/// old one-line note for what it cannot list.
class RunLedger {
  final _entries = <({int step, ToolResult result})>[];

  /// The files the run has changed so far, in the order first written.
  List<String> get written => [
    ...{
      for (final e in _entries)
        if (!e.result.unchanged)
          for (final path in e.result.writtenPaths)
            if (path.trim().isNotEmpty) path.trim(),
    },
  ];

  /// The last verify of the run, in one line, or null.
  String? get lastVerify {
    for (final e in _entries.reversed) {
      if (e.result.call.tool == ToolType.verify) {
        return e.result.ok
            ? 'passed'
            : 'failed: ${_firstLine(e.result.output)}';
      }
    }
    return null;
  }

  /// Adds the results of step [step] (the runner's iteration count).
  void record(int step, List<ToolResult> results) {
    for (final r in results) {
      _entries.add((step: step, result: r));
    }
  }

  /// The note for every step before [firstKeptStep], in at most [maxChars]
  /// characters, or null when nothing was recorded there.
  ///
  /// Files come first and are never summed away: they are what the model
  /// must read back instead of assuming. Then the commands and checks, the
  /// newest kept when the room runs out, with how many older ones went.
  String? noteBefore(int firstKeptStep, {int maxChars = 1200}) {
    final gone = [
      for (final e in _entries)
        if (e.step < firstKeptStep) e.result,
    ];
    if (gone.isEmpty) return null;

    final written = <String>{};
    final failedWrites = <String>{};
    final read = <String>{};
    final actions = <String>[];
    String? lastVerify;
    for (final r in gone) {
      final call = r.call;
      final path = call.path?.trim();
      switch (call.tool) {
        case ToolType.writeFile:
        case ToolType.editFile:
          if (path == null || path.isEmpty) break;
          if (r.ok && !r.unchanged) {
            written.add(path);
            failedWrites.remove(path);
          } else if (!r.ok) {
            failedWrites.add(path);
          }
        case ToolType.generate:
          written.addAll(r.writtenPaths);
          if (!r.ok) actions.add('generate FAILED');
        case ToolType.images when r.writtenPaths.isNotEmpty:
          written.addAll(r.writtenPaths);
        case ToolType.readFile:
          if (path != null && path.isNotEmpty) read.add(path);
        case ToolType.verify:
          lastVerify = r.ok ? 'passed' : 'failed: ${_firstLine(r.output)}';
        case ToolType.run:
          final cmd = _clip(call.command ?? '', 60);
          actions.add('run `$cmd` ${r.ok ? 'ok' : 'FAILED'}');
        case ToolType.listDir:
        case ToolType.grep:
        case ToolType.codeMap:
        case ToolType.status:
        case ToolType.done:
          break;
        default:
          final name = AgentToolCall.nameOf(call.tool);
          final what = call.mcpTool ?? call.action ?? path ?? '';
          actions.add(
            '$name${what.isEmpty ? '' : ' ${_clip(what, 40)}'} '
            '${r.ok ? 'ok' : 'FAILED'}',
          );
      }
    }

    final head = <String>[
      if (written.isNotEmpty) '- files written: ${written.join(', ')}',
      if (failedWrites.isNotEmpty)
        '- writes that failed: ${failedWrites.join(', ')}',
      if (read.isNotEmpty) '- files read: ${read.join(', ')}',
      if (lastVerify != null) '- last verify: $lastVerify',
    ];
    // Il posto della riga «(N older actions not listed)», se servirà.
    const countLine = 40;
    var room =
        maxChars - countLine - head.fold<int>(0, (n, l) => n + l.length + 1);
    final tail = <String>[];
    var kept = 0;
    for (final a in actions.reversed) {
      final line = '- $a';
      if (line.length + 1 > room) break;
      room -= line.length + 1;
      tail.insert(0, line);
      kept++;
    }
    final skipped = actions.length - kept;
    final lines = [
      ...head,
      if (skipped > 0) '- ($skipped older actions not listed)',
      ...tail,
    ];
    if (lines.isEmpty) return null;
    final body = lines.join('\n');
    // Solo i file possono superare il posto: il testo si taglia, le righe
    // restano righe.
    return body.length <= maxChars
        ? body
        : '${body.substring(0, maxChars - 1)}…';
  }

  static String _firstLine(String s) {
    final line = s.trim().split('\n').first;
    return _clip(line, 100);
  }

  static String _clip(String s, int max) {
    final flat = s.replaceAll('\n', ' ').trim();
    return flat.length <= max ? flat : '${flat.substring(0, max - 1)}…';
  }
}
