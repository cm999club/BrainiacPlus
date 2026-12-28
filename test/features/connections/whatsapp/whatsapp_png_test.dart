// The WhatsApp card where OpenWA or Docker is still missing, drawn to PNG:
//
//   mkdir -p /abs/folder && WHATSAPP_PNG=/abs/folder \
//     flutter test test/features/connections/whatsapp/whatsapp_png_test.dart
//
// Skipped without WHATSAPP_PNG.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/local_services/io/service_kit_machine.dart';
import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/core/platform/package_service.dart';
import 'package:brainiac_plus/core/platform/system_installer.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/whatsapp/io/openwa_container.dart';
import 'package:brainiac_plus/core/whatsapp/openwa_client.dart';
import 'package:brainiac_plus/core/whatsapp/whatsapp_link.dart';
import 'package:brainiac_plus/core/whatsapp/whatsapp_store.dart';
import 'package:brainiac_plus/core/widgets/install/system_install_flow.dart';
import 'package:brainiac_plus/features/connections/local_services/local_services_section.dart';
import 'package:brainiac_plus/features/connections/whatsapp/whatsapp_card.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/png_fonts.dart';
import '../../../support/precache_images.dart';

class _Link extends WhatsappLink {
  _Link(this.step)
    : super(
        container: OpenWaContainerControl(
          runner: const SystemProcessRunner(),
          home: '/nonexistent-home',
          exists: (_) => false,
        ),
        store: WhatsappStore('/nonexistent-home'),
        clientFor: (k) => OpenWaClient(apiKey: k),
      );

  final WhatsappStep step;

  @override
  Future<WhatsappLinkState> read() async => WhatsappLinkState(step);
}

void main() {
  final dir = Platform.environment['WHATSAPP_PNG'];
  const frame = ValueKey('wa.png');

  Future<void> show(WidgetTester tester, WhatsappStep step) async {
    tester.view.physicalSize = const Size(1520, 900);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      RepaintBoundary(
        key: frame,
        child: ProviderScope(
          overrides: [
            whatsappLinkProvider.overrideWithValue(_Link(step)),
            serviceKitMachineProvider.overrideWithValue(
              ServiceKitMachine(
                home: '/nonexistent-home',
                os: HostOs.linux,
                runner: const SystemProcessRunner(),
              ),
            ),
            systemInstallerProvider.overrideWithValue(
              SystemInstaller(
                os: HostOs.linux,
                environment: const {},
                isFile: (f) => f == '/usr/bin/apt-get',
                docker: () async =>
                    const PackageActionResult(ok: true, message: ''),
              ),
            ),
          ],
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.darkTheme,
            home: const Scaffold(
              backgroundColor: Color(0xFF14101F),
              body: Padding(
                padding: EdgeInsets.all(24),
                child: SingleChildScrollView(child: WhatsappCard()),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await precacheShownImages(tester);
    await tester.pump();
  }

  Future<void> shoot(WidgetTester tester, String name) async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(frame),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  group('PNG', () {
    setUpAll(loadPngFonts);
    setUp(() => SharedPreferences.setMockInitialValues({}));

    testWidgets('OpenWA is missing', (tester) async {
      await show(tester, WhatsappStep.containerMissing);
      await shoot(tester, '11-openwa-installa');
    });

    testWidgets('Docker is missing, and its question', (tester) async {
      await show(tester, WhatsappStep.noDocker);
      await shoot(tester, '12-docker-manca');
      await tester.tap(find.byKey(const ValueKey('sys-install.banner.docker')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await shoot(tester, '13-docker-conferma');
    });
  }, skip: dir == null ? 'WHATSAPP_PNG is not set' : false);
}
