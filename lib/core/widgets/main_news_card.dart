import 'package:material_ui/material_ui.dart';

import '../app_update/app_update.dart';
import '../app_update/main_news.dart';
import '../l10n/l10n.dart';
import '../theme/app_icons.dart';
import 'cosmic/cosmic_backdrop.dart';

/// Le pull request già nel main e non ancora in [version]: quante, le ultime
/// [shown], e come riceverle. Non promette un pacchetto: su Stabile offre di
/// passare alla Beta, su Beta dice che si sta preparando. Usata dal dialogo
/// di chiusura e da Impostazioni → Sistema → «AGGIORNAMENTI».
class MainNewsCard extends StatelessWidget {
  const MainNewsCard({
    super.key,
    required this.news,
    required this.version,
    required this.channel,
    this.onChooseBeta,
    this.onOpen,
  });

  final MainNews news;

  /// La versione a cui mancano: quella offerta o, senza offerta, quella che
  /// gira.
  final String version;

  final UpdateChannel channel;
  final VoidCallback? onChooseBeta;
  final VoidCallback? onOpen;

  /// Quanti titoli si mostrano: il dialogo deve stare in una finestra piccola.
  static const shown = 3;

  static const betaKey = ValueKey('main-news-beta');

  static final _note = TextStyle(
    color: Colors.white.withValues(alpha: 0.72),
    fontSize: 12.5,
    height: 1.35,
  );

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final titled = [
      for (final p in news.pulls)
        if (p.title.isNotEmpty) p,
    ];
    final listed = titled.take(shown).toList();
    final more = news.count - listed.length;
    final stable = channel == UpdateChannel.stable;
    final button = TextButton.styleFrom(
      foregroundColor: Colors.white,
      minimumSize: const Size(0, 40),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    );
    return Semantics(
      container: true,
      liveRegion: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Neon.periwinkle.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Neon.periwinkle.withValues(alpha: 0.40)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const ExcludeSemantics(
                    child: Padding(
                      padding: EdgeInsets.only(top: 1, right: 10),
                      child: Icon(
                        AppIcons.gitBranch,
                        size: 17,
                        color: Neon.periwinkle,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      t.updMainTitle(news.count, version),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        height: 1.3,
                      ),
                    ),
                  ),
                ],
              ),
              for (final p in listed)
                Padding(
                  padding: const EdgeInsets.only(left: 27, top: 4),
                  child: Text(
                    '#${p.number} · ${p.title}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: _note.copyWith(
                      color: Colors.white.withValues(alpha: 0.88),
                    ),
                  ),
                ),
              if (listed.isNotEmpty && more > 0)
                Padding(
                  padding: const EdgeInsets.only(left: 27, top: 4),
                  child: Text(t.updMainMore(more), style: _note),
                ),
              Padding(
                padding: const EdgeInsets.only(left: 27, top: 8),
                child: Text(
                  stable ? t.updMainHowStable : t.updMainHowBeta,
                  style: _note,
                ),
              ),
              const SizedBox(height: 4),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                children: [
                  if (onOpen != null)
                    TextButton.icon(
                      onPressed: onOpen,
                      style: button,
                      icon: const Icon(AppIcons.externalLink, size: 15),
                      label: Text(t.updMainOpen),
                    ),
                  if (stable && onChooseBeta != null)
                    OutlinedButton(
                      key: betaKey,
                      onPressed: onChooseBeta,
                      style: button.copyWith(
                        side: const WidgetStatePropertyAll(
                          BorderSide(color: Neon.periwinkle),
                        ),
                      ),
                      child: Text(t.updMainChooseBeta),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
