import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../local_services/io/service_kit_machine.dart';
import '../../local_services/service_kit.dart';
import '../../platform/docker_locator.dart';
import '../../platform/host_os_kind.dart';
import '../../platform/package_service.dart';
import '../../platform/system_installer.dart';
import '../../services/ollama_install.dart';
import '../../services/process_runner.dart';
import '../setup_files.dart';
import '../setup_plan.dart';
import '../setup_scripts.dart';
import 'setup_process.dart';
import 'zip_entry.dart';

/// Where a service stands on this machine.
enum SetupPresence {
  absent,

  /// It is there and does not answer, or lacks a model.
  off,

  /// It answers (for the voice: every piece is in place).
  ready,
}

/// What the person still has to do after an install that went well.
enum SetupNote {
  /// Linux: the group «docker» counts from the next login.
  dockerLogin,

  /// Docker Desktop is there but its engine does not answer yet: it waits
  /// for its terms to be accepted, or Windows for a restart.
  dockerDesktop,

  /// Comfy Desktop finishes in its own window, with port 8188.
  comfyDesktop,
}

/// Told as an install goes on: which phase, how far (0 to 1, null when the
/// tool does not say).
typedef SetupReport = void Function(SetupStep step, [double? fraction]);

/// Installs the services of the first run on this machine: the hands of
/// setup_plan.dart. Fixed argument lists, never a shell with a composed
/// line; every download checked against its SHA-256 before it is used; no
/// file of the person rewritten, no link followed on the way.
class SetupMachine {
  SetupMachine({
    required this.home,
    required this.asset,
    HostOs? os,
    bool? arm,
    Map<String, String>? environment,
    SetupProcessRunner run = runSetupProcess,
    SetupFetcher fetch = fetchSetupFile,
    bool Function(String path)? isFile,
    Future<String?> Function(Uri url)? get,
    SystemInstaller? installer,
    ServiceKitMachine? kit,
    this.pause = const Duration(seconds: 2),
  }) : os = os ?? hostOsFrom(Platform.operatingSystem),
       arm = arm ?? _isArm(),
       _env = environment ?? Platform.environment,
       _run = run,
       _fetch = fetch,
       _isFile = isFile ?? ((f) => File(f).existsSync()),
       _get = get ?? _httpGet,
       _installer = installer ?? SystemInstaller(os: os),
       _kit =
           kit ??
           ServiceKitMachine(
             home: home,
             os: os ?? hostOsFrom(Platform.operatingSystem),
             runner: const KillOnTimeoutProcessRunner(),
           );

  final String home;
  final HostOs os;
  final bool arm;

  /// Reads a file of `assets/setup/`.
  final Future<String> Function(String name) asset;

  /// Between two looks at something that is starting.
  final Duration pause;

  final Map<String, String> _env;
  final SetupProcessRunner _run;
  final SetupFetcher _fetch;
  final bool Function(String path) _isFile;

  /// The body at a loopback address, null when nothing answers there.
  final Future<String?> Function(Uri url) _get;
  final SystemInstaller _installer;
  final ServiceKitMachine _kit;

  static bool _isArm() => switch (Abi.current()) {
    Abi.linuxArm64 || Abi.macosArm64 || Abi.windowsArm64 => true,
    _ => false,
  };

  // ---------------------------------------------------------------- places

  String _in(String relative) => p.joinAll([home, ...relative.split('/')]);

  String get voiceDir => _in('ai/voice');
  String get ds4Dir => _in('ai/ds4');
  String get comfyComposeFile => _in('ai/compose/comfy.yml');

  String get _venvPython => os == HostOs.windows
      ? p.join(voiceDir, 'venv', 'Scripts', 'python.exe')
      : p.join(voiceDir, 'venv', 'bin', 'python');

  String? get _docker {
    for (final c in dockerCandidates(os: os, env: _env)) {
      if (_isFile(c)) return c;
    }
    return null;
  }

  /// The Comfy Desktop app of a Mac, where the first run puts it.
  List<String> get _comfyMacApps => [
    '/Applications/Comfy Desktop.app',
    '$home/Applications/Comfy Desktop.app',
  ];

  // ----------------------------------------------------------------- facts

  /// The facts of the plan: the hardware from the caller, the tools read
  /// here.
  SetupFacts facts({
    int? ramBytes,
    SetupGpu gpu = SetupGpu.none,
    String? gfx,
    int? vramBytes,
  }) {
    final linux = os == HostOs.linux;
    bool any(List<String> paths) => paths.any(_isFile);
    return SetupFacts(
      os: os,
      arm: arm,
      ramBytes: ramBytes,
      gpu: gpu,
      gfx: gfx,
      vramBytes: vramBytes,
      hasApt: linux && any(['/usr/bin/apt-get']) && any(['/usr/bin/pkexec']),
      hasWinget:
          os == HostOs.windows &&
          _installer.unavailableReason(_installer.recipeFor(['docker'])!) ==
              null,
      hasBrew:
          os == HostOs.macos &&
          _installer.unavailableReason(_installer.recipeFor(['docker'])!) ==
              null,
      hasDocker: _docker != null,
      hasMake: any(['/usr/bin/make']) && any(['/usr/bin/cc', '/usr/bin/gcc']),
      hasNvcc: any(['/usr/local/cuda/bin/nvcc', '/usr/bin/nvcc']),
      hasHipcc: any(['/opt/rocm/bin/hipcc', '/usr/bin/hipcc']),
      hasXcodeTools: any([
        '/Library/Developer/CommandLineTools/usr/bin/clang',
        '/Applications/Xcode.app/Contents/Developer/usr/bin/make',
      ]),
      hasNvidiaDocker: any([
        '/usr/bin/nvidia-ctk',
        '/usr/bin/nvidia-container-runtime',
      ]),
      hasRecorder:
          any([
            '/usr/bin/pw-record',
            '/usr/bin/parecord',
            '/usr/bin/arecord',
          ]) &&
          any(['/usr/bin/pw-play', '/usr/bin/paplay', '/usr/bin/aplay']) &&
          any(['/usr/bin/pactl']),
    );
  }

  /// Where [service] stands. [voiceReady] comes from who knows the voice's
  /// pieces.
  Future<SetupPresence> presence(
    SetupService service, {
    bool voiceReady = false,
  }) async {
    if (service == SetupService.voice) {
      return voiceReady ? SetupPresence.ready : SetupPresence.absent;
    }
    if (await _answers(_probeOf(service))) {
      // An Ollama without models answers, and can't say a word.
      return service != SetupService.ollama || await ollamaHasModels()
          ? SetupPresence.ready
          : SetupPresence.off;
    }
    final there = switch (service) {
      SetupService.ollama => isOllamaInstalled(
        environment: _env,
        isFile: _isFile,
        os: os,
      ),
      SetupService.comfyui => switch (os) {
        HostOs.linux => _isFile(comfyComposeFile),
        HostOs.macos => _comfyMacApps.any(
          (a) => _isFile('$a/Contents/Info.plist'),
        ),
        _ => false,
      },
      SetupService.ds4 =>
        _isFile(p.join(ds4Dir, 'ds4-server')) &&
            _isFile(_in('ai/scripts/ds4ctl')),
      SetupService.searxng => _isFile(_kit.composeFile(KitService.searxng)),
      SetupService.n8n => _isFile(_kit.composeFile(KitService.n8n)),
      SetupService.voice => false,
    };
    return there ? SetupPresence.off : SetupPresence.absent;
  }

  /// Whether the Ollama that answers has at least one model.
  Future<bool> ollamaHasModels() async {
    final body = await _get(Uri.parse('http://127.0.0.1:11434/api/tags'));
    if (body == null) return false;
    try {
      final json = jsonDecode(body);
      final models = json is Map ? json['models'] : null;
      return models is List && models.isNotEmpty;
    } on FormatException {
      return false;
    }
  }

  static Uri _probeOf(SetupService service) => Uri.parse(switch (service) {
    SetupService.ollama => 'http://127.0.0.1:11434/api/version',
    SetupService.comfyui => 'http://127.0.0.1:8188/system_stats',
    SetupService.ds4 => 'http://127.0.0.1:8000/v1/models',
    SetupService.searxng => 'http://127.0.0.1:8888/',
    SetupService.n8n => 'http://127.0.0.1:5678/',
    SetupService.voice => 'http://127.0.0.1:0/',
  });

  Future<bool> _answers(Uri url) async => await _get(url) != null;

  static Future<String?> _httpGet(Uri url) async {
    if (url.port == 0) return null;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 2);
    try {
      final request = await client.getUrl(url);
      final reply = await request.close().timeout(const Duration(seconds: 3));
      final body = await reply
          .transform(const Utf8Decoder(allowMalformed: true))
          .join()
          .timeout(const Duration(seconds: 3));
      return reply.statusCode == HttpStatus.ok ? body : null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  // --------------------------------------------------------------- install

  /// Installs [plan]'s service, or starts it when it is already there.
  /// Returns what is left to the person, or null. Throws [SetupFailure]
  /// with the reason, [SetupCancelled] after «Annulla».
  ///
  /// Ollama's model is not here: the app's own downloads bring it.
  Future<SetupNote?> install(
    SetupPlan plan, {
    required SetupFacts facts,
    required SetupReport report,
    required SetupCancel cancel,
    String language = 'it',
  }) async {
    try {
      switch (plan.service) {
        case SetupService.ollama:
          await _installOllama(report, cancel);
          return null;
        case SetupService.voice:
          await _installVoice(facts, report, cancel, language);
          return null;
        case SetupService.comfyui:
          return await switch (os) {
            HostOs.macos => _installComfyMac(report, cancel),
            HostOs.windows => _installComfyWindows(report),
            _ => _installComfyLinux(facts, report, cancel),
          };
        case SetupService.ds4:
          await _installDs4(plan, facts, report, cancel);
          return null;
        case SetupService.searxng:
          return await _installKit(KitService.searxng, plan, report, cancel);
        case SetupService.n8n:
          return await _installKit(KitService.n8n, plan, report, cancel);
      }
    } on FileSystemException catch (e) {
      final full = e.osError?.errorCode == 28 || e.osError?.errorCode == 112;
      throw SetupFailure(
        full
            ? 'Il disco è pieno: libera spazio e riprova.'
            : 'Non riesco a scrivere ${e.path ?? 'un file'}: '
                  '${e.osError?.message ?? e.message}.',
      );
    } on ProcessException catch (e) {
      throw SetupFailure('Non riesco ad avviare ${e.executable}.');
    }
  }

  /// Runs a program that must end well; its last lines are the reason.
  Future<void> _must(
    String what,
    String executable,
    List<String> args, {
    SetupCancel? cancel,
    String? stdin,
    Map<String, String>? environment,
    String? workingDirectory,
    void Function(String line)? onLine,
    Duration timeout = const Duration(minutes: 40),
  }) async {
    final r = await _run(
      executable,
      args,
      stdin: stdin,
      environment: environment,
      workingDirectory: workingDirectory,
      onLine: onLine,
      cancel: cancel,
      timeout: timeout,
    );
    if (r.exitCode != 0) {
      throw SetupFailure('$what: ${_short(r.tail, r.exitCode)}');
    }
  }

  static String _short(String tail, int code) {
    final lines = tail.trim().split('\n');
    final text = lines
        .skip(lines.length > 4 ? lines.length - 4 : 0)
        .join('\n')
        .trim();
    return text.isEmpty ? 'è uscito con codice $code.' : text;
  }

  /// One script as root, on stdin, after one system password. Closing the
  /// password dialog is «no», not a failure. Once the password is given
  /// the script can no longer be stopped from here: it is waited for.
  Future<void> _asRoot(
    String what,
    String script, {
    required SetupCancel cancel,
    void Function(String line)? onLine,
  }) async {
    if (!_isFile(PackageService.defaultPkexecPath)) {
      throw const SetupFailure(
        'pkexec non è installato: senza, l\'app non può chiedere i permessi '
        'di amministratore. Installa policykit-1.',
      );
    }
    final r = await _run(
      PackageService.defaultPkexecPath,
      const ['/bin/sh', '-s'],
      stdin: script,
      onLine: onLine,
      cancel: cancel,
      timeout: const Duration(minutes: 60),
    );
    if (r.exitCode == 126) throw const SetupCancelled();
    if (r.exitCode == 127 && r.tail.contains('Not authorized')) {
      throw const SetupFailure(
        'Il sistema non ha chiesto la password: serve una sessione grafica '
        'con un utente amministratore.',
      );
    }
    if (r.exitCode != 0) {
      throw SetupFailure('$what: ${_short(r.tail, r.exitCode)}');
    }
  }

  /// Waits until [service] answers, or [atMost] passes. [alive] may end the
  /// wait early by throwing.
  Future<bool> _waitFor(
    SetupService service,
    SetupCancel cancel, {
    Duration atMost = const Duration(minutes: 2),
    Future<void> Function()? alive,
  }) async {
    final clock = Stopwatch()..start();
    while (true) {
      cancel.check();
      if (await _answers(_probeOf(service))) return true;
      if (clock.elapsed >= atMost) return false;
      await alive?.call();
      await Future<void>.delayed(pause);
    }
  }

  /// Creates [dir] inside the home, refusing a link on the way.
  Future<void> _folder(String dir) async {
    var d = p.normalize(dir);
    final top = p.normalize(home);
    if (d != top && !p.isWithin(top, d)) {
      throw SetupFailure('$d è fuori dalla tua cartella.');
    }
    while (p.isWithin(top, d)) {
      if (FileSystemEntity.isLinkSync(d)) {
        throw SetupFailure('$d è un link: non ci scrivo.');
      }
      d = p.dirname(d);
    }
    await Directory(dir).create(recursive: true);
  }

  /// Writes [text] at [path] when nothing is there, or when what is there
  /// is the app's own ([kSetupHeader]). False: the person's file, left alone.
  Future<bool> _own(String path, String text, {bool executable = false}) async {
    await _folder(p.dirname(path));
    final file = File(path);
    if (FileSystemEntity.isLinkSync(path)) return false;
    if (file.existsSync()) {
      return (await file.readAsString()).contains(kSetupHeader);
    }
    await file.writeAsString(text, flush: true);
    if (executable) await _makeExecutable(path);
    return true;
  }

  Future<void> _makeExecutable(String path) async {
    if (os == HostOs.windows) return;
    await _must('chmod', '/bin/chmod', ['755', path]);
  }

  // ---------------------------------------------------------------- Ollama

  Future<void> _installOllama(SetupReport report, SetupCancel cancel) async {
    const service = SetupService.ollama;
    if (await _answers(_probeOf(service))) return;
    final installed = isOllamaInstalled(
      environment: _env,
      isFile: _isFile,
      os: os,
    );
    switch (os) {
      case HostOs.linux:
        if (installed) {
          report(SetupStep.start);
          await _asRoot(
            'Ollama non è partito',
            'systemctl enable --now ollama.service\n',
            cancel: cancel,
          );
          break;
        }
        report(SetupStep.download);
        final script = _in('ai/setup/ollama-install.sh');
        await _folder(p.dirname(script));
        await _fetch(kOllamaLinuxScript, script, cancel: cancel);
        final text = await File(script).readAsString();
        // The installer downloads and unpacks in one go: its percentage is
        // the download's.
        await _asRoot(
          'Ollama non si è installato',
          ollamaRootScript(text),
          cancel: cancel,
          onLine: (line) {
            final f = percentIn(line);
            if (f != null) report(SetupStep.download, f);
            if (line.contains('systemd') || line.contains('NVIDIA')) {
              report(SetupStep.install);
            }
          },
        );
        await File(script).delete();
      case HostOs.macos:
        if (!installed) {
          await _macApp(kOllamaMacZip, 'Ollama.app', report, cancel);
        }
        report(SetupStep.start);
        await _must('Ollama non si è aperto', '/usr/bin/open', [
          '-a',
          'Ollama',
        ]);
      case HostOs.windows:
        if (!installed) {
          report(SetupStep.install);
          await _winget('ollama');
        }
        report(SetupStep.start);
        await _startOllamaWindows();
      case HostOs.android || HostOs.other:
        throw const SetupFailure('Ollama non c\'è per questo sistema.');
    }
    report(SetupStep.start);
    if (!await _waitFor(service, cancel)) {
      throw const SetupFailure(
        'Ollama è installato ma non risponde ancora: aprilo una volta e '
        'premi di nuovo «Installa».',
      );
    }
  }

  /// Winget's Ollama opens by itself the first time; later it is opened
  /// from its folder.
  Future<void> _startOllamaWindows() async {
    if (await _answers(_probeOf(SetupService.ollama))) return;
    final local = _env['LOCALAPPDATA'];
    if (local == null) return;
    final app = '$local\\Programs\\Ollama\\ollama app.exe';
    if (_isFile(app)) {
      await Process.start(app, const [], mode: ProcessStartMode.detached);
    }
  }

  Future<void> _winget(String id) async {
    final r = await _installer.install([id]);
    if (!r.ok) {
      if (r.cancelled) throw const SetupCancelled();
      throw SetupFailure(r.message);
    }
  }

  /// Downloads a Mac app's zip and puts [app] in Applications: the
  /// system's when the person can write there, else their own. The app's
  /// signature is checked by macOS when it opens.
  Future<String> _macApp(
    SetupFile zip,
    String app,
    SetupReport report,
    SetupCancel cancel,
  ) async {
    final work = _in('ai/setup/$app.tmp');
    await _folder(work);
    final file = p.join(work, 'app.zip');
    report(SetupStep.download);
    await _fetch(
      zip,
      file,
      cancel: cancel,
      onProgress: (done, total) =>
          report(SetupStep.download, total == null ? null : done / total),
    );
    report(SetupStep.install);
    final out = p.join(work, 'out');
    await _must('Non riesco ad aprire l\'archivio di $app', '/usr/bin/ditto', [
      '-x',
      '-k',
      file,
      out,
    ], cancel: cancel);
    final source = p.join(out, app);
    if (!Directory(source).existsSync()) {
      throw SetupFailure('Nell\'archivio non c\'è $app: non ho installato.');
    }
    var installed = '';
    for (final folder in ['/Applications', '$home/Applications']) {
      final target = '$folder/$app';
      if (Directory(target).existsSync()) {
        installed = target;
        break;
      }
      if (folder != '/Applications') await _folder(folder);
      final r = await _run('/usr/bin/ditto', [source, target]);
      if (r.exitCode == 0) {
        installed = target;
        break;
      }
    }
    if (installed.isEmpty) {
      throw SetupFailure('Non riesco a scrivere $app in Applicazioni.');
    }
    await Directory(work).delete(recursive: true);
    return installed;
  }

  // ----------------------------------------------------------------- voice

  /// Listening and, on Linux, speaking: a Python of its own in `~/ai/voice`
  /// (made by uv, no administrator), whisper.cpp and piper at fixed
  /// versions, their models where the app already looks.
  Future<void> _installVoice(
    SetupFacts facts,
    SetupReport report,
    SetupCancel cancel,
    String language,
  ) async {
    final linux = os == HostOs.linux;
    final wheel = uvWheelFor(os, arm: arm);
    if (wheel == null) {
      throw const SetupFailure('La voce non c\'è per questo processore.');
    }
    if (linux && !facts.hasRecorder) {
      report(SetupStep.tools);
      await _asRoot(
        'Gli strumenti audio non si sono installati',
        aptInstallScript(const ['pipewire-bin', 'pulseaudio-utils']),
        cancel: cancel,
      );
    }

    await _folder(p.join(voiceDir, 'bin'));
    report(SetupStep.download);
    final uv = p.join(voiceDir, 'bin', os == HostOs.windows ? 'uv.exe' : 'uv');
    if (!_isFile(uv)) {
      final whl = p.join(voiceDir, 'uv.whl');
      await _fetch(
        wheel,
        whl,
        cancel: cancel,
        onProgress: (done, total) =>
            report(SetupStep.download, total == null ? null : done / total),
      );
      final program = readZipEntry(
        await File(whl).readAsBytes(),
        '/scripts/${p.basename(uv)}',
      );
      if (program == null) {
        throw const SetupFailure('Il pacchetto di uv non è come atteso.');
      }
      await File(uv).writeAsBytes(program, flush: true);
      await _makeExecutable(uv);
      await File(whl).delete();
    }

    report(SetupStep.install);
    final environment = {
      'UV_PYTHON_INSTALL_DIR': p.join(voiceDir, 'python'),
      'UV_NO_CACHE': '1',
      'UV_NO_CONFIG': '1',
      'UV_PYTHON_INSTALL_BIN': '0',
      'UV_PYTHON_INSTALL_REGISTRY': '0',
    };
    if (!_isFile(_venvPython)) {
      await _must(
        'Python non si è installato',
        uv,
        [
          'venv',
          '--no-project',
          '--managed-python',
          '--python',
          '3.12',
          '--clear',
          p.join(voiceDir, 'venv'),
        ],
        environment: environment,
        workingDirectory: voiceDir,
        cancel: cancel,
      );
    }
    final lock = linux ? 'voice-linux.txt' : 'voice.txt';
    await File(
      p.join(voiceDir, 'packages.txt'),
    ).writeAsString(await asset(lock), flush: true);
    await _must(
      'I pacchetti della voce non si sono installati',
      uv,
      [
        'pip',
        'install',
        '--python',
        _venvPython,
        '--require-hashes',
        '--only-binary',
        ':all:',
        '-r',
        p.join(voiceDir, 'packages.txt'),
      ],
      environment: environment,
      workingDirectory: voiceDir,
      cancel: cancel,
    );
    if (!linux) await _copyFfmpeg();

    final models = [
      if (!_isFile(_in('ai/whisper.cpp/models/ggml-small.bin')))
        (kWhisperSmall, _in('ai/whisper.cpp/models/ggml-small.bin')),
      if (linux) ..._piperFiles(language),
    ];
    final all = models.fold(0, (sum, m) => sum + m.$1.bytes);
    var before = 0;
    report(SetupStep.model, 0);
    for (final (file, path) in models) {
      await _folder(p.dirname(path));
      await _fetch(
        file,
        path,
        cancel: cancel,
        onProgress: (done, _) => report(SetupStep.model, (before + done) / all),
      );
      before += file.bytes;
    }

    // Last: with it in place the app finds the voice, so it must not
    // appear before the rest works.
    await _must(
      'La voce è installata ma non parte',
      _venvPython,
      ['-c', 'import pywhispercpp.model${linux ? ', piper' : ''}'],
      cancel: cancel,
      timeout: const Duration(minutes: 3),
    );
    await File(
      p.join(voiceDir, 'transcribe.py'),
    ).writeAsString(await asset('transcribe.py'), flush: true);
  }

  List<(SetupFile, String)> _piperFiles(String language) {
    final voice = piperVoiceFor(language);
    final model = _in('ai/piper/voices/${voice.name}.onnx');
    return [
      if (!_isFile('$model.json')) (voice.json, '$model.json'),
      if (!_isFile(model)) (voice.onnx, model),
    ];
  }

  /// The recorder off Linux: the ffmpeg that came with the packages, at a
  /// name that does not change with its version.
  Future<void> _copyFfmpeg() async {
    final windows = os == HostOs.windows;
    final lib = windows
        ? p.join(voiceDir, 'venv', 'Lib', 'site-packages')
        : p.join(voiceDir, 'venv', 'lib', 'python3.12', 'site-packages');
    final folder = Directory(p.join(lib, 'imageio_ffmpeg', 'binaries'));
    final found = [
      await for (final e in folder.list(followLinks: false))
        if (e is File && p.basename(e.path).startsWith('ffmpeg')) e,
    ];
    if (found.isEmpty) {
      throw const SetupFailure('Manca il registratore (ffmpeg).');
    }
    final target = p.join(voiceDir, 'bin', windows ? 'ffmpeg.exe' : 'ffmpeg');
    await found.first.copy(target);
    await _makeExecutable(target);
  }

  // --------------------------------------------------------------- ComfyUI

  Future<SetupNote?> _installComfyMac(
    SetupReport report,
    SetupCancel cancel,
  ) async {
    var app = _comfyMacApps
        .where((a) => _isFile('$a/Contents/Info.plist'))
        .firstOrNull;
    app ??= await _macApp(kComfyMacZip, 'Comfy Desktop.app', report, cancel);
    report(SetupStep.start);
    await _must('ComfyUI non si è aperto', '/usr/bin/open', [app]);
    return SetupNote.comfyDesktop;
  }

  Future<SetupNote?> _installComfyWindows(SetupReport report) async {
    report(SetupStep.install);
    await _winget('comfyui');
    return SetupNote.comfyDesktop;
  }

  Future<SetupNote?> _installComfyLinux(
    SetupFacts facts,
    SetupReport report,
    SetupCancel cancel,
  ) async {
    final docker = await _dockerReady(report, cancel);
    report(SetupStep.install);
    await _folder(_in('ai/comfyui-app'));
    await _folder(_in('ai/outputs'));
    final ours =
        await _own(
          comfyComposeFile,
          comfyComposeText(
            gpu: facts.gpu,
            uid: await _id('-u'),
            gid: await _id('-g'),
          ),
        ) &&
        await _own(
          _in('ai/scripts/comfyui_entrypoint.sh'),
          kComfyEntrypointText,
          executable: true,
        );
    if (!ours) {
      throw const SetupFailure(
        'In ~/ai c\'è già un ComfyUI preparato da te: non lo tocco. '
        'Avvialo da Impostazioni → Motore.',
      );
    }
    if (docker == null) return SetupNote.dockerLogin;
    await _must('ComfyUI non è partito', docker, [
      'compose',
      '-f',
      comfyComposeFile,
      'up',
      '-d',
    ], cancel: cancel);
    // The first start clones ComfyUI and installs PyTorch: gigabytes.
    report(SetupStep.start);
    final up = await _waitFor(
      SetupService.comfyui,
      cancel,
      atMost: const Duration(minutes: 60),
      alive: () async {
        final r = await _run(docker, const [
          'inspect',
          '-f',
          '{{.State.Status}}',
          'comfyui',
        ]);
        if (r.tail.trim() != 'exited') return;
        final log = await _run(docker, const [
          'logs',
          '--tail',
          '6',
          'comfyui',
        ]);
        throw SetupFailure('ComfyUI si è fermato: ${_short(log.tail, 1)}');
      },
    );
    if (!up) {
      throw const SetupFailure(
        'ComfyUI sta ancora preparando i suoi pacchetti: guarda il log in '
        'Impostazioni → Motore.',
      );
    }
    return null;
  }

  Future<int> _id(String flag) async {
    final r = await _run('/usr/bin/id', [flag]);
    return int.tryParse(r.tail.trim()) ?? 1000;
  }

  // ---------------------------------------------------------------- Docker

  /// Docker alone, for the pages whose services need it. «ok» only when
  /// this session can already use it: on Linux the new group counts from
  /// the next login, and the message says so.
  Future<PackageActionResult> installDocker() async {
    try {
      final docker = await _dockerReady((_, [_]) {}, SetupCancel());
      return docker != null
          ? const PackageActionResult(ok: true, message: 'Docker è pronto.')
          : const PackageActionResult(
              ok: false,
              message:
                  'Docker è installato. Manca un passo: esci dal tuo utente e '
                  'rientra (o riavvia il computer), poi torna qui.',
            );
    } on SetupCancelled {
      return const PackageActionResult(
        ok: false,
        message: 'Password non data: non ho installato niente.',
      );
    } on SetupFailure catch (e) {
      return PackageActionResult(ok: false, message: e.message);
    }
  }

  /// Ollama alone, for the pages that ask for it: installed when missing,
  /// then started.
  Future<PackageActionResult> installOllama() async {
    try {
      await _installOllama((_, [_]) {}, SetupCancel());
      return const PackageActionResult(ok: true, message: 'Ollama è pronto.');
    } on SetupCancelled {
      return const PackageActionResult(
        ok: false,
        message: 'Password non data: non ho installato niente.',
      );
    } on SetupFailure catch (e) {
      return PackageActionResult(ok: false, message: e.message);
    }
  }

  /// The docker program when its engine answers; null when Docker is
  /// installed but this session can't use it yet (Linux, the new group).
  Future<String?> _dockerReady(SetupReport report, SetupCancel cancel) async {
    final before = _docker;
    if (before != null && await _dockerAnswers(before)) return before;
    report(SetupStep.docker);
    if (os == HostOs.linux) {
      final name = (await _run('/usr/bin/id', const ['-un'])).tail.trim();
      if (!RegExp(r'^[a-z_][a-z0-9_.-]*$').hasMatch(name)) {
        throw const SetupFailure('Non riconosco il nome del tuo utente.');
      }
      final groups = (await _run('/usr/bin/id', ['-nG', name])).tail;
      // Already in the group and installed: the login is all that is left.
      if (before == null || !groups.split(RegExp(r'\s+')).contains('docker')) {
        await _asRoot(
          'Docker non si è installato',
          dockerRootScript(name),
          cancel: cancel,
        );
      }
      final docker = _docker;
      if (docker == null) {
        throw const SetupFailure('Docker non si è installato.');
      }
      return await _dockerAnswers(docker) ? docker : null;
    }
    if (before == null) await _winget('docker');
    if (os == HostOs.macos) {
      await _run('/usr/bin/open', const ['-a', 'Docker']);
    } else {
      final app =
          '${_env['ProgramFiles'] ?? 'C:\\Program Files'}'
          '\\Docker\\Docker\\Docker Desktop.exe';
      if (_isFile(app)) {
        await Process.start(app, const [], mode: ProcessStartMode.detached);
      }
    }
    final clock = Stopwatch()..start();
    while (clock.elapsed < const Duration(minutes: 3)) {
      cancel.check();
      final docker = _docker;
      if (docker != null && await _dockerAnswers(docker)) return docker;
      await Future<void>.delayed(pause);
    }
    return null;
  }

  Future<bool> _dockerAnswers(String docker) async {
    final r = await _run(docker, const [
      'version',
      '--format',
      '{{.Server.Version}}',
    ], timeout: const Duration(minutes: 1));
    return r.exitCode == 0;
  }

  Future<SetupNote?> _installKit(
    KitService service,
    SetupPlan plan,
    SetupReport report,
    SetupCancel cancel,
  ) async {
    final docker = await _dockerReady(report, cancel);
    report(SetupStep.install);
    final prepared = await _kit.prepare(service);
    if (!prepared.ok) throw SetupFailure(prepared.message);
    if (docker == null) {
      return os == HostOs.linux
          ? SetupNote.dockerLogin
          : SetupNote.dockerDesktop;
    }
    cancel.check();
    final started = await _kit.start(service);
    if (!started.ok) throw SetupFailure(started.message);
    report(SetupStep.start);
    if (!await _waitFor(plan.service, cancel)) {
      throw const SetupFailure(
        'Il servizio è partito ma non risponde ancora: guarda «Servizi '
        'locali» fra le Connessioni.',
      );
    }
    return null;
  }

  // ------------------------------------------------------------------- DS4

  Future<void> _installDs4(
    SetupPlan plan,
    SetupFacts facts,
    SetupReport report,
    SetupCancel cancel,
  ) async {
    if (plan.steps.contains(SetupStep.tools)) {
      report(SetupStep.tools);
      await _asRoot(
        'Gli strumenti per compilare non si sono installati',
        aptInstallScript(const ['build-essential', 'curl']),
        cancel: cancel,
      );
    }
    final server = p.join(ds4Dir, 'ds4-server');
    if (!_isFile(server)) {
      // A folder without the server that the app did not make is the
      // person's work.
      final mark = p.join(ds4Dir, '.brainiacplus');
      if (Directory(ds4Dir).existsSync() && !_isFile(mark)) {
        throw const SetupFailure(
          '~/ai/ds4 c\'è già, senza ds4-server: non lo tocco. Compilalo, o '
          'sposta la cartella e riprova.',
        );
      }
      await _folder(ds4Dir);
      await File(mark).writeAsString('$kSetupHeader\n', flush: true);
      report(SetupStep.download);
      final archive = p.join(ds4Dir, 'source.tar.gz');
      await _fetch(kDs4Source, archive, cancel: cancel);
      await _must('Il codice di DS4 non si apre', '/usr/bin/tar', [
        '-xzf',
        archive,
        '--strip-components=1',
        '-C',
        ds4Dir,
      ], cancel: cancel);
      await File(archive).delete();
      report(SetupStep.build);
      await _must(
        'DS4 non si è compilato',
        '/usr/bin/make',
        [
          '-C',
          ds4Dir,
          '-j${(Platform.numberOfProcessors / 2).ceil()}',
          if ((plan.buildTarget ?? '').isNotEmpty) plan.buildTarget!,
        ],
        cancel: cancel,
        timeout: const Duration(minutes: 60),
      );
      if (!_isFile(server)) {
        throw const SetupFailure('DS4 è compilato ma manca ds4-server.');
      }
    }
    final model = ds4Starter(
      facts.gpu == SetupGpu.nvidia ? facts.vramBytes ?? 0 : facts.ramBytes ?? 0,
    );
    if (model == null) {
      throw const SetupFailure('Manca la memoria per i modelli di DS4.');
    }
    report(SetupStep.model, 0);
    final gguf = p.join(ds4Dir, 'gguf', model.fileName);
    await _folder(p.dirname(gguf));
    if (!_isFile(gguf)) {
      await _fetch(
        model.file,
        gguf,
        cancel: cancel,
        onProgress: (done, total) => report(
          SetupStep.model,
          total == null || total == 0 ? null : done / total,
        ),
      );
    }
    // The file DS4 loads when nobody chose one.
    final link = Link(p.join(ds4Dir, 'ds4flash.gguf'));
    if (FileSystemEntity.typeSync(link.path, followLinks: false) ==
        FileSystemEntityType.notFound) {
      await link.create('gguf/${model.fileName}');
    }
    await _own(_in('ai/scripts/ds4ctl'), kDs4CtlText, executable: true);
  }
}
