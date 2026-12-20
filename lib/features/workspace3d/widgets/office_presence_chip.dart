import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../routes/app_routes.dart';
import '../providers/office_headline_provider.dart';
import '../render/room_counters.dart';
import 'office_overlay.dart' show presenceColor, presenceIcon;

/// The office outside the room: a chip in the dashboard's header that says
/// who waits for the person, who stopped, or who is at work, and opens the
/// room on that agent's Scheda.
///
/// It is there only when there is something to say: in peace the header
/// keeps its room. It watches [officeHeadlineProvider] alone, which changes
/// on the passages and never with the model's phase or the steps, so it
/// does not rebuild at the pace of the tokens. A new passage — not the
/// first read — is said once to Orca, and only while the chip's page is
/// the one on screen (the room, above, says its own).
class OfficePresenceChip extends ConsumerWidget {
  /// A narrower header: the name gets less room, the state stays whole.
  final bool compact;

  /// A header with no room for a name: the sign and the short state
  /// («ti aspetta», «2 ti aspettano»), the whole sentence in the Tooltip
  /// and for Orca.
  final bool narrow;

  const OfficePresenceChip({
    super.key,
    this.compact = false,
    this.narrow = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    assert(() {
      RoomCounters.officeChipBuilds++;
      return true;
    }());
    ref.listen(officeHeadlineProvider, (before, next) {
      if (next == null) return;
      // Un passaggio è chi, che cosa e quanti ti aspettano: il nome che
      // arriva con la lettura dei sottoagenti («gameplay» → «Gameplay»), o
      // un compito che comincia accanto a chi ti aspetta, non lo sono.
      if (before != null &&
          before.agent == next.agent &&
          before.kind == next.kind &&
          before.needsYou == next.needsYou) {
        return;
      }
      final words = officeHeadlineWords(next);
      if (!(ModalRoute.isCurrentOf(context) ?? true)) return;
      final view = View.maybeOf(context);
      if (view == null) return;
      unawaited(
        SemanticsService.sendAnnouncement(view, '$words.', TextDirection.ltr),
      );
    });
    final h = ref.watch(officeHeadlineProvider);
    if (h == null) return const SizedBox.shrink();
    final tint = presenceColor(h.kind);
    void open() => Navigator.of(
      context,
    ).pushNamed(AppRoutes.workspace3d, arguments: h.agent);
    const style = TextStyle(color: Colors.white, fontSize: 12);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Tooltip(
        message: narrow
            ? '${officeHeadlineWords(h)}: apri la sua Scheda nell\'ufficio'
            : 'Apri la sua Scheda nell\'ufficio',
        child: Semantics(
          key: const ValueKey('dashboard.office'),
          button: true,
          label: officeHeadlineWords(h),
          excludeSemantics: true,
          onTap: open,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: open,
              borderRadius: BorderRadius.circular(12),
              child: Ink(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: tint.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: tint.withValues(alpha: 0.5)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(presenceIcon(h.kind), size: 14, color: tint),
                    const SizedBox(width: 6),
                    // Il nome si accorcia, lo stato mai: è lui che dice
                    // perché il chip c'è.
                    if (!narrow) ...[
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: compact ? 96 : 150,
                        ),
                        child: Text(
                          h.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: style.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                      const SizedBox(width: 4),
                    ],
                    Text(
                      narrow ? officeHeadlineShort(h) : officeHeadlineState(h),
                      maxLines: 1,
                      style: style.copyWith(
                        color: Colors.white.withValues(alpha: 0.8),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
