/// The app's [LophiusController] on the real machine: for the live check
/// (test/live/) and for the Mac and Windows runners.
library;

import 'dart:io';

import 'package:brainiac_plus/core/lophius/io/lophius_process.dart';
import 'package:brainiac_plus/core/lophius/lophius.dart';
import 'package:brainiac_plus/core/platform/host_os.dart';
import 'package:brainiac_plus/features/settings/providers/lophius_controller.dart';
import 'package:flutter_test/flutter_test.dart';

/// The real machine, with [python] in the place of the first Python the app
/// looks for: a runner keeps its own in a folder no person has.
class _WithPython extends SystemLophiusMachine {
  const _WithPython(this.python, this.first);

  final String python;
  final String first;

  @override
  Future<bool> exists(String path) async =>
      path == first || await super.exists(path);

  @override
  Future<String?> ask(String executable, List<String> args) =>
      super.ask(executable == first ? python : executable, args);

  @override
  Future<LophiusRun> start(
    String executable,
    List<String> args, {
    Map<String, String>? environment,
    String? workingDirectory,
    String? input,
  }) => super.start(
    executable == first ? python : executable,
    args,
    environment: environment,
    workingDirectory: workingDirectory,
    input: input,
  );
}

LophiusController liveLophius(String home, {String? python}) {
  final os = hostOsFrom(Platform.operatingSystem);
  final env = {...Platform.environment};
  if (os == HostOs.windows) env['LOCALAPPDATA'] ??= home;
  return LophiusController(
    machine: python == null
        ? const SystemLophiusMachine()
        : _WithPython(python, lophiusPythonCandidates(os, env).first),
    paths: LophiusPaths(home, os: os),
    environment: env,
    card: (body, {required cancelled}) => body(),
    // Containers run the tests as root, which Jupyter refuses.
    allowRoot: Platform.isLinux && env['HOME'] == '/root',
  );
}

/// Runs the notebook's first cells in a kernel of the environment, with the
/// app's startup file: [cells] code cells, errors fail.
const _runCells = '''
import sys, nbformat
from nbclient import NotebookClient
nb = nbformat.read(sys.argv[1], 4)
n = int(sys.argv[2])
code = [c for c in nb.cells if c.cell_type == "code"][:n]
code.insert(1, nbformat.v4.new_code_cell(
    "import jupyter_dark_detect; assert jupyter_dark_detect.is_dark()"))
nb.cells = code
NotebookClient(nb, timeout=600, kernel_name="python3").execute()
print("CELLS OK")
''';

/// Opens Lophius on [model], reads its page, runs [cells] of the notebook
/// and closes it.
Future<void> checkLophiusOpens(
  LophiusController c,
  String model, {
  required int cells,
}) async {
  final page = await c.open(
    model,
    text: const LophiusNotebookText(
      intro: '# Dentro un modello',
      model: '## Il modello',
      prompts: '## Cosa calcola',
      chat: '## La chat',
    ),
    usesCard: false,
  );
  final log = File(c.paths.log);
  String tail() => log.existsSync() ? log.readAsStringSync() : 'no log';
  expect(page, isNotNull, reason: '${c.state.last?.detail}\n${tail()}');

  final client = HttpClient();
  Future<(int, String)> get(Uri u) async {
    final r = await (await client.getUrl(u)).close();
    final body = await r
        .transform(const SystemEncoding().decoder)
        .join()
        .catchError((_) => '');
    return (r.statusCode, body);
  }

  final token = page!.queryParameters['token']!;
  final contents = page.replace(path: '/api/contents');
  expect((await get(contents)).$1, 200);
  // Without the token nobody reads it.
  expect(
    (await get(Uri.parse('http://127.0.0.1:$kLophiusPort/api/contents'))).$1,
    403,
  );
  expect((await get(page)).$1, 200);
  client.close(force: true);

  final run = await Process.run(c.paths.python, [
    '-I',
    '-c',
    _runCells,
    c.paths.notebookFor(model),
    '$cells',
  ], environment: c.paths.environment);
  expect('${run.stdout}', contains('CELLS OK'), reason: '${run.stderr}');

  c.close();
  for (var i = 0; i < 400 && c.state.busy; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  expect(c.state.busy, isFalse);
  expect(c.state.last, isNull, reason: '${c.state.last?.detail}');
  expect(await const SystemLophiusMachine().portFree(kLophiusPort), isTrue);
  expect(tail(), isNot(contains(token)));
}

/// Installs the real packages in [home], then [checkLophiusOpens] on the
/// first cell: the one that loads Lophius and PyTorch.
Future<void> checkLophiusInstallsAndOpens(
  String home, {
  required String python,
}) async {
  final c = liveLophius(home, python: python);
  final torch = lophiusTorchFor(
    hostOsFrom(Platform.operatingSystem),
    rocm: false,
    cuda: false,
    metal: Platform.isMacOS,
  )!;
  await c.install(torch);
  expect(
    c.state.last!.kind,
    LophiusOutcomeKind.installed,
    reason: c.state.last!.detail,
  );
  expect(c.state.installedVersion, kLophiusVersion);
  await checkLophiusOpens(c, kLophiusFirstModel, cells: 1);
  c.dispose();
}
