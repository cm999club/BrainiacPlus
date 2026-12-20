// Under the question, the chat says which images no model read (spec
// 2026-11-20-images-settings, phase 3): one amber chip per image, in the
// words of its reason; an image with no preview (HEIC, TIFF…) is named.
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/ai_assistant/models/unread_image.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/message_bubble.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _pump(WidgetTester t, AiMessage message) async {
  await t.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(child: MessageBubble(message: message)),
      ),
    ),
  );
  await t.pump();
}

AiMessage _asked({Map<String, UnreadImageReason>? unread}) => AiMessage(
  id: '1',
  role: 'user',
  content: 'cosa vedi?',
  timestamp: DateTime(2026, 11, 20, 18),
  filesPaths: const ['/a/x.png', '/a/y.heic'],
  unreadImages: unread,
);

void main() {
  testWidgets('each unread image says why, in its words', (t) async {
    await _pump(
      t,
      _asked(
        unread: const {
          '/a/x.png': UnreadImageReason.noReader,
          '/a/y.heic': UnreadImageReason.format,
        },
      ),
    );
    // The PNG has its preview above: the chip says only why.
    expect(find.text('Immagine non letta: nessun lettore'), findsOneWidget);
    // The HEIC has none: the chip names it.
    expect(
      find.text('y.heic · Immagine non letta: formato HEIC'),
      findsOneWidget,
    );
    expect(find.byIcon(AppIcons.warning), findsNWidgets(2));
    // A screen reader hears the chip as it reads.
    expect(
      find.bySemanticsLabel('y.heic · Immagine non letta: formato HEIC'),
      findsOneWidget,
    );
  });

  testWidgets('with several photos, each unread one is named', (t) async {
    // Three previews look alike: «troppo grande» alone would not say
    // which one stayed home, and the previews carry no label for Orca.
    await _pump(
      t,
      AiMessage(
        id: '2',
        role: 'user',
        content: 'confronta',
        timestamp: DateTime(2026, 11, 20, 18),
        filesPaths: const ['/a/uno.jpg', '/a/due.jpg', '/a/tre.jpg'],
        unreadImages: const {'/a/due.jpg': UnreadImageReason.tooLarge},
      ),
    );
    expect(
      find.text('due.jpg · Immagine non letta: troppo grande'),
      findsOneWidget,
    );
    expect(find.text('Immagine non letta: troppo grande'), findsNothing);
  });

  testWidgets('the chip reads in the amber of a warning', (t) async {
    await _pump(
      t,
      _asked(unread: const {'/a/x.png': UnreadImageReason.readerTextOnly}),
    );
    final label = t.widget<Text>(
      find.text('Immagine non letta: il lettore legge solo testo'),
    );
    expect(label.style?.fontSize, 11);
    expect(label.style?.color, Color.lerp(HudTheme.amber, Colors.white, 0.5));
    final icon = t.widget<Icon>(find.byIcon(AppIcons.warning));
    expect(icon.size, 13);
    expect(icon.color, HudTheme.amber);
  });

  testWidgets('every image read: no chip', (t) async {
    await _pump(t, _asked());
    expect(find.textContaining('Immagine non letta'), findsNothing);
    expect(find.byIcon(AppIcons.warning), findsNothing);
  });
}
