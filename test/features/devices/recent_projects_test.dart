import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:brainiac_plus/features/devices/providers/device_link_providers.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'l\'elenco per lo stato si rilegge al più ogni ttl, non a ogni chiamata',
    () async {
      var scans = 0;
      final recent = memoRecentProjects(() async {
        scans++;
        return [
          WorkspaceProject(
            name: 'rete7',
            path: '/work/rete7',
            hasLib: true,
            kind: ProjectKind.flutter,
          ),
        ];
      }, ttl: const Duration(hours: 1));
      await recent();
      await recent();
      await recent();
      expect(scans, 1);
    },
  );
}
