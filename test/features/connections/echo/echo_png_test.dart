import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/echo/echo_link.dart';
import 'package:brainiac_plus/core/echo/echo_store.dart';
import 'package:brainiac_plus/core/platform/host_os.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/connections/echo/echo_card.dart';
import 'package:brainiac_plus/features/connections/echo/echo_hub.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../dashboard/dashboard_png.dart' show loadDashboardPngFonts;

// Pictures of the Echo page, to look at: ECHO_PNG=<folder> flutter test
// test/features/connections/echo/echo_png_test.dart
class _Brain implements EchoBrain {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Hub extends EchoHub {
  _Hub(List<EchoEntry> entries)
    : super(store: null, brain: _Brain(), find: () async => const []) {
    state = entries;
  }
}

EchoEntry _echo(
  int n,
  String name,
  String model, {
  EchoLinkState link = EchoLinkState.online,
  EchoStatus status = const EchoStatus(),
}) => EchoEntry(
  EchoDevice(
    name: name,
    host: '192.168.1.${40 + n}',
    port: 26053,
    key: Uint8List(32)..[0] = n,
    model: model,
  ),
  link: link,
  status: status,
);

const _words = [(id: 'a', name: 'Alexa'), (id: 'b', name: 'Computer')];

void main() {
  final out = Platform.environment['ECHO_PNG'];

  Future<void> shoot(
    WidgetTester tester,
    String file, {
    double width = 960,
    List<EchoEntry> echos = const [],
    List<String> taps = const [],
  }) async {
    SharedPreferences.setMockInitialValues({
      'echo_guide_v1': '{"donut":["code","alone","pc"]}',
    });
    await tester.runAsync(loadDashboardPngFonts);
    tester.view.physicalSize = Size(width, 6000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final page = GlobalKey();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          echoHubProvider.overrideWith((ref) => _Hub(echos)),
          echoVoiceReadyProvider.overrideWithValue((ears: true, voice: true)),
          hostOsProvider.overrideWithValue(HostOs.linux),
          echoFinderProvider.overrideWithValue(
            () async => [
              (
                name: 'Echo Dot 4 5695c4',
                node: 'echo-dot-4-5695c4',
                host: '192.168.1.60',
                port: 26053,
                hasKey: false,
              ),
            ],
          ),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.darkTheme,
          home: Scaffold(
            body: SingleChildScrollView(
              child: RepaintBoundary(
                key: page,
                child: const ColoredBox(
                  color: Color(0xFF0D0828),
                  child: Padding(
                    padding: EdgeInsets.all(20),
                    child: EchoCard(),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final key in taps) {
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);
    await tester.runAsync(() async {
      final image =
          await (page.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary)
              .toImage(pixelRatio: 1.5);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$out/$file.png')
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(data!.buffer.asUint8List());
    });
  }

  final linked = [
    _echo(
      1,
      'Cucina',
      'Echo Dot 3 (donut)',
      status: const EchoStatus(
        volume: .4,
        muted: false,
        version: '1.9.2',
        wakeWords: _words,
        activeWakeWords: ['a'],
      ),
    ),
    _echo(
      2,
      'Salotto',
      'Echo Show 8 (crown)',
      status: const EchoStatus(volume: .65, muted: true, phase: EchoPhase.idle),
    ),
    _echo(3, 'Studio', 'Echo Dot 5 (cannoli)', link: EchoLinkState.offline),
  ];

  for (final (file, width, echos, taps) in [
    ('1-griglia', 960.0, <EchoEntry>[], <String>[]),
    ('2-guida-dot3', 960.0, <EchoEntry>[], ['echo.model.donut']),
    ('3-echo-collegati', 960.0, linked, ['echo.find']),
    ('4-stretta-griglia', 420.0, <EchoEntry>[], <String>[]),
    ('5-stretta-guida', 420.0, <EchoEntry>[], ['echo.model.brownie']),
    ('6-stretta-collegati', 420.0, linked, <String>[]),
  ]) {
    testWidgets(
      'the Echo page: $file',
      (tester) => shoot(tester, file, width: width, echos: echos, taps: taps),
      skip: out == null,
    );
  }
}
