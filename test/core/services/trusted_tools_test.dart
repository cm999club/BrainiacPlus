// Post-merge review vault-6: the programs that receive a secret on stdin
// (age, age-keygen, dd) or that judge a key file (stat, chmod) come from
// folders only root writes, never from whatever PATH finds first
// (~/.local/bin is first on PATH here, and any run can write there).
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/cloud/cloud_engine_store.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_provider.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_prices.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_spend_ledger.dart';
import 'package:brainiac_plus/core/services/cloud/project_env_store.dart';
import 'package:brainiac_plus/core/services/env_vault/age_cli.dart';
import 'package:brainiac_plus/core/services/env_vault/env_vault_key_store.dart';
import 'package:brainiac_plus/core/services/github/gh_secrets.dart';
import 'package:brainiac_plus/core/services/github/github_env_sync_store.dart';
import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/core/services/trusted_tools.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;

  // Resolved: on macOS the temporary folder is reached through a link
  // (/var → /private/var) and the paths asked of stat are the real ones.
  setUp(
    () => dir = Directory(
      Directory.systemTemp
          .createTempSync('trusted_tools')
          .resolveSymbolicLinksSync(),
    ),
  );

  /// The system's own copy of [tool]: /usr/bin on Linux, /bin for dd and
  /// chmod on macOS.
  String sys(String tool) =>
      File('/usr/bin/$tool').existsSync() ? '/usr/bin/$tool' : '/bin/$tool';
  tearDown(() {
    debugTrustedBinDirs = null;
    dir.deleteSync(recursive: true);
  });

  File script(String name, String body) {
    final f = File('${dir.path}/$name')
      ..writeAsStringSync('#!/bin/sh\n$body\n');
    Process.runSync('chmod', ['755', f.path]);
    return f;
  }

  test('the folders are the system ones', () {
    expect(kTrustedBinDirs, ['/usr/bin', '/bin', '/usr/local/bin']);
  });

  test('stat prints uid and mode with the flags of each system', () {
    expect(rootOnlyStatArgs(HostOs.linux), ['-L', '-c', '%u %a', '--']);
    expect(rootOnlyStatArgs(HostOs.windows), ['-L', '-c', '%u %a', '--']);
    // BSD stat: -c is not a flag there, so every tool read as untrusted.
    expect(rootOnlyStatArgs(HostOs.macos), ['-L', '-f', '%u %Lp', '--']);
  });

  test('a Mac also searches Homebrew, under the owner rule', () {
    expect(trustedBinDirsFor(HostOs.linux), kTrustedBinDirs);
    expect(trustedBinDirsFor(HostOs.macos), [
      '/usr/bin',
      '/bin',
      '/usr/local/bin',
      '/opt/homebrew/bin',
    ]);
    expect(statSaysOwnerOnly('501 755', 501), isTrue);
    expect(statSaysOwnerOnly('0 755', 501), isTrue);
    expect(statSaysOwnerOnly('502 755', 501), isFalse, reason: 'someone else');
    expect(statSaysOwnerOnly('501 775', 501), isFalse, reason: 'group write');
    expect(statSaysOwnerOnly('501 757', 501), isFalse, reason: 'others write');
    expect(statSaysOwnerOnly('me 755', 501), isFalse);
    // The person's own folders count only inside Homebrew's trees.
    expect(inMacBrewTree('/opt/homebrew/bin'), isTrue);
    expect(inMacBrewTree('/opt/homebrew/Cellar/gh/2.0/bin/gh'), isTrue);
    expect(inMacBrewTree('/usr/local/bin'), isTrue);
    expect(inMacBrewTree('/opt/homebrewed/bin'), isFalse);
    expect(inMacBrewTree('/private/var/folders/x/T/bin'), isFalse);
    expect(inMacBrewTree('/Users/me/bin'), isFalse);
    expect(hardLinkStatArgs(HostOs.macos), ['-f', '%l', '--']);
    expect(hardLinkStatArgs(HostOs.linux), ['-c', '%h', '--']);
  });

  test('Windows: a short list of programs, from their installers', () {
    const env = {
      'ProgramFiles': r'C:\Program Files',
      'LOCALAPPDATA': r'C:\Users\me\AppData\Local',
    };
    expect(
      windowsTrustedCandidates('git', env).first,
      r'C:\Program Files\Git\cmd\git.exe',
    );
    expect(
      windowsTrustedCandidates('gh', env),
      contains(r'C:\Program Files\GitHub CLI\gh.exe'),
    );
    expect(
      windowsTrustedCandidates('age', env).last,
      r'C:\Users\me\AppData\Local\Microsoft\WinGet\Links\age.exe',
    );
    // Nothing else: chmod, dd and bash keep reading as missing there.
    expect(windowsTrustedCandidates('chmod', env), isEmpty);
    expect(windowsTrustedCandidates('bash', env), isEmpty);
  });

  test('a tool is found only in the folders given', () {
    final probe = script('zz-trusted-probe', 'true');
    expect(
      trustedTool('zz-trusted-probe', dirs: [dir.path], rootOnly: (_) => true),
      probe.path,
    );
    expect(trustedTool('zz-trusted-probe'), isNull);
    expect(trustedTool('sh'), anyOf('/usr/bin/sh', '/bin/sh'));
    expect(trustedTool('../sh', dirs: ['/usr/bin']), isNull);
  });

  test('age runs from the trusted folders, the secret on its stdin', () async {
    script('age-keygen', r'cat > "$(dirname "$0")/stdin"; echo age1pub');
    debugTrustedBinDirs = [dir.path];
    final run = trustedAgeRunner();
    final r = await run('age-keygen', ['-y'], input: utf8.encode('SECRET'));
    expect(r.exitCode, 0);
    expect(File('${dir.path}/stdin').readAsStringSync(), 'SECRET');
    final empty = Directory('${dir.path}/empty')..createSync();
    debugTrustedBinDirs = [empty.path];
    final none = await trustedAgeRunner()('age-keygen', [
      '-y',
    ], input: utf8.encode('SECRET'));
    expect(none.exitCode, 127);
  });

  // Review of 7a8aa9c6, vault-6-missing-and-link-trust: «only root writes
  // there» is checked, for the folder, the file a link reaches and every
  // folder above that file.
  test('a folder root does not hold is not trusted', () {
    script('zz-trusted-probe', 'true');
    expect(trustedTool('zz-trusted-probe', dirs: [dir.path]), isNull);
    expect(trustedTool('sh'), anyOf('/usr/bin/sh', '/bin/sh'));
  });

  // Review of 90b28ea0, vault2-owner-check-coverage: each part of the line
  // stat gives, alone.
  test('root owns it and only root writes it', () {
    expect(statSaysRootOnly('0 755'), isTrue);
    expect(statSaysRootOnly('0 4755'), isTrue);
    expect(statSaysRootOnly('1000 755'), isFalse, reason: 'not root');
    expect(statSaysRootOnly('0 775'), isFalse, reason: 'group write');
    expect(statSaysRootOnly('0 757'), isFalse, reason: 'others write');
    expect(statSaysRootOnly('0 1777'), isFalse, reason: '/tmp');
    expect(statSaysRootOnly('0'), isFalse);
    expect(statSaysRootOnly('root 755'), isFalse);
  });

  test('a link is judged by the file it reaches', () {
    final target = Directory('${dir.path}/elsewhere')..createSync();
    final real = File('${target.path}/tool')..writeAsStringSync('#!/bin/sh\n');
    final bin = Directory('${dir.path}/bin')..createSync();
    Link('${bin.path}/tool').createSync(real.path);
    final asked = <String>[];
    expect(
      trustedTool(
        'tool',
        dirs: [bin.path],
        rootOnly: (paths) {
          asked.addAll(paths);
          return !paths.contains(target.path);
        },
      ),
      isNull,
    );
    expect(asked, containsAll([bin.path, real.path, target.path, '/']));
  });

  // What the machine has installed changes none of these tests: the system
  // folders are the test's own (age came to /usr/bin with apt on
  // 2026-11-24, and turned them red), and so are HOME and PATH.
  Directory folder(String name) =>
      Directory('${dir.path}/$name')..createSync(recursive: true);

  test('an age only outside the system folders is named, never run', () {
    script('age', 'touch "\$(dirname "\$0")/ran"');
    debugTrustedBinDirs = [folder('system').path];
    final env = {
      'HOME': '${dir.path}/home',
      'PATH': '${dir.path}:${folder('empty').path}',
    };
    expect(untrustedCopyOf('age', env: env), '${dir.path}/age');
    expect(
      untrustedCopyOf('age', env: {'HOME': '${dir.path}/home', 'PATH': ''}),
      isNull,
    );
    expect(untrustedAgeNote(env: env), contains('${dir.path}/age'));
    expect(untrustedAgeNote(env: env), contains('apt'));
    expect(File('${dir.path}/ran').existsSync(), isFalse);
  });

  // Review of 90b28ea0, vault2-age-note-path: the app's PATH lacks the
  // per-user toolchain folders, where go install and others put age.
  test('an age in ~/go/bin, nix or linuxbrew is named too', () {
    debugTrustedBinDirs = [folder('system').path];
    final path = folder('empty').path;
    for (final where in ['go/bin', '.nix-profile/bin', '.linuxbrew/bin']) {
      final home = Directory('${dir.path}/h-${where.hashCode}')..createSync();
      final bin = Directory('${home.path}/$where')..createSync(recursive: true);
      File('${bin.path}/age').writeAsStringSync('#!/bin/sh\n');
      expect(
        untrustedAgeNote(env: {'HOME': home.path, 'PATH': path}),
        contains('${bin.path}/age'),
        reason: where,
      );
    }
  });

  test('an age the system folders hold says nothing, and is no copy', () {
    final system = folder('system');
    for (final tool in ['age', 'age-keygen']) {
      File('${system.path}/$tool').writeAsStringSync('#!/bin/sh\n');
    }
    debugTrustedBinDirs = [system.path];
    final env = {'HOME': '${dir.path}/home', 'PATH': system.path};
    expect(untrustedCopyOf('age', env: env), isNull);
    expect(untrustedAgeNote(env: env), isNull);
  });

  // Review of 90b28ea0, publish-8854: a gh outside the system folders.
  test('a gh outside the system folders is named for the .env section', () {
    script('gh', 'exit 0');
    debugTrustedBinDirs = [Directory('${dir.path}/none').path];
    final env = {'HOME': '${dir.path}/home', 'PATH': dir.path};
    expect(untrustedGhNote(env: env), contains('${dir.path}/gh'));
    expect(untrustedGhNote(env: env), contains('apt'));
    // A gh the system folders hold: nothing to say.
    final system = folder('system');
    File('${system.path}/gh').writeAsStringSync('#!/bin/sh\n');
    debugTrustedBinDirs = [system.path];
    expect(untrustedGhNote(env: env), isNull);
  });

  // Review of 7a8aa9c6, merge-4 and vault-6-test-coverage: what the key code
  // really starts, not how it is spelled. Each wrapper logs, then runs the
  // system program.
  test(
    'dd, stat, chmod and age-keygen come from the trusted folders',
    () async {
      final log = File('${dir.path}/log');
      for (final tool in ['dd', 'stat', 'chmod']) {
        script(tool, 'echo $tool >> "${log.path}"; exec ${sys(tool)} "\$@"');
      }
      script('age-keygen', 'echo age-keygen >> "${log.path}"; echo age1pub');
      debugTrustedBinDirs = [dir.path];
      final project = Directory('${dir.path}/p')..createSync();
      File('${project.path}/.env').writeAsStringSync('A=1\n');
      await replaceFileSafely(project.path, 'x', 'y', mode: 0x180);
      await refuseHardLinkedEnv(project.path);
      await EnvVaultKeyStore(home: '${dir.path}/home').write('K\n');
      final r = await appAge('age-keygen', ['-y'], input: utf8.encode('K'));
      expect(r.exitCode, 0);
      expect(
        log.readAsLinesSync(),
        // No dd on macOS: the app writes through its own descriptor there.
        containsAll([
          if (!Platform.isMacOS) 'dd',
          'stat',
          'chmod',
          'age-keygen',
        ]),
      );
    },
  );

  test('the key code starts no tool by its bare name', () {
    for (final (path, bare) in [
      ('lib/core/services/cloud/project_env_store.dart', 'exec dd '),
      ('lib/core/services/cloud/project_env_store.dart', "run('stat'"),
      (
        'lib/core/services/env_vault/env_vault_key_store.dart',
        "runSync('chmod'",
      ),
      ('lib/core/services/env_vault/age_cli.dart', 'runAgeProcess(executable'),
      // Review of 7a8aa9c6, merge-5: every chmod of the app.
      for (final path in [
        'lib/core/services/github/github_env_sync_store.dart',
        'lib/core/services/cloud/cloud_engine_store.dart',
        'lib/core/services/cloud/cloud_spend_ledger.dart',
        'lib/core/gateway/gateway_token_file.dart',
        'lib/features/connections/gateway/gateway_clients_card.dart',
        'lib/features/ai_assistant/services/chat_share.dart',
        'lib/features/ai_assistant/services/suspended_run_store.dart',
        'lib/core/services/device_link/link_identity.dart',
      ])
        for (final bare in ["run('chmod'", "runSync('chmod'"]) (path, bare),
    ]) {
      expect(
        File(path).readAsStringSync(),
        isNot(contains(bare)),
        reason: path,
      );
    }
  });
  // Review of 7a8aa9c6, merge-5: gh gets every value «Manda a GitHub…»
  // sends, and chmod makes the stores' files private: both from the
  // trusted folders, never the first on PATH.
  test('gh for the values and chmod for the stores come from the trusted '
      'folders', () async {
    final log = File('${dir.path}/log');
    script(
      'gh',
      'echo "gh \$*" >> "${log.path}"; cat >> "${log.path}"; echo >> "${log.path}"',
    );
    script('chmod', 'echo chmod >> "${log.path}"; exec ${sys('chmod')} "\$@"');
    debugTrustedBinDirs = [dir.path];
    final sent = await appGhInput([
      'secret',
      'set',
      'NEW_TOKEN',
    ], input: 'made-up-value');
    expect(sent.exitCode, 0);
    final home = '${dir.path}/home';
    expect(
      GithubEnvSyncStore(home: home).recordSent(
        'o/r',
        const GhEnvLevel.repository(),
        'K',
        fingerprintOf('v', kind: SentKind.secret, at: DateTime(2026)),
      ),
      isTrue,
    );
    expect(
      CloudEngineStore(home: home).write(
        '/p',
        ProjectCloudEngine(
          provider: CloudProviderId.anthropic,
          model: 'claude-sonnet-5-5',
          capUsd: 30,
          contextChars: 200000,
          refusalFallback: false,
          acceptedAt: DateTime(2026, 11, 21),
        ),
      ),
      isTrue,
    );
    await JsonlCloudSpendLedger(() async => File('$home/spend.jsonl')).append(
      CloudSpendRecord(
        at: DateTime(2026, 11, 21),
        project: '/p',
        provider: CloudProviderId.anthropic,
        model: 'claude-opus-5-5',
        usage: const CloudUsage(inputTokens: 10, outputTokens: 2),
        usd: 0.01,
      ),
    );
    final lines = log.readAsLinesSync();
    expect(lines, containsAll(['gh secret set NEW_TOKEN', 'made-up-value']));
    expect(lines.where((l) => l == 'chmod'), hasLength(3));
  });
}
