import 'package:brainiac_plus/features/workspace3d/math/vec3.dart';
import 'package:brainiac_plus/features/workspace3d/office/body_spec.dart';
import 'package:brainiac_plus/features/workspace3d/office/workstation_parts.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:flutter_test/flutter_test.dart';

const _margin = 0.02;
const _eps = 1e-9;

/// Ogni sottoinsieme di accessori con 0, 1 o 2 elementi.
List<Set<BodyAccessory>> _accessorySets() {
  const all = BodyAccessory.values;
  return [
    <BodyAccessory>{},
    for (final a in all) {a},
    for (var i = 0; i < all.length; i++)
      for (var j = i + 1; j < all.length; j++) {all[i], all[j]},
  ];
}

Vec3 _min(WorkstationPart p) => p.offset - p.size * 0.5;
Vec3 _max(WorkstationPart p) => p.offset + p.size * 0.5;

/// Quanto le scatole di [a] e [b] si sovrappongono lungo l'asse meno
/// sovrapposto: ≤ 0 vuol dire separate o che si toccano soltanto.
double _overlap(WorkstationPart a, WorkstationPart b) {
  final lo = _min(a), hi = _max(a), lo2 = _min(b), hi2 = _max(b);
  double axis(double l1, double h1, double l2, double h2) =>
      (h1 < h2 ? h1 : h2) - (l1 > l2 ? l1 : l2);
  final ox = axis(lo.x, hi.x, lo2.x, hi2.x);
  final oy = axis(lo.y, hi.y, lo2.y, hi2.y);
  final oz = axis(lo.z, hi.z, lo2.z, hi2.z);
  return [ox, oy, oz].reduce((a, b) => a < b ? a : b);
}

void main() {
  test('l\'ingombro è 1,4 × 1,8 × 1,2', () {
    expect(kWorkstationSize, const Vec3(1.4, 1.8, 1.2));
  });

  test('ogni combinazione: dentro l\'ingombro, nessuna compenetrazione', () {
    final half = kWorkstationSize * 0.5;
    final inner = Vec3(half.x - _margin, half.y - _margin, half.z - _margin);
    var combos = 0;
    for (final archetype in BodyArchetype.values) {
      for (final head in BodyHead.values) {
        for (final accessories in _accessorySets()) {
          for (final stature in const [0.8, 0.9, 1.0]) {
            for (final desk in DeskStyle.values) {
              combos++;
              final body = BodySpec(
                archetype: archetype,
                head: head,
                accessories: accessories,
                stature: stature,
              );
              final where = '$archetype $head $accessories $stature $desk';
              final parts = workstationParts(body, desk);
              expect(parts, isNotEmpty, reason: where);
              for (final p in parts) {
                final lo = _min(p), hi = _max(p);
                expect(
                  p.size.x > 0 && p.size.y > 0 && p.size.z > 0,
                  isTrue,
                  reason: '$where ${p.role} misura ${p.size}',
                );
                expect(p.emissive, inInclusiveRange(0, 1), reason: where);
                final inside =
                    lo.x >= -inner.x - _eps &&
                    lo.y >= -inner.y - _eps &&
                    lo.z >= -inner.z - _eps &&
                    hi.x <= inner.x + _eps &&
                    hi.y <= inner.y + _eps &&
                    hi.z <= inner.z + _eps;
                expect(
                  inside,
                  isTrue,
                  reason: '$where: ${p.role} esce ($lo … $hi)',
                );
              }
              for (var i = 0; i < parts.length; i++) {
                for (var j = i + 1; j < parts.length; j++) {
                  expect(
                    _overlap(parts[i], parts[j]),
                    lessThanOrEqualTo(_eps),
                    reason:
                        '$where: ${parts[i].role} e ${parts[j].role} si '
                        'compenetrano',
                  );
                }
              }
            }
          }
        }
      }
    }
    expect(combos, 4 * 3 * 11 * 3 * 3);
  });

  test('gli accessori e la testa scelti si vedono', () {
    final roles = {
      for (final p in workstationParts(
        const BodySpec(
          head: BodyHead.visor,
          accessories: {BodyAccessory.antenna, BodyAccessory.scarf},
        ),
        DeskStyle.classic,
      ))
        p.role,
    };
    expect(roles, containsAll(['head', 'visor', 'antenna', 'scarf']));
    expect(roles, isNot(contains('neck')));
    expect(roles, isNot(contains('glasses')));
    expect(roles, isNot(contains('headphones')));
  });

  test('i colori vengono dal corpo', () {
    final parts = workstationParts(
      const BodySpec(
        primary: HudToken.violetSoft,
        secondary: HudToken.indigo,
        accent: HudToken.amber,
        accessories: {BodyAccessory.scarf},
      ),
      DeskStyle.console,
    );
    WorkstationPart role(String r) => parts.firstWhere((p) => p.role == r);
    expect(role('torso').token, HudToken.violetSoft);
    expect(role('head').token, HudToken.violetSoft);
    expect(role('scarf').token, HudToken.amber);
  });

  test('la statura cambia l\'altezza della testa, non la scrivania', () {
    double top(double stature, String r) =>
        workstationParts(BodySpec(stature: stature), DeskStyle.classic)
            .where((p) => p.role == r)
            .map((p) => _max(p).y)
            .reduce((a, b) => a > b ? a : b);
    expect(top(0.8, 'head'), lessThan(top(1.0, 'head')));
    expect(top(0.8, 'desk'), top(1.0, 'desk'));
  });

  test('un corpo fuori dai limiti si disegna lo stesso, dentro i limiti', () {
    final parts = workstationParts(
      const BodySpec(
        stature: 3,
        accessories: {
          BodyAccessory.antenna,
          BodyAccessory.glasses,
          BodyAccessory.headphones,
          BodyAccessory.scarf,
        },
      ),
      DeskStyle.floating,
    );
    final half = kWorkstationSize * 0.5;
    for (final p in parts) {
      expect(_max(p).y, lessThanOrEqualTo(half.y - _margin + _eps));
    }
    final accessories = parts
        .map((p) => p.role)
        .where(
          (r) =>
              const {'antenna', 'glasses', 'headphones', 'scarf'}.contains(r),
        )
        .toSet();
    expect(accessories.length, lessThanOrEqualTo(2));
  });

  test('kBodyRoles separa il corpo dall\'arredo', () {
    for (final p in workstationParts(const BodySpec(), DeskStyle.classic)) {
      final furniture = const {
        'desk',
        'deskLeg',
        'monitor',
        'monitorStand',
        'seat',
        'chairBack',
        'chairColumn',
        'chairFoot',
      }.contains(p.role);
      expect(kBodyRoles.contains(p.role), !furniture, reason: p.role);
    }
  });
}
