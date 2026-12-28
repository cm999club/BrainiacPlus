import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/google/google_product.dart';
import 'google/google_parts.dart' show GoogleArt;

import '../../core/l10n/l10n.dart';
import '../../core/local_services/local_services.dart' show kLocalServices;
import '../../core/services/github/gh_client.dart';
import '../../core/services/service_logo.dart';
import '../../core/theme/app_icons.dart';
import '../../core/whatsapp/whatsapp_link.dart' show WhatsappStep;
import '../../core/widgets/service_mark.dart';
import '../dashboard/widgets/hud/hud_theme.dart';
import 'connections_screen.dart' show ConnectionsSection;
import 'echo/echo_hub.dart' show echoHubProvider;
import 'github_app_login.dart' show githubAppTokenProvider;
import 'dependencies/dependencies_providers.dart';
import 'external_tools/external_tools_providers.dart'
    show externalToolNewsCountProvider;
import 'google/google_parts.dart' show googleStatus;
import 'google/google_providers.dart'
    show googleHealthProvider, googleStepProvider;
import 'instagram/instagram_providers.dart' show instagramLinkProvider;
import 'instagram/instagram_publisher.dart' show instagramPublisherProvider;
import 'instagram/instagram_words.dart' show instagramStatus;
import 'local_services/local_services_section.dart'
    show localServicesUpCountProvider;
import 'seo/seo_providers.dart' show seoReadyCountProvider;
import 'whatsapp/whatsapp_providers.dart' show whatsappHubStepProvider;

/// Come si presenta una parte di «Connessioni»: il segno, il nome e la
/// frase sotto. Una regola sola per il pannello di Connessioni e per la
/// griglia INTEGRAZIONI di Impostazioni → Strumenti.
({Widget mark, String title, String subtitle}) connectionPartFace(
  BuildContext context,
  ConnectionsSection s, {
  double scale = 1,
}) {
  final l10n = context.l10n;
  // The light theme's page is indigo and violet itself: marks of those
  // colours vanish on it.
  final light = Theme.of(context).brightness == Brightness.light;
  return switch (s) {
    ConnectionsSection.github => (
      mark: ServiceMark(logos: const [ServiceLogo.github], size: 30 * scale),
      title: l10n.cnSecGithub,
      subtitle: l10n.cnSecGithubSub,
    ),
    ConnectionsSection.whatsapp => (
      mark: ServiceMark(logos: const [ServiceLogo.whatsApp], size: 28 * scale),
      title: l10n.waTitle,
      subtitle: l10n.waWhere,
    ),
    ConnectionsSection.instagram => (
      mark: ServiceMark(logos: const [ServiceLogo.instagram], size: 28 * scale),
      title: l10n.igTitle,
      subtitle: l10n.igSub,
    ),
    ConnectionsSection.google => (
      mark: GoogleArt(kGoogleG, size: 28 * scale),
      title: l10n.gglTitle,
      subtitle: l10n.gglSub,
    ),
    ConnectionsSection.echo => (
      mark: Icon(AppIcons.speaker, size: 26 * scale, color: HudTheme.accent),
      title: l10n.echoTitle,
      subtitle: l10n.echoSub,
    ),
    ConnectionsSection.seo => (
      mark: Icon(
        AppIcons.search,
        size: 26 * scale,
        color: light ? Colors.white : HudTheme.violetSoft,
      ),
      title: l10n.seoTitle,
      subtitle: l10n.seoSub,
    ),
    ConnectionsSection.localServices => (
      mark: Icon(
        AppIcons.network,
        size: 26 * scale,
        color: light ? Colors.white : HudTheme.indigo,
      ),
      title: l10n.lsTitle,
      subtitle: l10n.lsSub,
    ),
    ConnectionsSection.dependencies => (
      mark: Icon(
        AppIcons.listChecks,
        size: 26 * scale,
        color: light ? Colors.white : HudTheme.accent,
      ),
      title: l10n.depTitle,
      subtitle: l10n.depSub,
    ),
    ConnectionsSection.externalTools => (
      mark: Icon(
        AppIcons.apps,
        size: 26 * scale,
        color: light ? Colors.white : HudTheme.violetSoft,
      ),
      title: l10n.extTitle,
      subtitle: l10n.extSub,
    ),
    ConnectionsSection.mcpServers => (
      mark: ServiceMark(logos: const [ServiceLogo.mcp], size: 28 * scale),
      title: l10n.cnSecMcp,
      subtitle: l10n.cnSecMcpSub,
    ),
    ConnectionsSection.assistants => (
      mark: ServiceMark(
        logos: const [ServiceLogo.claude, ServiceLogo.chatGpt],
        size: 26 * scale,
        gap: 6,
      ),
      title: l10n.cnSecAssistants,
      subtitle: l10n.cnSecAssistantsSub,
    ),
  };
}

/// Il grigio di «non ancora» o «spento»: né verde né ambra.
Color get _quiet => Colors.white.withValues(alpha: 0.5);

/// Lo stato di una parte che si legge da sola, senza la pagina di
/// Connessioni intorno: GitHub, WhatsApp, Instagram, Google, Echo, SEO e
/// Servizi locali. Per le
/// altre due (Server MCP e Assistenti, che hanno bisogno del binario e
/// delle ricette della pagina) `null`.
(String, Color)? connectionPartStatus(WidgetRef ref, ConnectionsSection s) {
  final l10n = ref.context.l10n;
  switch (s) {
    case ConnectionsSection.github:
      // L'accesso dell'app prima, poi il gh di sistema.
      final appToken = ref.watch(githubAppTokenProvider);
      final gh = ref.watch(ghAuthProvider).valueOrNull;
      return appToken != null
          ? (l10n.cnGhAppOn(appToken.login), HudTheme.ok)
          : gh?.activeLogin != null
          ? (l10n.cnGhCliOnly(gh!.activeLogin!), HudTheme.amber)
          : gh == null
          ? (l10n.cnChecking, Colors.white.withValues(alpha: 0.4))
          : (l10n.cnGhNone, HudTheme.amber);
    case ConnectionsSection.whatsapp:
      // Collegato solo quando OpenWA dice che la sessione è pronta.
      return switch (ref.watch(whatsappHubStepProvider).valueOrNull) {
        null => (l10n.cnChecking, _quiet),
        WhatsappStep.ready => (l10n.waStatusLinked, HudTheme.ok),
        _ => (l10n.waStatusTodo, HudTheme.amber),
      };
    case ConnectionsSection.instagram:
      // Quello che la pagina ha già letto: il pannello non chiede niente
      // alla rete.
      return instagramStatus(
        l10n,
        ref.watch(instagramLinkProvider),
        leaving: ref.watch(
          instagramPublisherProvider.select((j) => j?.leaving),
        ),
      );
    case ConnectionsSection.google:
      // L'ultimo controllo, se la pagina ne ha fatto uno: il pannello non
      // chiede niente alla rete.
      return googleStatus(
        l10n,
        ref.watch(googleStepProvider),
        ref.watch(googleHealthProvider).health,
      );
    case ConnectionsSection.echo:
      final echos = ref.watch(echoHubProvider);
      final up = echos.where((e) => e.online).length;
      return echos.isEmpty
          ? (l10n.echoStatusNone, _quiet)
          : (
              l10n.echoStatusUp(up, echos.length),
              up == echos.length ? HudTheme.ok : HudTheme.amber,
            );
    case ConnectionsSection.seo:
      return switch (ref.watch(seoReadyCountProvider)) {
        0 => (l10n.seoReadyCount(0), _quiet),
        final n => (l10n.seoReadyCount(n), HudTheme.ok),
      };
    case ConnectionsSection.localServices:
      return switch (ref.watch(localServicesUpCountProvider)) {
        null => (l10n.cnChecking, _quiet),
        final n => (
          l10n.lsUpCount(n, kLocalServices.length),
          n > 0 ? HudTheme.ok : _quiet,
        ),
      };
    case ConnectionsSection.dependencies:
      final all = ref.watch(dependencyStatesProvider);
      final here = all.where((d) => d.present).length;
      final lacking = all.any((d) => d.dependency.basic && !d.present);
      return (
        here == all.length ? l10n.depAllHere : l10n.depHere(here, all.length),
        lacking ? HudTheme.amber : HudTheme.ok,
      );
    case ConnectionsSection.externalTools:
      // Solo quello che si è già chiesto ai registri: il pannello non
      // chiede niente alla rete.
      return switch (ref.watch(externalToolNewsCountProvider)) {
        null => (l10n.extNotChecked, _quiet),
        0 => (l10n.extNoNews, HudTheme.ok),
        final n => (l10n.extNews(n), HudTheme.amber),
      };
    case ConnectionsSection.mcpServers:
    case ConnectionsSection.assistants:
      return null;
  }
}
