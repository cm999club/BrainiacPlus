import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/echo/echo_crypto.dart' show echoKeyFromText;
import '../../../core/echo/echo_link.dart';
import '../../../core/echo/echo_models.dart';
import '../../../core/echo/io/echo_discovery.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/dialogs/room_dialog.dart';
import '../../ai_assistant/controllers/voice_capture_controller.dart'
    show voiceInputServiceProvider;
import '../../ai_assistant/widgets/chat/ai_chat_panel.dart'
    show voiceOutputServiceProvider;
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../github_app_login.dart' show githubOpenUrlProvider;
import 'echo_hub.dart';

/// Whether this computer can understand what is said to an Echo, and
/// whether it has a voice to answer with. A seam for the tests.
final echoVoiceReadyProvider = Provider.autoDispose<({bool ears, bool voice})>((
  ref,
) {
  final out = ref.watch(voiceOutputServiceProvider).detect();
  return (
    ears: ref.watch(voiceInputServiceProvider).detect().engine.isNotEmpty,
    voice: out.piper != null && out.voice != null,
  );
});

TextStyle get _muted => TextStyle(
  color: Colors.white.withValues(alpha: 0.6),
  fontSize: 12.5,
  height: 1.45,
);

TextStyle get _hint =>
    TextStyle(color: Colors.white.withValues(alpha: 0.6), fontSize: 13.5);

/// «Echo (Alexa)» in Connessioni: the old Echos unlocked with
/// echo-dot-assist, linked as rooms of BrainiacPlus (spec
/// 2026-12-22-echo-dot-design). The linked ones first, then how to link one
/// and how to prepare one.
class EchoCard extends ConsumerStatefulWidget {
  const EchoCard({super.key});

  @override
  ConsumerState<EchoCard> createState() => _EchoCardState();
}

class _EchoCardState extends ConsumerState<EchoCard> {
  final _say = TextEditingController();
  final _address = TextEditingController();
  final _key = TextEditingController();
  String? _said;
  bool _saying = false;
  bool _finding = false;
  bool _linking = false;
  bool _askKey = false;
  List<FoundEcho>? _found;
  String? _note;

  @override
  void dispose() {
    _say.dispose();
    _address.dispose();
    _key.dispose();
    super.dispose();
  }

  EchoHub get _hub => ref.read(echoHubProvider.notifier);

  Future<void> _announce() async {
    final text = _say.text.trim();
    if (text.isEmpty || _saying) return;
    setState(() {
      _saying = true;
      _said = null;
    });
    final n = await _hub.announce(text);
    if (!mounted) return;
    setState(() {
      _saying = false;
      _said = n > 0 ? context.l10n.echoSaid(n) : context.l10n.echoNotSaid;
      if (n > 0) _say.clear();
    });
  }

  Future<void> _search() async {
    setState(() {
      _finding = true;
      _note = null;
    });
    final found = await ref.read(echoFinderProvider)();
    if (!mounted) return;
    setState(() {
      _finding = false;
      _found = found;
    });
  }

  Future<void> _link(String host, {int port = kEchoApiPort}) async {
    final t = context.l10n;
    if (!isEchoHost(host)) return setState(() => _note = t.echoBadAddress);
    final typed = _key.text.trim();
    final key = typed.isEmpty ? null : echoKeyFromText(typed);
    if (typed.isNotEmpty && key == null) {
      return setState(() => _note = t.echoBadKey);
    }
    setState(() {
      _linking = true;
      _note = null;
    });
    String? note;
    try {
      await _hub.add(host, port: port, key: key);
      _address.clear();
      _key.clear();
      _askKey = false;
      _found = null;
    } on EchoAlreadyPairedException {
      note = t.echoTaken;
      _askKey = true;
      _address.text = host;
    } on SocketException {
      note = t.echoLinkFailed(t.echoOffline);
    } on TimeoutException {
      note = t.echoLinkFailed(t.echoOffline);
    } on Object catch (e) {
      note = t.echoLinkFailed('$e');
    }
    if (!mounted) return;
    setState(() {
      _linking = false;
      _note = note;
    });
  }

  Future<void> _forget(EchoEntry e) async {
    final t = context.l10n;
    final yes = await roomConfirm(
      context,
      title: t.echoForgetTitle(e.device.name),
      body: t.echoForgetBody,
      go: RoomAction(
        key: const ValueKey('echo.forget.go'),
        label: t.echoForget,
        icon: AppIcons.delete,
        tone: RoomActionTone.danger,
        onPressed: () {},
      ),
    );
    if (!yes || !mounted) return;
    final clean = await _hub.forget(e.device.id);
    if (mounted) setState(() => _note = clean ? null : t.echoForgetLeft);
  }

  void _open(Uri url) => unawaited(ref.read(githubOpenUrlProvider)(url));

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final echos = ref.watch(echoHubProvider);
    final ready = ref.watch(echoVoiceReadyProvider);
    final known = {for (final e in echos) '${e.device.host}:${e.device.port}'};
    return Column(
      key: const ValueKey('echo.card'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(t.echoIntro, style: _muted),
        if (!ready.ears) _warning(t.echoNoEars, 'echo.noears'),
        if (!ready.voice) _warning(t.echoNoVoice, 'echo.novoice'),
        if (echos.isNotEmpty) ...[
          const SizedBox(height: 18),
          _heading(t.echoLinked),
          for (final e in echos)
            _EchoTile(
              key: ValueKey('echo.tile.${e.device.id}'),
              entry: e,
              onForget: () => _forget(e),
              onOpen: _open,
            ),
          const SizedBox(height: 10),
          _heading(t.echoSay),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('echo.say'),
                  controller: _say,
                  maxLength: 300,
                  onSubmitted: (_) => _announce(),
                  decoration: InputDecoration(
                    isDense: true,
                    counterText: '',
                    hintStyle: _hint,
                    hintText: t.echoSayHint,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              FilledButton(
                key: const ValueKey('echo.say.go'),
                onPressed:
                    _saying || !ready.voice || !echos.any((e) => e.online)
                    ? null
                    : _announce,
                child: Text(_saying ? t.echoSaying : t.echoSayButton),
              ),
            ],
          ),
          if (_said case final said?)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                said,
                key: const ValueKey('echo.said'),
                style: _muted,
              ),
            ),
        ],
        const SizedBox(height: 20),
        _heading(t.echoAdd),
        OutlinedButton.icon(
          key: const ValueKey('echo.find'),
          onPressed: _finding || _linking ? null : _search,
          icon: const Icon(AppIcons.search, size: 15),
          label: Text(_finding ? t.echoFinding : t.echoFind),
        ),
        if (_found case final found?) ...[
          const SizedBox(height: 8),
          if (found.every((f) => known.contains('${f.host}:${f.port}')))
            Text(
              t.echoNoneFound,
              key: const ValueKey('echo.none'),
              style: _muted,
            ),
          for (final f in found)
            if (!known.contains('${f.host}:${f.port}'))
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        [
                          f.name,
                          f.host,
                          if (f.hasKey) t.echoHasKey,
                        ].join(' · '),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    TextButton(
                      key: ValueKey('echo.found.${f.host}'),
                      onPressed: _linking
                          ? null
                          : () => _link(f.host, port: f.port),
                      child: Text(t.echoLink),
                    ),
                  ],
                ),
              ),
        ],
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('echo.address'),
                controller: _address,
                decoration: InputDecoration(
                  isDense: true,
                  hintStyle: _hint,
                  hintText: t.echoAddress,
                ),
              ),
            ),
            const SizedBox(width: 10),
            FilledButton(
              key: const ValueKey('echo.link'),
              onPressed: _linking ? null : () => _link(_address.text.trim()),
              child: Text(_linking ? t.echoLinking : t.echoLink),
            ),
          ],
        ),
        if (_askKey) ...[
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('echo.key'),
            controller: _key,
            obscureText: true,
            decoration: InputDecoration(
              isDense: true,
              hintStyle: _hint,
              hintText: t.echoKeyField,
            ),
          ),
        ],
        if (_note case final note?) _warning(note, 'echo.note'),
        const SizedBox(height: 18),
        _Guide(initiallyOpen: echos.isEmpty, onOpen: _open),
      ],
    );
  }

  Widget _warning(String text, String key) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: Text(
      text,
      key: ValueKey(key),
      style: const TextStyle(
        color: HudTheme.amber,
        fontSize: 12.5,
        height: 1.4,
      ),
    ),
  );
}

Widget _heading(String text) => Padding(
  padding: const EdgeInsets.only(bottom: 8),
  child: Text(
    text,
    style: TextStyle(
      fontSize: 10,
      letterSpacing: 2.4,
      fontWeight: FontWeight.w700,
      color: Colors.white.withValues(alpha: 0.6),
    ),
  ),
);

/// One linked Echo: where it stands, its volume, its microphone and its
/// wake words.
class _EchoTile extends ConsumerStatefulWidget {
  const _EchoTile({
    super.key,
    required this.entry,
    required this.onForget,
    required this.onOpen,
  });

  final EchoEntry entry;
  final VoidCallback onForget;
  final ValueChanged<Uri> onOpen;

  @override
  ConsumerState<_EchoTile> createState() => _EchoTileState();
}

class _EchoTileState extends ConsumerState<_EchoTile> {
  final _name = TextEditingController();
  bool _renaming = false;

  /// The slider while it is dragged: the Echo hears only the last place.
  double? _dragged;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _rename() {
    unawaited(
      ref
          .read(echoHubProvider.notifier)
          .rename(widget.entry.device.id, _name.text),
    );
    setState(() => _renaming = false);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final e = widget.entry, s = e.status, id = e.device.id;
    final hub = ref.read(echoHubProvider.notifier);
    final (String line, Color tone) = switch (e.link) {
      EchoLinkState.connecting => (t.echoConnecting, HudTheme.amber),
      EchoLinkState.offline => (t.echoOffline, HudTheme.amber),
      EchoLinkState.wrongKey => (t.echoWrongKey, HudTheme.danger),
      EchoLinkState.online => (
        switch (s.phase) {
          EchoPhase.idle => t.echoOnline,
          EchoPhase.listening => t.echoListening,
          EchoPhase.thinking => t.echoThinking,
        },
        HudTheme.ok,
      ),
    };
    final volume = _dragged ?? s.volume;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.045),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_renaming)
            TextField(
              key: ValueKey('echo.name.$id'),
              controller: _name,
              autofocus: true,
              maxLength: 60,
              onSubmitted: (_) => _rename(),
              decoration: const InputDecoration(isDense: true, counterText: ''),
            )
          else
            Text(
              e.device.name,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          const SizedBox(height: 3),
          Text(
            line,
            key: ValueKey('echo.state.$id'),
            style: TextStyle(color: tone, fontSize: 12.5, height: 1.4),
          ),
          Text(
            [
              if (e.device.model.isNotEmpty) e.device.model,
              e.device.host,
              if (s.version.isNotEmpty) 'hassmic ${s.version}',
            ].join(' · '),
            style: _muted,
          ),
          if (e.online && volume != null)
            Row(
              children: [
                Icon(
                  AppIcons.speaker,
                  size: 16,
                  color: Colors.white.withValues(alpha: 0.7),
                ),
                Expanded(
                  child: Slider(
                    key: ValueKey('echo.volume.$id'),
                    value: volume.clamp(0, 1).toDouble(),
                    divisions: 20,
                    label: '${t.echoVolume} ${(volume * 100).round()}%',
                    semanticFormatterCallback: (v) =>
                        '${t.echoVolume} ${(v * 100).round()}%',
                    onChanged: (v) => setState(() => _dragged = v),
                    onChangeEnd: (v) {
                      hub.setVolume(id, v);
                      setState(() => _dragged = null);
                    },
                  ),
                ),
              ],
            ),
          if (e.online && s.muted != null)
            MergeSemantics(
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      t.echoMic,
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                    ),
                  ),
                  Switch(
                    key: ValueKey('echo.mic.$id'),
                    value: !s.muted!,
                    onChanged: (on) => hub.setMuted(id, !on),
                  ),
                ],
              ),
            ),
          if (e.online && s.wakeWords.length > 1) ...[
            const SizedBox(height: 4),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(t.echoWakeWords, style: _muted),
                for (final w in s.wakeWords)
                  FilterChip(
                    key: ValueKey('echo.wake.$id.${w.id}'),
                    label: Text(w.name),
                    selected: s.activeWakeWords.contains(w.id),
                    onSelected: (on) => hub.setWakeWords(
                      id,
                      pickWakeWords(
                        s.activeWakeWords,
                        w.id,
                        on,
                        s.maxWakeWords,
                      ),
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 4),
          Wrap(
            spacing: 4,
            children: [
              if (e.online) ...[
                TextButton(
                  key: ValueKey('echo.identify.$id'),
                  onPressed: () => hub.identify(id),
                  child: Text(t.echoIdentify),
                ),
                TextButton(
                  key: ValueKey('echo.web.$id'),
                  onPressed: () => widget.onOpen(
                    Uri(
                      scheme: 'http',
                      host: e.device.host,
                      port: s.webPort,
                      path: '/',
                    ),
                  ),
                  child: Text(t.echoSettings),
                ),
              ] else if (e.link != EchoLinkState.connecting)
                TextButton(
                  key: ValueKey('echo.retry.$id'),
                  onPressed: () => hub.retry(id),
                  child: Text(t.echoRetry),
                ),
              TextButton(
                key: ValueKey('echo.rename.$id'),
                onPressed: _renaming
                    ? _rename
                    : () => setState(() {
                        _name.text = e.device.name;
                        _renaming = true;
                      }),
                child: Text(t.echoRename),
              ),
              TextButton(
                key: ValueKey('echo.forget.$id'),
                onPressed: widget.onForget,
                child: Text(t.echoForget),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The wake words after a click on [id]: at least one stays (an Echo has no
/// way to listen for none), and past [most] the oldest choice makes room.
List<String> pickWakeWords(List<String> active, String id, bool on, int most) {
  final next = [
    for (final a in active)
      if (a != id) a,
    if (on) id,
  ];
  if (next.isEmpty) return active;
  return next.length > most ? next.sublist(next.length - most) : next;
}

/// What it takes to prepare an Echo: the risk first, then the steps and
/// which models. The app never runs the unlock.
class _Guide extends StatefulWidget {
  const _Guide({required this.initiallyOpen, required this.onOpen});

  final bool initiallyOpen;
  final ValueChanged<Uri> onOpen;

  @override
  State<_Guide> createState() => _GuideState();
}

class _GuideState extends State<_Guide> {
  late bool _open = widget.initiallyOpen;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final steps = [
      t.echoGuideStep1,
      t.echoGuideStep2,
      t.echoGuideStep3,
      t.echoGuideStep4,
      t.echoGuideStep5,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextButton.icon(
          key: const ValueKey('echo.guide'),
          onPressed: () => setState(() => _open = !_open),
          icon: Icon(
            _open ? AppIcons.chevronDown : AppIcons.chevronRight,
            size: 16,
          ),
          label: Text(t.echoGuide),
        ),
        if (_open) ...[
          const SizedBox(height: 6),
          Text(
            t.echoGuideRisk,
            key: const ValueKey('echo.guide.risk'),
            style: const TextStyle(
              color: HudTheme.amber,
              fontSize: 12.5,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 10),
          for (final (i, step) in steps.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text('${i + 1}. $step', style: _muted),
            ),
          const SizedBox(height: 6),
          for (final m in kEchoModels)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: '${m.name} · ${m.code}',
                      style: const TextStyle(color: Colors.white),
                    ),
                    TextSpan(
                      text: [
                        '',
                        switch (m.effort) {
                          EchoEffort.usb => t.echoEffortUsb,
                          EchoEffort.open => t.echoEffortOpen,
                          EchoEffort.solder => t.echoEffortSolder,
                        },
                        if (!m.tested) t.echoModelTrial,
                      ].join(' · '),
                    ),
                  ],
                ),
                style: _muted,
              ),
            ),
          const SizedBox(height: 4),
          Text(
            t.echoModelsNot(kEchoNotSupported.first, kEchoNotSupported.last),
            style: _muted,
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              OutlinedButton.icon(
                key: const ValueKey('echo.open.guide'),
                onPressed: () => widget.onOpen(kEchoInstallUrl),
                icon: const Icon(AppIcons.externalLink, size: 15),
                label: Text(t.echoOpenGuide),
              ),
              OutlinedButton.icon(
                key: const ValueKey('echo.open.project'),
                onPressed: () => widget.onOpen(kEchoProjectUrl),
                icon: const Icon(AppIcons.externalLink, size: 15),
                label: Text(t.echoOpenProject),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
