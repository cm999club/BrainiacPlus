import 'package:brainiac_plus/core/heretic/heretic_install.dart';
import 'package:brainiac_plus/core/heretic/heretic_job.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const paths = HereticPaths('/home/u');

  group('HereticModelRef.parse', () {
    test('a Hugging Face id', () {
      final m = HereticModelRef.parse(' Qwen/Qwen3-4B-Instruct-2507 ')!;
      expect(m.id, 'Qwen/Qwen3-4B-Instruct-2507');
      expect(m.local, isFalse);
      expect(m.slug, 'qwen--qwen3-4b-instruct-2507');
    });

    test('an absolute folder', () {
      final m = HereticModelRef.parse('/data/models/My Model/')!;
      expect(m.local, isTrue);
      expect(m.id, '/data/models/My Model');
      expect(m.slug, 'my-model');
    });

    test('refuses what is neither', () {
      for (final bad in [
        '',
        'qwen3',
        'a/b/c',
        '-a/b',
        'a/b-',
        'a--b/c',
        'a/../b',
        '/data/../etc',
        'relative/../x',
        'Qwen/Qwen3"\nmodel = "x',
        'a/b\u0000',
        'hf.co/a/b',
        '~/models/x',
      ]) {
        expect(HereticModelRef.parse(bad), isNull, reason: bad);
      }
    });
  });

  test('the checkpoint name is Heretic\'s', () {
    // main.py: c if c.isalnum() or c in "_-" else "--".
    expect(hereticCheckpointStem('/tmp/tinymodel'), '--tmp--tinymodel');
    expect(hereticCheckpointStem('Qwen/Qwen3-4B.v2'), 'Qwen--Qwen3-4B--v2');
    final m = HereticModelRef.parse('/tmp/tinymodel')!;
    expect(
      paths.journalFile(m),
      '/home/u/ai/heretic/jobs/tinymodel/checkpoints/--tmp--tinymodel.jsonl',
    );
  });

  test('the search configuration answers every question', () {
    final m = HereticModelRef.parse('Qwen/Qwen3-4B')!;
    final toml = hereticSearchConfig(
      HereticRequest(model: m, trials: 50, fourBit: true),
      paths,
      resume: false,
    );
    expect(toml, contains('model = "Qwen/Qwen3-4B"'));
    expect(toml, contains('n_trials = 50'));
    expect(toml, contains('quantization = "bnb_4bit"'));
    expect(toml, contains('checkpoint_action = "restart"'));
    expect(toml, contains('export_strategy = "merge"'));
    expect(
      toml,
      contains(
        'study_checkpoint_dir = "/home/u/ai/heretic/jobs/qwen--qwen3-4b/checkpoints"',
      ),
    );
    // The trial is chosen later, in the journal.
    expect(toml, isNot(contains('trial_index')));
    expect(
      hereticSearchConfig(HereticRequest(model: m), paths, resume: true),
      contains('checkpoint_action = "continue"'),
    );
  });

  test('the export configuration continues and saves to the job folder', () {
    final m = HereticModelRef.parse('/srv/m/x')!;
    final toml = hereticExportConfig(m, paths);
    expect(toml, contains('checkpoint_action = "continue"'));
    expect(
      toml,
      contains('save_directory = "/home/u/ai/heretic/models/x-heretic"'),
    );
  });

  test('TOML strings are escaped and control characters refused', () {
    expect(tomlString(r'a"b\c'), r'"a\"b\\c"');
    expect(() => tomlString('a\nb'), throwsArgumentError);
  });

  group('installation', () {
    test('PyTorch for the machine', () {
      expect(
        torchIndexFor(TorchBuild.rocm, rocmLabel: 'ROCm 7.2'),
        'https://download.pytorch.org/whl/rocm7.2',
      );
      expect(
        torchIndexFor(TorchBuild.rocm),
        'https://download.pytorch.org/whl/rocm$fallbackRocm',
      );
      expect(torchIndexFor(TorchBuild.cuda), isNull);
      expect(
        torchIndexFor(TorchBuild.cpu),
        'https://download.pytorch.org/whl/cpu',
      );
    });

    test('the steps, pinned to the last release', () {
      final steps = hereticInstallSteps(
        paths,
        systemPython: '/usr/bin/python3',
        torchIndex: 'https://download.pytorch.org/whl/rocm7.2',
      );
      expect(steps.map((s) => s.toString()), [
        '/usr/bin/python3 -m venv /home/u/ai/heretic/.venv',
        '/home/u/ai/heretic/.venv/bin/python -m pip install --upgrade pip',
        '/home/u/ai/heretic/.venv/bin/python -m pip install torch torchvision '
            '--index-url https://download.pytorch.org/whl/rocm7.2',
        '/home/u/ai/heretic/.venv/bin/python -m pip install heretic-llm==2.1.0',
      ]);
    });
  });
}
