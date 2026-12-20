import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../features/dashboard/widgets/hud/hud_theme.dart';
import '../l10n/l10n.dart';
import '../services/service_logo.dart';
import '../theme/app_icons.dart';
import 'service_mark.dart';

/// One paragraph of an [InfoDialog]: an optional [icon] and [heading], then
/// [body].
class InfoSection {
  const InfoSection({this.icon, this.heading, required this.body});

  final IconData? icon;
  final String? heading;
  final String body;
}

/// A link at the foot of an [InfoDialog], opened in the browser.
class InfoLink {
  const InfoLink({required this.label, required this.url});

  final String label;
  final Uri url;
}

/// The «(i)» next to a title: a small button that opens an [InfoDialog]
/// saying what the part of the app does, what it touches and what it never
/// does. The user asked for it on 2026-12-06, wherever git and GitHub are
/// used («dettagli popup/dialog informativi (i)»).
class InfoButton extends StatelessWidget {
  const InfoButton({
    super.key,
    required this.title,
    required this.sections,
    this.logos = const [],
    this.links = const [],
    this.size = 16,
    this.openUrl,
  });

  final String title;
  final List<InfoSection> sections;

  /// The official logos drawn beside the dialog's title.
  final List<ServiceLogo> logos;
  final List<InfoLink> links;
  final double size;

  /// Opens a link; the browser when null. A seam for tests.
  final Future<bool> Function(Uri)? openUrl;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: () => showInfoDialog(
        context,
        title: title,
        sections: sections,
        logos: logos,
        links: links,
        openUrl: openUrl,
      ),
      icon: Icon(AppIcons.info, size: size),
      color: Colors.white.withValues(alpha: 0.55),
      tooltip: context.l10n.infoTooltip(title),
      padding: EdgeInsets.zero,
      constraints: BoxConstraints(minWidth: size + 14, minHeight: size + 14),
    );
  }
}

/// Opens the [InfoDialog] of an [InfoButton].
Future<void> showInfoDialog(
  BuildContext context, {
  required String title,
  required List<InfoSection> sections,
  List<ServiceLogo> logos = const [],
  List<InfoLink> links = const [],
  Future<bool> Function(Uri)? openUrl,
}) => showDialog<void>(
  context: context,
  builder: (_) => InfoDialog(
    title: title,
    sections: sections,
    logos: logos,
    links: links,
    openUrl: openUrl,
  ),
);

/// What an [InfoButton] opens: the title with its logos, the sections one
/// under the other, the links, «Chiudi».
class InfoDialog extends StatelessWidget {
  const InfoDialog({
    super.key,
    required this.title,
    required this.sections,
    this.logos = const [],
    this.links = const [],
    this.openUrl,
  });

  final String title;
  final List<InfoSection> sections;
  final List<ServiceLogo> logos;
  final List<InfoLink> links;
  final Future<bool> Function(Uri)? openUrl;

  Future<void> _open(InfoLink link) async {
    final open =
        openUrl ??
        (Uri uri) => launchUrl(uri, mode: LaunchMode.externalApplication);
    await open(link.url);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const ValueKey('info.dialog'),
      title: Row(
        children: [
          if (logos.isNotEmpty) ServiceMark(logos: logos, size: 26, gap: 10),
          Expanded(child: Text(title)),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (i, s) in sections.indexed) ...[
                if (i > 0) const SizedBox(height: 12),
                _SectionView(s),
              ],
              if (links.isNotEmpty) ...[
                const SizedBox(height: 14),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final link in links)
                      TextButton.icon(
                        onPressed: () => _open(link),
                        icon: const Icon(AppIcons.externalLink, size: 14),
                        label: Text(link.label),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('info.close'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.commonClose),
        ),
      ],
    );
  }
}

class _SectionView extends StatelessWidget {
  const _SectionView(this.section);

  final InfoSection section;

  @override
  Widget build(BuildContext context) {
    final heading = section.heading;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (section.icon != null) ...[
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(section.icon, size: 15, color: HudTheme.violet),
          ),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (heading != null)
                Text(
                  heading,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              if (heading != null) const SizedBox(height: 2),
              Text(
                section.body,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.45,
                  color: Theme.of(
                    context,
                  ).colorScheme.onSurface.withValues(alpha: 0.75),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
