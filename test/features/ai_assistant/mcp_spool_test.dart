import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_spool.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  late McpSpool spool;

  /// Ogni accodamento registrato, per guardare COSA è stato chiesto alla
  /// coda — non solo quante volte.
  late List<({String prompt, String? projectPath, bool planMode})> calls;

  SpoolEnqueue recording({bool throws = false}) =>
      (prompt, {projectPath, planMode = false}) {
        calls.add((
          prompt: prompt,
          projectPath: projectPath,
          planMode: planMode,
        ));
        if (throws) throw StateError('coda non disponibile');
        return 'bgtask:${calls.length}';
      };

  setUp(() {
    dir = Directory.systemTemp.createTempSync('spool');
    spool = McpSpool(dir);
    calls = [];
  });
  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  File raw(String name, String body) =>
      File('${dir.path}/$name')..writeAsStringSync(body);

  group('formato della richiesta', () {
    test('andata e ritorno: i due lati leggono gli stessi campi', () {
      final request = McpSpoolRequest(
        prompt: 'indaga il test che falla',
        projectPath: '/w/app',
        requestedAt: DateTime(2026, 10, 5, 12),
        source: 'claude-code',
      );

      final parsed = McpSpoolRequest.tryParse(jsonEncode(request.toJson()))!;

      expect(parsed.prompt, request.prompt);
      expect(parsed.projectPath, '/w/app');
      expect(parsed.requestedAt, request.requestedAt);
      expect(parsed.source, 'claude-code');
    });

    test('un prompt vuoto non è una richiesta: diventerebbe un task che '
        'non chiede niente', () {
      expect(
        McpSpoolRequest.tryParse(
          jsonEncode({'prompt': '   ', 'requestedAt': '2026-10-05T12:00:00'}),
        ),
        isNull,
      );
    });

    test('una data illeggibile non si inventa', () {
      expect(
        McpSpoolRequest.tryParse(
          jsonEncode({'prompt': 'fai', 'requestedAt': 'ieri'}),
        ),
        isNull,
      );
    });

    test('projectPath vuoto equivale ad assente: sandbox globale', () {
      final parsed = McpSpoolRequest.tryParse(
        jsonEncode({
          'prompt': 'fai',
          'projectPath': '  ',
          'requestedAt': '2026-10-05T12:00:00',
        }),
      )!;

      expect(parsed.projectPath, isNull);
    });
  });

  group('deposito', () {
    test('write crea la cartella e un file leggibile dal drenaggio', () {
      final nested = McpSpool(Directory('${dir.path}/giu/in/fondo'));

      final file = nested.write(
        McpSpoolRequest(prompt: 'ciao', requestedAt: DateTime(2026, 10, 5)),
      );

      expect(file.existsSync(), isTrue);
      expect(McpSpoolRequest.tryParse(file.readAsStringSync())!.prompt, 'ciao');
    });

    test('due richieste nello stesso istante non si sovrascrivono', () {
      final at = DateTime(2026, 10, 5, 12);
      final a = spool.write(McpSpoolRequest(prompt: 'prima', requestedAt: at));
      final b = spool.write(
        McpSpoolRequest(prompt: 'seconda', requestedAt: at),
      );

      expect(a.path, isNot(b.path));
      expect(a.existsSync(), isTrue);
      expect(b.existsSync(), isTrue);
    });
  });

  group('drenaggio', () {
    test('PLAN MODE È FORZATO: è la garanzia su cui regge tutto — un '
        'client esterno indaga e propone, non esegue', () {
      spool.write(
        McpSpoolRequest(prompt: 'indaga', requestedAt: DateTime(2026, 10, 5)),
      );

      spool.drain(recording());

      expect(calls.single.planMode, isTrue);
    });

    test('accoda prompt e progetto come sono stati chiesti', () {
      spool.write(
        McpSpoolRequest(
          prompt: 'perché il test falla',
          projectPath: '/w/app',
          requestedAt: DateTime(2026, 10, 5),
        ),
      );

      final result = spool.drain(recording());

      expect(calls.single.prompt, 'perché il test falla');
      expect(calls.single.projectPath, '/w/app');
      expect(result.enqueued, hasLength(1));
    });

    test('ordine di arrivo rispettato: il nome porta il timestamp', () {
      spool.write(
        McpSpoolRequest(
          prompt: 'prima',
          requestedAt: DateTime(2026, 10, 5, 10),
        ),
      );
      spool.write(
        McpSpoolRequest(prompt: 'dopo', requestedAt: DateTime(2026, 10, 5, 11)),
      );

      spool.drain(recording());

      expect(calls.map((c) => c.prompt), ['prima', 'dopo']);
    });

    test('la buca si svuota: un secondo drenaggio non riaccoda lo stesso '
        'task', () {
      spool.write(
        McpSpoolRequest(
          prompt: 'una volta',
          requestedAt: DateTime(2026, 10, 5),
        ),
      );

      spool.drain(recording());
      spool.drain(recording());

      expect(calls, hasLength(1));
    });

    test('un file illeggibile finisce in rejected/ e NON blocca gli altri', () {
      raw('0-rotto.json', '{ questo non è json');
      spool.write(
        McpSpoolRequest(prompt: 'valida', requestedAt: DateTime(2026, 10, 5)),
      );

      final result = spool.drain(recording());

      expect(calls.single.prompt, 'valida');
      expect(result.rejected, hasLength(1));
      expect(
        Directory('${dir.path}/rejected').listSync(),
        hasLength(1),
        reason: 'resta su disco: si deve poter guardare cosa aveva scritto',
      );
    });

    test('un file che non è .json viene ignorato, non rifiutato', () {
      raw('appunti.txt', 'niente a che vedere');

      final result = spool.drain(recording());

      expect(result.isEmpty, isTrue);
      expect(File('${dir.path}/appunti.txt').existsSync(), isTrue);
    });

    test('se accodare lancia, la richiesta NON resta a ripartire in '
        'eterno a ogni avvio', () {
      spool.write(
        McpSpoolRequest(prompt: 'boom', requestedAt: DateTime(2026, 10, 5)),
      );

      final result = spool.drain(recording(throws: true));

      expect(result.rejected, hasLength(1));
      expect(result.enqueued, isEmpty);
      // Il file è stato consumato: al prossimo avvio non ritenta.
      calls.clear();
      spool.drain(recording());
      expect(calls, isEmpty);
    });

    test('buca inesistente: nessun accodamento, nessuna eccezione', () {
      final missing = McpSpool(Directory('${dir.path}/mai-creata'));

      expect(missing.drain(recording()).isEmpty, isTrue);
      expect(calls, isEmpty);
    });

    test('buca vuota: drenaggio silenzioso', () {
      expect(spool.drain(recording()).isEmpty, isTrue);
    });
  });
}
