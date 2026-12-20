import 'package:brainiac_plus/core/services/model_maker.dart';
import 'package:brainiac_plus/core/services/qwen_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test("the names are qwenctl's contract", () {
    // qwenctl: case "${QWEN_MODEL:-normale}" in normale) … abliterated) …
    expect(QwenModel.values.map((m) => m.name), [
      'normale',
      'abliterated',
      'turbo',
      'qwen4',
    ]);
  });

  test('parse: a known name, else the normal GGUF', () {
    expect(QwenModel.parse('abliterated'), QwenModel.abliterated);
    expect(QwenModel.parse('turbo'), QwenModel.turbo);
    expect(QwenModel.parse('normale'), QwenModel.normale);
    for (final other in [null, '', 'altro', 'Abliterated', 'Turbo']) {
      expect(QwenModel.parse(other), QwenModel.normale, reason: '$other');
    }
  });

  test('fromModelPath: the file name of /props, else nothing', () {
    expect(
      QwenModel.fromModelPath(
        '/home/u/ai/models/llamacpp/qwen3.8-27b-abliterated/'
        'Huihui-Qwen3.8-27B-abliterated-UD-Q5_K_XL.gguf',
      ),
      QwenModel.abliterated,
    );
    expect(
      QwenModel.fromModelPath(
        '/home/u/ai/models/llamacpp/qwen3.8-27b/Qwen3.8-27B-UD-Q4_K_XL.gguf',
      ),
      QwenModel.normale,
    );
    expect(
      QwenModel.fromModelPath(
        '/home/u/ai/models/llamacpp/qwen3.8-27b-turbo/'
        'Qwen3.8-27B-TurboFCFusion-735-882-Here-Uncen-NEO-CODER-MAX-MTP-Q6_K.gguf',
      ),
      QwenModel.turbo,
    );
    for (final other in ['/x/Other-Q8_0.gguf', '', null]) {
      expect(QwenModel.fromModelPath(other), isNull, reason: '$other');
    }
  });

  test("only normale refuses as its original; each variant carries its "
      "maker's badge and says its refusals in two words", () {
    expect(QwenModel.normale.refuses, isTrue);
    expect(QwenModel.normale.refusalsBrief, isNull);
    expect(QwenModel.normale.badge, isNull);
    expect(QwenModel.abliterated.refuses, isFalse);
    expect(QwenModel.abliterated.refusalsBrief, 'senza rifiuti');
    expect(QwenModel.abliterated.badge, ModelMaker.huihui);
    // DavidAU's own card: 0 refusals in 100 after Heretic, 11 in 100 in
    // the final test of the fused model. Not «senza».
    expect(QwenModel.turbo.refuses, isFalse);
    expect(QwenModel.turbo.refusalsBrief, 'pochi rifiuti');
    expect(QwenModel.turbo.badge, ModelMaker.davidau);
  });

  test('the specs are the measured ones', () {
    const n = QwenModel.normale;
    expect(n.label, 'Normale');
    expect(n.ggufFile, 'Qwen3.8-27B-UD-Q4_K_XL.gguf');
    expect(n.modelName, 'Qwen3.8-27B');
    expect(n.quantization, 'UD-Q4_K_XL');
    expect(n.fileSize, '17,6 GB');
    expect(n.vramBytes, 26000000000);
    expect(n.vram, '~24,2 GB');
    expect(n.context, '64k token');
    expect(n.speed, '52–67 tok/s');
    expect(n.speedMeasured, 'ottobre–novembre');
    expect(n.referenceSpeed, '52–67 tok/s (misurato a ottobre–novembre)');
    expect(n.referenceTokPerSec, 59.5);
    expect(n.mtpDraft, '3 token');
    expect(n.refusals, "sì, come l'originale");
    expect(n.license, 'Apache-2.0');
    expect(n.provenance, isNull);
    expect(n.credits, [
      (ModelMaker.qwen, 'Qwen3.8-27B · Qwen'),
      (ModelMaker.unsloth, 'quantizzato da unsloth'),
    ]);
    expect(n.summary, 'Qwen3.8-27B · UD-Q4_K_XL · 24,2 GB VRAM · 52–67 tok/s');

    const a = QwenModel.abliterated;
    expect(a.label, 'Abliterated');
    expect(a.ggufFile, 'Huihui-Qwen3.8-27B-abliterated-UD-Q5_K_XL.gguf');
    expect(a.modelName, 'Huihui-Qwen3.8-27B-abliterated');
    expect(a.quantization, 'UD-Q5_K_XL');
    expect(a.fileSize, '20,7 GB');
    expect(a.vramBytes, 28800000000);
    expect(a.vram, '~26,8 GB');
    expect(a.context, '64k token');
    expect(a.speed, '47–59 tok/s');
    expect(a.speedMeasured, '20 novembre');
    expect(a.referenceSpeed, '47–59 tok/s (misurato il 20 novembre)');
    expect(a.referenceTokPerSec, 53);
    expect(a.mtpDraft, '3 token');
    expect(a.refusals, 'no, strati 17–52 ablati');
    expect(a.license, 'Apache-2.0');
    expect(a.provenance, 'revisione c4b90228, SHA-256 verificato');
    expect(a.credits, [
      (ModelMaker.qwen, 'Qwen3.8-27B'),
      (ModelMaker.huihui, 'abliterato da huihui-ai'),
      (ModelMaker.unsloth, 'base unsloth'),
    ]);
    expect(
      a.summary,
      'Huihui abliterated · UD-Q5_K_XL · 26,8 GB VRAM · senza rifiuti',
    );

    const t = QwenModel.turbo;
    expect(t.label, 'Turbo');
    expect(
      t.ggufFile,
      'Qwen3.8-27B-TurboFCFusion-735-882-Here-Uncen-NEO-CODER-MAX-MTP-Q6_K.gguf',
    );
    expect(
      t.modelName,
      'Qwen3.8-27B-TURBO-Fable-Cold-Fusion-735-882-Heretic-Uncensored-'
      'NEO-CODER-MAX-MTP',
    );
    expect(t.quantization, 'Q6_K');
    expect(t.fileSize, '24,0 GB');
    expect(t.vramBytes, 33200000000);
    expect(t.vram, '~30,9 GB');
    expect(t.context, '64k token');
    expect(t.speed, '34–44 tok/s');
    expect(t.speedMeasured, '20 novembre');
    expect(t.referenceSpeed, '34–44 tok/s (misurato il 20 novembre)');
    expect(t.referenceTokPerSec, 39);
    expect(t.mtpDraft, '3 token');
    expect(t.refusals, 'pochi, 11 su 100 secondo DavidAU');
    expect(t.license, 'Apache-2.0');
    expect(t.provenance, 'revisione 36116c48, SHA-256 verificato');
    expect(t.credits, [
      (ModelMaker.qwen, 'Qwen3.8-27B'),
      (ModelMaker.davidau, 'messo a punto, fuso e quantizzato da DavidAU'),
    ]);
    expect(ModelMaker.davidau.label, 'DavidAU');
    expect(t.summary, 'DavidAU TURBO · Q6_K · 30,9 GB VRAM · pochi rifiuti');

    const q = QwenModel.qwen4;
    expect(q.label, 'Qwen4');
    expect(q.ggufFile, 'Qwen4-35B-A3B-UD-Q4_K_XL-00001-of-00002.gguf');
    expect(q.modelName, 'Qwen4-35B-A3B');
    expect(q.quantization, 'UD-Q4_K_XL');
    expect(q.fileSize, '36,2 GB');
    expect(q.vramBytes, 30100000000);
    expect(q.vram, '~28,0 GB');
    expect(q.speed, '78–84 tok/s');
    expect(q.referenceTokPerSec, 81);
    expect(q.refuses, isTrue);
    expect(q.provenance, 'revisione 85a51187, SHA-256 verificato');
    expect(q.credits, [
      (ModelMaker.qwen, 'Qwen4-35B-A3B · Qwen'),
      (ModelMaker.unsloth, 'quantizzato da unsloth'),
    ]);
    // qwenctl's case name: the app passes it as QWEN_MODEL.
    expect(q.name, 'qwen4');
    expect(
      QwenModel.fromModelPath(
        '/home/u/ai/models/llamacpp/qwen4-35b-a3b/'
        'Qwen4-35B-A3B-UD-Q4_K_XL-00001-of-00002.gguf',
      ),
      q,
    );
  });

  test("a variant's summary ends with its refusals in two words", () {
    // The closed menu and the pinned note («Caricato: … (turbo, pochi
    // rifiuti)») say the same thing about refusals.
    for (final m in QwenModel.values) {
      final brief = m.refusalsBrief;
      if (brief == null) continue;
      expect(m.summary, endsWith(' · $brief'), reason: m.name);
    }
  });

  test('the VRAM text is the measured bytes in GiB; the summary agrees', () {
    // One number per GGUF: the room left to Ollama and every «Qwen tiene …»
    // read [vramBytes]. The menu says it as the rest of the app says memory,
    // GiB written «GB» (the GPU page's meter, Ollama's sizes), and the
    // hand-written summary must not drift from it.
    for (final m in QwenModel.values) {
      final gb = (m.vramBytes / (1 << 30))
          .toStringAsFixed(1)
          .replaceAll('.', ',');
      expect(m.vram, '~$gb GB', reason: m.name);
      expect(m.summary, contains('$gb GB VRAM'), reason: m.name);
    }
  });

  test('the reference speed is the measured range, said as such; its number '
      'is the middle of the range', () {
    // The engine's tile and the GPU-time estimate read these while no live
    // average is there, the menu reads [speed] and [speedMeasured]: one
    // measurement, so they must not drift apart.
    for (final m in QwenModel.values) {
      expect(
        m.referenceSpeed,
        startsWith('${m.speed} (misurato '),
        reason: m.name,
      );
      expect(
        m.referenceSpeed,
        endsWith(' ${m.speedMeasured})'),
        reason: m.name,
      );
      final range = RegExp(r'^([0-9]+)–([0-9]+) tok/s$').firstMatch(m.speed)!;
      final middle = (int.parse(range[1]!) + int.parse(range[2]!)) / 2;
      expect(m.referenceTokPerSec, middle, reason: m.name);
    }
  });
}
