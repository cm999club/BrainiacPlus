import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/local_services/local_services.dart';
import '../../../core/services/notification_service.dart' show navigatorKey;
import '../../../core/theme/app_icons.dart';
import '../../../core/webview/embedded_web_view.dart';
import '../../../core/widgets/page_nav.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../whatsapp/whatsapp_page_bar.dart';
import '../whatsapp/whatsapp_web_screen.dart';

/// «Nel browser»: the same page in the system's browser, for what the view
/// inside the app does not do (developer tools, a second tab). Tests hand
/// in a recording fake: nothing is ever launched.
final localPageBrowserProvider = Provider<Future<bool> Function(Uri)>(
  (ref) =>
      (uri) => launchUrl(uri, mode: LaunchMode.externalApplication),
);

/// Opens the page of [service] inside the app, at [url] (its own page when
/// null; a deeper page of the same service, such as a ComfyUI workflow,
/// otherwise). WhatsApp opens its own screen, which signs the person in.
///
/// [browserUrl] is what «Nel browser» opens, for a page the browser cannot
/// enter from where the view stands (a server that asks for a token).
///
/// An [url] the service's view would refuse opens nothing: the rule is the
/// view's, checked before the page is pushed.
Future<void> openLocalPage(
  BuildContext context,
  LocalService service, {
  Uri? url,
  Uri? browserUrl,
}) {
  final target = url ?? service.pageUrl;
  if (target == null || !service.allowsInView('$target')) {
    return Future.value();
  }
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => service.id == 'whatsapp'
          ? const WhatsappWebScreen()
          : LocalWebScreen(
              service: service,
              url: target,
              browserUrl: browserUrl,
            ),
    ),
  );
}

/// [openLocalPage] from anywhere: on the app's root navigator. False when
/// there is none to push on (a test without the app's navigator) or [url]
/// is not one the service's view opens: then the caller does what it did
/// before, the system's browser.
Future<bool> openLocalPageOnRoot(LocalService service, Uri url) async {
  final context = navigatorKey.currentContext;
  if (context == null || !service.allowsInView('$url')) return false;
  unawaited(openLocalPage(context, service, url: url));
  return true;
}

/// A local service's own page, inside the app (spec
/// 2026-12-15-local-services-hub-design): the pattern of WhatsApp, for every
/// service with a page. Only the service's loopback address opens here; a
/// link out of it stays where it is.
class LocalWebScreen extends ConsumerStatefulWidget {
  const LocalWebScreen({
    super.key,
    required this.service,
    this.url,
    this.browserUrl,
    this.title,
    this.makeView,
  });

  final LocalService service;

  /// Where to open; the service's own page when null.
  final Uri? url;

  /// What «Nel browser» opens; the page the view is on when null.
  final Uri? browserUrl;

  /// The bar's title; the service's name when null.
  final String? title;

  /// For the tests: a fake view instead of WebKit.
  final EmbeddedWebView Function()? makeView;

  @override
  ConsumerState<LocalWebScreen> createState() => _LocalWebScreenState();
}

class _LocalWebScreenState extends ConsumerState<LocalWebScreen> {
  EmbeddedWebView? _view;
  String? _problem;

  /// The last page the view showed, for «Nel browser».
  Uri? _at;

  bool get _supported => widget.makeView != null || Platform.isLinux;

  @override
  void initState() {
    super.initState();
    final url = widget.url ?? widget.service.pageUrl;
    _at = url;
    if (!_supported || url == null) return;
    final v = (widget.makeView ?? WebviewAllEmbeddedView.new)();
    _view = v;
    unawaited(
      v
          .open(
            url,
            allows: widget.service.allowsInView,
            onLoaded: (u) {
              if (!mounted) return;
              final at = Uri.tryParse(u);
              setState(() {
                _problem = null;
                if (at != null && widget.service.allowsInView(u)) _at = at;
              });
            },
            onError: (reason) {
              if (mounted) setState(() => _problem = reason);
            },
          )
          .catchError((Object e) {
            if (mounted) setState(() => _problem = '$e');
          }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final view = _view;
    final at = _at;
    // A native view over the Flutter window: hidden while another route
    // is on top, or it would cover it (as the WhatsApp page).
    final onTop = ModalRoute.of(context)?.isCurrent ?? true;
    return PageEscapeScope(
      child: Scaffold(
        backgroundColor: HudTheme.background,
        appBar: WhatsappPageBar(
          title: widget.title ?? widget.service.name,
          actions: [
            if (at != null && at.scheme == 'http')
              IconButton(
                key: const ValueKey('localweb.browser'),
                tooltip: t.lsOpenInBrowser,
                icon: const Icon(AppIcons.externalLink, size: 18),
                onPressed: () => unawaited(
                  ref.read(localPageBrowserProvider)(widget.browserUrl ?? at),
                ),
              ),
            if (view != null)
              IconButton(
                key: const ValueKey('localweb.reload'),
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
                  key: const ValueKey('localweb.problem'),
                  width: double.infinity,
                  color: HudTheme.danger.withValues(alpha: 0.14),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  child: Text(
                    t.lsOpenFailed(widget.service.name, p),
                    style: const TextStyle(
                      color: HudTheme.danger,
                      fontSize: 12,
                    ),
                  ),
                ),
              Expanded(
                child: view == null
                    ? Center(
                        key: const ValueKey('localweb.unsupported'),
                        child: Text(t.waOpenWebOnlyLinux),
                      )
                    : Offstage(
                        key: const ValueKey('localweb.view'),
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
