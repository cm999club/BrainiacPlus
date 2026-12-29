import 'dart:collection';
import 'dart:convert';

import 'package:brainiac_plus/core/platform/tool_downloads.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_catalog.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_http_transport.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/mcp_login_provider.dart';
import 'package:brainiac_plus/features/settings/screens/pages/mcp_catalog_page.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/mcp/mcp_server_avatar.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/mcp/mcp_server_card.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/mcp_servers_section.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../../support/find_tooltip.dart';

/// A registry with what the page reads, and the tools of each server.
class _Registry implements McpRegistry {
  _Registry({this.tools = const {}, this.fails = const {}});

  /// Server → (tool name, shown).
  final Map<String, List<(String, bool)>> tools;
  final Map<String, String> fails;

  /// Every server that did not fail is connected: one missing here would
  /// spin «Connessione…» forever, and a pumpAndSettle with it.
  @override
  Map<String, int> get toolCountByServer => _Connected({
    for (final e in tools.entries) e.key: e.value.where((t) => t.$2).length,
  }, fails.keys.toSet());

  @override
  Map<String, ({int shown, int total})> get toolStatsByServer => {
    for (final e in tools.entries)
      e.key: (shown: e.value.where((t) => t.$2).length, total: e.value.length),
  };

  @override
  Map<String, List<({String name, String description, bool shown})>>
  get toolsByServer => {
    for (final e in tools.entries)
      e.key: [
        for (final (name, shown) in e.value)
          (name: name, description: 'Does $name.', shown: shown),
      ],
  };

  @override
  Map<String, String> get failures => fails;

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A server with no tools listed counts as connected with none.
class _Connected extends MapBase<String, int> {
  _Connected(this._counts, this._failed);

  final Map<String, int> _counts;
  final Set<String> _failed;

  @override
  int? operator [](Object? key) =>
      _counts[key] ?? (_failed.contains(key) ? null : 0);

  @override
  void operator []=(String key, int value) => throw UnsupportedError('');

  @override
  void clear() => throw UnsupportedError('');

  @override
  Iterable<String> get keys => _counts.keys;

  @override
  int? remove(Object? key) => throw UnsupportedError('');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  var connects = 0;

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    required List<McpServerConfig> servers,
    required McpRegistry registry,
    Size surface = const Size(900, 2600),
    List<Override> extra = const [],
    Widget? home,
  }) async {
    tester.view.physicalSize = surface;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    connects = 0;
    final container = ProviderContainer(
      overrides: [
        mcpConnectionProvider.overrideWith((ref) async {
          connects++;
          return registry;
        }),
        ...extra,
      ],
    );
    addTearDown(container.dispose);
    await container
        .read(extendedSettingsProvider.notifier)
        .setSettings(ExtendedAppSettings(mcpServers: servers));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home:
              home ??
              const Scaffold(
                body: SingleChildScrollView(child: McpServersSection()),
              ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  List<McpServerConfig> saved(ProviderContainer c) =>
      c.read(extendedSettingsProvider).mcpServers;

  const files = McpServerConfig(
    name: 'files',
    command: 'npx',
    args: ['fs'],
    env: {'API_KEY': 'segreto-123'},
    trusted: true,
    allowedTools: ['read'],
    timeoutSeconds: 90,
  );

  Text statValue(WidgetTester tester, String label) {
    final tile = find.ancestor(
      of: find.text(label),
      matching: find.byType(MergeSemantics),
    );
    return tester.widget<Text>(
      find.descendant(of: tile, matching: find.byType(Text)).first,
    );
  }

  testWidgets('the overview counts servers, active, tools and the ones to '
      'check', (tester) async {
    await pump(
      tester,
      servers: const [
        files,
        McpServerConfig(name: 'git', command: 'uvx'),
        McpServerConfig(name: 'off', command: 'x', enabled: false),
      ],
      registry: _Registry(
        tools: {
          'files': [('read', true), ('write', false)],
        },
        fails: {'git': 'command not found: uvx'},
      ),
    );

    expect(statValue(tester, 'Server').data, '3');
    expect(statValue(tester, 'Attivi').data, '2');
    expect(statValue(tester, 'Strumenti all\'agente').data, '1');
    expect(statValue(tester, 'Da controllare').data, '1');
  });

  testWidgets('«Riprova» on a failed server reconnects', (tester) async {
    await pump(
      tester,
      servers: const [McpServerConfig(name: 'git', command: 'uvx')],
      registry: _Registry(fails: {'git': 'command not found: uvx'}),
    );
    expect(connects, 1);

    await tester.tap(find.text('Riprova'));
    await tester.pumpAndSettle();
    expect(connects, 2);
  });

  testWidgets('the filters appear from four servers and narrow the list', (
    tester,
  ) async {
    await pump(
      tester,
      servers: const [
        McpServerConfig(name: 'a', command: 'x'),
        McpServerConfig(name: 'b', command: 'x'),
        McpServerConfig(name: 'c', command: 'x', enabled: false),
        McpServerConfig(name: 'd', command: 'x'),
      ],
      registry: _Registry(
        tools: {
          'a': [('t', true)],
          'b': [('t', true)],
        },
        fails: {'d': 'boom'},
      ),
    );

    expect(find.byType(McpServerCard), findsNWidgets(4));
    await tester.tap(find.byKey(const ValueKey('mcp.filter.attention')));
    await tester.pumpAndSettle();
    expect(find.byType(McpServerCard), findsOneWidget);
    expect(find.byKey(const ValueKey('d')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('mcp.filter.off')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('c')), findsOneWidget);
    expect(find.byType(McpServerCard), findsOneWidget);
  });

  testWidgets('with fewer servers there are no filters', (tester) async {
    await pump(
      tester,
      servers: const [files],
      registry: _Registry(
        tools: {
          'files': [('read', true)],
        },
      ),
    );
    expect(find.byKey(const ValueKey('mcp.filter.all')), findsNothing);
  });

  testWidgets('wide, the cards stand two by two', (tester) async {
    await pump(
      tester,
      surface: const Size(1240, 1600),
      servers: const [
        McpServerConfig(name: 'a', command: 'x'),
        McpServerConfig(name: 'b', command: 'x'),
      ],
      registry: _Registry(
        tools: {
          'a': [('t', true)],
          'b': [('t', true)],
        },
      ),
    );
    final a = tester.getTopLeft(find.byKey(const ValueKey('a')));
    final b = tester.getTopLeft(find.byKey(const ValueKey('b')));
    expect(a.dy, b.dy);
    expect(b.dx, greaterThan(a.dx));
  });

  group('details', () {
    Future<ProviderContainer> open(WidgetTester tester) async {
      final c = await pump(
        tester,
        servers: const [files],
        registry: _Registry(
          tools: {
            'files': [('read', true), ('write', false), ('move', false)],
          },
        ),
      );
      await tester.tap(find.byKey(const ValueKey('mcp.details.files')));
      await tester.pumpAndSettle();
      return c;
    }

    testWidgets('show timeout and the env names, never the values', (
      tester,
    ) async {
      await open(tester);
      expect(find.text('90 s'), findsOneWidget);
      expect(find.text('API_KEY'), findsOneWidget);
      expect(find.textContaining('segreto-123'), findsNothing);
    });

    testWidgets('ticking a tool adds it to the allowlist, in the server '
        'order, keeping the rest of the server', (tester) async {
      final c = await open(tester);
      await tester.tap(find.text('move'));
      await tester.pumpAndSettle();

      final s = saved(c).single;
      expect(s.allowedTools, ['read', 'move']);
      expect(s.trusted, isTrue);
      expect(s.timeoutSeconds, 90);
      expect(s.env, files.env);
    });

    testWidgets('«Tutti gli strumenti» clears the allowlist, and off again '
        'starts from what the model sees', (tester) async {
      final c = await open(tester);
      await tester.tap(find.text('Tutti gli strumenti'));
      await tester.pumpAndSettle();
      expect(saved(c).single.allowedTools, isNull);
    });

    testWidgets('a name the server does not offer is pointed out', (
      tester,
    ) async {
      await pump(
        tester,
        servers: const [
          McpServerConfig(name: 'p', command: 'x', allowedTools: ['gone']),
        ],
        registry: _Registry(
          tools: {
            'p': [('here', false)],
          },
        ),
      );
      await tester.tap(find.byKey(const ValueKey('mcp.details.p')));
      await tester.pumpAndSettle();
      expect(find.textContaining('«gone»'), findsOneWidget);
    });
  });

  group('edit', () {
    testWidgets('prefills the form and keeps trust, allowlist and the '
        'switch; a rename keeps the place', (tester) async {
      final c = await pump(
        tester,
        servers: const [
          files,
          McpServerConfig(name: 'git', command: 'uvx'),
        ],
        registry: _Registry(
          tools: {
            'files': [('read', true)],
            'git': [('log', true)],
          },
        ),
      );
      await tester.tap(findTooltip('Modifica files'));
      await tester.pumpAndSettle();

      expect(find.text('Modifica server MCP'), findsOneWidget);
      final fields = find.descendant(
        of: find.byType(McpServerDialog),
        matching: find.byType(TextField),
      );
      expect(tester.widget<TextField>(fields.at(0)).controller!.text, 'files');
      // Il valore della variabile c'è ma è nascosto.
      final value = tester.widget<TextField>(fields.at(4));
      expect(value.controller!.text, 'segreto-123');
      expect(value.obscureText, isTrue);

      await tester.enterText(fields.at(0), 'cartelle');
      await tester.tap(find.text('Salva'));
      await tester.pumpAndSettle();

      expect(saved(c).map((s) => s.name), ['cartelle', 'git']);
      final s = saved(c).first;
      expect(s.trusted, isTrue);
      expect(s.allowedTools, ['read']);
      expect(s.timeoutSeconds, 90);
      expect(s.env, files.env);
    });

    testWidgets('renaming onto another server is refused', (tester) async {
      await pump(
        tester,
        servers: const [
          files,
          McpServerConfig(name: 'git', command: 'uvx'),
        ],
        registry: _Registry(),
      );
      await tester.tap(findTooltip('Modifica files'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find
            .descendant(
              of: find.byType(McpServerDialog),
              matching: find.byType(TextField),
            )
            .first,
        'git',
      );
      await tester.tap(find.text('Salva'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Esiste già'), findsOneWidget);
    });

    testWidgets('a bad timeout is refused, an empty one is the default', (
      tester,
    ) async {
      final c = await pump(
        tester,
        servers: const [files],
        registry: _Registry(),
      );
      await tester.tap(findTooltip('Modifica files'));
      await tester.pumpAndSettle();
      final timeout = find.byKey(const ValueKey('mcp.form.timeout'));
      await tester.enterText(timeout, '0');
      await tester.tap(find.text('Salva'));
      await tester.pumpAndSettle();
      expect(find.textContaining('da 1 a 3600'), findsOneWidget);

      await tester.enterText(timeout, '');
      await tester.tap(find.text('Salva'));
      await tester.pumpAndSettle();
      expect(saved(c).single.timeoutSeconds, isNull);
    });
  });

  group('add', () {
    testWidgets('a template with a path to fill is refused until filled', (
      tester,
    ) async {
      final c = await pump(tester, servers: const [], registry: _Registry());
      await tester.tap(find.text('Aggiungi server MCP'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mcp.template.files')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Aggiungi'));
      await tester.pumpAndSettle();
      expect(find.textContaining('/percorso/della/cartella'), findsWidgets);
      expect(saved(c), isEmpty);

      final args = find
          .descendant(
            of: find.byType(McpServerDialog),
            matching: find.byType(TextField),
          )
          .at(2);
      await tester.enterText(
        args,
        '-y\n@modelcontextprotocol/server-filesystem@2.4.1\n/home/me/docs',
      );
      await tester.tap(find.text('Aggiungi'));
      await tester.pumpAndSettle();
      final s = saved(c).single;
      expect(s.name, 'files');
      expect(s.args.last, '/home/me/docs');
      expect(s.trusted, isFalse);
    });

    testWidgets('every template is pinned to a version', (tester) async {
      for (final t in McpServerTemplate.all) {
        // Un programma installato a parte è fissato dal suo comando
        // d'installazione, non dagli argomenti.
        // Un server remoto non gira su questa macchina: niente da fissare.
        if (t.isRemote) {
          expect(t.command, isEmpty, reason: t.id);
          expect(Uri.parse(t.url!).scheme, 'https', reason: t.id);
          continue;
        }
        // Uno che l'app scarica da sé ha la versione nel suo archivio.
        if (t.installId case final id?) {
          expect(kToolDownloads[id]?.version, isNotNull, reason: t.id);
          continue;
        }
        final install = t.install;
        final pinned = install != null
            ? RegExp(r'--version \d+\.\d+\.\d+').hasMatch(install)
            : t.args.any(
                (a) =>
                    RegExp(r'@\d+\.\d+\.\d+$').hasMatch(a) ||
                    a.contains('==') ||
                    // Sorgente git a un commit: 40 esadecimali, non un tag.
                    RegExp(r'^git\+https://.+@[0-9a-f]{40}$').hasMatch(a),
              );
        expect(pinned, isTrue, reason: t.id);
      }
    });

    testWidgets('the Blender template starts untrusted with only its local '
        'tools, a longer timeout and its hint', (tester) async {
      final c = await pump(tester, servers: const [], registry: _Registry());
      await tester.tap(find.text('Aggiungi server MCP'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mcp.template.blender')));
      await tester.pumpAndSettle();
      // Nel modulo: la stessa nota sta anche nella galleria della pagina.
      expect(
        find.descendant(
          of: find.byType(McpServerDialog),
          matching: find.textContaining(
            'cargo install blender-mcp-rs --version 1.9.0',
          ),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Aggiungi'));
      await tester.pumpAndSettle();
      final s = saved(c).single;
      expect(s.name, 'blender');
      expect(s.command, 'blender-mcp-rs');
      expect(s.trusted, isFalse);
      expect(s.timeoutSeconds, 120);
      expect(s.hint, contains('Connect'));
      expect(s.allowedTools, [
        'get_scene_info',
        'get_object_info',
        'get_viewport_screenshot',
        'execute_blender_code',
      ]);
    });

    testWidgets('the Sculta template runs the pinned package through npx', (
      tester,
    ) async {
      final c = await pump(tester, servers: const [], registry: _Registry());
      await tester.tap(find.text('Aggiungi server MCP'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mcp.template.sculta')));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(McpServerDialog),
          matching: find.textContaining('GPL-3.0'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Aggiungi'));
      await tester.pumpAndSettle();
      final s = saved(c).single;
      expect(s.command, 'npx');
      expect(s.args, ['-y', 'sculta-3d@0.5.1', 'mcp']);
      expect(s.trusted, isFalse);
      expect(s.allowedTools, isNull);
      expect(s.hint, contains('progetto'));
    });
  });

  group('the five of 2026-12-14', () {
    testWidgets('remote templates sit under «remote»; a token left in '
        '<…> is refused, Supabase goes in read-only', (tester) async {
      final c = await pump(tester, servers: const [], registry: _Registry());
      await tester.tap(find.text('Aggiungi server MCP'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mcp.template.github')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('mcp.form.kind.remote')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mcp.template.files')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('mcp.template.github')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Aggiungi'));
      await tester.pumpAndSettle();
      expect(find.textContaining('<GITHUB_PAT>'), findsWidgets);
      expect(saved(c), isEmpty);

      await tester.tap(find.byKey(const ValueKey('mcp.template.supabase')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Aggiungi'));
      await tester.pumpAndSettle();
      final s = saved(c).single;
      expect(s.name, 'supabase');
      expect(s.url, 'https://mcp.supabase.com/mcp?read_only=true');
      expect(s.command, isEmpty);
      expect(s.headers, isEmpty);
      expect(s.trusted, isFalse);
    });

    testWidgets('Context7 is the remote server of its README', (tester) async {
      final c = await pump(tester, servers: const [], registry: _Registry());
      await tester.tap(find.text('Aggiungi server MCP'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mcp.form.kind.remote')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mcp.template.context7')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Aggiungi'));
      await tester.pumpAndSettle();
      expect(saved(c).single.url, 'https://mcp.context7.com/mcp');
    });

    testWidgets('Chrome DevTools: pinned, isolated, no statistics', (
      tester,
    ) async {
      final c = await pump(tester, servers: const [], registry: _Registry());
      await tester.tap(find.text('Aggiungi server MCP'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('mcp.template.chrome-devtools')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Aggiungi'));
      await tester.pumpAndSettle();
      final s = saved(c).single;
      expect(s.command, 'npx');
      expect(s.args, [
        '-y',
        'chrome-devtools-mcp@1.17.0',
        '--isolated',
        '--no-usage-statistics',
      ]);
      expect(s.env, {'CHROME_DEVTOOLS_MCP_NO_UPDATE_CHECKS': '1'});
      expect(s.onDemand, isTrue);
    });
  });

  testWidgets('«Incolla configurazione» adds the servers of a README block, '
      'untrusted, and says what it leaves out', (tester) async {
    final c = await pump(
      tester,
      servers: const [files],
      registry: _Registry(
        tools: {
          'files': [('read', true)],
        },
      ),
    );
    await tester.tap(find.text('Incolla configurazione'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('mcp.import.text')),
      '{"mcpServers": {'
      '"time": {"command": "uvx", "args": ["mcp-server-time"]},'
      '"files": {"command": "npx"},'
      '"web": {"url": "https://example.com/mcp"},'
      '"old": {"type": "sse", "url": "https://example.com/sse"}}}',
    );
    await tester.pumpAndSettle();
    expect(find.text('2 server pronti'), findsOneWidget);
    expect(find.textContaining('«files» lasciato fuori'), findsOneWidget);
    expect(find.textContaining('«old» lasciato fuori'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('mcp.import.add')));
    await tester.pumpAndSettle();
    expect(saved(c).map((s) => s.name), ['files', 'time', 'web']);
    expect(saved(c).last.url, 'https://example.com/mcp');
    expect(saved(c).last.trusted, isFalse);
  });

  group('icons, search and the gallery', () {
    testWidgets('every card shows its server\'s icon, with the status dot', (
      tester,
    ) async {
      await pump(
        tester,
        servers: const [
          McpServerConfig(
            name: 'browser',
            command: 'npx',
            args: ['-y', '@playwright/mcp@0.0.83'],
          ),
          McpServerConfig(name: 'notes', command: 'my-notes'),
        ],
        registry: _Registry(
          tools: {
            'browser': [('open', true)],
            'notes': [('read', true)],
          },
        ),
      );
      final browser = tester.widget<McpServerAvatar>(
        find.byKey(const ValueKey('mcp.avatar.browser')),
      );
      expect(browser.brand.id, 'playwright');
      expect(browser.status, isNotNull);
      final notes = tester.widget<McpServerAvatar>(
        find.byKey(const ValueKey('mcp.avatar.notes')),
      );
      expect(notes.brand.known, isFalse);
      expect(notes.brand.monogram, 'NO');
      // Il programma accanto al comando, quando il nome non lo dice.
      expect(
        find.textContaining('Playwright', findRichText: true),
        findsWidgets,
      );
    });

    testWidgets('the search narrows by name, command or program', (
      tester,
    ) async {
      await pump(
        tester,
        servers: const [
          McpServerConfig(name: 'a', command: 'uvx', args: ['mcp-server-git']),
          McpServerConfig(name: 'b', command: 'x'),
          McpServerConfig(name: 'c', command: 'x'),
          McpServerConfig(name: 'd', command: 'blender-mcp-rs'),
        ],
        registry: _Registry(
          tools: {
            'a': [('t', true)],
            'b': [('t', true)],
            'c': [('t', true)],
            'd': [('t', true)],
          },
        ),
      );
      expect(find.byType(McpServerCard), findsNWidgets(4));

      await tester.enterText(find.byKey(const ValueKey('mcp.search')), 'blend');
      await tester.pumpAndSettle();
      expect(find.byType(McpServerCard), findsOneWidget);
      expect(find.byKey(const ValueKey('d')), findsOneWidget);

      await tester.enterText(find.byKey(const ValueKey('mcp.search')), 'zzz');
      await tester.pumpAndSettle();
      expect(find.byType(McpServerCard), findsNothing);
      expect(find.text('Nessun server trovato per «zzz».'), findsOneWidget);

      await tester.tap(findTooltip('Svuota la ricerca'));
      await tester.pumpAndSettle();
      expect(find.byType(McpServerCard), findsNWidgets(4));
    });

    testWidgets('the gallery lists every template, marks the added ones and '
        'opens the form filled in', (tester) async {
      final c = await pump(
        tester,
        servers: const [
          McpServerConfig(
            name: 'time',
            command: 'uvx',
            args: ['mcp-server-time==2026.11.27'],
          ),
        ],
        registry: _Registry(
          tools: {
            'time': [('now', true)],
          },
        ),
      );
      for (final tpl in McpServerTemplate.all) {
        expect(
          find.byKey(ValueKey('mcp.gallery.${tpl.id}')),
          findsOneWidget,
          reason: tpl.id,
        );
      }
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('mcp.gallery.time')),
          matching: find.byType(Tooltip),
        ),
        findsOneWidget,
      );

      await tester.ensureVisible(
        find.byKey(const ValueKey('mcp.gallery.fetch')),
      );
      await tester.tap(find.byKey(const ValueKey('mcp.gallery.fetch')));
      await tester.pumpAndSettle();
      expect(find.byType(McpServerDialog), findsOneWidget);
      expect(find.text('fetch'), findsWidgets);
      await tester.tap(find.text('Aggiungi').last);
      await tester.pumpAndSettle();
      expect(saved(c).map((s) => s.name), ['time', 'fetch']);
      expect(saved(c).last.args, McpServerTemplate.fetch.args);
      expect(saved(c).last.trusted, isFalse);
    });

    testWidgets('the overview shows the icons of the servers that are on', (
      tester,
    ) async {
      await pump(
        tester,
        servers: const [
          files,
          McpServerConfig(name: 'off', command: 'x', enabled: false),
        ],
        registry: _Registry(
          tools: {
            'files': [('read', true)],
          },
        ),
      );
      final strip = find.byKey(const ValueKey('mcp.overview.faces'));
      expect(strip, findsOneWidget);
      expect(
        find.descendant(of: strip, matching: find.byType(McpServerAvatar)),
        findsOneWidget,
      );
    });
  });

  group('remote servers and the catalogue', () {
    testWidgets('the form adds a remote server with its headers, and refuses '
        'plain http', (tester) async {
      final c = await pump(tester, servers: const [], registry: _Registry());
      await tester.tap(find.text('Aggiungi server MCP'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mcp.form.kind.remote')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mcp.template.files')), findsNothing);

      final fields = find.descendant(
        of: find.byType(McpServerDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(fields.at(0), 'notion');
      await tester.enterText(
        find.byKey(const ValueKey('mcp.form.url')),
        'http://mcp.notion.com/mcp',
      );
      await tester.enterText(fields.at(2), 'Authorization');
      await tester.enterText(fields.at(3), 'Bearer k');
      await tester.tap(find.text('Aggiungi'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Indirizzo non accettato'), findsOneWidget);
      expect(saved(c), isEmpty);

      await tester.enterText(
        find.byKey(const ValueKey('mcp.form.url')),
        'https://mcp.notion.com/mcp',
      );
      await tester.tap(find.text('Aggiungi'));
      await tester.pumpAndSettle();
      final s = saved(c).single;
      expect(s.isRemote, isTrue);
      expect(s.url, 'https://mcp.notion.com/mcp');
      expect(s.headers, {'Authorization': 'Bearer k'});
      expect(s.args, isEmpty);
      expect(s.trusted, isFalse);
    });

    testWidgets('a remote that wants a login offers «Accedi», and logging in '
        'reconnects', (tester) async {
      final logins = _FakeLogins();
      await pump(
        tester,
        servers: const [
          McpServerConfig(
            name: 'notion',
            command: '',
            url: 'https://mcp.notion.com/mcp',
          ),
        ],
        registry: _Registry(
          fails: {'notion': 'transport error: $kMcpLoginNeeded: premi'},
        ),
        extra: [mcpLoginsProvider.overrideWithValue(logins)],
      );
      final avatar = tester.widget<McpServerAvatar>(
        find.byKey(const ValueKey('mcp.avatar.notion')),
      );
      expect(avatar.brand.id, 'notion');
      expect(
        find.text('https://mcp.notion.com/mcp', findRichText: true),
        findsWidgets,
      );
      expect(connects, 1);
      await tester.tap(find.byKey(const ValueKey('mcp.login')));
      await tester.pumpAndSettle();
      expect(logins.asked, ['https://mcp.notion.com/mcp']);
      expect(connects, 2);
      expect(find.text('Esci'), findsOneWidget);
    });

    testWidgets('the catalogue searches the registry and adds a server '
        'through the form, untrusted and pinned', (tester) async {
      final c = await pump(
        tester,
        servers: const [],
        registry: _Registry(),
        home: const McpCatalogPage(),
        extra: [
          mcpCatalogClientProvider.overrideWithValue(
            McpCatalogClient(
              get: (url) async => (
                status: 200,
                body: jsonEncode({
                  'servers': [
                    {
                      'server': {
                        'name': 'io.github.acme/notes-mcp',
                        'title': 'Notes',
                        'description': 'Your notes.',
                        'version': '2.1.0',
                        'packages': [
                          {
                            'registryType': 'npm',
                            'identifier': '@acme/notes-mcp',
                            'version': '2.1.0',
                            'transport': {'type': 'stdio'},
                          },
                        ],
                      },
                    },
                    {
                      'server': {
                        'name': 'io.github.acme/docker-only',
                        'version': '1.0.0',
                        'packages': [
                          {
                            'registryType': 'oci',
                            'identifier': 'ghcr.io/acme/x:1',
                            'transport': {'type': 'stdio'},
                          },
                        ],
                      },
                    },
                  ],
                  'metadata': {},
                }),
              ),
            ),
          ),
        ],
      );
      expect(find.textContaining('il catalogo si legge solo'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('mcp.catalog.suggest.notion')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(
          const ValueKey('mcp.catalog.entry.io.github.acme/notes-mcp'),
        ),
        findsOneWidget,
      );
      // Solo quelli che l'app sa avviare, finché l'interruttore è acceso.
      expect(
        find.byKey(
          const ValueKey('mcp.catalog.entry.io.github.acme/docker-only'),
        ),
        findsNothing,
      );
      await tester.tap(
        find.byKey(const ValueKey('mcp.catalog.add.io.github.acme/notes-mcp')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Aggiungi').last);
      await tester.pumpAndSettle();
      final s = saved(c).single;
      expect(s.name, 'notes');
      expect(s.args, ['-y', '@acme/notes-mcp@2.1.0']);
      expect(s.trusted, isFalse);
      expect(find.textContaining('aggiunto, non fidato'), findsOneWidget);
    });
  });
}

class _FakeLogins implements McpLogins {
  final asked = <String>[];
  final _in = <String>{};

  @override
  bool isLoggedIn(String url) => _in.contains(url);

  @override
  Future<void> login(String url) async {
    asked.add(url);
    _in.add(url);
  }

  @override
  void logout(String url) => _in.remove(url);
}
