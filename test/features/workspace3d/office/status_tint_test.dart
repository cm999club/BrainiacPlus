import 'package:brainiac_plus/features/workspace3d/office/presence.dart';
import 'package:brainiac_plus/features/workspace3d/office/status_tint.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('libera e in coda non tingono: il corpo resta quello scelto', () {
    expect(statusTintOf(PresenceKind.free), isNull);
    expect(statusTintOf(PresenceKind.queued), isNull);
  });

  test('ogni altro stato ha la sua tinta, e gli esiti i colori che il '
      'corpo non usa mai', () {
    expect(statusTintOf(PresenceKind.working), StatusTint.working);
    expect(statusTintOf(PresenceKind.waitingForChat), StatusTint.waiting);
    expect(statusTintOf(PresenceKind.needsYou), StatusTint.needsYou);
    expect(statusTintOf(PresenceKind.done), StatusTint.done);
    expect(statusTintOf(PresenceKind.failed), StatusTint.failed);
    expect(statusTintOf(PresenceKind.unreadable), StatusTint.absent);
    expect(statusTintOf(PresenceKind.orphan), StatusTint.absent);

    expect(StatusTint.needsYou.token, HudToken.amber);
    expect(StatusTint.done.token, HudToken.ok);
    expect(StatusTint.failed.token, HudToken.danger);
    for (final t in StatusTint.values) {
      expect(t.mix, inInclusiveRange(0.0, 1.0), reason: '$t');
      expect(t.emissive, inInclusiveRange(0.0, 1.0), reason: '$t');
    }
    // «Serve te» si vede più di «aspetta la chat», che è la stessa ambra.
    expect(StatusTint.needsYou.mix, greaterThan(StatusTint.waiting.mix));
  });

  test('la mappa per postazione: solo chi ha una tinta, e non si cambia', () {
    final tints = statusTints({
      'a': PresenceKind.free,
      'b': PresenceKind.working,
      'c': PresenceKind.orphan,
    });
    expect(tints, {'b': StatusTint.working, 'c': StatusTint.absent});
    expect(() => tints['d'] = StatusTint.done, throwsUnsupportedError);
    expect(statusTints(const {}), isEmpty);
  });
}
