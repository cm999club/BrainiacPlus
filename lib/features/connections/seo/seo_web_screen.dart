import 'package:material_ui/material_ui.dart';

import '../../../core/local_services/local_services.dart';
import '../../../core/seo/seo_catalog.dart';
import '../../../core/webview/embedded_web_view.dart';
import '../local_services/local_web_screen.dart';

/// Whether [url] may open in the view of [tool]: only its own address on
/// the loopback (`http://127.0.0.1:<port>`), never another site.
bool seoWebAllows(SeoTool tool, String url) =>
    tool.port != null && loopbackPageAllows(url, port: tool.port!);

/// The local service of [tool] (spec 2026-12-15-local-services-hub-design).
LocalService seoLocalService(SeoTool tool) =>
    localServiceById('seo.${tool.id.name}') ??
    LocalService(
      id: 'seo.${tool.id.name}',
      name: tool.name,
      port: tool.port ?? 0,
      group: LocalServiceGroup.seo,
      runner: LocalServiceRunner.docker,
      runnerName: 'brainiac-seo-${tool.id.name}',
      pagePath: '/',
    );

/// «Apri»: a local SEO service inside the app, in the page every local
/// service shares ([LocalWebScreen]). Only the service's loopback address
/// opens.
class SeoWebScreen extends StatelessWidget {
  const SeoWebScreen({super.key, required this.tool, this.makeView});

  final SeoTool tool;

  /// For the tests: a fake view instead of WebKit.
  final EmbeddedWebView Function()? makeView;

  @override
  Widget build(BuildContext context) => LocalWebScreen(
    service: seoLocalService(tool),
    url: tool.localUrl,
    makeView: makeView,
  );
}
