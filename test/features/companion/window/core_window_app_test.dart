import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/companion/window/core_painter.dart';
import 'package:brainiac_plus/features/companion/window/core_window_app.dart';
import 'package:brainiac_plus/features/companion/window/core_window_layout.dart';
import 'package:brainiac_plus/features/companion/window/core_window_panel.dart';
import 'package:brainiac_plus/features/dashboard/control_center/control_center_wire.dart';
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _channel = MethodChannel(ControlCenterWire.channel);

const _words = {
  'talk': 'Parla col Core',
  'chat': 'Apri la chat',
  'agents': 'Vedi gli agenti',
  'stop': 'Ferma tutto',
  'open': 'Apri il Core',
  'close': 'Chiudi il Core',
  'notices': 'Avvisi',
  'with': 'Con il Core',
  'waiting': 'Aspettano te',
  'news': 'Da leggere',
  'none': 'Niente di nuovo. Se ti serve qualcosa, chiedi pure.',
  'silence': 'Scrivi qui sotto, o premi il microfono e parla.',
  'readAll': 'Segna tutto letto',
  'read': 'Segna letto',
  'later': 'Più tardi',
  'unread': '4 avvisi da leggere',
  'hint': 'Scrivi al Core…',
  'send': 'Invia',
  'project': 'Progetto',
  'newChat': 'Chat',
  'work': 'Agenti',
  'mute': 'Non mostrare gli avvisi nuovi',
  'unmute': 'Mostra gli avvisi nuovi',
  'ear': 'Ascolta sempre',
  'earOff': 'Smetti di ascoltare',
};

const _approval = {
  'id': 'ask:w',
  'kind': 'ask',
  'head': 'Aspetta te',
  'title': 'WhatsApp: inviare al gruppo Amici del forno',
  'detail': '',
  'act': "Vedi nell'app",
  'approve': {
    'request': 'w',
    'title': 'WhatsApp: inviare al gruppo Amici del forno',
    'text': 'Il sito è online',
    'note': 'Lo chiede il lavoro in background «manda al gruppo»',
    'yes': 'Invia',
    'no': 'Non inviare',
  },
};

const _notices = [
  {
    'id': 'ask:1',
    'kind': 'ask',
    'head': 'Aspetta te',
    'title': 'Quale copertina uso?',
    'detail': 'Reel della colazione',
    'act': 'Vedi e decidi',
    'request': 'r1',
    'options': ['La prima', 'La seconda'],
  },
  {
    'id': 'ask:2',
    'kind': 'ask',
    'head': 'Aspetta te',
    'title': 'Posso installare ffmpeg?',
    'detail': 'Serve la tua conferma',
    'act': 'Vedi e decidi',
  },
  {
    'id': 'task:3',
    'kind': 'done',
    'head': 'Finito · Sito del panificio · 20:59',
    'title': 'Pagina degli orari',
    'detail': 'La pagina è pronta da vedere.',
    'act': 'Vedi',
  },
  {
    'id': 'update',
    'kind': 'update',
    'head': 'Aggiornamento',
    'title': 'Nuova versione 2.3.0',
    'detail': '',
    'act': 'Vedi',
  },
];

const _talk = [
  {'you': true, 'text': 'Com\'è andato il sito del panificio?'},
  {'you': false, 'text': 'È finito cinque minuti fa, prove comprese.'},
];

String _frame([Map<String, Object?> more = const {}]) => jsonEncode({
  'v': 1,
  'on': true,
  'mood': 'idle',
  'label': 'Sono qui',
  'level': 0,
  'agents': 0,
  'calls': 0,
  'menu': _words,
  'notices': _notices,
  'talk': _talk,
  'place': <String, Object?>{},
  ...more,
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final asked = <MethodCall>[];

  Future<void> tell(WidgetTester t, String method, Object? args) async {
    await t.binding.defaultBinaryMessenger.handlePlatformMessage(
      _channel.name,
      const StandardMethodCodec().encodeMethodCall(MethodCall(method, args)),
      (_) {},
    );
    await t.pump();
  }

  Future<void> start(WidgetTester t, {bool still = true}) async {
    asked.clear();
    t.view.physicalSize = kCoreWindowSize;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    if (still) {
      t.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
    }
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (c) {
      asked.add(c);
      return null;
    });
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        _channel,
        null,
      ),
    );
    await t.pumpWidget(const CoreWindowApp());
    await tell(t, ControlCenterWire.coreScreen, {
      'x': 1300.0,
      'y': 580.0,
      'width': 1920.0,
      'height': 1040.0,
    });
  }

  List<Map<String, Object?>> actions() => [
    for (final c in asked)
      if (c.method == ControlCenterWire.panelAction)
        jsonDecode(c.arguments as String) as Map<String, Object?>,
  ];

  testWidgets('says hello at the first frame, and only then', (t) async {
    await start(t);
    expect(asked.first.method, ControlCenterWire.panelReady);
    expect(actions(), isEmpty);
    await tell(t, ControlCenterWire.core, _frame());
    await tell(t, ControlCenterWire.core, _frame({'label': 'x'}));
    expect(
      actions().where((a) => a['name'] == ControlAction.coreHello),
      hasLength(1),
    );
  });

  testWidgets('a click opens the panel, and only then may it have the '
      'keyboard', (t) async {
    await start(t);
    await tell(t, ControlCenterWire.core, _frame());
    expect(find.byType(CoreWindowPanel), findsNothing);
    await t.tap(find.byKey(const ValueKey('core.window.body')));
    await t.pump();
    expect(find.byType(CoreWindowPanel), findsOneWidget);
    expect(find.text('Quale copertina uso?'), findsOneWidget);
    expect(asked.lastWhere((c) => c.method == 'coreKeyboard').arguments, {
      'on': true,
      'now': false,
    });
    expect(actions().last['name'], ControlAction.corePlaced);
    expect(actions().last['open'], isTrue);
  });

  testWidgets('a question is answered here; a confirmation only opens the '
      'app', (t) async {
    await start(t);
    await tell(
      t,
      ControlCenterWire.core,
      _frame({
        'place': {'open': true},
      }),
    );
    await t.tap(find.text('La seconda'));
    expect(actions().last, {
      'name': ControlAction.coreAnswer,
      'request': 'r1',
      'option': 'La seconda',
    });
    await t.tap(find.text('Vedi e decidi').last);
    expect(actions().last, {
      'name': ControlAction.coreOpenNotice,
      'id': 'ask:2',
    });
  });

  testWidgets('what is written goes to the app and shows the conversation', (
    t,
  ) async {
    await start(t);
    await tell(
      t,
      ControlCenterWire.core,
      _frame({
        'place': {'open': true},
      }),
    );
    await t.enterText(find.byType(TextField), '  ciao Core ');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pump();
    expect(actions().last, {
      'name': ControlAction.coreSay,
      'text': 'ciao Core',
    });
    expect(find.text('Con il Core'), findsOneWidget);
    expect(find.text('È finito cinque minuti fa, prove comprese.'), findsOne);
  });

  testWidgets('what was there is only counted; something new pops up, and '
      'not when quiet unless it waits', (t) async {
    await start(t);
    Future<void> frame(List<Object?> n, {bool quiet = false}) =>
        tell(t, ControlCenterWire.core, _frame({'notices': n}));
    await frame([_notices[2]]);
    expect(find.byType(CoreNoticeCard), findsNothing);
    await frame([_notices[2], _notices[3]]);
    expect(find.byType(CoreNoticeCard), findsOneWidget);
    await t.pump(kCorePopLife);
    expect(find.byType(CoreNoticeCard), findsNothing);
    // Read elsewhere, it goes away at once.
    await frame(_notices);
    expect(find.text('Quale copertina uso?'), findsOneWidget);
    await frame([_notices[3]]);
    expect(find.byType(CoreNoticeCard), findsNothing);
  });

  testWidgets('the app calls: open, with the keyboard now', (t) async {
    await start(t);
    await tell(t, ControlCenterWire.core, _frame());
    await tell(t, ControlCenterWire.core, _frame({'calls': 1}));
    expect(find.byType(CoreWindowPanel), findsOneWidget);
    expect(asked.lastWhere((c) => c.method == 'coreKeyboard').arguments, {
      'on': true,
      'now': true,
    });
  });

  testWidgets('dragged to the other corner, the place is kept and her panel '
      'changes side', (t) async {
    await start(t);
    await tell(
      t,
      ControlCenterWire.core,
      _frame({
        'place': {'open': true},
      }),
    );
    final before = t.getTopLeft(find.byType(CoreWindowPanel)).dx;
    final g = await t.startGesture(
      t.getCenter(find.byKey(const ValueKey('core.window.body'))),
    );
    await g.moveBy(const Offset(-40, 0));
    await g.moveBy(const Offset(-40, 0));
    await g.up();
    await t.pump();
    expect([
      for (final c in asked)
        if (c.method == ControlCenterWire.coreDrag) c.arguments,
    ], containsAllInOrder(['start', 'move', 'end']));
    await tell(t, ControlCenterWire.coreScreen, {
      'x': 20.0,
      'y': 30.0,
      'width': 1920.0,
      'height': 1040.0,
    });
    expect(t.getTopLeft(find.byType(CoreWindowPanel)).dx, greaterThan(before));
    final placed = actions().last;
    expect(placed['name'], ControlAction.corePlaced);
    expect(placed['x'], lessThan(960));
  });

  testWidgets('only what is drawn answers the pointer; off, nothing does', (
    t,
  ) async {
    await start(t);
    await tell(t, ControlCenterWire.core, _frame());
    await t.pump();
    List<Object?> hit() =>
        asked.lastWhere((c) => c.method == 'coreHit').arguments
            as List<Object?>;
    expect(hit(), hasLength(4));
    await t.tap(find.byKey(const ValueKey('core.window.body')));
    await t.pump();
    await t.pump();
    expect(hit(), hasLength(12));
    await tell(t, ControlCenterWire.core, jsonEncode({'v': 1, 'on': false}));
    await t.pump();
    expect(hit(), isEmpty);
    expect(find.byType(CoreWindowPanel), findsNothing);
  });

  testWidgets('every button has a name', (t) async {
    final semantics = t.ensureSemantics();
    await start(t);
    await tell(
      t,
      ControlCenterWire.core,
      _frame({
        'place': {'open': true},
      }),
    );
    for (final word in ['readAll', 'mute', 'with', 'send', 'talk']) {
      expect(find.bySemanticsLabel(_words[word]!), findsWidgets, reason: word);
    }
    semantics.dispose();
  });

  testWidgets('moving, she settles and does not leave timers behind', (
    t,
  ) async {
    await start(t, still: false);
    await tell(t, ControlCenterWire.core, _frame());
    await t.tap(find.byKey(const ValueKey('core.window.body')));
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
    await tell(t, ControlCenterWire.core, jsonEncode({'v': 1, 'on': false}));
  });

  testWidgets('an approval stays beside her until it is answered', (t) async {
    await start(t);
    List<Map<String, Object?>> pressed() =>
        actions().where((a) => a['name'] == ControlAction.coreVerdict).toList();
    await tell(
      t,
      ControlCenterWire.core,
      _frame({
        'notices': [_approval],
      }),
    );
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('Il sito è online'), findsOneWidget);
    // Too soon: a click meant for something else.
    await t.tap(find.text('Invia'));
    expect(pressed(), isEmpty);
    await t.pump(const Duration(seconds: 30));
    await t.tap(find.text('Invia'));
    expect(pressed().single, {
      'name': 'coreVerdict',
      'request': 'w',
      'yes': true,
      'title': _approval['title'],
      'text': 'Il sito è online',
    });
    await t.tap(find.text('Non inviare'));
    expect(pressed().last['yes'], isFalse);
    // Put aside, it waits in the panel.
    await t.tap(find.bySemanticsLabel('Più tardi'));
    await t.pump();
    expect(find.text('Il sito è online'), findsNothing);
    await t.tap(find.byKey(const ValueKey('core.window.body')));
    await t.pump();
    expect(find.text('Il sito è online'), findsOneWidget);
    await tell(t, ControlCenterWire.core, _frame({'notices': <Object?>[]}));
    await t.pump();
    expect(find.text('Il sito è online'), findsNothing);
    await tell(t, ControlCenterWire.core, jsonEncode({'v': 1, 'on': false}));
  });

  // CORE_WINDOW_PNG=<folder>: the window as macOS and Windows would show it.
  final out = Platform.environment['CORE_WINDOW_PNG'];
  testWidgets('pictures', skip: out == null, (t) async {
    await start(t);
    t.view.physicalSize = kCoreWindowSize * 2;
    t.view.devicePixelRatio = 2;
    final lucide = File('.dart_tool/package_config.json')
        .readAsStringSync()
        .split('"')
        .firstWhere((s) => s.startsWith('file:') && s.contains('lucide'));
    final icons = Directory.fromUri(Uri.parse('$lucide/'))
        .listSync(recursive: true)
        .whereType<File>()
        .firstWhere((f) => f.path.toLowerCase().endsWith('lucide.ttf'));
    for (final (family, file) in [
      ('Inter', File('assets/fonts/inter/Inter-Regular.ttf')),
      ('Inter', File('assets/fonts/inter/Inter-Bold.ttf')),
      (
        AppIcons.check.fontPackage == null
            ? AppIcons.check.fontFamily!
            : 'packages/${AppIcons.check.fontPackage}/'
                  '${AppIcons.check.fontFamily}',
        icons,
      ),
    ]) {
      final bytes = ByteData.sublistView(file.readAsBytesSync());
      await t.runAsync(
        () => (FontLoader(family)..addFont(Future.value(bytes))).load(),
      );
    }
    await t.runAsync(CoreSprites.load);
    Future<void> shot(String name) async {
      // The pictures are read one after the other.
      for (var i = 0; i < 12; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 40)),
        );
        await t.pump();
      }
      final layer = t.binding.renderViews.first.debugLayer! as OffsetLayer;
      await t.runAsync(() async {
        final image = await layer.toImage(Offset.zero & kCoreWindowSize * 2);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File('$out/$name.png')
          ..createSync(recursive: true)
          ..writeAsBytesSync(png!.buffer.asUint8List());
      });
    }

    await tell(t, ControlCenterWire.core, _frame({'notices': const []}));
    await tell(
      t,
      ControlCenterWire.core,
      _frame({
        'mood': 'ask',
        'label': 'Serve una risposta',
        'notices': [_approval],
      }),
    );
    await t.pump(const Duration(seconds: 1));
    await shot('0-autorizzazione');
    await tell(t, ControlCenterWire.core, _frame({'notices': const []}));
    await tell(t, ControlCenterWire.core, _frame());
    await shot('1-avviso');
    await t.tap(find.byKey(const ValueKey('core.window.body')));
    await t.pump();
    await shot('2-avvisi');
    await t.tap(find.byKey(const ValueKey('core.window.view')));
    await tell(
      t,
      ControlCenterWire.core,
      _frame({'mood': 'thinking', 'label': 'Ci penso'}),
    );
    await shot('3-conversazione');
    await t.tap(find.byKey(const ValueKey('core.window.body')));
    await tell(
      t,
      ControlCenterWire.core,
      _frame({
        'mood': 'speaking',
        'label': 'Parlo',
        'caption': 'Ho finito la pagina degli orari.',
        'from': 'core',
      }),
    );
    await shot('4-voce');
    await tell(t, ControlCenterWire.core, _frame());
    await t.tap(
      find.byKey(const ValueKey('core.window.body')),
      buttons: kSecondaryButton,
    );
    await t.pump();
    await shot('5-menu');
  });
}
