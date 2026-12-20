/// Il corpo di un agente a parole: le etichette dell'editor «Corpo…» e la
/// frase che Orca legge sull'anteprima. Una tabella sola per ogni scelta
/// chiusa di [BodySpec]: le frasi stanno negli ARB (`bw*`), e senza
/// [AppLocalizations] le funzioni rispondono in italiano.
library;

import 'package:brainiac_plus/core/l10n/l10n.dart';

import '../scene/components.dart';
import 'body_spec.dart';

String archetypeName(BodyArchetype a, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).bwArchetype(a.name);

String headName(BodyHead h, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).bwHead(h.name);

String accessoryName(BodyAccessory a, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).bwAccessory(a.name);

String deskName(DeskStyle d, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).bwDesk(d.name);

/// Il nome di un colore del tema, come lo dice la stanza.
String hudTokenName(HudToken t, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).bwToken(t.name);

/// La statura in percentuale dell'ingombro: «90 %».
String statureName(double stature) => '${(stature * 100).round()} %';

/// Tutto il corpo in una frase: «Robot, testa a visiera, indaco e viola
/// con accento corallo, cuffie e antenna, alto 90 %, scrivania console».
String bodyWords(BodySpec body, DeskStyle desk, {AppLocalizations? l10n}) {
  final t = l10n ?? italianL10n;
  final accessories = [
    for (final a in body.sortedAccessories)
      accessoryName(a, l10n: t).toLowerCase(),
  ];
  return [
    archetypeName(body.archetype, l10n: t),
    t.bwHeadOf(headName(body.head, l10n: t).toLowerCase()),
    t.bwColors(
      hudTokenName(body.primary, l10n: t),
      hudTokenName(body.secondary, l10n: t),
      hudTokenName(body.accent, l10n: t),
    ),
    accessories.isEmpty ? t.bwNoAccessories : accessories.join(t.bwAnd),
    t.bwTall(statureName(body.stature)),
    t.bwDeskOf(deskName(desk, l10n: t).toLowerCase()),
  ].join(', ');
}
