import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:brainiac_plus/features/dashboard/layout/custom_panels.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

CustomPanel _panel({
  String id = 'u-abc',
  CustomPanelKind kind = CustomPanelKind.html,
  String? path = 'pannelli/vendite.html',
  String? url,
  String? brief,
}) => CustomPanel(
  id: id,
  kind: kind,
  title: 'Vendite',
  color: 0xFFFF7A1A,
  path: path,
  url: url,
  brief: brief,
);

void main() {
  group('CustomPanel', () {
    test('a new id is custom and never a built-in one', () {
      final id = CustomPanel.newId(math.Random(1));
      expect(CustomPanel.isCustomId(id), isTrue);
      expect(id, hasLength(12));
      expect(CustomPanel.isCustomId('memory'), isFalse);
    });

    test('json round trip', () {
      final c = _panel(brief: 'grafico');
      final back = CustomPanel.tryFromJson(jsonDecode(jsonEncode(c.toJson())));
      expect(back?.toJson(), c.toJson());
    });

    test('refuses entries that are not well formed', () {
      Map<String, Object?> j(Map<String, Object?> over) => {
        ..._panel().toJson(),
        ...over,
      };
      expect(CustomPanel.tryFromJson(j({'id': 'memory'})), isNull);
      expect(CustomPanel.tryFromJson(j({'kind': 'nope'})), isNull);
      expect(CustomPanel.tryFromJson(j({'title': '  '})), isNull);
      expect(CustomPanel.tryFromJson(j({'path': '../fuori.html'})), isNull);
      expect(CustomPanel.tryFromJson(j({'path': '/etc/passwd'})), isNull);
      expect(CustomPanel.tryFromJson(j({'path': '.git/config'})), isNull);
      expect(
        CustomPanel.tryFromJson({
          ..._panel(kind: CustomPanelKind.web, path: null).toJson(),
          'url': 'file:///etc/passwd',
        }),
        isNull,
      );
      expect(CustomPanel.tryFromJson('x'), isNull);
    });
  });

  group('paths and addresses', () {
    test('relativePathRefusal', () {
      expect(relativePathRefusal('docs/a.md'), isNull);
      expect(relativePathRefusal(''), 'empty');
      expect(relativePathRefusal('~/x'), 'absolute');
      expect(relativePathRefusal('a/../../b'), 'outside');
      expect(relativePathRefusal('.git/hooks'), 'git');
    });

    test('webUrlOf adds the scheme and refuses others', () {
      expect(webUrlOf('example.com').toString(), 'https://example.com');
      expect(webUrlOf('localhost:3000').toString(), 'http://localhost:3000');
      expect(webUrlOf('ftp://x.org'), isNull);
      expect(webUrlOf('  '), isNull);
      expect(webUrlOf(null), isNull);
    });

    test('agentPanelFileName', () {
      expect(
        agentPanelFileName('Attività del mese!'),
        'attivita-del-mese.html',
      );
      expect(agentPanelFileName('???'), 'pannello.html');
      expect(agentPanelFileName('x' * 80), '${'x' * 40}.html');
    });

    test('the agent request names the file and forbids the network', () {
      final s = agentPanelRequest(
        title: 'Vendite',
        brief: 'un grafico',
        rel: 'pannelli/vendite.html',
      );
      expect(s, contains('`pannelli/vendite.html`'));
      expect(s, contains('un grafico'));
      expect(s, contains('nessuna richiesta di rete'));
    });

    test('the agent request carries shape, style, color and skills', () {
      final s = agentPanelRequest(
        title: 'Vendite',
        brief: 'un grafico',
        rel: 'pannelli/vendite.html',
        layout: PanelLayout.chart,
        look: PanelLook.minimal,
        accent: '#22C55E',
        skills: const ['frontend-design'],
      );
      expect(s, contains('Interfacce dei pannelli'));
      expect(s, contains('#22C55E'));
      expect(s, contains('`frontend-design`'));
      expect(s, contains('Forma: un grafico solo'));
    });

    test('without skills the request asks to load none', () {
      final s = agentPanelRequest(
        title: 'V',
        brief: 'b',
        rel: 'pannelli/v.html',
      );
      expect(s, isNot(contains('strumento `skill`')));
    });
  });

  group('writeFirstPanelContent', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('cpf_'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('writes a new file, folders included', () {
      expect(
        writeFirstPanelContent(dir.path, 'pannelli/l.md', '- [ ] a\n'),
        isTrue,
      );
      expect(
        File(p.join(dir.path, 'pannelli', 'l.md')).readAsStringSync(),
        '- [ ] a\n',
      );
    });

    test('never over a file that is already there', () {
      final f = File(p.join(dir.path, 'n.md'))..writeAsStringSync('mio');
      expect(writeFirstPanelContent(dir.path, 'n.md', 'nuovo'), isFalse);
      expect(f.readAsStringSync(), 'mio');
    });

    test('never outside the project', () {
      expect(writeFirstPanelContent(dir.path, '../fuori.md', 'x'), isFalse);
      expect(File(p.join(dir.parent.path, 'fuori.md')).existsSync(), isFalse);
    });
  });

  group('resolvePanelPath', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('cp_'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('a file inside the project', () {
      File(p.join(dir.path, 'a.md')).writeAsStringSync('x');
      final got = resolvePanelPath(dir.path, 'a.md');
      expect(got, File(p.join(dir.path, 'a.md')).resolveSymbolicLinksSync());
    });

    test('missing: null unless the page is yet to be written', () {
      expect(resolvePanelPath(dir.path, 'pannelli/x.html'), isNull);
      expect(
        resolvePanelPath(dir.path, 'pannelli/x.html', mustExist: false),
        isNotNull,
      );
    });

    test('a link that leaves the project is refused', () {
      final outside = Directory.systemTemp.createTempSync('cp_out_');
      addTearDown(() => outside.deleteSync(recursive: true));
      File(p.join(outside.path, 's.txt')).writeAsStringSync('secret');
      Link(p.join(dir.path, 'l')).createSync(outside.path);
      expect(resolvePanelPath(dir.path, 'l/s.txt'), isNull);
      expect(
        resolvePanelPath(dir.path, 'l/new.html', mustExist: false),
        isNull,
      );
    });
  });

  group('CustomPanelStore', () {
    late Directory home;
    setUp(() => home = Directory.systemTemp.createTempSync('cp_home_'));
    tearDown(() => home.deleteSync(recursive: true));

    test('saves per project, outside the project', () async {
      final store = CustomPanelStore(home: home.path);
      expect(store.load('/p/one'), isEmpty);
      expect(await store.save('/p/one', [_panel()]), isTrue);
      expect(await store.save('/p/two', [_panel(id: 'u-two')]), isTrue);
      expect(store.load('/p/one').map((c) => c.id), ['u-abc']);
      expect(store.load('/p/two').map((c) => c.id), ['u-two']);
      expect(store.file.path, startsWith(home.path));
      expect(store.file.statSync().modeString(), 'rw-------');
      expect(await store.save('/p/one', const []), isTrue);
      expect(store.load('/p/one'), isEmpty);
      expect(store.load('/p/two'), hasLength(1));
    });

    test(
      'drops bad and repeated entries, never writes over a newer schema',
      () async {
        final store = CustomPanelStore(home: home.path);
        store.file.parent.createSync(recursive: true);
        store.file.writeAsStringSync(
          jsonEncode({
            'schema': 1,
            'projects': {
              '/p/one': [
                _panel().toJson(),
                _panel().toJson(),
                {'id': 'x'},
              ],
            },
          }),
        );
        expect(store.load('/p/one'), hasLength(1));
        store.file.writeAsStringSync(jsonEncode({'schema': 9, 'projects': {}}));
        expect(store.load('/p/one'), isEmpty);
        expect(await store.save('/p/one', [_panel()]), isFalse);
        expect(jsonDecode(store.file.readAsStringSync())['schema'], 9);
      },
    );
  });

  test('isolated html starts with the policy and allows no connection', () {
    final html = isolatedPanelHtml('<head><script>fetch("x")</script>');
    expect(html, startsWith('<!DOCTYPE html><meta http-equiv='));
    expect(
      html.indexOf('Content-Security-Policy'),
      lessThan(html.indexOf('<head>')),
    );
    expect(kPanelCsp, contains("connect-src 'none'"));
    expect(kPanelCsp, contains("default-src 'none'"));
  });

  group('list, buttons, widget', () {
    test('buttons round trip; a phrase needs text', () {
      const c = CustomPanel(
        id: 'u-b',
        kind: CustomPanelKind.buttons,
        title: 'Azioni',
        color: 1,
        buttons: [
          PanelButton(PanelButtonAction.test),
          PanelButton(PanelButtonAction.ask, 'Aggiorna il changelog'),
        ],
      );
      final back = CustomPanel.tryFromJson(jsonDecode(jsonEncode(c.toJson())));
      expect(back?.buttons, c.buttons);
      expect(PanelButton.tryFromJson({'action': 'ask', 'text': '  '}), isNull);
      expect(PanelButton.tryFromJson({'action': 'rm'}), isNull);
      expect(
        CustomPanel.tryFromJson({...c.toJson(), 'buttons': <Object>[]}),
        isNull,
      );
    });

    test('a widget panel names a tile type', () {
      const c = CustomPanel(
        id: 'u-w',
        kind: CustomPanelKind.widget,
        title: 'GPU',
        color: 1,
        tile: 'recap',
      );
      expect(CustomPanel.tryFromJson(c.toJson())?.tile, 'recap');
      expect(CustomPanel.tryFromJson({...c.toJson(), 'tile': ''}), isNull);
    });

    test('checklist lines: read, tick, add', () {
      const md = '# Da fare\n- [ ] logo\n* [x] testi \nnota\n- [X] foto';
      final items = checklistOf(md);
      expect(items.map((i) => (i.line, i.done, i.text)), [
        (1, false, 'logo'),
        (2, true, 'testi'),
        (4, true, 'foto'),
      ]);
      final ticked = toggledChecklist(md, 1);
      expect(ticked.split('\n')[1], '- [x] logo');
      expect(toggledChecklist(ticked, 1), md);
      expect(toggledChecklist(md, 3), md, reason: 'not a tick');
      expect(toggledChecklist(md, 99), md);
      expect(withChecklistItem('', 'uno'), '- [ ] uno\n');
      expect(withChecklistItem('- [ ] a', 'b\nc'), '- [ ] a\n- [ ] b c\n');
      expect(withChecklistItem('x\n', '  '), 'x\n');
    });
  });
}
