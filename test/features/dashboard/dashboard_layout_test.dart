import 'dart:convert';

import 'package:brainiac_plus/features/dashboard/controllers/dashboard_customization_controller.dart';
import 'package:brainiac_plus/features/dashboard/models/dashboard_layout.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('DashboardLayout', () {
    test('default shows every section in enum order', () {
      const layout = DashboardLayout();
      expect(layout.visible, DashboardSection.values);
      expect(layout.isDefault, isTrue);
    });

    test('toggle hides and shows, but never the Core', () {
      final hidden = const DashboardLayout().toggle(DashboardSection.recap);
      expect(hidden.visible, isNot(contains(DashboardSection.recap)));
      expect(hidden.toggle(DashboardSection.recap).isDefault, isTrue);
      expect(
        const DashboardLayout().toggle(DashboardSection.core).visible,
        contains(DashboardSection.core),
      );
    });

    test('move places the section at its final index', () {
      final moved = const DashboardLayout().move(
        DashboardSection.values.indexOf(DashboardSection.projects),
        0,
      );
      expect(moved.order.first, DashboardSection.projects);
      expect(moved.order.length, DashboardSection.values.length);
      final back = const DashboardLayout().move(0, 99);
      expect(back.order.last, DashboardSection.ribbon);
    });

    test('fromJson drops unknown ids (also the removed «socials»), appends '
        'missing sections, refuses to hide the Core', () {
      final layout = DashboardLayout.fromJson({
        'order': ['projects', 'socials', 'nope', 'projects', 'core'],
        'hidden': ['core', 'recap', 'socials', 42],
      });
      expect(layout.order.take(2), [
        DashboardSection.projects,
        DashboardSection.core,
      ]);
      expect(layout.order.toSet(), DashboardSection.values.toSet());
      expect(layout.hidden, {DashboardSection.recap});
    });

    test('json round-trip', () {
      final layout = const DashboardLayout()
          .move(3, 0)
          .toggle(DashboardSection.projects);
      expect(DashboardLayout.fromJson(layout.toJson()), layout);
    });
  });

  group('DashboardLayoutController', () {
    test('loads the saved layout and persists changes', () async {
      SharedPreferences.setMockInitialValues({
        DashboardLayoutController.storageKey: jsonEncode({
          'order': ['projects'],
          'hidden': ['recap'],
        }),
      });
      final container = ProviderContainer();
      addTearDown(container.dispose);
      container.read(dashboardLayoutProvider);
      await Future<void>.delayed(Duration.zero);
      final loaded = container.read(dashboardLayoutProvider);
      expect(loaded.order.first, DashboardSection.projects);
      expect(loaded.isHidden(DashboardSection.recap), isTrue);

      await container
          .read(dashboardLayoutProvider.notifier)
          .toggle(DashboardSection.recap);
      final prefs = await SharedPreferences.getInstance();
      final saved = jsonDecode(
        prefs.getString(DashboardLayoutController.storageKey)!,
      );
      expect(saved['hidden'], isEmpty);
    });

    test('corrupt storage falls back to the default', () async {
      SharedPreferences.setMockInitialValues({
        DashboardLayoutController.storageKey: '{not json',
      });
      final container = ProviderContainer();
      addTearDown(container.dispose);
      container.read(dashboardLayoutProvider);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(dashboardLayoutProvider).isDefault, isTrue);
    });
  });
}
