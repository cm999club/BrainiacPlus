import 'dart:io';
import 'package:brainiac_plus/core/services/nullmotion/nullmotion_service.dart';
import 'package:brainiac_plus/core/services/nullmotion/nullmotion_setup.dart';
import 'package:brainiac_plus/features/dashboard/widgets/brand/nullmotion_panel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

NullMotionService _service({
  required String repoPath,
  required String? node,
  required bool ffmpeg,
  List<Uri>? started,
}) => NullMotionService(
  repoPath: repoPath,
  nodeCandidates: () async => const ['node'],
  probe: (exe, args) async {
    if (exe == 'node') return node;
    if (exe == 'ffmpeg') return ffmpeg ? 'ffmpeg version 8' : null;
    return null;
  },
  start: (setup) async {
    started?.add(setup.url);
    return NullMotionRunning(setup.url);
  },
);

void main() {
  late Directory tools;
  late String repo;
  setUp(() {
    tools = Directory.systemTemp.createTempSync('nm_panel');
    repo = '${tools.path}/NullMotion';
    Directory(repo).createSync();
    File('$repo/package.json').writeAsStringSync('{}');
  });
  tearDown(() => tools.deleteSync(recursive: true));

  testWidgets('missing tools: says what to install, and does not offer Avvia', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NullMotionPanel(
            service: _service(repoPath: repo, node: 'v20.0.0', ffmpeg: false),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Node.js 22'), findsOneWidget);
    expect(find.textContaining('FFmpeg'), findsOneWidget);
    expect(find.text('Avvia NullMotion'), findsNothing);
  });

  testWidgets('ready: Avvia starts it on loopback and shows where it is', (
    tester,
  ) async {
    final started = <Uri>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NullMotionPanel(
            service: _service(
              repoPath: repo,
              node: 'v24.15.0',
              ffmpeg: true,
              started: started,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Avvia NullMotion'));
    await tester.pumpAndSettle();

    expect(started, [Uri.parse('http://127.0.0.1:4343/')]);
    expect(find.textContaining('http://127.0.0.1:4343/'), findsOneWidget);
    expect(find.text('Ferma'), findsOneWidget);
    expect(find.textContaining(NullMotionSetup.browserNote), findsOneWidget);
  });

  testWidgets('the browser note is always shown, ready or not', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NullMotionPanel(
            service: _service(repoPath: repo, node: null, ffmpeg: false),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Chrome'), findsOneWidget);
  });
}
