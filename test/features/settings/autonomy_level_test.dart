import 'package:brainiac_plus/features/settings/models/autonomy_level.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('cosa concede ogni livello', () {
    test('«solo su richiesta» non concede niente di autonomo', () {
      const level = AutonomyLevel.onDemand;
      expect(level.allowsScheduledWork, isFalse);
      expect(level.allowsAmbientListening, isFalse);
    });

    test('«assistito» esegue ciò che hai impostato, ma non ascolta', () {
      const level = AutonomyLevel.assisted;
      expect(level.allowsScheduledWork, isTrue);
      expect(level.allowsAmbientListening, isFalse);
    });

    test('«proattivo» aggiunge l\'orecchio aperto', () {
      const level = AutonomyLevel.proactive;
      expect(level.allowsScheduledWork, isTrue);
      expect(level.allowsAmbientListening, isTrue);
    });

    test('i permessi crescono, non saltano: ogni livello include il '
        'precedente', () {
      for (var i = 1; i < AutonomyLevel.values.length; i++) {
        final lower = AutonomyLevel.values[i - 1];
        final higher = AutonomyLevel.values[i];
        if (lower.allowsScheduledWork) {
          expect(higher.allowsScheduledWork, isTrue);
        }
        if (lower.allowsAmbientListening) {
          expect(higher.allowsAmbientListening, isTrue);
        }
      }
    });

    test('ogni livello ha etichetta e descrizione distinte', () {
      final labels = {for (final l in AutonomyLevel.values) l.label};
      final descriptions = {
        for (final l in AutonomyLevel.values) l.description,
      };
      expect(labels, hasLength(AutonomyLevel.values.length));
      expect(descriptions, hasLength(AutonomyLevel.values.length));
    });
  });

  group('il microfono deriva dal livello, non da un secondo interruttore', () {
    test('acceso solo a proattivo', () {
      expect(
        const ExtendedAppSettings(
          autonomyLevel: AutonomyLevel.proactive,
        ).ambientListeningEnabled,
        isTrue,
      );
      expect(
        const ExtendedAppSettings(
          autonomyLevel: AutonomyLevel.assisted,
        ).ambientListeningEnabled,
        isFalse,
      );
    });
  });

  group('impostazioni salvate prima che il livello esistesse', () {
    test('microfono acceso diventa proattivo', () {
      final s = ExtendedAppSettings.fromJson(const {
        'ambientListeningEnabled': true,
      });
      expect(s.autonomyLevel, AutonomyLevel.proactive);
    });

    test('microfono spento diventa assistito, non «solo su richiesta»', () {
      // Chi aveva spento il microfono non aveva chiesto di fermare anche le
      // automazioni: alzare la posta al posto suo sarebbe scortese.
      final s = ExtendedAppSettings.fromJson(const {
        'ambientListeningEnabled': false,
      });
      expect(s.autonomyLevel, AutonomyLevel.assisted);
    });

    test('il livello esplicito vince sulla vecchia chiave', () {
      final s = ExtendedAppSettings.fromJson(const {
        'autonomyLevel': 'onDemand',
        'ambientListeningEnabled': true,
      });
      expect(s.autonomyLevel, AutonomyLevel.onDemand);
    });

    test('un livello sconosciuto non azzera le impostazioni', () {
      final s = ExtendedAppSettings.fromJson(const {'autonomyLevel': 'ultron'});
      // Il ripiego è quello di un'installazione nuova: microfono chiuso.
      expect(s.autonomyLevel, AutonomyLevel.assisted);
    });
  });

  group('installazione nuova', () {
    test('parte da «Assistito»: il microfono si apre solo a una scelta', () {
      const fresh = ExtendedAppSettings();
      expect(fresh.autonomyLevel, AutonomyLevel.assisted);
      expect(fresh.ambientListeningEnabled, isFalse);
      expect(
        ExtendedAppSettings.fromJson(const {}).ambientListeningEnabled,
        isFalse,
      );
    });

    test('andata e ritorno', () {
      const original = ExtendedAppSettings(
        autonomyLevel: AutonomyLevel.onDemand,
      );
      final back = ExtendedAppSettings.fromJson(original.toJson());
      expect(back.autonomyLevel, AutonomyLevel.onDemand);
    });
  });
}
