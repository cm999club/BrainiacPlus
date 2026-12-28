import 'dart:io';

import 'package:brainiac_plus/core/local_services/io/service_kit_machine.dart';
import 'package:brainiac_plus/core/local_services/service_kit.dart';
import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/whatsapp/io/openwa_container.dart';
import 'package:brainiac_plus/core/whatsapp/openwa_client.dart';
import 'package:brainiac_plus/core/whatsapp/whatsapp_link.dart';
import 'package:brainiac_plus/core/whatsapp/whatsapp_store.dart';
import 'package:brainiac_plus/features/connections/local_services/local_services_section.dart';
import 'package:brainiac_plus/features/connections/whatsapp/whatsapp_card.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/whatsapp/whatsapp_fakes.dart';

/// A link whose state the test sets; «Collega» and «Avvia» are recorded.
class _StubLink extends WhatsappLink {
  _StubLink(this.state, this.docker)
    : super(
        container: OpenWaContainerControl(
          runner: docker,
          home: '/h',
          exists: (p) => p == '/usr/bin/docker',
        ),
        store: WhatsappStore('/nonexistent-home'),
        clientFor: (k) => OpenWaClient(apiKey: k),
      );

  WhatsappLinkState state;
  final FakeDocker docker;
  int links = 0;
  Object? linkError;

  @override
  Future<WhatsappLinkState> read() async => state;

  @override
  Future<void> link({void Function(String line)? onStep}) async {
    links++;
    onStep?.call('passo finto');
    if (linkError case final e?) throw e;
  }
}

class _FakeKit extends ServiceKitMachine {
  _FakeKit(this.now, {this.ok = true})
    : super(
        home: '/nonexistent-home',
        os: HostOs.linux,
        runner: const SystemProcessRunner(),
      );

  final KitState now;
  final bool ok;
  final started = <KitService>[];

  @override
  KitState state(KitService s) => now;

  @override
  Future<KitOutcome> prepareAndStart(KitService s) async {
    started.add(s);
    return (ok: ok, message: ok ? '' : 'il disco è pieno');
  }
}

Future<_StubLink> _pump(
  WidgetTester tester,
  WhatsappLinkState state, {
  _FakeKit? kit,
}) async {
  final link = _StubLink(state, FakeDocker(inspect: inspectOf(running: false)));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        whatsappLinkProvider.overrideWithValue(link),
        serviceKitMachineProvider.overrideWithValue(
          kit ?? _FakeKit(KitState.missing),
        ),
      ],
      child: const MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: WhatsappCard())),
      ),
    ),
  );
  await tester.pump();
  return link;
}

void main() {
  testWidgets('stopped: «Avvia» starts our container', (tester) async {
    final link = await _pump(
      tester,
      const WhatsappLinkState(WhatsappStep.stopped),
    );
    expect(find.text('L\'OpenWA personale è spento.'), findsOneWidget);
    expect(find.byKey(const ValueKey('wa.risk')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('wa.action.start')));
    await tester.pump();
    // The container door asked docker to inspect first; the fake's
    // container is not ours (compose file under /h/ai), so it refused.
    expect(link.docker.calls.first[1], 'inspect');
  });

  testWidgets('not linked: «Collega» links', (tester) async {
    final link = await _pump(
      tester,
      const WhatsappLinkState(WhatsappStep.notLinked),
    );
    await tester.tap(find.byKey(const ValueKey('wa.action.link')));
    await tester.pump();
    expect(link.links, 1);
  });

  testWidgets('a failed link says why', (tester) async {
    final link = await _pump(
      tester,
      const WhatsappLinkState(WhatsappStep.notLinked),
    );
    link.linkError = const OpenWaException('La chiave di OpenWA non va.');
    await tester.tap(find.byKey(const ValueKey('wa.action.link')));
    await tester.pump();
    await tester.pump();
    expect(
      find.text('Non è andata: La chiave di OpenWA non va.'),
      findsOneWidget,
    );
  });

  testWidgets('the code to scan is shown as an image', (tester) async {
    await _pump(
      tester,
      const WhatsappLinkState(
        WhatsappStep.qr,
        qr: WaQr(dataUrl: onePixelPng, status: WaSessionStatus.qrReady),
      ),
    );
    expect(find.byKey(const ValueKey('wa.qr')), findsOneWidget);
    expect(find.text('Inquadra il codice col telefono'), findsOneWidget);
    // The card reads again by itself while the code is up.
    await tester.pump(kWhatsappPollEvery);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('linked: name and number, no risk banner, only «Apri WhatsApp»', (
    tester,
  ) async {
    await _pump(
      tester,
      const WhatsappLinkState(
        WhatsappStep.ready,
        phone: '393331234567',
        pushName: 'Ucca',
      ),
    );
    expect(find.text('Collegato: Ucca'), findsOneWidget);
    expect(find.text('Numero: +393331234567'), findsOneWidget);
    expect(find.byKey(const ValueKey('wa.risk')), findsNothing);
    expect(find.byType(FilledButton), findsOneWidget);
    expect(find.byKey(const ValueKey('wa.open-web')), findsOneWidget);
    expect(find.text('Apri WhatsApp'), findsOneWidget);
  });

  testWidgets('«Dettagli» shows what was read and the last action', (
    tester,
  ) async {
    final link = await _pump(
      tester,
      const WhatsappLinkState(
        WhatsappStep.disconnected,
        details: ['Sessione personale (s1): disconnected'],
      ),
    );
    expect(find.byKey(const ValueKey('wa.details')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('wa.action.relink')));
    await tester.pump();
    await tester.pump();
    expect(link.links, 1);
    await tester.tap(find.byKey(const ValueKey('wa.details.toggle')));
    await tester.pump();
    expect(find.byKey(const ValueKey('wa.details')), findsOneWidget);
    expect(
      find.textContaining('Sessione personale (s1): disconnected'),
      findsOneWidget,
    );
    expect(find.textContaining('passo finto'), findsOneWidget);
  });

  testWidgets('container missing: «Installa» prepares and starts OpenWA', (
    tester,
  ) async {
    final kit = _FakeKit(KitState.missing);
    await _pump(
      tester,
      const WhatsappLinkState(WhatsappStep.containerMissing),
      kit: kit,
    );
    expect(find.textContaining('docker compose'), findsNothing);
    expect(find.byKey(const ValueKey('wa.risk')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('wa.action.install')));
    await tester.pump();
    expect(kit.started, [KitService.whatsapp]);
  });

  testWidgets('an install that fails says why', (tester) async {
    final kit = _FakeKit(KitState.missing, ok: false);
    await _pump(
      tester,
      const WhatsappLinkState(WhatsappStep.containerMissing),
      kit: kit,
    );
    await tester.tap(find.byKey(const ValueKey('wa.action.install')));
    await tester.pump();
    await tester.pump();
    expect(find.text('Non è andata: il disco è pieno'), findsOneWidget);
  });

  testWidgets('without Docker the card offers Docker', (tester) async {
    await _pump(tester, const WhatsappLinkState(WhatsappStep.noDocker));
    expect(find.byKey(const ValueKey('wa.docker-missing')), findsOneWidget);
  });

  testWidgets('a compose file of the person: only its command', (tester) async {
    await _pump(
      tester,
      const WhatsappLinkState(WhatsappStep.containerMissing),
      kit: _FakeKit(KitState.theirs),
    );
    expect(find.byKey(const ValueKey('wa.action.install')), findsNothing);
    expect(
      find.textContaining('docker compose -f ~/ai/compose/whatsapp.yml up -d'),
      findsOneWidget,
    );
  });

  test('no key file is ever read by the card', () {
    final source = File(
      'lib/features/connections/whatsapp/whatsapp_card.dart',
    ).readAsStringSync();
    expect(source, isNot(contains('readKey')));
  });
}
