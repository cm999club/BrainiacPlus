import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_icons.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../../dashboard/widgets/hud/jarvis_core.dart' show JarvisCore;
import '../office/presence.dart';
import '../office/rename_offers.dart';
import '../render/room_counters.dart';
import 'button_tip.dart';

/// One agent of the office as the overlay shows it: its workstation, its
/// name, what the office calls it (`officeLabels`: the name, or «‹name› ·
/// ‹progetto›» when two drawn workstations share it) and how it stands
/// right now. The voice keeps to [name].
typedef OfficeMember = ({
  String entityId,
  String name,
  String label,
  AgentPresence presence,
});

/// [members] in the order the strip shows them: who wants the person
/// first ([officeUrgency]), then by label. Tab follows this order.
List<OfficeMember> officeOrder(Iterable<OfficeMember> members) =>
    [...members]..sort((a, b) {
      final by = officeUrgency(a.presence).compareTo(officeUrgency(b.presence));
      return by != 0 ? by : a.label.compareTo(b.label);
    });

/// The widest a name gets on a tag or a chip: past it the name is cut,
/// never the state beside it.
const double kOfficeNameWidth = 120;

/// About how far a tag reaches either side of its anchor, and how tall it
/// is: a name of [kOfficeNameWidth], its state and glyph, at 11 px.
const double kTagHalfWidth = 120;
const double kTagHeight = 24;

/// Where the readout inside the Core (BRAINIAC, the count, PRONTO) sits on
/// screen for a Core of [size] centred at [centre]; null when the Core is
/// too small to show it ([JarvisCore.readoutMinSize]). The words shrink
/// with the sphere below [JarvisCore.readoutFullSize], and so does this.
Rect? coreReadoutRect(Offset centre, double size) {
  if (size < JarvisCore.readoutMinSize) return null;
  final k = size >= JarvisCore.readoutFullSize
      ? 1.0
      : size / JarvisCore.readoutFullSize;
  return Rect.fromCenter(center: centre, width: 120 * k, height: 64 * k);
}

/// Where a tag anchored (bottom centre) at [at] goes so it never covers
/// the Core's [readout]: unchanged when it is clear, else just below the
/// readout ([below]: the tag hangs from [at]) when the anchor is under the
/// Core's centre — a station in front of the Core — or just above it.
({Offset at, bool below}) tagClearOf(Offset at, Rect? readout) {
  if (readout == null) return (at: at, below: false);
  final tag = Rect.fromLTRB(
    at.dx - kTagHalfWidth,
    at.dy - kTagHeight,
    at.dx + kTagHalfWidth,
    at.dy,
  );
  if (!tag.overlaps(readout)) return (at: at, below: false);
  return at.dy >= readout.center.dy
      ? (at: Offset(at.dx, readout.bottom + 4), below: true)
      : (at: Offset(at.dx, readout.top - 4), below: false);
}

/// The sign of each state (spec, «Dati derivati»): never the colour alone,
/// always with [presenceWords].
IconData presenceIcon(PresenceKind kind) => switch (kind) {
  PresenceKind.free => AppIcons.officeFree,
  PresenceKind.queued => AppIcons.officeQueued,
  PresenceKind.working => AppIcons.officeWorking,
  PresenceKind.waitingForChat => AppIcons.hourglass,
  PresenceKind.needsYou => AppIcons.hand,
  PresenceKind.done => AppIcons.checkCircle,
  PresenceKind.failed => AppIcons.xCircle,
  PresenceKind.unreadable || PresenceKind.orphan => AppIcons.officeSeat,
};

/// The tint of a state's sign: violet at work, amber when it needs you,
/// green and red for the outcomes, quiet otherwise.
Color presenceColor(PresenceKind kind) => switch (kind) {
  PresenceKind.working => HudTheme.violetSoft,
  PresenceKind.needsYou || PresenceKind.waitingForChat => HudTheme.amber,
  PresenceKind.done => HudTheme.ok,
  PresenceKind.failed => HudTheme.danger,
  _ => Colors.white.withValues(alpha: 0.6),
};

/// The sign on a tag, a chip and the Scheda: the hand when another task of
/// the agent waits for you ([AgentPresence.alsoNeedsYou]), as «Serve te»
/// leads its words; else the sign of its state. The body and its ring keep
/// the state's own tint: it is true that it works.
IconData presenceGlyph(AgentPresence p) =>
    p.alsoNeedsYou > 0 ? AppIcons.hand : presenceIcon(p.kind);

/// The tint that goes with [presenceGlyph].
Color presenceGlyphColor(AgentPresence p) =>
    p.alsoNeedsYou > 0 ? HudTheme.amber : presenceColor(p.kind);

/// What Orca reads for [m]: the label, a comma, the full state.
String memberLabel(OfficeMember m) =>
    '${m.label}, ${presenceWords(m.presence)}';

/// The whole sentence of [m], in the Tooltip of its tag and chip.
String memberTooltip(OfficeMember m) =>
    '${m.label} · ${presenceWords(m.presence)}';

/// The name (cut past [kOfficeNameWidth]) and the short state, never cut:
/// two texts in one row. [semantics] is what the name's text says to Orca
/// when the row has no label of its own; the state's text stays out.
Widget _nameAndState(OfficeMember m, double fontSize, {String? semantics}) {
  final style = TextStyle(color: Colors.white, fontSize: fontSize);
  return Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Flexible(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: kOfficeNameWidth),
          child: Text(
            m.label,
            semanticsLabel: semantics,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style,
          ),
        ),
      ),
      ExcludeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              ' · ',
              style: style.copyWith(color: Colors.white.withValues(alpha: 0.6)),
            ),
            Text(
              presenceShort(m.presence),
              maxLines: 1,
              softWrap: false,
              style: style,
            ),
          ],
        ),
      ),
    ],
  );
}

/// The name tag over a workstation: name and state, a button that opens
/// the agent's card.
class OfficeTag extends StatelessWidget {
  final OfficeMember member;
  final VoidCallback onOpen;

  const OfficeTag({super.key, required this.member, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    assert(() {
      RoomCounters.tagBuilds++;
      return true;
    }());
    final p = member.presence;
    return Semantics(
      container: true,
      button: true,
      label: memberLabel(member),
      onTap: onOpen,
      excludeSemantics: true,
      child: Tooltip(
        message: memberTooltip(member),
        excludeFromSemantics: true,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onOpen,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: HudTheme.background.withValues(alpha: 0.85),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: presenceGlyphColor(p).withValues(alpha: 0.6),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    presenceGlyph(p),
                    size: 12,
                    color: presenceGlyphColor(p),
                  ),
                  const SizedBox(width: 5),
                  Flexible(child: _nameAndState(member, 11)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The live words over an object bound with `labelText`: the reading in
/// words (`bindingWords`, «CPU 40 %»), with its sign. Orca reads the words
/// as they are; they change only when the bucket does, never at every
/// reading. Not a button: a tap goes through to the room below.
///
/// The same look carries the person's own words over an object (a
/// `Label3d`, «Scritta…»), with its own sign ([icon]) and border ([tone]),
/// so a live reading and a written label are never told apart by colour
/// alone.
class LiveLabel extends StatelessWidget {
  final String words;
  final IconData icon;
  final Color tone;

  const LiveLabel({
    super.key,
    required this.words,
    this.icon = AppIcons.activity,
    this.tone = HudTheme.accent,
  });

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    label: words,
    excludeSemantics: true,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 220),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: HudTheme.background.withValues(alpha: 0.85),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: tone.withValues(alpha: 0.5)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 11, color: tone),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                words,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 11),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// What the banner says of a rename: the question, and the honest line on
/// what does not follow. The old agent is named by the name the person
/// knew (`AgentRename.fromLabel`), never by its file's id when the name is
/// there.
String renameQuestion(RenameOffer offer, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).w3RenameQuestion(
      offer.rename.fromLabel,
      offer.rename.toName,
    );

String renameCaveat(RenameOffer offer, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).w3RenameCaveat(offer.rename.fromLabel);

/// Why the workstation cannot follow now, when it cannot: another
/// workstation on the new name, or a task of the old agent still in the
/// queue (once moved, the office could no longer show or stop it).
String? renameBlockedWords(RenameOffer offer, {AppLocalizations? l10n}) {
  final t = l10n ?? italianL10n;
  if (offer.blockedBy != null) {
    return t.w3RenameBlockedTaken(offer.rename.toName);
  }
  if (offer.busy) {
    return t.w3RenameBlockedBusy(offer.rename.fromLabel);
  }
  return null;
}

/// Over the strip «Ufficio», after a subagent was renamed: move its
/// workstation too (one op of the person, Ctrl+Z undoes it) or not. The
/// question on the left, «[Non spostarla] [Sposta la postazione]» on the
/// right, as in the room's dialogs. A workstation that cannot follow now
/// keeps «Sposta la postazione» off, with the same words, and says why in
/// an amber line under the question, in place of the caveat on what would
/// not follow (*Scelta di Claude su delega (2026-11-13)*: the caveat is
/// about a move that cannot happen yet, and two banners must leave room
/// for the Scheda at 1000 × 700). [noFocus] is the focus of «Non
/// spostarla»: the room moves the focus there when the banner before it
/// goes away.
class OfficeRenameBanner extends StatelessWidget {
  final RenameOffer offer;
  final VoidCallback onMove;
  final VoidCallback onNo;
  final FocusNode? noFocus;

  const OfficeRenameBanner({
    super.key,
    required this.offer,
    required this.onMove,
    required this.onNo,
    this.noFocus,
  });

  @override
  Widget build(BuildContext context) {
    final id = offer.entityId;
    final blocked = renameBlockedWords(offer, l10n: context.l10n);
    final caveat = TextStyle(
      color: Colors.white.withValues(alpha: 0.8),
      fontSize: 12,
      height: 1.3,
    );
    final words = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          renameQuestion(offer, l10n: context.l10n),
          style: const TextStyle(
            color: Colors.white,
            fontSize: 13,
            fontWeight: FontWeight.w600,
            height: 1.3,
          ),
        ),
        // Spostare adesso non si può: conta il perché, non cosa non
        // seguirebbe lo spostamento (torna quando si potrà).
        if (blocked == null)
          Text(renameCaveat(offer, l10n: context.l10n), style: caveat)
        else
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(top: 2),
                  child: Icon(
                    AppIcons.warning,
                    size: 13,
                    color: HudTheme.amber,
                  ),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    blocked,
                    key: ValueKey('workspace3d.rename.blocked.$id'),
                    style: const TextStyle(
                      color: HudTheme.amber,
                      fontSize: 12,
                      height: 1.3,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
    final buttons = OverflowBar(
      spacing: 8,
      overflowSpacing: 6,
      overflowAlignment: OverflowBarAlignment.end,
      children: [
        TextButton(
          key: ValueKey('workspace3d.rename.no.$id'),
          focusNode: noFocus,
          onPressed: onNo,
          style: TextButton.styleFrom(
            foregroundColor: Colors.white.withValues(alpha: 0.85),
            visualDensity: VisualDensity.compact,
          ),
          child: Text(
            context.l10n.w3DontMove,
            semanticsLabel: context.l10n.w3LeaveStationWith(
              offer.rename.fromLabel,
            ),
          ),
        ),
        buttonTip(
          blocked,
          FilledButton.icon(
            key: ValueKey('workspace3d.rename.move.$id'),
            onPressed: offer.canFollow ? onMove : null,
            // Basso come la barra: due banner sopra la striscia lasciano
            // posto alla Scheda anche a 1000 × 700.
            style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
            icon: const Icon(AppIcons.officeMove, size: 16),
            label: Text(context.l10n.w3MoveStation),
          ),
        ),
      ],
    );
    return Semantics(
      container: true,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
        decoration: BoxDecoration(
          color: HudTheme.background.withValues(alpha: 0.94),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: HudTheme.amber.withValues(alpha: 0.6)),
        ),
        child: LayoutBuilder(
          builder: (context, box) {
            const sign = Padding(
              padding: EdgeInsets.only(top: 2, right: 8),
              child: Icon(
                AppIcons.officeRelink,
                size: 16,
                color: HudTheme.amber,
              ),
            );
            // Sotto i 1000 px le parole prendono tutta la riga e i pulsanti
            // vanno sotto: accanto ai pulsanti andrebbero a capo tre volte,
            // e il banner alzerebbe la Scheda sopra di sé.
            if (box.maxWidth < 1000) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      sign,
                      Expanded(child: words),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Align(alignment: Alignment.centerRight, child: buttons),
                ],
              );
            }
            return Row(
              children: [
                sign,
                Expanded(child: words),
                const SizedBox(width: 12),
                buttons,
              ],
            );
          },
        ),
      ),
    );
  }
}

/// The strip «Ufficio» under the room: the room's accessible twin, one
/// chip per agent with the same words and sign, reached with Tab and
/// opened with Invio.
class OfficeStrip extends StatelessWidget {
  final List<OfficeMember> members;
  final ValueChanged<String> onOpen;

  /// The focus of each chip, by workstation: the room moves the focus to
  /// one when a rename banner over the strip goes away.
  final FocusNode? Function(String entityId)? focusOf;

  const OfficeStrip({
    super.key,
    required this.members,
    required this.onOpen,
    this.focusOf,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      label: context.l10n.w3Office,
      child: Row(
        children: [
          ExcludeSemantics(
            child: Text(
              context.l10n.w3OfficeCaps,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.6),
                fontSize: 11,
                letterSpacing: 1.2,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final m in members)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: _chip(m),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// A real button for Orca: its own node keeps focusable, enabled and the
  /// focus action, so the chip Tab reaches is the one read. The words are
  /// the label's, «nome, stato» as on the tag; no wrapper that drops them.
  Widget _chip(OfficeMember m) {
    final p = m.presence;
    final button = TextButton.icon(
      key: ValueKey('workspace3d.office.${m.entityId}'),
      focusNode: focusOf?.call(m.entityId),
      onPressed: () => onOpen(m.entityId),
      style: TextButton.styleFrom(
        backgroundColor: HudTheme.background.withValues(alpha: 0.85),
        foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        minimumSize: const Size(0, 30),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: presenceGlyphColor(p).withValues(alpha: 0.5)),
        ),
      ),
      icon: Icon(presenceGlyph(p), size: 14, color: presenceGlyphColor(p)),
      label: _nameAndState(m, 12, semantics: memberLabel(m)),
    );
    return Tooltip(
      message: memberTooltip(m),
      excludeFromSemantics: true,
      child: button,
    );
  }
}
