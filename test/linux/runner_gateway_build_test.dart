import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The Go gateway ships inside the release bundle, in `libexec/`, where
/// `gatewayBinaryPath` (lib/core/gateway/gateway_process.dart) looks for it.
/// The guard reads the CMake file as text: a release without Go must fail the
/// build, never ship an app that silently lacks its gateway.
void main() {
  /// The CMake file without comments.
  String cmake() => File(
    'linux/CMakeLists.txt',
  ).readAsStringSync().replaceAll(RegExp(r'#[^\n]*'), '');

  /// The `add_custom_target(brainiac_gateway ... )` block, comments stripped.
  String gatewayTarget() {
    final source = cmake();
    final start = source.indexOf('add_custom_target(brainiac_gateway');
    expect(start, isNonNegative, reason: 'the gateway target exists');
    final end = source.indexOf('VERBATIM)', start);
    expect(end, greaterThan(start), reason: 'the target block is closed');
    return source.substring(start, end);
  }

  test('the gateway is built offline, reproducibly, into the bundle', () {
    final source = cmake();
    expect(source.contains('find_program(GO_EXECUTABLE go)'), isTrue);
    // One command: env GOTOOLCHAIN=local, then go build with -trimpath and
    // the gateway's package; a comment or another line cannot satisfy it.
    expect(
      RegExp(
        r'-E\s+env\s+GOTOOLCHAIN=local\s+\$\{GO_EXECUTABLE\}\s+build\b'
        r'[^)]*-trimpath[^)]*\./cmd/brainiac-gateway',
      ).hasMatch(gatewayTarget()),
      isTrue,
    );
    expect(
      source.contains('DESTINATION "\${CMAKE_INSTALL_PREFIX}/libexec"'),
      isTrue,
    );
  });

  test('only a Release build without Go is fatal', () {
    final source = cmake();
    expect(
      RegExp(r'FATAL_ERROR').allMatches(source).length,
      1,
      reason: 'one fatal path: Release without Go',
    );
    expect(
      RegExp(
        r'if\(CMAKE_BUILD_TYPE MATCHES "Release"\)\s*message\(FATAL_ERROR',
      ).hasMatch(source),
      isTrue,
    );
    expect(source.contains('message(WARNING'), isTrue);
  });

  test('a stale cached Go cannot stick: the cache entry is dropped first', () {
    final source = cmake();
    final unset = source.indexOf('unset(GO_EXECUTABLE CACHE)');
    final find = source.indexOf('find_program(GO_EXECUTABLE go)');
    expect(unset, isNonNegative);
    expect(unset, lessThan(find), reason: 'unset runs before find_program');
  });

  test('the minimum Go is read from gateway/go.mod, not copied by hand', () {
    final source = cmake();
    expect(source.contains('GATEWAY_MIN_GO "1.27"'), isFalse);
    expect(
      RegExp(
        r'file\(STRINGS\s+"[^"]*gateway/go\.mod"\s+\w+\s+REGEX\s+"\^go ',
      ).hasMatch(source),
      isTrue,
      reason: 'the floor is the go line of gateway/go.mod',
    );
    // The path CMake reads exists, relative to linux/.
    expect(File('gateway/go.mod').existsSync(), isTrue);
    expect(
      RegExp(
        r'^go [0-9]+\.[0-9]+',
        multiLine: true,
      ).hasMatch(File('gateway/go.mod').readAsStringSync()),
      isTrue,
    );
    // Not found: the gateway is skipped with a reason, never compared to "".
    expect(source.contains('go.mod'), isTrue);
  });

  test('a Go older than go.mod skips the gateway, visibly', () {
    final source = cmake();
    expect(source.contains('env GOVERSION'), isTrue);
    expect(
      RegExp(r'VERSION_LESS\s+"\$\{GATEWAY_MIN_GO\}"').hasMatch(source),
      isTrue,
      reason: 'the version is compared with GATEWAY_MIN_GO, not a literal',
    );
    expect(RegExp(r'VERSION_LESS\s+"1\.\d+"').hasMatch(source), isFalse);
    expect(source.contains(r'è più vecchio della ${GATEWAY_MIN_GO}'), isTrue);
    // The skip reason is raised through the same Release-only fatal path.
    expect(RegExp(r'FATAL_ERROR').allMatches(source).length, 1);
    // Flutter shows only lines with "error:" or "warning:": the Debug skip
    // prints its reason on such a line.
    expect(
      RegExp(
        r'message\(WARNING\s+"warning: [^"]*\$\{GATEWAY_SKIP_REASON\}',
      ).hasMatch(source),
      isTrue,
    );
  });

  test('a skipped gateway echoes its reason from the build step', () {
    // Flutter filters only the build step's output, not the configure step's.
    final source = cmake();
    expect(
      RegExp(
        r'add_custom_target\(gateway_skipped_notice ALL\s+'
        r'COMMAND \$\{CMAKE_COMMAND\} -E echo "warning: \$\{GATEWAY_SKIP_REASON\}"',
      ).hasMatch(source),
      isTrue,
    );
  });

  test('a failing go build prints a line with error: for Flutter', () {
    final target = gatewayTarget();
    expect(target.contains('error: go build failed'), isTrue);
    expect(target.contains('GOTOOLCHAIN=local'), isTrue);
  });
}
