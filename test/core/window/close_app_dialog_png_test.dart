// The close dialog drawn to PNG, so a reviewer can look at what the tests
// assert.
//
//   mkdir -p /abs/folder && CLOSE_DIALOG_PNG=/abs/folder \
//     flutter test test/core/window/close_app_dialog_png_test.dart
//
// Without CLOSE_DIALOG_PNG the group is skipped. `flutter test` draws with
// Skia in software: these are not the app's pixels.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/app_update/app_update.dart';
import 'package:brainiac_plus/core/app_update/main_news.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/services/close_reminder.dart';
import 'package:brainiac_plus/core/window/close_app_dialog.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

/// Real fonts: Ubuntu on the workstation, DejaVu where it is missing, and
/// the icon fonts of the app's manifest.
Future<void> _loadFonts() async {
  const candidates = [
    [
      '/usr/share/fonts/truetype/ubuntu/Ubuntu-L.ttf',
      '/usr/share/fonts/truetype/ubuntu/Ubuntu-R.ttf',
      '/usr/share/fonts/truetype/ubuntu/Ubuntu-M.ttf',
      '/usr/share/fonts/truetype/ubuntu/Ubuntu-B.ttf',
    ],
    [
      '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
      '/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf',
    ],
  ];
  final files = candidates.firstWhere(
    (set) => set.every((f) => File(f).existsSync()),
    orElse: () => const [],
  );
  for (final family in ['Roboto', 'Ubuntu', 'FlutterTest']) {
    final loader = FontLoader(family);
    for (final f in files) {
      loader.addFont(
        Future.value(ByteData.sublistView(File(f).readAsBytesSync())),
      );
    }
    await loader.load();
  }
  final manifest =
      jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
  for (final entry in manifest.cast<Map<String, Object?>>()) {
    final loader = FontLoader(entry['family']! as String);
    for (final font in (entry['fonts']! as List).cast<Map>()) {
      loader.addFont(rootBundle.load(font['asset'] as String));
    }
    await loader.load();
  }
}

void _noop() {}

const _news = MainNews(
  base: 'v2.2.1',
  commits: 6,
  pulls: [
    MergedPull(19, 'answer old Echo speakers unlocked with echo-dot-assist'),
    MergedPull(
      17,
      "make the chat's task card say what, how far and for how long",
    ),
  ],
);

void main() {
  final dir = Platform.environment['CLOSE_DIALOG_PNG'];

  group('close dialog PNG', skip: dir == null, () {
    setUpAll(_loadFonts);

    for (final (name, dialog) in [
      ('quiet', const CloseAppDialog()),
      (
        'phone-and-claude',
        const CloseAppDialog(
          phonesTitle: 'Telefono «ABR-NX1»',
          phoneCount: 1,
          clientsTitle: 'Claude Code',
          clientCount: 1,
        ),
      ),
      (
        'busy',
        const CloseAppDialog(
          phonesTitle: 'Telefono «ABR-NX1»',
          phoneCount: 1,
          clientsTitle: 'Claude Code',
          clientCount: 1,
          work: [
            RunningWorkItem(
              label: 'Rifai il tema della chat',
              state: 'in corso',
            ),
            RunningWorkItem(
              label: 'Scrivi i test del gateway',
              state: 'in coda',
            ),
          ],
        ),
      ),
      (
        'update',
        const CloseAppDialog(
          phonesTitle: 'Telefono «ABR-NX1»',
          phoneCount: 1,
          update: AppUpdateState(
            phase: UpdatePhase.available,
            release: AppRelease('v2.2.0'),
            kind: InstallKind.deb,
          ),
          currentVersion: '2.1.0',
          onUpdate: _noop,
          onStopUpdate: _noop,
          onOpenRelease: _noop,
        ),
      ),
      (
        'update-downloading',
        const CloseAppDialog(
          phonesTitle: 'Telefono «ABR-NX1»',
          phoneCount: 1,
          update: AppUpdateState(
            phase: UpdatePhase.downloading,
            release: AppRelease('v2.2.0'),
            kind: InstallKind.deb,
            progress: 0.42,
          ),
          currentVersion: '2.1.0',
          onUpdate: _noop,
          onStopUpdate: _noop,
          onOpenRelease: _noop,
        ),
      ),
      (
        'main-news',
        const CloseAppDialog(
          phonesTitle: 'Telefono «ABR-NX1»',
          phoneCount: 1,
          update: AppUpdateState(
            kind: InstallKind.userTarball,
            lastCheck: UpdateCheck.done,
            main: _news,
          ),
          currentVersion: '2.2.1',
          onChooseBeta: _noop,
          onOpenMain: _noop,
        ),
      ),
      (
        'update-and-main-news',
        const CloseAppDialog(
          phonesTitle: 'Telefono «ABR-NX1»',
          phoneCount: 1,
          update: AppUpdateState(
            phase: UpdatePhase.available,
            release: AppRelease('v2.2.1'),
            kind: InstallKind.userTarball,
            lastCheck: UpdateCheck.done,
            main: _news,
          ),
          currentVersion: '2.2.0',
          onUpdate: _noop,
          onOpenRelease: _noop,
          onChooseBeta: _noop,
          onOpenMain: _noop,
        ),
      ),
      (
        'checking',
        const CloseAppDialog(
          update: AppUpdateState(lastCheck: UpdateCheck.checking),
          currentVersion: '2.2.1',
        ),
      ),
      (
        'update-failed',
        const CloseAppDialog(
          update: AppUpdateState(
            phase: UpdatePhase.failed,
            release: AppRelease('v2.2.0'),
            kind: InstallKind.userTarball,
            error:
                'Non riesco a scaricare l\'aggiornamento: controlla la '
                'connessione e riprova.',
          ),
          currentVersion: '2.1.0',
          onUpdate: _noop,
          onStopUpdate: _noop,
          onOpenRelease: _noop,
        ),
      ),
    ]) {
      testWidgets(name, (tester) async {
        const frame = ValueKey('close-dialog.png');
        const scale = 2.0;
        tester.view.physicalSize = const Size(900, 820) * scale;
        tester.view.devicePixelRatio = scale;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          RepaintBoundary(
            key: frame,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: ThemeData.dark(useMaterial3: true),
              locale: const Locale('it'),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: const [
                AppLocalizations.delegate,
                ...GlobalMaterialLocalizations.delegates,
              ],
              // The page under the dialog, behind the barrier.
              home: ColoredBox(
                color: const Color(0xFF0D0A1A),
                child: ColoredBox(
                  color: Colors.black54,
                  child: Center(child: dialog),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);

        await tester.runAsync(() async {
          final boundary = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(frame),
          );
          final image = await boundary.toImage(pixelRatio: scale);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          File(
            p.join(dir!, 'close-dialog-$name.png'),
          ).writeAsBytesSync(bytes!.buffer.asUint8List());
        });
      });
    }
  });
}
