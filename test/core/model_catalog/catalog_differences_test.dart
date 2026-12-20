import 'package:brainiac_plus/core/model_catalog/catalog_differences.dart';
import 'package:brainiac_plus/core/model_catalog/model_catalog_entry.dart';
import 'package:flutter_test/flutter_test.dart';

const _rev = 'aaaaaaaa11111111222222223333333344444444';
const _shaA =
    '1111111111111111111111111111111111111111111111111111111111111111';
const _shaB =
    '2222222222222222222222222222222222222222222222222222222222222222';

ModelFile _file(String repo, String repoPath, {int bytes = 100}) => ModelFile(
  folder: 'vae',
  path: repoPath.split('/').last,
  repo: repo,
  revision: _rev,
  repoPath: repoPath,
  bytes: bytes,
  sha256: _shaA,
);

ModelCatalogEntry _recipe(String id, List<ModelFile> files) =>
    ModelCatalogEntry(
      id: id,
      title: id,
      job: ImageJob.makeImages,
      runtime: ModelRuntime.comfyui,
      tier: ModelTier.light,
      purpose: ModelPurpose.textToImage,
      files: files,
      downloadBytes: 1,
      weightsBytes: 1,
      peakVramBytes: 1,
      licence: const ModelLicence('MIT'),
      sources: const ['https://huggingface.co/x/y'],
      checkedOn: '2026-11-20',
    );

const _reader = ModelCatalogEntry(
  id: 'reader',
  title: 'Reader',
  job: ImageJob.readImages,
  runtime: ModelRuntime.ollama,
  tier: ModelTier.light,
  purpose: ModelPurpose.general,
  ollamaTag: 'reader:4b',
  downloadBytes: 3300000000,
  weightsBytes: 3300000000,
  peakVramBytes: 1,
  licence: ModelLicence('MIT'),
  sources: ['https://ollama.com/library/reader'],
  checkedOn: '2026-11-20',
);

String _key(ModelFile f) => '${f.repo}@${f.revision}/${f.repoPath}';

void main() {
  final good = _file('o/good', 'a/good.safetensors');
  final wrongSha = _file('o/good', 'a/sha.safetensors');
  final wrongSize = _file('o/good', 'a/size.safetensors');
  final missing = _file('o/good', 'a/missing.safetensors');
  final redirected = _file('o/good', 'a/far.safetensors');
  final gatedFile = _file('o/gated', 'g.safetensors');
  final entries = [
    _recipe('one', [good, wrongSha, wrongSize, missing, redirected]),
    _recipe('two', [gatedFile]),
    _reader,
  ];

  test('every kind of difference, one Italian line each', () {
    final lines = catalogDifferences(
      entries,
      files: {
        _key(good): const RemoteFileFacts(100, _shaA),
        _key(wrongSha): const RemoteFileFacts(100, _shaB),
        _key(wrongSize): const RemoteFileFacts(101, _shaA),
        _key(redirected): const RemoteFileFacts(100, _shaA),
        _key(gatedFile): const RemoteFileFacts(100, _shaA),
      },
      gatedRepos: {'o/good': false, 'o/gated': true},
      ollamaSizes: {'reader:4b': 3300000001},
      firstRedirectHosts: {
        _key(good): 'cas-bridge.xethub.hf.co',
        _key(redirected): 'evil.example',
      },
    );
    expect(lines, [
      'one · a/sha.safetensors: SHA-256 diverso (catalogo 11111111…, '
          'Hugging Face 22222222…)',
      'one · a/size.safetensors: 100 byte nel catalogo, 101 su Hugging Face',
      "one · a/missing.safetensors: non c'è alla revisione aaaaaaaa…",
      'one · a/far.safetensors: rimanda a evil.example, fuori da '
          'huggingface.co e *.hf.co',
      'two: il repo o/gated è gated',
      'reader:4b: 3300000000 byte nel catalogo, 3300000001 nel registro di '
          'Ollama',
    ]);
  });

  test('everything matching: no line', () {
    final lines = catalogDifferences(
      entries,
      files: {
        for (final f in [good, wrongSha, wrongSize, missing, redirected])
          _key(f): const RemoteFileFacts(100, _shaA),
        _key(gatedFile): const RemoteFileFacts(100, _shaA),
      },
      gatedRepos: {'o/good': false, 'o/gated': false},
      ollamaSizes: {'reader:4b': 3300000000},
      firstRedirectHosts: {
        for (final f in [good, wrongSha, wrongSize, missing, redirected])
          _key(f): 'us.aws.cdn.hf.co',
      },
    );
    expect(lines, isEmpty);
  });

  test('a tag the registry did not answer for is said too', () {
    final lines = catalogDifferences(
      const [_reader],
      files: const {},
      gatedRepos: const {},
      ollamaSizes: const {},
    );
    expect(lines, ["reader:4b: non c'è nel registro di Ollama"]);
  });

  test('the key names repo, revision and path', () {
    expect(remoteFileKey(good), 'o/good@$_rev/a/good.safetensors');
  });
}
