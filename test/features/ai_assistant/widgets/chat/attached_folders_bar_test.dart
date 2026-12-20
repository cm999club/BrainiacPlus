import 'dart:io';

import 'package:brainiac_plus/core/services/bookkeeping_io.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/chat_sessions_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/attached_folders_bar.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../../support/find_tooltip.dart';

void main() {
  late Directory tmp;
  late String home;
  late String folder;
  late String? Function() savedHome;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('attached_bar');
    home = p.join(tmp.resolveSymbolicLinksSync(), 'home');
    folder = p.join(home, 'progetti', 'sito');
    Directory(folder).createSync(recursive: true);
    Directory(p.join(home, '.ssh')).createSync();
    savedHome = appHomeDir;
    appHomeDir = () => home;
  });

  tearDown(() {
    appHomeDir = savedHome;
    tmp.deleteSync(recursive: true);
  });

  testWidgets('a folder attached shows as @name, ✕ takes it away; a '
      'credentials folder is refused and says why', (t) async {
    late WidgetRef ref;
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          chatSessionsDirProvider.overrideWithValue(
            () async => Directory(p.join(tmp.path, 'data'))..createSync(),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, r, _) {
                ref = r;
                return const AttachedFoldersBar();
              },
            ),
          ),
        ),
      ),
    );
    expect(find.text('Allegate:'), findsNothing);

    final ctx = t.element(find.byType(AttachedFoldersBar));
    await t.runAsync(() => attachFolderToChat(ctx, ref, folder));
    await t.pump();
    expect(find.text('Allegate:'), findsOneWidget);
    expect(find.text('@sito'), findsOneWidget);

    // La matita: accendere chiede conferma, spegnere no.
    await t.tap(findTooltip("Lascia scrivere l'agente qui"));
    await t.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('chat.attachedFolder.write')),
      findsOneWidget,
    );
    await t.tap(find.byKey(const ValueKey('chat.attachedFolder.write.go')));
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pumpAndSettle();
    expect(ref.read(activeChatAttachedRootsProvider).single.writable, isTrue);
    expect(findTooltip('Torna in sola lettura'), findsOneWidget);
    await t.tap(findTooltip('Torna in sola lettura'));
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pump();
    expect(ref.read(activeChatAttachedRootsProvider).single.writable, isFalse);

    await t.runAsync(() => attachFolderToChat(ctx, ref, p.join(home, '.ssh')));
    await t.pump();
    expect(find.textContaining('Non allegata'), findsOneWidget);

    await t.tap(findTooltip('Togli dalla chat'));
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pump();
    expect(find.text('@sito'), findsNothing);
  });
}
