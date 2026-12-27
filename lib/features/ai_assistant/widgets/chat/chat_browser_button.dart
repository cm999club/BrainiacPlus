import 'dart:io';

import 'package:brainiac_plus/core/browser/browser_choice.dart';
import 'package:brainiac_plus/core/browser/browser_opener.dart';
import 'package:brainiac_plus/core/browser/dedicated_chrome.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/network/internet_status.dart';
import 'package:brainiac_plus/core/platform/host_os.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/webview/app_webview.dart';
import 'package:brainiac_plus/core/webview/chrome_logins.dart';
import 'package:brainiac_plus/core/widgets/internet_globe.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/browser_pick_dialog.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chrome_logins_dialog.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// Il pulsante del browser nella testata della chat (spec
/// 2026-12-05-browser-beside-chat, 2026-12-20-browser-picker): un clic
/// chiede **quale** browser aprire («Quale browser apro?», le tessere della
/// card «Dove lavoro?»), salva la scelta per il progetto, la stessa che usa
/// l'agente, e lo apre: la finestra web di BrainiacPlus accanto all'app,
/// metà schermo ciascuna, il Chrome della persona o un Chrome di
/// BrainiacPlus. Con la finestra aperta diventa una pastiglia viva: il sito
/// della pagina, un punto che pulsa mentre carica; un clic la rimette
/// accanto e davanti, e «Scegli il browser…» nel menu richiede.
///
/// Sul globo un pallino dice se internet funziona ([internetStatusProvider]):
/// verde sì, rosso no; quando la rete cade il pulsante si allarga per un
/// momento con «Senza rete».
///
/// Il pulsante c'è solo dove c'è la finestra web ([appWebviewSupported],
/// Linux). Altrove resta il globo col suo pallino, che non si preme; e niente
/// se il sistema non sa dire com'è la rete.
class ChatBrowserButton extends ConsumerStatefulWidget {
  /// Le finestre; per default quelle dell'app. I test ne passano di finte.
  final AppWebviewWindows? windows;

  /// Se mostrarlo; per default [appWebviewSupported].
  final bool? supported;

  /// «Importa i login da Chrome»; per default [showChromeLoginsDialog]. I
  /// test ne passano uno finto.
  final Future<ChromeLoginsImport?> Function(BuildContext context)?
  importLogins;

  /// Il progetto della chat; null = chat libera. La scelta vale per lui.
  final String? projectPath;

  /// Dove si salva la scelta; per default `~/.brainiac/browser.json`.
  final BrowserChoiceStore store;

  /// «Quale browser apro?»; per default [showBrowserPickDialog].
  final Future<BrowserChoice?> Function(
    BuildContext context,
    BrowserChoice? current,
  )?
  pick;

  /// Se il menu offre «Importa gli accessi da Chrome»; null = solo su
  /// Linux. I cookie di Chrome li decifra il runner Linux con la chiave del
  /// portachiavi GNOME: su macOS e Windows la voce apriva un dialogo che non
  /// poteva importare niente.
  final bool? canImportLogins;

  /// Apre la scelta; per default un [BrowserOpener] sulle [windows].
  final Future<void> Function(BrowserChoice choice)? open;

  const ChatBrowserButton({
    super.key,
    this.windows,
    this.supported,
    this.importLogins,
    this.canImportLogins,
    this.projectPath,
    this.store = const BrowserChoiceStore(),
    this.pick,
    this.open,
  });

  /// Il sito della pagina, senza `www.`; vuoto per una pagina che non è web.
  static String hostOf(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return '';
    }
    final host = uri.host;
    return host.startsWith('www.') ? host.substring(4) : host;
  }

  @override
  ConsumerState<ChatBrowserButton> createState() => _ChatBrowserButtonState();
}

class _ChatBrowserButtonState extends ConsumerState<ChatBrowserButton>
    with InternetDropState {
  AppWebviewWindows get _windows => widget.windows ?? AppWebviewWindows.shared;
  var _opening = false;

  /// Il clic: con la finestra già aperta la rimette accanto; altrimenti
  /// chiede quale browser.
  Future<void> _tap() async {
    if (_windows.current(AppWebviewPurpose.agent) != null) {
      return _launch(const AppWebviewChoice());
    }
    return _choose();
  }

  /// «Quale browser apro?», poi salva e apre la risposta.
  Future<void> _choose() async {
    if (_opening) return;
    final current = widget.store.read(widget.projectPath);
    final choice = await (widget.pick ?? _defaultPick)(context, current);
    if (choice == null || !mounted) return;
    widget.store.write(widget.projectPath, choice);
    await _launch(choice);
  }

  Future<BrowserChoice?> _defaultPick(
    BuildContext context,
    BrowserChoice? current,
  ) => showBrowserPickDialog(
    context,
    current: current,
    inProject: widget.projectPath != null,
  );

  Future<void> _launch(BrowserChoice choice) async {
    if (_opening) return;
    setState(() => _opening = true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final failed = context.l10n.chatBrowserFailed;
    final open =
        widget.open ??
        BrowserOpener(openWebview: () => _windows.openBeside()).open;
    try {
      await open(choice);
    } on Object catch (e) {
      messenger?.showSnackBar(SnackBar(content: Text(failed(_reason(e)))));
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  static String _reason(Object e) => switch (e) {
    UnsupportedError(:final message) => message ?? '$e',
    DedicatedChromeException(:final message) => message,
    _ => '$e',
  };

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
    if (!(widget.supported ?? appWebviewSupported)) {
      return words == null
          ? const SizedBox.shrink()
          : _internetOnly(internet, words);
    }
    return ListenableBuilder(
      listenable: _windows,
      builder: (context, _) {
        final page = _windows.current(AppWebviewPurpose.agent);
        final state = page?.state;
        final host = state == null ? '' : ChatBrowserButton.hostOf(state.url);
        final open = page != null;
        final loading = _opening || (state?.loading ?? false);
        final action = open && host.isNotEmpty
            ? context.l10n.chatBrowserBeside(host)
            : context.l10n.chatBrowserOpen;
        final tooltip = words == null ? action : '$action\n$words';
        final tint = open ? HudTheme.accent : Colors.white70;
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _pill(context, tooltip, open, host, loading, tint, internet),
            _menu(context, page),
          ],
        );
      },
    );
  }

  Future<void> _importLogins() async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final l = context.l10n;
    final result = await (widget.importLogins ?? showChromeLoginsDialog)(
      context,
    );
    if (result == null) return;
    final done = l.loginsDone(result.imported);
    final text = result.failed == 0
        ? done
        : '$done ${l.loginsPartial(result.failed)}';
    messenger?.showSnackBar(SnackBar(content: Text(text)));
  }

  Widget _menu(BuildContext context, WebviewPage? page) {
    final l = context.l10n;
    return PopupMenuButton<String>(
      key: const ValueKey('chat.browser.menu'),
      tooltip: l.chatBrowserMenu,
      padding: EdgeInsets.zero,
      icon: const Icon(AppIcons.chevronDown, size: 14, color: Colors.white54),
      onSelected: (value) {
        switch (value) {
          case 'choose':
            _choose();
          case 'logins':
            _importLogins();
          case 'close':
            page?.close();
        }
      },
      itemBuilder: (context) => [
        PopupMenuItem(
          key: const ValueKey('chat.browser.choose'),
          value: 'choose',
          child: Row(
            children: [
              const Icon(AppIcons.globe, size: 16),
              const SizedBox(width: 10),
              Flexible(child: Text(l.chatBrowserChoose)),
            ],
          ),
        ),
        if (widget.canImportLogins ??
            hostOsFrom(Platform.operatingSystem) == HostOs.linux)
          PopupMenuItem(
            key: const ValueKey('chat.browser.logins'),
            value: 'logins',
            child: Row(
              children: [
                const Icon(AppIcons.key, size: 16),
                const SizedBox(width: 10),
                Flexible(child: Text(l.chatBrowserImport)),
              ],
            ),
          ),
        if (page != null)
          PopupMenuItem(
            key: const ValueKey('chat.browser.close'),
            value: 'close',
            child: Row(
              children: [
                const Icon(AppIcons.close, size: 16),
                const SizedBox(width: 10),
                Flexible(child: Text(l.chatBrowserClose)),
              ],
            ),
          ),
      ],
    );
  }

  /// macOS e Windows: la chat non apre un browser da qui, ma se internet
  /// funziona si vuole sapere lo stesso.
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

  Widget _pill(
    BuildContext context,
    String tooltip,
    bool open,
    String host,
    bool loading,
    Color tint,
    InternetStatus internet,
  ) {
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
            borderRadius: BorderRadius.circular(14),
            onTap: _tap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: EdgeInsets.symmetric(
                horizontal: open ? 10 : 7,
                vertical: 6,
              ),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                color: internetDropShown
                    ? HudTheme.danger.withValues(alpha: 0.12)
                    : open
                    ? HudTheme.accent.withValues(alpha: 0.14)
                    : Colors.transparent,
                border: Border.all(
                  color: internetDropShown
                      ? HudTheme.danger
                      : open
                      ? HudTheme.accent.withValues(alpha: 0.45)
                      : Colors.transparent,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  InternetDropLabel(
                    shown: internetDropShown,
                    text: context.l10n.internetOffline,
                  ),
                  InternetGlobe(status: internet, color: tint),
                  if (open) ...[
                    const SizedBox(width: 8),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 120),
                      child: Text(
                        host.isEmpty ? context.l10n.chatBrowserLabel : host,
                        key: const ValueKey('chat.browser.host'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.85),
                          fontSize: 12,
                        ),
                      ),
                    ),
                    // Ferma, la pagina la dice già il sito: un punto fisso
                    // accanto a quello di internet si leggeva come il suo.
                    if (loading) ...[
                      const SizedBox(width: 6),
                      const _LoadingDot(),
                    ],
                  ] else if (_opening) ...[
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

/// Pulsa mentre la pagina carica, o il browser si apre.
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
