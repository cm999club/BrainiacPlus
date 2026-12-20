import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/platform/ui_command_spool.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  late UiCommandSpool spool;
  late List<UiAction> done;

  UiCommandExecutor recording({bool throws = false}) => (action) {
    done.add(action);
    if (throws) throw StateError('nessuna finestra');
  };

  setUp(() {
    dir = Directory.systemTemp.createTempSync('ui_spool');
    spool = UiCommandSpool(dir);
    done = [];
  });
  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  File raw(String name, String body) =>
      File('${dir.path}/$name')..writeAsStringSync(body);

  UiCommand cmd(UiAction a, [DateTime? at]) =>
      UiCommand(action: a, requestedAt: at ?? DateTime(2026, 10, 7));

  group('formato del comando', () {
    test('andata e ritorno: i due lati leggono gli stessi campi', () {
      final command = UiCommand(
        action: UiAction.openSidebar,
        requestedAt: DateTime(2026, 10, 7, 9),
        source: 'claude',
      );

      final parsed = UiCommand.tryParse(jsonEncode(command.toJson()))!;

      expect(parsed.action, UiAction.openSidebar);
      expect(parsed.requestedAt, command.requestedAt);
      expect(parsed.source, 'claude');
    });

    test('un\'azione che non esiste viene RIFIUTATA, non ignorata: chi '
        'l\'ha scritta deve sapere che non c\'è', () {
      expect(
        UiCommand.tryParse(
          jsonEncode({
            'action': 'autodistruggiti',
            'requestedAt': '2026-10-07T09:00:00',
          }),
        ),
        isNull,
      );
    });

    test('il wizard del nuovo progetto si apre da fuori, come con Ctrl+N', () {
      expect(UiAction.byName('newProject'), UiAction.newProject);
    });

    test('la scheda Telefoni e il QR di collegamento si aprono da fuori', () {
      expect(UiAction.byName('openPhones'), UiAction.openPhones);
      expect(UiAction.byName('linkPhone'), UiAction.linkPhone);
    });

    test('ogni azione è documentata in docs/ui-commands.md', () {
      final doc = File('docs/ui-commands.md').readAsStringSync();
      for (final a in UiAction.values) {
        expect(doc, contains('`${a.name}`'), reason: a.name);
      }
    });

    test('la pagina delle app creative si apre da fuori: sul filo viaggia '
        'il nome dell\'enum, come per ogni altra azione', () {
      final parsed = UiCommand.tryParse(
        jsonEncode({
          'action': 'openCraftApps',
          'requestedAt': '2026-10-13T09:00:00',
        }),
      );

      expect(parsed?.action, UiAction.openCraftApps);
      expect(
        UiCommand(
          action: UiAction.openCraftApps,
          requestedAt: DateTime(2026, 10, 13),
        ).toJson()['action'],
        'openCraftApps',
      );
    });

    test('una data illeggibile non si inventa', () {
      expect(
        UiCommand.tryParse(
          jsonEncode({'action': 'goHome', 'requestedAt': 'ieri'}),
        ),
        isNull,
      );
    });
  });

  group('drenaggio', () {
    test('esegue il comando depositato', () {
      spool.write(cmd(UiAction.openSidebar));

      final result = spool.drain(recording());

      expect(done, [UiAction.openSidebar]);
      expect(result.executed, [UiAction.openSidebar]);
    });

    test('ordine di arrivo rispettato: il nome porta il timestamp', () {
      spool.write(cmd(UiAction.goHome, DateTime(2026, 10, 7, 9)));
      spool.write(cmd(UiAction.openSettings, DateTime(2026, 10, 7, 10)));

      spool.drain(recording());

      expect(done, [UiAction.goHome, UiAction.openSettings]);
    });

    test('la buca si svuota: un secondo drenaggio non riesegue', () {
      spool.write(cmd(UiAction.openSidebar));

      spool.drain(recording());
      spool.drain(recording());

      expect(done, hasLength(1));
    });

    test('due comandi nello stesso istante non si sovrascrivono', () {
      final at = DateTime(2026, 10, 7, 9);
      spool.write(cmd(UiAction.goHome, at));
      spool.write(cmd(UiAction.openSettings, at));

      spool.drain(recording());

      expect(done, hasLength(2));
    });

    test('un file illeggibile finisce in rejected/ e NON blocca gli altri', () {
      raw('0-rotto.json', '{ non è json');
      spool.write(cmd(UiAction.goHome));

      final result = spool.drain(recording());

      expect(done, [UiAction.goHome]);
      expect(result.rejected, hasLength(1));
      expect(
        Directory('${dir.path}/rejected').listSync(),
        hasLength(1),
        reason:
            'resta su disco: si deve poter guardare cosa era stato '
            'scritto',
      );
    });

    test('un file che non è .json viene ignorato, non rifiutato', () {
      raw('appunti.txt', 'niente a che vedere');

      expect(spool.drain(recording()).isEmpty, isTrue);
      expect(File('${dir.path}/appunti.txt').existsSync(), isTrue);
    });

    test('se eseguire lancia, il comando NON riparte a ogni avvio', () {
      spool.write(cmd(UiAction.openSidebar));

      final result = spool.drain(recording(throws: true));

      expect(result.rejected, hasLength(1));
      expect(result.executed, isEmpty);
      done.clear();
      spool.drain(recording());
      expect(done, isEmpty);
    });

    test('buca inesistente: nessuna esecuzione, nessuna eccezione', () {
      final missing = UiCommandSpool(Directory('${dir.path}/mai-creata'));

      expect(missing.drain(recording()).isEmpty, isTrue);
      expect(done, isEmpty);
    });
  });
}
