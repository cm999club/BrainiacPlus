/// Lophius, live check: the app's [LophiusController] drives the real
/// Lophius: the notebook server started, its page behind the token, the
/// whole notebook run on a model, the server closed with nothing left.
///
/// Skipped unless `LOPHIUS_LIVE=1`:
///
///   LOPHIUS_LIVE=1 LOPHIUS_LIVE_MODEL=/path/of/a/small/model \
///     flutter test test/live/lophius_live_check_test.dart
///
/// It works in a temporary home: `LOPHIUS_LIVE_VENV` is the environment with
/// Lophius (default `~/ai/lophius/.venv`, the one the card installs), linked
/// in. Without `LOPHIUS_LIVE_MODEL`, the tutorial's model, downloaded from
/// Hugging Face. With a GPU, start it with the GPU free.
@Tags(['live'])
library;

import 'dart:io';

import 'package:brainiac_plus/core/lophius/lophius.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/lophius_live.dart';

void main() {
  final env = Platform.environment;
  test(
    'the notebook runs from top to bottom, then Lophius closes',
    () async {
      final home = Directory.systemTemp.createTempSync('lophius_live');
      addTearDown(() => home.deleteSync(recursive: true));
      final c = liveLophius(home.path);
      addTearDown(c.dispose);
      final venv =
          env['LOPHIUS_LIVE_VENV'] ?? '${env['HOME']}/ai/lophius/.venv';
      Directory(c.paths.root).createSync(recursive: true);
      Link(c.paths.venv).createSync(venv);
      await c.refresh();
      expect(c.state.installedVersion, kLophiusVersion);
      await checkLophiusOpens(
        c,
        env['LOPHIUS_LIVE_MODEL'] ?? kLophiusFirstModel,
        cells: 4,
      );
    },
    timeout: const Timeout(Duration(minutes: 15)),
    skip: env['LOPHIUS_LIVE'] == '1' ? false : 'LOPHIUS_LIVE=1',
  );
}
