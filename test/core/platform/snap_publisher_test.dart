import 'package:brainiac_plus/core/platform/package_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('snap list publisher: stars dropped, said in Italian', () {
    expect(snapPublisherLine('canonical**'), 'Pubblicato da canonical');
    expect(snapPublisherLine('snapcrafters*'), 'Pubblicato da snapcrafters');
    expect(
      snapPublisherLine('blenderfoundation✓'),
      'Pubblicato da blenderfoundation',
    );
    expect(snapPublisherLine('-'), isNull);
    expect(snapPublisherLine(''), isNull);
  });
}
