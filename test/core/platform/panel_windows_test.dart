import 'package:brainiac_plus/core/platform/panel_windows.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('argomento di lancio', () {
    test('andata e ritorno: il pannello e i suoi extra sopravvivono', () {
      const args = PanelWindowArgs(
        DetachablePanel.document,
        extras: {'path': '/home/u/note.md', 'title': 'note.md'},
      );

      final back = PanelWindowArgs.decode(args.encode())!;

      expect(back.panel, DetachablePanel.document);
      expect(back.extras['path'], '/home/u/note.md');
      expect(back.title, 'note.md');
    });

    test('senza titolo esplicito usa quello del pannello', () {
      const args = PanelWindowArgs(DetachablePanel.terminal);
      expect(PanelWindowArgs.decode(args.encode())!.title, 'Terminale');
    });

    test('il vecchio formato del document window continua a funzionare', () {
      // Una finestra aperta da una build precedente mandava solo {path,title}.
      // Non deve diventare una finestra vuota dopo un aggiornamento.
      final back = PanelWindowArgs.decode(
        '{"path":"/tmp/a.txt","title":"a.txt"}',
      );

      expect(back, isNotNull);
      expect(back!.panel, DetachablePanel.document);
      expect(back.extras['path'], '/tmp/a.txt');
    });

    test('un pannello sconosciuto non apre niente', () {
      // Meglio nessuna finestra che una finestra bianca da indovinare.
      expect(PanelWindowArgs.decode('{"panel":"ologramma"}'), isNull);
    });

    test('JSON rotto o vuoto non fa saltare la finestra', () {
      expect(PanelWindowArgs.decode('{'), isNull);
      expect(PanelWindowArgs.decode('{}'), isNull);
      expect(PanelWindowArgs.decode('[]'), isNull);
      expect(PanelWindowArgs.decode('"stringa"'), isNull);
    });

    test('un document senza path non è un document', () {
      // Un editor puntato al nulla è peggio di nessun editor.
      expect(PanelWindowArgs.decode('{"title":"vuoto"}'), isNull);
    });
  });

  group('registro dei pannelli', () {
    test('gli id sono unici: sono la chiave del protocollo fra processi', () {
      final ids = DetachablePanel.values.map((p) => p.id).toSet();
      expect(ids, hasLength(DetachablePanel.values.length));
    });

    test('byId riconosce ogni pannello e rifiuta il resto', () {
      for (final panel in DetachablePanel.values) {
        expect(DetachablePanel.byId(panel.id), panel);
      }
      expect(DetachablePanel.byId('nessuno'), isNull);
      expect(DetachablePanel.byId(null), isNull);
    });

    test('ogni pannello ha un titolo e una dimensione sensata', () {
      for (final panel in DetachablePanel.values) {
        expect(panel.title.trim(), isNotEmpty);
        expect(panel.defaultSize.width, greaterThan(300));
        expect(panel.defaultSize.height, greaterThan(300));
      }
    });
  });

  group('apertura della finestra', () {
    const channel = MethodChannel('mixin.one/flutter_multi_window');
    late List<String> asked;
    String? refuses;

    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      asked = [];
      refuses = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            asked.add(call.method);
            if (call.method == refuses) {
              throw PlatformException(code: 'no', message: 'niente schermo');
            }
            return call.method == 'createWindow' ? 7 : null;
          });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('misura, titolo e poi mostra, uno dopo l\'altro', () async {
      final id = await openPanelWindow(
        const PanelWindowArgs(DetachablePanel.terminal),
      );

      expect(id, 7);
      expect(asked, ['createWindow', 'setFrame', 'setTitle', 'show']);
    });

    for (final step in ['setFrame', 'setTitle', 'show']) {
      test('se «$step» fallisce, il motivo arriva a chi ha aperto', () async {
        // Prima la finestra creata restava invisibile e l'errore finiva
        // non raccolto: il pulsante sembrava non fare niente.
        refuses = step;

        await expectLater(
          openPanelWindow(const PanelWindowArgs(DetachablePanel.terminal)),
          throwsA(
            isA<PlatformException>().having(
              (e) => e.message,
              'message',
              'niente schermo',
            ),
          ),
        );
      });
    }
  });
}
