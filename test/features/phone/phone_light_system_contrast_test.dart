import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/core/services/audio_source.dart';
import 'package:brainiac_plus/features/phone/phone_audio_sender.dart';
import 'package:brainiac_plus/features/phone/phone_channel.dart';
import 'package:brainiac_plus/features/phone/phone_mic_screen.dart';
import 'package:brainiac_plus/routes/home_for_platform.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'projects/phone_session_fakes.dart';
import 'package:brainiac_plus/features/phone/projects/phone_session_providers.dart';

double _luminance(Color c) {
  double ch(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
}

double _contrast(Color a, Color b) {
  final la = _luminance(a);
  final lb = _luminance(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

class _Silent implements AudioSource {
  @override
  Stream<List<int>> get frames => const Stream.empty();
  @override
  bool get isOpen => false;
  @override
  String get label => 'muto';
  @override
  Future<bool> open() async => false;
  @override
  Future<void> close() async {}
}

class _Chan implements PhoneChannel {
  @override
  Future<String?> deviceName() async => null;
  @override
  Future<String?> takeLink() async => null;
  @override
  Stream<String> get links => const Stream.empty();
  @override
  Future<String?> scanQr() async => null;
  @override
  Future<void> speak(String text) async {}
  @override
  Future<void> stopSpeak() async {}
  @override
  Future<void> keepScreenOn(bool on) async {}
}

/// Il sistema è in tema chiaro: la faccia telefono deve restare scura, e il
/// testo che vi sta sopra deve contrastare col fondo HUD.
void main() {
  testWidgets('con il tema chiaro del sistema, il telefono è scuro e il testo '
      'contrasta col fondo', (tester) async {
    tester.binding.platformDispatcher.platformBrightnessTestValue =
        Brightness.light;
    addTearDown(
      tester.binding.platformDispatcher.clearPlatformBrightnessTestValue,
    );
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final sender = PhoneAudioSender(
      source: _Silent(),
      connect: (_, _) async => throw const SocketException('test'),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          phoneSessionClientProvider.overrideWithValue(FakeSessionClient()),
        ],
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          // Lo stesso valore che usa lib/main.dart sul telefono.
          themeMode: themeModeFor(isAndroid: true),
          home: PhoneMicScreen(
            startInVoice: false,
            channel: _Chan(),
            sender: sender,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final context = tester.element(find.byType(PhoneMicScreen));
    expect(Theme.of(context).brightness, Brightness.dark);
    for (final label in ['Home', 'Progetti']) {
      final el = tester.element(find.text(label).first);
      final color = DefaultTextStyle.of(el).style.color ?? Colors.white;
      expect(
        _contrast(color, HudTheme.background),
        greaterThanOrEqualTo(4.5),
        reason: '«$label» contrasta col fondo HUD',
      );
    }
  });
}
