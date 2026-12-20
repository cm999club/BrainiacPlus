import 'package:brainiac_plus/core/services/ollama_admin.dart';
import 'package:flutter_test/flutter_test.dart';

const _gb = 1024 * 1024 * 1024;

/// What this machine's Ollama 0.40.3 answered on 2026-10-12.
Object? _fakeGet(Uri url) => switch (url.path) {
  '/api/tags' => {
    'models': [
      {
        'name': 'qwen3:32b',
        'size': 20201253829,
        'details': {
          'family': 'qwen3',
          'parameter_size': '32.8B',
          'quantization_level': 'Q4_K_M',
          'parent_model': '',
        },
      },
      {
        'name': 'claude-3-5-sonnet-latest:latest',
        'size': 19851349898,
        'details': {
          'family': 'qwen2',
          'parameter_size': '32.8B',
          'quantization_level': 'Q4_K_M',
          'parent_model': 'qwen2.5-coder:32b-instruct-q4_K_M',
        },
      },
    ],
  },
  '/api/ps' => {
    'models': [
      {
        'name': 'qwen3:32b',
        'size_vram': 21 * _gb,
        'expires_at': '2026-10-12T14:32:00+02:00',
      },
    ],
  },
  _ => null,
};

Object? _fakeShow(Map<String, Object?> body) => switch (body['model']) {
  'qwen3:32b' => {
    'capabilities': ['completion', 'tools', 'thinking'],
    'model_info': {
      'general.architecture': 'qwen3',
      'qwen3.context_length': 40960,
    },
  },
  'claude-3-5-sonnet-latest:latest' => {
    'capabilities': ['completion', 'tools', 'insert'],
    'model_info': {
      'general.architecture': 'qwen2',
      'qwen2.context_length': 32768,
    },
  },
  _ => null,
};

OllamaAdmin _admin({List<String>? posted, List<String>? deleted}) =>
    OllamaAdmin(
      getJson: (url) async => _fakeGet(url),
      postJson: (url, body) async {
        if (url.path == '/api/show') return _fakeShow(body);
        posted?.add('${url.path} ${body['model']} ${body['keep_alive']}');
        return const {};
      },
      deleteJson: (url, body) async {
        deleted?.add('${body['model']}');
        return true;
      },
    );

void main() {
  test('reads what is on disk, what it can do and what is in memory', () async {
    final models = (await _admin().installed())!;
    expect(models.map((m) => m.name), [
      'qwen3:32b',
      'claude-3-5-sonnet-latest:latest',
    ]);
    final qwen = models.first;
    expect(qwen.parameterSize, '32.8B');
    expect(qwen.quantization, 'Q4_K_M');
    expect(qwen.contextLength, 40960);
    expect(qwen.usesTools, isTrue);
    expect(qwen.thinks, isTrue);
    expect(qwen.seesImages, isFalse);
    expect(qwen.isMoE, isFalse);
    expect(qwen.loadedVramBytes, 21 * _gb);
    expect(qwen.loadedUntil, DateTime.parse('2026-10-12T14:32:00+02:00'));
    expect(qwen.isAlias, isFalse);
  });

  // «claude-3-5-sonnet-latest» on this machine is a renamed Qwen2.5 32B: the
  // list must not let a local alias pass for Anthropic's model.
  test('an alias says what it really is', () async {
    final alias = (await _admin().installed())!.last;
    expect(alias.isAlias, isTrue);
    expect(alias.parentModel, 'qwen2.5-coder:32b-instruct-q4_K_M');
    expect(alias.loadedVramBytes, isNull);
  });

  test('a Mixture-of-Experts model is told apart by its expert count', () {
    final m = OllamaAdmin.parse(
      {'name': 'qwen3:30b-a3b', 'size': 1, 'details': {}},
      {
        'model_info': {
          'general.architecture': 'qwen3moe',
          'qwen3moe.expert_count': 128,
          'qwen3moe.context_length': 262144,
        },
      },
      null,
    )!;
    expect(m.isMoE, isTrue);
    expect(m.expertCount, 128);
    expect(m.contextLength, 262144);
  });

  // `/api/ps` says what a loaded model takes in all (`size`, with its
  // context) and how much of it sits on the GPU (`size_vram`): a reader
  // squeezed beside DS4 has part of itself on the CPU, and size_vram alone
  // would make it look small.
  test('a loaded model: its whole size and the part on the GPU', () {
    final m = OllamaAdmin.parse(
      {'name': 'gemma4:12b', 'size': 8021618941, 'details': {}},
      {
        'capabilities': ['completion', 'vision'],
      },
      {'name': 'gemma4:12b', 'size': 10737418240, 'size_vram': 8589934592},
    )!;
    expect(m.loadedTotalBytes, 10737418240);
    expect(m.loadedVramBytes, 8589934592);
    expect(m.isLoaded, isTrue);

    final idle = OllamaAdmin.parse(
      {'name': 'gemma4:12b', 'size': 8021618941, 'details': {}},
      null,
      null,
    )!;
    expect(idle.loadedTotalBytes, isNull);
    expect(idle.loadedVramBytes, isNull);
  });

  test('Ollama not answering: null, not an empty list', () async {
    final admin = OllamaAdmin(
      getJson: (_) async => null,
      postJson: (_, _) async => null,
      deleteJson: (_, _) async => false,
    );
    expect(await admin.installed(), isNull);
  });

  test(
    'load keeps it 10 minutes, unload drops it now, delete deletes',
    () async {
      final posted = <String>[];
      final deleted = <String>[];
      final admin = _admin(posted: posted, deleted: deleted);
      expect(await admin.load('qwen3:32b'), isTrue);
      expect(await admin.unload('qwen3:32b'), isTrue);
      expect(await admin.delete('qwen3:32b'), isTrue);
      expect(posted, [
        '/api/generate qwen3:32b 10m',
        '/api/generate qwen3:32b 0',
      ]);
      expect(deleted, ['qwen3:32b']);
    },
  );

  // After a pull the reader card asks Ollama whether the model reads images.
  test('show posts the model to /api/show and returns the body', () async {
    Uri? to;
    Map<String, Object?>? sent;
    final admin = OllamaAdmin(
      getJson: (_) async => null,
      postJson: (url, body) async {
        to = url;
        sent = body;
        return {
          'capabilities': ['completion', 'vision'],
        };
      },
      deleteJson: (_, _) async => false,
    );
    expect(await admin.show('gemma4:12b'), {
      'capabilities': ['completion', 'vision'],
    });
    expect('$to', 'http://127.0.0.1:11434/api/show');
    expect(sent, {'model': 'gemma4:12b'});
  });

  // The reader card checks the version a model needs (qwen3-vl: 0.12.7).
  group('version', () {
    test('reads it from /api/version', () async {
      final asked = <String>[];
      final admin = OllamaAdmin(
        getJson: (url) async {
          asked.add('$url');
          return {'version': '0.40.15'};
        },
        postJson: (_, _) async => null,
        deleteJson: (_, _) async => false,
      );
      expect(await admin.version(), '0.40.15');
      expect(asked, ['http://127.0.0.1:11434/api/version']);
    });

    test('null when Ollama does not answer', () async {
      final admin = OllamaAdmin(
        getJson: (_) async => null,
        postJson: (_, _) async => null,
        deleteJson: (_, _) async => false,
      );
      expect(await admin.version(), isNull);
    });

    test('null when the answer has no version', () async {
      final admin = OllamaAdmin(
        getJson: (_) async => {'error': 'nope'},
        postJson: (_, _) async => null,
        deleteJson: (_, _) async => false,
      );
      expect(await admin.version(), isNull);
    });
  });
}
