import 'package:brainiac_plus/core/model_catalog/figures.dart';
import 'package:brainiac_plus/core/model_catalog/image_catalog.dart';
import 'package:brainiac_plus/core/model_catalog/model_catalog_entry.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('allowedDownloadHost', () {
    // The design's list: huggingface.co itself and its CDN under .hf.co,
    // nothing that only looks like them.
    for (final host in [
      'huggingface.co',
      'cdn-lfs.hf.co',
      'cdn-lfs-us-1.hf.co',
      'cas-bridge.xethub.hf.co',
    ]) {
      test('$host is allowed', () {
        expect(allowedDownloadHost(host), isTrue);
      });
    }
    for (final host in [
      'cdn-lfs.huggingface.co',
      'hf.co',
      'evilhf.co',
      'hf.co.evil.com',
      'huggingface.co.evil.com',
      'example.com',
    ]) {
      test('$host is refused', () {
        expect(allowedDownloadHost(host), isFalse);
      });
    }
  });

  group('ModelLicence', () {
    test('a free licence wears no chip', () {
      expect(const ModelLicence('Apache-2.0').chip, isNull);
    });

    test('a licence with conditions says so', () {
      expect(
        const ModelLicence(
          'CreativeML OpenRAIL-M',
          use: LicenceUse.conditional,
        ).chip,
        'licenza con condizioni',
      );
    });

    test('a non-commercial licence says so', () {
      expect(
        const ModelLicence(
          'FLUX.1 [dev] Non-Commercial License',
          use: LicenceUse.nonCommercial,
        ).chip,
        'non commerciale',
      );
    });

    test('a licence nobody said reads «licenza non letta»', () {
      expect(
        const ModelLicence('sconosciuta', use: LicenceUse.unknown).chip,
        'licenza non letta',
      );
    });

    test('defaults: free, not EU-excluded, not gated', () {
      const licence = ModelLicence('MIT');
      expect(licence.use, LicenceUse.free);
      expect(licence.euExcluded, isFalse);
      expect(licence.gated, isFalse);
    });
  });

  group('ModelFile', () {
    const rev = '0123456789abcdef0123456789abcdef01234567';
    const file = ModelFile(
      folder: 'vae',
      path: 'flux/b.safetensors',
      repo: 'r/x',
      revision: rev,
      repoPath: 'a/b.safetensors',
      bytes: 10,
      sha256:
          '0000000000000000000000000000000000000000000000000000000000000000',
    );

    test('the url is pinned to the revision on huggingface.co', () {
      expect(
        file.url,
        Uri.https('huggingface.co', '/r/x/resolve/$rev/a/b.safetensors'),
      );
    });

    test('the file name is the last segment of where the app writes', () {
      expect(file.fileName, 'b.safetensors');
    });
  });

  group('ModelCatalogEntry', () {
    ModelCatalogEntry reader(String tag, {String? family}) => ModelCatalogEntry(
      id: 'x',
      title: 'X',
      job: ImageJob.readImages,
      runtime: ModelRuntime.ollama,
      tier: ModelTier.light,
      purpose: ModelPurpose.general,
      ollamaTag: tag,
      downloadBytes: 1,
      weightsBytes: 1,
      peakVramBytes: 1,
      licence: const ModelLicence('MIT'),
      family: family,
      sources: const ['https://ollama.com/library/x'],
      checkedOn: '2026-11-20',
    );

    test('a cloud tag is cloud', () {
      expect(reader('gemma4:cloud').isCloud, isTrue);
      expect(reader('kimi-k3.1-pro:1t-cloud').isCloud, isTrue);
      expect(reader('gemma4:12b').isCloud, isFalse);
    });

    test('the family key falls back to the id', () {
      expect(reader('gemma4:12b').familyKey, 'x');
      expect(reader('gemma4:12b', family: 'gemma4').familyKey, 'gemma4');
    });

    test('tier and purpose speak Italian', () {
      expect(ModelTier.light.label, 'Leggero');
      expect(ModelTier.balanced.label, 'Equilibrato');
      expect(ModelTier.best.label, 'Massima qualità');
      expect(ModelPurpose.general.label, 'Uso generale');
      expect(ModelPurpose.documents.label, 'Documenti e schermate');
      expect(ModelPurpose.textToImage.label, 'Da testo a immagine');
      expect(ModelPurpose.editing.label, 'Modifica e riferimenti');
      expect(ModelPurpose.textToVideo.label, 'Da testo a video');
    });
  });

  // A reader Ollama has that the catalog does not know («llava:13b»): the
  // picker rates it with the same rule, from what Ollama says it weighs.
  group('installedReader', () {
    test('an Ollama reader weighing what Ollama says, plus the context', () {
      final e = ModelCatalogEntry.installedReader('llava:13b', 8 * gib);
      expect(e.job, ImageJob.readImages);
      expect(e.runtime, ModelRuntime.ollama);
      expect(e.tier, ModelTier.balanced);
      expect(e.purpose, ModelPurpose.general);
      expect(e.ollamaTag, 'llava:13b');
      expect(e.family, 'llava');
      expect(e.downloadBytes, 8 * gib);
      expect(e.weightsBytes, 8 * gib);
      expect(e.peakVramBytes, 8 * gib + (1.5 * gib).round());
      expect(e.cpuViable, isTrue);
      expect(e.licence.name, 'sconosciuta');
      expect(e.licence.chip, isNull);
      expect(e.sources, isEmpty);
      expect(e.checkedOn, '');
      expect(e.files, isEmpty);
    });

    test('over 12 GB it is no CPU reader', () {
      expect(
        ModelCatalogEntry.installedReader('big:70b', 12 * gib).cpuViable,
        isTrue,
      );
      expect(
        ModelCatalogEntry.installedReader('big:70b', 12 * gib + 1).cpuViable,
        isFalse,
      );
    });

    test('never in the catalog', () {
      final e = ModelCatalogEntry.installedReader('gemma4:12b', 8 * gib);
      expect(imageCatalog.contains(e), isFalse);
      expect(imageCatalog.map((c) => c.id), isNot(contains(e.id)));
    });
  });
}
