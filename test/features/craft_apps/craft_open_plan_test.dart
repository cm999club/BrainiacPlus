import 'package:brainiac_plus/features/craft_apps/craft_open_plan.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('planCraftOpen', () {
    test('un foglio Excel va a GridCraft, consigliata', () {
      final plan = planCraftOpen(['/p/conti.xlsx']);
      expect(plan.best?.app.id, 'gridcraft');
      expect(plan.best?.paths, ['/p/conti.xlsx']);
      expect(plan.mixed, isFalse);
      expect(plan.unmatched, isEmpty);
    });

    test('tipi diversi: un gruppo per app, prima chi ne apre di più', () {
      final plan = planCraftOpen([
        '/p/note.pdf',
        '/p/a.png',
        '/p/b.jpg',
        '/p/conti.csv',
      ]);
      expect(plan.mixed, isTrue);
      expect(plan.best?.app.id, 'photocraft');
      expect(plan.best?.paths, ['/p/a.png', '/p/b.jpg']);
      // A pari numero vale l'ordine del catalogo della suite.
      final rest = [for (final g in plan.groups.skip(1)) g.app.id];
      final order = [for (final a in craftSuite) a.id];
      expect(
        rest,
        [...rest]..sort((x, y) => order.indexOf(x).compareTo(order.indexOf(y))),
      );
      expect(rest.toSet(), {'pdfcraft', 'gridcraft'});
    });

    test('i file che nessuna app apre restano a parte', () {
      final plan = planCraftOpen(['/p/LEGGIMI', '/p/x.zip', '/p/a.svg']);
      expect(plan.unmatched, ['/p/LEGGIMI', '/p/x.zip']);
      expect(plan.groups.single.app.id, 'vectorcraft');
    });

    test('vuoto: nessuna consigliata', () {
      final plan = planCraftOpen(const []);
      expect(plan.isEmpty, isTrue);
      expect(plan.best, isNull);
    });

    test('l\'ordine di selezione resta dentro il gruppo', () {
      final plan = planCraftOpen(['/p/z.png', '/p/a.png']);
      expect(plan.best?.paths, ['/p/z.png', '/p/a.png']);
    });
  });

  test('craftFileCountsByApp conta i file per app', () {
    final photo = craftAppById('photocraft')!;
    final grid = craftAppById('gridcraft')!;
    expect(
      craftFileCountsByApp([
        (path: '/p/a.png', app: photo),
        (path: '/p/b.png', app: photo),
        (path: '/p/c.xlsx', app: grid),
      ]),
      {'photocraft': 2, 'gridcraft': 1},
    );
  });
}
