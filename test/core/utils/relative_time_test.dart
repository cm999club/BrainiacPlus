import 'package:brainiac_plus/core/utils/relative_time.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 9, 29, 12);

  test('formatRelativeTime speaks short Italian', () {
    String at(Duration ago) => formatRelativeTime(now.subtract(ago), now: now);
    expect(at(const Duration(seconds: 20)), 'ora');
    expect(at(const Duration(minutes: 5)), '5 min fa');
    expect(at(const Duration(hours: 3)), '3 h fa');
    expect(at(const Duration(days: 2)), '2 g fa');
    expect(at(const Duration(days: 10)), '19/9/2026');
    // A clock skew into the future is «ora», never «-3 min fa».
    expect(
      formatRelativeTime(now.add(const Duration(minutes: 3)), now: now),
      'ora',
    );
  });
}
