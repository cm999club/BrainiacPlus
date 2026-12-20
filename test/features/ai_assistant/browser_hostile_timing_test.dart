// Testo ostile della pagina contro le regole di `browser_interaction.dart`
// (DEV B+ dopo il tredicesimo giro): righe delle schede di Chrome DevTools,
// testata di Playwright, ref scritti dal modello. Circa 200 KB, sotto un
// secondo.
import 'package:brainiac_plus/core/browser/browser_backend.dart';
import 'package:brainiac_plus/core/browser/compact_page.dart';
import 'package:brainiac_plus/core/browser/snapshot_nodes.dart';
import 'package:brainiac_plus/features/ai_assistant/services/browser_interaction.dart';
import 'package:flutter_test/flutter_test.dart';

const _size = 200 * 1024;

String _fill(String unit) => unit * (_size ~/ unit.length + 1);

void _fast(String what, void Function() run) {
  final clock = Stopwatch()..start();
  run();
  clock.stop();
  expect(clock.elapsed, lessThan(const Duration(seconds: 1)), reason: what);
}

void main() {
  test('_dtSelectedLine: una riga di schede costruita contro la regola', () {
    _fast('selezionata', () {
      devtoolsSelectedPage('1: ${_fill(' (a')}) [selected]');
      devtoolsSelectedPage('1: ${_fill(' (x)x')} [selected]   ');
      devtoolsSelectedPage(_fill('1: (a) [selected] \n'));
    });
  });

  // DEV B+, r17 (R16-DOS-TABS-MASK-RESIDUAL): ogni scheda si copriva anche
  // se l'uscita ne tiene 25-35, e 2.000 schede costruite contro le chiavi
  // tenevano ferma l'app 4-8 s. Ora le righe si fanno finché c'è posto, le
  // altre si contano.
  test('duemila schede costruite: solo quelle che entrano si coprono', () {
    final p = '${'ABc' * 20}PIN=3,5&';
    final q = p * 10;
    final pages = [
      for (var k = 0; k < 2000; k++)
        {
          'id': k,
          'title': '?$q',
          'url': 'https://x.example/${p * 30}?$q#$q',
          'selected': k == 0,
        },
    ];
    late String out;
    _fast('schede', () {
      out = compactTabs(
        '',
        kBrowserBackendChromeDevtools,
        data: {'pages': pages},
      );
    });
    expect(out, contains('e altre'));
    expect(out.split('\n').length, lessThan(80));
  });

  test('_dtTabLine: schede enormi nel testo di Chrome DevTools', () {
    _fast('schede', () {
      compactTabs(
        '1: ${_fill(' (a')}) [selected]\n2: t (u)',
        kBrowserBackendChromeDevtools,
      );
      compactTabs(_fill('1: t (u)\n'), kBrowserBackendChromeDevtools);
    });
  });

  test('_pwPageUrl e _pwPageTitle: testata di Playwright enorme', () {
    _fast('testata', () {
      playwrightPage(
        '### Page\n- Page URL: ${_fill('a')} x\n- Page Title: ${_fill('t ')}',
      );
    });
  });

  test('normalizeBrowserRef su un ref enorme', () {
    _fast('ref', () => normalizeBrowserRef(_fill('[ref=e1] "')));
  });

  test('il controllo dei campi segreti taglia nome e id nella pagina', () {
    final fn =
        devtoolsSecretCheckRequest(const ['1_2']).args['function'] as String;
    expect(fn, contains('.slice(0, 256)'));
    expect(fn, contains('.slice(-256)'));
  });

  test('devtoolsScriptValue: recinti ```json a migliaia, senza chiusura', () {
    // Revisione di DEV B+ su c3533134: ogni recinto univa tutte le righe che
    // restavano, e 25.000 recinti costavano 7 s nell'isolate
    // dell'interfaccia, prima della card.
    final fences = '```json\n' * 25000;
    _fast('25.000', () {
      expect(devtoolsScriptValue('Script ran:\n$fences', 'n1'), isNull);
    });
    _fast('50.000', () {
      devtoolsScriptValue('Script ran:\n${fences * 2}', 'n1');
    });
    // Un blocco vero dopo i recinti aperti non si legge: nel dubbio, niente.
    _fast('forgiato', () {
      expect(
        devtoolsScriptValue('$fences```json\n["n1",true]\n```', 'n1'),
        isNull,
      );
    });
    // Una risposta vera si legge come sempre.
    expect(
      devtoolsScriptValue(
        'Script ran on page and returned:\n```json\n["n1",true]\n```',
        'n1',
      )?.value,
      isTrue,
    );
  });

  test('elementLabel: pulsanti annidati senza nome con testo enorme', () {
    // Revisione di DEV B+ su c3533134, Playwright: senza nome (oltre 900
    // caratteri Playwright lo toglie) l'etichetta si compone dai figli, e
    // ognuno passava intero da _squash prima del taglio a 100.
    final nodes = [
      for (var i = 0; i < 100; i++) ...[
        SnapshotNode(
          indent: 2 * i,
          role: 'button',
          ref: 'e${2 * i + 1}',
          name: '',
          attrs: const {'cursor': 'pointer'},
        ),
        SnapshotNode(indent: 2 * i + 2, role: 'text', name: '!' * 60000),
      ],
    ];
    _fast('etichette', () {
      compactNodes(nodes, (
        title: 't',
        url: 'https://x/',
        status: '',
      ), maxChars: 12000);
      elementsFromNodes(nodes);
    });
  });

  // DEV B+ su 279ad7a2..5f0a9218, DOS-LABEL-NEST: controlli senza nome
  // annidati, e testo di sola punteggiatura in fondo. Ogni controllo
  // guardava fino a 200 discendenti da 400 caratteri, e ogni antenato rifaceva
  // lo stesso lavoro: 14,6 s a ogni lettura su Playwright.
  test(
    'etichette di controlli senza nome annidati, sopra un mare di punti',
    () {
      final nodes = [
        for (var b = 0; b < 128; b++) ...[
          for (var d = 0; d < 40; d++)
            SnapshotNode(
              indent: d * 2,
              role: 'button',
              ref: 'e${b}_$d',
              name: '',
            ),
          for (var p = 0; p < 160; p++)
            SnapshotNode(indent: 80, role: 'paragraph', name: '.' * 400),
        ],
      ];
      _fast('lettura', () {
        compactNodes(nodes, (
          title: 't',
          url: 'https://x/',
          status: '',
        ), maxChars: 12000);
      });
      _fast('elementi', () {
        elementsFromNodes(nodes);
      });
    },
  );
}
