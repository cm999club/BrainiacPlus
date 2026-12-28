import 'dart:io';

import 'package:brainiac_plus/core/network/internet_status.dart';
import 'package:flutter_test/flutter_test.dart';

/// Three runners in three languages say how the network is
/// (`brainiac/network_state`): nothing but this guard keeps the channel and
/// its words the same as in Dart.
void main() {
  const runners = {
    'linux/runner/network_state.cc': {
      'online',
      'connected',
      'limited',
      'offline',
    },
    // macOS does not say whether the internet answers beyond the router.
    'macos/Runner/NetworkState.swift': {'connected', 'offline'},
    'windows/runner/network_state.cpp': {'online', 'limited', 'offline'},
  };

  String code(String path) =>
      File(path).readAsStringSync().replaceAll(RegExp(r'//[^\n]*'), '');

  for (final MapEntry(key: path, value: states) in runners.entries) {
    test('$path speaks the words Dart reads', () {
      final source = code(path);
      expect(
        source,
        contains('"${InternetStatusNotifier.runnerChannel.name}"'),
      );
      expect(source, contains('"start"'));
      expect(source, contains('"changed"'));
      for (final status in InternetStatus.values) {
        expect(
          source.contains('"${status.name}"'),
          states.contains(status.name),
          reason: status.name,
        );
      }
    });

    test('$path is built and started', () {
      final (build, start) = switch (path.split('/').first) {
        'linux' => (
          'linux/runner/CMakeLists.txt',
          'linux/runner/my_application.cc',
        ),
        'macos' => (
          'macos/Runner.xcodeproj/project.pbxproj',
          'macos/Runner/MainFlutterWindow.swift',
        ),
        _ => (
          'windows/runner/CMakeLists.txt',
          'windows/runner/flutter_window.cpp',
        ),
      };
      expect(File(build).readAsStringSync(), contains(path.split('/').last));
      expect(
        code(start),
        contains(RegExp(r'network_state_new\(|NetworkState\(|<NetworkState>')),
      );
    });
  }

  test('no runner contacts a server of its own', () {
    for (final path in runners.keys) {
      expect(code(path), isNot(contains('http')), reason: path);
    }
  });
}
