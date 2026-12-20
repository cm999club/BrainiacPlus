# Crafting Apps — B: release check and verified updates — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** From BrainiacPlus the user sees, for each Crafting App and the launcher, the installed and the latest version, and can install or update it; every bundle is SHA-256-verified against the published sums before `flatpak install`.

**Architecture:** `craft_release.dart` reads GitHub's latest release and the expected SHA-256 (injected `HttpText`). `CraftUpdater` downloads to a fresh temp dir, hashes with `package:crypto`, installs with `flatpak install --user` through the injected runner, re-reads the installed version and always deletes the temp dir. `CraftUpdatesController` (Riverpod) holds latest releases, progress and errors, logs every outcome; a «Craft» tab in Pacchetti and a compact button on the craft cards drive it.

**Tech Stack:** Flutter (Linux), Riverpod, dart:io HttpClient, package:crypto (new direct dependency, already transitive), flutter_test with fakes and a loopback HttpServer.

**Spec:** `docs/superpowers/specs/2026-10-13-craft-suite-design.md` («Measured facts», «B — Management», «Security»).

## Global Constraints

- Branch `feat/craft-apps-updates` from local `main` 0daea67c. At the end `merge --no-ff` into `main`; pushing needs the user's explicit OK.
- Gates before "done": `dart format lib test && flutter analyze && flutter test` — all green (exit codes checked directly). `dart format` output is authoritative. Coverage ≥ 80 % on every new file.
- Locked, never touched: `lib/main.dart`, `go_backend/.env`, `android/app/build.gradle.kts`. `pubspec.yaml`/`pubspec.lock` only in Task 1 (the crypto line; the lock flips only `transitive` → `"direct main"`).
- Network only on an explicit user action («Controlla aggiornamenti» or an install/update click) — never on screen open, never in the background; tests never leave loopback.
- Integrity: flatpak NEVER runs when the SHA-256 does not match; the expected sum must agree between SHA256SUMS.txt and the API digest when both exist; the temp dir is always deleted; the installed version is verified after install. Never pkexec/sudo.
- Activity log: successes and failures (controller ruling on pre-flight D3).
- UI copy inline Italian; white text alpha ≥ 0.55; no print/debugPrint; argv only.
- Commits: semantic English, scope `craft_apps` (Task 1 `chore(deps)` with WHY + LICENSE), what + why, ending with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- Pre-flight: all five tasks applied in a scratch copy — analyze clean, full suite 5700 passed; the defects found are fixed by the **Amendment** blocks at the top of Tasks 2, 3, 4, which override the task text.

---

### Task 1: Dependency `package:crypto` (SHA-256 of the downloaded bundles)

**Files:**
- Modify: `pubspec.yaml`. I checked the anchors on `main` and on this branch, and they are the same in both. Line 67 is `  # Security & Storage` and line 68 is `  flutter_secure_storage: ^9.0.0`. The new line goes in as line 69.
- Modify: `pubspec.lock` through `flutter pub get` only. Lines 212–213 hold `  crypto:` / `    dependency: transitive`. Only line 213 changes.
- Test: `test/features/craft_apps/sha256_dependency_test.dart` (new). It follows the style of `test/features/craft_apps/craft_suite_test.dart`: plain `flutter_test`, no widgets, Italian test names.

**Interfaces:**
- Consumes: nothing from the app.
- Produces: `package:crypto/crypto.dart` as a direct dependency. Task 3 uses it in its default `FileSha256`:
  - `const Hash sha256`
  - `Digest sha256.convert(List<int> input)`
  - `Stream<Digest> sha256.bind(Stream<List<int>> stream)`. This is for streaming `File.openRead()`.
  - `String Digest.toString()`, which returns lowercase hex.

- [ ] **Step 1: Write the failing test**

Create `test/features/craft_apps/sha256_dependency_test.dart`:

```dart
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

/// `package:crypto` è una dipendenza diretta perché l'aggiornamento delle
/// app Craft verifica lo SHA-256 dei bundle Flatpak scaricati prima di
/// installarli. Il vettore è quello di FIPS 180-2 per "abc".
void main() {
  test('sha256 di "abc" è il vettore noto di FIPS 180-2', () {
    expect(
      sha256.convert(utf8.encode('abc')).toString(),
      'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    );
  });

  test('a pezzi (come uno stream da file) dà lo stesso digest', () async {
    final chunks = Stream<List<int>>.fromIterable([
      utf8.encode('a'),
      utf8.encode('bc'),
    ]);
    final digest = await sha256.bind(chunks).first;
    expect(
      digest.toString(),
      'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    );
  });
}
```

- [ ] **Step 2: Run it, expect FAIL**

The failure comes from the analyzer gate, not from `flutter test`. `crypto` is already resolved transitively (3.0.7), so the import compiles and the tests pass. `analysis_options.yaml` includes `package:flutter_lints/flutter.yaml`, which pulls in `lints/core.yaml`, and that enables `depend_on_referenced_packages`. `flutter analyze` treats infos as fatal and exits 1.

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && flutter test test/features/craft_apps/sha256_dependency_test.dart
```
Expected: `+2: All tests passed!`, exit 0. This is the transitive resolution, not the dependency we want.

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && flutter analyze test/features/craft_apps/sha256_dependency_test.dart
```
Expected FAIL, exit 1:
```
   info • The imported package 'crypto' isn't a dependency of the importing package. Try adding a dependency for 'crypto' in the 'pubspec.yaml' file • test/features/craft_apps/sha256_dependency_test.dart:3:8 • depend_on_referenced_packages

1 issue found.
```

- [ ] **Step 3: Implementation**

`pubspec.yaml`, inside the `# Security & Storage` group of `dependencies:`. The blank line after it keeps its two trailing spaces, as it does today.

Old:
```yaml
  # Security & Storage
  flutter_secure_storage: ^9.0.0
  
  # OAuth & Deep Linking
```
New:
```yaml
  # Security & Storage
  flutter_secure_storage: ^9.0.0
  crypto: ^3.0.7
  
  # OAuth & Deep Linking
```

Then update the lock. Do not edit it by hand.
```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && flutter pub get --offline
```
Expected: `Changed 1 dependency!`. If the offline cache is missing, run plain `flutter pub get`. It must produce the same lock.

The whole `pubspec.lock` diff must be exactly this one line. No version or hash moves.
```diff
@@ -210,7 +210,7 @@
     source: hosted
     version: "0.3.5+2"
   crypto:
-    dependency: transitive
+    dependency: "direct main"
     description:
       name: crypto
       sha256: c8ea0233063ba03258fbcf2ca4d6dadfefe14f02fab57702265467a19f27fadf
```

- [ ] **Step 4: Run, expect PASS**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && git diff --stat pubspec.lock && git diff -U0 pubspec.lock | grep '^[-+] '
```
Expected: `pubspec.lock | 2 +-` and only `-    dependency: transitive` / `+    dependency: "direct main"`.

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && flutter test test/features/craft_apps/sha256_dependency_test.dart && dart format lib test && flutter analyze && flutter test
```
Expected: `+2: All tests passed!`. `dart format` reports `0 changed` for this file. `flutter analyze` reports `No issues found!`, exit 0. The full `flutter test` run is green.

- [ ] **Step 5: Commit** (on `feat/craft-apps-updates`)

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && git add pubspec.yaml pubspec.lock test/features/craft_apps/sha256_dependency_test.dart && git commit -F - <<'EOF'
chore(deps): add crypto to verify downloaded Craft bundles

Why: the Craft suite updater downloads Flatpak bundles from the
storytold GitHub releases and must stream their SHA-256 and compare it
with SHA256SUMS.txt and the API asset digest before running
`flatpak install`; on a mismatch flatpak is never run. crypto was
already resolved transitively at 3.0.7, so the lock only flips it from
transitive to direct main: no version or hash moves.

Package: crypto ^3.0.7 (publisher dart.dev, verified; BSD-3-Clause).
The test pins the FIPS 180-2 "abc" vector, in one shot and chunked
the way a file stream is hashed.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
EOF
```

**Checked in the scratch copy** (`.../scratchpad/planB/scratch-1`, `flutter pub get --offline`):
- Before the change, `flutter test` on the file passed (2/2). `flutter analyze` on the file failed, exit 1, with the `depend_on_referenced_packages` info quoted in Step 2.
- After the change, `pub get --offline` reported "Changed 1 dependency!". The lock diff is exactly the single line above. The test passes 2/2, `dart format` changed nothing, and the full-project `flutter analyze` reports "No issues found!" with exit 0.
- I did not run the full `flutter test` suite in scratch.
- Nothing in the repo worktree was edited.

---

### Task 2: Find the latest GitHub release and its expected SHA-256 (`craft_release.dart`)

> **Amendment (pre-flight D4, binding):** the expected craft_apps folder count after this task is +190 (160 existing + 2 from Task 1 + 28 new), not 188.


Checked in the scratch copy `…/scratchpad/planB/scratch-2`. Before the implementation the test fails to compile (`Error when reading 'lib/features/craft_apps/craft_release.dart'`, `Method not found: 'parseLatestRelease'`). After it, all 28 tests pass. `flutter analyze` on the whole project reports no issues, `dart format` leaves both files unchanged, and the craft_apps folder passes (188 tests). Line coverage of `craft_release.dart` is 98/100; the only line not covered is the 20 s timeout branch. Eight deliberate code breaks were each caught by at least one test: no mismatch check, any `.flatpak` accepted, a sums file missing the bundle line accepted, conflicting duplicates kept, no HTTPS check, no User-Agent, no version check, digest not lowercased. The fixtures come from `gh api repos/storytold/{gridcraft,craft-launcher}/releases/latest` and from gridcraft v0.6.1's real `SHA256SUMS.txt`, fetched on 2026-10-13.

**Files:**
- Create: `lib/features/craft_apps/craft_release.dart`
- Test: `test/features/craft_apps/craft_release_test.dart`
- Modify: none.

**Interfaces:**
- Consumes (existing, verified):
  - `lib/features/craft_apps/craft_suite.dart`: `class CraftApp { String id; String name; String repo; … }`, `const CraftApp craftLauncher` (id `'artcraft-launcher'`, repo `'storytold/craft-launcher'`), `CraftApp? craftAppById(String id)`.
- Produces (exact, as in the contract):
  - `class CraftRelease { const CraftRelease({required String version, required String tag, required String assetName, required Uri assetUrl, required int size, String? digestSha256, Uri? sumsUrl}); }`
  - `class CraftReleaseException implements Exception { const CraftReleaseException(this.message); final String message; String toString() => message; }`
  - `typedef HttpText = Future<String> Function(Uri url, {Map<String, String> headers});`
  - `CraftRelease parseLatestRelease(CraftApp app, Object? json)`. Throws `CraftReleaseException` when the JSON is not a release, the tag is not a version, there is no `<id>-<ver>-linux-x86_64.flatpak`, or a URL is not HTTPS.
  - `Map<String, String> parseSha256Sums(String text)`
  - `class CraftReleaseClient { CraftReleaseClient({HttpText? getText}); Future<CraftRelease> latest(CraftApp app); Future<String> expectedSha256(CraftRelease release); }`
  - Addition, not in the contract: `static Future<String> CraftReleaseClient.httpGetText(Uri url, {Map<String, String> headers = const {}})`. This is the default `HttpText`. It uses `dart:io` `HttpClient`, a 20 s limit on the whole request, follows redirects and always sends `User-Agent: BrainiacPlus`. Every failure comes out as a `CraftReleaseException` in Italian, and an exhausted rate limit (403 with `x-ratelimit-remaining: 0`, or 429) gets its own message, which Task 4's `checkError` can show as is. It is public so a test can drive it against a server on 127.0.0.1; GitHub is never contacted.
  - Headers: `latest()` sends `Accept: application/vnd.github+json` and `User-Agent: BrainiacPlus`. The `SHA256SUMS.txt` download (on github.com, not the API) sends only `User-Agent: BrainiacPlus`.

- [ ] **Step 1: Write the failing test**

Mirrors `test/core/services/ollama_admin_test.dart` (an injected HTTP function fed from a fixture of a real answer) and the 127.0.0.1 `_Server` in `test/features/ai_assistant/observability/prometheus_client_test.dart`. Test names are in Italian, as in `test/features/craft_apps/craft_suite_service_test.dart`.

Create `test/features/craft_apps/craft_release_test.dart`:

```dart
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/craft_apps/craft_release.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:flutter_test/flutter_test.dart';

const _bundleHex =
    'cef385ccfb4ce5bb3f5a9fde487bb521eed70de0e9825a21394bbb6ae1abf688';
const _aarch64Hex =
    'ff948566c69b4c1bbc55e8e0260250039606a235c0b25019db34a4e4193d952c';
const _sumsUrl =
    'https://github.com/storytold/gridcraft/releases/download/v0.6.1/SHA256SUMS.txt';

/// What `gh api repos/storytold/gridcraft/releases/latest` answered on
/// 2026-10-13, trimmed to three of its 26 assets: the bundle, the sums file
/// and the arm64 bundle that sits next to it.
Map<String, Object?> _gridcraftJson() => {
  'tag_name': 'v0.6.1',
  'name': 'GridCraft v0.6.1',
  'draft': false,
  'prerelease': false,
  'assets': [
    {
      'name': 'gridcraft-0.6.1-linux-aarch64.flatpak',
      'size': 11454544,
      'digest': 'sha256:$_aarch64Hex',
      'browser_download_url':
          'https://github.com/storytold/gridcraft/releases/download/v0.6.1/gridcraft-0.6.1-linux-aarch64.flatpak',
    },
    {
      'name': 'gridcraft-0.6.1-linux-x86_64.flatpak',
      'size': 13205360,
      'digest': 'sha256:$_bundleHex',
      'browser_download_url':
          'https://github.com/storytold/gridcraft/releases/download/v0.6.1/gridcraft-0.6.1-linux-x86_64.flatpak',
    },
    {
      'name': 'SHA256SUMS.txt',
      'size': 2564,
      'digest':
          'sha256:e68d775c88907f8fb7528b2dd68cfd68010d17a400140734ee4052751df88793',
      'browser_download_url': _sumsUrl,
    },
  ],
};

/// Same day, `storytold/craft-launcher`: its bundle is not named after the
/// repository but after the app id.
Map<String, Object?> _launcherJson() => {
  'tag_name': 'v0.4.0',
  'name': 'ArtCraft Launcher v0.4.0',
  'assets': [
    {
      'name': 'artcraft-launcher-0.4.0-linux-x86_64.flatpak',
      'size': 8686416,
      'digest':
          'sha256:4ab53598b817de3e596ae139e86c9c736359697d8ce55e67126816ae21f2a625',
      'browser_download_url':
          'https://github.com/storytold/craft-launcher/releases/download/v0.4.0/artcraft-launcher-0.4.0-linux-x86_64.flatpak',
    },
    {
      'name': 'SHA256SUMS.txt',
      'size': 2650,
      'browser_download_url':
          'https://github.com/storytold/craft-launcher/releases/download/v0.4.0/SHA256SUMS.txt',
    },
  ],
};

/// Three real lines of gridcraft's SHA256SUMS.txt (v0.6.1): `<hex>  <name>`.
const _gridcraftSums =
    '$_aarch64Hex  gridcraft-0.6.1-linux-aarch64.flatpak\n'
    '$_bundleHex  gridcraft-0.6.1-linux-x86_64.flatpak\n'
    '61163b62d9faf814b864e1b255d15dc310a71a72ca03d8791fa8024420162745  gridcraft-0.6.1-linux-x86_64.tar.gz\n';

CraftApp get _gridcraft => craftAppById('gridcraft')!;

/// Records every request and answers from [pages]; an unknown URL throws,
/// so a test that reaches the network by mistake fails loudly.
class _FakeGet {
  _FakeGet(this.pages);

  final Map<String, String> pages;
  final urls = <String>[];
  final headers = <Map<String, String>>[];

  Future<String> call(Uri url, {Map<String, String> headers = const {}}) async {
    urls.add('$url');
    this.headers.add(headers);
    final page = pages['$url'];
    if (page == null) throw StateError('unexpected request: $url');
    return page;
  }
}

/// The default [HttpText], on 127.0.0.1 port 0: [handle] answers.
class _Server {
  _Server._(this.server);

  final HttpServer server;
  final requests = <HttpRequest>[];
  late Future<void> Function(HttpRequest request) handle;

  static Future<_Server> start() async {
    final s = _Server._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    s.server.listen((request) async {
      s.requests.add(request);
      await s.handle(request);
    });
    return s;
  }

  Uri url(String path) => Uri.parse('http://127.0.0.1:${server.port}$path');

  Future<void> close() => server.close(force: true);
}

void main() {
  group('parseLatestRelease', () {
    test('sceglie il Flatpak linux-x86_64, non quello arm64', () {
      final r = parseLatestRelease(_gridcraft, _gridcraftJson());
      expect(r.tag, 'v0.6.1');
      expect(r.version, '0.6.1');
      expect(r.assetName, 'gridcraft-0.6.1-linux-x86_64.flatpak');
      expect(
        r.assetUrl,
        Uri.parse(
          'https://github.com/storytold/gridcraft/releases/download/v0.6.1/gridcraft-0.6.1-linux-x86_64.flatpak',
        ),
      );
      expect(r.size, 13205360);
      expect(r.digestSha256, _bundleHex);
      expect(r.sumsUrl, Uri.parse(_sumsUrl));
    });

    test('il launcher: bundle artcraft-launcher-<ver>, dal suo repo', () {
      final r = parseLatestRelease(craftLauncher, _launcherJson());
      expect(r.version, '0.4.0');
      expect(r.assetName, 'artcraft-launcher-0.4.0-linux-x86_64.flatpak');
      expect(r.assetUrl.path, startsWith('/storytold/craft-launcher/'));
      expect(r.size, 8686416);
      expect(
        r.digestSha256,
        '4ab53598b817de3e596ae139e86c9c736359697d8ce55e67126816ae21f2a625',
      );
    });

    test('un digest in maiuscolo diventa minuscolo', () {
      final json = _gridcraftJson();
      ((json['assets'] as List)[1] as Map)['digest'] =
          'sha256:${_bundleHex.toUpperCase()}';
      expect(parseLatestRelease(_gridcraft, json).digestSha256, _bundleHex);
    });

    test('senza digest, senza size e senza SHA256SUMS: campi vuoti', () {
      final json = _gridcraftJson();
      final assets = json['assets'] as List;
      final bundle = assets[1] as Map;
      bundle.remove('digest');
      bundle.remove('size');
      assets.removeLast();
      final r = parseLatestRelease(_gridcraft, json);
      expect(r.digestSha256, isNull);
      expect(r.size, 0);
      expect(r.sumsUrl, isNull);
    });

    test('un digest che non è sha256 a 64 cifre non conta', () {
      for (final bad in [
        'sha512:$_bundleHex',
        'sha256:abc',
        'sha256:${'z' * 64}',
        _bundleHex,
        42,
      ]) {
        final json = _gridcraftJson();
        ((json['assets'] as List)[1] as Map)['digest'] = bad;
        expect(
          parseLatestRelease(_gridcraft, json).digestSha256,
          isNull,
          reason: '$bad',
        );
      }
    });

    test('nessun Flatpak x86_64: errore che nomina il file cercato', () {
      final json = _gridcraftJson();
      (json['assets'] as List).removeAt(1);
      expect(
        () => parseLatestRelease(_gridcraft, json),
        throwsA(
          isA<CraftReleaseException>()
              .having(
                (e) => e.message,
                'message',
                contains('gridcraft-0.6.1-linux-x86_64.flatpak'),
              )
              // The controller shows '$e': the same Italian text.
              .having((e) => '$e', 'toString', contains('Linux x86_64')),
        ),
      );
    });

    test('il bundle di un\'altra versione non vale come quello del tag', () {
      final json = _gridcraftJson()..['tag_name'] = 'v0.6.2';
      expect(
        () => parseLatestRelease(_gridcraft, json),
        throwsA(isA<CraftReleaseException>()),
      );
    });

    test('JSON che non è una release: errore, non un crash', () {
      for (final bad in <Object?>[
        null,
        'Not Found',
        <Object?>[],
        {'assets': <Object?>[]},
        {'tag_name': 'v0.6.1'},
        {'tag_name': 7, 'assets': <Object?>[]},
      ]) {
        expect(
          () => parseLatestRelease(_gridcraft, bad),
          throwsA(isA<CraftReleaseException>()),
          reason: '$bad',
        );
      }
    });

    test('un tag che non è una versione viene rifiutato', () {
      for (final tag in ['v../../tmp/x', 'latest', 'v', '']) {
        final json = _gridcraftJson()..['tag_name'] = tag;
        expect(
          () => parseLatestRelease(_gridcraft, json),
          throwsA(
            isA<CraftReleaseException>().having(
              (e) => e.message,
              'message',
              contains('Versione non valida'),
            ),
          ),
          reason: tag,
        );
      }
    });

    test('solo HTTPS: un indirizzo in chiaro viene rifiutato', () {
      final bundle = _gridcraftJson();
      ((bundle['assets'] as List)[1] as Map)['browser_download_url'] =
          'http://github.com/storytold/gridcraft/releases/download/v0.6.1/gridcraft-0.6.1-linux-x86_64.flatpak';
      expect(
        () => parseLatestRelease(_gridcraft, bundle),
        throwsA(isA<CraftReleaseException>()),
      );

      final sums = _gridcraftJson();
      ((sums['assets'] as List)[2] as Map)['browser_download_url'] =
          'http://github.com/storytold/gridcraft/releases/download/v0.6.1/SHA256SUMS.txt';
      expect(
        () => parseLatestRelease(_gridcraft, sums),
        throwsA(isA<CraftReleaseException>()),
      );
    });
  });

  group('parseSha256Sums', () {
    test('il formato di sha256sum: <hex>  <nome>', () {
      expect(parseSha256Sums(_gridcraftSums), {
        'gridcraft-0.6.1-linux-aarch64.flatpak': _aarch64Hex,
        'gridcraft-0.6.1-linux-x86_64.flatpak': _bundleHex,
        'gridcraft-0.6.1-linux-x86_64.tar.gz':
            '61163b62d9faf814b864e1b255d15dc310a71a72ca03d8791fa8024420162745',
      });
    });

    test('binario (*nome), CRLF, righe vuote e commenti', () {
      final text =
          '# SHA256 checksums\r\n'
          '\r\n'
          '${_bundleHex.toUpperCase()} *gridcraft-0.6.1-linux-x86_64.flatpak\r\n'
          '   \r\n'
          '$_aarch64Hex  gridcraft-0.6.1-linux-aarch64.flatpak\r\n';
      expect(parseSha256Sums(text), {
        'gridcraft-0.6.1-linux-x86_64.flatpak': _bundleHex,
        'gridcraft-0.6.1-linux-aarch64.flatpak': _aarch64Hex,
      });
    });

    test('righe senza un hash da 64 cifre vengono saltate', () {
      final text =
          'abc  corto.flatpak\n'
          '${'g' * 64}  non-esadecimale.flatpak\n'
          '$_bundleHex\n'
          '$_bundleHex  buono.flatpak\n';
      expect(parseSha256Sums(text), {'buono.flatpak': _bundleHex});
    });

    test('un nome elencato due volte con hash diversi non vale', () {
      final text =
          '$_bundleHex  doppio.flatpak\n'
          '$_aarch64Hex  doppio.flatpak\n'
          '$_bundleHex  ripetuto.flatpak\n'
          '$_bundleHex  ripetuto.flatpak\n';
      expect(parseSha256Sums(text), {'ripetuto.flatpak': _bundleHex});
    });
  });

  group('CraftReleaseClient.latest', () {
    test('una GET all\'API di GitHub, con Accept e User-Agent', () async {
      final get = _FakeGet({
        'https://api.github.com/repos/storytold/gridcraft/releases/latest':
            jsonEncode(_gridcraftJson()),
      });
      final r = await CraftReleaseClient(getText: get.call).latest(_gridcraft);
      expect(get.urls, [
        'https://api.github.com/repos/storytold/gridcraft/releases/latest',
      ]);
      expect(get.headers.single, {
        'Accept': 'application/vnd.github+json',
        'User-Agent': 'BrainiacPlus',
      });
      expect(r.assetName, 'gridcraft-0.6.1-linux-x86_64.flatpak');
    });

    test('il launcher si chiede al repo craft-launcher', () async {
      final get = _FakeGet({
        'https://api.github.com/repos/storytold/craft-launcher/releases/latest':
            jsonEncode(_launcherJson()),
      });
      final r = await CraftReleaseClient(
        getText: get.call,
      ).latest(craftLauncher);
      expect(r.version, '0.4.0');
    });

    test('una risposta che non è JSON diventa CraftReleaseException', () async {
      final get = _FakeGet({
        'https://api.github.com/repos/storytold/gridcraft/releases/latest':
            '<html>rate limited</html>',
      });
      await expectLater(
        CraftReleaseClient(getText: get.call).latest(_gridcraft),
        throwsA(
          isA<CraftReleaseException>().having(
            (e) => e.message,
            'message',
            contains('GridCraft'),
          ),
        ),
      );
    });
  });

  group('CraftReleaseClient.expectedSha256', () {
    CraftRelease release({bool digest = true, bool sums = true}) {
      final json = _gridcraftJson();
      final assets = json['assets'] as List;
      if (!digest) (assets[1] as Map).remove('digest');
      if (!sums) assets.removeLast();
      return parseLatestRelease(_gridcraft, json);
    }

    test('SHA256SUMS e digest concordano: quello è l\'hash atteso', () async {
      final get = _FakeGet({_sumsUrl: _gridcraftSums});
      final hex = await CraftReleaseClient(
        getText: get.call,
      ).expectedSha256(release());
      expect(hex, _bundleHex);
      expect(get.urls, [_sumsUrl]);
      // A github.com download, not the API: no API Accept header.
      expect(get.headers.single, {'User-Agent': 'BrainiacPlus'});
    });

    test('non coincidono: eccezione, nessun hash restituito', () async {
      final tampered = _gridcraftSums.replaceFirst(
        '$_bundleHex  gridcraft-0.6.1-linux-x86_64.flatpak',
        '$_aarch64Hex  gridcraft-0.6.1-linux-x86_64.flatpak',
      );
      final get = _FakeGet({_sumsUrl: tampered});
      await expectLater(
        CraftReleaseClient(getText: get.call).expectedSha256(release()),
        throwsA(
          isA<CraftReleaseException>().having(
            (e) => e.message,
            'message',
            contains('non coincidono'),
          ),
        ),
      );
    });

    test('senza digest basta SHA256SUMS', () async {
      final get = _FakeGet({_sumsUrl: _gridcraftSums});
      expect(
        await CraftReleaseClient(
          getText: get.call,
        ).expectedSha256(release(digest: false)),
        _bundleHex,
      );
    });

    test('senza SHA256SUMS basta il digest, e niente richieste', () async {
      final get = _FakeGet({});
      expect(
        await CraftReleaseClient(
          getText: get.call,
        ).expectedSha256(release(sums: false)),
        _bundleHex,
      );
      expect(get.urls, isEmpty);
    });

    test('né digest né SHA256SUMS: si rifiuta', () async {
      final get = _FakeGet({});
      await expectLater(
        CraftReleaseClient(
          getText: get.call,
        ).expectedSha256(release(digest: false, sums: false)),
        throwsA(isA<CraftReleaseException>()),
      );
      expect(get.urls, isEmpty);
    });

    test(
      'SHA256SUMS che non elenca il bundle: si rifiuta, digest o no',
      () async {
        final get = _FakeGet({
          _sumsUrl: '$_aarch64Hex  gridcraft-0.6.1-linux-aarch64.flatpak\n',
        });
        // The digest alone does not stand in for a sums file that is there.
        for (final r in [release(), release(digest: false)]) {
          await expectLater(
            CraftReleaseClient(getText: get.call).expectedSha256(r),
            throwsA(
              isA<CraftReleaseException>().having(
                (e) => e.message,
                'message',
                allOf(
                  contains('non elenca'),
                  contains('gridcraft-0.6.1-linux-x86_64.flatpak'),
                ),
              ),
            ),
          );
        }
      },
    );
  });

  group('CraftReleaseClient.httpGetText (loopback, mai GitHub)', () {
    late _Server server;
    setUp(() async => server = await _Server.start());
    tearDown(() => server.close());

    test('200: il corpo, con User-Agent e le intestazioni date', () async {
      server.handle = (request) async {
        request.response.write('{"tag_name":"v0.6.1"}');
        await request.response.close();
      };
      final text = await CraftReleaseClient.httpGetText(
        server.url('/repos/x/releases/latest'),
        headers: const {'Accept': 'application/vnd.github+json'},
      );
      expect(text, '{"tag_name":"v0.6.1"}');
      final h = server.requests.single.headers;
      expect(h.value(HttpHeaders.userAgentHeader), 'BrainiacPlus');
      expect(h.value(HttpHeaders.acceptHeader), 'application/vnd.github+json');
    });

    test('segue il redirect, come i download di GitHub', () async {
      server.handle = (request) async {
        if (request.uri.path == '/download/SHA256SUMS.txt') {
          request.response
            ..statusCode = HttpStatus.found
            ..headers.set(HttpHeaders.locationHeader, '/objects/sums');
        } else {
          request.response.write('$_bundleHex  a.flatpak\n');
        }
        await request.response.close();
      };
      final text = await CraftReleaseClient.httpGetText(
        server.url('/download/SHA256SUMS.txt'),
      );
      expect(text, '$_bundleHex  a.flatpak\n');
      expect(server.requests.map((r) => r.uri.path), [
        '/download/SHA256SUMS.txt',
        '/objects/sums',
      ]);
    });

    test('403 a richieste finite: lo dice in italiano', () async {
      server.handle = (request) async {
        request.response
          ..statusCode = HttpStatus.forbidden
          ..headers.set('x-ratelimit-remaining', '0')
          ..write('{"message":"API rate limit exceeded"}');
        await request.response.close();
      };
      await expectLater(
        CraftReleaseClient.httpGetText(server.url('/repos/x/releases/latest')),
        throwsA(
          isA<CraftReleaseException>().having(
            (e) => e.message,
            'message',
            contains('limite'),
          ),
        ),
      );
    });

    test('404: nomina il percorso', () async {
      server.handle = (request) async {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
      };
      await expectLater(
        CraftReleaseClient.httpGetText(server.url('/repos/x/releases/latest')),
        throwsA(
          isA<CraftReleaseException>().having(
            (e) => e.message,
            'message',
            allOf(contains('/repos/x/releases/latest'), contains('404')),
          ),
        ),
      );
    });

    test(
      'nessuno in ascolto: CraftReleaseException, non SocketException',
      () async {
        final url = server.url('/x');
        await server.close();
        await expectLater(
          CraftReleaseClient.httpGetText(url),
          throwsA(
            isA<CraftReleaseException>().having(
              (e) => e.message,
              'message',
              contains('non raggiungibile'),
            ),
          ),
        );
      },
    );
  });
}
```

- [ ] **Step 2: Run it, expect FAIL**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && flutter test test/features/craft_apps/craft_release_test.dart
```

Expected: the file fails to load (`+0 -1: Some tests failed`) with `Error: Error when reading 'lib/features/craft_apps/craft_release.dart': No such file or directory` and `Error: Method not found: 'parseLatestRelease'`.

- [ ] **Step 3: Implementation**

Create `lib/features/craft_apps/craft_release.dart`:

```dart
/// The latest GitHub release of a craft app: which Flatpak bundle to fetch
/// and which SHA-256 it must have.
///
/// The suite's Flatpaks come from bundles whose origin remotes have no URL,
/// so `flatpak update` never sees a new version: the release on GitHub is
/// the only source. Unauthenticated (60 requests an hour), so it is asked
/// only on an explicit user action. Design:
/// `docs/superpowers/specs/2026-10-13-craft-suite-design.md` («B —
/// Management», «Security»).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'craft_suite.dart';

/// One release of one app, reduced to what the updater needs.
class CraftRelease {
  const CraftRelease({
    required this.version,
    required this.tag,
    required this.assetName,
    required this.assetUrl,
    required this.size,
    this.digestSha256,
    this.sumsUrl,
  });

  /// '0.6.1': the tag without its leading 'v', as `flatpak list` prints it.
  final String version;

  /// 'v0.6.1'
  final String tag;

  /// 'gridcraft-0.6.1-linux-x86_64.flatpak'
  final String assetName;

  /// Always HTTPS; GitHub redirects it to its object storage.
  final Uri assetUrl;

  /// Bytes, as the API declares them; 0 when it does not say.
  final int size;

  /// Lowercase hex from the API's `digest` (`sha256:<hex>`); null if absent.
  final String? digestSha256;

  /// The release's SHA256SUMS.txt; null if it has none.
  final Uri? sumsUrl;
}

/// GitHub could not be read, or what it said cannot be trusted. The message
/// is Italian and goes to the user as is.
class CraftReleaseException implements Exception {
  const CraftReleaseException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// GET [url] and return the body as text. Injectable so tests never reach
/// GitHub.
typedef HttpText =
    Future<String> Function(Uri url, {Map<String, String> headers});

const _userAgent = 'BrainiacPlus';
const _sumsName = 'SHA256SUMS.txt';

/// A version safe to put in a file name and an argv: starts with a digit,
/// no slashes.
final _version = RegExp(r'^[0-9][0-9A-Za-z.+~_-]*$');
final _digest = RegExp(r'^sha256:([0-9a-fA-F]{64})$');
final _sumLine = RegExp(r'^([0-9a-fA-F]{64})\s+\*?(\S.*)$');

/// The bundle for this machine (`<id>-<version>-linux-x86_64.flatpak`, the
/// launcher's being `artcraft-launcher-…`), its digest and the sums file,
/// from the JSON of `GET /repos/<repo>/releases/latest`.
///
/// Throws [CraftReleaseException] when the JSON is not a release, the tag
/// is not a version, the bundle is missing, or a URL is not HTTPS.
CraftRelease parseLatestRelease(CraftApp app, Object? json) {
  final tag = json is Map ? json['tag_name'] : null;
  final assets = json is Map ? json['assets'] : null;
  if (tag is! String || assets is! List) {
    throw CraftReleaseException(
      'GitHub non ha risposto con una release di ${app.name}.',
    );
  }
  final version = tag.startsWith('v') ? tag.substring(1) : tag;
  if (!_version.hasMatch(version)) {
    throw CraftReleaseException(
      'Versione non valida nell\'ultima release di ${app.name}: «$tag».',
    );
  }
  final wanted = '${app.id}-$version-linux-x86_64.flatpak';
  Map? bundle;
  Map? sums;
  for (final asset in assets) {
    if (asset is! Map) continue;
    final name = asset['name'];
    if (name == wanted) bundle ??= asset;
    if (name == _sumsName) sums ??= asset;
  }
  if (bundle == null) {
    throw CraftReleaseException(
      'La release $tag di ${app.name} non ha il pacchetto Flatpak per '
      'Linux x86_64 ($wanted).',
    );
  }
  final size = bundle['size'];
  return CraftRelease(
    version: version,
    tag: tag,
    assetName: wanted,
    assetUrl: _httpsUrl(bundle['browser_download_url'], wanted),
    size: size is num ? size.toInt() : 0,
    digestSha256: _sha256Digest(bundle['digest']),
    sumsUrl: sums == null
        ? null
        : _httpsUrl(sums['browser_download_url'], _sumsName),
  );
}

Uri _httpsUrl(Object? value, String what) {
  final url = value is String ? Uri.tryParse(value) : null;
  if (url == null || url.scheme != 'https' || url.host.isEmpty) {
    throw CraftReleaseException(
      'GitHub non dà un indirizzo HTTPS per $what: download rifiutato.',
    );
  }
  return url;
}

/// Only a well-formed SHA-256 counts: anything else is no digest at all.
String? _sha256Digest(Object? value) {
  final match = value is String ? _digest.firstMatch(value) : null;
  return match?.group(1)!.toLowerCase();
}

/// Reads a SHA256SUMS.txt: file name → lowercase hex.
///
/// Takes `<hex>  <name>` (sha256sum's text mode) and `<hex> *<name>`
/// (binary mode), CRLF line ends, and skips blank lines, `#` comments and
/// anything without a 64-digit hash. A name listed twice with two different
/// hashes is dropped: neither can be trusted.
Map<String, String> parseSha256Sums(String text) {
  final out = <String, String>{};
  final conflicting = <String>{};
  for (final raw in const LineSplitter().convert(text)) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final match = _sumLine.firstMatch(line);
    if (match == null) continue;
    final hex = match.group(1)!.toLowerCase();
    final name = match.group(2)!.trim();
    final previous = out[name];
    if (previous != null && previous != hex) conflicting.add(name);
    out[name] = hex;
  }
  for (final name in conflicting) {
    out.remove(name);
  }
  return out;
}

/// Asks GitHub for the latest release of a craft app and for the checksum
/// its bundle must match. Same shape as `OllamaAdmin`: the HTTP call is a
/// function, injected in tests.
class CraftReleaseClient {
  CraftReleaseClient({HttpText? getText}) : _getText = getText ?? httpGetText;

  final HttpText _getText;

  static const _apiHeaders = {
    'Accept': 'application/vnd.github+json',
    'User-Agent': _userAgent,
  };

  /// Release downloads live on github.com, not on the API: no API Accept.
  static const _downloadHeaders = {'User-Agent': _userAgent};

  static const _timeout = Duration(seconds: 20);

  /// `GET https://api.github.com/repos/<repo>/releases/latest`.
  Future<CraftRelease> latest(CraftApp app) async {
    final url = Uri.https(
      'api.github.com',
      '/repos/${app.repo}/releases/latest',
    );
    final text = await _getText(url, headers: _apiHeaders);
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      throw CraftReleaseException(
        'GitHub ha risposto con qualcosa che non è JSON per ${app.name}.',
      );
    }
    return parseLatestRelease(app, json);
  }

  /// The SHA-256 the downloaded bundle must have.
  ///
  /// With a SHA256SUMS.txt its line for the bundle is required, and must
  /// equal the API digest when there is one; without it the digest alone
  /// decides; with neither nothing can be verified, so it throws. Bundles
  /// are not GPG-signed: this is the only integrity guarantee.
  Future<String> expectedSha256(CraftRelease release) async {
    final digest = release.digestSha256;
    final sumsUrl = release.sumsUrl;
    if (sumsUrl == null) {
      if (digest != null) return digest;
      throw CraftReleaseException(
        'La release ${release.tag} non pubblica checksum per '
        '${release.assetName}: senza verifica non si installa.',
      );
    }
    final sums = parseSha256Sums(
      await _getText(sumsUrl, headers: _downloadHeaders),
    );
    final listed = sums[release.assetName];
    if (listed == null) {
      throw CraftReleaseException(
        '$_sumsName della release ${release.tag} non elenca '
        '${release.assetName}: senza verifica non si installa.',
      );
    }
    if (digest != null && digest != listed) {
      throw CraftReleaseException(
        'I checksum di ${release.assetName} non coincidono ($_sumsName e '
        'API di GitHub): installazione annullata.',
      );
    }
    return listed;
  }

  /// The default [HttpText]: dart:io, 20 s for the whole request, redirects
  /// followed (release downloads move to GitHub's object storage), always
  /// `User-Agent: BrainiacPlus` (GitHub refuses requests without one).
  /// Every failure is a [CraftReleaseException] in Italian.
  static Future<String> httpGetText(
    Uri url, {
    Map<String, String> headers = const {},
  }) async {
    final client = HttpClient()..connectionTimeout = _timeout;
    try {
      return await _get(client, url, headers).timeout(_timeout);
    } on TimeoutException {
      throw CraftReleaseException(
        'GitHub non ha risposto entro ${_timeout.inSeconds} secondi.',
      );
    } on IOException catch (e) {
      final why = e is SocketException ? (e.osError?.message ?? e.message) : e;
      throw CraftReleaseException('GitHub non raggiungibile ($why).');
    } finally {
      client.close(force: true);
    }
  }

  static Future<String> _get(
    HttpClient client,
    Uri url,
    Map<String, String> headers,
  ) async {
    final req = await client.getUrl(url);
    req.headers.set(HttpHeaders.userAgentHeader, _userAgent);
    headers.forEach(req.headers.set);
    final res = await req.close();
    final text = await res
        .transform(const Utf8Decoder(allowMalformed: true))
        .join();
    if (res.statusCode == HttpStatus.ok) return text;
    final remaining = res.headers.value('x-ratelimit-remaining');
    if (res.statusCode == HttpStatus.tooManyRequests ||
        (res.statusCode == HttpStatus.forbidden && remaining == '0')) {
      throw const CraftReleaseException(
        'GitHub ha raggiunto il limite di richieste senza accesso '
        '(60 l\'ora): riprova più tardi.',
      );
    }
    throw CraftReleaseException(
      'GitHub ha risposto ${res.statusCode} per ${url.path}.',
    );
  }
}
```

- [ ] **Step 4: Run, expect PASS**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && dart format lib/features/craft_apps/craft_release.dart test/features/craft_apps/craft_release_test.dart && flutter test test/features/craft_apps/craft_release_test.dart && flutter analyze && flutter test test/features/craft_apps/
```

Expected: `Formatted 2 files (0 changed)`, `+28: All tests passed!`, `No issues found!`, and the whole `test/features/craft_apps/` folder green (188 tests in the scratch run).

- [ ] **Step 5: Commit**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && git add lib/features/craft_apps/craft_release.dart test/features/craft_apps/craft_release_test.dart && git commit -F - <<'EOF'
feat(craft_apps): read the latest GitHub release and its expected SHA-256

The suite's Flatpaks come from bundles whose origin remotes have no URL,
so flatpak update never sees a new version: the GitHub release is the
only source. CraftReleaseClient.latest asks the API for
<id>-<ver>-linux-x86_64.flatpak (the launcher's artcraft-launcher-...),
its sha256 digest and the SHA256SUMS.txt asset; expectedSha256 requires
the sums line and the digest to agree when both exist, because the
bundles are not GPG-signed and the checksum is the only integrity check.
It refuses plain-HTTP URLs and tags that are not versions (the version
ends up in a file name and an argv). The HTTP call is injected, as in
OllamaAdmin: tests use a fake and a 127.0.0.1 server, never GitHub.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
EOF
```

---

### Task 3: Download, verify and install a release bundle (`CraftUpdater`)

> **Amendments (pre-flight D1, D4, D5 — binding, they override the text below).** Apply them in this task, with their tests, before committing.

**D1 — Task 3: the coverage gate fails.** `craft_updater.dart` is at 58/94 = 61.7%. The default downloader is never run, so redirects, non-200 answers and progress are untested, and five failure branches are not covered either.

Fix in `craft_updater.dart`:
- Wrong: `       _download = download ?? _httpDownload,`
- Correct: `       _download = download ?? httpDownload,`
- Wrong:
  ```dart
    /// dart:io GET that follows redirects (GitHub sends release assets to
    /// objects.githubusercontent.com) and writes chunk by chunk.
    static Future<void> _httpDownload(
  ```
- Correct:
  ```dart
    /// The default [Downloader]: dart:io GET that follows redirects (GitHub
    /// sends release assets to objects.githubusercontent.com) and writes chunk
    /// by chunk. Public so a test can drive it against a server on 127.0.0.1;
    /// GitHub is never contacted.
    static Future<void> httpDownload(
  ```

In `craft_updater_test.dart`, in `_FlatpakFake`:
- After `  Object? installError;` add:
  ```dart

    /// Se non è null, `list` risponde questo invece di [listOutput].
    ProcessRunResult? listResult;
  ```
- Wrong: `    return ProcessRunResult.ok(listOutput);`
- Correct: `    return listResult ?? ProcessRunResult.ok(listOutput);`

Then insert these tests after the last test («senza nessuna dimensione…»), before the closing `}` of `main`:
```dart
  test(
    'somme irraggiungibili (non CraftReleaseException): niente download',
    () async {
      releases.error = const SocketException('rete giù');

      final result = await updater.installOrUpdate(gridcraft, _release());

      expect(result.ok, isFalse);
      expect(result.message, contains('rete giù'));
      expect(download.urls, isEmpty);
      expect(temps, isEmpty);
    },
  );

  test('la cartella temporanea non si crea: niente download', () async {
    updater = CraftUpdater(
      service: CraftSuiteService(
        runner: flatpak,
        isLinux: true,
        pathExists: (_) => true,
      ),
      releases: releases,
      download: download.call,
      createTemp: () async => throw const FileSystemException('disco pieno'),
      runner: flatpak,
    );

    final result = await updater.installOrUpdate(gridcraft, _release());

    expect(result.ok, isFalse);
    expect(result.message, contains('cartella temporanea'));
    expect(download.urls, isEmpty);
    expect(flatpak.calls, isEmpty);
  });

  test('il pacchetto scaricato non si legge: flatpak non parte', () async {
    updater = CraftUpdater(
      service: CraftSuiteService(
        runner: flatpak,
        isLinux: true,
        pathExists: (_) => true,
      ),
      releases: releases,
      download: download.call,
      sha256: (_) async => throw const FileSystemException('illeggibile'),
      createTemp: () async {
        final dir = await Directory.systemTemp.createTemp('craft_updater_');
        temps.add(dir);
        return dir;
      },
      runner: flatpak,
    );

    final result = await updater.installOrUpdate(gridcraft, _release());

    expect(result.ok, isFalse);
    expect(result.message, contains('illeggibile'));
    expect(flatpak.calls, isEmpty);
    expectTempGone();
  });

  test('flatpak che non parte è un fallimento, non un\'eccezione', () async {
    flatpak.installError = const ProcessException('/usr/bin/flatpak', []);

    final result = await updater.installOrUpdate(gridcraft, _release());

    expect(result.ok, isFalse);
    expect(result.message, contains('non è partito'));
    expectTempGone();
  });

  test('installata ma la lista non si rilegge: fallisce col motivo', () async {
    flatpak.listResult = const ProcessRunResult.failed('lista rotta');

    final result = await updater.installOrUpdate(gridcraft, _release());

    expect(result.ok, isFalse);
    expect(result.message, contains('non riesco a verificare'));
    expect(result.message, contains('lista rotta'));
    expect(flatpak.installs, hasLength(1));
    expectTempGone();
  });

  group('CraftUpdater.httpDownload (loopback, mai GitHub)', () {
    late HttpServer server;
    late Directory dir;
    final requests = <HttpRequest>[];

    setUp(() async {
      requests.clear();
      dir = await Directory.systemTemp.createTemp('craft_download_');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    });
    tearDown(() async {
      await server.close(force: true);
      if (dir.existsSync()) await dir.delete(recursive: true);
    });

    Uri url(String path) => Uri.parse('http://127.0.0.1:${server.port}$path');

    test('segue il redirect, scrive il file e conta i byte', () async {
      server.listen((request) async {
        requests.add(request);
        if (request.uri.path == '/download/a.flatpak') {
          request.response
            ..statusCode = HttpStatus.found
            ..headers.set(HttpHeaders.locationHeader, '/objects/a');
        } else {
          request.response
            ..contentLength = 3
            ..add(const [0x61, 0x62, 0x63]);
        }
        await request.response.close();
      });
      final target = File('${dir.path}/a.flatpak');
      final seen = <(int, int?)>[];

      await CraftUpdater.httpDownload(
        url('/download/a.flatpak'),
        target,
        onProgress: (received, total) => seen.add((received, total)),
      );

      expect(target.readAsStringSync(), 'abc');
      expect(seen.last, (3, 3));
      expect(requests.map((r) => r.uri.path), [
        '/download/a.flatpak',
        '/objects/a',
      ]);
      expect(
        requests.first.headers.value(HttpHeaders.userAgentHeader),
        'BrainiacPlus',
      );
    });

    test('un 404 è un errore, non un file vuoto da installare', () async {
      server.listen((request) async {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
      });

      await expectLater(
        CraftUpdater.httpDownload(url('/x'), File('${dir.path}/x.flatpak')),
        throwsA(
          isA<HttpException>().having((e) => e.message, 'message', 'HTTP 404'),
        ),
      );
      expect(File('${dir.path}/x.flatpak').existsSync(), isFalse);
    });
  });
```
Result: 20/20 tests pass and coverage rises to 90/94 = 95.7%. Task 3 Step 4 then expects `+20: All tests passed!`.

**D5 — Task 3, minor: `_httpDownload` has no timeout on the response headers.** The 60 s stall timeout covers only the body, so a server that accepts the connection and never answers hangs the row forever.
- Wrong:
  ```dart
        final response = await request.close();
        if (response.statusCode != HttpStatus.ok) {
  ```
- Correct:
  ```dart
        // Headers too: a server that accepts and never answers must not hang
        // the row; the 60 s below only covers the body.
        final response = await request.close().timeout(
          const Duration(seconds: 60),
        );
        if (response.statusCode != HttpStatus.ok) {
  ```

**D4 — Tasks 2 and 3, Step 4: the expected test counts are wrong when the tasks run in order.** Each count was measured in a separate scratch copy that did not include the earlier tasks.
- Task 2, wrong: `(188 tests in the scratch run)` → correct: `(190 tests: 160 existing + 2 from Task 1 + 28 new)`
- Task 3, wrong: `` ends with `+173: All tests passed!` (160 existing tests plus 13 new) `` → correct: `` ends with `+203: All tests passed!` (160 existing, 30 from Tasks 1–2, 13 new) ``. With D1 it becomes `+210`.
- For reference, the craft_apps folder then reads +230 after Task 4 (+238 with D1 and D2) and +242 after Task 5 (+250 with the fixes).


**Files:**
- Create: `lib/features/craft_apps/craft_updater.dart`
- Test: `test/features/craft_apps/craft_updater_test.dart`
- Modify: none. `CraftSuiteService` is reused as it is. It has a public `flatpakPath` (line 56), `unavailableReason` (lines 96–103) and `installed()` (lines 109–129), which throws `CraftSuiteException` (lines 26–33). `ProcessRunner`, `SystemProcessRunner` and `ProcessRunResult.combined` are in `lib/core/services/process_runner.dart` (lines 4–77).

**Interfaces:**
- Consumes:
  - Task 1: `package:crypto` as a direct dependency (`crypto.sha256.bind(Stream<List<int>>)` → `Stream<Digest>`).
  - Task 2: `CraftRelease{version, tag, assetName, assetUrl, size, digestSha256, sumsUrl}`, `CraftReleaseException(message)`, `HttpText`, `CraftReleaseClient({HttpText? getText})`, and `Future<String> CraftReleaseClient.expectedSha256(CraftRelease)`.
  - Existing code: `CraftSuiteService.flatpakPath`, `.unavailableReason`, `.installed()`, `CraftSuiteException`, `CraftApp.id`/`.name`, `CraftInstall.version`, `ProcessRunner.run(executable, args, {timeout})`, `SystemProcessRunner`.
- Produces (exactly as in the contract):
  ```dart
  typedef Downloader = Future<void> Function(Uri url, File target, {void Function(int received, int? total)? onProgress});
  typedef FileSha256 = Future<String> Function(File file);
  class CraftUpdateResult { const CraftUpdateResult.ok(this.message, this.version); const CraftUpdateResult.failed(this.message); final bool ok; final String message; final String? version; }
  class CraftUpdater {
    CraftUpdater({required CraftSuiteService service, CraftReleaseClient? releases, Downloader? download, FileSha256? sha256, Future<Directory> Function()? createTemp, ProcessRunner? runner});
    Future<CraftUpdateResult> installOrUpdate(CraftApp app, CraftRelease release, {void Function(double? fraction)? onProgress});
  }
  ```
- Behaviour Task 4/5 can rely on:
  - Order of checks:
    1. `unavailableReason`
    2. HTTPS-only `assetUrl`
    3. `expectedSha256` is fetched **before** the download, so nothing is downloaded when the two published sums disagree or are both missing
    4. A temp directory is created
    5. Download
    6. Hash
    7. `flatpak install`
    8. `installed()` must show `release.version`
    9. The temp directory is deleted in `finally`
  - `onProgress` receives download fractions (from Content-Length, or `release.size` when there is no Content-Length, or `null` when neither is known). It then receives one `null` while the bundle is verified and installed.
  - The bundle is saved as `<tempdir>/<app.id>.flatpak`. The name is never taken from the API's asset name, because that comes from the network.

- [ ] **Step 1: Write the failing test**

  This mirrors `FakeRunner` and `FakeStarter` in `test/features/craft_apps/craft_suite_service_test.dart`: they record every call and return a scripted result. One `_FlatpakFake` is given to both the service and the updater, so `list` after a successful `install` behaves like the real flatpak. `_FakeReleases` extends `CraftReleaseClient`, and its `getText` throws, so the test never touches the network. The happy path does not inject a hash: it runs the real streaming SHA-256 over «abc», whose digest is the FIPS 180-2 test vector.

  `test/features/craft_apps/craft_updater_test.dart`:
  ```dart
  import 'dart:async';
  import 'dart:io';

  import 'package:brainiac_plus/core/services/process_runner.dart';
  import 'package:brainiac_plus/features/craft_apps/craft_release.dart';
  import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
  import 'package:brainiac_plus/features/craft_apps/craft_suite_service.dart';
  import 'package:brainiac_plus/features/craft_apps/craft_updater.dart';
  import 'package:flutter_test/flutter_test.dart';

  /// SHA-256 di «abc» (FIPS 180-2): il contenuto che il finto download scrive.
  const _abcSha =
      'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad';

  const _before = 'ai.storyteller.gridcraft\t0.5.0\tuser\n';
  const _after = 'ai.storyteller.gridcraft\t0.6.1\tuser\n';

  /// Un flatpak finto, come `FakeRunner` di craft_suite_service_test: registra
  /// ogni chiamata e risponde per sottocomando. `list` dà [listOutput];
  /// `install` dà [installResult] e, se riesce, la lista diventa [afterInstall]
  /// (come farebbe il vero flatpak). Lo usano sia il servizio sia l'updater.
  class _FlatpakFake implements ProcessRunner {
    String listOutput = _before;
    String afterInstall = _after;
    ProcessRunResult installResult = const ProcessRunResult.ok(
      'Installing… done',
    );

    /// Se non è null, `install` lo lancia (es. TimeoutException).
    Object? installError;

    final calls = <List<String>>[];
    final timeouts = <Duration?>[];

    List<List<String>> get installs =>
        calls.where((c) => c.length > 1 && c[1] == 'install').toList();

    @override
    Future<ProcessRunResult> run(
      String executable,
      List<String> args, {
      Duration? timeout,
    }) async {
      calls.add([executable, ...args]);
      timeouts.add(timeout);
      if (args.first == 'install') {
        final e = installError;
        if (e != null) throw e;
        if (installResult.ok) listOutput = afterInstall;
        return installResult;
      }
      return ProcessRunResult.ok(listOutput);
    }
  }

  Future<String> _noNetwork(
    Uri url, {
    Map<String, String> headers = const {},
  }) async => throw StateError('rete vietata nei test: $url');

  /// Le somme pubblicate, senza GitHub: risponde [sha] o lancia [error].
  class _FakeReleases extends CraftReleaseClient {
    _FakeReleases() : super(getText: _noNetwork);

    String sha = _abcSha;
    Object? error;
    int calls = 0;

    @override
    Future<String> expectedSha256(CraftRelease release) async {
      calls++;
      final e = error;
      if (e != null) throw e;
      return sha;
    }
  }

  /// Un download finto: scrive [bytes] nel file e riporta [steps] come
  /// avanzamento; se [error] non è null lo lancia a metà.
  class _FakeDownload {
    /// «abc».
    final bytes = const [0x61, 0x62, 0x63];
    List<(int, int?)> steps = const [(0, 3), (3, 3)];
    Object? error;
    final urls = <Uri>[];
    final targets = <String>[];

    Future<void> call(
      Uri url,
      File target, {
      void Function(int received, int? total)? onProgress,
    }) async {
      urls.add(url);
      targets.add(target.path);
      await target.writeAsBytes(bytes);
      final e = error;
      if (e != null) throw e;
      for (final (received, total) in steps) {
        onProgress?.call(received, total);
      }
    }
  }

  final gridcraft = craftAppById('gridcraft')!;

  CraftRelease _release({String scheme = 'https', int size = 3}) => CraftRelease(
    version: '0.6.1',
    tag: 'v0.6.1',
    assetName: 'gridcraft-0.6.1-linux-x86_64.flatpak',
    assetUrl: Uri.parse(
      '$scheme://github.com/storytold/gridcraft/releases/download/v0.6.1/'
      'gridcraft-0.6.1-linux-x86_64.flatpak',
    ),
    size: size,
    digestSha256: _abcSha,
  );

  void main() {
    late _FlatpakFake flatpak;
    late _FakeReleases releases;
    late _FakeDownload download;
    late List<Directory> temps;
    late CraftUpdater updater;

    CraftUpdater build({bool isLinux = true, bool injectSha = false}) =>
        CraftUpdater(
          service: CraftSuiteService(
            runner: flatpak,
            isLinux: isLinux,
            pathExists: (_) => true,
          ),
          releases: releases,
          download: download.call,
          // Senza iniezione gira lo SHA-256 vero (package:crypto, in streaming).
          sha256: injectSha ? (_) async => _abcSha.toUpperCase() : null,
          createTemp: () async {
            final dir = await Directory.systemTemp.createTemp('craft_updater_');
            temps.add(dir);
            return dir;
          },
          runner: flatpak,
        );

    setUp(() {
      flatpak = _FlatpakFake();
      releases = _FakeReleases();
      download = _FakeDownload();
      temps = [];
      updater = build();
    });

    tearDown(() async {
      for (final dir in temps) {
        if (dir.existsSync()) await dir.delete(recursive: true);
      }
    });

    void expectTempGone() {
      expect(temps, hasLength(1));
      expect(temps.single.existsSync(), isFalse);
    }

    test('scarica, verifica, installa e controlla la versione', () async {
      final result = await updater.installOrUpdate(gridcraft, _release());

      expect(result.ok, isTrue, reason: result.message);
      expect(result.version, '0.6.1');
      expect(result.message, contains('GridCraft 0.6.1'));
      expect(download.urls, [_release().assetUrl]);
      // Il nome del file è nostro, non quello che dice l'API: sta nella
      // cartella temporanea e finisce in .flatpak (flatpak lo riconosce così).
      expect(download.targets.single, '${temps.single.path}/gridcraft.flatpak');
      expect(flatpak.installs, [
        [
          '/usr/bin/flatpak',
          'install',
          '--user',
          '-y',
          '--noninteractive',
          download.targets.single,
        ],
      ]);
      final i = flatpak.calls.indexWhere((c) => c[1] == 'install');
      expect(flatpak.timeouts[i], const Duration(minutes: 10));
      // Dopo l'installazione la lista viene riletta.
      expect(flatpak.calls.last[1], 'list');
      expect(releases.calls, 1);
      expectTempGone();
    });

    test('la somma si confronta senza badare alle maiuscole', () async {
      updater = build(injectSha: true);

      final result = await updater.installOrUpdate(gridcraft, _release());

      expect(result.ok, isTrue, reason: result.message);
    });

    test('somma diversa: flatpak non parte mai', () async {
      releases.sha = '0' * 64;

      final result = await updater.installOrUpdate(gridcraft, _release());

      expect(result.ok, isFalse);
      expect(result.version, isNull);
      expect(result.message, contains('SHA-256'));
      expect(flatpak.calls, isEmpty);
      expectTempGone();
    });

    test('senza somma attesa non scarica nemmeno', () async {
      releases.error = const CraftReleaseException(
        'La somma di SHA256SUMS.txt e il digest non coincidono.',
      );

      final result = await updater.installOrUpdate(gridcraft, _release());

      expect(result.ok, isFalse);
      expect(result.message, contains('non coincidono'));
      expect(download.urls, isEmpty);
      expect(flatpak.calls, isEmpty);
      expect(temps, isEmpty);
    });

    test(
      'install con exit diverso da 0: fallisce con quello che ha detto',
      () async {
        flatpak.installResult = const ProcessRunResult(
          exitCode: 1,
          stdout: '',
          stderr: 'error: Unable to load summary',
        );

        final result = await updater.installOrUpdate(gridcraft, _release());

        expect(result.ok, isFalse);
        expect(result.message, contains('codice 1'));
        expect(result.message, contains('Unable to load summary'));
        expectTempGone();
      },
    );

    test('install che non finisce in tempo è un fallimento', () async {
      flatpak.installError = TimeoutException('flatpak install');

      final result = await updater.installOrUpdate(gridcraft, _release());

      expect(result.ok, isFalse);
      expect(result.message, contains('10 minuti'));
      expectTempGone();
    });

    test('versione non aggiornata dopo l\'installazione: fallisce', () async {
      flatpak.afterInstall = _before;

      final result = await updater.installOrUpdate(gridcraft, _release());

      expect(result.ok, isFalse);
      expect(result.message, contains('0.5.0'));
      expect(result.message, contains('0.6.1'));
      expect(flatpak.installs, hasLength(1));
      expectTempGone();
    });

    test('download che si rompe: niente install e cartella tolta', () async {
      download.error = const SocketException('Connection reset by peer');

      final result = await updater.installOrUpdate(gridcraft, _release());

      expect(result.ok, isFalse);
      expect(result.message, contains('Connection reset by peer'));
      expect(flatpak.calls, isEmpty);
      expectTempGone();
    });

    test('servizio non disponibile: nessun download, nessuna cartella', () async {
      updater = build(isLinux: false);

      final result = await updater.installOrUpdate(gridcraft, _release());

      expect(result.ok, isFalse);
      expect(result.message, contains('Linux'));
      expect(download.urls, isEmpty);
      expect(releases.calls, 0);
      expect(flatpak.calls, isEmpty);
      expect(temps, isEmpty);
    });

    test('un bundle fuori da HTTPS non si scarica', () async {
      final result = await updater.installOrUpdate(
        gridcraft,
        _release(scheme: 'http'),
      );

      expect(result.ok, isFalse);
      expect(result.message, contains('HTTPS'));
      expect(download.urls, isEmpty);
      expect(flatpak.calls, isEmpty);
      expect(temps, isEmpty);
    });

    test('avanzamento: frazioni del download, poi indeterminato', () async {
      download.steps = const [(0, 4), (1, 4), (2, 4), (4, 4)];
      final seen = <double?>[];

      await updater.installOrUpdate(gridcraft, _release(), onProgress: seen.add);

      // null mentre verifica e installa: flatpak non dice a che punto è.
      expect(seen, [0.0, 0.25, 0.5, 1.0, null]);
    });

    test('senza Content-Length usa la dimensione dell\'API', () async {
      download.steps = const [(1, null), (3, null)];
      final seen = <double?>[];

      await updater.installOrUpdate(
        gridcraft,
        _release(size: 4),
        onProgress: seen.add,
      );

      expect(seen, [0.25, 0.75, null]);
    });

    test('senza nessuna dimensione l\'avanzamento è indeterminato', () async {
      download.steps = const [(1, null)];
      final seen = <double?>[];

      await updater.installOrUpdate(
        gridcraft,
        _release(size: 0),
        onProgress: seen.add,
      );

      expect(seen, [null, null]);
    });
  }
  ```

- [ ] **Step 2: Run it, expect FAIL**

  ```bash
  cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && flutter test test/features/craft_apps/craft_updater_test.dart
  ```
  Expected: the file fails to load with a compile error:
  ```
  Error: Error when reading 'lib/features/craft_apps/craft_updater.dart': No such file or directory
  Error: 'CraftUpdater' isn't a type.
  ```
  followed by `Some tests failed.` This was checked in a scratch copy with the Task 1 and Task 2 stand-ins in place.

- [ ] **Step 3: Implementation**

  Create `lib/features/craft_apps/craft_updater.dart`:
  ```dart
  import 'dart:async';
  import 'dart:io';

  import 'package:crypto/crypto.dart' as crypto;
  import 'package:path/path.dart' as p;

  import '../../core/services/process_runner.dart';
  import 'craft_release.dart';
  import 'craft_suite.dart';
  import 'craft_suite_service.dart';

  /// Streams [url] into [target], reporting bytes as they arrive. Throws on
  /// anything but a 200. Injectable so tests never touch the network.
  typedef Downloader =
      Future<void> Function(
        Uri url,
        File target, {
        void Function(int received, int? total)? onProgress,
      });

  /// Lowercase hex SHA-256 of [file]'s content.
  typedef FileSha256 = Future<String> Function(File file);

  /// Outcome of an install or update, for the row, the card and the activity
  /// log.
  class CraftUpdateResult {
    const CraftUpdateResult.ok(this.message, this.version) : ok = true;
    const CraftUpdateResult.failed(this.message) : ok = false, version = null;

    final bool ok;

    /// Italian, shown to the user as is.
    final String message;

    /// The version flatpak reports after the install; null on failure.
    final String? version;
  }

  /// Installs or updates one app of the suite from its GitHub release bundle.
  ///
  /// The bundles are not GPG-signed and their origin remotes have no URL
  /// (spec «Measured facts»), so `flatpak update` never sees them: the only
  /// path is download → SHA-256 against the published sums → `flatpak install
  /// --user` of the bundle, which upgrades in place. Same posture as
  /// [CraftSuiteService]: the absolute flatpak path, argv only, never
  /// pkexec/sudo, and a refusal with an Italian reason instead of an exception.
  class CraftUpdater {
    CraftUpdater({
      required CraftSuiteService service,
      CraftReleaseClient? releases,
      Downloader? download,
      FileSha256? sha256,
      Future<Directory> Function()? createTemp,
      ProcessRunner? runner,
    }) : _service = service,
         _releases = releases ?? CraftReleaseClient(),
         _download = download ?? _httpDownload,
         _sha256 = sha256 ?? _sha256OfFile,
         _createTemp = createTemp ?? _systemTemp,
         _runner = runner ?? const SystemProcessRunner();

    final CraftSuiteService _service;
    final CraftReleaseClient _releases;
    final Downloader _download;
    final FileSha256 _sha256;
    final Future<Directory> Function() _createTemp;
    final ProcessRunner _runner;

    /// A bundle is a few hundred MB and flatpak may also pull a runtime.
    static const _installTimeout = Duration(minutes: 10);

    static Future<Directory> _systemTemp() =>
        Directory.systemTemp.createTemp('brainiac-craft-');

    /// Streams the file through package:crypto: a bundle never sits in memory.
    static Future<String> _sha256OfFile(File file) async {
      final digest = await crypto.sha256.bind(file.openRead()).first;
      return digest.toString();
    }

    /// dart:io GET that follows redirects (GitHub sends release assets to
    /// objects.githubusercontent.com) and writes chunk by chunk.
    static Future<void> _httpDownload(
      Uri url,
      File target, {
      void Function(int received, int? total)? onProgress,
    }) async {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 20)
        ..userAgent = 'BrainiacPlus';
      try {
        final request = await client.getUrl(url);
        request.followRedirects = true;
        final response = await request.close();
        if (response.statusCode != HttpStatus.ok) {
          await response.drain<void>();
          throw HttpException('HTTP ${response.statusCode}', uri: url);
        }
        final total = response.contentLength >= 0 ? response.contentLength : null;
        final sink = target.openWrite();
        var received = 0;
        try {
          // A stalled connection fails instead of hanging the row forever.
          await for (final chunk in response.timeout(
            const Duration(seconds: 60),
          )) {
            sink.add(chunk);
            received += chunk.length;
            onProgress?.call(received, total);
          }
        } finally {
          await sink.close();
        }
      } finally {
        client.close(force: true);
      }
    }

    /// Fresh temp dir → download (progress) → its SHA-256 must equal
    /// [CraftReleaseClient.expectedSha256] → `flatpak install --user -y
    /// --noninteractive` of the bundle (10 min) → [CraftSuiteService.installed]
    /// must report [CraftRelease.version] for [app] → the temp dir is deleted.
    ///
    /// The expected sum is asked first: when the two published sources
    /// disagree or are missing, nothing is downloaded. On a checksum mismatch
    /// flatpak is never run. [onProgress] gets the download fraction, then
    /// null (indeterminate) while verifying and installing.
    Future<CraftUpdateResult> installOrUpdate(
      CraftApp app,
      CraftRelease release, {
      void Function(double? fraction)? onProgress,
    }) async {
      final reason = _service.unavailableReason;
      if (reason != null) return CraftUpdateResult.failed(reason);
      final label = '${app.name} ${release.version}';
      if (release.assetUrl.scheme != 'https') {
        return CraftUpdateResult.failed(
          'Il pacchetto di $label non arriva in HTTPS: non lo scarico.',
        );
      }

      final String expected;
      try {
        expected = _normalizeHex(await _releases.expectedSha256(release));
      } on CraftReleaseException catch (e) {
        return CraftUpdateResult.failed(
          'Non posso verificare $label: ${e.message}',
        );
      } on Exception catch (e) {
        return CraftUpdateResult.failed(
          'Non trovo le somme SHA-256 di $label: $e',
        );
      }

      final Directory dir;
      try {
        dir = await _createTemp();
      } on FileSystemException catch (e) {
        return CraftUpdateResult.failed(
          'Non riesco a creare una cartella temporanea: ${e.message}',
        );
      }
      try {
        return await _downloadVerifyInstall(
          app,
          release,
          label,
          expected,
          dir,
          onProgress,
        );
      } finally {
        try {
          await dir.delete(recursive: true);
        } on FileSystemException {
          // Already gone, or the OS cleans systemTemp anyway.
        }
      }
    }

    Future<CraftUpdateResult> _downloadVerifyInstall(
      CraftApp app,
      CraftRelease release,
      String label,
      String expected,
      Directory dir,
      void Function(double? fraction)? onProgress,
    ) async {
      // Our name, not the API's: the asset name comes from the network and
      // must not pick the path. `.flatpak` is how flatpak recognizes a bundle.
      final file = File(p.join(dir.path, '${app.id}.flatpak'));
      try {
        await _download(
          release.assetUrl,
          file,
          onProgress: (received, total) {
            final size = total ?? (release.size > 0 ? release.size : null);
            onProgress?.call(
              size == null || size <= 0
                  ? null
                  : (received / size).clamp(0.0, 1.0).toDouble(),
            );
          },
        );
      } on Exception catch (e) {
        return CraftUpdateResult.failed('Download di $label non riuscito: $e');
      }
      onProgress?.call(null);

      final String actual;
      try {
        actual = _normalizeHex(await _sha256(file));
      } on FileSystemException catch (e) {
        return CraftUpdateResult.failed(
          'Non riesco a leggere il pacchetto scaricato di $label: ${e.message}',
        );
      }
      if (actual != expected) {
        return CraftUpdateResult.failed(
          'Il pacchetto scaricato di $label non corrisponde alla somma SHA-256 '
          'pubblicata (attesa ${_short(expected)}, ottenuta ${_short(actual)}): '
          'non lo installo.',
        );
      }

      final ProcessRunResult r;
      try {
        r = await _runner.run(_service.flatpakPath, [
          'install',
          '--user',
          '-y',
          '--noninteractive',
          file.path,
        ], timeout: _installTimeout);
      } on TimeoutException {
        return CraftUpdateResult.failed(
          'flatpak install di $label non ha finito entro '
          '${_installTimeout.inMinutes} minuti.',
        );
      } on Exception catch (e) {
        return CraftUpdateResult.failed('flatpak install non è partito: $e');
      }
      if (!r.ok) {
        final said = r.combined;
        return CraftUpdateResult.failed(
          'flatpak install di $label è uscito con codice ${r.exitCode}'
          '${said.isEmpty ? '' : ': $said'}',
        );
      }

      final Map<String, CraftInstall> now;
      try {
        now = await _service.installed();
      } on CraftSuiteException catch (e) {
        return CraftUpdateResult.failed(
          'Installata, ma non riesco a verificare $label: ${e.message}',
        );
      }
      final got = now[app.id]?.version.trim();
      if (got != release.version) {
        return CraftUpdateResult.failed(
          'Dopo l\'installazione flatpak riporta ${app.name} '
          '${got == null || got.isEmpty ? 'senza versione' : got}, '
          'non ${release.version}.',
        );
      }
      return CraftUpdateResult.ok('$label installata e verificata.', got);
    }

    static String _normalizeHex(String hex) => hex.trim().toLowerCase();

    static String _short(String hex) =>
        hex.length > 12 ? '${hex.substring(0, 12)}…' : hex;
  }
  ```

- [ ] **Step 4: Run, expect PASS**

  ```bash
  cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && dart format lib/features/craft_apps/craft_updater.dart test/features/craft_apps/craft_updater_test.dart && flutter test test/features/craft_apps/craft_updater_test.dart && flutter analyze lib/features/craft_apps/craft_updater.dart test/features/craft_apps/craft_updater_test.dart && flutter test test/features/craft_apps/
  ```
  Expected:
  - The format step reports `0 changed`.
  - The new test file ends with `+13: All tests passed!`.
  - The analyzer reports `No issues found!`.
  - The whole craft_apps folder ends with `+173: All tests passed!` (160 existing tests plus 13 new).

  Then run the global gate: `dart format lib test && flutter analyze && flutter test`.

- [ ] **Step 5: Commit**

  ```bash
  cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && git add lib/features/craft_apps/craft_updater.dart test/features/craft_apps/craft_updater_test.dart && git commit -m "$(cat <<'EOF'
  feat(craft_apps): download, verify and install a suite release bundle

  The suite's Flatpak remotes have no URL, so flatpak update never sees a
  new version: updating means fetching the GitHub bundle and installing it
  with flatpak install --user, which upgrades in place. The bundles are not
  GPG-signed, so the published SHA-256 is the only integrity guarantee.

  CraftUpdater asks for the expected sum first (nothing is downloaded when
  SHA256SUMS.txt and the API digest disagree), streams the bundle over
  HTTPS into a fresh temp dir under a name of our own, hashes it with
  package:crypto without loading it in memory, never runs flatpak on a
  mismatch, re-reads flatpak list to confirm the new version, and always
  deletes the temp dir. Progress is reported as download fractions, then
  indeterminate while flatpak works. Every failure is an Italian reason,
  never an exception, like CraftSuiteService.

  Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
  EOF
  )"
  ```

**How this was checked:** in a scratch copy at `/tmp/claude-1000/-home-utente-BrainiacPlus--claude-worktrees-suite-installation-config-cfed05/3c3ed9d5-d855-4d51-9b92-7ccc1018bc44/scratchpad/planB/scratch-3/`. The copy had the Task 1 `crypto: ^3.0.7` line and a stand-in `craft_release.dart` that follows the Task 2 contract signatures.
- Before the implementation existed, the test failed to load with the compile error shown in Step 2.
- After it, all 13 tests passed, `flutter analyze` found no issues, the format check found nothing to change, and all 173 craft_apps tests passed.
- Two deliberate breakages were each caught: disabling the checksum comparison failed «somma diversa: flatpak non parte mai», and removing the temp-dir delete failed three tests.

**Known limitation (flagged, not fixed here):** `SystemProcessRunner` applies its timeout with `Future.timeout`, which does not kill the process. If `flatpak install` takes more than 10 minutes, the user sees a failure, but flatpak keeps running while `finally` deletes the bundle it is reading. Killing the process on timeout would mean changing `process_runner.dart`, which is outside this task.

---

### Task 4: Update state and controller (`craft_updates_provider.dart`)

> **Amendments (pre-flight D2 + D3 — binding, they override the text below; controller ruling: failures ARE logged, like PackageController).**

**D2 — Task 4: race in `installOrUpdate` that allows a second download.** On success, the plan clears `progress` before `await refreshSuite`. While `flatpak list` is still running, the row and the card show «Aggiorna» enabled against the old version, and a click there downloads and installs the same bundle again. The new test below fails on the plan's code and passes with the fix.

- Wrong:
  ```dart
      // After dispose the provider's ref is gone; flatpak finished anyway.
      if (!mounted) return result;
      state = state.copyWith(
        progress: _without(state.progress, app.id),
        errors: result.ok ? null : {...state.errors, app.id: result.message},
      );
      if (result.ok) {
        _logInstall(result.message);
        await refreshSuite?.call();
      }
      return result;
  ```
- Correct:
  ```dart
      // After dispose the provider's ref is gone; flatpak finished anyway.
      if (!mounted) return result;
      if (result.ok) {
        _logInstall(result.message);
        // Re-read before the row stops being busy: until the new version is
        // in the list the row would offer «Aggiorna» again, and a click in
        // that gap downloads and installs the same bundle a second time.
        await refreshSuite?.call();
        if (!mounted) return result;
      }
      state = state.copyWith(
        progress: _without(state.progress, app.id),
        errors: result.ok ? null : {...state.errors, app.id: result.message},
      );
      return result;
  ```
- Test to add in group `installOrUpdate`, before `test('un updater che lancia non lascia l\'app occupata'`:
  ```dart
        test('resta occupata finché la suite non è riletta: niente secondo '
            '«Aggiorna» nel mezzo', () async {
          await knowLatest();
          final reread = Completer<Map<String, CraftInstall>>();
          service.installedGate = reread;

          final pending = controller().installOrUpdate(gridcraft);
          await Future<void>.delayed(Duration.zero);
          expect(service.installedCalls, 1);
          expect(state().isBusy('gridcraft'), isTrue);

          reread.complete({
            'gridcraft': const CraftInstall(
              version: '0.6.1',
              installation: 'user',
            ),
          });
          await pending;
          expect(state().isBusy('gridcraft'), isFalse);
        });
  ```
- Task 4 Step 4 then expects `+28: All tests passed!`.

**D3 — Task 4: failed installs are not logged (a judgment call against the spec).** The spec says installOrUpdate is "Logged to the activity log", and `PackageController` logs successes and failures alike as an audit trail. The plan logs successes only, so an aborted SHA-256 mismatch leaves no record. If you want failures logged, apply this on top of D2:

- Wrong:
  ```dart
      if (!mounted) return result;
      if (result.ok) {
        _logInstall(result.message);
  ```
- Correct:
  ```dart
      if (!mounted) return result;
      // Successes and failures alike, like PackageController: a refused
      // checksum is exactly what the activity log is for.
      _logInstall(result);
      if (result.ok) {
  ```
- Wrong:
  ```dart
    void _logInstall(String description) {
      onActivity?.call(
        ActivityEntry(
          type: ActivityType.packages,
          title: 'App creativa installata',
          description: description,
  ```
- Correct:
  ```dart
    void _logInstall(CraftUpdateResult result) {
      onActivity?.call(
        ActivityEntry(
          type: ActivityType.packages,
          title: result.ok
              ? 'App creativa installata'
              : 'App creativa non installata',
          description: result.message,
  ```
- In the test file, wrong: `'fallito: errore sulla riga, niente registro, niente rilettura',` → correct: `'fallito: errore sulla riga e nel registro, niente rilettura',`
- In the test file, wrong: `          expect(container.read(activityLogProvider), isEmpty);` (the one in that same test) → correct:
  ```dart
            final log = container.read(activityLogProvider);
            expect(log, hasLength(1));
            expect(log.single.type, ActivityType.packages);
            expect(log.single.title, 'App creativa non installata');
            expect(log.single.description, contains('SHA-256'));
  ```
If you keep success-only logging, no change is needed.


**Files:**
- Create: `lib/features/craft_apps/craft_updates_provider.dart`
- Test: `test/features/craft_apps/craft_updates_provider_test.dart`
- Modify: none. Plan C's suite provider is reused as it is, through its existing symbols:
  - `craftSuiteServiceProvider` at `lib/features/craft_apps/craft_suite_provider.dart:49`
  - `CraftSuiteController.refresh()` at `:67`
  - `craftSuiteProvider` at `:120`
  - `_logLaunch`, which uses `ActivityType.packages`, at `:108-111`

**Interfaces:**
- Consumes:
  - Task 2 (`craft_release.dart`):
    - `CraftRelease` (`version`, …)
    - `CraftReleaseException(String message)`
    - `CraftReleaseClient({HttpText? getText})`
    - `Future<CraftRelease> CraftReleaseClient.latest(CraftApp app)`
  - Task 3 (`craft_updater.dart`):
    - `CraftUpdater({required CraftSuiteService service, CraftReleaseClient? releases, …})`
    - `Future<CraftUpdateResult> CraftUpdater.installOrUpdate(CraftApp app, CraftRelease release, {void Function(double? fraction)? onProgress})`
    - `CraftUpdateResult.ok(message, version)` and `CraftUpdateResult.failed(message)`, with fields `ok`, `message`, `version`
  - Existing code:
    - `int compareVersions(String a, String b)` at `lib/core/services/toolchain_probe.dart:100`
    - `ActivityEntry` and `ActivityType.packages` at `lib/features/activity/models/activity_entry.dart:2`
    - `activityLogProvider` (`:22`) and `log(ActivityEntry)` (`:13`) in `lib/features/activity/controllers/activity_log_controller.dart`
    - `craftCatalogue` (13 entries, `craft_suite.dart:323`), `CraftInstall` (`:394`) and `craftAppById` (`:326`)
  - In the tests: `FakeCraftSuiteService` from `test/features/craft_apps/craft_suite_provider_test.dart:19`, imported with `show`. This follows the precedent at `test/features/dashboard/system_health_provider_test.dart:12`.
- Produces:
  ```dart
  class CraftUpdatesState {
    const CraftUpdatesState({Map<String, CraftRelease> latest = const {}, bool checking = false, String? checkError, Map<String, double?> progress = const {}, Map<String, String> errors = const {}, DateTime? checkedAt});
    bool isBusy(String id);
    CraftUpdatesState copyWith({Map<String, CraftRelease>? latest, bool? checking, String? checkError, bool clearCheckError = false, Map<String, double?>? progress, Map<String, String>? errors, DateTime? checkedAt});
  }
  enum CraftUpdateAction { install, update, upToDate, unknown }
  CraftUpdateAction craftUpdateActionFor(CraftApp app, CraftInstall? installed, CraftRelease? latest);
  final craftReleaseClientProvider = Provider<CraftReleaseClient>(...);
  final craftUpdaterProvider = Provider<CraftUpdater>(...); // service: craftSuiteServiceProvider, releases: craftReleaseClientProvider
  class CraftUpdatesController extends StateNotifier<CraftUpdatesState> {
    CraftUpdatesController({required CraftReleaseClient releases, required CraftUpdater updater, Future<void> Function()? refreshSuite, void Function(ActivityEntry entry)? onActivity});
    Future<void> checkAll();
    Future<CraftUpdateResult> installOrUpdate(CraftApp app);
  }
  final craftUpdatesProvider = StateNotifierProvider<CraftUpdatesController, CraftUpdatesState>(...);
  ```
- What Task 5 can rely on:
  - `checkAll()` first re-reads `craftSuiteProvider`. This is a local `flatpak list`, so the rows compare against what is installed now. It then makes 13 GitHub calls, one at a time.
  - While a check runs, `checkError` keeps the previous error. It is cleared only by a check where at least one app answers.
  - `checkedAt` is set only when at least one app answered.
  - `installOrUpdate` refuses with `CraftUpdateResult.failed` (Italian message, no state change) in two cases: when `latest[app.id]` is unknown, and when that app is already busy.
  - Progress updates arrive about once per percentage point. A `null` fraction means indeterminate.

- [ ] **Step 1: Write the failing test**

The fakes follow the existing ones. `FakeReleaseClient` and `FakeUpdater` subclass the real classes, as `FakeCraftSuiteService extends CraftSuiteService` already does. `ProviderContainer` overrides follow `craft_suite_provider_test.dart` (group `provider`). The dispose tests follow that file's group `dopo dispose`.

Create `test/features/craft_apps/craft_updates_provider_test.dart`:

```dart
import 'dart:async';

import 'package:brainiac_plus/features/activity/controllers/activity_log_controller.dart';
import 'package:brainiac_plus/features/activity/models/activity_entry.dart';
import 'package:brainiac_plus/features/craft_apps/craft_release.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_provider.dart';
import 'package:brainiac_plus/features/craft_apps/craft_updater.dart';
import 'package:brainiac_plus/features/craft_apps/craft_updates_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'craft_suite_provider_test.dart' show FakeCraftSuiteService;

/// Una release come la dà `CraftReleaseClient.latest`, senza GitHub.
CraftRelease releaseOf(CraftApp app, String version) {
  final asset = '${app.id}-$version-linux-x86_64.flatpak';
  return CraftRelease(
    version: version,
    tag: 'v$version',
    assetName: asset,
    assetUrl: Uri.parse(
      'https://github.com/${app.repo}/releases/download/v$version/$asset',
    ),
    size: 1024,
    digestSha256: 'ab' * 32,
  );
}

/// GitHub finto: niente rete nei test. Ogni app risponde con
/// [versions] (default 1.0.0) o fallisce con [failures] / [failAll].
class FakeReleaseClient extends CraftReleaseClient {
  final versions = <String, String>{};
  final failures = <String, Object>{};

  /// Quando c'è, ogni app fallisce con questo.
  Object? failAll;

  /// Quando c'è, ogni latest() aspetta lui: una richiesta in volo.
  Completer<void>? gate;

  /// Le app chieste, nell'ordine.
  final asked = <String>[];
  int _inFlight = 0;
  int maxInFlight = 0;

  @override
  Future<CraftRelease> latest(CraftApp app) async {
    asked.add(app.id);
    _inFlight++;
    if (_inFlight > maxInFlight) maxInFlight = _inFlight;
    try {
      await (gate?.future ?? Future<void>.delayed(Duration.zero));
      final failure = failAll ?? failures[app.id];
      if (failure != null) throw failure;
      return releaseOf(app, versions[app.id] ?? '1.0.0');
    } finally {
      _inFlight--;
    }
  }

  @override
  Future<String> expectedSha256(CraftRelease release) =>
      throw StateError('il controller non verifica: lo fa CraftUpdater');
}

/// L'updater finto: niente download, niente flatpak. Registra le chiamate
/// e, se riesce, fa «installare» [installsAfter] al servizio finto.
class FakeUpdater extends CraftUpdater {
  FakeUpdater(this.suite) : super(service: suite);

  final FakeCraftSuiteService suite;

  /// 'gridcraft@0.6.1' per ogni chiamata.
  final calls = <String>[];
  CraftUpdateResult result = const CraftUpdateResult.ok(
    'GridCraft 0.6.1 installata',
    '0.6.1',
  );

  /// Lanciato invece di rispondere (un updater non dovrebbe, ma il
  /// controller non deve restare «occupato» per sempre).
  Object? error;

  /// Quando c'è, installOrUpdate aspetta lui.
  Completer<CraftUpdateResult>? gate;

  /// L'ultimo onProgress ricevuto: il test lo chiama a mano.
  void Function(double? fraction)? onProgress;

  Map<String, CraftInstall>? installsAfter;

  @override
  Future<CraftUpdateResult> installOrUpdate(
    CraftApp app,
    CraftRelease release, {
    void Function(double? fraction)? onProgress,
  }) async {
    calls.add('${app.id}@${release.version}');
    this.onProgress = onProgress;
    final r = await (gate?.future ?? Future<CraftUpdateResult>.value(result));
    final thrown = error;
    if (thrown != null) throw thrown;
    final after = installsAfter;
    if (r.ok && after != null) suite.installs = after;
    return r;
  }
}

void main() {
  final gridcraft = craftAppById('gridcraft')!;
  final photocraft = craftAppById('photocraft')!;

  group('craftUpdateActionFor', () {
    const old = CraftInstall(version: '0.5.0', installation: 'user');

    test('non installata e ultima nota: installa', () {
      expect(
        craftUpdateActionFor(gridcraft, null, releaseOf(gridcraft, '0.6.1')),
        CraftUpdateAction.install,
      );
    });

    test('installata più vecchia: aggiorna', () {
      expect(
        craftUpdateActionFor(gridcraft, old, releaseOf(gridcraft, '0.6.1')),
        CraftUpdateAction.update,
      );
      // Numeri, non testo: 0.10.0 viene dopo 0.9.0.
      expect(
        craftUpdateActionFor(
          gridcraft,
          const CraftInstall(version: '0.9.0', installation: 'user'),
          releaseOf(gridcraft, '0.10.0'),
        ),
        CraftUpdateAction.update,
      );
    });

    test('uguale o più nuova: aggiornata', () {
      expect(
        craftUpdateActionFor(
          gridcraft,
          const CraftInstall(version: '0.6.1', installation: 'user'),
          releaseOf(gridcraft, '0.6.1'),
        ),
        CraftUpdateAction.upToDate,
      );
      expect(
        craftUpdateActionFor(
          gridcraft,
          const CraftInstall(version: '0.7.0', installation: 'user'),
          releaseOf(gridcraft, '0.6.1'),
        ),
        CraftUpdateAction.upToDate,
      );
      // Le parti mancanti valgono 0 (compareVersions).
      expect(
        craftUpdateActionFor(
          gridcraft,
          const CraftInstall(version: '0.6', installation: 'user'),
          releaseOf(gridcraft, '0.6.0'),
        ),
        CraftUpdateAction.upToDate,
      );
    });

    test('ultima ignota: non si sa, installata o no', () {
      expect(
        craftUpdateActionFor(gridcraft, null, null),
        CraftUpdateAction.unknown,
      );
      expect(
        craftUpdateActionFor(gridcraft, old, null),
        CraftUpdateAction.unknown,
      );
    });
  });

  group('CraftUpdatesState', () {
    test('parte vuoto e fermo', () {
      const s = CraftUpdatesState();

      expect(s.latest, isEmpty);
      expect(s.checking, isFalse);
      expect(s.checkError, isNull);
      expect(s.progress, isEmpty);
      expect(s.errors, isEmpty);
      expect(s.checkedAt, isNull);
      expect(s.isBusy('gridcraft'), isFalse);
    });

    test('isBusy vale anche col progresso indeterminato (null)', () {
      const s = CraftUpdatesState(progress: {'gridcraft': null});

      expect(s.isBusy('gridcraft'), isTrue);
      expect(s.isBusy('photocraft'), isFalse);
    });

    test('copyWith tiene l\'errore del controllo finché non lo si pulisce', () {
      const s = CraftUpdatesState(checkError: 'GitHub: limite raggiunto');

      expect(s.copyWith(checking: true).checkError, 'GitHub: limite raggiunto');
      expect(s.copyWith(clearCheckError: true).checkError, isNull);
      expect(s.copyWith(checkError: 'altro').checkError, 'altro');
    });
  });

  group('con il container', () {
    late FakeCraftSuiteService service;
    late FakeReleaseClient client;
    late FakeUpdater updater;
    late ProviderContainer container;

    setUp(() {
      service = FakeCraftSuiteService();
      client = FakeReleaseClient();
      updater = FakeUpdater(service);
      container = ProviderContainer(
        overrides: [
          craftSuiteServiceProvider.overrideWithValue(service),
          craftReleaseClientProvider.overrideWithValue(client),
          craftUpdaterProvider.overrideWithValue(updater),
        ],
      );
      addTearDown(container.dispose);
    });

    CraftUpdatesController controller() =>
        container.read(craftUpdatesProvider.notifier);
    CraftUpdatesState state() => container.read(craftUpdatesProvider);

    test('leggere il provider non chiama GitHub né flatpak', () async {
      controller();
      await Future<void>.delayed(Duration.zero);

      expect(client.asked, isEmpty);
      expect(service.installedCalls, 0);
      expect(state().checking, isFalse);
    });

    group('checkAll', () {
      test('una richiesta per volta, su tutto il catalogo in ordine', () async {
        client.versions['gridcraft'] = '0.6.1';
        final before = DateTime.now();

        await controller().checkAll();

        expect(client.asked, craftCatalogue.map((a) => a.id).toList());
        expect(client.asked, hasLength(13));
        expect(client.maxInFlight, 1);
        expect(state().latest.keys, craftCatalogue.map((a) => a.id));
        expect(state().latest['gridcraft']!.version, '0.6.1');
        expect(state().latest['artcraft-launcher']!.version, '1.0.0');
        expect(state().checking, isFalse);
        expect(state().checkError, isNull);
        expect(state().errors, isEmpty);
        expect(state().checkedAt!.isBefore(before), isFalse);
      });

      test('rilegge anche cosa è installato: il confronto è con ora', () async {
        service.installs = {
          'gridcraft': const CraftInstall(
            version: '0.5.0',
            installation: 'user',
          ),
        };

        await controller().checkAll();

        expect(service.installedCalls, 1);
        expect(
          container.read(craftSuiteProvider).installed['gridcraft']!.version,
          '0.5.0',
        );
      });

      test('checking è vero solo mentre il controllo è in volo', () async {
        final gate = Completer<void>();
        client.gate = gate;

        final pending = controller().checkAll();
        await Future<void>.delayed(Duration.zero);
        expect(state().checking, isTrue);

        gate.complete();
        await pending;
        expect(state().checking, isFalse);
      });

      test('mai due controlli insieme: il secondo aspetta il primo', () async {
        final gate = Completer<void>();
        client.gate = gate;

        final first = controller().checkAll();
        await Future<void>.delayed(Duration.zero);
        final second = controller().checkAll();
        gate.complete();
        await Future.wait([first, second]);

        // 13 chiamate, non 26: il limite di GitHub è 60 l'ora.
        expect(client.asked, hasLength(13));
        expect(client.maxInFlight, 1);
        expect(service.installedCalls, 1);

        // Finito il primo, un nuovo clic controlla di nuovo.
        client.gate = null;
        await controller().checkAll();
        expect(client.asked, hasLength(26));
      });

      test(
        'un\'app che fallisce ha il suo errore, le altre arrivano',
        () async {
          client.failures['gridcraft'] = const CraftReleaseException(
            'Nessun bundle Flatpak linux-x86_64 in storytold/gridcraft v0.6.1',
          );
          client.failures['pdfcraft'] = StateError('connessione chiusa');

          await controller().checkAll();

          expect(state().errors, hasLength(2));
          expect(
            state().errors['gridcraft'],
            'Nessun bundle Flatpak linux-x86_64 in storytold/gridcraft v0.6.1',
          );
          expect(
            state().errors['pdfcraft'],
            startsWith('Controllo non riuscito'),
          );
          expect(state().errors['pdfcraft'], contains('connessione chiusa'));
          expect(state().latest, hasLength(11));
          expect(state().latest.containsKey('gridcraft'), isFalse);
          // Non è un guasto totale: niente errore generale.
          expect(state().checkError, isNull);
          expect(state().checkedAt, isNotNull);
        },
      );

      test('un controllo fallito tiene l\'ultima risposta buona, uno riuscito '
          'toglie l\'errore vecchio', () async {
        client.versions['gridcraft'] = '0.6.1';
        await controller().checkAll();

        client.failures['gridcraft'] = const CraftReleaseException('boom');
        await controller().checkAll();
        expect(state().latest['gridcraft']!.version, '0.6.1');
        expect(state().errors['gridcraft'], 'boom');

        client.failures.clear();
        client.versions['gridcraft'] = '0.6.2';
        await controller().checkAll();
        expect(state().latest['gridcraft']!.version, '0.6.2');
        expect(state().errors, isEmpty);
      });

      test(
        'tutte fallite: errore generale, nessun «ultimo controllo»',
        () async {
          client.failAll = const CraftReleaseException(
            'GitHub ha risposto 403: limite di richieste raggiunto',
          );

          await controller().checkAll();

          expect(state().checkError, startsWith('Controllo non riuscito'));
          expect(state().checkError, contains('403'));
          expect(state().errors, hasLength(13));
          expect(state().latest, isEmpty);
          expect(state().checkedAt, isNull);
          expect(state().checking, isFalse);

          // Il controllo dopo, riuscito, toglie l'errore generale.
          client.failAll = null;
          await controller().checkAll();
          expect(state().checkError, isNull);
          expect(state().errors, isEmpty);
          expect(state().checkedAt, isNotNull);
        },
      );

      test('l\'errore generale resta visibile mentre si ricontrolla', () async {
        client.failAll = const CraftReleaseException('rete assente');
        await controller().checkAll();

        client.failAll = null;
        final gate = Completer<void>();
        client.gate = gate;
        final pending = controller().checkAll();
        await Future<void>.delayed(Duration.zero);
        expect(state().checking, isTrue);
        expect(state().checkError, contains('rete assente'));

        gate.complete();
        await pending;
        expect(state().checkError, isNull);
      });
    });

    group('installOrUpdate', () {
      Future<void> knowLatest() async {
        client.versions['gridcraft'] = '0.6.1';
        await controller().checkAll();
        // La rilettura del controllo non conta per quella dopo l'installazione.
        service.installedCalls = 0;
      }

      test('senza l\'ultima versione rifiuta e non tocca niente', () async {
        final result = await controller().installOrUpdate(gridcraft);

        expect(result.ok, isFalse);
        expect(result.message, contains('Controlla aggiornamenti'));
        expect(result.message, contains('GridCraft'));
        expect(updater.calls, isEmpty);
        expect(state().progress, isEmpty);
        expect(state().errors, isEmpty);
      });

      test(
        'riuscito: usa la release nota, rilegge la suite e registra',
        () async {
          await knowLatest();
          updater.installsAfter = {
            'gridcraft': const CraftInstall(
              version: '0.6.1',
              installation: 'user',
            ),
          };

          final result = await controller().installOrUpdate(gridcraft);

          expect(result.ok, isTrue);
          expect(updater.calls, ['gridcraft@0.6.1']);
          // La pagina e la tabella vedono la versione nuova.
          expect(service.installedCalls, 1);
          expect(
            container.read(craftSuiteProvider).installed['gridcraft']!.version,
            '0.6.1',
          );
          final log = container.read(activityLogProvider);
          expect(log, hasLength(1));
          expect(log.single.type, ActivityType.packages);
          expect(log.single.title, 'App creativa installata');
          expect(log.single.description, 'GridCraft 0.6.1 installata');
          expect(state().progress, isEmpty);
          expect(state().errors, isEmpty);
        },
      );

      test(
        'il progresso: null all\'inizio, le frazioni, sparito alla fine',
        () async {
          await knowLatest();
          final gate = Completer<CraftUpdateResult>();
          updater.gate = gate;

          final pending = controller().installOrUpdate(gridcraft);
          await Future<void>.delayed(Duration.zero);
          expect(state().isBusy('gridcraft'), isTrue);
          expect(state().progress, {'gridcraft': null});

          updater.onProgress!(0.25);
          expect(state().progress['gridcraft'], 0.25);
          // Meno di un punto percentuale: niente ricostruzione per pezzo.
          updater.onProgress!(0.254);
          expect(state().progress['gridcraft'], 0.25);
          updater.onProgress!(0.5);
          expect(state().progress['gridcraft'], 0.5);
          // Il download è finito, flatpak installa: di nuovo indeterminato.
          updater.onProgress!(null);
          expect(state().progress, {'gridcraft': null});

          gate.complete(const CraftUpdateResult.ok('ok', '0.6.1'));
          await pending;
          expect(state().isBusy('gridcraft'), isFalse);
          expect(state().progress, isEmpty);

          // Un onProgress tardivo non rimette l'app fra le occupate.
          updater.onProgress!(0.9);
          expect(state().progress, isEmpty);
        },
      );

      test(
        'una per app: il secondo clic è rifiutato, un\'altra app parte',
        () async {
          client.versions['photocraft'] = '0.9.0';
          await knowLatest();
          final gate = Completer<CraftUpdateResult>();
          updater.gate = gate;

          final first = controller().installOrUpdate(gridcraft);
          await Future<void>.delayed(Duration.zero);
          final again = await controller().installOrUpdate(gridcraft);
          final other = controller().installOrUpdate(photocraft);
          await Future<void>.delayed(Duration.zero);

          expect(again.ok, isFalse);
          expect(again.message, contains('GridCraft'));
          expect(updater.calls, ['gridcraft@0.6.1', 'photocraft@0.9.0']);
          expect(
            state().progress.keys,
            unorderedEquals(['gridcraft', 'photocraft']),
          );
          // Il rifiuto non è un errore dell'installazione in corso.
          expect(state().errors, isEmpty);

          gate.complete(const CraftUpdateResult.ok('ok', '0.6.1'));
          await Future.wait([first, other]);
          expect(state().progress, isEmpty);
        },
      );

      test(
        'fallito: errore sulla riga, niente registro, niente rilettura',
        () async {
          await knowLatest();
          updater.result = const CraftUpdateResult.failed(
            'SHA-256 diverso da quello pubblicato: installazione annullata.',
          );

          final result = await controller().installOrUpdate(gridcraft);

          expect(result.ok, isFalse);
          expect(state().errors, {
            'gridcraft':
                'SHA-256 diverso da quello pubblicato: installazione annullata.',
          });
          expect(state().progress, isEmpty);
          expect(state().latest['gridcraft']!.version, '0.6.1');
          expect(container.read(activityLogProvider), isEmpty);
          expect(service.installedCalls, 0);
        },
      );

      test('un nuovo tentativo toglie l\'errore di prima', () async {
        await knowLatest();
        updater.result = const CraftUpdateResult.failed('rete assente');
        await controller().installOrUpdate(gridcraft);
        expect(state().errors['gridcraft'], 'rete assente');

        final gate = Completer<CraftUpdateResult>();
        updater.gate = gate;
        final pending = controller().installOrUpdate(gridcraft);
        await Future<void>.delayed(Duration.zero);
        // Mentre riprova la riga non mostra il fallimento vecchio.
        expect(state().errors, isEmpty);

        gate.complete(const CraftUpdateResult.ok('ok', '0.6.1'));
        await pending;
        expect(state().errors, isEmpty);
      });

      test('un updater che lancia non lascia l\'app occupata', () async {
        await knowLatest();
        updater.error = StateError('disco pieno');

        final result = await controller().installOrUpdate(gridcraft);

        expect(result.ok, isFalse);
        expect(result.message, contains('disco pieno'));
        expect(state().errors['gridcraft'], contains('disco pieno'));
        expect(state().isBusy('gridcraft'), isFalse);
      });
    });

    test(
      'senza override i provider sono quelli veri, e non chiamano niente',
      () {
        final real = ProviderContainer();
        addTearDown(real.dispose);

        expect(
          real.read(craftReleaseClientProvider),
          isA<CraftReleaseClient>(),
        );
        expect(real.read(craftUpdaterProvider), isA<CraftUpdater>());
        expect(real.read(craftUpdatesProvider), isA<CraftUpdatesState>());
      },
    );
  });

  group('dopo dispose', () {
    test('un controllo in volo finisce senza scrivere lo stato', () async {
      final service = FakeCraftSuiteService();
      final client = FakeReleaseClient()..gate = Completer<void>();
      final c = CraftUpdatesController(
        releases: client,
        updater: FakeUpdater(service),
      );

      final pending = c.checkAll();
      await Future<void>.delayed(Duration.zero);
      c.dispose();
      client.gate!.complete();

      // Senza la guardia su mounted: «Tried to use CraftUpdatesController
      // after dispose». E il giro si ferma: niente altre 12 richieste.
      await expectLater(pending, completes);
      expect(client.asked, ['photocraft']);
    });

    test('chiuso mentre rilegge la suite: GitHub non viene chiamato', () async {
      final service = FakeCraftSuiteService();
      final client = FakeReleaseClient();
      final reread = Completer<void>();
      final c = CraftUpdatesController(
        releases: client,
        updater: FakeUpdater(service),
        refreshSuite: () => reread.future,
      );

      final pending = c.checkAll();
      await Future<void>.delayed(Duration.zero);
      c.dispose();
      reread.complete();

      await expectLater(pending, completes);
      expect(client.asked, isEmpty);
    });

    test('un\'installazione in volo finisce e non tocca il registro', () async {
      final service = FakeCraftSuiteService();
      final client = FakeReleaseClient()..versions['gridcraft'] = '0.6.1';
      final updater = FakeUpdater(service)
        ..gate = Completer<CraftUpdateResult>();
      final logged = <ActivityEntry>[];
      var refreshed = 0;
      final c = CraftUpdatesController(
        releases: client,
        updater: updater,
        refreshSuite: () async {
          refreshed++;
        },
        onActivity: logged.add,
      );
      await c.checkAll();
      refreshed = 0;

      final pending = c.installOrUpdate(gridcraft);
      await Future<void>.delayed(Duration.zero);
      c.dispose();
      updater.gate!.complete(const CraftUpdateResult.ok('ok', '0.6.1'));

      final result = await pending;
      expect(result.ok, isTrue);
      expect(logged, isEmpty);
      expect(refreshed, 0);
    });
  });
}
```

- [ ] **Step 2: Run it, expect FAIL**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && flutter test test/features/craft_apps/craft_updates_provider_test.dart
```

Expected: compilation fails with `Error: Error when reading 'lib/features/craft_apps/craft_updates_provider.dart': No such file or directory`. It is followed by `Method not found: 'craftUpdateActionFor'`, `Undefined name 'CraftUpdateAction'` and `Method not found: 'CraftUpdatesState'`, and the run ends with `Some tests failed.`

- [ ] **Step 3: Implementation**

Create `lib/features/craft_apps/craft_updates_provider.dart`:

```dart
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/services/toolchain_probe.dart';
import '../activity/controllers/activity_log_controller.dart';
import '../activity/models/activity_entry.dart';
import 'craft_release.dart';
import 'craft_suite.dart';
import 'craft_suite_provider.dart';
import 'craft_updater.dart';

/// What the session knows about new versions of the suite on GitHub.
///
/// Session-only on purpose: GitHub allows 60 unauthenticated requests per
/// hour and a check costs 13, so nothing is fetched unless the user asks.
class CraftUpdatesState {
  const CraftUpdatesState({
    this.latest = const {},
    this.checking = false,
    this.checkError,
    this.progress = const {},
    this.errors = const {},
    this.checkedAt,
  });

  /// The last good answer per [CraftApp.id]: a failed check keeps it.
  final Map<String, CraftRelease> latest;
  final bool checking;

  /// Why a whole check failed (no app answered: no network, rate limit).
  final String? checkError;

  /// App id → download fraction while an install runs; null = indeterminate
  /// (before the first byte, and while flatpak installs).
  final Map<String, double?> progress;

  /// App id → the last failure of a check or an install of that app.
  final Map<String, String> errors;

  /// When at least one app last answered.
  final DateTime? checkedAt;

  bool isBusy(String id) => progress.containsKey(id);

  /// Like [CraftSuiteState], the check error survives a copy: a check in
  /// flight must not hide why the previous one failed. Only
  /// [clearCheckError] removes it.
  CraftUpdatesState copyWith({
    Map<String, CraftRelease>? latest,
    bool? checking,
    String? checkError,
    bool clearCheckError = false,
    Map<String, double?>? progress,
    Map<String, String>? errors,
    DateTime? checkedAt,
  }) {
    return CraftUpdatesState(
      latest: latest ?? this.latest,
      checking: checking ?? this.checking,
      checkError: clearCheckError ? null : (checkError ?? this.checkError),
      progress: progress ?? this.progress,
      errors: errors ?? this.errors,
      checkedAt: checkedAt ?? this.checkedAt,
    );
  }
}

enum CraftUpdateAction { install, update, upToDate, unknown }

/// The button a row offers: from what `flatpak list` says is installed and
/// what GitHub says is the latest release. Versions compare as numbers
/// (0.10.0 > 0.9.0), missing parts count as 0.
CraftUpdateAction craftUpdateActionFor(
  CraftApp app,
  CraftInstall? installed,
  CraftRelease? latest,
) {
  if (latest == null) return CraftUpdateAction.unknown;
  if (installed == null) return CraftUpdateAction.install;
  return compareVersions(installed.version, latest.version) < 0
      ? CraftUpdateAction.update
      : CraftUpdateAction.upToDate;
}

final craftReleaseClientProvider = Provider<CraftReleaseClient>(
  (ref) => CraftReleaseClient(),
);

final craftUpdaterProvider = Provider<CraftUpdater>(
  (ref) => CraftUpdater(
    service: ref.watch(craftSuiteServiceProvider),
    releases: ref.watch(craftReleaseClientProvider),
  ),
);

Map<K, V> _without<K, V>(Map<K, V> map, K key) => {...map}..remove(key);

/// Checks GitHub for new versions of the suite and installs them, only on
/// an explicit click; at most one install per app at a time.
class CraftUpdatesController extends StateNotifier<CraftUpdatesState> {
  CraftUpdatesController({
    required CraftReleaseClient releases,
    required CraftUpdater updater,
    this.refreshSuite,
    this.onActivity,
  }) : _releases = releases,
       _updater = updater,
       super(const CraftUpdatesState());

  final CraftReleaseClient _releases;
  final CraftUpdater _updater;

  /// Re-reads the installed suite (`flatpak list`, local): before a check,
  /// so the rows compare against what is installed now, and after an
  /// install, so the page sees the new version. Must not throw
  /// ([CraftSuiteController.refresh] does not).
  final Future<void> Function()? refreshSuite;

  /// Reports installs to the app-wide activity log.
  final void Function(ActivityEntry entry)? onActivity;

  Future<void>? _check;

  /// One request per app, in catalogue order, never two at once: a second
  /// call while a check runs waits for that check instead of starting one.
  Future<void> checkAll() =>
      _check ??= _checkAll().whenComplete(() => _check = null);

  Future<void> _checkAll() async {
    if (!mounted) return;
    state = state.copyWith(checking: true);
    await refreshSuite?.call();
    if (!mounted) return;
    var answered = 0;
    String? firstFailure;
    for (final app in craftCatalogue) {
      final failure = await _checkOne(app);
      if (!mounted) return;
      if (failure == null) {
        answered++;
      } else {
        firstFailure ??= failure;
      }
    }
    state = answered == 0
        ? state.copyWith(
            checking: false,
            checkError:
                'Controllo non riuscito, nessuna app ha risposto: '
                '$firstFailure',
          )
        : state.copyWith(
            checking: false,
            clearCheckError: true,
            checkedAt: DateTime.now(),
          );
  }

  /// Null when [app] answered, else why not (also written to errors).
  Future<String?> _checkOne(CraftApp app) async {
    try {
      final release = await _releases.latest(app);
      if (!mounted) return null;
      state = state.copyWith(
        latest: {...state.latest, app.id: release},
        errors: _without(state.errors, app.id),
      );
      return null;
    } catch (e) {
      final why = e is CraftReleaseException
          ? e.message
          : 'Controllo non riuscito: $e';
      if (mounted) {
        state = state.copyWith(errors: {...state.errors, app.id: why});
      }
      return why;
    }
  }

  /// Downloads, verifies and installs the release the last check found for
  /// [app]. Refused without a known release, or while [app] is already
  /// being installed (another app may run alongside).
  Future<CraftUpdateResult> installOrUpdate(CraftApp app) async {
    final release = state.latest[app.id];
    if (release == null) {
      return CraftUpdateResult.failed(
        'Non so ancora qual è l\'ultima versione di ${app.name}: '
        'prima premi «Controlla aggiornamenti».',
      );
    }
    if (state.isBusy(app.id)) {
      return CraftUpdateResult.failed(
        '${app.name} si sta già installando: aspetta che finisca.',
      );
    }
    state = state.copyWith(
      progress: {...state.progress, app.id: null},
      errors: _without(state.errors, app.id),
    );
    CraftUpdateResult result;
    try {
      result = await _updater.installOrUpdate(
        app,
        release,
        onProgress: (fraction) => _progress(app.id, fraction),
      );
    } catch (e) {
      result = CraftUpdateResult.failed(
        'Installazione di ${app.name} non riuscita: $e',
      );
    }
    // After dispose the provider's ref is gone; flatpak finished anyway.
    if (!mounted) return result;
    state = state.copyWith(
      progress: _without(state.progress, app.id),
      errors: result.ok ? null : {...state.errors, app.id: result.message},
    );
    if (result.ok) {
      _logInstall(result.message);
      await refreshSuite?.call();
    }
    return result;
  }

  /// One rebuild per percentage point, not per downloaded chunk; null
  /// (flatpak working) and completion always pass. Ignored once the app is
  /// no longer busy.
  void _progress(String id, double? fraction) {
    if (!mounted || !state.isBusy(id)) return;
    final shown = state.progress[id];
    if (fraction == shown) return;
    if (fraction != null &&
        shown != null &&
        fraction < 1 &&
        (fraction - shown).abs() < 0.01) {
      return;
    }
    state = state.copyWith(progress: {...state.progress, id: fraction});
  }

  /// Under «Pacchetti», like the suite's launches: installs and updates of
  /// these Flatpaks are package operations.
  void _logInstall(String description) {
    onActivity?.call(
      ActivityEntry(
        type: ActivityType.packages,
        title: 'App creativa installata',
        description: description,
        timestamp: DateTime.now(),
      ),
    );
  }
}

final craftUpdatesProvider =
    StateNotifierProvider<CraftUpdatesController, CraftUpdatesState>((ref) {
      return CraftUpdatesController(
        releases: ref.read(craftReleaseClientProvider),
        updater: ref.read(craftUpdaterProvider),
        refreshSuite: () => ref.read(craftSuiteProvider.notifier).refresh(),
        onActivity: (entry) =>
            ref.read(activityLogProvider.notifier).log(entry),
      );
    });
```

- [ ] **Step 4: Run, expect PASS**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && flutter test test/features/craft_apps/craft_updates_provider_test.dart
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && flutter test test/features/craft_apps
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && dart format lib test && flutter analyze && flutter test
```

Expected:
- First command: `+27: All tests passed!`
- The `craft_apps` folder: all green.
- `dart format`: `0 changed`.
- `flutter analyze`: `No issues found!`
- Full suite: green.

How this was checked in the scratch copy `…/scratchpad/planB/scratch-4`. That copy used stubs of `craft_release.dart` and `craft_updater.dart` with the contract's exact signatures, because Tasks 2 and 3 are not in the repo yet:
- **Red:** without the provider file the test failed to compile, with the "Error when reading" error above.
- **Green:** with the file it passed 27/27, and the `craft_apps` folder passed 187/187.
- **Gates:** `dart format --set-exit-if-changed lib test` changed nothing, and `flutter analyze` on the whole project found no issues.
- **Mutation checks:** I broke the code 7 ways and a test failed each time:
  - no single-flight on `checkAll`
  - no 1% progress throttle
  - no suite refresh after an install
  - `<` changed to `<=` in `craftUpdateActionFor`
  - no busy-guard
  - `checkError` never set
  - no `mounted` guard after `refreshSuite`

- [ ] **Step 5: Commit**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && git add lib/features/craft_apps/craft_updates_provider.dart test/features/craft_apps/craft_updates_provider_test.dart && git commit -m "$(cat <<'EOF'
feat(craft_apps): session state for suite update checks and installs

CraftUpdatesController asks GitHub for the 13 latest releases one request
at a time and only when the user clicks (60 unauthenticated requests per
hour), after re-reading what flatpak has installed so the rows compare
against now. It keeps the last good answer per app, records per-app
failures, and reports a whole-check failure only when no app answered.
installOrUpdate runs CraftUpdater at most once per app at a time, exposes
throttled download progress per row, and on success re-reads the
installed suite and logs under Packages like the suite's launches.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
EOF
)"
```

---

### Task 5: UI for updates: the «Craft» tab in Pacchetti and an update button on the craft cards

**Files:**
- Create: `lib/features/craft_apps/widgets/craft_suite_updates.dart`
- Modify: `lib/features/packages/packages_screen.dart`. The imports are at lines 9–10. The body `Expanded(child: state.isLoading ? … : _buildPackageList(...))` is at lines 49–55. The `_buildTabButton('Snap', 'snap', state.source)` line in `_buildFilterTabs` is line 224.
- Modify: `lib/features/packages/controllers/package_controller.dart`, line 15 (the `source` comment).
- Modify: `lib/features/craft_apps/craft_apps_screen.dart`. The imports are at lines 11–13. The `agentIds` block in `build` is at lines 102–104. The `_grid(suite, unavailable, agentIds)` call is at line 147. The `_grid` signature is at lines 221–225. The `extra:` list holding `CraftAgentSwitch` is at lines 268–272.
- Test (create): `test/features/craft_apps/craft_suite_updates_test.dart`
- Test (modify): `test/features/packages/packages_screen_test.dart`. The imports are at lines 1–4. Line 25 is `/// I Roboto che Flutter porta con sé`. Line 132 is `group('l\'intestazione sui telefoni, …')`.

**Interfaces:**
- Consumes (Tasks 2–4 and plans A/C):
  - `CraftRelease{version, tag, assetName, assetUrl, size, digestSha256, sumsUrl}`, `CraftReleaseException(String)` and `CraftReleaseClient({HttpText? getText})` with `latest(CraftApp)` and `expectedSha256(CraftRelease)`.
  - `CraftUpdater({required CraftSuiteService service, …})` with `installOrUpdate(CraftApp, CraftRelease, {void Function(double?)? onProgress})`, and `CraftUpdateResult.ok(message, version)` / `.failed(message)`.
  - `CraftUpdatesState{latest, checking, checkError, progress, errors, checkedAt, isBusy(id)}`.
  - `CraftUpdateAction{install, update, upToDate, unknown}` and `craftUpdateActionFor(CraftApp, CraftInstall?, CraftRelease?)`.
  - The providers `craftReleaseClientProvider`, `craftUpdaterProvider` and `craftUpdatesProvider`, plus `CraftUpdatesController.checkAll()` and `.installOrUpdate(CraftApp)`.
  - From plans A/C: `craftSuiteProvider`, `CraftSuiteState{installed, loading, loaded, error}`, `craftSuiteServiceProvider`, `CraftSuiteService.unavailableReason/installed()`, `craftCatalogue`, `craftAppById`, `CraftInstall`, `CraftAppCard.extra` and `CraftAgentSwitch`.
  - **What the tests assume about Task 4:**
    - `craftUpdatesProvider` builds its controller from `craftReleaseClientProvider` and `craftUpdaterProvider`, so the test overrides reach it.
    - `errors[id]` contains the failure message.
    - `progress[id]` is set while busy.
    - On ok, the controller refreshes `craftSuiteProvider`.
    - A check where every app fails sets `checkError`.
- Produces:
  - `CraftUpdateAction craftUpdateOffer(CraftApp app, CraftSuiteState suite, CraftUpdatesState updates, {bool serviceAvailable = true})` returns `craftUpdateActionFor(...)`. It returns `unknown` when flatpak is missing, when the installed list has not been read yet, or when the list could not be read.
  - `bool craftActionInstalls(CraftUpdateAction action)` is true for install and update.
  - `class CraftSuiteUpdates extends ConsumerStatefulWidget { const CraftSuiteUpdates({super.key}); }` is a **ConsumerStatefulWidget, not the contract's ConsumerWidget**. It needs `initState` to re-read the installed list (`flatpak list`, local) once when shown, as `CraftAppsScreen` does. The name and constructor are as in the contract.
  - `class CraftCardUpdateButton extends ConsumerWidget { const CraftCardUpdateButton({super.key, required this.app}); }`
  - Keys:
    - `ValueKey('craft-update-<id>')` (row action button)
    - `ValueKey('craft-update-row-<id>')` (row)
    - `ValueKey('craft-updates-check')` («Controlla aggiornamenti»)
    - `ValueKey('craft-updates-check-error')` (whole-check failure notice)
    - `ValueKey('craft-card-update-<id>')` (card button)

- [ ] **Step 1: Write the failing test**

The fakes follow `_FakeCraftService` in `test/features/craft_apps/craft_apps_screen_test.dart` (a subclass with the overridden members, no `flatpak`). The harness overrides providers the same way that file overrides `craftSuiteServiceProvider`. No test touches the network: `latest`, `expectedSha256` and `installOrUpdate` are all overridden.

Create `test/features/craft_apps/craft_suite_updates_test.dart`:

```dart
import 'dart:async';

import 'package:brainiac_plus/features/craft_apps/craft_apps_screen.dart';
import 'package:brainiac_plus/features/craft_apps/craft_release.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_provider.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_service.dart';
import 'package:brainiac_plus/features/craft_apps/craft_updater.dart';
import 'package:brainiac_plus/features/craft_apps/craft_updates_provider.dart';
import 'package:brainiac_plus/features/craft_apps/widgets/craft_suite_updates.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Il servizio vero lancia `flatpak list` su questa macchina: qui si
/// decide cosa risulta installato. [installs] si cambia a metà test, come
/// farebbe un `flatpak install` riuscito.
class _FakeCraftService extends CraftSuiteService {
  _FakeCraftService({
    Map<String, CraftInstall> installs = const {},
    this.reason,
  }) : installs = {...installs};

  final Map<String, CraftInstall> installs;
  final String? reason;

  /// Quando c'è, installed() la lancia: l'elenco che non si legge.
  CraftSuiteException? listError;

  @override
  String? get unavailableReason => reason;

  @override
  Future<Map<String, CraftInstall>> installed() async {
    final error = listError;
    if (error != null) throw error;
    return Map.of(installs);
  }
}

/// GitHub finto: niente rete. Ogni app risponde con la sua release, con
/// il motivo in [failures], o (se manca da entrambe) con un errore.
class _FakeReleases extends CraftReleaseClient {
  _FakeReleases(this.releases, {this.failures = const {}});

  final Map<String, CraftRelease> releases;
  final Map<String, String> failures;

  /// Quando c'è, ogni latest() aspetta lei: un controllo ancora in volo.
  Completer<void>? gate;

  /// Le app chieste, in ordine.
  final asked = <String>[];

  @override
  Future<CraftRelease> latest(CraftApp app) async {
    asked.add(app.id);
    final g = gate;
    if (g != null) await g.future;
    final why = failures[app.id];
    if (why != null) throw CraftReleaseException(why);
    final release = releases[app.id];
    if (release == null) {
      throw CraftReleaseException('Nessuna release per ${app.id}');
    }
    return release;
  }

  @override
  Future<String> expectedSha256(CraftRelease release) async =>
      throw StateError('la UI non chiede somme: lo fa l\'updater');
}

/// L'updater finto: niente download, niente flatpak. Riporta [progress]
/// appena parte, poi risponde con [result] o aspetta [gate].
class _FakeUpdater extends CraftUpdater {
  _FakeUpdater(CraftSuiteService service) : super(service: service);

  final calls = <String>[];
  double? progress = 0.4;
  CraftUpdateResult result = const CraftUpdateResult.ok(
    'PhotoCraft aggiornata a 0.9.0',
    '0.9.0',
  );
  Completer<CraftUpdateResult>? gate;

  @override
  Future<CraftUpdateResult> installOrUpdate(
    CraftApp app,
    CraftRelease release, {
    void Function(double? fraction)? onProgress,
  }) async {
    calls.add(app.id);
    onProgress?.call(progress);
    final g = gate;
    return g != null ? g.future : result;
  }
}

CraftRelease _release(CraftApp app, String version) => CraftRelease(
  version: version,
  tag: 'v$version',
  assetName: '${app.id}-$version-linux-x86_64.flatpak',
  assetUrl: Uri.parse(
    'https://github.com/${app.repo}/releases/download/v$version/'
    '${app.id}-$version-linux-x86_64.flatpak',
  ),
  size: 1024,
  digestSha256: 'ab' * 32,
);

CraftApp _app(String id) => craftAppById(id)!;

/// photocraft 0.8.2 → 0.9.0 (da aggiornare), gridcraft 0.5.0 = 0.5.0
/// (aggiornata), filmcraft: GitHub non risponde; le altre, launcher
/// compreso, non installate con una 1.0.0 pubblicata.
const _installs = {
  'photocraft': CraftInstall(version: '0.8.2', installation: 'user'),
  'gridcraft': CraftInstall(version: '0.5.0', installation: 'user'),
};

Map<String, CraftRelease> _releases() => {
  for (final app in craftCatalogue)
    if (app.id != 'filmcraft') app.id: _release(app, '1.0.0'),
  'photocraft': _release(_app('photocraft'), '0.9.0'),
  'gridcraft': _release(_app('gridcraft'), '0.5.0'),
};

const _filmFailure = 'GitHub non risponde per filmcraft';

String _two(int n) => n.toString().padLeft(2, '0');

class _Harness {
  _Harness({String? reason})
    : service = _FakeCraftService(installs: _installs, reason: reason) {
    releases = _FakeReleases(
      _releases(),
      failures: {'filmcraft': _filmFailure},
    );
    updater = _FakeUpdater(service);
  }

  final _FakeCraftService service;
  late final _FakeReleases releases;
  late final _FakeUpdater updater;

  List<Override> get overrides => [
    craftSuiteServiceProvider.overrideWithValue(service),
    craftReleaseClientProvider.overrideWithValue(releases),
    craftUpdaterProvider.overrideWithValue(updater),
  ];
}

ProviderContainer _container(WidgetTester tester, Type widget) =>
    ProviderScope.containerOf(tester.element(find.byType(widget)));

void main() {
  group('la tabella degli aggiornamenti', () {
    Future<_Harness> pump(WidgetTester tester, {String? reason}) async {
      final h = _Harness(reason: reason);
      tester.view.physicalSize = const Size(900, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: h.overrides,
          child: const MaterialApp(home: Scaffold(body: CraftSuiteUpdates())),
        ),
      );
      // Il primo frame chiede l'elenco delle installate; il secondo lo
      // mostra.
      await tester.pumpAndSettle();
      return h;
    }

    Finder row(String id) => find.byKey(ValueKey('craft-update-row-$id'));
    Finder action(String id) => find.byKey(ValueKey('craft-update-$id'));
    Finder inRow(String id, String text) =>
        find.descendant(of: row(id), matching: find.text(text));
    final check = find.byKey(const ValueKey('craft-updates-check'));

    OutlinedButton button(WidgetTester tester, Finder f) =>
        tester.widget<OutlinedButton>(f);

    Future<void> checkAll(WidgetTester tester) async {
      await tester.tap(check);
      await tester.pumpAndSettle();
    }

    testWidgets('una riga per ogni app del catalogo; prima del controllo '
        'l\'ultima versione è «—», nessun bottone, e GitHub non si '
        'chiama da solo', (tester) async {
      final h = await pump(tester);

      for (final app in craftCatalogue) {
        expect(row(app.id), findsOneWidget, reason: app.id);
        expect(inRow(app.id, app.name), findsOneWidget, reason: app.id);
        expect(inRow(app.id, '—'), findsOneWidget, reason: app.id);
        expect(action(app.id), findsNothing, reason: app.id);
      }
      expect(inRow('photocraft', 'v0.8.2'), findsOneWidget);
      expect(inRow('lightcraft', 'non installata'), findsOneWidget);
      expect(find.text('Controlla aggiornamenti'), findsOneWidget);
      expect(find.textContaining('Ultimo controllo'), findsNothing);
      expect(h.releases.asked, isEmpty);
      expect(
        find.text(
          'Gli aggiornamenti arrivano da GitHub (storytold) e vengono '
          'verificati con SHA-256 prima dell\'installazione.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('«Controlla aggiornamenti» chiede ogni app a GitHub, si '
        'spegne mentre controlla, e dopo dice l\'ora', (tester) async {
      final h = await pump(tester);
      h.releases.gate = Completer<void>();

      await tester.tap(check);
      await tester.pump();

      expect(h.releases.asked, isNotEmpty);
      expect(button(tester, check).onPressed, isNull);
      // Un secondo clic mentre controlla non ne lancia un altro.
      await tester.tap(check);
      await tester.pump();
      expect(h.releases.asked, hasLength(1));

      h.releases.gate!.complete();
      await tester.pumpAndSettle();

      expect(h.releases.asked.toSet(), {for (final a in craftCatalogue) a.id});
      expect(button(tester, check).onPressed, isNotNull);
      final at = _container(
        tester,
        CraftSuiteUpdates,
      ).read(craftUpdatesProvider).checkedAt!.toLocal();
      expect(
        find.text('Ultimo controllo ${_two(at.hour)}:${_two(at.minute)}'),
        findsOneWidget,
      );
    });

    testWidgets('dopo il controllo, un bottone per riga secondo l\'azione: '
        '«Aggiorna», «Installa», «Aggiornata» spento, nessuno se ignota (col '
        'motivo sotto)', (tester) async {
      await pump(tester);
      await checkAll(tester);

      expect(inRow('photocraft', 'v0.9.0'), findsOneWidget);
      expect(
        find.descendant(
          of: action('photocraft'),
          matching: find.text('Aggiorna'),
        ),
        findsOneWidget,
      );
      expect(button(tester, action('photocraft')).onPressed, isNotNull);

      expect(
        find.descendant(
          of: action('lightcraft'),
          matching: find.text('Installa'),
        ),
        findsOneWidget,
      );
      expect(button(tester, action('lightcraft')).onPressed, isNotNull);

      expect(
        find.descendant(
          of: action('gridcraft'),
          matching: find.text('Aggiornata'),
        ),
        findsOneWidget,
      );
      expect(button(tester, action('gridcraft')).onPressed, isNull);

      expect(action('filmcraft'), findsNothing);
      expect(
        find.descendant(
          of: row('filmcraft'),
          matching: find.textContaining(_filmFailure),
        ),
        findsOneWidget,
      );
    });

    testWidgets('«Aggiorna» aggiorna quell\'app: barra di avanzamento e '
        'bottone spento mentre lavora, poi la riga dice «Aggiornata»', (
      tester,
    ) async {
      final h = await pump(tester);
      await checkAll(tester);
      h.updater.gate = Completer<CraftUpdateResult>();

      await tester.tap(action('photocraft'));
      await tester.pump();

      expect(h.updater.calls, ['photocraft']);
      final bar = find.descendant(
        of: row('photocraft'),
        matching: find.byType(LinearProgressIndicator),
      );
      expect(bar, findsOneWidget);
      final progress = _container(
        tester,
        CraftSuiteUpdates,
      ).read(craftUpdatesProvider).progress;
      expect(progress.containsKey('photocraft'), isTrue);
      expect(
        tester.widget<LinearProgressIndicator>(bar).value,
        progress['photocraft'],
      );
      expect(button(tester, action('photocraft')).onPressed, isNull);
      // Solo quella riga: le altre restano libere.
      expect(
        find.descendant(
          of: row('lightcraft'),
          matching: find.byType(LinearProgressIndicator),
        ),
        findsNothing,
      );
      expect(button(tester, action('lightcraft')).onPressed, isNotNull);

      h.service.installs['photocraft'] = const CraftInstall(
        version: '0.9.0',
        installation: 'user',
      );
      h.updater.gate!.complete(
        const CraftUpdateResult.ok('PhotoCraft aggiornata a 0.9.0', '0.9.0'),
      );
      await tester.pumpAndSettle();

      expect(bar, findsNothing);
      expect(
        find.descendant(
          of: action('photocraft'),
          matching: find.text('Aggiornata'),
        ),
        findsOneWidget,
      );
      expect(button(tester, action('photocraft')).onPressed, isNull);
      expect(h.updater.calls, ['photocraft']);
    });

    testWidgets('un aggiornamento fallito scrive il motivo sotto la riga, e '
        '«Aggiorna» resta per riprovare', (tester) async {
      final h = await pump(tester);
      await checkAll(tester);
      h.updater.result = const CraftUpdateResult.failed(
        'Le somme SHA-256 non coincidono: installazione annullata.',
      );

      await tester.tap(action('photocraft'));
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: row('photocraft'),
          matching: find.textContaining('SHA-256 non coincidono'),
        ),
        findsOneWidget,
      );
      expect(button(tester, action('photocraft')).onPressed, isNotNull);
    });

    testWidgets('un controllo fallito per tutte le app lo dice in alto, e '
        'nessuna riga offre un bottone', (tester) async {
      final h = await pump(tester);
      h.releases.failures.clear();
      h.releases.releases.clear();

      await checkAll(tester);

      final state = _container(
        tester,
        CraftSuiteUpdates,
      ).read(craftUpdatesProvider);
      expect(state.checkError, isNotNull);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('craft-updates-check-error')),
          matching: find.text(state.checkError!),
        ),
        findsOneWidget,
      );
      for (final app in craftCatalogue) {
        expect(action(app.id), findsNothing, reason: app.id);
      }
    });

    testWidgets('senza flatpak: il motivo in alto, «Controlla aggiornamenti» '
        'spento, nessun bottone', (tester) async {
      const reason = 'Flatpak non trovato in /usr/bin/flatpak.';
      final h = await pump(tester, reason: reason);

      expect(find.text(reason), findsOneWidget);
      expect(button(tester, check).onPressed, isNull);
      expect(h.releases.asked, isEmpty);
      for (final app in craftCatalogue) {
        expect(action(app.id), findsNothing, reason: app.id);
      }
    });

    testWidgets('l\'elenco delle installate che non si legge: «stato '
        'sconosciuto», nessun «Installa» che sarebbe una supposizione', (
      tester,
    ) async {
      final h = _Harness();
      h.service.listError = const CraftSuiteException(
        'flatpak list non riuscito',
      );
      tester.view.physicalSize = const Size(900, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: h.overrides,
          child: const MaterialApp(home: Scaffold(body: CraftSuiteUpdates())),
        ),
      );
      await tester.pumpAndSettle();
      await checkAll(tester);

      expect(find.textContaining('flatpak list non riuscito'), findsOneWidget);
      expect(inRow('lightcraft', 'stato sconosciuto'), findsOneWidget);
      expect(find.text('non installata'), findsNothing);
      for (final app in craftCatalogue) {
        expect(action(app.id), findsNothing, reason: app.id);
      }
    });
  });

  group('il bottone sulle schede di «App creative»', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    Future<_Harness> pump(WidgetTester tester, {bool check = true}) async {
      final h = _Harness();
      tester.view.physicalSize = const Size(900, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: h.overrides,
          child: const MaterialApp(home: CraftAppsScreen()),
        ),
      );
      await tester.pumpAndSettle();
      if (check) {
        // Il controllo fatto in Pacchetti → Craft: lo stato è lo stesso.
        final done = _container(
          tester,
          CraftAppsScreen,
        ).read(craftUpdatesProvider.notifier).checkAll();
        await tester.pumpAndSettle();
        await done;
      }
      return h;
    }

    Finder card(String id) => find.byKey(ValueKey('craft-card-$id'));
    Finder cardButton(String id) =>
        find.byKey(ValueKey('craft-card-update-$id'));

    testWidgets('senza un controllo nessuna scheda ha il bottone', (
      tester,
    ) async {
      final h = await pump(tester, check: false);

      for (final app in craftCatalogue) {
        expect(cardButton(app.id), findsNothing, reason: app.id);
      }
      expect(h.releases.asked, isEmpty);
    });

    testWidgets('dopo il controllo: «Aggiorna a 0.9.0» sulla scheda '
        'superata, «Installa 1.0.0» su quella mancante, niente su quella '
        'aggiornata o ignota; l\'interruttore dell\'agente resta', (
      tester,
    ) async {
      await pump(tester);

      expect(
        find.descendant(
          of: cardButton('photocraft'),
          matching: find.text('Aggiorna a 0.9.0'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: cardButton('lightcraft'),
          matching: find.text('Installa 1.0.0'),
        ),
        findsOneWidget,
      );
      expect(cardButton('gridcraft'), findsNothing);
      expect(cardButton('filmcraft'), findsNothing);
      expect(
        find.descendant(
          of: card('photocraft'),
          matching: find.byKey(const ValueKey('craft-agent-photocraft')),
        ),
        findsOneWidget,
      );
    });

    testWidgets('il bottone fa la stessa chiamata della tabella: '
        'avanzamento sulla scheda, poi la versione nuova e il bottone '
        'sparisce', (tester) async {
      final h = await pump(tester);
      h.updater.gate = Completer<CraftUpdateResult>();

      await tester.tap(cardButton('photocraft'));
      await tester.pump();

      expect(h.updater.calls, ['photocraft']);
      expect(
        find.descendant(
          of: card('photocraft'),
          matching: find.byType(LinearProgressIndicator),
        ),
        findsOneWidget,
      );
      expect(
        tester.widget<OutlinedButton>(cardButton('photocraft')).onPressed,
        isNull,
      );

      h.service.installs['photocraft'] = const CraftInstall(
        version: '0.9.0',
        installation: 'user',
      );
      h.updater.gate!.complete(
        const CraftUpdateResult.ok('PhotoCraft aggiornata a 0.9.0', '0.9.0'),
      );
      await tester.pumpAndSettle();

      expect(cardButton('photocraft'), findsNothing);
      expect(
        find.descendant(of: card('photocraft'), matching: find.text('v0.9.0')),
        findsOneWidget,
      );
    });

    testWidgets('un aggiornamento fallito dalla scheda scrive il motivo '
        'sulla scheda', (tester) async {
      final h = await pump(tester);
      h.updater.result = const CraftUpdateResult.failed(
        'Download non riuscito: HTTP 404',
      );

      await tester.tap(cardButton('photocraft'));
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: card('photocraft'),
          matching: find.textContaining('HTTP 404'),
        ),
        findsOneWidget,
      );
      expect(
        tester.widget<OutlinedButton>(cardButton('photocraft')).onPressed,
        isNotNull,
      );
    });
  });
}
```

Modify `test/features/packages/packages_screen_test.dart`.

Imports (lines 1–4). Old:
```dart
import 'dart:io';

import 'package:brainiac_plus/core/platform/package_service.dart';
import 'package:brainiac_plus/features/packages/controllers/package_controller.dart';
```
New:
```dart
import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/platform/package_service.dart';
import 'package:brainiac_plus/features/craft_apps/craft_release.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_provider.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_service.dart';
import 'package:brainiac_plus/features/craft_apps/craft_updates_provider.dart';
import 'package:brainiac_plus/features/craft_apps/widgets/craft_suite_updates.dart';
import 'package:brainiac_plus/features/packages/controllers/package_controller.dart';
```

Insert immediately before line 25 (`/// I Roboto che Flutter porta con sé (\`flutter precache\`), o null. Il`):
```dart
/// apt che non risponde mai: la rotella dei pacchetti gira per sempre.
class _HangingPackages extends PackageService {
  @override
  String? get unavailableReason => null;

  @override
  Future<List<PackageInfo>> listAptPackages() =>
      Completer<List<PackageInfo>>().future;

  @override
  Future<List<PackageInfo>> listSnapPackages() async => [];
}

/// Nessun `flatpak list` vero su questa macchina.
class _NoCraftApps extends CraftSuiteService {
  @override
  String? get unavailableReason => null;

  @override
  Future<Map<String, CraftInstall>> installed() async => const {};
}

/// Nessuna rete: conta le domande, e non ne deve arrivare nessuna.
class _NoGitHub extends CraftReleaseClient {
  final asked = <String>[];

  @override
  Future<CraftRelease> latest(CraftApp app) async {
    asked.add(app.id);
    throw const CraftReleaseException('niente rete nei test');
  }
}

```

Insert immediately before line 132 (`  group('l\'intestazione sui telefoni, con i caratteri veri', () {`). This test is not `skip: _skip` and does not need the Roboto fonts:
```dart
  testWidgets('la quarta scheda «Craft» mostra gli aggiornamenti della '
      'suite al posto dell\'elenco, e la rotella di apt e snap non la copre', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final github = _NoGitHub();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          packageProvider.overrideWith(
            (ref) => PackageController(packageService: _HangingPackages()),
          ),
          craftSuiteServiceProvider.overrideWithValue(_NoCraftApps()),
          craftReleaseClientProvider.overrideWithValue(github),
        ],
        child: const MaterialApp(home: PackagesScreen()),
      ),
    );
    // Niente pumpAndSettle: la rotella di apt gira per sempre.
    await tester.pump();

    for (final tab in const ['All', 'APT', 'Snap', 'Craft']) {
      expect(find.text(tab), findsOneWidget, reason: tab);
    }
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byType(CraftSuiteUpdates), findsNothing);

    await tester.tap(find.text('Craft'));
    await tester.pump();
    await tester.pump();

    expect(find.byType(CraftSuiteUpdates), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Controlla aggiornamenti'), findsOneWidget);
    // Aprire la scheda non chiama GitHub: solo il bottone.
    expect(github.asked, isEmpty);

    await tester.tap(find.text('All'));
    await tester.pump();

    expect(find.byType(CraftSuiteUpdates), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

```

- [ ] **Step 2: Run it, expect FAIL**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && flutter test test/features/craft_apps/craft_suite_updates_test.dart test/features/packages/packages_screen_test.dart
```
Expected: both files fail to compile with `Error when reading 'lib/features/craft_apps/widgets/craft_suite_updates.dart': No such file or directory` and `Undefined name 'CraftSuiteUpdates'`. The run ends with `Some tests failed.` and exit code 1.

- [ ] **Step 3: Implementation**

Create `lib/features/craft_apps/widgets/craft_suite_updates.dart`:

```dart
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../dashboard/widgets/hud/hud_theme.dart';
import '../craft_suite.dart';
import '../craft_suite_provider.dart';
import '../craft_updates_provider.dart';

/// Quello che la riga e la scheda possono offrire per [app].
///
/// [CraftUpdateAction.unknown] anche quando flatpak qui non c'è, o quando
/// l'elenco delle installate non è ancora letto o non si è potuto leggere:
/// lì «Installa» sarebbe un'affermazione senza prova, l'app potrebbe
/// esserci già.
CraftUpdateAction craftUpdateOffer(
  CraftApp app,
  CraftSuiteState suite,
  CraftUpdatesState updates, {
  bool serviceAvailable = true,
}) {
  if (!serviceAvailable || !suite.loaded) return CraftUpdateAction.unknown;
  if (suite.error != null && suite.installed.isEmpty) {
    return CraftUpdateAction.unknown;
  }
  return craftUpdateActionFor(
    app,
    suite.installed[app.id],
    updates.latest[app.id],
  );
}

/// Install e update fanno la stessa cosa (`flatpak install` del bundle
/// nuovo): sono le due azioni che meritano un bottone acceso.
bool craftActionInstalls(CraftUpdateAction action) =>
    action == CraftUpdateAction.install || action == CraftUpdateAction.update;

/// Gli aggiornamenti della suite ArtCraft: per ogni app la versione
/// installata, l'ultima pubblicata su GitHub, e il bottone che installa o
/// aggiorna. È la scheda «Craft» di Pacchetti.
///
/// GitHub si chiama solo con «Controlla aggiornamenti» (60 richieste
/// all'ora senza login, 13 per controllo); le versioni installate invece
/// sono locali e si rileggono all'apertura, come fa la pagina App creative.
class CraftSuiteUpdates extends ConsumerStatefulWidget {
  const CraftSuiteUpdates({super.key});

  @override
  ConsumerState<CraftSuiteUpdates> createState() => _CraftSuiteUpdatesState();
}

class _CraftSuiteUpdatesState extends ConsumerState<CraftSuiteUpdates> {
  @override
  void initState() {
    super.initState();
    // Dopo il primo frame: un provider non si cambia mentre l'albero si
    // sta costruendo. Una lettura già in volo non se ne prende una seconda.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || ref.read(craftSuiteProvider).loading) return;
      ref.read(craftSuiteProvider.notifier).refresh();
    });
  }

  @override
  Widget build(BuildContext context) {
    final suite = ref.watch(craftSuiteProvider);
    final updates = ref.watch(craftUpdatesProvider);
    final unavailable = ref.watch(craftSuiteServiceProvider).unavailableReason;
    final checkError = updates.checkError;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: [
        _header(updates, canCheck: unavailable == null),
        const SizedBox(height: 12),
        if (unavailable != null) ...[
          _Notice(
            text: unavailable,
            tone: HudTheme.amber,
            icon: Icons.warning_amber_rounded,
          ),
          const SizedBox(height: 10),
        ],
        if (suite.error != null) ...[
          _Notice(
            text: suite.error!,
            tone: HudTheme.danger,
            icon: Icons.error_outline,
          ),
          const SizedBox(height: 10),
        ],
        if (checkError != null) ...[
          _Notice(
            key: const ValueKey('craft-updates-check-error'),
            text: checkError,
            tone: HudTheme.danger,
            icon: Icons.cloud_off_outlined,
          ),
          const SizedBox(height: 10),
        ],
        for (final app in craftCatalogue) ...[
          _row(app, suite, updates, serviceAvailable: unavailable == null),
          const SizedBox(height: 8),
        ],
        const SizedBox(height: 8),
        Text(
          'Gli aggiornamenti arrivano da GitHub (storytold) e vengono '
          'verificati con SHA-256 prima dell\'installazione.',
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.6),
            fontSize: 12,
            height: 1.45,
          ),
        ),
      ],
    );
  }

  Widget _header(CraftUpdatesState updates, {required bool canCheck}) {
    final at = updates.checkedAt;
    // Wrap: a 320 px, o coi caratteri grandi, l'ora va sotto il bottone
    // invece di traboccare.
    return Wrap(
      spacing: 12,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        OutlinedButton.icon(
          key: const ValueKey('craft-updates-check'),
          onPressed: canCheck && !updates.checking
              ? () => ref.read(craftUpdatesProvider.notifier).checkAll()
              : null,
          icon: const Icon(Icons.refresh, size: 16),
          label: Text(
            updates.checking
                ? 'Controllo in corso…'
                : 'Controlla aggiornamenti',
          ),
          style: _buttonStyle(enabled: canCheck && !updates.checking),
        ),
        if (at != null)
          Text(
            'Ultimo controllo ${_hhmm(at.toLocal())}',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.6),
              fontSize: 12,
            ),
          ),
      ],
    );
  }

  Widget _row(
    CraftApp app,
    CraftSuiteState suite,
    CraftUpdatesState updates, {
    required bool serviceAvailable,
  }) {
    final action = craftUpdateOffer(
      app,
      suite,
      updates,
      serviceAvailable: serviceAvailable,
    );
    final busy = updates.isBusy(app.id);
    final latest = updates.latest[app.id];
    final error = updates.errors[app.id];
    final offers = craftActionInstalls(action);

    return Container(
      key: ValueKey('craft-update-row-${app.id}'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      app.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    // Installata → ultima pubblicata. Wrap: a 320 px va a
                    // capo invece di traboccare.
                    Wrap(
                      spacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          _installedLabel(app, suite),
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.72),
                            fontSize: 12,
                          ),
                        ),
                        Icon(
                          Icons.arrow_forward,
                          size: 12,
                          color: Colors.white.withValues(alpha: 0.55),
                        ),
                        Text(
                          latest == null ? '—' : 'v${latest.version}',
                          style: TextStyle(
                            color: offers
                                ? HudTheme.accent
                                : Colors.white.withValues(alpha: 0.72),
                            fontSize: 12,
                            fontWeight: offers
                                ? FontWeight.w600
                                : FontWeight.normal,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              // Ignota (nessun controllo, GitHub muto, elenco illeggibile):
              // nessun bottone, invece di uno che indovina.
              if (action != CraftUpdateAction.unknown) ...[
                const SizedBox(width: 8),
                OutlinedButton(
                  key: ValueKey('craft-update-${app.id}'),
                  onPressed: offers && !busy ? () => _run(app) : null,
                  style: _buttonStyle(enabled: offers && !busy),
                  child: Text(switch (action) {
                    CraftUpdateAction.install => 'Installa',
                    CraftUpdateAction.update => 'Aggiorna',
                    _ => 'Aggiornata',
                  }),
                ),
              ],
            ],
          ),
          if (busy) ...[
            const SizedBox(height: 10),
            _ProgressBar(value: updates.progress[app.id]),
          ],
          if (error != null) ...[const SizedBox(height: 8), _ErrorText(error)],
        ],
      ),
    );
  }

  /// L'esito resta nello stato: un errore va sotto la riga, un successo
  /// la fa diventare «Aggiornata».
  void _run(CraftApp app) {
    ref.read(craftUpdatesProvider.notifier).installOrUpdate(app);
  }
}

/// Il bottone compatto delle schede di App creative: «Aggiorna a 0.9.0» o
/// «Installa 0.6.1», con la stessa chiamata della riga in Pacchetti →
/// Craft. La pagina lo mette nello spazio `extra` della scheda solo quando
/// [craftUpdateOffer] dice install o update; da solo non si mostra
/// altrimenti.
class CraftCardUpdateButton extends ConsumerWidget {
  const CraftCardUpdateButton({super.key, required this.app});

  final CraftApp app;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final updates = ref.watch(craftUpdatesProvider);
    final action = craftUpdateOffer(
      app,
      ref.watch(craftSuiteProvider),
      updates,
      serviceAvailable:
          ref.watch(craftSuiteServiceProvider).unavailableReason == null,
    );
    final latest = updates.latest[app.id];
    if (latest == null || !craftActionInstalls(action)) {
      return const SizedBox.shrink();
    }
    final busy = updates.isBusy(app.id);
    final error = updates.errors[app.id];
    final update = action == CraftUpdateAction.update;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        OutlinedButton.icon(
          key: ValueKey('craft-card-update-${app.id}'),
          onPressed: busy
              ? null
              : () => ref
                    .read(craftUpdatesProvider.notifier)
                    .installOrUpdate(app),
          icon: Icon(update ? Icons.upgrade : Icons.download, size: 15),
          label: Text(
            update
                ? 'Aggiorna a ${latest.version}'
                : 'Installa ${latest.version}',
          ),
          style: _buttonStyle(enabled: !busy),
        ),
        if (busy) ...[
          const SizedBox(height: 8),
          _ProgressBar(value: updates.progress[app.id]),
        ],
        if (error != null) ...[const SizedBox(height: 6), _ErrorText(error)],
      ],
    );
  }
}

/// Come «Apri» sulle schede: corallo acceso, bianco a 0.55 da spento (il
/// grigio al 38% del tema non si legge sul fondo scuro).
ButtonStyle _buttonStyle({required bool enabled}) => OutlinedButton.styleFrom(
  foregroundColor: HudTheme.accent,
  disabledForegroundColor: Colors.white.withValues(alpha: 0.55),
  visualDensity: VisualDensity.compact,
  side: BorderSide(
    color: HudTheme.accent.withValues(alpha: enabled ? 0.4 : 0.15),
  ),
);

/// Null = indeterminata: il download non ha ancora detto quanto è grande.
class _ProgressBar extends StatelessWidget {
  const _ProgressBar({required this.value});

  final double? value;

  @override
  Widget build(BuildContext context) {
    return LinearProgressIndicator(
      value: value,
      minHeight: 3,
      color: HudTheme.accent,
      backgroundColor: Colors.white.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(2),
    );
  }
}

class _ErrorText extends StatelessWidget {
  const _ErrorText(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        color: HudTheme.danger,
        fontSize: 12,
        height: 1.35,
      ),
    );
  }
}

/// Un avviso sopra le righe: detto una volta, non ripetuto su ognuna.
class _Notice extends StatelessWidget {
  const _Notice({
    super.key,
    required this.text,
    required this.tone,
    required this.icon,
  });

  final String text;
  final Color tone;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: tone.withValues(alpha: 0.3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: tone),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(color: tone, fontSize: 12, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }
}

/// Flatpak può elencare un'app senza versione: meglio «installata» che una
/// «v» da sola. Prima della prima lettura «…»: «non installata» sarebbe
/// una supposizione.
String _installedLabel(CraftApp app, CraftSuiteState suite) {
  if (!suite.loaded) return '…';
  final install = suite.installed[app.id];
  if (install != null) {
    return install.version.isEmpty ? 'installata' : 'v${install.version}';
  }
  if (suite.error != null && suite.installed.isEmpty) {
    return 'stato sconosciuto';
  }
  return 'non installata';
}

String _hhmm(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:'
    '${t.minute.toString().padLeft(2, '0')}';
```

The text-contrast guard is respected: every `TextStyle` with dimmed white uses alpha 0.6 or 0.72, and no `TextStyle` uses a dimmed accent. The accent with alpha appears only in `BorderSide`.

Modify `lib/features/packages/packages_screen.dart`.

Lines 9–10. Old:
```dart
import '../../routes/app_routes.dart';
import 'controllers/package_controller.dart';
```
New:
```dart
import '../../routes/app_routes.dart';
import '../craft_apps/widgets/craft_suite_updates.dart';
import 'controllers/package_controller.dart';
```

Lines 49–55. Old:
```dart
              Expanded(
                child: state.isLoading
                    ? const Center(
                        child: CircularProgressIndicator(color: Colors.white),
                      )
                    : _buildPackageList(state.filteredPackages),
              ),
```
New:
```dart
              Expanded(
                // «Craft» non è un elenco apt/snap: la suite ha il suo stato
                // (craftUpdatesProvider), e la rotella dei pacchetti, che
                // gira finché apt risponde, non la copre.
                child: state.source == 'craft'
                    ? const CraftSuiteUpdates()
                    : state.isLoading
                    ? const Center(
                        child: CircularProgressIndicator(color: Colors.white),
                      )
                    : _buildPackageList(state.filteredPackages),
              ),
```

Line 224. Old:
```dart
          _buildTabButton('Snap', 'snap', state.source),
        ],
```
New:
```dart
          _buildTabButton('Snap', 'snap', state.source),
          const SizedBox(width: 8),
          _buildTabButton('Craft', 'craft', state.source),
        ],
```

Modify `lib/features/packages/controllers/package_controller.dart`, line 15. Old:
```dart
  final String source; // all, apt, snap
```
New:
```dart
  final String source; // all, apt, snap, craft (the ArtCraft suite's own view)
```

Modify `lib/features/craft_apps/craft_apps_screen.dart`.

Lines 11–13. Old:
```dart
import 'craft_suite_service.dart' show CraftLaunchResult;
import 'widgets/craft_agent_switch.dart';
import 'widgets/craft_app_card.dart';
```
New:
```dart
import 'craft_suite_service.dart' show CraftLaunchResult;
import 'craft_updates_provider.dart';
import 'widgets/craft_agent_switch.dart';
import 'widgets/craft_app_card.dart';
import 'widgets/craft_suite_updates.dart';
```

Lines 102–104. Old:
```dart
    final agentIds = enabledCraftIds(
      ref.watch(extendedSettingsProvider.select((s) => s.mcpServers)),
    );
```
New:
```dart
    final agentIds = enabledCraftIds(
      ref.watch(extendedSettingsProvider.select((s) => s.mcpServers)),
    );
    // Le versioni pubblicate arrivano dal controllo in Pacchetti → Craft:
    // qui non si chiama GitHub, si mostra solo quello che si sa già.
    final updates = ref.watch(craftUpdatesProvider);
```

Line 147. Old:
```dart
                        _grid(suite, unavailable, agentIds),
```
New:
```dart
                        _grid(suite, unavailable, agentIds, updates),
```

Lines 221–225. Old:
```dart
  Widget _grid(
    CraftSuiteState suite,
    String? unavailable,
    Set<String> agentIds,
  ) {
```
New:
```dart
  Widget _grid(
    CraftSuiteState suite,
    String? unavailable,
    Set<String> agentIds,
    CraftUpdatesState updates,
  ) {
```

Lines 268–272. Plan C's switch stays first. Old:
```dart
                  extra: [
                    if (app.mcp != null &&
                        (suite.isInstalled(app) || agentIds.contains(app.id)))
                      CraftAgentSwitch(app: app),
                  ],
```
New:
```dart
                  extra: [
                    if (app.mcp != null &&
                        (suite.isInstalled(app) || agentIds.contains(app.id)))
                      CraftAgentSwitch(app: app),
                    // Solo quando c'è da fare: una versione nuova nota, o
                    // un'app che manca. Ignota o già aggiornata, niente.
                    if (craftActionInstalls(
                      craftUpdateOffer(
                        app,
                        suite,
                        updates,
                        serviceAvailable: unavailable == null,
                      ),
                    ))
                      CraftCardUpdateButton(app: app),
                  ],
```

- [ ] **Step 4: Run, expect PASS**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && dart format lib test && flutter analyze && flutter test test/features/craft_apps test/features/packages test/core/theme/text_contrast_guard_test.dart
```
Expected:
- `dart format`: 0 files changed after the edits above, which are already formatted.
- `flutter analyze`: `No issues found!`
- Tests: `All tests passed!` This covers:
  - the 12 new widget tests;
  - the new «Craft» tab test;
  - the existing Packages header tests, including the Roboto phone-width checks at 320/360/412 px with four tabs;
  - all existing `craft_apps_screen_test.dart` tests, including the agent switch ones;
  - the text-contrast guard.

Then the full gate:
```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && flutter test
```
Expected: `All tests passed!`

- [ ] **Step 5: Commit**

```bash
cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && git add lib/features/craft_apps/widgets/craft_suite_updates.dart lib/features/craft_apps/craft_apps_screen.dart lib/features/packages/packages_screen.dart lib/features/packages/controllers/package_controller.dart test/features/craft_apps/craft_suite_updates_test.dart test/features/packages/packages_screen_test.dart && git commit -F - <<'EOF'
feat(craft_apps): show suite updates in Packages and on the app cards

Adds CraftSuiteUpdates (installed vs latest, Installa/Aggiorna/Aggiornata,
per-row progress and error, the SHA-256 note) as a fourth «Craft» filter
in PackagesScreen, outside the apt/snap spinner so a slow apt list never
hides it, and a compact «Aggiorna a X»/«Installa X» button on the
CraftAppsScreen cards next to the agent switch, calling the same
controller. GitHub is only called from «Controlla aggiornamenti»: the
unauthenticated API allows 60 requests an hour and a check costs 13, so
opening either screen fetches nothing; install buttons stay hidden while
the installed list is unknown, so they never claim an app is missing.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
EOF
```

> **Validated in the scratch copy** (`…/scratchpad/planB/scratch-5`): Tasks 2–4 are not in the repo yet, so the run used stand-ins written to the contract's signatures, and the stand-in controller reads `craftReleaseClientProvider`/`craftUpdaterProvider`.
> - **Fail before:** Step 2 failed to compile, as expected.
> - **Pass after:** after Step 3, `dart format --set-exit-if-changed lib test` gave exit 0 and `flutter analyze` reported «No issues found!». `test/features/craft_apps`, `test/features/packages`, `test/core/theme`, `test/routes` and `test/core/navigation` gave «+241: All tests passed!», with the Roboto phone-width tests run, not skipped.
> - **Mutation checks:** I put the spinner back over Craft, left «Controlla aggiornamenti» enabled during the check, and left the row button enabled while busy. Each change made the matching test fail.
>
> The full `flutter test` suite was not run in the scratch copy, to avoid competing with the run already going in the worktree.

---

### Task 6: Gates, real-app check, merge

- [ ] **Step 1:** `cd /home/utente/BrainiacPlus/.claude/worktrees/suite-installation-config-cfed05 && dart format lib test && flutter analyze && flutter test` — all green.
- [ ] **Step 2:** Real-app check on an isolated debug instance (scratch XDG dirs, `FLATPAK_USER_DIR=$HOME/.local/share/flatpak`, no session bus; set «Solo su richiesta» first; drive with the ui spool + Marionette key taps only): Pacchetti → «Craft» tab → «Controlla aggiornamenti» lists 13 rows with installed = latest («Aggiornata»), no download happens. Do NOT install or reinstall anything on the real machine unless an app is actually outdated.
- [ ] **Step 3:** No other BrainiacPlus session mid-merge → `merge --no-ff feat/craft-apps-updates` into `main`; verify the merged tree equals the tested tree.


---

## Outcome (2026-10-19)

- Tasks 1–5 were merged and pushed to `main` by another session (`f351cc08`) before Task 5's review and the final review could run (session limit). Those reviews ran post-merge on `fix/craft-updates-review`: 0 Critical, 3 robustness Important (a stalled error body hung the row; an install timeout let a second install start; a stale installed list re-offered «Aggiorna») plus minors, all fixed there with tests. The root cause of the timeout race — `SystemProcessRunner` does not kill a timed-out process — is a separate task.
- **Broken-build stretch on `main`:** on 2026-10-18 20:17 Task 5's UI commit was cherry-picked alone onto `main` as `995afe69` (same patch as `9ec9f64a`) without the commits it imports. `995afe69`, `ea76700f` and `22e9b4fd` do not compile; `f351cc08` is whole again. Pushed history is not rewritten — when bisecting, run `git bisect skip 995afe69 ea76700f 22e9b4fd`.
