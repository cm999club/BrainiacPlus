import 'dart:convert';
import 'dart:typed_data';

import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/toolchain_probe.dart';
import 'package:brainiac_plus/features/dashboard/providers/last_creation.dart';
import 'package:brainiac_plus/features/dashboard/services/buildable_recipes.dart';
import 'package:brainiac_plus/features/dashboard/services/project_architect.dart';
import 'package:brainiac_plus/features/dashboard/widgets/new_project/step_idea.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A wire that keeps every request body and answers 500: the wizard's call,
/// as it goes out. (A widget test has no network of its own, and the
/// transport takes its adapter for exactly this.)
class _Wire implements HttpClientAdapter {
  final bodies = <Map<String, dynamic>>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final bytes = <int>[];
    if (requestStream != null) {
      await for (final chunk in requestStream) {
        bytes.addAll(chunk);
      }
    }
    bodies.add(jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>);
    return ResponseBody.fromString('{}', 500);
  }

  @override
  void close({bool force = false}) {}
}

/// «Lascia scegliere all'assistente» in the wizard asks with the «Strumenti rapidi»
/// profile's «Proponi un piano» row, read when the call starts (spec
/// 2026-10-20-model-params, «Migrazione»): not a temperature and a length
/// written in the architect.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  /// Types an idea, asks for a plan, and returns the body the model got.
  Future<Map<String, dynamic>> propose(
    WidgetTester tester, {
    ModelProfiles? profiles,
  }) async {
    final wire = _Wire();
    // This address is the one the client takes for llama-server, so the body
    // is the one Qwen would get — and the time limit shows as
    // `t_max_predict_ms`.
    const url = 'http://127.0.0.1:8081';
    final model = OllamaService(
      baseUrl: url,
      model: 'qwen',
      httpClientAdapter: wire,
    );
    final container = ProviderContainer(
      overrides: [
        llmClientProvider.overrideWithValue(model),
        missingKindsProvider.overrideWith((ref) async => const {}),
        buildableRecipesProvider.overrideWith((ref) async => offeredRecipes),
        modelBusyProvider.overrideWithValue(false),
        lastCreationProvider.overrideWith((ref) async => null),
        llmAvailabilityProvider.overrideWith((ref) async => true),
      ],
    );
    addTearDown(container.dispose);
    if (profiles != null) {
      await container
          .read(extendedSettingsProvider.notifier)
          .setSettings(ExtendedAppSettings(modelProfiles: profiles));
    }
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(body: StepIdea(onNext: (_) {})),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('np.intent')),
      'un\'API per le bollette',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('np.propose')));
    await tester.pumpAndSettle();
    expect(wire.bodies, isNotEmpty, reason: 'the wizard asked the model');
    return wire.bodies.last;
  }

  testWidgets('with the defaults: the architect row of the quick profile, '
      '0.2, 4 096 and the 90 s', (tester) async {
    final body = await propose(tester);

    expect(body['temperature'], 0.2);
    expect(body['max_tokens'], 4096);
    expect(body['t_max_predict_ms'], 90000);
    expect(body['reasoning_budget_tokens'], 2048);
  });

  testWidgets('a profile the user changed: its length and its time limit '
      'reach the call', (tester) async {
    final body = await propose(
      tester,
      profiles: ModelProfiles.fromJson({
        'v': 1,
        'profiles': {
          'quick': {
            'timeLimitSec': 600,
            'calls': {
              'architect': {'answerTokens': 1500, 'temperature': 0.5},
            },
          },
        },
      }),
    );

    expect(body['temperature'], 0.5);
    expect(body['max_tokens'], 1500 + 2048);
    expect(body['t_max_predict_ms'], 600000);
  });
}
