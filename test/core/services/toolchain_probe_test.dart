import 'package:brainiac_plus/core/services/toolchain_probe.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('aptPackagesFor', () {
    test('cargo brings the whole Rust toolchain', () {
      expect(aptPackagesFor(['cargo']), [
        'cargo',
        'rustc',
        'rust-clippy',
        'rustfmt',
      ]);
    });

    test('shared packages are named once, in first-seen order', () {
      expect(aptPackagesFor(['cmake', 'ninja']), ['cmake', 'ninja-build']);
      expect(aptPackagesFor(['ninja', 'cmake']), ['ninja-build', 'cmake']);
    });

    test('a tool apt cannot provide makes the whole answer null', () {
      expect(aptPackagesFor(['cargo', 'node']), isNull);
      expect(aptPackagesFor(['flutter']), isNull);
    });

    test('an unknown tool id is not installable either', () {
      expect(aptPackagesFor(['nonexistent']), isNull);
    });

    test('nothing missing means nothing to install', () {
      expect(aptPackagesFor(const []), isEmpty);
    });

    test('the map from the plan, tool by tool', () {
      const expected = <String, List<String>>{
        'cargo': ['cargo', 'rustc', 'rust-clippy', 'rustfmt'],
        'python3': ['python3'],
        'cmake': ['cmake', 'ninja-build'],
        'ninja': ['ninja-build'],
        'gcc': ['build-essential'],
        'git': ['git'],
        'curl': ['curl'],
        'unzip': ['unzip'],
        'java': ['openjdk-21-jdk'],
        'nasm': ['nasm'],
      };
      for (final e in expected.entries) {
        expect(ToolSpec.byId(e.key)!.aptPackages, e.value, reason: e.key);
      }
      for (final id in ['flutter', 'node', 'bun', 'uv', 'go', 'docker']) {
        expect(ToolSpec.byId(id)!.aptPackages, isEmpty, reason: id);
      }
    });

    test('every apt package name is one the installer accepts', () {
      final valid = RegExp(r'^[a-z0-9][a-z0-9+.-]*$');
      for (final t in ToolSpec.all) {
        for (final p in t.aptPackages) {
          expect(valid.hasMatch(p), isTrue, reason: '${t.id}: $p');
        }
      }
    });
  });

  group('install hints', () {
    test('cargo says what to apt install, not to pipe a script into sh', () {
      expect(
        ToolSpec.byId('cargo')!.installHint,
        'sudo apt install cargo rustc rust-clippy rustfmt',
      );
    });

    test('no hint pipes a download into a shell', () {
      final pipeIntoShell = RegExp(r'\|\s*(sudo\s+)?(ba|z)?sh\b');
      for (final t in ToolSpec.all) {
        expect(pipeIntoShell.hasMatch(t.installHint), isFalse, reason: t.id);
        expect(t.installHint, isNot(contains('| sh')), reason: t.id);
      }
    });

    test('a tool with apt packages has a hint that names them', () {
      for (final t in ToolSpec.all.where((t) => t.aptPackages.isNotEmpty)) {
        expect(
          t.installHint,
          'sudo apt install ${t.aptPackages.join(' ')}',
          reason: t.id,
        );
      }
    });
  });
}
