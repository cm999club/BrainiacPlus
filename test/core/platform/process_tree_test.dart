import 'package:brainiac_plus/core/platform/process_tree.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Git Bash: the family by parent and by group, nobody else', () {
    // 700 gave its place to npm's script (still 700, a new Windows pid),
    // which started node; 720 lost its parent but kept the group.
    const out =
        '700 1 700 9100\n'
        '710 700 700 9200\n'
        '711 710 711 9300\n'
        '720 1 700 9400\n'
        '730 700 700 0\n'
        '800 1 800 5000\n'
        'bash: /proc/9: gone\n';
    expect(gitBashFamily(700, out), {9100, 9200, 9300, 9400});
    expect(gitBashFamily(999, out), isEmpty);
  });
}
