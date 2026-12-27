import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:brainiac_plus/core/l10n/l10n.dart';

import '../../../core/theme/app_icons.dart';
import '../../dashboard/widgets/hud/hud_contrast.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../phone_session_client.dart';
import 'phone_session_models.dart';
import 'phone_session_providers.dart';

/// La pagina del Chrome di BrainiacPlus in mano al telefono (spec
/// 2026-12-27-browser-handoff): una foto che si aggiorna, i tocchi e il testo
/// che tornano al computer.
///
/// Si chiude con `true` quando la persona restituisce il controllo, `false`
/// quando era già tornato all'agente; con «indietro» non risponde niente, e
/// la card resta in chat.
class PhoneBrowserScreen extends ConsumerStatefulWidget {
  final String interactionId;

  /// Ogni quanto si rifà la foto a pagina ferma.
  final Duration every;

  const PhoneBrowserScreen({
    super.key,
    required this.interactionId,
    this.every = const Duration(seconds: 2),
  });

  @override
  ConsumerState<PhoneBrowserScreen> createState() => _PhoneBrowserScreenState();
}

class _PhoneBrowserScreenState extends ConsumerState<PhoneBrowserScreen>
    with WidgetsBindingObserver {
  final _text = TextEditingController();
  PhoneBrowserView? _view;
  String? _error;
  Timer? _timer;

  /// Una richiesta per volta: la foto automatica salta il giro, un tocco
  /// aspetta il suo.
  var _busy = false;
  var _visible = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_ask('browser.view'));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _visible = state == AppLifecycleState.resumed;
    if (_visible) unawaited(_ask('browser.view'));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _text.dispose();
    super.dispose();
  }

  /// La prossima foto parte quando è tornata quella di prima: una rete lenta
  /// non accoda richieste.
  void _later() {
    _timer?.cancel();
    if (!mounted || !_visible) return;
    _timer = Timer(widget.every, () => unawaited(_ask('browser.view')));
  }

  /// Vero se il computer l'ha accettata.
  Future<bool> _ask(
    String method, [
    Map<String, Object?> params = const {},
  ]) async {
    if (_busy || !mounted) return false;
    _timer?.cancel();
    setState(() => _busy = true);
    try {
      final raw = await ref.read(phoneSessionClientProvider).call(method, {
        'id': widget.interactionId,
        ...params,
      });
      if (!mounted) return false;
      setState(() {
        _view = PhoneBrowserView.fromJson(raw) ?? _view;
        _error = null;
      });
      return true;
    } on PhoneApiException catch (e) {
      if (!mounted) return false;
      if (e.code == 'gone') {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(SnackBar(content: Text(context.l10n.hoEnded)));
        Navigator.of(context).pop(false);
        return false;
      }
      setState(() => _error = e.reason);
      return false;
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        _later();
      }
    }
  }

  Future<bool> _input(String kind, [Map<String, Object?> more = const {}]) =>
      _ask('browser.input', {'kind': kind, ...more});

  Future<void> _type() async {
    final text = _text.text;
    if (text.isEmpty) return;
    // Resta nel campo solo se non è partito: una password non rimane lì.
    if (await _input('text', {'text': text}) && mounted) _text.clear();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final view = _view;
    final site = view?.site ?? '';
    final secret = view?.field == 'password';
    return Scaffold(
      backgroundColor: HudTheme.background,
      appBar: AppBar(
        backgroundColor: HudTheme.background,
        title: Row(
          children: [
            if (view != null) ...[
              Icon(
                view.secure ? AppIcons.lock : AppIcons.warning,
                size: 16,
                color: view.secure ? HudTheme.ok : HudTheme.amber,
              ),
              const SizedBox(width: 6),
            ],
            Expanded(
              child: Text(
                site.isEmpty ? l10n.hoYourTurn : site,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 16),
              ),
            ),
          ],
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(2),
          child: _busy
              ? const LinearProgressIndicator(minHeight: 2)
              : const SizedBox(height: 2),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (view != null && !view.secure) _note(l10n.hoNotSecure),
            if (_error case final e?) _note(e),
            Expanded(
              child: view == null
                  ? Center(
                      child: _error == null
                          ? const CircularProgressIndicator()
                          : IconButton(
                              onPressed: () => unawaited(_ask('browser.view')),
                              icon: const Icon(AppIcons.refresh),
                              tooltip: l10n.commonRetry,
                            ),
                    )
                  : _page(view),
            ),
            _keys(),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
              child: TextField(
                key: const ValueKey('phone.browser.text'),
                controller: _text,
                obscureText: secret,
                autocorrect: false,
                enableSuggestions: false,
                onSubmitted: (_) => unawaited(_type()),
                decoration: InputDecoration(
                  hintText: secret ? l10n.hoTypeSecret : l10n.hoTypeHint,
                  border: const OutlineInputBorder(),
                  suffixIcon: IconButton(
                    key: const ValueKey('phone.browser.type'),
                    tooltip: l10n.hoTypeSend,
                    onPressed: _busy ? null : () => unawaited(_type()),
                    icon: const Icon(AppIcons.send, size: 20),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
              child: Column(
                children: [
                  Text(
                    l10n.hoPrivate,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: hudMuted(context, 0.7),
                    ),
                  ),
                  const SizedBox(height: 6),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      key: const ValueKey('phone.browser.return'),
                      onPressed: () => Navigator.of(context).pop(true),
                      child: Text(l10n.hoReturn),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _note(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
    child: Text(
      text,
      style: const TextStyle(color: HudTheme.amber, fontSize: 13.5),
    ),
  );

  /// La foto, con lo zoom a due dita: i tocchi si misurano sull'immagine
  /// com'è prima dello zoom.
  Widget _page(PhoneBrowserView view) => InteractiveViewer(
    maxScale: 5,
    child: Center(
      child: AspectRatio(
        aspectRatio: view.width / view.height,
        child: LayoutBuilder(
          builder: (context, box) => Semantics(
            label: context.l10n.hoPageSem,
            child: GestureDetector(
              key: const ValueKey('phone.browser.page'),
              onTapUp: (d) => unawaited(
                _input('tap', {
                  'x': d.localPosition.dx / box.maxWidth * view.width,
                  'y': d.localPosition.dy / box.maxHeight * view.height,
                }),
              ),
              child: Image.memory(
                view.jpeg,
                fit: BoxFit.fill,
                gaplessPlayback: true,
                excludeFromSemantics: true,
                errorBuilder: (_, _, _) => const SizedBox.expand(),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _keys() {
    final l10n = context.l10n;
    final height = _view?.height ?? 600;
    Widget key(String id, IconData icon, String tip, VoidCallback onTap) =>
        IconButton(
          key: ValueKey('phone.browser.$id'),
          tooltip: tip,
          onPressed: _busy ? null : onTap,
          icon: Icon(icon, size: 20),
        );
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        key(
          'back',
          Icons.arrow_back_rounded,
          l10n.hoBack,
          () => _input('back'),
        ),
        key(
          'up',
          AppIcons.chevronUp,
          l10n.hoScrollUp,
          () => _input('scroll', {'dy': -height * 0.7}),
        ),
        key(
          'down',
          AppIcons.chevronDown,
          l10n.hoScrollDown,
          () => _input('scroll', {'dy': height * 0.7}),
        ),
        key(
          'delete',
          Icons.backspace_outlined,
          l10n.hoKeyDelete,
          () => _input('key', {'key': 'Backspace'}),
        ),
        key(
          'tab',
          Icons.keyboard_tab_rounded,
          l10n.hoKeyTab,
          () => _input('key', {'key': 'Tab'}),
        ),
        key(
          'enter',
          Icons.keyboard_return_rounded,
          l10n.hoKeyEnter,
          () => _input('key', {'key': 'Enter'}),
        ),
      ],
    );
  }
}
