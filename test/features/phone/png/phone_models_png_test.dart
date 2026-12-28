// PNG di revisione della Home e di «Modelli». Solo a richiesta:
//   PHONE_PNG=<cartella> flutter test test/features/phone/png/
import 'package:brainiac_plus/features/phone/home/phone_home_dashboard.dart';
import 'package:brainiac_plus/features/phone/models/phone_models_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../models/phone_models_fixture.dart';
import 'phone_png_data.dart';
import 'phone_png_harness.dart';

void main() {
  final skip = phonePngSetup();

  Future<void> models(
    WidgetTester tester,
    String name,
    Map<String, Object?> state, {
    double height = 844,
    Future<void> Function(WidgetTester)? prepare,
  }) async {
    final client = pngClient();
    client.handlers['models.get'] = (_) async => state;
    await drawPhone(
      tester,
      name: name,
      client: client,
      height: height,
      pushed: true,
      child: const PhoneModelsScreen(),
      prepare: prepare,
    );
  }

  testWidgets('home', skip: skip, (tester) async {
    await drawPhone(
      tester,
      name: 'home',
      client: pngClient(),
      height: 1150,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: PhoneHomeDashboard(onOpenTab: (_) {}, onOpenVoice: () {}),
      ),
    );
  });

  testWidgets('modelli', skip: skip, (tester) async {
    await models(tester, 'modelli', modelsFixture(), height: 1560);
  });

  testWidgets('modelli-scarica', skip: skip, (tester) async {
    await models(tester, 'modelli-scarica', {
      ...modelsFixture(),
      'download': {
        'model': 'llama3.2:3b',
        'done': 1288490188,
        'total': 2147483648,
        'line': '1,2 di 2,0 GB · 38 MB/s · 22 s',
        'canCancel': true,
      },
    });
  });

  testWidgets('modelli-guarda', skip: skip, (tester) async {
    await models(tester, 'modelli-guarda', {
      ...modelsFixture(),
      'canManage': false,
    });
  });

  testWidgets('modelli-azioni', skip: skip, (tester) async {
    await models(
      tester,
      'modelli-azioni',
      modelsFixture(),
      height: 1100,
      prepare: (tester) async {
        await tester.tap(
          find.byKey(const ValueKey('phone.models.actions.gemma3:4b')),
        );
      },
    );
  });

  testWidgets('modelli-scegli', skip: skip, (tester) async {
    await models(
      tester,
      'modelli-scegli',
      modelsFixture(),
      prepare: (tester) async {
        await tester.tap(
          find.byKey(const ValueKey('phone.models.pick.llamacpp')),
        );
      },
    );
  });
}
