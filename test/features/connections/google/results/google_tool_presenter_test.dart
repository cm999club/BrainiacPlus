import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/google/google_remote_mcp.dart';
import 'package:brainiac_plus/core/google/google_workspace.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/tool_outcome.dart';
import 'package:brainiac_plus/features/connections/github_app_login.dart';
import 'package:brainiac_plus/features/connections/google/results/google_tool_presenter.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../support/png_fonts.dart';
import '../../../../support/precache_images.dart';
import 'hosted_answers.dart';

const _presenter = GoogleToolPresenter();

final _suite =
    (jsonDecode(
              File(
                'test/features/connections/google/results/suite_answers.json',
              ).readAsStringSync(),
            )
            as Map)
        .cast<String, String>();

ToolOutcome _suiteOutcome(String key, {bool ok = true, bool cut = false}) {
  final parts = key.split('.');
  return ToolOutcome(
    tool: ToolType.mcp,
    ok: ok,
    server: kGoogleMcpServerName,
    name: parts.first,
    args: {if (parts.first.startsWith('manage_')) 'action': parts.last},
    output: '${_suite[key]}${cut ? ToolOutcome.truncatedMark : ''}',
  );
}

ToolOutcome _hostedOutcome(HostedAnswer a) => ToolOutcome(
  tool: ToolType.mcp,
  ok: true,
  server: a.service.server,
  name: a.tool,
  args: a.args,
  output: jsonEncode(a.json),
);

final _boxes = [
  for (final k in _suite.keys)
    if (k != 'get_events.none' && k != 'list_calendars') _suiteOutcome(k),
  for (final a in hostedAnswers) _hostedOutcome(a),
];

Future<List<Uri>> _pump(
  WidgetTester tester,
  List<ToolOutcome> outcomes, {
  double width = 320,
  bool light = false,
  double height = 900,
  String language = 'it',
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width + 40, height);
  addTearDown(tester.view.reset);
  final opened = <Uri>[];
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        githubOpenUrlProvider.overrideWithValue((url) async {
          opened.add(url);
          return true;
        }),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: Locale(language),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        theme: light ? AppTheme.lightTheme : AppTheme.darkTheme,
        home: Scaffold(
          backgroundColor: light ? null : const Color(0xFF141028),
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: RepaintBoundary(
              key: const ValueKey('boxes'),
              child: Builder(
                builder: (context) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final o in outcomes) ...[
                      ?_presenter.card(context, o),
                      const SizedBox(height: 16),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return opened;
}

void main() {
  testWidgets('every answer has its box, from a narrow column to a wide one', (
    tester,
  ) async {
    for (final (width, language) in [
      (280.0, 'it'),
      (280.0, 'es'),
      (280.0, 'zh'),
      (720.0, 'en'),
    ]) {
      for (final o in _boxes) {
        await _pump(tester, [o], width: width, language: language);
        expect(
          tester.takeException(),
          isNull,
          reason: '${o.name} at $width $language',
        );
        expect(find.byType(Material), findsWidgets);
        expect(
          _presenter.card(tester.element(find.byType(Scaffold)), o),
          isNotNull,
          reason: '${o.server} ${o.name}',
        );
      }
    }
  });

  testWidgets('no box for a step that failed, prepared or is old', (
    tester,
  ) async {
    await _pump(tester, const []);
    final context = tester.element(find.byType(Scaffold));
    expect(
      _presenter.card(context, _suiteOutcome('get_events', ok: false)),
      isNull,
    );
    expect(_presenter.card(context, _suiteOutcome('list_calendars')), isNull);
    expect(
      _presenter.handles(
        ToolOutcome(
          tool: ToolType.mcp,
          ok: true,
          output: _suite['get_events']!,
        ),
      ),
      isFalse,
    );
    expect(
      _presenter.handles(
        const ToolOutcome(
          tool: ToolType.mcp,
          ok: true,
          server: 'altro',
          name: 'get_events',
        ),
      ),
      isFalse,
    );
  });

  testWidgets('a cut answer says it is only a part', (tester) async {
    const said = "Non è tutto: qui c'è solo una parte.";
    await _pump(tester, [_suiteOutcome('search_contacts')]);
    expect(find.text(said), findsNothing);
    await _pump(tester, [_suiteOutcome('search_contacts', cut: true)]);
    expect(find.text(said), findsOneWidget);
    expect(find.textContaining('truncated'), findsNothing);
  });

  testWidgets('Meet opens the address of the event', (tester) async {
    final opened = await _pump(tester, [
      _suiteOutcome('get_events'),
    ], width: 420);
    await tester.tap(find.text('Entra in Meet'));
    expect(opened.single.toString(), 'https://meet.google.com/abc-defg-hij');
  });

  testWidgets('a long list opens on request', (tester) async {
    await _pump(tester, [
      ToolOutcome(
        tool: ToolType.mcp,
        ok: true,
        server: kGoogleMcpServerName,
        name: 'search_drive_files',
        output:
            'Found 9 files for nome@example.com matching \'x\':\n${[for (var i = 1; i <= 9; i++) '- Name: "File $i" (ID: 1AbCdEfGhIjKl$i, Type: application/pdf)'].join('\n')}',
      ),
    ]);
    expect(find.text('File 9'), findsNothing);
    await tester.tap(find.text('Mostra altri 4'));
    await tester.pump();
    expect(find.text('File 9'), findsOneWidget);
    expect(find.text('Mostra meno'), findsOneWidget);
  });

  testWidgets('the step says which service and what it did', (tester) async {
    await _pump(tester, const []);
    final context = tester.element(find.byType(Scaffold));
    String? title(
      String tool, [
      Map<String, Object?> args = const {},
      String server = kGoogleMcpServerName,
    ]) => _presenter.title(
      context,
      ToolOutcome(
        tool: ToolType.mcp,
        ok: true,
        server: server,
        name: tool,
        args: args,
      ),
    );
    expect(title('get_events'), 'Google Calendar · lettura');
    expect(
      title('manage_event', {'action': 'create'}),
      'Google Calendar · creazione',
    );
    expect(
      title('manage_event', {'action': 'delete'}),
      'Google Calendar · eliminazione',
    );
    expect(
      title('search_gmail_messages', {'query': 'fattura'}),
      'Gmail · ricerca «fattura»',
    );
    expect(title('send_gmail_message'), 'Gmail · invio');
    expect(
      title('execute_code', const {}, GoogleRemoteService.colab.server),
      'Google Colab · esecuzione del codice',
    );
    expect(title('start_google_auth'), 'Google · accesso');
  });

  test('every tool of the suite belongs to a service', () {
    // The names of workspace-mcp 2.10.2, one or two for each service.
    const tools = {
      'get_doc_content': GoogleService.docs,
      'modify_doc_text': GoogleService.docs,
      'insert_doc_elements': GoogleService.docs,
      'create_table_with_data': GoogleService.docs,
      'update_paragraph_style': GoogleService.docs,
      'import_to_google_doc': GoogleService.drive,
      'get_drive_file_content': GoogleService.drive,
      'read_sheet_values': GoogleService.sheets,
      'modify_sheet_values': GoogleService.sheets,
      'format_sheet_range': GoogleService.sheets,
      'create_spreadsheet': GoogleService.sheets,
      'append_table_rows': GoogleService.sheets,
      'get_presentation': GoogleService.slides,
      'get_form': GoogleService.forms,
      'list_form_responses': GoogleService.forms,
      'set_publish_settings': GoogleService.forms,
      'list_tasks': GoogleService.tasks,
      'manage_task': GoogleService.tasks,
      'list_contacts': GoogleService.contacts,
      'query_freebusy': GoogleService.calendar,
      'manage_gmail_label': GoogleService.gmail,
      'draft_gmail_message': GoogleService.gmail,
      'send_message': GoogleService.chat,
      'run_script_function': GoogleService.appscript,
    };
    tools.forEach((tool, service) {
      expect(googleServiceOfTool(tool), service, reason: tool);
    });
  });

  // GOOGLE_BOXES_PNG=<cartella> flutter test <questo file>
  final folder = Platform.environment['GOOGLE_BOXES_PNG'];
  testWidgets('PNG', (tester) async {
    await tester.runAsync(loadPngFonts);
    for (final light in [false, true]) {
      for (final width in [320.0, 620.0]) {
        await _pump(tester, _boxes, width: width, light: light, height: 9000);
        await tester.pump(const Duration(seconds: 1));
        await precacheShownImages(tester);
        await tester.runAsync(() async {
          final box = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(const ValueKey('boxes')),
          );
          final image = await box.toImage(pixelRatio: 1.5);
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          final name = 'box-${width.round()}${light ? '-chiaro' : ''}.png';
          File('$folder/$name').writeAsBytesSync(data!.buffer.asUint8List());
        });
      }
    }
  }, skip: folder == null);
}
