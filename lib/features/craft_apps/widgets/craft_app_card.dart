import 'package:material_ui/material_ui.dart';

import 'craft_l10n.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../craft_colors.dart';
import '../craft_suite.dart';
import 'craft_app_logo.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Una delle app della suite: cosa fa, se è installata qui, e «Apri».
///
/// [extra] è il posto dei controlli che arrivano dopo (l'interruttore per
/// l'agente, il bottone del Launcher): si aggiungono alla stessa scheda
/// invece di farne una seconda per la stessa app.
class CraftAppCard extends StatefulWidget {
  final CraftApp app;

  /// Null quando non risulta installata.
  final CraftInstall? install;

  /// Perché «Apri» è spento, scritto sotto il bottone.
  final String? disabledReason;

  /// Null spegne il bottone.
  final VoidCallback? onOpen;

  final List<Widget> extra;

  /// L'elenco delle app installate non si è potuto leggere: [install] nulla
  /// vuol dire «non lo so», non «non c'è». La scheda lo dice e non suggerisce
  /// di installare un'app che potrebbe esserci già.
  final bool statusUnknown;

  /// L'icona dell'app sul disco (PNG), quando il Launcher o Flatpak ne hanno
  /// messa una.
  final String? iconPath;

  /// La versione nuova che il Launcher può installare.
  final String? update;

  const CraftAppCard({
    super.key,
    required this.app,
    this.install,
    this.disabledReason,
    this.onOpen,
    this.extra = const [],
    this.statusUnknown = false,
    this.iconPath,
    this.update,
  });

  @override
  State<CraftAppCard> createState() => _CraftAppCardState();
}

class _CraftAppCardState extends State<CraftAppCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final install = widget.install;
    final installed = install != null;
    final tint = craftAppColor(app);
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        // Sulla scheda stessa, non su chi la usa: i test e lo spool dei
        // comandi la trovano allo stesso modo in ogni pagina.
        key: ValueKey('craft-card-${app.id}'),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              tint.withValues(alpha: installed ? 0.10 : 0.04),
              Colors.white.withValues(alpha: 0.025),
            ],
          ),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: _hover
                ? tint.withValues(alpha: 0.55)
                : Colors.white.withValues(alpha: installed ? 0.14 : 0.07),
          ),
          boxShadow: [
            if (_hover)
              BoxShadow(
                color: tint.withValues(alpha: 0.18),
                blurRadius: 18,
                offset: const Offset(0, 6),
              ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                CraftAppLogo(
                  app: app,
                  iconPath: widget.iconPath,
                  size: 38,
                  dimmed: !installed,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              app.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white.withValues(
                                  alpha: installed ? 1 : 0.75,
                                ),
                                fontSize: 14.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (app.community) ...[
                            const SizedBox(width: 6),
                            Tooltip(
                              message: context.l10n.cafCommunityTip(
                                app.publisher ?? 'none',
                              ),
                              child: _Tag(
                                text: context.l10n.cafCommunity,
                                tone: HudTheme.violetSoft,
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        app.labelIn(context.l10n),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.6),
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            // Wrap, non Row: alla larghezza minima, o col testo ingrandito,
            // il bottone va a capo invece di traboccare dalla scheda.
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      // Detto a parole: un pallino colorato da solo non dice
                      // quale dei due stati è.
                      _Tag(
                        text: installed
                            ? _versionLabel(install)
                            : widget.statusUnknown
                            ? context.l10n.cafStatusUnknown
                            : context.l10n.cafNotInstalled,
                        tone: installed
                            ? HudTheme.ok
                            : widget.statusUnknown
                            ? HudTheme.amber
                            : Colors.white.withValues(alpha: 0.6),
                      ),
                      if (installed && app.kind == CraftAppKind.app)
                        _Tag(
                          text: install.kind == CraftInstallKind.appImage
                              ? 'AppImage'
                              : 'Flatpak',
                          tone: Colors.white.withValues(alpha: 0.6),
                        ),
                      if (widget.update != null)
                        _Tag(
                          key: ValueKey('craft-update-${app.id}'),
                          text: '${widget.update} disponibile',
                          tone: HudTheme.amber,
                        ),
                    ],
                  ),
                  OutlinedButton.icon(
                    key: ValueKey('craft-open-${app.id}'),
                    onPressed: widget.onOpen,
                    icon: const Icon(Icons.open_in_new, size: 15),
                    label: Text(context.l10n.commonOpen),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: HudTheme.accent,
                      // Spento: il nome resta leggibile. Il predefinito del
                      // tema è onSurface al 38%, grigio sul fondo scuro della
                      // pagina (nero, col tema chiaro) sotto il 4.5:1 che il
                      // resto della pagina rispetta; colora anche l'icona.
                      disabledForegroundColor: Colors.white.withValues(
                        alpha: 0.55,
                      ),
                      visualDensity: VisualDensity.compact,
                      side: BorderSide(
                        color: HudTheme.accent.withValues(
                          alpha: widget.onOpen == null ? 0.15 : 0.4,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (widget.disabledReason != null) ...[
              const SizedBox(height: 6),
              Text(
                widget.disabledReason!,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.6),
                  fontSize: 11.5,
                  height: 1.35,
                ),
              ),
            ],
            if (widget.extra.isNotEmpty) ...[
              const SizedBox(height: 10),
              ...widget.extra,
            ],
          ],
        ),
      ),
    );
  }
}

/// Flatpak può elencare un'app senza versione: meglio «installata» che una
/// «v» da sola.
String _versionLabel(CraftInstall install) =>
    install.version.isEmpty ? 'installata' : 'v${install.version}';

class _Tag extends StatelessWidget {
  final String text;
  final Color tone;

  const _Tag({super.key, required this.text, required this.tone});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: tone.withValues(alpha: 0.4)),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: tone,
          fontSize: 10,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
