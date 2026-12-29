import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/platform/dependencies.dart';
import 'package:brainiac_plus/core/platform/dependency_probe.dart';
import 'package:brainiac_plus/core/platform/host_os.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';
import 'package:brainiac_plus/features/connections/dependencies/dependencies_providers.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/mcp/mcp_form_slots.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/mcp/mcp_server_dialog.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/mcp/mcp_server_templates.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../../support/find_tooltip.dart';
import '../../../../../support/png_fonts.dart';

const _frame = ValueKey('frame');
const _wide = Size(1280, 860);
const _narrow = Size(760, 860);
final _png = Platform.environment['MCP_DIALOG_PNG'];

Finder _key(String id) => find.byKey(ValueKey('mcp.form.$id'));

void main() {
  McpServerConfig? added;
  var closed = false;

  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> open(
    WidgetTester tester, {
    Size size = _wide,
    McpServerDialog dialog = const McpServerDialog(),
    String? folder,
  }) async {
    if (_png != null) await tester.runAsync(loadPngFonts);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    added = null;
    closed = false;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          mcpFolderPickerProvider.overrideWithValue((_) async => folder),
          dependencyStatesProvider.overrideWith(
            (ref) => [
              for (final d in dependenciesOn(HostOs.linux))
                DependencyState(d, path: '/usr/bin/${d.id}'),
            ],
          ),
        ],
        child: RepaintBoundary(
          key: _frame,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.darkTheme,
            home: Scaffold(
              backgroundColor: const Color(0xFF12101F),
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () async {
                    added = await showDialog(
                      context: context,
                      builder: (_) => dialog,
                    );
                    closed = true;
                  },
                  child: const Text('apri'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('apri'));
    await tester.pumpAndSettle();
  }

  /// `MCP_DIALOG_PNG=<folder>` writes what the person sees.
  Future<void> shot(WidgetTester tester, String name) async {
    expect(tester.takeException(), isNull);
    if (_png == null) return;
    await tester.runAsync(() async {
      final image = await tester
          .renderObject<RenderRepaintBoundary>(find.byKey(_frame))
          .toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$_png/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  Future<void> tap(WidgetTester tester, Finder what) async {
    await tester.ensureVisible(what);
    await tester.pumpAndSettle();
    await tester.tap(what);
    await tester.pumpAndSettle();
  }

  Future<void> choose(WidgetTester tester, String id) =>
      tap(tester, find.byKey(ValueKey('mcp.template.$id')));

  group('wide window', () {
    testWidgets('list and form side by side; the own server first', (
      tester,
    ) async {
      await open(
        tester,
        dialog: const McpServerDialog(existingNames: {'fetch', 'time'}),
      );
      expect(_key('own'), findsOneWidget);
      expect(_key('paste'), findsOneWidget);
      expect(_key('back'), findsNothing);
      expect(findTooltip('Già aggiunto'), findsNWidgets(2));
      await shot(tester, '01-larga-il-tuo-server');
    });

    testWidgets('a folder server asks for the folder only, picked with the '
        'system window', (tester) async {
      await open(tester, folder: '/home/me/Progetti');
      await choose(tester, 'files');
      expect(_key('command'), findsNothing);
      expect(_key('/percorso/della/cartella'), findsOneWidget);
      await shot(tester, '02-larga-cartella');

      await tap(tester, _key('submit'));
      expect(closed, isFalse);
      expect(find.textContaining('Scegli una cartella'), findsOneWidget);
      await shot(tester, '03-larga-errore');

      await tap(tester, _key('pick./percorso/della/cartella'));
      expect(find.textContaining('Scegli una cartella'), findsNothing);
      await shot(tester, '04-larga-cartella-scelta');
      await tap(tester, _key('submit'));
      expect(
        added!.args,
        McpServerTemplate.files.args.toList()..last = '/home/me/Progetti',
      );
      expect(added!.trusted, isFalse);
    });

    testWidgets('a second folder gets a free name by itself', (tester) async {
      await open(
        tester,
        folder: '/a',
        dialog: const McpServerDialog(
          existingNames: {'files'},
          template: McpServerTemplate.files,
        ),
      );
      await tap(tester, _key('pick./percorso/della/cartella'));
      await tap(tester, _key('submit'));
      expect(added!.name, 'files-2');
    });

    testWidgets('a token is asked for, hidden, and lands in its header', (
      tester,
    ) async {
      await open(tester);
      await choose(tester, 'github');
      final field = _key('<GITHUB_PAT>');
      expect(
        tester
            .widget<EditableText>(
              find.descendant(of: field, matching: find.byType(EditableText)),
            )
            .obscureText,
        isTrue,
      );
      await tester.enterText(field, 'ghp_prova');
      await tester.pump();
      await shot(tester, '05-larga-token');
      await tap(tester, _key('submit'));
      expect(added!.headers.values, contains('Bearer ghp_prova'));
    });

    testWidgets('nothing to fill in: said, and added in one tap', (
      tester,
    ) async {
      await open(tester);
      await choose(tester, 'playwright');
      expect(
        find.text("Non serve altro: puoi aggiungerlo così com'è."),
        findsOneWidget,
      );
      await shot(tester, '06-larga-niente-da-fare');
      await tap(tester, _key('setup'));
      expect(_key('command'), findsOneWidget);
      await shot(tester, '07-larga-configurazione-aperta');
      await tap(tester, _key('submit'));
      expect(added!.command, McpServerTemplate.playwright.command);
    });

    testWidgets('every template opens without errors in both widths', (
      tester,
    ) async {
      for (final size in const [_wide, _narrow, Size(420, 800)]) {
        for (final tpl in McpServerTemplate.all) {
          await open(
            tester,
            size: size,
            dialog: McpServerDialog(template: tpl),
          );
          expect(tester.takeException(), isNull, reason: '${tpl.id} $size');
          await tester.pumpWidget(const SizedBox());
        }
      }
    });
  });

  group('paste', () {
    testWidgets('a README command fills the form', (tester) async {
      await open(tester);
      await tester.enterText(
        _key('paste'),
        'claude mcp add -e NOTES_DIR=/home/me/note notes -- npx -y notes-mcp',
      );
      await tester.pumpAndSettle();
      await shot(tester, '08-larga-incolla');
      await tap(tester, _key('submit'));
      expect(added!.name, 'notes');
      expect(added!.args, ['-y', 'notes-mcp']);
      expect(added!.env, {'NOTES_DIR': '/home/me/note'});
    });

    testWidgets('more than one server: the person picks', (tester) async {
      await open(tester);
      await tester.enterText(
        _key('paste'),
        '{"mcpServers": {"a": {"command": "npx", "args": ["x"]}, '
        '"b": {"url": "https://b.dev/mcp"}}}',
      );
      await tester.pumpAndSettle();
      await shot(tester, '09-larga-piu-server');
      await tap(tester, _key('pasted.b'));
      await tap(tester, _key('submit'));
      expect(added!.url, 'https://b.dev/mcp');
    });

    testWidgets('prose is refused gently and leaves the fields alone', (
      tester,
    ) async {
      await open(tester);
      await tester.enterText(_key('name'), 'mio');
      await tester.enterText(_key('paste'), 'installa questo server');
      await tester.pumpAndSettle();
      expect(find.text('mio'), findsOneWidget);
      await tap(tester, _key('submit'));
      expect(closed, isFalse);
    });

    testWidgets('from the clipboard', (tester) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => call.method == 'Clipboard.getData'
            ? {'text': 'https://mcp.notion.com/mcp'}
            : null,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await open(tester);
      await tap(tester, _key('pasteClipboard'));
      await tap(tester, _key('submit'));
      expect(added!.name, 'notion');
      expect(added!.url, 'https://mcp.notion.com/mcp');
    });
  });

  group('narrow window', () {
    testWidgets('list, then form, and back', (tester) async {
      await open(tester, size: _narrow);
      expect(_key('submit'), findsNothing);
      await shot(tester, '10-stretta-elenco');
      await choose(tester, 'git');
      expect(_key('submit'), findsOneWidget);
      await shot(tester, '11-stretta-configurazione');
      await tap(tester, _key('back'));
      expect(_key('own'), findsOneWidget);
    });

    testWidgets('search finds by name and by what it does', (tester) async {
      await open(tester, size: _narrow);
      await tester.enterText(find.byType(TextField).first, 'cartel');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mcp.template.files')), findsOneWidget);
      expect(find.byKey(const ValueKey('mcp.template.time')), findsNothing);
      await shot(tester, '12-stretta-ricerca');
      await tester.enterText(find.byType(TextField).first, 'zzz');
      await tester.pumpAndSettle();
      expect(_key('own'), findsOneWidget);
    });
  });

  group('leaving', () {
    testWidgets('untouched closes at once, with Esc too', (tester) async {
      await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(closed, isTrue);
    });

    testWidgets('something typed asks first, and can stay', (tester) async {
      await open(tester);
      await tester.enterText(_key('name'), 'mio');
      await tap(tester, _key('close'));
      expect(closed, isFalse);
      await shot(tester, '13-scartare');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(closed, isFalse);
      expect(find.text('mio'), findsOneWidget);
    });
  });

  testWidgets('editing: one pane, every field, no list', (tester) async {
    await open(
      tester,
      dialog: const McpServerDialog(
        existingNames: {},
        initial: McpServerConfig(
          name: 'files',
          command: 'npx',
          args: ['-y', '@modelcontextprotocol/server-filesystem', '/a'],
          trusted: true,
        ),
      ),
    );
    expect(_key('own'), findsNothing);
    expect(_key('setup'), findsNothing);
    await shot(tester, '14-modifica');
    await tap(tester, _key('submit'));
    expect(added!.trusted, isTrue);
  });

  test('slots and free names', () {
    final slots = mcpSlotsIn(
      ['run', '<cartella del server>/src/server.py'],
      secrets: ['Bearer <KEY>'],
    );
    expect(slots.map((s) => s.kind), [McpSlotKind.folder, McpSlotKind.secret]);
    expect(
      mcpFillSlots('<cartella del server>/src/server.py', {
        '<cartella del server>': '/srv/x',
      }),
      '/srv/x/src/server.py',
    );
    expect(mcpFreeName('files', {'files', 'files-2'}), 'files-3');
  });
}
