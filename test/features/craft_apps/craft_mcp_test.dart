import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';
import 'package:brainiac_plus/features/craft_apps/craft_mcp.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:flutter_test/flutter_test.dart';

/// Le due root di default di `effectiveProjectRoots` per HOME=/home/u.
const _roots = ['/home/u/BrainiacPlus/agent_workspace', '/home/u/sviluppo'];

/// Le stesse più una aggiunta nelle impostazioni.
const _moreRoots = [
  '/home/u/BrainiacPlus/agent_workspace',
  '/home/u/sviluppo',
  '/mnt/lavori',
];

/// Un server aggiunto a mano dall'utente: la suite non lo tocca mai.
const _browser = McpServerConfig(
  name: 'browser',
  command: 'npx',
  args: ['-y', '@playwright/mcp@0.0.83', '--headless', '--isolated'],
  trusted: true,
);

/// Un server dell'utente che si chiama come un'app della suite ma lancia
/// tutt'altro: niente flatpakId negli argomenti.
const _userPhoto = McpServerConfig(
  name: 'photocraft',
  command: 'npx',
  args: ['photo-mcp'],
  trusted: true,
);

CraftApp _app(String id) => craftAppById(id)!;

const _folders =
    ' Se agent_folders nomina altre cartelle, valgono solo quelle.';

void main() {
  group('craftMcpServer', () {
    test('photocraft: flatpak run della CLI, una --filesystem per root', () {
      final s = craftMcpServer(_app('photocraft'), _roots);
      expect(s.name, 'photocraft');
      expect(kFlatpakPath, '/usr/bin/flatpak');
      expect(s.command, kFlatpakPath);
      expect(
        s.args,
        orderedEquals([
          'run',
          '--die-with-parent',
          '--filesystem=/home/u/BrainiacPlus/agent_workspace',
          '--filesystem=/home/u/sviluppo',
          '--command=photocraft-cli',
          'ai.storyteller.photocraft',
          'mcp',
          '--automation-read-root',
          '/',
          '--automation-write-root',
          '/',
        ]),
      );
      expect(s.env, isEmpty);
      expect(s.enabled, isTrue);
      expect(s.trusted, isFalse);
      expect(s.timeoutSeconds, 120);
      expect(
        s.allowedTools,
        orderedEquals([
          'agent_folders',
          'command_list',
          'command_run',
          'doc_inspect',
          'doc_open',
          'doc_save',
        ]),
      );
      expect(s.hint, craftMcpHint(_roots));
    });

    test('ogni app lancia la propria CLI con l\'allowlist del catalogo', () {
      for (final app in craftSuite) {
        final s = craftMcpServer(app, _moreRoots);
        expect(s.command, kFlatpakPath, reason: app.id);
        expect(
          s.args.take(2),
          orderedEquals(['run', '--die-with-parent']),
          reason: app.id,
        );
        expect(
          s.args.where((a) => a.startsWith('--filesystem=')),
          orderedEquals([for (final r in _moreRoots) '--filesystem=$r']),
          reason: app.id,
        );
        final at = s.args.indexOf(app.flatpakId);
        expect(at, greaterThan(0), reason: app.id);
        expect(s.args[at - 1], '--command=${app.cliName}', reason: app.id);
        expect(s.args[at + 1], 'mcp', reason: app.id);
        expect(
          s.allowedTools,
          orderedEquals(app.mcp!.allowedTools),
          reason: app.id,
        );
        expect(s.timeoutSeconds, 120, reason: app.id);
        expect(isCraftServer(s), isTrue, reason: app.id);
      }
    });

    test('mai --headless: l\'app aperta che lascia entrare gli agenti si '
        'vede lavorare', () {
      for (final app in craftSuite) {
        final args = craftMcpServer(app, _roots).args;
        expect(args, isNot(contains('--headless')), reason: app.id);
      }
    });

    test('solo chi senza non lavora riceve le cartelle, una volta sola: '
        'tutto quello che il sandbox lascia vedere', () {
      final named = <String>{};
      for (final app in craftSuite) {
        final args = craftMcpServer(app, _moreRoots).args;
        final after = args.sublist(args.indexOf('mcp') + 1);
        if (after.isEmpty) continue;
        named.add(app.id);
        // wordcraft esce se un flag si ripete.
        expect(after, [
          '--automation-read-root',
          '/',
          '--automation-write-root',
          '/',
        ], reason: app.id);
      }
      expect(named, {'photocraft', 'effectcraft', 'designcraft', 'wordcraft'});
    });

    test('una versione che non conosce quei flag non li riceve', () {
      List<String> args(String version) => craftMcpServer(
        _app('designcraft'),
        _roots,
        launch: CraftLaunch.flatpak(version: version),
      ).args;
      expect(args('0.7.1').last, 'mcp');
      expect(args('0.23.0'), contains('--automation-read-root'));
    });

    group('da un\'AppImage', () {
      const cli = '/home/u/.brainiac/craft_cli/vectorcraft/vectorcraft-cli';
      const launch = CraftLaunch.appImage(
        cli: cli,
        home: '/home/u',
        agents: '/home/u/Documenti/ArtCraft/Agents/VectorCraft',
        hidden: ['/run/user'],
      );

      test('bubblewrap con la home vuota, salvo progetti e cartelle '
          'dell\'app', () {
        final s = craftMcpServer(_app('vectorcraft'), _roots, launch: launch);
        expect(s.command, kCraftBwrap);
        expect(s.args.sublist(s.args.length - 2), [cli, 'mcp']);
        final line = s.args.join(' ');
        expect(line, contains('--ro-bind / /'));
        expect(line, contains('--tmpfs /tmp --tmpfs /run/user'));
        for (final root in _roots) {
          expect(line, contains('--bind-try $root $root'));
        }
        // L'ordine conta: la home si svuota prima di rimetterci qualcosa, e
        // i segreti dell'app si coprono dopo le radici.
        final emptied = line.indexOf('--tmpfs /home/u ');
        final secrets = line.indexOf('--tmpfs /home/u/.brainiac');
        expect(emptied, lessThan(line.indexOf('--bind-try /home/u/.config')));
        expect(secrets, greaterThan(line.lastIndexOf('--bind-try')));
        expect(line.indexOf('--ro-bind $cli'), greaterThan(secrets));
      });

      test('si riconosce, e uno che le somiglia no', () {
        final s = craftMcpServer(_app('vectorcraft'), _roots, launch: launch);
        expect(isCraftServer(s), isTrue);
        expect(
          isCraftServer(
            const McpServerConfig(
              name: 'vectorcraft',
              command: '/usr/bin/bwrap',
              args: ['--ro-bind', '/', '/', '/opt/vectorcraft-cli', 'mcp'],
            ),
          ),
          isFalse,
        );
      });

      test('si passa dal Flatpak all\'AppImage tenendo acceso e fidato; '
          'senza notizie resta com\'era', () {
        final old = craftMcpServer(
          _app('vectorcraft'),
          _roots,
          trusted: true,
        ).copyWith(enabled: false);
        final now = rebuildCraftServers(
          [old],
          _roots,
          launches: {'vectorcraft': launch},
        ).single;
        expect(now.command, kCraftBwrap);
        expect((now.trusted, now.enabled), (true, false));
        expect(rebuildCraftServers([now], _moreRoots).single, same(now));
        expect(
          rebuildCraftServers([old], _moreRoots, launchedOnly: true).single,
          same(old),
        );
      });
    });

    test('nome = slug = id, e ogni tool ammesso sta nei 64 caratteri', () {
      for (final app in craftSuite) {
        final s = craftMcpServer(app, _roots);
        expect(s.name, app.id);
        expect(s.slug, app.id);
        expect(s.name.length, lessThanOrEqualTo(11), reason: app.id);
        for (final tool in s.allowedTools!) {
          expect(
            mcpToolName(s.slug, tool).length,
            lessThanOrEqualTo(64),
            reason: '${app.id}/$tool',
          );
        }
      }
    });

    test('la fiducia è quella passata, di default no', () {
      final app = _app('gridcraft');
      expect(craftMcpServer(app, _roots).trusted, isFalse);
      expect(craftMcpServer(app, _roots, trusted: true).trusted, isTrue);
    });

    test('il launcher non ha un server MCP', () {
      expect(() => craftMcpServer(craftLauncher, _roots), throwsArgumentError);
    });

    // `flatpak run --filesystem=/x/colon:dir` avvisa «Unexpected filesystem
    // suffix dir, ignoring» e concede `/x/colon`: un'altra cartella.
    test('una radice con «:» non diventa --filesystem né finisce '
        'nell\'avviso', () {
      final s = craftMcpServer(_app('photocraft'), const [
        '/home/u/sviluppo',
        '/mnt/a:b',
        '/home/u/progetti',
      ]);
      expect(
        s.args.where((a) => a.startsWith('--filesystem')),
        orderedEquals([
          '--filesystem=/home/u/sviluppo',
          '--filesystem=/home/u/progetti',
        ]),
      );
      expect(s.args.where((a) => a.contains('/mnt/a')), isEmpty);
      expect(
        s.hint,
        'File: usa percorsi assoluti dentro /home/u/sviluppo, '
        '/home/u/progetti; altrove il salvataggio si perde.$_folders',
      );
    });

    test('nessuna radice concedibile: niente --filesystem, e l\'avviso dice '
        'che l\'app vede solo le sue cartelle', () {
      for (final roots in const [
        <String>['/mnt/a:b'],
        <String>[],
      ]) {
        final s = craftMcpServer(_app('gridcraft'), roots);
        expect(
          s.args.where((a) => a.startsWith('--filesystem')),
          isEmpty,
          reason: '$roots',
        );
        expect(s.hint, startsWith('File: solo le cartelle dell\'app; '));
        expect(s.hint, isNot(contains('/mnt')), reason: '$roots');
      }
    });
  });

  group('craftMcpHint', () {
    test('nomina le root, nell\'ordine dato', () {
      expect(
        craftMcpHint(_roots),
        'File: usa percorsi assoluti dentro '
        '/home/u/BrainiacPlus/agent_workspace, /home/u/sviluppo; '
        'altrove il salvataggio si perde.$_folders',
      );
      expect(
        craftMcpHint(_moreRoots),
        contains('/home/u/sviluppo, /mnt/lavori;'),
      );
    });

    test('nomina solo le radici che il sandbox concede', () {
      expect(
        craftMcpHint(const ['/a:b', '/home/u/sviluppo']),
        craftMcpHint(const ['/home/u/sviluppo']),
      );
      expect(
        craftMcpHint(const ['/a:b']),
        'File: solo le cartelle dell\'app; altrove il salvataggio si perde.$_folders',
      );
      expect(craftMcpHint(const []), craftMcpHint(const ['/a:b']));
    });
  });

  group('isCraftServer', () {
    test('serve il nome di un\'app della suite e il suo flatpakId', () {
      expect(isCraftServer(craftMcpServer(_app('wordcraft'), _roots)), isTrue);
      // Nome della suite, programma dell'utente.
      expect(isCraftServer(_userPhoto), isFalse);
      // Il flatpakId di un'altra app non basta.
      expect(
        isCraftServer(
          const McpServerConfig(
            name: 'wordcraft',
            command: kFlatpakPath,
            args: ['run', 'ai.storyteller.gridcraft', 'mcp'],
          ),
        ),
        isFalse,
      );
      // Il launcher non ha un server MCP, anche se qualcuno lo configura.
      expect(
        isCraftServer(
          const McpServerConfig(
            name: 'artcraft-launcher',
            command: kFlatpakPath,
            args: ['run', 'ai.storyteller.artcraft-launcher'],
          ),
        ),
        isFalse,
      );
      expect(isCraftServer(_browser), isFalse);
    });
  });

  group('enabledCraftIds', () {
    test('solo i server della suite accesi', () {
      final servers = [
        _browser,
        craftMcpServer(_app('pdfcraft'), _roots),
        craftMcpServer(_app('gridcraft'), _roots).copyWith(enabled: false),
        _userPhoto,
      ];
      expect(enabledCraftIds(servers), {'pdfcraft'});
      expect(enabledCraftIds(const []), isEmpty);
    });
  });

  // Lo switch «Usa con l'agente» di una scheda: decide di quell'app sola.
  group('withCraftServer', () {
    /// Spento in Impostazioni e fidato: parcheggiato, non dimenticato.
    final parkedGrid = craftMcpServer(
      _app('gridcraft'),
      _roots,
      trusted: true,
    ).copyWith(enabled: false);

    /// Acceso con le root di ieri: non tocca a questo switch riscriverlo.
    final oldPdf = craftMcpServer(_app('pdfcraft'), const ['/vecchia']);

    test('accendere un\'app nuova la mette in coda; ogni altro server resta '
        'identico, anche quello spento in Impostazioni', () {
      final current = [_browser, parkedGrid, oldPdf];
      final r = withCraftServer(current, _app('photocraft'), true, _roots);
      expect(r.clash, isFalse);
      expect(r.servers, [
        _browser,
        parkedGrid,
        oldPdf,
        craftMcpServer(_app('photocraft'), _roots),
      ]);
      for (var i = 0; i < current.length; i++) {
        expect(identical(r.servers[i], current[i]), isTrue, reason: '$i');
      }
    });

    test('accendere un\'app spenta in Impostazioni la rifà dal preset, '
        'accesa, al suo posto e con la sua fiducia', () {
      final r = withCraftServer(
        [_browser, parkedGrid, oldPdf],
        _app('gridcraft'),
        true,
        _moreRoots,
      );
      expect(r.clash, isFalse);
      expect(r.servers, [
        _browser,
        craftMcpServer(_app('gridcraft'), _moreRoots, trusted: true),
        oldPdf,
      ]);
      expect(identical(r.servers.last, oldPdf), isTrue);
    });

    test('spegnere toglie solo le voci di quell\'app, spente e doppie '
        'comprese; le altre restano identiche', () {
      final current = [
        craftMcpServer(_app('photocraft'), _roots),
        parkedGrid,
        _browser,
        craftMcpServer(_app('photocraft'), _roots).copyWith(enabled: false),
        oldPdf,
      ];
      final r = withCraftServer(current, _app('photocraft'), false, _roots);
      expect(r.clash, isFalse);
      expect(r.servers, [parkedGrid, _browser, oldPdf]);
      expect(identical(r.servers[0], parkedGrid), isTrue);
      expect(identical(r.servers[2], oldPdf), isTrue);
    });

    test('due voci della stessa app: accesa resta la prima, al suo posto', () {
      final r = withCraftServer(
        [
          craftMcpServer(_app('photocraft'), _roots, trusted: true),
          _browser,
          craftMcpServer(_app('photocraft'), _roots),
        ],
        _app('photocraft'),
        true,
        _roots,
      );
      expect(r.servers, [
        craftMcpServer(_app('photocraft'), _roots, trusted: true),
        _browser,
      ]);
    });

    test('un server dell\'utente con quel nome: conflitto, e niente cambia; '
        'spegnere non lo toglie', () {
      final on = withCraftServer(
        [_userPhoto, parkedGrid],
        _app('photocraft'),
        true,
        _roots,
      );
      expect(on.clash, isTrue);
      expect(on.servers, [_userPhoto, parkedGrid]);
      expect(identical(on.servers.first, _userPhoto), isTrue);

      final off = withCraftServer(
        [_userPhoto, parkedGrid],
        _app('photocraft'),
        false,
        _roots,
      );
      expect(off.clash, isFalse);
      expect(off.servers, [_userPhoto, parkedGrid]);
    });

    test('pura e idempotente', () {
      final current = List<McpServerConfig>.unmodifiable([
        _browser,
        parkedGrid,
        oldPdf,
      ]);
      for (final on in [true, false]) {
        final once = withCraftServer(current, _app('wordcraft'), on, _roots);
        final twice = withCraftServer(
          once.servers,
          _app('wordcraft'),
          on,
          _roots,
        );
        expect(twice.servers, once.servers, reason: '$on');
      }
      expect(current, [_browser, parkedGrid, oldPdf]);
    });

    test('il launcher non ha un server MCP', () {
      for (final on in [true, false]) {
        expect(
          () => withCraftServer([_browser], craftLauncher, on, _roots),
          throwsArgumentError,
        );
      }
    });
  });

  group('withCraftServers', () {
    test('accendere aggiunge in coda; gli altri restano dove sono', () {
      final r = withCraftServers([_browser], {'photocraft'}, _roots);
      expect(r.servers, [_browser, craftMcpServer(_app('photocraft'), _roots)]);
      expect(identical(r.servers.first, _browser), isTrue);
      expect(r.clashes, isEmpty);
    });

    test('le app nuove entrano nell\'ordine del catalogo, non del set', () {
      final r = withCraftServers(const [], {
        'gridcraft',
        'photocraft',
        'pdfcraft',
      }, _roots);
      expect(
        r.servers.map((s) => s.name),
        orderedEquals(['photocraft', 'pdfcraft', 'gridcraft']),
      );
    });

    test('spegnere toglie solo quell\'app', () {
      final current = [
        craftMcpServer(_app('photocraft'), _roots),
        _browser,
        craftMcpServer(_app('gridcraft'), _roots),
      ];
      final r = withCraftServers(current, {'gridcraft'}, _roots);
      expect(r.servers, [_browser, craftMcpServer(_app('gridcraft'), _roots)]);
      expect(r.clashes, isEmpty);
    });

    test('un\'app già accesa resta al suo posto', () {
      final current = [
        craftMcpServer(_app('gridcraft'), _roots),
        _browser,
        craftMcpServer(_app('photocraft'), _roots),
      ];
      final r = withCraftServers(current, {
        'photocraft',
        'gridcraft',
        'pdfcraft',
      }, _roots);
      expect(
        r.servers.map((s) => s.name),
        orderedEquals(['gridcraft', 'browser', 'photocraft', 'pdfcraft']),
      );
    });

    test('root cambiate: argomenti e hint riscritti, fiducia tenuta', () {
      final current = [
        craftMcpServer(_app('photocraft'), _roots, trusted: true),
        _browser,
        craftMcpServer(_app('gridcraft'), _roots),
      ];
      final r = withCraftServers(current, {
        'photocraft',
        'gridcraft',
      }, _moreRoots);
      expect(r.servers, [
        craftMcpServer(_app('photocraft'), _moreRoots, trusted: true),
        _browser,
        craftMcpServer(_app('gridcraft'), _moreRoots),
      ]);
      expect(r.servers.first.args, contains('--filesystem=/mnt/lavori'));
      expect(r.servers.first.hint, contains('/mnt/lavori'));
      expect(r.servers.first.trusted, isTrue);
      expect(r.servers.last.trusted, isFalse);
      expect(identical(r.servers[1], _browser), isTrue);
    });

    test('una voce della suite ritoccata a mano torna al preset', () {
      const stale = McpServerConfig(
        name: 'vectorcraft',
        command: 'flatpak',
        args: [
          'run',
          'ai.storyteller.vectorcraft',
          'mcp',
          '--automation-read-root',
          '/tmp',
        ],
        enabled: false,
        trusted: true,
      );
      final r = withCraftServers([stale], {'vectorcraft'}, _roots);
      expect(r.servers, [
        craftMcpServer(_app('vectorcraft'), _roots, trusted: true),
      ]);
      expect(r.servers.single.enabled, isTrue);
    });

    test(
      'nome già preso da un server dell\'utente: conflitto, lui intatto',
      () {
        final r = withCraftServers(
          [_userPhoto, _browser],
          {'photocraft', 'pdfcraft'},
          _roots,
        );
        expect(r.clashes, ['photocraft']);
        expect(r.servers, [
          _userPhoto,
          _browser,
          craftMcpServer(_app('pdfcraft'), _roots),
        ]);
        expect(identical(r.servers.first, _userPhoto), isTrue);
      },
    );

    test('il conflitto ignora le maiuscole, come craftAppById', () {
      const mixed = McpServerConfig(name: 'PdfCraft', command: 'uvx');
      final r = withCraftServers([mixed], {'pdfcraft'}, _roots);
      expect(r.clashes, ['pdfcraft']);
      expect(r.servers, [mixed]);
    });

    test(
      'spegnere non toglie mai un server dell\'utente con lo stesso nome',
      () {
        final r = withCraftServers([_userPhoto, _browser], const {}, _roots);
        expect(r.servers, [_userPhoto, _browser]);
        expect(r.clashes, isEmpty);
      },
    );

    test('id sconosciute e il launcher sono ignorate', () {
      final r = withCraftServers(
        [_browser],
        {'artcraft-launcher', 'paintcraft'},
        _roots,
      );
      expect(r.servers, [_browser]);
      expect(r.clashes, isEmpty);
    });

    test('due voci della stessa app: resta la prima, al suo posto', () {
      // Due server con lo stesso slug si contenderebbero i nomi dei tool.
      final current = [
        craftMcpServer(_app('photocraft'), _roots, trusted: true),
        _browser,
        craftMcpServer(_app('photocraft'), _roots),
      ];
      final r = withCraftServers(current, {'photocraft'}, _roots);
      expect(r.servers, [
        craftMcpServer(_app('photocraft'), _roots, trusted: true),
        _browser,
      ]);
    });

    test('idempotente: applicata due volte = una', () {
      const userGrid = McpServerConfig(name: 'gridcraft', command: 'uvx');
      final current = [
        _browser,
        craftMcpServer(_app('photocraft'), _roots, trusted: true),
        userGrid,
        craftMcpServer(_app('soundcraft'), _roots),
      ];
      const ids = {'photocraft', 'pdfcraft', 'gridcraft'};
      final once = withCraftServers(current, ids, _moreRoots);
      expect(once.clashes, ['gridcraft']);
      final twice = withCraftServers(once.servers, ids, _moreRoots);
      expect(twice.servers, once.servers);
      expect(twice.clashes, once.clashes);
    });

    test('riapplicare le app accese con le stesse root non cambia nulla', () {
      // È ciò che fa la sincronizzazione delle root a ogni avvio.
      final current = withCraftServers(
        [_browser],
        {'photocraft', 'gridcraft'},
        _roots,
      ).servers;
      final r = withCraftServers(current, enabledCraftIds(current), _roots);
      expect(r.servers, current);
      expect(r.clashes, isEmpty);
    });

    test('pura: non tocca la lista che riceve', () {
      final current = List<McpServerConfig>.unmodifiable([
        _browser,
        craftMcpServer(_app('photocraft'), _roots),
      ]);
      final r = withCraftServers(current, {'gridcraft'}, _moreRoots);
      expect(current, hasLength(2));
      expect(r.servers, [
        _browser,
        craftMcpServer(_app('gridcraft'), _moreRoots),
      ]);
    });
  });

  group('rebuildCraftServers', () {
    test('un server spento e fidato tiene entrambi, con root e hint nuovi', () {
      final current = [
        craftMcpServer(
          _app('photocraft'),
          _roots,
          trusted: true,
        ).copyWith(enabled: false),
      ];
      final r = rebuildCraftServers(current, _moreRoots);
      expect(r, hasLength(1));
      expect(r.single.enabled, isFalse);
      expect(r.single.trusted, isTrue);
      expect(r.single.args, contains('--filesystem=/mnt/lavori'));
      expect(r.single.hint, contains('/mnt/lavori'));
      expect(
        r.single,
        craftMcpServer(
          _app('photocraft'),
          _moreRoots,
          trusted: true,
        ).copyWith(enabled: false),
      );
    });

    test('un server acceso e non fidato resta tale', () {
      final r = rebuildCraftServers([
        craftMcpServer(_app('gridcraft'), _roots),
      ], _moreRoots);
      expect(r.single.enabled, isTrue);
      expect(r.single.trusted, isFalse);
      expect(r.single, craftMcpServer(_app('gridcraft'), _moreRoots));
    });

    test('i server non della suite restano identici e al loro posto', () {
      final current = [
        _browser,
        craftMcpServer(_app('photocraft'), _roots, trusted: true),
        _userPhoto,
        craftMcpServer(_app('gridcraft'), _roots),
      ];
      final r = rebuildCraftServers(current, _moreRoots);
      expect(r, hasLength(4));
      expect(identical(r[0], _browser), isTrue);
      expect(r[1].name, 'photocraft');
      expect(r[1].args, contains('--filesystem=/mnt/lavori'));
      expect(identical(r[2], _userPhoto), isTrue);
      expect(r[3].name, 'gridcraft');
      expect(r[3].args, contains('--filesystem=/mnt/lavori'));
    });

    test('non aggiunge né toglie server: stessa lunghezza e stessi nomi', () {
      final current = [
        _browser,
        craftMcpServer(_app('pdfcraft'), _roots),
        craftMcpServer(_app('soundcraft'), _roots).copyWith(enabled: false),
      ];
      final r = rebuildCraftServers(current, _moreRoots);
      expect(
        r.map((s) => s.name),
        orderedEquals(['browser', 'pdfcraft', 'soundcraft']),
      );
    });

    test('applicata due volte = una', () {
      final current = [
        _browser,
        craftMcpServer(
          _app('photocraft'),
          _roots,
          trusted: true,
        ).copyWith(enabled: false),
        _userPhoto,
        craftMcpServer(_app('gridcraft'), _roots),
      ];
      final once = rebuildCraftServers(current, _moreRoots);
      final twice = rebuildCraftServers(once, _moreRoots);
      expect(twice, once);
    });

    test('con le stesse root non cambia nulla', () {
      final current = [
        _browser,
        craftMcpServer(_app('photocraft'), _roots, trusted: true),
        craftMcpServer(_app('gridcraft'), _roots).copyWith(enabled: false),
      ];
      expect(rebuildCraftServers(current, _roots), current);
    });

    test('lista vuota o senza server della suite: restituita invariata', () {
      expect(rebuildCraftServers(const [], _roots), isEmpty);
      final userOnly = [_browser, _userPhoto];
      final r = rebuildCraftServers(userOnly, _moreRoots);
      expect(r, userOnly);
      expect(identical(r[0], _browser), isTrue);
      expect(identical(r[1], _userPhoto), isTrue);
    });

    test('pura: non tocca la lista che riceve', () {
      final current = List<McpServerConfig>.unmodifiable([
        _browser,
        craftMcpServer(_app('photocraft'), _roots),
      ]);
      final r = rebuildCraftServers(current, _moreRoots);
      expect(current[1].args, isNot(contains('--filesystem=/mnt/lavori')));
      expect(r[1].args, contains('--filesystem=/mnt/lavori'));
    });
  });
}
