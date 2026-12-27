import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/services/local_ai_presets.dart';
import '../../../core/services/model_brand.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../../core/widgets/model_logo.dart';
import '../../../core/window/page_title.dart';
import '../../dashboard/widgets/hud/hud_contrast.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../../settings/widgets/ai/engine_mark.dart';
import '../phone_messages.dart';
import '../phone_session_client.dart';
import '../projects/phone_link_banner.dart';
import '../projects/phone_retry_state.dart';
import '../projects/phone_session_providers.dart';
import '../widgets/phone_glass_section.dart';
import 'phone_models_state.dart';

/// Ogni quanto si rilegge `models.get`: più spesso mentre qualcosa si muove
/// (uno scaricamento, un motore che si accende). Null: mai da solo (test).
final phoneModelsPollProvider = Provider<Duration? Function(bool moving)>(
  (_) =>
      (moving) => Duration(seconds: moving ? 2 : 5),
);

/// Apre «Modelli».
void openPhoneModels(BuildContext context) => Navigator.of(
  context,
).push(MaterialPageRoute<void>(builder: (_) => const PhoneModelsScreen()));

/// La sezione «Modelli»: i motori AI del computer e i modelli di Ollama, con
/// le azioni della scheda Motore. Lavora il computer; qui si guarda e si
/// chiede. È la gemella di `ModelsView.swift` dell'iPhone.
class PhoneModelsScreen extends ConsumerStatefulWidget {
  const PhoneModelsScreen({super.key});

  @override
  ConsumerState<PhoneModelsScreen> createState() => _PhoneModelsScreenState();
}

class _PhoneModelsScreenState extends ConsumerState<PhoneModelsScreen>
    with WidgetsBindingObserver {
  final _wanted = TextEditingController();
  PhoneModelsState? _state;
  String? _error;
  Timer? _next;
  bool _reading = false;
  bool _asking = false;

  /// L'ultimo esito già visto: quello di prima di aprire la pagina non è una
  /// risposta a quello che si è chiesto qui.
  int? _seen;
  PhoneModelOutcome? _outcome;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _next?.cancel();
    _wanted.dispose();
    super.dispose();
  }

  // In secondo piano non si chiede niente al computer.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _next?.cancel();
    if (state == AppLifecycleState.resumed) unawaited(_load());
  }

  Future<void> _load() async {
    if (_reading) return;
    _reading = true;
    _next?.cancel();
    try {
      final read = PhoneModelsState.fromJson(
        await ref.read(phoneSessionClientProvider).call('models.get'),
      );
      if (!mounted) return;
      setState(() {
        final last = read.last;
        if (_state != null && last != null && last.id != _seen) {
          _outcome = last;
        }
        _seen = last?.id;
        _state = read;
        _error = null;
      });
    } on PhoneApiException catch (e) {
      if (!mounted) return;
      setState(
        () => _error = e.code == 'unknownMethod'
            ? context.l10n.pmdOldComputer
            : phoneFailureText(e, context.l10n),
      );
    } finally {
      _reading = false;
      if (mounted) _schedule();
    }
  }

  void _schedule() {
    final life = WidgetsBinding.instance.lifecycleState;
    if (life != null && life != AppLifecycleState.resumed) return;
    final wait = ref.read(phoneModelsPollProvider)(_state?.isMoving ?? false);
    if (wait != null) _next = Timer(wait, () => unawaited(_load()));
  }

  /// Chiede [action] al computer. Se interromperebbe del lavoro, il computer
  /// lo dice e la persona conferma. Vero se è stata accettata.
  Future<bool> _ask(PhoneModelAction action, {bool force = false}) async {
    if (_asking) return false;
    setState(() {
      _asking = true;
      _outcome = null;
    });
    String? working;
    var accepted = false;
    try {
      await ref
          .read(phoneSessionClientProvider)
          .call(action.method, action.paramsWith(force: force));
      accepted = true;
    } on PhoneApiException catch (e) {
      if (!mounted) return false;
      if (e.code == 'working' && !force) {
        working = e.reason;
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(phoneActionFailureText(e, context.l10n))),
        );
      }
    } finally {
      if (mounted) setState(() => _asking = false);
    }
    if (working != null && mounted) {
      final t = context.l10n;
      final go = await _confirm(t.pmdInterruptAsk, working, t.pmdGoOn);
      if (!go || !mounted) return false;
      return _ask(action, force: true);
    }
    if (mounted) unawaited(_load());
    return accepted;
  }

  Future<bool> _confirm(String title, String text, String yes) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: Neon.deep,
        title: Text(title),
        content: Text(text),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(context.l10n.commonCancel),
          ),
          FilledButton(
            key: const ValueKey('phone.models.confirm'),
            style: FilledButton.styleFrom(
              backgroundColor: HudTheme.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(yes),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  Future<void> _delete(PhoneInstalledModel m) async {
    final t = context.l10n;
    final bytes = m.bytes;
    final text = [
      t.pmdDeleteText(m.name),
      if (bytes != null) t.pmdDeleteFrees(phoneModelSize(bytes)),
    ].join(' ');
    if (await _confirm(t.pmdDeleteAsk, text, t.commonDelete) && mounted) {
      await _ask(PhoneModelAction.delete(m.name));
    }
  }

  Future<void> _downloadWanted() async {
    final name = _wanted.text.trim();
    if (name.isEmpty) return;
    // Il nome resta nel campo se il computer dice no: si corregge.
    if (await _ask(PhoneModelAction.download(name)) && mounted) {
      _wanted.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(phoneLinkProvider.select((s) => s.connected), (was, up) {
      if (up && was != true) unawaited(_load());
    });
    final t = context.l10n;
    final state = _state;
    return Scaffold(
      backgroundColor: Neon.night,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        title: PageTitle.inAppBar(child: Text(t.pmdTitle)),
      ),
      body: CosmicBackdrop(
        focus: const Alignment(0.5, -0.9),
        child: Column(
          children: [
            const PhoneLinkBanner(),
            Expanded(
              child: state == null
                  ? (_error == null
                        ? const Center(child: CircularProgressIndicator())
                        : PhoneRetryState(
                            message: _error!,
                            onRetry: () {
                              setState(() => _error = null);
                              unawaited(_load());
                            },
                          ))
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView(
                        key: const ValueKey('phone.models.list'),
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
                        children: _sections(context, state),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _sections(BuildContext context, PhoneModelsState s) {
    final t = context.l10n;
    final download = s.download;
    final outcome = _outcome;
    final can = s.canManage && !_asking;
    final machine = [
      if ((s.gpuUsed, s.gpuTotal) case (final used?, final total?))
        t.pmdMachineGpu(phoneModelSize(used), phoneModelSize(total)),
      if (s.diskFree case final free?) t.pmdMachineDisk(phoneModelSize(free)),
    ].join(' · ');
    return [
      if (machine.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
          child: _Hint(machine),
        ),
      if (_error != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
          child: Text(
            t.patNoRefresh(_error!),
            style: const TextStyle(color: HudTheme.amber, fontSize: 13),
          ),
        ),
      if (!s.canManage)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: NeonGlass(
            key: const ValueKey('phone.models.readOnly'),
            radius: 18,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(AppIcons.lock, size: 18, color: Neon.lilac),
                const SizedBox(width: 12),
                Expanded(child: _Hint(t.pmdReadOnly)),
              ],
            ),
          ),
        ),
      if (outcome != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: _Outcome(
            outcome: outcome,
            onClose: () => setState(() => _outcome = null),
          ),
        ),
      if (download != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: _DownloadCard(
            download: download,
            onStop: can && download.canCancel
                ? () => _ask(PhoneModelAction.cancelDownload(download.model))
                : null,
          ),
        ),
      PhoneGlassSection(
        key: const ValueKey('phone.models.engines'),
        icon: AppIcons.zap,
        title: t.pmdEngines,
        color: Neon.orange,
        child: Column(
          children: _divided([
            for (final e in s.engines)
              _EngineRow(
                key: ValueKey('phone.models.engine.${e.id}'),
                engine: e,
                canManage: s.canManage,
                enabled: can,
                onAsk: _ask,
              ),
          ]),
        ),
      ),
      PhoneGlassSection(
        key: const ValueKey('phone.models.installed'),
        icon: AppIcons.cpu,
        title: t.pmdInstalled,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!s.ollamaUp)
              _Hint(t.pmdOllamaOff)
            else if (!s.ollamaRead)
              _Hint(t.pmdOllamaUnread)
            else if (s.models.isEmpty)
              _Hint(t.pmdNoModels),
            ..._divided([
              for (final m in s.models)
                _InstalledRow(
                  key: ValueKey('phone.models.model.${m.name}'),
                  model: m,
                  canManage: s.canManage,
                  enabled: can,
                  reserve: s.canUseAsReserve,
                  onAsk: _ask,
                  onDelete: () => _delete(m),
                ),
            ]),
            if (s.ollamaBlocked != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: _Hint(s.ollamaBlocked!),
              ),
          ],
        ),
      ),
      if (s.ollamaUp && s.toDownload.isNotEmpty)
        PhoneGlassSection(
          key: const ValueKey('phone.models.suggested'),
          icon: AppIcons.sparkles,
          title: t.pmdSuggested,
          color: Neon.magenta,
          child: Column(
            children: _divided([
              for (final m in s.toDownload)
                _SuggestionRow(
                  suggestion: m,
                  onDownload: can && download == null
                      ? () => _ask(PhoneModelAction.download(m.name))
                      : null,
                ),
            ]),
          ),
        ),
      if (s.ollamaUp && s.canManage)
        PhoneGlassSection(
          icon: AppIcons.download,
          title: t.pmdByName,
          color: Neon.blue,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const ValueKey('phone.models.name'),
                controller: _wanted,
                autocorrect: false,
                enableSuggestions: false,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.go,
                onSubmitted: (_) => _downloadWanted(),
                style: const TextStyle(color: Colors.white),
                decoration: neonFieldDecoration(
                  label: t.pmdNameField,
                  helper: t.pmdNameHint,
                  helperMaxLines: 3,
                ),
              ),
              const SizedBox(height: 12),
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _wanted,
                builder: (context, typed, _) => FilledButton(
                  key: const ValueKey('phone.models.download'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(50),
                    backgroundColor: Neon.violet,
                    foregroundColor: Colors.white,
                  ),
                  onPressed:
                      can && download == null && typed.text.trim().isNotEmpty
                      ? _downloadWanted
                      : null,
                  child: Text(t.pmdDownload),
                ),
              ),
            ],
          ),
        ),
    ];
  }
}

/// «24,2 GB», «512 MB», con le stesse unità della scheda Motore.
String phoneModelSize(int bytes) {
  final gib = bytes / 1073741824;
  return gib >= 1
      ? '${gib.toStringAsFixed(1).replaceAll('.', ',')} GB'
      : '${(bytes / 1048576).round()} MB';
}

List<Widget> _divided(List<Widget> rows) => [
  for (final (i, row) in rows.indexed) ...[
    if (i > 0) Divider(height: 26, color: Colors.white.withValues(alpha: 0.12)),
    row,
  ],
];

class _Hint extends StatelessWidget {
  const _Hint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(
      color: hudMuted(context, 0.8),
      fontSize: 13.5,
      height: 1.4,
    ),
  );
}

class _Tag extends StatelessWidget {
  const _Tag(this.text, {this.color = Neon.lilac});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.16),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: color.withValues(alpha: 0.4)),
    ),
    child: Text(
      text,
      style: TextStyle(
        color: Color.lerp(color, Colors.white, 0.45),
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

class _Outcome extends StatelessWidget {
  const _Outcome({required this.outcome, required this.onClose});

  final PhoneModelOutcome outcome;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final color = outcome.ok ? HudTheme.ok : HudTheme.amber;
    return NeonGlass(
      key: const ValueKey('phone.models.outcome'),
      radius: 18,
      padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
      border: color.withValues(alpha: 0.5),
      child: Row(
        children: [
          Icon(
            outcome.ok ? AppIcons.checkCircle : AppIcons.triangleAlert,
            size: 20,
            color: color,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Text(
                outcome.text.isNotEmpty
                    ? outcome.text
                    : outcome.ok
                    ? t.pmdDone
                    : t.pmdNotDone,
                style: const TextStyle(color: Colors.white, fontSize: 14),
              ),
            ),
          ),
          IconButton(
            tooltip: t.commonClose,
            onPressed: onClose,
            icon: const Icon(AppIcons.close, size: 18, color: Colors.white70),
          ),
        ],
      ),
    );
  }
}

class _DownloadCard extends StatelessWidget {
  const _DownloadCard({required this.download, required this.onStop});

  final PhoneModelDownload download;
  final VoidCallback? onStop;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return NeonGlass(
      key: const ValueKey('phone.models.progress'),
      border: Neon.orange.withValues(alpha: 0.55),
      glow: Neon.orange.withValues(alpha: 0.5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              _Mark(download.model),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      t.pmdDownloading,
                      style: TextStyle(
                        color: hudMuted(context, 0.75),
                        fontSize: 13,
                      ),
                    ),
                    Text(
                      download.model,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              if (onStop != null)
                TextButton(
                  key: const ValueKey('phone.models.cancel'),
                  onPressed: onStop,
                  child: Text(t.commonStop),
                ),
            ],
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: download.fraction,
              minHeight: 9,
              color: Neon.orange,
              backgroundColor: Colors.white.withValues(alpha: 0.1),
            ),
          ),
          if (download.line.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              download.line,
              style: TextStyle(
                color: hudMuted(context, 0.75),
                fontSize: 12.5,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Il logo di chi ha fatto il modello; senza, l'icona di un modello.
class _Mark extends StatelessWidget {
  const _Mark(this.model);

  final String model;

  @override
  Widget build(BuildContext context) => ModelMark(
    model: model,
    size: 34,
    fallback: const NeonIconBadge(
      icon: AppIcons.cpu,
      color: Neon.violet,
      size: 34,
    ),
  );
}

/// Il logo del motore. Quello di Qwen non passa da [EngineMark], che da 24
/// px in su legge il motore **di questa macchina**: qui è un telefono.
class _EngineLogo extends StatelessWidget {
  const _EngineLogo(this.engine);

  final PhoneAiEngine engine;

  @override
  Widget build(BuildContext context) {
    final id = LocalAiBackend.values.asNameMap()[engine.id];
    if (id == LocalAiBackend.llamacpp) {
      final named = modelBrandOf(engine.model) != null;
      return _Mark(named ? engine.model! : 'qwen');
    }
    return id == null ? _Mark(engine.name) : EngineMark(engine: id, size: 34);
  }
}

typedef _Ask = Future<bool> Function(PhoneModelAction action);

/// Un motore: acceso o spento, con quale modello, e i suoi comandi.
class _EngineRow extends StatelessWidget {
  const _EngineRow({
    super.key,
    required this.engine,
    required this.canManage,
    required this.enabled,
    required this.onAsk,
  });

  final PhoneAiEngine engine;
  final bool canManage;
  final bool enabled;
  final _Ask onAsk;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final e = engine;
    final acting = e.activity != null;
    final on = enabled && !acting;
    final line =
        e.activity ?? [if (e.up) t.pmdOn else t.pmdOff, ?e.model].join(' · ');
    final commands = [
      if (!e.inUse)
        FilledButton(
          key: ValueKey('phone.models.use.${e.id}'),
          style: FilledButton.styleFrom(
            backgroundColor: Neon.violet,
            foregroundColor: Colors.white,
            minimumSize: const Size(0, 48),
          ),
          onPressed: on ? () => onAsk(PhoneModelAction.useEngine(e.id)) : null,
          child: Text(t.pmdUseThis),
        ),
      if (e.canControl)
        _quiet(
          key: 'phone.models.power.${e.id}',
          icon: AppIcons.power,
          label: e.up ? t.pmdTurnOff : t.pmdTurnOn,
          onPressed: on
              ? () => onAsk(
                  e.up
                      ? PhoneModelAction.stopEngine(e.id)
                      : PhoneModelAction.startEngine(e.id),
                )
              : null,
        ),
      if (e.canControl && e.models.isNotEmpty)
        _quiet(
          key: 'phone.models.pick.${e.id}',
          icon: AppIcons.cpu,
          label: t.pmdModel,
          onPressed: on ? () => _pick(context) : null,
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            _EngineLogo(e),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      PhoneStatusDot(
                        color: e.up ? HudTheme.ok : Colors.white38,
                      ),
                      Text(
                        e.name,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (e.inUse) _Tag(t.pmdInUse, color: Neon.orange),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    line,
                    style: TextStyle(
                      color: hudMuted(context, 0.8),
                      fontSize: 13.5,
                    ),
                  ),
                ],
              ),
            ),
            if (acting)
              const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
          ],
        ),
        if (canManage && commands.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: commands),
        ],
      ],
    );
  }

  static Widget _quiet({
    required String key,
    required IconData icon,
    required String label,
    required VoidCallback? onPressed,
  }) => OutlinedButton.icon(
    key: ValueKey(key),
    onPressed: onPressed,
    style: OutlinedButton.styleFrom(
      foregroundColor: Colors.white,
      minimumSize: const Size(0, 48),
      side: BorderSide(color: Colors.white.withValues(alpha: 0.25)),
    ),
    icon: Icon(icon, size: 16),
    label: Text(label),
  );

  Future<void> _pick(BuildContext context) async {
    final t = context.l10n;
    final e = engine;
    final picked = await _sheet<String>(context, t.pmdPickModel, [
      for (final m in e.models)
        ListTile(
          key: ValueKey('phone.models.pick.${e.id}.${m.id}'),
          enabled: !(m.chosen && (m.loaded || !e.up)),
          leading: _Mark(modelBrandOf(m.title) == null ? m.line : m.title),
          title: Text(m.title),
          subtitle: m.line.isEmpty ? null : Text(m.line),
          trailing: m.chosen ? const Icon(AppIcons.check, size: 18) : null,
          onTap: () => Navigator.of(context).pop(m.id),
        ),
    ]);
    if (picked != null) await onAsk(PhoneModelAction.chooseModel(e.id, picked));
  }
}

/// Un foglio dal basso con un titolo e delle righe da toccare.
Future<T?> _sheet<T>(BuildContext context, String title, List<Widget> rows) =>
    showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Neon.deep,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(4, 18, 4, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              ...rows,
            ],
          ),
        ),
      ),
    );

/// Un modello di Ollama: quanto pesa, cosa sa fare, a cosa serve, e il foglio
/// con le azioni.
class _InstalledRow extends StatelessWidget {
  const _InstalledRow({
    super.key,
    required this.model,
    required this.canManage,
    required this.enabled,
    required this.reserve,
    required this.onAsk,
    required this.onDelete,
  });

  final PhoneInstalledModel model;
  final bool canManage;
  final bool enabled;
  final bool reserve;
  final _Ask onAsk;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final m = model;
    final ctx = m.context;
    final details = [
      if (m.bytes case final b?) phoneModelSize(b),
      ?m.parameters,
      ?m.quantization,
      if (ctx != null && ctx >= 1024) t.pmdContext(ctx ~/ 1024),
    ].join(' · ');
    final abilities = [
      if (m.tools) t.pmdTools,
      if (m.thinks) t.pmdThinks,
      if (m.images) t.pmdImages,
    ].join(' · ');
    final muted = TextStyle(
      color: hudMuted(context, 0.75),
      fontSize: 13,
      height: 1.4,
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Mark(m.name),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                m.name,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (details.isNotEmpty) Text(details, style: muted),
              if (abilities.isNotEmpty) Text(abilities, style: muted),
              if (m.loaded || m.roles.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      if (m.loaded) _Tag(t.pmdLoaded, color: HudTheme.ok),
                      for (final r in m.roles) _Tag(r),
                    ],
                  ),
                ),
            ],
          ),
        ),
        if (m.busy != null) ...[
          Text(m.busy!, style: muted),
          const SizedBox(width: 8),
          const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ] else if (canManage)
          IconButton(
            key: ValueKey('phone.models.actions.${m.name}'),
            tooltip: t.pmdActionsFor(m.name),
            onPressed: enabled ? () => _actions(context) : null,
            icon: const Icon(AppIcons.moreHorizontal, color: Colors.white),
          ),
      ],
    );
  }

  Future<void> _actions(BuildContext context) async {
    final t = context.l10n;
    final m = model;
    ListTile row(
      String id,
      IconData icon,
      String label,
      VoidCallback action, {
      bool enabled = true,
      Color? color,
    }) => ListTile(
      key: ValueKey('phone.models.do.$id'),
      enabled: enabled,
      leading: Icon(icon, size: 20),
      iconColor: color ?? Neon.lilac,
      textColor: color ?? Colors.white,
      title: Text(label),
      onTap: () => Navigator.of(context).pop(action),
    );
    final act = await _sheet<VoidCallback>(context, m.name, [
      if (m.loaded)
        row(
          'unload',
          AppIcons.memory,
          t.pmdUnload,
          () => onAsk(PhoneModelAction.unload(m.name)),
        )
      else
        row(
          'load',
          AppIcons.memory,
          t.pmdLoad,
          () => onAsk(PhoneModelAction.load(m.name)),
          enabled: m.canLoad,
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
        child: NeonEyebrow(t.pmdUseFor),
      ),
      for (final (role, icon, label) in [
        ('chat', AppIcons.chat, t.pmdRoleChat),
        if (reserve) ('reserve', AppIcons.shieldCheck, t.pmdRoleReserve),
        if (m.images) ('images', AppIcons.fileImage, t.pmdRoleImages),
      ])
        row(role, icon, label, () => onAsk(PhoneModelAction.use(m.name, role))),
      Divider(color: Colors.white.withValues(alpha: 0.12)),
      row(
        'delete',
        AppIcons.delete,
        t.pmdDelete,
        onDelete,
        enabled: m.canDelete,
        color: HudTheme.danger,
      ),
    ]);
    act?.call();
  }
}

class _SuggestionRow extends StatelessWidget {
  const _SuggestionRow({required this.suggestion, required this.onDownload});

  final PhoneModelSuggestion suggestion;
  final VoidCallback? onDownload;

  @override
  Widget build(BuildContext context) {
    final s = suggestion;
    final line = [
      if (s.bytes case final b?) phoneModelSize(b),
      if (s.rating.isNotEmpty) s.rating,
      if (s.note.isNotEmpty) s.note,
    ].join(' · ');
    return Row(
      children: [
        _Mark(s.name),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                s.title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (line.isNotEmpty)
                Text(
                  line,
                  style: TextStyle(
                    color: hudMuted(context, 0.75),
                    fontSize: 13,
                    height: 1.4,
                  ),
                ),
            ],
          ),
        ),
        IconButton.filledTonal(
          key: ValueKey('phone.models.suggest.${s.name}'),
          tooltip: context.l10n.pmdDownloadOn(s.title),
          onPressed: onDownload,
          style: IconButton.styleFrom(
            foregroundColor: Colors.white,
            backgroundColor: Neon.magenta.withValues(alpha: 0.3),
          ),
          icon: const Icon(AppIcons.download, size: 18),
        ),
      ],
    );
  }
}
