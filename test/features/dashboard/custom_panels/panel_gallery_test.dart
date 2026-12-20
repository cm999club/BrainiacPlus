import 'package:brainiac_plus/features/dashboard/custom_panels/panel_gallery.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _entries = [
  PanelGalleryEntry(
    id: 'notes',
    icon: Icons.sticky_note_2_outlined,
    label: 'Appunti',
    hint: 'Una nota tua',
    color: Colors.amber,
    section: 'Le tue',
    size: Size(420, 360),
  ),
  PanelGalleryEntry(
    id: 'git',
    icon: Icons.commit,
    label: 'Git',
    hint: 'Modifiche e commit',
    color: Colors.teal,
    section: 'Progetto',
    size: Size(420, 420),
    open: true,
  ),
  PanelGalleryEntry(
    id: 'emulator',
    icon: Icons.smartphone,
    label: 'Emulatore Android',
    hint: 'Uno schermo virtuale',
    color: Colors.blue,
    section: 'Progetto',
    size: Size(400, 600),
    livePreview: false,
  ),
];

void main() {
  /// The gallery opened from a button, on a window of [size]; what it
  /// answered lands in [answer].
  Future<List<String?>> openGallery(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final answers = <String?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => answers.add(
                await showPanelGallery(
                  context,
                  entries: _entries,
                  preview: (id) => Text('vivo:$id'),
                ),
              ),
              child: const Text('apri'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('apri'));
    await tester.pumpAndSettle();
    return answers;
  }

  Finder card(String id) => find.byKey(ValueKey('gallery.entry.$id'));

  testWidgets('cards by section, the create card first; a tap shows the '
      'real panel scaled down, a second one adds it', (tester) async {
    final answers = await openGallery(tester, const Size(1400, 900));
    expect(find.byKey(const ValueKey('gallery.create')), findsOneWidget);
    expect(find.text('LE TUE'), findsOneWidget);
    expect(find.text('PROGETTO'), findsOneWidget);
    for (final id in ['notes', 'git', 'emulator']) {
      expect(card(id), findsOneWidget, reason: id);
    }
    // Already on the page: the dot says so.
    expect(
      find.descendant(
        of: card('git'),
        matching: find.byKey(const ValueKey('gallery.open')),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('gallery.open')), findsOneWidget);

    await tester.tap(card('notes'));
    await tester.pump();
    expect(answers, isEmpty);
    final preview = find.byKey(const ValueKey('gallery.preview.notes'));
    expect(preview, findsOneWidget);
    expect(
      find.descendant(of: preview, matching: find.text('vivo:notes')),
      findsOneWidget,
    );
    // Drawn at the size it opens at, then fitted into the frame.
    expect(
      tester.getSize(
        find.descendant(of: preview, matching: find.byType(SizedBox)).first,
      ),
      const Size(420, 360),
    );

    await tester.tap(card('notes'));
    await tester.pumpAndSettle();
    expect(answers, ['notes']);
  });

  testWidgets('a panel that probes the machine shows its icon, not itself; '
      '«Aggiungi alla pagina» answers it', (tester) async {
    final answers = await openGallery(tester, const Size(1400, 900));
    await tester.tap(card('emulator'));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('gallery.preview.emulator')),
      findsNothing,
    );
    expect(find.text('vivo:emulator'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('gallery.add')));
    await tester.pumpAndSettle();
    expect(answers, ['emulator']);
  });

  testWidgets('the search keeps what matches, and says when nothing does', (
    tester,
  ) async {
    await openGallery(tester, const Size(1400, 900));
    await tester.enterText(
      find.byKey(const ValueKey('gallery.search')),
      'emul',
    );
    await tester.pump();
    expect(card('emulator'), findsOneWidget);
    expect(card('git'), findsNothing);
    expect(find.byKey(const ValueKey('gallery.create')), findsNothing);

    await tester.enterText(find.byKey(const ValueKey('gallery.search')), 'zzz');
    await tester.pump();
    expect(find.textContaining('zzz'), findsWidgets);
    expect(card('emulator'), findsNothing);
  });

  testWidgets('«Crea un pannello…» answers the create id; close answers '
      'nothing', (tester) async {
    var answers = await openGallery(tester, const Size(1400, 900));
    await tester.tap(find.byKey(const ValueKey('gallery.create')));
    await tester.pumpAndSettle();
    expect(answers, [kGalleryCreatePanel]);

    answers = await openGallery(tester, const Size(1400, 900));
    await tester.tap(find.byKey(const ValueKey('gallery.close')));
    await tester.pumpAndSettle();
    expect(answers, [null]);
  });

  testWidgets('on a narrow window there is no preview: a tap adds', (
    tester,
  ) async {
    final answers = await openGallery(tester, const Size(700, 800));
    expect(find.byKey(const ValueKey('gallery.add')), findsNothing);
    await tester.tap(card('git'));
    await tester.pumpAndSettle();
    expect(answers, ['git']);
  });
}
