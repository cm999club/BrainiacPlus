import 'package:brainiac_plus/core/services/hardware_detection_service.dart';
import 'package:brainiac_plus/core/providers/ai_settings_providers.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/hardware_diagnostics_section.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_text.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('VRAM reads in GB, unknown says so', () {
    expect(gpuMemoryLabel(32624), '32 GB di VRAM');
    // Con la virgola, come i GB dei modelli: diceva «2.0».
    expect(gpuMemoryLabel(2048), '2,0 GB di VRAM');
    expect(gpuMemoryLabel(null), 'VRAM non letta');
    expect(gpuMemoryLabel(0), 'VRAM non letta');
  });

  testWidgets('the GPU is named, not just «Rilevata»', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          hardwareInfoProvider.overrideWith(
            (ref) async => HardwareInfo(
              totalMemoryMB: 122880,
              cpuCores: 32,
              cpuModel: 'AMD Ryzen 9 9950X3D',
              osName: 'linux',
              osVersion: '7.0',
              hasGpu: true,
              gpuMemoryMB: 32624,
              gpuName: 'AMD Radeon AI PRO R9700',
            ),
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(body: HardwareDiagnosticsSection()),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('AMD Radeon AI PRO R9700'), findsOneWidget);
    expect(find.text('32 GB di VRAM'), findsOneWidget);
    expect(find.textContaining('utilizzabili dai modelli'), findsOneWidget);
    expect(find.textContaining('available'), findsNothing);
  });

  // Il valore è il numero di CPU logiche: sulla 9950X3D diceva «Core della
  // CPU 32» proprio sopra «16-Core Processor», e la scheda si
  // contraddiceva da sola.
  testWidgets('la riga conta i thread, non i core', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          hardwareInfoProvider.overrideWith(
            (ref) async => HardwareInfo(
              totalMemoryMB: 122880,
              cpuCores: 32,
              cpuModel: 'AMD Ryzen 9 9950X3D 16-Core Processor',
              osName: 'linux',
              osVersion: '7.0',
            ),
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(body: HardwareDiagnosticsSection()),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Core della CPU'), findsNothing);
    expect(find.text('Thread della CPU'), findsOneWidget);
    expect(find.text('32'), findsOneWidget);
  });

  // La riga del sistema operativo aveva l'ingranaggio delle impostazioni:
  // in una pagina di impostazioni, un'icona che dice altro.
  testWidgets('il sistema operativo ha lo schermo, non l\'ingranaggio', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          hardwareInfoProvider.overrideWith(
            (ref) async => HardwareInfo(
              totalMemoryMB: 122880,
              cpuCores: 32,
              cpuModel: 'AMD Ryzen 9 9950X3D',
              osName: 'linux',
              osVersion: '7.0',
            ),
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(body: HardwareDiagnosticsSection()),
        ),
      ),
    );
    await tester.pump();

    final row = find.ancestor(
      of: find.text('Sistema'),
      matching: find.byType(Row),
    );
    expect(
      find.descendant(of: row.first, matching: find.byIcon(AppIcons.os)),
      findsOneWidget,
    );
    expect(find.byIcon(AppIcons.settings), findsNothing);
  });

  // Ogni riga di dettaglio era a 10 px bianco 38%, circa 3:1, compresa
  // «32 GB di VRAM», il numero su cui si calcola ogni giudizio dei
  // consigliati. E «Sistema» diceva «linux» e sotto «Linux 7.0…».
  group('i dettagli si leggono e la VRAM è il valore della GPU', () {
    Future<void> pump(
      WidgetTester tester, {
      String osVersion = 'Linux 7.0.0-34-generic',
    }) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            hardwareInfoProvider.overrideWith(
              (ref) async => HardwareInfo(
                totalMemoryMB: 122880,
                cpuCores: 32,
                cpuModel: 'AMD Ryzen 9 9950X3D',
                osName: 'linux',
                osVersion: osVersion,
                hasGpu: true,
                gpuMemoryMB: 32624,
                gpuName: 'AMD Radeon AI PRO R9700',
              ),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(body: HardwareDiagnosticsSection()),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('la VRAM è il valore in evidenza, il nome il dettaglio', (
      tester,
    ) async {
      await pump(tester);

      final vram = tester.widget<Text>(find.text('32 GB di VRAM'));
      expect(vram.style!.fontSize!, greaterThanOrEqualTo(12));
      expect(vram.style!.fontWeight, FontWeight.w600);
      final name = tester.widget<Text>(find.text('AMD Radeon AI PRO R9700'));
      expect(name.style, SettingsText.detail);
    });

    testWidgets('i dettagli sono a 11,5 px e almeno al 60% di bianco', (
      tester,
    ) async {
      await pump(tester);

      final detail = tester.widget<Text>(
        find.text('84 GB utilizzabili dai modelli'),
      );
      expect(detail.style!.fontSize!, greaterThanOrEqualTo(11.5));
      expect(detail.style!.color!.a, greaterThanOrEqualTo(0.59));
    });

    testWidgets('«Sistema» dice la versione una volta sola', (tester) async {
      await pump(tester);

      expect(find.text('linux'), findsNothing);
      expect(find.text('Linux 7.0.0-34-generic'), findsOneWidget);
    });

    // Platform.operatingSystemVersion su Linux è tutta la riga di uname:
    // «Linux 7.0.0-34-generic #34-Ubuntu SMP PREEMPT_DYNAMIC Wed Sep  2
    // 14:29:37 UTC 2026». Da valore in grassetto era la riga più lunga e
    // più pesante della scheda, per dire la data della build del kernel.
    testWidgets('«Sistema» non porta la firma della build del kernel', (
      tester,
    ) async {
      await pump(
        tester,
        osVersion:
            'Linux 7.0.0-34-generic #34-Ubuntu SMP PREEMPT_DYNAMIC '
            'Wed Sep  2 14:29:37 UTC 2026',
      );

      expect(find.text('Linux 7.0.0-34-generic'), findsOneWidget);
      expect(find.textContaining('PREEMPT'), findsNothing);
    });
  });

  test('la versione del sistema perde solo la firma della build', () {
    expect(
      osVersionLabel(
        'Linux 7.0.0-34-generic #34-Ubuntu SMP PREEMPT_DYNAMIC '
        'Wed Sep  2 14:29:37 UTC 2026',
      ),
      'Linux 7.0.0-34-generic',
    );
    // Gli altri sistemi non hanno il «#»: restano come sono.
    expect(
      osVersionLabel('Version 14.2 (Build 23C64)'),
      'Version 14.2 (Build 23C64)',
    );
    expect(osVersionLabel('7.0'), '7.0');
  });
}
