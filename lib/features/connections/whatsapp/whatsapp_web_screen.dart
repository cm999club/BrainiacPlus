import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/webview/embedded_web_view.dart';
import '../../../core/widgets/page_nav.dart';
import '../../../core/whatsapp/openwa_web.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import 'whatsapp_page_bar.dart';
import 'whatsapp_providers.dart';

/// The web view of the page: the one every local service shares
/// ([EmbeddedWebView]), under the names this page had first.
typedef OpenWaWebView = EmbeddedWebView;

/// The real one, `webview_all` (WebKitGTK on Linux).
typedef WebviewAllOpenWaView = WebviewAllEmbeddedView;

/// «Apri WhatsApp»: OpenWA's own Chats page, inside the app (user,
/// 2026-12-14). Only the personal OpenWA's address opens here; the
/// sign-in is done for the person with the key limited to the personal
/// session; nothing is sent by the app.
class WhatsappWebScreen extends ConsumerStatefulWidget {
  const WhatsappWebScreen({super.key, this.makeView, this.base});

  /// For the tests: a fake view instead of WebKit.
  final OpenWaWebView Function()? makeView;

  /// For the tests: the OpenWA to open.
  final Uri? base;

  @override
  ConsumerState<WhatsappWebScreen> createState() => _WhatsappWebScreenState();
}

class _WhatsappWebScreenState extends ConsumerState<WhatsappWebScreen> {
  OpenWaWebView? _view;
  String? _problem;
  bool _signedIn = false;
  bool _signingIn = false;

  bool get _supported => widget.makeView != null || Platform.isLinux;

  @override
  void initState() {
    super.initState();
    if (!_supported) return;
    final v = (widget.makeView ?? WebviewAllOpenWaView.new)();
    _view = v;
    unawaited(
      v
          .open(
            openWaChatsUrl(widget.base),
            allows: (url) => openWaWebAllows(url, widget.base),
            onLoaded: _loaded,
            onError: (reason) {
              if (mounted) setState(() => _problem = reason);
            },
          )
          .catchError((Object e) {
            if (mounted) setState(() => _problem = '$e');
          }),
    );
  }

  /// After each page of OpenWA: the sign-in once, while not signed in.
  Future<void> _loaded(String url) async {
    if (_signedIn || _signingIn || !openWaWebAllows(url, widget.base)) return;
    final key = ref.read(whatsappWebKeyProvider)();
    if (key == null) return;
    _signingIn = true;
    try {
      final answer = await _view!.callAsync(kOpenWaSignInBody, {'apiKey': key});
      if (!mounted) return;
      setState(() {
        _signedIn = answer == 'ok';
        _problem = answer == 'ok' ? null : '$answer';
      });
    } catch (e) {
      if (mounted) setState(() => _problem = '$e');
    } finally {
      _signingIn = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final view = _view;
    // WebKit is a native view laid over the Flutter window: whatever opens
    // above this page (the menu ☰, the close dialog, a dialog) would be
    // drawn under it. While the page is not the top route the view is
    // offstage, which the plugin hides.
    final onTop = ModalRoute.of(context)?.isCurrent ?? true;
    return PageEscapeScope(
      child: Scaffold(
        backgroundColor: HudTheme.background,
        appBar: WhatsappPageBar(
          title: t.waOpenWeb,
          actions: [
            if (view != null)
              IconButton(
                key: const ValueKey('waweb.reload'),
                tooltip: t.cnRecheck,
                icon: const Icon(AppIcons.refresh, size: 18),
                onPressed: () {
                  setState(() => _problem = null);
                  unawaited(view.reload());
                },
              ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Column(
            children: [
              if (_problem case final p?)
                Container(
                  key: const ValueKey('waweb.problem'),
                  width: double.infinity,
                  color: HudTheme.danger.withValues(alpha: 0.14),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  child: Text(
                    t.waOpenWebFailed(p),
                    style: const TextStyle(
                      color: HudTheme.danger,
                      fontSize: 12,
                    ),
                  ),
                ),
              Expanded(
                child: view == null
                    ? Center(
                        key: const ValueKey('waweb.unsupported'),
                        child: Text(t.waOpenWebOnlyLinux),
                      )
                    : Offstage(
                        key: const ValueKey('waweb.view'),
                        offstage: !onTop,
                        child: view.view,
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
