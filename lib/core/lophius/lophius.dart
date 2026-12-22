/// Lophius (https://github.com/p-e-w/lophius): a workbench for looking
/// inside a language model — its architecture, its vocabulary, what it
/// computes while it answers. Spec:
/// docs/superpowers/specs/2026-12-22-lophius-design.md.
///
/// Lophius is a Python library that draws its viewers in a Jupyter
/// notebook, so the app starts a JupyterLab of its own on the loopback and
/// opens the notebook in it.
///
/// The app never carries Lophius's code: it is AGPL-3.0 and the person
/// installs it, pinned to [kLophiusVersion], in a Python environment of its
/// own ([LophiusPaths.venv]). This file is pure Dart: where it lives, how
/// it is installed and the files the app writes for it.
library;

import 'dart:convert';

import 'package:path/path.dart' as p;

import '../heretic/heretic_install.dart' show TorchBuild, torchIndexFor;
import '../platform/host_os_kind.dart';

/// The release the app installs and speaks to.
const kLophiusVersion = '1.0.0';

/// The PyPI packages of the last step. JupyterLab is pinned to the newest
/// release that still runs on Python 3.10, the oldest Lophius accepts.
///
/// The libraries that draw the viewers are pinned to what Lophius 1.0.0 was
/// made with: it accepts newer ones, but with Panel 1.12 (2026-12-21) the
/// viewer of what a model computed stays empty («could not resolve type
/// '_TokenStrip1'»). Seen in WebKitGTK and in Chromium, 2026-12-22.
const kLophiusPackages = [
  'lophius==$kLophiusVersion',
  'jupyterlab==4.6.7',
  'panel==1.9.6',
  'panel-material-ui==0.14.2',
  'bokeh==3.9.2',
];

/// Where the notebook server listens, only on 127.0.0.1.
const kLophiusPort = 8899;

/// The model a first look starts from: 0.8 billion parameters, no gate on
/// Hugging Face, the one of Lophius's own tutorial.
const kLophiusFirstModel = 'Qwen/Qwen3.5-0.8B';

/// Where Lophius and its work live, under `~/ai/lophius` beside the other
/// engines.
class LophiusPaths {
  LophiusPaths(this.home, {required this.os, String? runtimeHome})
    : _p = os == HostOs.windows ? p.windows : p.posix,
      _runtimeHome = runtimeHome;

  final String home;
  final HostOs os;
  final p.Context _p;

  /// `XDG_RUNTIME_DIR` on Linux.
  final String? _runtimeHome;

  String get root => _p.join(home, 'ai', 'lophius');
  String get venv => _p.join(root, '.venv');
  String get python => os == HostOs.windows
      ? _p.join(venv, 'Scripts', 'python.exe')
      : _p.join(venv, 'bin', 'python');

  /// The notebooks: the only folder the server shows.
  String get notebooks => _p.join(root, 'notebooks');
  String get log => _p.join(root, 'lophius.log');

  /// The app's own start script ([lophiusServeScript]).
  String get serveScript => _p.join(root, 'app', 'serve.py');

  String get _jupyter => _p.join(root, 'app', 'jupyter');
  String get _ipython => _p.join(root, 'app', 'ipython');
  String get _settings => _p.join(_jupyter, 'lab', 'user-settings');
  String get themeFile => _p.join(
    _settings,
    '@jupyterlab',
    'apputils-extension',
    'themes.jupyterlab-settings',
  );
  String get noticesFile => _p.join(
    _settings,
    '@jupyterlab',
    'apputils-extension',
    'notification.jupyterlab-settings',
  );
  String get startupFile =>
      _p.join(_ipython, 'profile_default', 'startup', '00-brainiacplus.py');

  /// Where Jupyter keeps the keys of a running kernel. On Linux the
  /// session's own `/run/user/<uid>`, which the sandbox of the agent's
  /// commands hides: with those keys a command could run code outside it.
  String get runtime => os == HostOs.linux && _runtimeHome != null
      ? _p.join(_runtimeHome, 'brainiacplus-lophius')
      : _p.join(root, 'app', 'runtime');

  String notebookFor(String model) =>
      _p.join(notebooks, '${lophiusNotebookStem(model)}.ipynb');

  /// A Jupyter of its own: the person's configuration, settings and kernels
  /// are neither read nor written.
  Map<String, String> get environment => {
    'JUPYTER_CONFIG_DIR': _jupyter,
    'JUPYTER_DATA_DIR': _p.join(_jupyter, 'data'),
    'JUPYTER_RUNTIME_DIR': runtime,
    'JUPYTERLAB_SETTINGS_DIR': _settings,
    'JUPYTERLAB_WORKSPACES_DIR': _p.join(_jupyter, 'lab', 'workspaces'),
    'IPYTHONDIR': _ipython,
    'HF_HUB_DISABLE_TELEMETRY': '1',
    'PYTHONUNBUFFERED': '1',
    'PYTHONUTF8': '1',
    'NO_COLOR': '1',
  };
}

/// What the person typed, read as a model: a Hugging Face id
/// (`author/name`) or an absolute folder of [os]; null for neither.
String? parseLophiusModel(String text, HostOs os) {
  final t = text.trim();
  if (t.isEmpty || t.length > 1024) return null;
  if (RegExp(r'[\x00-\x1f\x7f]').hasMatch(t)) return null;
  final style = os == HostOs.windows ? p.windows : p.posix;
  if (style.isAbsolute(t)) {
    return style.split(t).contains('..') ? null : style.normalize(t);
  }
  if (!_hfId.hasMatch(t) || t.contains('--') || t.contains('..')) return null;
  return t;
}

/// Hugging Face's rule for a repository id.
final _hfId = RegExp(
  r'^[A-Za-z0-9](?:[A-Za-z0-9._-]{0,94}[A-Za-z0-9])?/'
  r'[A-Za-z0-9](?:[A-Za-z0-9._-]{0,94}[A-Za-z0-9])?$',
);

/// The notebook's file name for [model]: its last name, readable, and a
/// short mark of the whole id, so two models with one name keep a notebook
/// each. Safe on every file system.
String lophiusNotebookStem(String model) {
  final last = model
      .split(RegExp(r'[/\\]'))
      .lastWhere((s) => s.isNotEmpty, orElse: () => 'model');
  var name = last.replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '-');
  name = name.replaceAll(RegExp(r'^[.-]+|[.-]+$'), '');
  if (name.length > 60) name = name.substring(0, 60);
  // FNV-1a, 32 bits: stable across runs, unlike hashCode.
  var h = 0x811c9dc5;
  for (final b in utf8.encode(model)) {
    h = ((h ^ b) * 0x01000193) & 0xffffffff;
  }
  return '${name.isEmpty ? 'model' : name}-'
      '${h.toRadixString(16).padLeft(8, '0')}';
}

/// The page of [notebook] (a file name) on the server, signed in with
/// [token]. JupyterLab's single-document view: one notebook, no launcher.
Uri lophiusPageUrl(String notebook, String token) => Uri(
  scheme: 'http',
  host: '127.0.0.1',
  port: kLophiusPort,
  pathSegments: ['doc', 'tree', notebook],
  queryParameters: {'token': token},
);

// ── Installing ──────────────────────────────────────────────────────────

/// Which PyTorch a machine gets, and pip's index for it (null: PyPI).
class LophiusTorch {
  const LophiusTorch(this.label, this.index, {required this.gpu});

  /// «ROCm», «CUDA», «Metal», «CPU».
  final String label;
  final String? index;

  /// Lophius will use the graphics card, which the text model must leave.
  final bool gpu;
}

/// PyTorch for [os] and what its card runs; null where PyTorch has no
/// build any more (a Mac with an Intel processor).
///
/// PyPI's wheels are built with CUDA on Linux, with Metal on a Mac and for
/// the processor alone on Windows, where CUDA needs PyTorch's own index.
LophiusTorch? lophiusTorchFor(
  HostOs os, {
  required bool rocm,
  required bool cuda,
  required bool metal,
  String? rocmLabel,
}) {
  if (os == HostOs.macos) {
    return metal ? const LophiusTorch('Metal', null, gpu: true) : null;
  }
  if (cuda) {
    return LophiusTorch(
      'CUDA',
      os == HostOs.windows
          ? 'https://download.pytorch.org/whl/cu130'
          : torchIndexFor(TorchBuild.cuda),
      gpu: true,
    );
  }
  if (rocm && os == HostOs.linux) {
    return LophiusTorch(
      'ROCm',
      torchIndexFor(TorchBuild.rocm, rocmLabel: rocmLabel),
      gpu: true,
    );
  }
  return LophiusTorch('CPU', torchIndexFor(TorchBuild.cpu), gpu: false);
}

/// Python for the environment, in the order it is looked for: the system's
/// folders, never the person's PATH. The versions Lophius declares.
List<String> lophiusPythonCandidates(HostOs os, Map<String, String> env) {
  const minors = [13, 12, 14, 11, 10];
  switch (os) {
    case HostOs.windows:
      final local = env['LOCALAPPDATA'];
      final programs = env['ProgramFiles'];
      return [
        for (final m in minors) ...[
          if (local != null && local.isNotEmpty)
            '$local\\Programs\\Python\\Python3$m\\python.exe',
          if (programs != null && programs.isNotEmpty)
            '$programs\\Python3$m\\python.exe',
        ],
      ];
    case HostOs.macos:
      return [
        for (final dir in const ['/opt/homebrew/bin', '/usr/local/bin']) ...[
          '$dir/python3',
          for (final m in minors) '$dir/python3.$m',
        ],
        '/usr/bin/python3',
      ];
    default:
      return [
        for (final dir in const ['/usr/bin', '/usr/local/bin']) ...[
          '$dir/python3',
          for (final m in minors) '$dir/python3.$m',
        ],
      ];
  }
}

/// Prints «3.13»: asked of every candidate before it is used.
const lophiusVersionProbe = [
  '-I',
  '-c',
  'import sys; print("%d.%d" % sys.version_info[:2])',
];

/// Whether Lophius runs on the Python that answered [version].
bool lophiusPythonFits(String version) {
  final m = RegExp(r'^3\.(\d+)$').firstMatch(version.trim());
  final minor = m == null ? null : int.parse(m[1]!);
  return minor != null && minor >= 10 && minor <= 14;
}

/// One program of the installation, as an argument list: no shell.
typedef LophiusStep = ({String executable, List<String> args});

/// The environment, its pip, PyTorch, then Lophius and JupyterLab. Run
/// again, pip keeps what is already there.
List<LophiusStep> lophiusInstallSteps(
  LophiusPaths paths, {
  required String systemPython,
  required String? torchIndex,
}) {
  LophiusStep pip(List<String> args) => (
    executable: paths.python,
    args: ['-I', '-m', 'pip', 'install', '--no-input', ...args],
  );
  return [
    (executable: systemPython, args: ['-I', '-m', 'venv', paths.venv]),
    pip(['--upgrade', 'pip']),
    pip([
      'torch',
      'torchvision',
      if (torchIndex != null) ...['--index-url', torchIndex],
    ]),
    pip(kLophiusPackages),
  ];
}

const lophiusInstallStepCount = 4;

/// Prints Lophius's version from its environment, without importing it
/// (importing it loads PyTorch).
const lophiusInstalledProbe = [
  '-I',
  '-c',
  'import importlib.metadata as m; m.version("jupyterlab"); '
      'print(m.version("lophius"))',
];

// ── The files the app writes ────────────────────────────────────────────

/// Starts JupyterLab. The order (port, folder, token) is one JSON line on
/// stdin, so the token is in no argument, no environment and no file; and
/// stdin stays open as long as the app wants the server. When it closes —
/// «Chiudi», or the app gone in whatever way — the server and its kernels
/// end, and the card is free. The same on every system.
const lophiusServeScript = r'''
# GENERATED by BrainiacPlus: rewritten at every start.
import json
import os
import sys
import threading


def main():
    order = json.loads(sys.stdin.readline())

    # The app's end stays on a descriptor of its own, and stdin becomes an
    # empty file. On Windows a library that looks at stdin while it loads
    # (NumPy's do) waits for as long as another thread is reading it.
    app = os.dup(0)
    nothing = os.open(os.devnull, os.O_RDONLY)
    os.dup2(nothing, 0)
    os.close(nothing)

    from jupyter_server.serverapp import ServerApp
    from jupyterlab.labapp import LabApp

    # Both files hold the token.
    ServerApp.write_server_info_file = lambda self: None
    ServerApp.write_browser_open_files = lambda self: None

    argv = [
        "--ServerApp.ip=127.0.0.1",
        "--ServerApp.port=%d" % int(order["port"]),
        "--ServerApp.port_retries=0",
        "--ServerApp.open_browser=False",
        "--ServerApp.root_dir=" + order["root"],
        "--ServerApp.terminals_enabled=False",
        "--LabApp.news_url=None",
        "--LabApp.check_for_updates_class="
        "jupyterlab.handlers.announcements.NeverCheckForUpdate",
        "--LabApp.extension_manager=readonly",
        "--IdentityProvider.token=" + order["token"],
    ]
    if order.get("allow_root"):
        argv.append("--allow-root")

    def until_the_app_leaves():
        try:
            while os.read(app, 4096):
                pass
        except Exception:
            pass
        server = ServerApp._instance
        if server is None or getattr(server, "io_loop", None) is None:
            os._exit(0)
        last = threading.Timer(15, os._exit, args=(0,))
        last.daemon = True
        last.start()
        server.stop()

    threading.Thread(target=until_the_app_leaves, daemon=True).start()
    LabApp.launch_instance(argv=argv)


if __name__ == "__main__":
    main()
''';

/// Run by every kernel before the first cell. Lophius looks for a dark
/// theme in `~/.jupyter`, which this Jupyter does not use; and it finds its
/// batch size by filling the card until memory runs out, so the kernel is
/// kept from the last tenth: a full card has frozen the whole PC
/// (2026-12-21).
const lophiusStartupScript = '''
# GENERATED by BrainiacPlus: rewritten at every start.
import warnings

# The libraries' own typos, in red over the first answer.
warnings.filterwarnings("ignore", category=SyntaxWarning)
del warnings
try:
    import jupyter_dark_detect

    jupyter_dark_detect.is_dark = lambda: True
except Exception:
    pass
try:
    import torch

    if torch.cuda.is_available():
        for _card in range(torch.cuda.device_count()):
            torch.cuda.set_per_process_memory_fraction(0.9, _card)
        del _card
except Exception:
    pass
''';

const lophiusThemeSettings = '{"theme": "JupyterLab Dark"}\n';

/// No news, no update check, and no question about them.
const lophiusNoticesSettings =
    '{"fetchNews": "false", "checkForUpdates": false}\n';

/// The words of a new notebook, in the person's language.
class LophiusNotebookText {
  const LophiusNotebookText({
    required this.intro,
    required this.model,
    required this.prompts,
    required this.chat,
  });

  final String intro;
  final String model;
  final String prompts;
  final String chat;
}

/// A first notebook on [model]: the model's viewer, two prompts with what
/// the model computed on them, the chat. The person's from then on: the app
/// never writes over it.
String lophiusNotebook(String model, LophiusNotebookText text) {
  // A JSON string is a Python string too.
  final name = jsonEncode(model);
  var n = 0;
  Map<String, Object?> markdown(String source) => {
    'cell_type': 'markdown',
    'id': 'bp-${n++}',
    'metadata': const <String, Object?>{},
    'source': source,
  };
  Map<String, Object?> code(String source) => {
    'cell_type': 'code',
    'id': 'bp-${n++}',
    'execution_count': null,
    'metadata': const <String, Object?>{},
    'outputs': const <Object?>[],
    'source': source,
  };
  return const JsonEncoder.withIndent(' ').convert({
    'nbformat': 4,
    'nbformat_minor': 5,
    'metadata': {
      'kernelspec': {
        'name': 'python3',
        'display_name': 'Python 3',
        'language': 'python',
      },
    },
    'cells': [
      markdown(text.intro),
      code('import lophius\n\nlophius.init()'),
      markdown(text.model),
      code('model = lophius.load($name)\nmodel'),
      markdown(text.prompts),
      code(
        'prompts = lophius.load_prompts([\n'
        '    "Why is the sky blue?",\n'
        '    "Perché il cielo è blu?",\n'
        '])\n'
        'output = model(prompts)\n'
        'output',
      ),
      markdown(text.chat),
      code('model.chat'),
    ],
  });
}

/// The line of [lines] that says why a program failed: the last one that
/// names an error, else the last that says anything.
String? lophiusErrorOf(List<String> lines) {
  String? last;
  for (final raw in lines.reversed) {
    final l = raw.trim();
    if (l.isEmpty || l.startsWith('[notice]')) continue;
    last ??= l;
    if (RegExp(r'error|errno|exception', caseSensitive: false).hasMatch(l)) {
      return l;
    }
  }
  return last;
}
