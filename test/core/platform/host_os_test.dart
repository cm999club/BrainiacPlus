import 'package:brainiac_plus/core/platform/host_os.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('maps Platform.operatingSystem values', () {
    expect(hostOsFrom('linux'), HostOs.linux);
    expect(hostOsFrom('macos'), HostOs.macos);
    expect(hostOsFrom('android'), HostOs.android);
    expect(hostOsFrom('windows'), HostOs.windows);
    expect(hostOsFrom('fuchsia'), HostOs.other);
  });
}
