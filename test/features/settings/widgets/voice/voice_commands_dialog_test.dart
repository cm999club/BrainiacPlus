import 'dart:ui' as ui;

import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/theme/colors.dart';
import 'package:brainiac_plus/core/theme/contrast.dart';
import 'package:brainiac_plus/core/widgets/dialogs/room_dialog.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_text.dart';
import 'package:brainiac_plus/features/settings/widgets/voice/voice_commands_dialog.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../../support/find_tooltip.dart';

// «Come si parla al Core» (Impostazioni → Voce, COMANDI): le scorciatoie
// che la scheda Voce mostrava in linea, in un dialogo della stanza. Le prove
// che stavano in voice_tab_test.dart («le scorciatoie sono documentate
// qui», lo stile delle righe d'aiuto) e in
// settings_light_theme_contrast_test.dart («the keys … read») sono venute
// qui, dove le scorciatoie stanno ora.

const _panel = ValueKey('workspace3d.panel');
const _dialog = ValueKey('settings.voice.commands.dialog');
const _dismiss = ValueKey('settings.voice.commands.dismiss');
const _close = ValueKey('settings.voice.commands.close');
const _open = ValueKey('open');

/// Le scorciatoie di oggi, come le scriveva la scheda Voce, senza emoji; il
/// tasto della voce dice che ascolta in ogni sezione (voce ovunque, P5).
const _today = [
  (
    'Ctrl+M',
    'Avvia e ferma l\'ascolto da ogni sezione dell\'app: quello che dici '
        'risponde a una domanda in attesa, diventa un comando della '
        'schermata o va nella chat.',
  ),
  ('Esc', 'Annulla la registrazione in corso senza trascriverla.'),
  ('Tieni premuto', 'Scegli al volo la sorgente, senza passare da qui.'),
  (
    '«Brainiac …»',
    'Ti risponde a voce senza toccare niente, se l\'orecchio è aperto.',
  ),
  ('sul messaggio', 'Rilegge quella singola risposta.'),
];

/// Una pagina con «Apri», che apre il dialogo. [dark] null: il tema di
/// MaterialApp; altrimenti i temi veri dell'app, scuro o chiaro.
Future<void> _host(
  WidgetTester tester, {
  Size size = const Size(1280, 800),
  double textScale = 1,
  bool? dark,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: dark == null ? null : AppTheme.lightTheme,
      darkTheme: dark == null ? null : AppTheme.darkTheme,
      themeMode: dark == null
          ? ThemeMode.system
          : (dark ? ThemeMode.dark : ThemeMode.light),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: TextButton(
              key: _open,
              onPressed: () => showVoiceCommandsDialog(context),
              child: const Text('Apri'),
            ),
          ),
        ),
      ),
    ),
  );
}

Future<void> _openDialog(WidgetTester tester) async {
  await tester.tap(find.byKey(_open));
  await tester.pumpAndSettle();
}

/// Il dialogo com'è dipinto: il colore del pixel in un punto della finestra.
Future<Color Function(Offset)> _painted(WidgetTester tester) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find
        .ancestor(
          of: find.byKey(_panel),
          matching: find.byType(RepaintBoundary),
        )
        .first,
  );
  final origin = boundary.localToGlobal(Offset.zero);
  late ByteData bytes;
  late int width;
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    width = image.width;
    bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    image.dispose();
  });
  return (p) {
    final at = p - origin;
    final i = (at.dy.floor() * width + at.dx.floor()) * 4;
    return Color.fromARGB(
      bytes.getUint8(i + 3),
      bytes.getUint8(i),
      bytes.getUint8(i + 1),
      bytes.getUint8(i + 2),
    );
  };
}

/// [a] è [b], a meno degli arrotondamenti di un disegno.
bool _near(Color a, Color b) =>
    (a.r - b.r).abs() <= 6 / 255 &&
    (a.g - b.g).abs() <= 6 / 255 &&
    (a.b - b.b).abs() <= 6 / 255;

/// Il colore con cui [text] è disegnato, dopo ogni stile ereditato.
Color _inkOf(WidgetTester tester, Finder text) =>
    tester.renderObject<RenderParagraph>(text).text.style!.color!;

/// Vero se il fuoco è su [key] o dentro di lui.
bool _focusIn(Key key) {
  final ctx = FocusManager.instance.primaryFocus?.context;
  if (ctx == null) return false;
  if (ctx.widget.key == key) return true;
  var found = false;
  ctx.visitAncestorElements((e) {
    if (e.widget.key == key) found = true;
    return !found;
  });
  return found;
}

void main() {
  testWidgets('ogni scorciatoia di oggi, nell\'ordine, con la sua frase', (
    tester,
  ) async {
    await _host(tester);
    await _openDialog(tester);

    expect(find.byKey(_dialog), findsOneWidget);
    final dialog = tester.widget<RoomDialog>(find.byKey(_dialog));
    expect(dialog.title, 'Come si parla al Core');
    expect(dialog.title, VoiceCommandsDialog.title);
    expect(dialog.icon, AppIcons.keyboard);

    double top(Finder f) => tester.getTopLeft(f).dy;
    for (final (i, (keys, what)) in _today.indexed) {
      expect(find.text(keys), findsOneWidget, reason: keys);
      expect(find.text(what), findsOneWidget, reason: what);
      // Il gesto e la sua frase sulla stessa riga, a sinistra il gesto.
      expect(top(find.text(keys)), top(find.text(what)), reason: keys);
      expect(
        tester.getTopLeft(find.text(keys)).dx,
        lessThan(tester.getTopLeft(find.text(what)).dx),
        reason: keys,
      );
      if (i > 0) {
        expect(
          top(find.text(keys)),
          greaterThan(top(find.text(_today[i - 1].$1))),
          reason: '$keys dopo ${_today[i - 1].$1}',
        );
      }
    }
    expect(
      voiceShortcuts().map((s) => (s.keys, s.what)).toList(),
      _today,
      reason: 'le scorciatoie del dialogo sono quelle della scheda',
    );
  });

  // Erano «Tieni premuto 🎤» e «🔊 sul messaggio»: le emoji hanno un loro
  // disegno per sistema, e accanto alle icone Lucide sembravano di un'altra
  // app. Ora il segno è l'icona del pulsante che il gesto tocca.
  testWidgets('nessuna emoji: al loro posto le icone dei pulsanti', (
    tester,
  ) async {
    await _host(tester);
    await _openDialog(tester);

    final emoji = RegExp(
      r'[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}\u{FE0F}]',
      unicode: true,
    );
    final texts = tester.widgetList<Text>(
      find.descendant(of: find.byKey(_dialog), matching: find.byType(Text)),
    );
    expect(texts, isNotEmpty);
    for (final text in texts) {
      final words = text.data ?? text.textSpan?.toPlainText() ?? '';
      expect(emoji.hasMatch(words), isFalse, reason: words);
    }

    IconData? iconOf(String keys) => tester
        .widget<Icon>(
          find.descendant(
            of: find
                .ancestor(of: find.text(keys), matching: find.byType(Row))
                .first,
            matching: find.byType(Icon),
          ),
        )
        .icon;
    expect(iconOf('Ctrl+M'), AppIcons.keyboard);
    expect(iconOf('Esc'), AppIcons.keyboard);
    expect(iconOf('Tieni premuto'), AppIcons.mic);
    expect(iconOf('«Brainiac …»'), AppIcons.ear);
    expect(iconOf('sul messaggio'), AppIcons.speaker);
  });

  // Per Orca ogni scorciatoia è una riga: il gesto, poi cosa fa. Dove il
  // gesto è un'icona («Tieni premuto» il microfono) la parola la dice lei.
  testWidgets('per Orca ogni riga è una frase: il gesto, poi cosa fa', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _host(tester);
    await _openDialog(tester);

    String spoken(String keys) =>
        tester.getSemantics(find.text(keys)).getSemanticsData().label;
    expect(spoken('Ctrl+M'), 'Ctrl+M: ${_today.first.$2}');
    expect(
      spoken('Tieni premuto'),
      'Tieni premuto il microfono: Scegli al volo la sorgente, senza passare '
      'da qui.',
    );
    expect(
      spoken('sul messaggio'),
      'L\'altoparlante sul messaggio: Rilegge quella singola risposta.',
    );
    semantics.dispose();
  });

  // Le scorciatoie non prendono il fuoco, e su Linux Orca legge solo il nodo
  // a fuoco e gli annunci: il Tab va fra ✕ e «Chiudi», e il dialogo diceva
  // soltanto «Come si parla al Core. Esc chiude.». Ora l'apertura dice il
  // nome, che Esc chiude e ogni scorciatoia, il gesto e cosa fa: una volta.
  testWidgets('all\'apertura Orca sente il nome, Esc e ogni scorciatoia, una '
      'volta sola', (tester) async {
    final semantics = tester.ensureSemantics();
    await _host(tester);
    await _openDialog(tester);

    final words = voiceCommandsOpenWords();
    expect(tester.takeAnnouncements(), [isAccessibilityAnnouncement(words)]);
    expect(words, startsWith('Come si parla al Core. Esc chiude. '));
    for (final shortcut in voiceShortcuts()) {
      expect(words, contains(shortcut.spoken), reason: shortcut.keys);
    }
    expect(
      words,
      contains(
        'Tieni premuto il microfono: Scegli al volo la sorgente, senza '
        'passare da qui.',
      ),
    );
    semantics.dispose();
  });

  // voice_key.dart ascolta Ctrl+M, e sul Mac ⌘M: il dialogo nomina il
  // tasto che quel gestore legge sulla piattaforma.
  for (final (platform, key, other) in [
    (TargetPlatform.linux, 'Ctrl+M', '⌘M'),
    (TargetPlatform.windows, 'Ctrl+M', '⌘M'),
    (TargetPlatform.macOS, '⌘M', 'Ctrl+M'),
  ]) {
    testWidgets('${platform.name}: il tasto è «$key»', (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      try {
        expect(voiceKeyLabel(), key);
        await _host(tester);
        await _openDialog(tester);

        expect(find.text(key), findsOneWidget);
        expect(find.text(other), findsNothing);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  group('si chiude come ogni dialogo della stanza', () {
    // Da tastiera: Invio sul pulsante apre, il fuoco va su «Chiudi»; Esc
    // chiude e il fuoco torna a chi l'ha aperto, non in cima alla pagina.
    testWidgets('Esc chiude, e il fuoco torna a chi l\'ha aperto', (
      tester,
    ) async {
      await _host(tester);
      final opener = Focus.of(tester.element(find.text('Apri')));
      opener.requestFocus();
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byKey(_dialog), findsOneWidget);
      expect(_focusIn(_dismiss), isTrue, reason: 'il fuoco su «Chiudi»');

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(_dialog), findsNothing);
      expect(FocusManager.instance.primaryFocus, opener);
    });

    testWidgets('«Chiudi» da tastiera chiude, e il fuoco torna', (
      tester,
    ) async {
      await _host(tester);
      final opener = Focus.of(tester.element(find.text('Apri')));
      opener.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      // Il fuoco è già su «Chiudi»: Invio lo preme.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byKey(_dialog), findsNothing);
      expect(FocusManager.instance.primaryFocus, opener);
    });

    for (final (what, key) in [('«Chiudi»', _dismiss), ('✕', _close)]) {
      testWidgets('$what chiude', (tester) async {
        await _host(tester);
        await _openDialog(tester);

        await tester.tap(find.byKey(key));
        await tester.pumpAndSettle();
        expect(find.byKey(_dialog), findsNothing);
      });
    }

    testWidgets('il clic fuori chiude', (tester) async {
      await _host(tester);
      await _openDialog(tester);

      await tester.tapAt(const Offset(8, 8));
      await tester.pumpAndSettle();
      expect(find.byKey(_dialog), findsNothing);
    });

    testWidgets('la ✕ dice che anche Esc chiude', (tester) async {
      await _host(tester);
      await _openDialog(tester);

      expect(findTooltip('Chiudi (Esc)'), findsOneWidget);
    });
  });

  // La finestra più piccola dell'app (800×600, kMinWindowWidth/Height) con
  // il testo ingrandito al 130 %: il dialogo resta nella finestra, testata
  // e pulsanti in vista, e ogni scorciatoia si raggiunge scorrendo.
  testWidgets('a 800×600 col testo al 130 % ci sta', (tester) async {
    await _host(tester, size: const Size(800, 600), textScale: 1.3);
    await _openDialog(tester);

    expect(tester.takeException(), isNull);
    final panel = tester.getRect(find.byKey(_panel));
    expect(panel.left, greaterThanOrEqualTo(0));
    expect(panel.top, greaterThanOrEqualTo(0));
    expect(panel.right, lessThanOrEqualTo(800));
    expect(panel.bottom, lessThanOrEqualTo(600));

    bool inside(Rect r) =>
        r.left >= panel.left &&
        r.top >= panel.top &&
        r.right <= panel.right &&
        r.bottom <= panel.bottom;
    for (final key in [_close, _dismiss]) {
      expect(inside(tester.getRect(find.byKey(key))), isTrue, reason: '$key');
    }
    expect(inside(tester.getRect(find.text('Come si parla al Core'))), isTrue);

    final body = find
        .descendant(of: find.byKey(_panel), matching: find.byType(Scrollable))
        .first;
    for (final (keys, what) in _today) {
      await tester.scrollUntilVisible(find.text(what), 40, scrollable: body);
      await tester.pumpAndSettle();
      for (final text in [find.text(keys), find.text(what)]) {
        expect(inside(tester.getRect(text)), isTrue, reason: '$text');
      }
    }
    expect(tester.takeException(), isNull);
  });

  // Il dialogo sta sul pannello dei dialoghi, lo stesso nei due temi: un
  // testo senza colore suo prenderebbe quello del tema, nel chiaro il
  // grigio scuro delle pagine bianche. Misurato sul pixel accanto a ogni
  // testo, com'è dipinto.
  for (final dark in [false, true]) {
    testWidgets('si legge nel tema ${dark ? 'scuro' : 'chiaro'}: gesto e '
        'frase a 4,5:1 sul pannello', (tester) async {
      await _host(tester, dark: dark);
      await _openDialog(tester);
      final painted = await _painted(tester);

      for (final (keys, what) in _today) {
        for (final text in [find.text(keys), find.text(what)]) {
          final ink = _inkOf(tester, text);
          final r = tester.getRect(text);
          final ground = painted(Offset(r.left - 3, r.center.dy));
          // Il fondo letto è il pannello, opaco: un pixel vuoto darebbe un
          // rapporto alto senza aver misurato niente.
          expect(ground.a, 1.0, reason: '$text: fondo trasparente');
          expect(
            _near(ground, HudTheme.panel),
            isTrue,
            reason: '$text: il fondo $ground non è il pannello',
          );
          final ratio = contrastRatio(Color.alphaBlend(ink, ground), ground);
          expect(
            ratio,
            greaterThanOrEqualTo(wcagAaRatio),
            reason: '$text: $ink su $ground è ${ratio.toStringAsFixed(2)}:1',
          );
        }
      }
      // Il gesto col colore che la card della Voce gli dava nel tema scuro;
      // la frase nella voce delle righe d'aiuto, come nella scheda.
      expect(_inkOf(tester, find.text('Ctrl+M')), AppColors.textSecondaryDark);
      expect(
        tester
            .widget<Text>(find.textContaining('Avvia e ferma l\'ascolto'))
            .style,
        SettingsText.helper,
      );
    });
  }
}
