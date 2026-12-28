// SearXNG and n8n installed by the first run on this machine's own Docker,
// in a throwaway home:
//
//   SETUP_DOCKER_LIVE=1 flutter test test/live/setup_docker_live_check_test.dart
//
// It starts their containers on 127.0.0.1 and removes them at the end; a
// service that is already there is left alone.
import 'dart:io';

import 'package:brainiac_plus/core/setup/io/setup_machine.dart';
import 'package:brainiac_plus/core/setup/io/setup_process.dart';
import 'package:brainiac_plus/core/setup/setup_plan.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
