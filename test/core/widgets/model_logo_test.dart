import 'dart:ui' as ui;

import 'package:brainiac_plus/core/services/model_maker.dart';
import 'package:brainiac_plus/core/widgets/model_logo.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// The asset an [Image.asset] draws, under the [ResizeImage] that its
/// `cacheWidth` wraps it in.
String _assetOf(Image image) {
  final provider = image.image;
  final inner = provider is ResizeImage ? provider.imageProvider : provider;
  return (inner as AssetImage).assetName;
}

/// A bundle whose logos do not load (the asset manifest still does, as in
/// the app): the logo must still draw something.
class _BrokenBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) =>
      key.startsWith('assets/images/model_logos/')
      ? Future<ByteData>.error(FlutterError('nessun logo in questo test'))
      : rootBundle.load(key);
}

Widget _host(Widget child, {AssetBundle? bundle}) {
  final app = Directionality(
    textDirection: TextDirection.ltr,
    child: Center(child: child),
  );
  return bundle == null ? app : DefaultAssetBundle(bundle: bundle, child: app);
}

void main() {
  testWidgets('every maker points to a declared asset that decodes', (t) async {
    for (final maker in ModelMaker.values) {
      final size = await t.runAsync(() async {
        final data = await rootBundle.load(maker.asset);
        final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
        final frame = await codec.getNextFrame();
        return Size(
          frame.image.width.toDouble(),
          frame.image.height.toDouble(),
        );
      });
      expect(size, const Size(200, 200), reason: maker.name);
    }
  });

  testWidgets('a badge draws a second image on the corner', (t) async {
    await t.pumpWidget(
      _host(
        const ModelLogo(
          maker: ModelMaker.qwen,
          badge: ModelMaker.huihui,
          size: 52,
        ),
      ),
    );
    final images = t.widgetList<Image>(find.byType(Image)).toList();
    expect(images, hasLength(2));
    expect(_assetOf(images[0]), ModelMaker.qwen.asset);
    expect(_assetOf(images[1]), ModelMaker.huihui.asset);
    expect(t.getSize(find.byWidget(images[0])), const Size(52, 52));
    expect(
      t.getSize(find.byWidget(images[1])),
      const Size(52 * 0.42, 52 * 0.42),
    );
    // The badge sits on the bottom-right corner of the logo.
    final logo = t.getRect(find.byWidget(images[0]));
    final badge = t.getRect(find.byWidget(images[1]));
    expect(badge.right, greaterThan(logo.center.dx));
    expect(badge.bottom, greaterThan(logo.center.dy));
  });

  testWidgets('without a badge there is one image', (t) async {
    await t.pumpWidget(_host(const ModelLogo(maker: ModelMaker.deepseek)));
    final images = t.widgetList<Image>(find.byType(Image)).toList();
    expect(images, hasLength(1));
    expect(_assetOf(images.single), ModelMaker.deepseek.asset);
    expect(t.getSize(find.byWidget(images.single)), const Size(44, 44));
  });

  testWidgets('the logo is decorative for screen readers', (t) async {
    final semantics = t.ensureSemantics();
    await t.pumpWidget(
      _host(const ModelLogo(maker: ModelMaker.qwen, badge: ModelMaker.huihui)),
    );
    expect(find.bySemanticsLabel(RegExp(r'\S')), findsNothing);
    semantics.dispose();
  });

  testWidgets("a logo that does not load shows the maker's initial", (t) async {
    await t.runAsync(() async {
      await t.pumpWidget(
        _host(
          const ModelLogo(maker: ModelMaker.unsloth),
          bundle: _BrokenBundle(),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await t.pump();
    expect(find.text('U'), findsOneWidget);
  });

  testWidgets('every logo sits on an opaque white tile, so a transparent one '
      'shows on the dark menu', (t) async {
    // huihui-ai's avatar is a dark blue mark on transparency: on the menu's
    // dark glass it was about 1.5:1 and vanished at 16 px (review,
    // 2026-11-20).
    await t.pumpWidget(
      _host(
        const ModelLogo(
          maker: ModelMaker.huihui,
          size: 52,
          badge: ModelMaker.huihui,
        ),
      ),
    );
    final images = t.widgetList<Image>(find.byType(Image)).toList();
    expect(images, hasLength(2));
    for (final image in images) {
      expect(
        find.ancestor(
          of: find.byWidget(image),
          matching: find.byWidgetPredicate(
            (w) => w is ColoredBox && w.color == Colors.white,
          ),
        ),
        findsWidgets,
      );
    }
  });
}
