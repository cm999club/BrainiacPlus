import 'dart:io';

import 'package:brainiac_plus/core/services/cloud/cloud_provider.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_session_api.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_engine_store.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_project_engine.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('senza motore cloud: locale, con i soli campi neutri', () {
    expect(phoneProjectEngineJson(null, spentUsd: 0), {
      'mode': 'local',
      'provider': null,
      'model': null,
      'capUsd': null,
      'spentUsd': null,
    });
  });

  test(
    'con un motore cloud: fornitore, modello, tetto e spesa, mai una chiave',
    () {
      final json = phoneProjectEngineJson(
        ProjectCloudEngine(
          provider: CloudProviderId.anthropic,
          model: 'claude-sonnet',
          capUsd: 20,
          contextChars: 8000,
          refusalFallback: false,
          acceptedAt: DateTime.utc(2026, 11, 1),
        ),
        spentUsd: 3.2,
      );
      expect(json, {
        'mode': 'cloud',
        'provider': 'anthropic',
        'model': 'claude-sonnet',
        'capUsd': 20.0,
        'spentUsd': 3.2,
      });
      expect(json.keys, isNot(contains('apiKey')));
      expect(json.keys, isNot(contains('endpoint')));
    },
  );

  test('project.engine: per un progetto noto; chat libera senza motore; fuori '
      'elenco rifiutato; senza il callback il metodo non c\'è', () async {
    final dir = Directory.systemTemp;
    final api = PhoneSessionApi(
      projects: () async => [
        WorkspaceProject(
          name: 'rete7',
          path: '/work/rete7',
          hasLib: true,
          kind: ProjectKind.flutter,
        ),
      ],
      chatsDir: () async => dir,
      projectEngine: (path) => phoneProjectEngineJson(null, spentUsd: 0),
    );
    final r = await api.handle('project.engine', {'project': '/work/rete7'});
    expect(r['engine'], {
      'mode': 'local',
      'provider': null,
      'model': null,
      'capUsd': null,
      'spentUsd': null,
    });
    final free = await api.handle('project.engine', {'project': null});
    expect(free, {'engine': null});
    try {
      await api.handle('project.engine', {'project': '/altrove'});
      fail('doveva essere rifiutato');
    } on PhoneApiError catch (e) {
      expect(e.code, 'badProject');
    }
    final bare = PhoneSessionApi(
      projects: () async => const [],
      chatsDir: () async => dir,
    );
    try {
      await bare.handle('project.engine', {'project': null});
      fail('senza callback non doveva rispondere');
    } on PhoneApiError catch (e) {
      expect(e.code, 'unknownMethod');
    }
  });

  test(
    'tetto e spesa non finiti o negativi non escono; un modello lungo si taglia',
    () {
      final json = phoneProjectEngineJson(
        ProjectCloudEngine(
          provider: CloudProviderId.openai,
          model: 'x' * 500,
          capUsd: double.infinity,
          acceptedAt: DateTime.utc(2026, 11, 1),
        ),
        spentUsd: double.nan,
      );
      expect(json['capUsd'], isNull);
      expect(json['spentUsd'], isNull);
      expect((json['model'] as String).length, lessThanOrEqualTo(81));
      final negative = phoneProjectEngineJson(
        ProjectCloudEngine(
          provider: CloudProviderId.openai,
          model: 'm',
          acceptedAt: DateTime.utc(2026, 11, 1),
        ),
        spentUsd: -4,
      );
      expect(negative['spentUsd'], isNull);
    },
  );
}
