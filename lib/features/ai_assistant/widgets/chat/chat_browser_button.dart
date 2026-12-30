import 'dart:io';

import 'package:brainiac_plus/core/browser/browser_choice.dart';
import 'package:brainiac_plus/core/browser/chrome_profiles.dart';
import 'package:brainiac_plus/core/browser/dedicated_chrome.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/network/internet_status.dart';
import 'package:brainiac_plus/core/providers/chrome_link_provider.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/widgets/dialogs/room_dialog.dart';
import 'package:brainiac_plus/core/widgets/internet_globe.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/interaction_broker_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/browser_pick_dialog.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chrome_link_guide.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Il pulsante del browser nella testata della chat (spec
/// 2026-12-30-browser-own-chrome): un clic chiede **quale** profilo del Chrome
/// della persona aprire, salva la scelta per il progetto, la stessa che usa
/// l'agente, e lo apre. Il menu accanto apre subito l'ultimo profilo scelto,
/// collega l'agente a Chrome e dimentica la scelta. Vale su Linux, macOS e
/// Windows.
///
/// Sul globo un pallino dice se internet funziona ([internetStatusProvider]):
/// verde sì, rosso no; quando la rete cade il pulsante si allarga per un
/// momento con «Senza rete». Mentre Chrome aspetta il permesso della persona
/// ([chromePermissionProvider]) il pulsante lo dice.
class ChatBrowserButton extends ConsumerStatefulWidget {
  /// Se si può aprire un browser; per default sui computer. Altrove resta il
  /// globo col suo pallino, che non si preme.
  final bool? supported;

  /// Il progetto della chat; null = chat libera. La scelta vale per lui.
  final String? projectPath;

  /// Dove si salva la scelta; per default `~/.brainiac/browser.json`.
  final BrowserChoiceStore store;

  /// I profili di Chrome su questo computer.
  final ChromeProfiles profiles;

  /// «Quale Chrome apro?»; per default [showBrowserPickDialog].
  final Future<EverydayChrome?> Function(
    BuildContext context,
    BrowserChoice? current,
  )?
  pick;

  /// Apre la scelta; per default [everydayLinkProvider].
  final Future<void> Function(EverydayChrome choice)? open;

  const ChatBrowserButton({
    super.key,
    this.supported,
    this.projectPath,
    this.store = const BrowserChoiceStore(),
    this.profiles = const ChromeProfiles(),
    this.pick,
    this.open,
  });

  @override
  ConsumerState<ChatBrowserButton> createState() => _ChatBrowserButtonState();
}

enum _BrowserMenu { open, choose, link, forget }

class _ChatBrowserButtonState extends ConsumerState<ChatBrowserButton>
    with InternetDropState {
  var _opening = false;

  /// Il profilo salvato per questo progetto, se c'è ancora in Chrome.
  ChromeProfile? _mine;

  @override
  void initState() {
    super.initState();
    _readMine();
  }

  @override
  void didUpdateWidget(ChatBrowserButton old) {
    super.didUpdateWidget(old);
    if (old.projectPath != widget.projectPath) _readMine();
  }

  void _readMine() {
    final saved = widget.store.read(widget.projectPath);
    _mine = saved is! EverydayChrome
        ? null
        : widget.profiles
              .list()
              .where(
                (p) =>
                    p.flavor == saved.flavor && p.directory == saved.directory,
              )
              .firstOrNull;
  }

  static EverydayChrome _choiceOf(ChromeProfile p) =>
      EverydayChrome(flavor: p.flavor, directory: p.directory);

  /// «Quale Chrome apro?», poi salva e apre la risposta.
  Future<void> _choose() async {
    if (_opening) return;
    final current = widget.store.read(widget.projectPath);
    final choice = await (widget.pick ?? _defaultPick)(context, current);
    if (choice == null || !mounted) return;
    widget.store.write(widget.projectPath, choice);
    setState(_readMine);
    await _launch(choice);
  }

  Future<EverydayChrome?> _defaultPick(
    BuildContext context,
    BrowserChoice? current,
  ) => showBrowserPickDialog(
    context,
    current: current,
    inProject: widget.projectPath != null,
    profiles: widget.profiles,
  );

  Future<void> _launch(EverydayChrome choice) async {
    if (_opening) return;
    setState(() => _opening = true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final failed = context.l10n.chatBrowserFailed;
    try {
      await (widget.open ?? ref.read(everydayLinkProvider).open)(choice);
    } on Object catch (e) {
      final reason = e is DedicatedChromeException ? e.message : '$e';
      messenger?.showSnackBar(SnackBar(content: Text(failed(reason))));
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  void _onMenu(_BrowserMenu value) {
    final mine = _mine;
    switch (value) {
      case _BrowserMenu.open:
        if (mine != null) _launch(_choiceOf(mine));
      case _BrowserMenu.choose:
        _choose();
      case _BrowserMenu.link:
        final first = mine ?? widget.profiles.list().firstOrNull;
        showChromeLinkDialog(
          context,
          first == null
              ? const EverydayChrome(
                  flavor: ChromeFlavor.chrome,
                  directory: 'Default',
                )
              : _choiceOf(first),
        );
      case _BrowserMenu.forget:
        widget.store.forget(widget.projectPath);
        setState(_readMine);
    }
  }

  @override
  Widget build(BuildContext context) {
    final internet = ref.watch(internetStatusProvider);
    ref.listen(internetStatusProvider, (before, now) {
      internetChanged(
        before ?? InternetStatus.unknown,
        now,
        internetWords(now, context.l10n),
      );
    });
    final words = internetWords(internet, context.l10n);
    final computer = Platform.isLinux || Platform.isMacOS || Platform.isWindows;
    if (!(widget.supported ?? computer)) {
      return words == null
          ? const SizedBox.shrink()
          : _internetOnly(internet, words);
    }
    final asking = ref.watch(chromePermissionProvider);
    final action = asking
        ? context.l10n.chatBrowserAllowSub
        : context.l10n.chatBrowserOpen;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _pill(words == null ? action : '$action\n$words', asking, internet),
        _menu(),
      ],
    );
  }

  Widget _menu() {
    final l = context.l10n;
    final mine = _mine;
    return RoomMenuButton<_BrowserMenu>(
      key: const ValueKey('chat.browser.menu'),
      tooltip: l.chatBrowserMenu,
      onSelected: _onMenu,
      entries: [
        if (mine != null)
          RoomMenuEntry(
            key: const ValueKey('chat.browser.open'),
            value: _BrowserMenu.open,
            label: l.chatBrowserOpenAs(mine.name),
            hint: mine.email,
            icon: AppIcons.externalLink,
          ),
        RoomMenuEntry(
          key: const ValueKey('chat.browser.choose'),
          value: _BrowserMenu.choose,
          label: l.chatBrowserChoose,
          icon: AppIcons.globe,
        ),
        RoomMenuEntry(
          key: const ValueKey('chat.browser.link'),
          value: _BrowserMenu.link,
          label: l.chatBrowserLink,
          icon: AppIcons.plug,
        ),
        if (mine != null)
          RoomMenuEntry(
            key: const ValueKey('chat.browser.forget'),
            value: _BrowserMenu.forget,
            label: l.chatBrowserForget,
            hint: l.chatBrowserForgetHint,
            icon: AppIcons.undo,
            dividerBefore: true,
          ),
      ],
      child: const Padding(
        padding: EdgeInsets.symmetric(horizontal: 5, vertical: 9),
        child: Icon(AppIcons.chevronDown, size: 14, color: Colors.white54),
      ),
    );
  }

  /// Dove la chat non apre un browser: se internet funziona si vuole sapere
  /// lo stesso.
  Widget _internetOnly(InternetStatus internet, String words) => Tooltip(
    message: words,
    child: Semantics(
      key: const ValueKey('chat.internet'),
      label: words,
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            InternetDropLabel(
              shown: internetDropShown,
              text: context.l10n.internetOffline,
            ),
            InternetGlobe(status: internet),
          ],
        ),
      ),
    ),
  );

  Widget _pill(String tooltip, bool asking, InternetStatus internet) {
    final (Color, double)? light = internetDropShown
        ? (HudTheme.danger, 1)
        : asking
        ? (HudTheme.amber, 0.7)
        : null;
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: tooltip,
        excludeSemantics: true,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: const ValueKey('chat.browser'),
            borderRadius: BorderRadius.circular(9),
            onTap: _choose,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: EdgeInsets.symmetric(
                horizontal: asking ? 10 : 7,
                vertical: 6,
              ),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(9),
                color: light?.$1.withValues(alpha: 0.12) ?? Colors.transparent,
                border: Border.all(
                  color:
                      light?.$1.withValues(alpha: light.$2) ??
                      Colors.transparent,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  InternetDropLabel(
                    shown: internetDropShown,
                    text: context.l10n.internetOffline,
                  ),
                  InternetGlobe(status: internet, color: Colors.white70),
                  if (asking) ...[
                    const SizedBox(width: 8),
                    Text(
                      context.l10n.chatBrowserAllow,
                      key: const ValueKey('chat.browser.allow'),
                      style: const TextStyle(
                        color: HudTheme.amber,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                  if (asking || _opening) ...[
                    const SizedBox(width: 8),
                    const _LoadingDot(),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Si accende mentre Chrome si apre o aspetta il permesso.
class _LoadingDot extends StatelessWidget {
  const _LoadingDot();

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0.35, end: 1),
    duration: const Duration(milliseconds: 700),
    builder: (context, v, child) => Opacity(opacity: v, child: child),
    child: Container(
      width: 7,
      height: 7,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: HudTheme.amber,
        boxShadow: [
          BoxShadow(
            color: HudTheme.amber.withValues(alpha: 0.6),
            blurRadius: 6,
          ),
        ],
      ),
    ),
  );
}
