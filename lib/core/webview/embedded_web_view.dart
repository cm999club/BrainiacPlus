import 'package:material_ui/material_ui.dart';
import 'package:webview_all/webview_all.dart';

/// A web page drawn inside a page of the app: WhatsApp (OpenWA), the SEO
/// services and every other local service with a page of its own
/// (spec 2026-12-15-local-services-hub-design). Tests hand in a fake and
/// never start WebKit.
///
/// Not the agent's window ([AppWebviewWindows]): no agent script runs
/// here and no tool of the agent reaches it.
abstract class EmbeddedWebView {
  /// The widget that shows the page.
  Widget get view;

  /// Opens [url]. [allows] decides every navigation after it (a link, a
  /// redirect, a script): false keeps the view where it is.
  Future<void> open(
    Uri url, {
    required bool Function(String url) allows,
    required void Function(String url) onLoaded,
    required void Function(String reason) onError,
  });

  /// Draws [html] itself, with no address: a project's panel page
  /// (spec 2026-12-16-project-layout-custom-panels). Every navigation away
  /// from it is refused.
  Future<void> openHtml(
    String html, {
    required void Function(String reason) onError,
  });

  /// Runs [body] as an async function with [arguments] as its locals and
  /// answers its result.
  Future<Object?> callAsync(String body, Map<String, Object?> arguments);

  Future<void> reload();
}

/// The real one: `webview_all` (WebKitGTK on Linux), drawn inside the
/// app's window.
class WebviewAllEmbeddedView implements EmbeddedWebView {
  WebviewAllEmbeddedView() : _c = WebViewController();

  final WebViewController _c;

  @override
  late final Widget view = WebViewWidget(controller: _c);

  @override
  Future<void> open(
    Uri url, {
    required bool Function(String url) allows,
    required void Function(String url) onLoaded,
    required void Function(String reason) onError,
  }) async {
    await _c.setJavaScriptMode(JavaScriptMode.unrestricted);
    await _c.setNavigationDelegate(
      NavigationDelegate(
        onNavigationRequest: (r) => allows(r.url)
            ? NavigationDecision.navigate
            : NavigationDecision.prevent,
        onPageFinished: onLoaded,
        onWebResourceError: (e) {
          if (e.isForMainFrame ?? true) onError(e.description);
        },
      ),
    );
    await _c.loadRequest(url);
  }

  @override
  Future<void> openHtml(
    String html, {
    required void Function(String reason) onError,
  }) async {
    await _c.setJavaScriptMode(JavaScriptMode.unrestricted);
    await _c.setNavigationDelegate(
      NavigationDelegate(
        onNavigationRequest: (r) =>
            r.url == 'about:blank' || r.url.startsWith('data:')
            ? NavigationDecision.navigate
            : NavigationDecision.prevent,
        onWebResourceError: (e) {
          if (e.isForMainFrame ?? true) onError(e.description);
        },
      ),
    );
    await _c.loadHtmlString(html);
  }

  @override
  Future<Object?> callAsync(String body, Map<String, Object?> arguments) =>
      _c.callAsyncJavaScript(body, arguments: arguments);

  @override
  Future<void> reload() => _c.reload();
}
