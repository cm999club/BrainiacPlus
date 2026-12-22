import 'dart:convert';

import 'package:brainiac_plus/core/lophius/lophius.dart';
import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('paths', () {
    test('each system has its own Python and separators', () {
      expect(
        LophiusPaths('/home/u', os: HostOs.linux).python,
        '/home/u/ai/lophius/.venv/bin/python',
      );
      expect(
        LophiusPaths('/Users/u', os: HostOs.macos).python,
        '/Users/u/ai/lophius/.venv/bin/python',
      );
      final win = LophiusPaths(r'C:\Users\u', os: HostOs.windows);
      expect(win.python, r'C:\Users\u\ai\lophius\.venv\Scripts\python.exe');
      expect(win.notebooks, r'C:\Users\u\ai\lophius\notebooks');
      expect(win.themeFile, isNot(contains('/')));
    });

    test('the keys of a kernel stay in the session folder on Linux', () {
      expect(
        LophiusPaths(
          '/home/u',
          os: HostOs.linux,
          runtimeHome: '/run/user/1000',
        ).environment['JUPYTER_RUNTIME_DIR'],
        '/run/user/1000/brainiacplus-lophius',
      );
      expect(
        LophiusPaths('/home/u', os: HostOs.linux).runtime,
        '/home/u/ai/lophius/app/runtime',
      );
      expect(
        LophiusPaths('/U/u', os: HostOs.macos, runtimeHome: '/x').runtime,
        '/U/u/ai/lophius/app/runtime',
      );
    });

    test('Jupyter never reads nor writes the person\'s own settings', () {
      final paths = LophiusPaths('/home/u', os: HostOs.linux);
      for (final MapEntry(:key, :value) in paths.environment.entries) {
        if (!key.endsWith('DIR')) continue;
        expect(value, startsWith('/home/u/ai/lophius/'), reason: key);
      }
    });
  });

  group('the model typed', () {
    test('a Hugging Face name', () {
      expect(
        parseLophiusModel(' Qwen/Qwen3.5-0.8B ', HostOs.linux),
        kLophiusFirstModel,
      );
      for (final bad in [
        '',
        'Qwen',
        'a/b/c',
        '-a/b',
        'a/b--c',
        'a/..',
        'a b/c',
      ]) {
        expect(parseLophiusModel(bad, HostOs.linux), isNull, reason: bad);
      }
    });

    test('a folder, by the rules of each system', () {
      expect(parseLophiusModel('/m/x', HostOs.linux), '/m/x');
      expect(parseLophiusModel('/m/../x', HostOs.linux), isNull);
      expect(parseLophiusModel('/m/x\n', HostOs.linux), '/m/x');
      expect(parseLophiusModel('/m\n/x', HostOs.linux), isNull);
      expect(parseLophiusModel(r'C:\m\x', HostOs.windows), r'C:\m\x');
      expect(parseLophiusModel(r'C:\m\x', HostOs.linux), isNull);
    });
  });

  test('two models with one name have a notebook each', () {
    final a = lophiusNotebookStem('one/Qwen3-8B');
    final b = lophiusNotebookStem('two/Qwen3-8B');
    expect(a, startsWith('Qwen3-8B-'));
    expect(a, isNot(b));
    expect(a, lophiusNotebookStem('one/Qwen3-8B'));
    for (final odd in ['/m/..', r'C:\m\è: "x"', '/', 'a/${'x' * 90}']) {
      expect(
        lophiusNotebookStem(odd),
        matches(RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,80}$')),
        reason: odd,
      );
    }
  });

  test('the page is on the loopback, with its token', () {
    final url = lophiusPageUrl('a.ipynb', 'abc');
    expect('$url', 'http://127.0.0.1:8899/doc/tree/a.ipynb?token=abc');
  });

  group('PyTorch for the machine', () {
    LophiusTorch? of(
      HostOs os, {
      bool rocm = false,
      bool cuda = false,
      bool metal = false,
    }) => lophiusTorchFor(os, rocm: rocm, cuda: cuda, metal: metal);

    test('Linux', () {
      expect(of(HostOs.linux, rocm: true)!.label, 'ROCm');
      expect(of(HostOs.linux, rocm: true)!.index, contains('/rocm'));
      expect(of(HostOs.linux, cuda: true)!.label, 'CUDA');
      final cpu = of(HostOs.linux)!;
      expect((cpu.label, cpu.gpu), ('CPU', false));
    });

    test('Windows takes CUDA from its own index, and has no ROCm', () {
      expect(of(HostOs.windows, cuda: true)!.index, contains('/cu130'));
      expect(of(HostOs.windows, rocm: true)!.label, 'CPU');
    });

    test('a Mac: Metal, or nothing with an Intel processor', () {
      final m = of(HostOs.macos, metal: true)!;
      expect((m.label, m.index, m.gpu), ('Metal', null, true));
      expect(of(HostOs.macos), isNull);
    });
  });

  test('Python is looked for in the folders of each system', () {
    expect(
      lophiusPythonCandidates(HostOs.linux, const {}).first,
      '/usr/bin/python3',
    );
    expect(
      lophiusPythonCandidates(HostOs.macos, const {}).first,
      '/opt/homebrew/bin/python3',
    );
    expect(
      lophiusPythonCandidates(HostOs.windows, const {
        'LOCALAPPDATA': r'C:\L',
        'ProgramFiles': r'C:\P',
      }).take(2),
      [
        r'C:\L\Programs\Python\Python313\python.exe',
        r'C:\P\Python313\python.exe',
      ],
    );
    expect(lophiusPythonCandidates(HostOs.windows, const {}), isEmpty);
    for (final (v, ok) in [
      ('3.9', false),
      ('3.10', true),
      ('3.14', true),
      ('3.15', false),
      ('', false),
    ]) {
      expect(lophiusPythonFits(v), ok, reason: v);
    }
  });

  test('the installation is pinned and never goes through a shell', () {
    final paths = LophiusPaths('/h', os: HostOs.linux);
    final steps = lophiusInstallSteps(
      paths,
      systemPython: '/usr/bin/python3',
      torchIndex: 'https://x/whl',
    );
    expect(steps, hasLength(lophiusInstallStepCount));
    expect(steps.first.executable, '/usr/bin/python3');
    expect(steps[2].args, containsAllInOrder(['--index-url', 'https://x/whl']));
    expect(steps.last.args, containsAll(['lophius==1.0.0', 'panel==1.9.6']));
    for (final p in kLophiusPackages) {
      expect(p, matches(RegExp(r'^[a-z-]+==[0-9.]+$')));
    }
  });

  test('the notebook is valid, and a model name cannot leave its string', () {
    const text = LophiusNotebookText(
      intro: 'i',
      model: 'm',
      prompts: 'p',
      chat: 'c',
    );
    final nb =
        jsonDecode(lophiusNotebook('/m/a"); evil("', text))
            as Map<String, Object?>;
    final cells = (nb['cells']! as List).cast<Map<String, Object?>>();
    expect({for (final c in cells) c['id']}, hasLength(cells.length));
    expect(
      cells[3]['source'],
      'model = lophius.load("/m/a\\"); evil(\\"")\nmodel',
    );
  });

  test('why a program failed', () {
    expect(
      lophiusErrorOf(['ERROR: No matching distribution', '', '[notice] pip']),
      'ERROR: No matching distribution',
    );
    expect(lophiusErrorOf(['a', 'b ', '']), 'b');
    expect(lophiusErrorOf([]), isNull);
  });
}
