import 'dart:io';

import 'package:brainiac_plus/core/heretic/heretic_local_models.dart';
import 'package:brainiac_plus/core/heretic/io/heretic_model_scan.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const _llm = '{"architectures":["Qwen3ForCausalLM"],"torch_dtype":"bfloat16"}';

void _file(String path, {String text = '', int bytes = 0}) {
  final f = File(path)..parent.createSync(recursive: true);
  if (bytes > 0) {
    f.writeAsBytesSync(List.filled(bytes, 0));
  } else {
    f.writeAsStringSync(text);
  }
}

void main() {
  late Directory home;
  setUp(() => home = Directory.systemTemp.createTempSync('heretic_scan'));
  tearDown(() => home.deleteSync(recursive: true));

  test('finds the cache, the model folders and Heretic\'s own', () async {
    final hub = p.join(home.path, '.cache', 'huggingface', 'hub');
    // A cache model: refs/main → snapshot whose files link to blobs.
    const rev = '0123456789abcdef0123456789abcdef01234567';
    final repo = p.join(hub, 'models--Qwen--Qwen3-0.6B');
    _file(p.join(repo, 'refs', 'main'), text: rev);
    _file(p.join(repo, 'blobs', 'aaa'), bytes: 1000);
    _file(p.join(repo, 'blobs', 'cfg'), text: _llm);
    final snap = p.join(repo, 'snapshots', rev);
    Directory(snap).createSync(recursive: true);
    Link(p.join(snap, 'model.safetensors')).createSync('../../blobs/aaa');
    Link(p.join(snap, 'config.json')).createSync('../../blobs/cfg');
    // A TTS model in the cache: listed, not usable.
    final tts = p.join(hub, 'models--Qwen--Qwen3-TTS', 'snapshots', 'r1');
    _file(
      p.join(tts, 'config.json'),
      text: '{"architectures":["Qwen3TTSModel"]}',
    );
    _file(p.join(tts, 'model.safetensors'), bytes: 10);
    // A folder model two levels down, a GGUF folder, Ollama skipped.
    _file(
      p.join(home.path, 'ai', 'models', 'llm', 'mine', 'config.json'),
      text: _llm,
    );
    _file(
      p.join(home.path, 'ai', 'models', 'llm', 'mine', 'model.safetensors'),
      bytes: 500,
    );
    _file(p.join(home.path, 'ai', 'models', 'llamacpp', 'q.gguf'), bytes: 50);
    _file(
      p.join(home.path, 'ai', 'models', 'ollama', 'x', 'config.json'),
      text: _llm,
    );
    // A model Heretic saved.
    final saved = p.join(home.path, 'ai', 'heretic', 'models', 'm-heretic');
    _file(p.join(saved, 'config.json'), text: _llm);
    _file(p.join(saved, 'model.safetensors'), bytes: 300);

    final found = await scanHereticModels(
      HereticScanRoots.of(home.path, const {}),
    );
    final byName = {for (final m in found) m.name: m};
    expect(byName.keys, containsAll(['Qwen/Qwen3-0.6B', 'mine', 'm-heretic']));
    expect(byName.containsKey('x'), isFalse);

    final cached = byName['Qwen/Qwen3-0.6B']!;
    expect(cached.usable, isTrue);
    expect(cached.ref!.id, 'Qwen/Qwen3-0.6B');
    expect(cached.source, HereticModelSource.hfCache);
    expect(cached.bytes, 1000);

    expect(
      byName['mine']!.ref!.id,
      p.join(home.path, 'ai', 'models', 'llm', 'mine'),
    );
    expect(byName['m-heretic']!.source, HereticModelSource.heretic);
    expect(byName['Qwen/Qwen3-TTS']!.verdict, HereticModelVerdict.notText);
    expect(byName['llamacpp']!.verdict, HereticModelVerdict.gguf);
    expect(byName['llamacpp']!.bytes, 50);
    // Usable ones first.
    expect(found.takeWhile((m) => m.usable).length, 3);
  });

  test('HF_HUB_CACHE and HF_HOME are honoured', () {
    expect(
      HereticScanRoots.of('/h', const {'HF_HUB_CACHE': '/x/hub'}).hfHub,
      '/x/hub',
    );
    expect(HereticScanRoots.of('/h', const {'HF_HOME': '/y'}).hfHub, '/y/hub');
    expect(
      HereticScanRoots.of('/h', const {}).hfHub,
      '/h/.cache/huggingface/hub',
    );
  });

  test('a chosen folder: a model, or why not', () async {
    final dir = p.join(home.path, 'pick');
    _file(p.join(dir, 'config.json'), text: _llm);
    _file(p.join(dir, 'model.safetensors'), bytes: 10);
    final m = await inspectHereticFolder(dir);
    expect(m!.usable, isTrue);
    expect(m.ref!.local, isTrue);
    expect(await inspectHereticFolder(p.join(home.path, 'none')), isNull);
  });
}
