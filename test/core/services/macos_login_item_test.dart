import 'dart:io';

import 'package:brainiac_plus/core/services/linux_desktop_integration.dart';
import 'package:brainiac_plus/core/services/macos_login_item.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  const exe = '/Applications/BrainiacPlus.app/Contents/MacOS/BrainiacPlus';
  late MacLoginItem item;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('launch_agents');
    item = MacLoginItem(launchAgentsDir: () => dir, executablePath: () => exe);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  File plist() => File('${dir.path}/com.cm999club.brainiacplus.plist');

  test('enable writes a plist that reads back with RunAtLoad', () {
    final r = item.enable();
    expect(r.outcome, LinuxAutostartOutcome.enabledVerified);
    final text = plist().readAsStringSync();
    expect(text, contains('<key>RunAtLoad</key>'));
    expect(text, contains('<string>$exe</string>'));
    expect(text, contains('<string>com.cm999club.brainiacplus</string>'));
    expect(item.isEnabled(), isTrue);
  });

  test('a plist pointing at an old binary is not enabled', () {
    plist().writeAsStringSync(launchAgentPlist('/old/BrainiacPlus'));
    expect(item.isEnabled(), isFalse);
    expect(item.sync(true).outcome, LinuxAutostartOutcome.enabledVerified);
    expect(item.isEnabled(), isTrue);
  });

  test('disable removes the file and verifies', () {
    item.enable();
    expect(item.disable().outcome, LinuxAutostartOutcome.disabledVerified);
    expect(plist().existsSync(), isFalse);
  });

  test('sync(false) with nothing there is a verified off', () {
    expect(item.sync(false).outcome, LinuxAutostartOutcome.disabledVerified);
  });

  test('no HOME means failed, not a throw', () {
    final noHome = MacLoginItem(
      launchAgentsDir: () => null,
      executablePath: () => '/x',
    );
    expect(noHome.enable().failed, isTrue);
    expect(noHome.isEnabled(), isFalse);
    expect(noHome.sync(false).failed, isTrue);
  });

  test('executable path with & is XML-escaped', () {
    expect(launchAgentPlist('/Apps/A&B.app/x'), contains('A&amp;B'));
    expect(launchAgentPlist('/Apps/<x>'), contains('&lt;x&gt;'));
  });
}
