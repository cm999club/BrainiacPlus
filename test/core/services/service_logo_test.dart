import 'dart:ui' as ui;

import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/model_brand.dart';
import 'package:brainiac_plus/core/services/model_maker.dart';
import 'package:brainiac_plus/core/services/qwen_model.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_provider.dart';
import 'package:brainiac_plus/core/services/service_logo.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:brainiac_plus/features/connections/core_map.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('every service logo is declared, loads and is square', (t) async {
    await t.runAsync(() async {
      final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
      for (final logo in ServiceLogo.values) {
        expect(
          manifest.listAssets(),
          contains(logo.asset),
          reason: 'declare assets/images/engine_logos/ in pubspec.yaml',
        );
        if (logo.asset.endsWith('.svg')) {
          final info = await vg.loadPicture(SvgAssetLoader(logo.asset), null);
          // Every SVG canvas is square: DwarfStar's around its symbol, Git's
          // as it came, GitHub's squared around the Invertocat.
          expect(info.size.width, info.size.height, reason: logo.name);
          expect(info.size.width, greaterThan(0), reason: logo.name);
          info.picture.dispose();
        } else {
          final data = await rootBundle.load(logo.asset);
          final codec = await ui.instantiateImageCodec(
            data.buffer.asUint8List(),
          );
          final frame = await codec.getNextFrame();
          final width = frame.image.width;
          final height = frame.image.height;
          frame.image.dispose();
          codec.dispose();
          expect(width, height, reason: logo.name);
          // Sharp at the largest mark, 40 px, on a screen at twice the
          // density.
          expect(width, greaterThanOrEqualTo(80), reason: logo.name);
        }
      }
    });
  });

  test('ChatGPT and Google are the files of ModelMaker.openai and '
      'ModelMaker.google', () {
    expect(ServiceLogo.chatGpt.asset, ModelMaker.openai.asset);
    expect(ServiceLogo.google.asset, ModelMaker.google.asset);
  });

  test('every service logo is shown by some engine, cloud service or the '
      'image engine', () {
    final shown = {
      for (final engine in LocalAiBackend.values)
        ...switch (engineLogo(engine)) {
          ServiceLogos(:final logos) => logos,
          ModelBrandLogo() => const <ServiceLogo>[],
        },
      for (final id in CloudProviderId.values) ?cloudServiceLogo(id),
      // The image engine's big card (ComfyBigCard), in the Motore tab.
      ...imageEngineLogos,
      // Git and GitHub, wherever the app speaks of them.
      ...codeHostLogos,
      // The MCP servers page.
      ...mcpLogos,
      // The map of the Core, in Connessioni.
      ...coreMapLogos,
      // Connessioni's sections (WhatsApp).
      ...connectionLogos,
      ...databaseLogos,
    };
    expect(shown, ServiceLogo.values.toSet());
  });

  test('ComfyUI is Comfy-Org\'s avatar, in the engine logos', () {
    expect(ServiceLogo.comfyUi.label, 'ComfyUI');
    expect(ServiceLogo.comfyUi.asset, 'assets/images/engine_logos/comfyui.png');
  });

  test('every cloud engine shows its service', () {
    expect(cloudServiceLogo(CloudProviderId.anthropic), ServiceLogo.claude);
    expect(cloudServiceLogo(CloudProviderId.openai), ServiceLogo.chatGpt);
    expect(cloudServiceLogo(CloudProviderId.gemini), ServiceLogo.google);
    for (final id in CloudProviderId.values) {
      expect(cloudServiceLogo(id), isNotNull, reason: id.name);
    }
  });

  group('engineLogo', () {
    Matcher services(List<ServiceLogo> logos) =>
        isA<ServiceLogos>().having((s) => s.logos, 'logos', logos);

    Matcher brand(ModelBrand brand) =>
        isA<ModelBrandLogo>().having((m) => m.brand, 'brand', brand);

    test('Ollama and DS4 show their service, whatever model they run', () {
      expect(engineLogo(LocalAiBackend.ollama), services([ServiceLogo.ollama]));
      expect(engineLogo(LocalAiBackend.ds4), services([ServiceLogo.dwarfStar]));
    });

    test('Personalizzato shows Claude, ChatGPT and Google, in that order', () {
      expect(
        engineLogo(LocalAiBackend.custom),
        services([ServiceLogo.claude, ServiceLogo.chatGpt, ServiceLogo.google]),
      );
    });

    test("Qwen keeps Qwen's logo, with huihui-ai on the abliterated GGUF "
        'and DavidAU on Turbo', () {
      expect(
        engineLogo(LocalAiBackend.llamacpp, qwenGguf: QwenModel.abliterated),
        brand(const ModelBrand(ModelMaker.qwen, remaker: ModelMaker.huihui)),
      );
      expect(
        engineLogo(LocalAiBackend.llamacpp, qwenGguf: QwenModel.turbo),
        brand(const ModelBrand(ModelMaker.qwen, remaker: ModelMaker.davidau)),
      );
      expect(
        engineLogo(LocalAiBackend.llamacpp, qwenGguf: QwenModel.normale),
        brand(const ModelBrand(ModelMaker.qwen)),
      );
      expect(
        engineLogo(LocalAiBackend.llamacpp),
        brand(const ModelBrand(ModelMaker.qwen)),
      );
    });

    test('the GGUF changes nothing but Qwen', () {
      for (final engine in [
        LocalAiBackend.ollama,
        LocalAiBackend.ds4,
        LocalAiBackend.custom,
      ]) {
        final without = engineLogo(engine) as ServiceLogos;
        expect(
          engineLogo(engine, qwenGguf: QwenModel.abliterated),
          services(without.logos),
          reason: engine.name,
        );
      }
    });
  });
}
