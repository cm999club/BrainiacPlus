/// Heretic, live check: the app's [HereticController] drives the real
/// Heretic, end to end, on a small model: a search with no one at the
/// keyboard, the trials read from its journal, then the first trial of the
/// Pareto front saved as a merged model.
///
/// Skipped unless `HERETIC_LIVE=1`:
///
///   HERETIC_LIVE=1 HERETIC_LIVE_MODEL=Qwen/Qwen3-0.6B \
///     flutter test test/live/heretic_live_check_test.dart
///
/// It works in a temporary home: `HERETIC_LIVE_VENV` is the Python
/// environment with Heretic (default `~/ai/heretic/.venv`, the one the card
/// installs), linked in. `HERETIC_LIVE_TRIALS` (default 4) trials;
/// `HERETIC_LIVE_EXTRA` is TOML added to the configuration the app writes
/// (in the cloud, where Hugging Face's datasets are out of reach, local
/// prompt files; on the workstation nothing). With a GPU, start it with the
/// GPU free: Heretic loads the model there.
@Tags(['live'])
library;

import 'dart:io';

import 'package:brainiac_plus/core/heretic/heretic_job.dart';
import 'package:brainiac_plus/core/heretic/heretic_progress.dart';
import 'package:brainiac_plus/core/heretic/io/heretic_process.dart';
import 'package:brainiac_plus/features/settings/providers/heretic_controller.dart';
import 'package:flutter_test/flutter_test.dart';

final _env = Platform.environment;
final _live = _env['HERETIC_LIVE'] == '1';

/// The real launcher, with [extra] added to every configuration it is
/// pointed at.
class _ExtraTomlLauncher extends SystemHereticLauncher {
  const _ExtraTomlLauncher(this.extra);

  final String extra;

  @override
  Future<HereticRun> start(
    String executable,
    List<String> args, {
    String? workingDirectory,
    Map<String, String>? environment,
  }) async {
    final config = environment?['HERETIC_CONFIG_FILE'];
    if (config != null && extra.isNotEmpty) {
      await File(config).writeAsString('\n$extra\n', mode: FileMode.append);
    }
    return super.start(
      executable,
      args,
      workingDirectory: workingDirectory,
      environment: environment,
    );
  }
}

void main() {
  test(
    'Heretic, searched and saved by the app',
    skip: _live ? null : 'HERETIC_LIVE=1 to run',
    timeout: const Timeout(Duration(hours: 2)),
    () async {
      final home = Directory.systemTemp.createTempSync('bp-heretic-live');
      addTearDown(() => home.deleteSync(recursive: true));
      final venv =
          _env['HERETIC_LIVE_VENV'] ?? '${_env['HOME']}/ai/heretic/.venv';
      final paths = HereticPaths(home.path);
      Directory(paths.root).createSync(recursive: true);
      Link(paths.venv).createSync(venv);

      final model = HereticModelRef.parse(
        _env['HERETIC_LIVE_MODEL'] ?? 'Qwen/Qwen3-0.6B',
      )!;
      final controller = HereticController(
        launcher: _ExtraTomlLauncher(_env['HERETIC_LIVE_EXTRA'] ?? ''),
        paths: paths,
      );
      addTearDown(controller.dispose);

      await controller.refresh(model: model);
      expect(controller.state.installedVersion, kHereticVersion);

      final searched = await controller.search(
        HereticRequest(
          model: model,
          trials: int.parse(_env['HERETIC_LIVE_TRIALS'] ?? '4'),
        ),
        resume: false,
      );
      expect(
        searched.kind,
        HereticOutcomeKind.searchDone,
        reason: controller.state.tail.join('\n'),
      );
      final study = controller.state.study!;
      expect(study.finished, isTrue);
      expect(study.paretoFront, isNotEmpty);

      final saved = await controller.save(0);
      expect(
        saved.kind,
        HereticOutcomeKind.saved,
        reason: controller.state.tail.join('\n'),
      );
      expect(controller.state.progress.stage, HereticStage.saved);
      expect(
        controller.state.progress.restoredTrial,
        study.paretoFront.first.index,
      );
      expect(File('${paths.modelDir(model)}/config.json').existsSync(), isTrue);

      // The choice is cleared: a later «continue» would not save again.
      await controller.refresh(model: model);
      expect(
        controller.state.study!.settingsJson,
        contains('"trial_index":null'),
      );
    },
  );
}
