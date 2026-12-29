// SearXNG, n8n and OpenWA installed by the app on this machine's own Docker,
// in a throwaway home:
//
//   SETUP_DOCKER_LIVE=1 flutter test test/live/setup_docker_live_check_test.dart
//
// It starts their containers on 127.0.0.1 and removes them at the end; a
// service that is already there is left alone.
import 'dart:io';

import 'package:brainiac_plus/core/local_services/io/service_kit_machine.dart';
import 'package:brainiac_plus/core/local_services/service_kit.dart';
import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/setup/io/setup_machine.dart';
import 'package:brainiac_plus/core/setup/io/setup_process.dart';
import 'package:brainiac_plus/core/setup/setup_plan.dart';
import 'package:brainiac_plus/core/whatsapp/io/openwa_container.dart';
import 'package:brainiac_plus/core/whatsapp/openwa_client.dart';
import 'package:brainiac_plus/core/whatsapp/whatsapp_link.dart';
import 'package:brainiac_plus/core/whatsapp/whatsapp_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'OpenWA is prepared, started, and takes the app\'s key',
    () async {
      final home = Directory.systemTemp.createTempSync('setup_openwa');
      final compose = '${home.path}/ai/compose/whatsapp.yml';
      final link = WhatsappLink(
        container: OpenWaContainerControl.onThisMachine(home: home.path),
        store: WhatsappStore(home.path),
        clientFor: (key) => OpenWaClient(apiKey: key),
      );
      if ((await link.read()).step != WhatsappStep.containerMissing) {
        markTestSkipped('there is one already');
        return;
      }
      addTearDown(() async {
        await Process.run('docker', ['compose', '-f', compose, 'down', '-v']);
        home.deleteSync(recursive: true);
      });
      final kit = ServiceKitMachine(
        home: home.path,
        os: hostOsFrom(Platform.operatingSystem),
        runner: const KillOnTimeoutProcessRunner(),
      );
      final r = await kit.prepareAndStart(KitService.whatsapp);
      expect(r.ok, isTrue, reason: r.message);
      var state = await link.read();
      for (var i = 0; i < 60 && state.step == WhatsappStep.starting; i++) {
        await Future<void>.delayed(const Duration(seconds: 1));
        state = await link.read();
      }
      expect(state.step, WhatsappStep.notLinked, reason: '${state.details}');
      // The session and its two smaller keys. The phone's code is the
      // person's part, and needs a network that reaches WhatsApp.
      try {
        await link.link();
      } on OpenWaException catch (e) {
        expect(e.statusCode, 500, reason: e.debugLine);
      }
      expect(
        WhatsappStore(home.path).readKey(WhatsappStore.operatorKeyFile),
        isNotNull,
      );
    },
    skip: Platform.environment['SETUP_DOCKER_LIVE'] == '1'
        ? false
        : 'SETUP_DOCKER_LIVE=1',
    timeout: const Timeout(Duration(minutes: 8)),
  );

  for (final (service, file) in [
    (SetupService.searxng, 'search.yml'),
    (SetupService.n8n, 'n8n.yml'),
  ]) {
    test(
      '${service.name} is prepared, started and answers',
      () async {
        final home = Directory.systemTemp.createTempSync('setup_docker');
        final machine = SetupMachine(home: home.path, asset: (_) async => '');
        if (await machine.presence(service) != SetupPresence.absent) {
          markTestSkipped('there is one already');
          return;
        }
        addTearDown(() async {
          await Process.run('docker', [
            'compose',
            '-f',
            '${home.path}/ai/compose/$file',
            'down',
            '-v',
          ]);
          home.deleteSync(recursive: true);
        });
        final facts = machine.facts();
        final note = await machine.install(
          setupPlanFor(service, facts),
          facts: facts,
          report: (_, [_]) {},
          cancel: SetupCancel(),
        );
        expect(note, isNull);
        expect(await machine.presence(service), SetupPresence.ready);
      },
      skip: Platform.environment['SETUP_DOCKER_LIVE'] == '1'
          ? false
          : 'SETUP_DOCKER_LIVE=1',
      timeout: const Timeout(Duration(minutes: 8)),
    );
  }
}
