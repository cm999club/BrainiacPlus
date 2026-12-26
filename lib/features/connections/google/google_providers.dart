import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/google/google_health.dart';
import '../../../core/google/google_workspace.dart';
import '../../../core/platform/user_home.dart';
import '../../ai_assistant/mcp/mcp_launch_path.dart';
import '../../settings/providers/extended_settings_provider.dart';

/// The home whose `~/.brainiac/google` the card reads. A seam for the tests.
final googleHomeProvider = Provider<String>((ref) => userHomeDir() ?? '');

/// Where the Google part stands, read from the files of
/// `~/.brainiac/google` and from the settings: no client yet, a client but
/// no sign-in, signed in.
enum GoogleStep { noClient, signIn, ready }

/// The step, re-read on [ref.invalidate] (after a save, a sign-in, a
/// sign-out). Only file checks: no network, no process.
final googleStepProvider = Provider.autoDispose<GoogleStep>((ref) {
  final store = GoogleStore(ref.watch(googleHomeProvider));
  if (!store.hasClient) return GoogleStep.noClient;
  final hasServer = ref.watch(
    extendedSettingsProvider.select(
      (s) => s.mcpServers.any((m) => m.name == kGoogleMcpServerName),
    ),
  );
  return hasServer && store.signedIn ? GoogleStep.ready : GoogleStep.signIn;
});

/// The system's «open a file» for the client JSON: the path, or null when
/// the person closes it. A seam for the tests.
final googlePickClientFileProvider =
    Provider<Future<String?> Function(String title)>(
      (_) => (title) async {
        final result = await FilePicker.platform.pickFiles(
          dialogTitle: title,
          type: FileType.custom,
          allowedExtensions: const ['json'],
          withData: false,
        );
        return result?.files.singleOrNull?.path;
      },
    );

/// Whether `uvx`, which starts the suite's server, is on this computer. The
/// same search the server's start makes, on every system.
final googleUvReadyProvider = Provider.autoDispose<bool>(
  (_) => findMcpCommand('uvx'),
);

/// One check of the access and of the services, with its own connection.
final googleHealthRunnerProvider =
    Provider<Future<GoogleHealth> Function(Set<GoogleService> services)>((ref) {
      final home = ref.watch(googleHomeProvider);
      return (services) async {
        final check = GoogleHealthCheck(home: home);
        try {
          return await check.run(services);
        } finally {
          check.close();
        }
      };
    });

/// What Google said last, and whether it is being asked now. In memory only.
typedef GoogleHealthState = ({GoogleHealth? health, bool busy});

/// The last check. The page asks when it opens signed in, at most once every
/// [freshFor], and on «Controlla»; the menu beside it only reads this, so it
/// never goes to the network by itself.
class GoogleHealthNotifier extends StateNotifier<GoogleHealthState> {
  GoogleHealthNotifier(this._run) : super((health: null, busy: false));

  final Future<GoogleHealth> Function(Set<GoogleService>) _run;
  static const freshFor = Duration(minutes: 10);

  /// Raised by [forget]: an answer that left before it is not kept.
  int _round = 0;

  Future<void> check(Set<GoogleService> services, {bool force = true}) async {
    if (state.busy) return;
    final last = state.health?.checkedAt;
    if (!force &&
        last != null &&
        DateTime.now().difference(last).abs() < freshFor) {
      return;
    }
    final round = _round;
    state = (health: state.health, busy: true);
    GoogleHealth? health;
    try {
      health = await _run(services);
    } on Object {
      health = GoogleHealth(GoogleAccess.offline, checkedAt: DateTime.now());
    }
    if (!mounted || round != _round) return;
    state = (health: health, busy: false);
  }

  /// After a sign-in or a sign-out the old answer is about another access.
  void forget() {
    _round++;
    state = (health: null, busy: false);
  }
}

final googleHealthProvider =
    StateNotifierProvider<GoogleHealthNotifier, GoogleHealthState>(
      (ref) => GoogleHealthNotifier(ref.watch(googleHealthRunnerProvider)),
    );
