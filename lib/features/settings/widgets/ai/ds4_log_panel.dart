import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/services/ds4_log_errors.dart';
import '../../../../core/services/local_ai_presets.dart';
import '../../../../core/services/log_file_tail.dart';
import '../../../../core/services/server_log_digest.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/colors.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../providers/ds4_providers.dart';
import '../../providers/engine_controller.dart';
import '../../providers/engines_live_provider.dart';
import '../../providers/model_params_provider.dart';
import '../settings_card.dart';
import '../settings_input.dart';
import '../settings_refresh_button.dart';
import '../settings_text.dart';
import '../settings_warning.dart';
import '../status_pill.dart';
import 'engine_deck/engine_state.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// How much a server log line deserves attention.
enum LogLineLevel { normal, warning, error }

final _errorWords = RegExp(
  r'\b(error|errore|fatal|panic|failed|failure|out of memory|oom|abort(ed)?|'
  r'segfault|exception|cannot|could not)\b',
  caseSensitive: false,
);
final _warnWords = RegExp(
  r'\b(warn(ing)?|avviso|deprecated|retry(ing)?|timeout|slow|fallback)\b',
  caseSensitive: false,
);

/// Classifies one log line. Pure, so the colouring is tested without a
/// server: an out-of-memory in a wall of grey text is the line you need.
///
/// Il pannello e la card «Binario ds4» leggono la stessa `tailLog()`: devono
/// chiamare errore le stesse righe. Prima il pannello aveva solo parole sue,
/// e due card una sopra l'altra dicevano «Nessun problema» ed «Errori nel
/// log» insieme (un «refusing» rosso solo nella card, un client andato via
/// rosso solo nel pannello).
LogLineLevel classifyLogLine(String line) {
  final lower = line.toLowerCase();
  if (ds4LogNoise.any(lower.contains)) return LogLineLevel.normal;
  if (_errorWords.hasMatch(line) || ds4ErrorMarkers.any(lower.contains)) {
    return LogLineLevel.error;
  }
  if (_warnWords.hasMatch(line)) return LogLineLevel.warning;
  return LogLineLevel.normal;
}

/// Which lines of the tail the panel shows.
enum LogView {
  /// Everything but llama-server's progress ticks: one every three seconds
  /// while it writes, they buried every other line.
  events,

  /// Every line, ticks included.
  all,

  /// Errors and warnings only.
  problems,
}

/// Always-on terminal panel for the local model server (DS4 or Qwen).
///
/// Tails `ds4ctl log` (or [readLog]) next to the controls. Above the tail,
/// what it says in words: generating now and how fast, how the last answer
/// went, since when DS4 listens. Errors and warnings are coloured, and a
/// pill counts them. «Eventi» hides llama-server's progress ticks, «Tutto»
/// shows them, «Problemi» only errors and warnings. The badge says whether
/// the server of [engine] is actually up, and the view only follows new
/// lines while you are at the bottom.
class Ds4LogPanel extends ConsumerStatefulWidget {
  /// Injectable for tests: how often the tail is re-read.
  final Duration refreshEvery;

  /// Where the tail comes from. Default: DS4 (`ds4ctl log`); the Qwen
  /// engine passes `qwenctl log` through the same panel.
  final Future<String> Function(WidgetRef ref)? readLog;

  /// The card's title: whose log it is. It said «Log del server locale»
  /// for both engines.
  final String? title;

  /// The log file, offered for copying. Default: DS4's, when [readLog] is
  /// not given; another server passes its own, or none.
  final String? logFilePath;

  /// Reads the log file directly. Injectable for tests; the default reads
  /// the last 512 KB, hours of history where the scripts give 30 lines,
  /// and only a file that exists (checked synchronously, so a widget test
  /// with a made-up path never waits on real disk I/O).
  final Future<({String text, DateTime modified})?> Function(String path)?
  readFile;

  /// Whose server the badge speaks of, as the engines' probe sees it. Not
  /// the engine in use: the log page shows the engine it was opened on.
  final LocalAiBackend engine;

  /// The state pill, when it is not an engine's: it replaces the pill of
  /// [engine], and then [engine] is never read.
  final Widget Function(WidgetRef ref)? statePill;

  /// What a line of the log means, under «Cosa vuol dire»: by default the
  /// chat engines' words ([ServerLogDigest.explain]: llama-server and DS4,
  /// their script, «Ferma …», «Togli … da Ollama»). Another server passes
  /// its own, or [noHints].
  final String? Function(String line) explain;

  const Ds4LogPanel({
    super.key,
    this.refreshEvery = const Duration(seconds: 3),
    this.readLog,
    this.title,
    this.logFilePath,
    this.readFile,
    this.engine = LocalAiBackend.ds4,
    this.statePill,
    this.explain = ServerLogDigest.explain,
  });

  /// No line explained: for a server whose log the chat engines' words
  /// would misread (ComfyUI, review ORD-5).
  static String? noHints(String line) => null;

  /// At most this many lines in the view: the file tail can hold thousands,
  /// and the digest above already reads all of them.
  static const shownLines = 400;

  @override
  ConsumerState<Ds4LogPanel> createState() => _Ds4LogPanelState();
}

class _Ds4LogPanelState extends ConsumerState<Ds4LogPanel> {
  String? _log;

  /// When the file was last written, when read from the file: it dates the
  /// requests in the digest.
  DateTime? _modified;
  final _search = TextEditingController();
  bool _loading = true;
  LogView _view = LogView.events;
  bool _following = true;
  bool _copied = false;
  Timer? _timer;

  /// A read of the log still running: the next tick, or «Rileggi adesso»,
  /// skips (review control-4). ComfyUI's log is a `docker logs` each time,
  /// killed only after 20 s: with Docker slow, a read every 3 s piled them
  /// up.
  bool _reading = false;
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (!_scroll.hasClients) return;
      final pos = _scroll.position;
      _following = pos.pixels >= pos.maxScrollExtent - 24;
    });
    _load();
    _timer = Timer.periodic(widget.refreshEvery, (_) => _load(silent: true));
  }

  @override
  void dispose() {
    _timer?.cancel();
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  /// Reads the log once; nothing while a read still runs: one at a time.
  Future<void> _load({bool silent = false}) async {
    if (_reading) return;
    _reading = true;
    try {
      await _read(silent: silent);
    } finally {
      _reading = false;
    }
  }

  Future<void> _read({required bool silent}) async {
    if (!silent) setState(() => _loading = true);
    // The file first: hours of history. The script (30 lines) only when
    // the file is not there.
    final path = _path;
    final reader = widget.readFile;
    final file = path == null
        ? null
        : reader != null
        ? await reader(path)
        : File(path).existsSync()
        ? await LogFileTail.read(path)
        : null;
    final read = widget.readLog;
    final log =
        file?.text ??
        (read != null
            ? await read(ref)
            : await ref.read(ds4ControlServiceProvider).tailLog());
    if (!mounted) return;
    final changed = log != _log;
    setState(() {
      _log = log;
      _modified = file?.modified;
      _loading = false;
    });
    if (changed && _following) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.jumpTo(_scroll.position.maxScrollExtent);
        }
      });
    }
  }

  /// Copia dove sta il file del log di DS4.
  ///
  /// Prima lo faceva solo il foglio «Registro» della scheda in alto, un
  /// secondo visore dello stesso log e tutto in inglese: il percorso era
  /// l'unica cosa che aveva in più, ora sta qui.
  String? get _path =>
      widget.logFilePath ??
      (widget.readLog == null
          ? ref.read(ds4ControlServiceProvider).logFilePath
          : null);

  Future<void> _copyPath() async {
    final messenger = ScaffoldMessenger.of(context);
    final copied = context.l10n.lpPathCopied;
    await Clipboard.setData(ClipboardData(text: _path ?? ''));
    messenger.showSnackBar(SnackBar(content: Text(copied)));
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _log ?? ''));
    if (!mounted) return;
    setState(() => _copied = true);
    await Future<void>.delayed(const Duration(seconds: 2));
    if (mounted) setState(() => _copied = false);
  }

  @override
  Widget build(BuildContext context) {
    final pill = widget.statePill;
    final bool? up = pill != null
        ? null
        : ref.watch(
            enginesLiveProvider.select(
              (live) => live.valueOrNull?.isUp(widget.engine),
            ),
          );
    final activity = pill != null
        ? null
        : ref.watch(
            engineControllerProvider.select((s) => s.activityOf(widget.engine)),
          );
    final text = (_log ?? '').trimRight();
    final lines = text.isEmpty ? const <String>[] : text.split('\n');
    final problems = [
      for (final l in lines)
        if (classifyLogLine(l) != LogLineLevel.normal) l,
    ];
    final ticks = lines.where(ServerLogDigest.isProgress).length;
    final query = _search.text.trim().toLowerCase();
    final filtered = [
      for (final l in switch (_view) {
        LogView.problems => problems,
        LogView.all => lines,
        LogView.events => [
          for (final l in lines)
            if (!ServerLogDigest.isProgress(l)) l,
        ],
      })
        if (query.isEmpty || l.toLowerCase().contains(query)) l,
    ];
    final shown = filtered.length > Ds4LogPanel.shownLines
        ? filtered.sublist(filtered.length - Ds4LogPanel.shownLines)
        : filtered;
    final digest = ServerLogDigest.parse(text, lastWrite: _modified);
    // The totals the profiles stop a reply at, as they are now: a request of
    // exactly one of them was cut there.
    final caps = ref.watch(replyCapsProvider);
    // Cosa vogliono dire le righe che si sa spiegare, una volta ciascuna.
    final hints = <String>{
      for (final l in lines) ?widget.explain(l),
    }.take(3).toList();

    // La superficie delle impostazioni, come le altre card della scheda.
    // Era un GlassCard con un Padding suo: un altro vetro, e il titolo a 14
    // dove le altre card hanno 15.
    return SettingsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                AppIcons.terminal,
                size: AppIcons.smallSize,
                color: Colors.white.withValues(alpha: 0.8),
              ),
              const SizedBox(width: 10),
              // Titolo e stato prendono tutto lo spazio prima delle icone.
              // Prima il titolo divideva il vuoto a metà con uno Spacer:
              // si troncava anche con la riga mezza vuota, e con la terza
              // icona (il percorso del log) nelle finestre strette spariva.
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        widget.title ?? context.l10n.lpDs4Title,
                        overflow: TextOverflow.ellipsis,
                        style: SettingsText.cardTitle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    // What the engine is doing now, not a decorative
                    // «live»: the words of the engine cards, from the same
                    // sources — the controller first (DS4 closes its port
                    // as soon as it stops and opens it once the model is
                    // loaded: «Riavvio…» all the while, not «Spento»), then
                    // the probe. Off is grey, not red: for an engine
                    // started on demand it is a normal state, not a fault.
                    pill != null
                        ? pill(ref)
                        : engineStatePill(
                            engineStateOf(
                              widget.engine,
                              up: up,
                              activity: activity,
                            ),
                            context.l10n,
                          ),
                    // Era un FilterChip «Nessun problema» che sembrava un
                    // pulsante spento: i problemi sono uno stato, e hanno la
                    // pillola. Senza problemi lo dice «Problemi (0)», spento,
                    // qui sotto: la riga resta al titolo.
                    if (problems.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      StatusPill(
                        label: problems.length == 1
                            ? '1 problema'
                            : '${problems.length} problemi',
                        tone: StatusTone.warning,
                      ),
                    ],
                  ],
                ),
              ),
              IconButton(
                onPressed: _log == null ? null : _copy,
                tooltip: _copied
                    ? context.l10n.commonCopied
                    : context.l10n.lpCopyLog,
                icon: Icon(
                  _copied ? AppIcons.check : AppIcons.copy,
                  size: 16,
                  color: _copied ? HudTheme.ok : Colors.white70,
                ),
              ),
              // Il percorso ha senso solo per DS4: l'altro motore passa
              // il proprio log da [readLog] e ha un file diverso. Una
              // cartella e non un'altra icona di copia: quella accanto
              // copia già il testo del log.
              if (_path != null)
                IconButton(
                  onPressed: _copyPath,
                  tooltip: context.l10n.lpCopyPath,
                  icon: Icon(AppIcons.folder, size: 16, color: Colors.white70),
                ),
              // L'icona di aggiornamento di tutte le impostazioni: era un
              // IconButton suo, da 48 px e quasi bianco.
              SettingsRefreshButton(
                onPressed: _loading ? null : () => _load(),
                tooltip: context.l10n.lpReloadNow,
              ),
            ],
          ),
          if (!digest.isEmpty) ...[
            const SizedBox(height: 10),
            _Digest(digest: digest),
          ],
          if (digest.requests.isNotEmpty) ...[
            const SizedBox(height: 8),
            _Requests(requests: digest.requests, caps: caps),
          ],
          if (hints.isNotEmpty) ...[
            const SizedBox(height: 8),
            _Hints(hints: hints),
          ],
          const SizedBox(height: 10),
          SegmentedButton<LogView>(
            segments: [
              ButtonSegment(
                value: LogView.events,
                label: Text(context.l10n.lpEvents),
                tooltip: ticks == 0
                    ? context.l10n.lpAllButProgress
                    : context.l10n.lpWithoutTicks(ticks),
              ),
              ButtonSegment(
                value: LogView.all,
                label: Text(context.l10n.lpAll),
              ),
              ButtonSegment(
                value: LogView.problems,
                label: Text(context.l10n.lpProblems(problems.length)),
                enabled: problems.isNotEmpty,
              ),
            ],
            selected: {_view},
            showSelectedIcon: false,
            onSelectionChanged: (v) => setState(() => _view = v.first),
            style: SegmentedButton.styleFrom(
              foregroundColor: Colors.white70,
              selectedForegroundColor: Colors.white,
              selectedBackgroundColor: AppColors.brandCoral.withValues(
                alpha: 0.3,
              ),
              // «Problemi (0)», spento, prendeva il colore spento del tema:
              // nel chiaro un nero al 38 % sul vetro viola, a 1,4:1. Il
              // bianco al 38 %, come lo dipinge il tema scuro.
              disabledForegroundColor: Colors.white38,
              visualDensity: VisualDensity.compact,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
          if (lines.isNotEmpty) ...[
            const SizedBox(height: 8),
            SizedBox(
              height: 38,
              child: TextField(
                controller: _search,
                onChanged: (_) => setState(() {}),
                style: settingsInputText,
                decoration: settingsInputDecoration(
                  hint: context.l10n.lpSearch,
                  prefixIcon: Icon(
                    AppIcons.search,
                    size: 16,
                    color: Colors.white70,
                  ),
                ).copyWith(isDense: true),
              ),
            ),
            if (query.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  filtered.isEmpty
                      ? context.l10n.lpNoLineHas(_search.text.trim())
                      : context.l10n.lpLinesWith(
                          _search.text.trim(),
                          filtered.length,
                        ),
                  style: SettingsText.detail,
                ),
              ),
          ],
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            // Vuoto, un riquadro nero da 260 px diceva una riga sola.
            height: lines.isEmpty ? null : 260,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(12),
            ),
            child: _loading && _log == null
                ? const Center(
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : lines.isEmpty
                ? Text(context.l10n.lpEmpty, style: SettingsText.helper)
                : Scrollbar(
                    controller: _scroll,
                    child: SingleChildScrollView(
                      controller: _scroll,
                      child: SelectableText.rich(
                        TextSpan(
                          children: [
                            for (final line in shown)
                              TextSpan(
                                text: '$line\n',
                                style: TextStyle(
                                  color: switch (classifyLogLine(line)) {
                                    LogLineLevel.error => HudTheme.danger,
                                    LogLineLevel.warning => HudTheme.amber,
                                    LogLineLevel.normal => Colors.white70,
                                  },
                                ),
                              ),
                          ],
                        ),
                        style: const TextStyle(
                          fontSize: 12,
                          fontFamily: 'monospace',
                          height: 1.4,
                        ),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// What the tail says, in words, above it.
class _Digest extends StatelessWidget {
  final ServerLogDigest digest;

  const _Digest({required this.digest});

  @override
  Widget build(BuildContext context) {
    final rows = <(IconData, String, bool)>[
      if (digest.generating != null) (AppIcons.zap, digest.generating!, true),
      if (digest.lastAnswer != null)
        (AppIcons.checkCircle, digest.lastAnswer!, false),
      if (digest.state != null) (AppIcons.power, digest.state!, false),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (icon, text, active) in rows)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(
                    icon,
                    size: 14,
                    color: active
                        ? HudTheme.ok
                        : Colors.white.withValues(alpha: 0.6),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    text,
                    style: TextStyle(
                      color: active
                          ? Colors.white
                          : Colors.white.withValues(alpha: 0.8),
                      fontSize: 12.5,
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// The last finished requests, newest first, and how many hit the cap.
class _Requests extends StatelessWidget {
  final List<LogRequest> requests;

  /// The totals the profiles stop a reply at: what «al tetto» means.
  final Set<int> caps;

  const _Requests({required this.requests, required this.caps});

  static String _time(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:'
      '${t.minute.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final capped = requests.where((r) => r.hitCap(caps)).toList();
    // One total names it; two or more are the caps of different profiles.
    final cappedAt = {for (final r in capped) r.generated};
    final cappedText = capped.isEmpty
        ? ''
        : '${context.l10n.lpAtCap(capped.length)}'
              '${cappedAt.length == 1 ? context.l10n.lpOfTokens(ServerLogDigest.grouped(cappedAt.single)) : ''}';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${context.l10n.lpInLog(requests.length)}$cappedText',
            style: SettingsText.fieldLabel,
          ),
          const SizedBox(height: 6),
          for (final r in requests.take(5))
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Text(
                '${r.at == null ? '' : '${_time(r.at!)} · '}${r.summary(caps)}',
                style: TextStyle(
                  color: r.hitCap(caps)
                      ? HudTheme.amber
                      : Colors.white.withValues(alpha: 0.85),
                  fontSize: 12,
                  height: 1.3,
                ),
              ),
            ),
          if (capped.isNotEmpty)
            Text(
              context.l10n.lpAtCapNote(context.l10n.spModelParams),
              style: SettingsText.detail.copyWith(height: 1.35),
            ),
        ],
      ),
    );
  }
}

/// What the lines that can be explained mean, and what to do.
class _Hints extends StatelessWidget {
  final List<String> hints;

  const _Hints({required this.hints});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(context.l10n.lpWhatItMeans, style: SettingsText.fieldLabel),
        const SizedBox(height: 4),
        for (final h in hints)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: SettingsWarning(h),
          ),
      ],
    );
  }
}
