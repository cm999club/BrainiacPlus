import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/echo/echo_crypto.dart' show echoKeyFromText;
import '../../../core/echo/echo_link.dart';
import '../../../core/echo/echo_models.dart';
import '../../../core/echo/io/echo_discovery.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/dialogs/room_dialog.dart';
import '../../../core/widgets/glass/glass_kit.dart';
import '../../../core/widgets/heading_semantics.dart';
import '../../ai_assistant/controllers/voice_capture_controller.dart'
    show voiceInputServiceProvider;
import '../../ai_assistant/widgets/chat/ai_chat_panel.dart'
    show voiceOutputServiceProvider;
import '../github_app_login.dart' show githubOpenUrlProvider;
import 'echo_art.dart';
import 'echo_device_tile.dart';
import 'echo_grid.dart';
import 'echo_guide.dart';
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

/// «Echo (Alexa)» in Connessioni: the old Echos unlocked with
/// echo-dot-assist, linked as rooms of BrainiacPlus (spec
/// 2026-12-22-echo-dot-design). The linked ones first, then how to link one,
/// then the models: choosing one opens its guide in the same place.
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

  /// The Echo the announcement goes to; null for all of them.
  String? _to;

  /// The model whose guide is open.
  EchoModel? _guide;
  final _linkPlace = GlobalKey();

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
    final n = await _hub.announce(text, to: _target);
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

  /// [_to], unless that Echo was forgotten meanwhile.
  String? get _target =>
      ref.read(echoHubProvider).any((e) => e.device.id == _to) ? _to : null;

  void _show(EchoModel? model) {
    setState(() => _guide = model);
    // The guide is shorter than the page it replaces: from its top.
    _scrollTo(() => context);
  }

  void _findFromGuide() {
    setState(() => _guide = null);
    _scrollTo(() => _linkPlace.currentContext);
    unawaited(_search());
  }

  void _scrollTo(BuildContext? Function() place) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final at = mounted ? place() : null;
        if (at != null && Scrollable.maybeOf(at) != null) {
          unawaited(Scrollable.ensureVisible(at));
        }
      });

  void _open(Uri url) => unawaited(ref.read(githubOpenUrlProvider)(url));

  @override
  Widget build(BuildContext context) {
    final guide = _guide;
    return ClipRRect(
      key: const ValueKey('echo.card'),
      borderRadius: BorderRadius.circular(17),
      child: GlassPane(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: guide == null
              ? _home()
              : EchoGuide(
                  key: ValueKey('echo.guide.${guide.codename}'),
                  model: guide,
                  onBack: () => _show(null),
                  onFind: _findFromGuide,
                  onOpen: _open,
                ),
        ),
      ),
    );
  }

  Widget _home() {
    final t = context.l10n;
    final echos = ref.watch(echoHubProvider);
    final ready = ref.watch(echoVoiceReadyProvider);
    final which = GlassSection(
      key: const ValueKey('echo.which'),
      title: t.echoWhich,
      icon: AppIcons.layoutGrid,
      collapsible: echos.isNotEmpty,
      initiallyOpen: echos.isEmpty,
      child: EchoCatalog(onPick: _show),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Hero(small: echos.isNotEmpty),
        if (!ready.ears) _warning(t.echoNoEars, 'echo.noears'),
        if (!ready.voice) _warning(t.echoNoVoice, 'echo.novoice'),
        if (echos.isNotEmpty) ...[
          GlassSection(
            title: t.echoLinked,
            icon: AppIcons.speaker,
            count: '${echos.length}',
            child: EchoGrid(
              min: 340,
              most: 2,
              children: [
                for (final e in echos)
                  EchoDeviceTile(
                    key: ValueKey('echo.tile.${e.device.id}'),
                    entry: e,
                    onForget: () => _forget(e),
                    onOpen: _open,
                  ),
              ],
            ),
          ),
          _announcement(t, echos, ready.voice),
        ],
        // Whoever has none starts from the models; whoever has one, from
        // linking the next.
        if (echos.isEmpty) ...[
          which,
          _linkSection(t, echos),
        ] else ...[
          _linkSection(t, echos),
          which,
        ],
        Wrap(
          spacing: 4,
          children: [
            TextButton.icon(
              key: const ValueKey('echo.open.guide'),
              onPressed: () => _open(kEchoInstallUrl),
              icon: const Icon(AppIcons.externalLink, size: 15),
              label: Text(t.echoOpenGuide),
            ),
            TextButton.icon(
              key: const ValueKey('echo.open.project'),
              onPressed: () => _open(kEchoProjectUrl),
              icon: const Icon(AppIcons.externalLink, size: 15),
              label: Text(t.echoOpenProject),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 4),
          child: Text(
            t.echoLegal,
            style: TextStyle(color: GlassInk.soft, fontSize: 11.5),
          ),
        ),
      ],
    );
  }

  Widget _announcement(AppLocalizations t, List<EchoEntry> echos, bool voice) {
    final to = _target;
    final can =
        voice &&
        echos.any((e) => e.online && (to == null || e.device.id == to));
    return GlassSection(
      title: t.echoSay,
      icon: AppIcons.notifications,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (echos.length > 1)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final (id, name) in [
                    (null, t.echoSayAll),
                    for (final e in echos) (e.device.id, e.device.name),
                  ])
                    ChoiceChip(
                      key: ValueKey('echo.say.to.${id ?? 'all'}'),
                      label: Text(name),
                      selected: to == id,
                      onSelected: (_) => setState(() => _to = id),
                    ),
                ],
              ),
            ),
          _FieldRow(
            field: TextField(
              key: const ValueKey('echo.say'),
              controller: _say,
              maxLength: 300,
              onSubmitted: (_) => can ? _announce() : null,
              decoration: InputDecoration(
                isDense: true,
                counterText: '',
                hintText: t.echoSayHint,
              ),
            ),
            button: GlassButton(
              key: const ValueKey('echo.say.go'),
              icon: AppIcons.send,
              label: _saying ? t.echoSaying : t.echoSayButton,
              busy: _saying,
              onPressed: can ? _announce : null,
            ),
          ),
          if (_said case final said?)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(said, key: const ValueKey('echo.said')),
            ),
        ],
      ),
    );
  }

  Widget _linkSection(AppLocalizations t, List<EchoEntry> echos) {
    final known = {for (final e in echos) '${e.device.host}:${e.device.port}'};
    final fresh = [
      for (final f in _found ?? const <FoundEcho>[])
        if (!known.contains('${f.host}:${f.port}')) f,
    ];
    return GlassSection(
      key: _linkPlace,
      title: t.echoAdd,
      icon: AppIcons.wifi,
      hint: t.echoAddHint,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: GlassButton(
              key: const ValueKey('echo.find'),
              label: _finding ? t.echoFinding : t.echoFind,
              icon: AppIcons.radar,
              primary: true,
              busy: _finding,
              onPressed: _linking ? null : _search,
            ),
          ),
          if (_found != null && fresh.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(t.echoNoneFound, key: const ValueKey('echo.none')),
            ),
          if (fresh.isNotEmpty) ...[
            const SizedBox(height: 14),
            EchoGrid(
              min: 300,
              most: 2,
              children: [for (final f in fresh) _foundTile(t, f)],
            ),
          ],
          const SizedBox(height: 14),
          _FieldRow(
            field: TextField(
              key: const ValueKey('echo.address'),
              controller: _address,
              onSubmitted: (_) => _linking ? null : _link(_address.text.trim()),
              decoration: InputDecoration(
                isDense: true,
                hintText: t.echoAddress,
              ),
            ),
            button: GlassButton(
              key: const ValueKey('echo.link'),
              icon: AppIcons.plug,
              label: _linking ? t.echoLinking : t.echoLink,
              busy: _linking,
              onPressed: () => _link(_address.text.trim()),
            ),
          ),
          if (_askKey) ...[
            const SizedBox(height: 10),
            TextField(
              key: const ValueKey('echo.key'),
              controller: _key,
              obscureText: true,
              decoration: InputDecoration(
                isDense: true,
                hintText: t.echoKeyField,
              ),
            ),
          ],
          if (_note case final note?)
            GlassNotice(
              key: const ValueKey('echo.note'),
              text: note,
              margin: const EdgeInsets.only(top: 12),
            ),
        ],
      ),
    );
  }

  Widget _foundTile(AppLocalizations t, FoundEcho f) {
    final model = echoModelOf(f.name);
    return GlassTile(
      margin: EdgeInsets.zero,
      leading: EchoArt(
        shape: model?.shape ?? EchoShape.fabricPuck,
        codename: model?.codename ?? '',
        glow: EchoGlow.waiting,
        height: 56,
      ),
      title: f.name,
      subtitle: [f.host, if (f.hasKey) t.echoHasKey].join(' · '),
      trailing: TextButton(
        key: ValueKey('echo.found.${f.host}'),
        onPressed: _linking ? null : () => _link(f.host, port: f.port),
        child: Text(t.echoLink),
      ),
    );
  }

  Widget _warning(String text, String key) => GlassNotice(
    key: ValueKey(key),
    text: text,
    margin: const EdgeInsets.only(bottom: 14),
  );
}

/// A field and its button: beside each other, or one under the other where
/// the page is narrow.
class _FieldRow extends StatelessWidget {
  const _FieldRow({required this.field, required this.button});

  final Widget field;
  final Widget button;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) =>
        box.maxWidth < MediaQuery.textScalerOf(context).scale(420)
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [field, const SizedBox(height: 10), button],
          )
        : Row(
            children: [
              Expanded(child: field),
              const SizedBox(width: 10),
              button,
            ],
          ),
  );
}

/// What this is, at a glance: three Echos, and the way a sentence goes.
class _Hero extends StatelessWidget {
  const _Hero({required this.small});

  /// With an Echo linked the person knows already: only the words.
  final bool small;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!small) ...[
          HeadingSemantics(
            level: 3,
            child: Text(
              t.echoHeroTitle,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 22,
                fontWeight: FontWeight.w800,
                height: 1.2,
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
        Text(t.echoIntro),
      ],
    );
    if (small) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(6, 4, 6, 16),
        child: words,
      );
    }
    const art = SizedBox(
      width: 260,
      height: 132,
      child: Stack(
        children: [
          Positioned(
            left: 0,
            top: 0,
            child: EchoArt(
              shape: EchoShape.tower,
              codename: 'radar',
              height: 118,
            ),
          ),
          Positioned(
            right: -6,
            top: 4,
            child: EchoArt(
              shape: EchoShape.ball,
              codename: 'cannoli',
              height: 116,
            ),
          ),
          Positioned(
            left: 48,
            top: 14,
            child: EchoArt(
              shape: EchoShape.fabricPuck,
              codename: 'donut',
              height: 124,
            ),
          ),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 6, 6, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, box) => box.maxWidth < 620
                ? Column(children: [art, const SizedBox(height: 12), words])
                : Row(
                    children: [
                      Expanded(child: words),
                      const SizedBox(width: 20),
                      art,
                    ],
                  ),
          ),
          const SizedBox(height: 18),
          EchoGrid(
            min: 170,
            most: 3,
            children: [
              for (final (icon, label) in [
                (AppIcons.ear, t.echoHowHear),
                (AppIcons.typeDesktop, t.echoHowThink),
                (AppIcons.speech, t.echoHowSpeak),
              ])
                GlassTile(margin: EdgeInsets.zero, icon: icon, title: label),
            ],
          ),
        ],
      ),
    );
  }
}
