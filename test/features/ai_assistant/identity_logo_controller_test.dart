import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/services/svg_to_png.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_service.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/identity_logo_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../fixtures/logo/logo_fixtures.dart';

class _NoRunner implements ProcessRunner {
  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async => const ProcessRunResult.failed('no tool');
}

/// A service that accepts a logo when asked and then cannot write it.
class _LogoWriteFails extends ProjectIdentityService {
  const _LogoWriteFails();

  @override
  Future<bool> saveLogo(
    String projectPath,
    Uint8List bytes, {
    required String fileName,
  }) async => false;
}

class _Host implements IdentityLogoHost {
  _Host(this.projectPath, this.service, {this.rsvg});

  final String projectPath;
  final ProjectIdentityService service;
  final String? rsvg;

  @override
  bool saving = false;
  @override
  bool hasUnsavedEdits = false;
  @override
  bool formOk = true;
  @override
  IdentityLogo? logo;
  @override
  Future<PickedLogo?> Function()? pickOverride;

  bool confirmAnswer = true;
  bool? confirmedBoth;
  bool persistOk = true;
  int persisted = 0;
  int reloads = 0;
  int saved = 0;
  int markedSaved = 0;
  int restored = 0;

  @override
  IdentityLogoDeps deps() => IdentityLogoDeps(
    projectPath: projectPath,
    service: service,
    converter: SvgToPng(runner: _NoRunner(), which: (_) => rsvg),
    reload: () => reloads++,
    persist: () async {
      persisted++;
      if (!persistOk) return false;
      final identity = ProjectIdentity.defaults(
        name: 'Prova',
        primary: BrandColor.fromRgb(0x6366F1),
      );
      return service.save(projectPath, identity);
    },
    onSaved: () => saved++,
  );

  @override
  IdentitySaveState saveState() => (
    baseline: ProjectIdentity.defaults(
      name: 'Prova',
      primary: BrandColor.fromRgb(0x6366F1),
    ),
    saved: false,
    failed: false,
  );

  @override
  void restoreSaveState(IdentitySaveState state) => restored++;

  @override
  void markSaved() => markedSaved++;

  @override
  Future<bool> confirmRemove({required bool both}) async {
    confirmedBoth = both;
    return confirmAnswer;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late String path;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('identity-logo-ctl-');
    path = dir.path;
  });
  tearDown(() => dir.deleteSync(recursive: true));

  IdentityLogoController make(_Host host) =>
      IdentityLogoController(host)..addListener(() {});

  void writeIdentity(ProjectIdentityService service) {
    service.save(
      path,
      ProjectIdentity.defaults(
        name: 'Prova',
        primary: BrandColor.fromRgb(0x6366F1),
      ),
    );
  }

  test('starts quiet and looks up the tool once on attach', () {
    final host = _Host(path, const ProjectIdentityService(), rsvg: '/x/rsvg');
    final c = make(host);
    expect(c.busy, isFalse);
    expect(c.dragging, isFalse);
    expect(c.message, isNull);
    expect(c.rsvg, isNull);
    c.attach(null);
    expect(c.rsvg, '/x/rsvg');
    expect(c.svgBytes, isNull);
    c.dispose();
  });

  test('dragging notifies only when it changes', () {
    final c = IdentityLogoController(
      _Host(path, const ProjectIdentityService()),
    );
    var n = 0;
    c.addListener(() => n++);
    c.setDragging(true);
    c.setDragging(true);
    c.setDragging(false);
    expect(n, 2);
    expect(c.dragging, isFalse);
    c.dispose();
  });

  test('a folder dropped is refused with the old words', () {
    final c = make(_Host(path, const ProjectIdentityService()));
    c.refuseDrop();
    expect(c.message, 'Trascina un file immagine');
    c.dispose();
  });

  test('nothing starts while the form is being saved', () async {
    final host = _Host(path, const ProjectIdentityService())..saving = true;
    var asked = 0;
    host.pickOverride = () async {
      asked++;
      return null;
    };
    final c = make(host);
    expect(c.blocked, isTrue);
    await c.pick();
    await c.remove();
    expect(asked, 0);
    expect(host.confirmedBoth, isNull);
    c.dispose();
  });

  test('a chooser that throws says the file cannot be read', () async {
    final host = _Host(path, const ProjectIdentityService())
      ..pickOverride = () async => throw Exception('boom');
    final c = make(host);
    await c.pick();
    expect(c.message, 'Non riesco a leggere il file');
    expect(c.busy, isFalse);
    c.dispose();
  });

  test('a cancelled chooser changes nothing', () async {
    final host = _Host(path, const ProjectIdentityService())
      ..pickOverride = () async => null;
    final c = make(host);
    await c.pick();
    expect(c.message, isNull);
    expect(host.persisted, 0);
    c.dispose();
  });

  test('a file that is no image leaves no identity behind', () async {
    final host = _Host(path, const ProjectIdentityService());
    final c = make(host);
    await c.importLogo((
      bytes: Uint8List.fromList('not an image'.codeUnits),
      name: 'logo.png',
    ));
    expect(c.message, 'Formato non riconosciuto');
    expect(c.busy, isFalse);
    expect(host.persisted, 0);
    expect(host.saved, 0);
    expect(const ProjectIdentityService().file(path).existsSync(), isFalse);
    c.dispose();
  });

  test('a logo for a project with no identity writes the form first', () async {
    const service = ProjectIdentityService();
    final host = _Host(path, service);
    final c = make(host);
    final bytes = await drawnPng(64, 64);
    await c.importLogo((bytes: bytes, name: 'logo.png'));
    expect(c.message, isNull);
    expect(c.busy, isFalse);
    expect(host.persisted, 1);
    expect(host.markedSaved, 1);
    expect(host.reloads, 1);
    expect(host.saved, 1);
    expect(service.load(path)?.logo?.png, isNotNull);
    c.dispose();
  });

  test('an invalid form is not written for a logo', () async {
    final host = _Host(path, const ProjectIdentityService())..formOk = false;
    final c = make(host);
    await c.importLogo((bytes: await drawnPng(64, 64), name: 'logo.png'));
    expect(c.message, 'Correggi i campi prima di aggiungere il logo');
    expect(host.persisted, 0);
    expect(host.saved, 0);
    c.dispose();
  });

  test('a form that cannot be written says so', () async {
    final host = _Host(path, const ProjectIdentityService())..persistOk = false;
    final c = make(host);
    await c.importLogo((bytes: await drawnPng(64, 64), name: 'logo.png'));
    expect(c.message, 'Non sono riuscito a scrivere identity.json');
    expect(host.markedSaved, 0);
    c.dispose();
  });

  test('a failed logo write takes the identity it created away', () async {
    const service = _LogoWriteFails();
    final host = _Host(path, service);
    final c = make(host);
    await c.importLogo((bytes: await drawnPng(64, 64), name: 'logo.png'));
    expect(c.message, 'Non sono riuscito a salvare il logo');
    expect(service.file(path).existsSync(), isFalse);
    expect(host.restored, 1);
    expect(host.saved, 0);
    expect(c.busy, isFalse);
    c.dispose();
  });

  test(
    'a failed logo write keeps an identity that was already there',
    () async {
      const service = _LogoWriteFails();
      writeIdentity(service);
      final host = _Host(path, service);
      final c = make(host);
      await c.importLogo((bytes: await drawnPng(64, 64), name: 'logo.png'));
      expect(c.message, 'Non sono riuscito a salvare il logo');
      expect(service.file(path).existsSync(), isTrue);
      expect(host.restored, 0);
      expect(host.persisted, 0);
      c.dispose();
    },
  );

  test('a panel closed mid-import still tells the shared identity', () async {
    const service = ProjectIdentityService();
    writeIdentity(service);
    final host = _Host(path, service);
    final c = IdentityLogoController(host);
    final bytes = await drawnPng(64, 64);
    final run = c.importLogo((bytes: bytes, name: 'logo.png'));
    c.dispose();
    await run;
    expect(host.saved, 1);
    expect(host.reloads, 1);
  });

  test('removing the last file asks first, and declining keeps it', () async {
    const service = ProjectIdentityService();
    writeIdentity(service);
    final host = _Host(path, service)..confirmAnswer = false;
    final c = make(host);
    await c.remove();
    expect(host.confirmedBoth, isFalse);
    expect(host.reloads, 0);
    expect(host.saved, 0);
    c.dispose();
  });

  test('removing one of two formats goes ahead without asking', () async {
    const service = ProjectIdentityService();
    writeIdentity(service);
    final host = _Host(path, service)
      ..logo = const IdentityLogo(png: 'identity/logo.png', svg: 'x.svg');
    final c = make(host);
    await c.remove(kind: LogoKind.png);
    expect(host.confirmedBoth, isNull);
    expect(host.reloads, 1);
    c.dispose();
  });

  test('«Rimuovi» with both formats asks about both', () async {
    final host = _Host(path, const ProjectIdentityService())
      ..confirmAnswer = false
      ..logo = const IdentityLogo(png: 'identity/logo.png', svg: 'x.svg');
    final c = make(host);
    await c.remove();
    expect(host.confirmedBoth, isTrue);
    c.dispose();
  });

  test('converting without the tool does nothing', () async {
    final host = _Host(path, const ProjectIdentityService());
    final c = make(host)..attach(null);
    await c.convertSvg();
    expect(c.busy, isFalse);
    expect(host.reloads, 0);
    c.dispose();
  });

  test('a conversion with no SVG on disk says it cannot convert', () async {
    final host = _Host(path, const ProjectIdentityService(), rsvg: '/x/rsvg');
    final c = make(host)..attach(null);
    await c.convertSvg();
    expect(c.message, 'Non sono riuscito a convertire l\'SVG in PNG');
    expect(c.busy, isFalse);
    c.dispose();
  });
}
