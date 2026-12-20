import 'package:brainiac_plus/core/model_catalog/port_exposure.dart';
import 'package:flutter_test/flutter_test.dart';

const _tcpHeader =
    '  sl  local_address rem_address   st tx_queue rx_queue tr tm->when '
    'retrnsmt   uid  timeout inode';
const _tcp6Header =
    '  sl  local_address                         remote_address                '
    '        st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode';

/// One socket of `/proc/net/tcp` (or tcp6) at [local] in state [st].
String _line(String local, String st, {bool six = false}) {
  final remote = six ? '${'0' * 32}:0000' : '00000000:0000';
  return '   0: $local $remote $st 00000000:00000000 00:00000000 '
      '00000000     0        0 4242 1 0000000000000000 100 0 0 10 0';
}

String _tcp(List<String> lines) => [_tcpHeader, ...lines].join('\n');
String _tcp6(List<String> lines) => [_tcp6Header, ...lines].join('\n');

void main() {
  test('0.0.0.0:8188 listening is everywhere', () {
    expect(
      listensEverywhere(_tcp([_line('00000000:1FFC', '0A')]), _tcp6([]), 8188),
      isTrue,
    );
  });

  test('127.0.0.1:8188 is the loopback only', () {
    expect(
      listensEverywhere(_tcp([_line('0100007F:1FFC', '0A')]), _tcp6([]), 8188),
      isFalse,
    );
  });

  test('[::]:8188 listening is everywhere', () {
    expect(
      listensEverywhere(
        _tcp([]),
        _tcp6([_line('${'0' * 32}:1FFC', '0A', six: true)]),
        8188,
      ),
      isTrue,
    );
  });

  test('[::1]:8188 is the loopback only', () {
    expect(
      listensEverywhere(
        _tcp([]),
        _tcp6([
          _line('00000000000000000000000001000000:1FFC', '0A', six: true),
        ]),
        8188,
      ),
      isFalse,
    );
  });

  test('another port is not this one', () {
    expect(
      listensEverywhere(_tcp([_line('00000000:1FFD', '0A')]), _tcp6([]), 8188),
      isFalse,
    );
    expect(
      listensEverywhere(_tcp([_line('00000000:1FFC', '0A')]), _tcp6([]), 8189),
      isFalse,
    );
  });

  test('only a listening socket counts', () {
    // 01 is ESTABLISHED: a connection, not a server.
    expect(
      listensEverywhere(_tcp([_line('00000000:1FFC', '01')]), _tcp6([]), 8188),
      isFalse,
    );
  });

  test('empty or broken files say no', () {
    expect(listensEverywhere('', '', 8188), isFalse);
    expect(listensEverywhere('garbage\n1 2', 'x', 8188), isFalse);
  });

  group('composePublishesEverywhere', () {
    String compose(String mapping) =>
        'services:\n  comfyui:\n    ports:\n      $mapping\n';

    test('a bare mapping publishes on every interface', () {
      for (final mapping in [
        '- "8188:8188"',
        '- 8188:8188',
        "- '8188:8188/tcp'",
        '- "0.0.0.0:8188:8188"',
        '- "[::]:8188:8188"',
      ]) {
        expect(
          composePublishesEverywhere(compose(mapping), 8188),
          isTrue,
          reason: mapping,
        );
      }
    });

    test('the loopback, another port, or a comment do not', () {
      for (final mapping in [
        // This machine's comfy.yml since ~/ai b264ac1.
        '- "127.0.0.1:8188:8188"',
        '- "[::1]:8188:8188"',
        '- "9000:8188"',
        '# - "8188:8188"',
        '- "8188"',
      ]) {
        expect(
          composePublishesEverywhere(compose(mapping), 8188),
          isFalse,
          reason: mapping,
        );
      }
      expect(
        composePublishesEverywhere(compose('- "9000:8188"'), 9000),
        isTrue,
      );
    });
  });
}
