import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

import '../../../features/automation/services/automation_run_state.dart';
import '../../../features/dashboard/widgets/hud/hud_theme.dart';
import '../../utils/relative_future.dart';

/// Come sta la riga «Automazioni» detta in poco spazio: [variants] dalla più
/// lunga alla più corta (la riga sceglie la prima che ci sta), [spoken] per
/// chi la ascolta, [tone] il colore del pallino se ce n'è uno.
typedef SidebarAutomationsReadout = ({
  List<String> variants,
  String spoken,
  Color? tone,
});

/// Cosa dice la riga «Automazioni» dell'Isola aperta; null = niente.
///
/// Prima la cosa più urgente, col suo pallino: quelle da sistemare (rosso),
/// o le attive ferme da un blocco globale (ambra: «2 ferme»). Poi il resto,
/// finché ci sta: quante sono attive e quando parte la prossima («2 attive
/// · prossima 08:00»). Il colore non è mai da solo: accanto c'è sempre la
/// parola. A voce la storia è sempre intera.
///
/// Prima «da sistemare» prendeva tutta la riga: bastava un'ultima
/// esecuzione fallita perché sparissero le attive e la prossima, che la
/// pagina invece diceva.
SidebarAutomationsReadout? sidebarAutomationsReadout(
  AutomationsSummary summary,
  DateTime now, {
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  final next = summary.nextRun;
  final active = t.sbActive(summary.active);
  // Attive ma nessuna ha una prossima: le ferma l'autonomia o
  // l'interruttore generale, e la pagina dice quale.
  final stopped = summary.active > 0 && next == null
      ? t.sbStopped(summary.active)
      : null;

  if (summary.needsFix > 0) {
    final fix = t.sbNeedsFix(summary.needsFix);
    if (stopped != null) {
      return (
        variants: ['$fix · $stopped', fix],
        spoken: '$fix; ${t.sbBlocked(stopped)}',
        tone: HudTheme.danger,
      );
    }
    if (next == null) {
      return (variants: [fix], spoken: fix, tone: HudTheme.danger);
    }
    final when = _compactWhen(next, now, t);
    final spokenWhen = t.sbNext(formatWhen(next, now: now, l10n: t));
    return (
      variants: [
        if (summary.active > 0) '$fix · $active · $when',
        '$fix · $when',
        fix,
      ],
      spoken: summary.active > 0
          ? '$fix; $active, $spokenWhen'
          : '$fix; $spokenWhen',
      tone: HudTheme.danger,
    );
  }
  if (summary.active == 0) return null;
  if (stopped != null) {
    return (
      variants: [stopped],
      spoken: t.sbBlocked(stopped),
      tone: HudTheme.amber,
    );
  }
  final when = _compactWhen(next!, now, t);
  return (
    variants: ['$active · ${t.sbNext(when)}', '$active · $when', when],
    spoken: '$active, ${t.sbNext(formatWhen(next, now: now, l10n: t))}',
    tone: null,
  );
}

/// «08:00» oggi, «domani 08:00», «lun 09:00» entro la settimana, «12/11»
/// più in là; «tra 5 min» e «adesso» come li dice [formatWhen].
String _compactWhen(DateTime next, DateTime now, AppLocalizations t) {
  final full = formatWhen(next, now: now);
  if (full == 'adesso' || full.startsWith('tra ')) {
    return formatWhen(next, now: now, l10n: t);
  }
  final at = next.toLocal();
  final today = now.toLocal();
  final days = DateTime.utc(
    at.year,
    at.month,
    at.day,
  ).difference(DateTime.utc(today.year, today.month, today.day)).inDays;
  final clock = formatClock(at);
  return switch (days) {
    <= 0 => clock,
    1 => t.sbTomorrow(clock),
    <= 6 => '${t.sbWeekdayShort('${at.weekday}')} $clock',
    _ =>
      '${at.day.toString().padLeft(2, '0')}/'
          '${at.month.toString().padLeft(2, '0')}',
  };
}

/// La lettura a destra della riga: la variante più lunga che ci sta, e il
/// pallino quando c'è un tono.
class AutomationsReadout extends StatelessWidget {
  final SidebarAutomationsReadout readout;

  const AutomationsReadout({super.key, required this.readout});

  static final _style = TextStyle(
    color: Colors.white.withValues(alpha: 0.66),
    fontSize: 12,
    fontFeatures: const [FontFeature.tabularFigures()],
  );

  @override
  Widget build(BuildContext context) {
    final tone = readout.tone;
    final scaler = MediaQuery.textScalerOf(context);
    // Si misura con lo stile con cui il testo si disegna davvero, famiglia
    // del carattere compresa: misurato con quella di ripiego, sceglieva la
    // variante più corta anche dove la più lunga ci stava.
    final style = DefaultTextStyle.of(context).style.merge(_style);
    return Semantics(
      label: readout.spoken,
      child: ExcludeSemantics(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final room = constraints.maxWidth - (tone == null ? 0 : 13);
            final text = _longestThatFits(
              readout.variants,
              room,
              style,
              scaler,
            );
            return Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (tone != null) ...[
                  Container(
                    key: const ValueKey('auto.sidebar.dot'),
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: tone,
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Text(
                    text,
                    key: const ValueKey('auto.sidebar.readout'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _style,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  String _longestThatFits(
    List<String> variants,
    double room,
    TextStyle style,
    TextScaler scaler,
  ) {
    for (final variant in variants) {
      final painter = TextPainter(
        text: TextSpan(text: variant, style: style),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      final width = painter.width;
      painter.dispose();
      if (width <= room) return variant;
    }
    return variants.last;
  }
}
