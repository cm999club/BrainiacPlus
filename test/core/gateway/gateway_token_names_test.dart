import 'package:brainiac_plus/core/gateway/gateway_client.dart';
import 'package:brainiac_plus/core/gateway/gateway_token_file.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the one list of bridge token files is what the client writes', () {
    const home = '/h';
    expect(gatewayBridgeTokenPaths(home), [
      gatewayClaudeDesktopTokenPath(home),
      gatewayDesktopTokenPath(home),
      gatewayClaudeCodeTokenPath(home),
    ]);
  });
}
