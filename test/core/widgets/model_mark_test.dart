import 'package:brainiac_plus/core/services/model_maker.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/widgets/model_logo.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/find_model_logo.dart';

Widget _host(Widget child) => Directionality(
  textDirection: TextDirection.ltr,
  child: Center(child: child),
);

void main() {
  testWidgets("a known name draws its maker's logo at the size asked", (
    t,
  ) async {
    await t.pumpWidget(_host(ModelMark(model: 'qwen3:32b')));
    expect(findModelLogo(ModelMaker.qwen, size: 16), findsOneWidget);

    await t.pumpWidget(_host(ModelMark(model: 'gemma3', size: 12)));
    expect(findModelLogo(ModelMaker.google, size: 12), findsOneWidget);
  });

  testWidgets('a name with no known maker draws the fallback, or nothing', (
    t,
  ) async {
    await t.pumpWidget(
      _host(
        ModelMark(model: 'tinyllama', fallback: const Icon(AppIcons.brain)),
      ),
    );
    expect(find.byType(ModelLogo), findsNothing);
    expect(find.byIcon(AppIcons.brain), findsOneWidget);

    await t.pumpWidget(_host(ModelMark(model: 'tinyllama')));
    expect(find.byType(ModelLogo), findsNothing);
    expect(t.getSize(find.byType(ModelMark)), Size.zero);

    await t.pumpWidget(_host(const ModelMark.brand(brand: null)));
    expect(find.byType(ModelLogo), findsNothing);
  });

  testWidgets('the corner badge only from 24 px: below it is an unreadable '
      'dot', (t) async {
    const name = 'hf.co/unsloth/Qwen3-32B-GGUF';
    await t.pumpWidget(_host(ModelMark(model: name, size: 24)));
    expect(
      findModelLogo(ModelMaker.qwen, badge: ModelMaker.unsloth),
      findsOneWidget,
    );

    await t.pumpWidget(_host(ModelMark(model: name, size: 20)));
    expect(t.widget<ModelLogo>(find.byType(ModelLogo)).badge, isNull);
  });

  testWidgets('the gap after a mark only when something is drawn', (t) async {
    await t.pumpWidget(_host(ModelMark(model: 'qwen3:32b', gap: 8)));
    expect(t.getSize(find.byType(ModelMark)), const Size(24, 16));

    await t.pumpWidget(_host(ModelMark(model: 'tinyllama', gap: 8)));
    expect(t.getSize(find.byType(ModelMark)), Size.zero);

    await t.pumpWidget(
      _host(
        ModelMark(
          model: 'tinyllama',
          gap: 8,
          fallback: const SizedBox(width: 10, height: 10),
        ),
      ),
    );
    expect(t.getSize(find.byType(ModelMark)), const Size(18, 10));
  });

  testWidgets('a mark adds nothing Orca reads', (t) async {
    final semantics = t.ensureSemantics();
    await t.pumpWidget(_host(ModelMark(model: 'qwen3:32b', size: 24)));
    expect(find.byType(ModelLogo), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'\S')), findsNothing);
    semantics.dispose();
  });
}
