import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/services/audio_source.dart';
import 'package:brainiac_plus/features/phone/phone_audio_sender.dart';
import 'package:brainiac_plus/features/phone/phone_channel.dart';
import 'package:brainiac_plus/features/phone/phone_mic_screen.dart';
import 'package:brainiac_plus/features/phone/phone_pairing_store.dart';
import 'package:brainiac_plus/features/phone/projects/phone_chat_view.dart';
import 'package:brainiac_plus/features/phone/projects/phone_session_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'phone_session_fakes.dart';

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

/// Un trasmettitore finto: si accende a comando e fa passare eventi del Core.
class _VoiceSender extends PhoneAudioSender {
  final _states = StreamController<SendingState>.broadcast();
  final _events = StreamController<Map<String, dynamic>>.broadcast();
  SendingState scripted = SendingState.idle;

  _VoiceSender()
    : super(
        source: _Silent(),
        connect: (_, _) async => throw const SocketException('test'),
      );

  @override
  SendingState get state => scripted;
  @override
  Stream<SendingState> get states => _states.stream;
  @override
  Stream<Map<String, dynamic>> get events => _events.stream;

  void goStreaming() {
    scripted = SendingState.streaming;
    _states.add(SendingState.streaming);
  }

  void emit(Map<String, dynamic> event) => _events.add(event);

  @override
  Future<void> stop() async {
    scripted = SendingState.idle;
    _states.add(SendingState.idle);
  }
}

class _VoiceChannel implements PhoneChannel {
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

const _paired = SavedPairing(
  host: '192.168.0.103',
  port: 9465,
  name: 'Pixel',
  deviceId: '7f3a9c1e',
  token: 'tok',
  tokenHosts: ['192.168.0.103:9465'],
  fingerprint: 'fp',
);

/// Chi parla si dice a TalkBack: «Tu», «Core», «Errore». Il colore e
/// l'allineamento non bastano a chi non vede.
void main() {
  testWidgets('una bolla di ciascun tipo: chi parla, il testo, una volta', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    tester.view.physicalSize = const Size(1080, 2412);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final client = FakeSessionClient();
    client.handlers['chat.read'] = (_) async => {
      'messages': [
        {'id': 'u', 'role': 'user', 'content': 'ciao'},
        {'id': 'c', 'role': 'assistant', 'content': 'buongiorno'},
        {
          'id': 'e',
          'role': 'assistant',
          'content': 'non riuscito',
          'error': true,
        },
      ],
      'more': false,
    };
    client.handlers['focus.get'] = (_) async => {
      'project': '/work/rete7',
      'sessionId': 'b',
      'busy': false,
    };
    client.handlers['interactions.list'] = (_) async => {
      'interactions': <Object?>[],
      'canAnswer': false,
    };
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          phoneSessionClientProvider.overrideWithValue(client),
          phonePairingStoreProvider.overrideWithValue(FakeStore(_paired)),
        ],
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) {
              return const PhoneChatView(
                project: '/work/rete7',
                projectName: 'rete7',
                sessionId: 'b',
                title: 'Chat',
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Il nodo è esattamente questo: etichetta sola, nessun campo di testo
    // dietro (un campo si legge una seconda volta).
    expect(
      tester.getSemantics(find.bySemanticsLabel('Tu: ciao')),
      matchesSemantics(label: 'Tu: ciao'),
    );
    expect(
      tester.getSemantics(find.bySemanticsLabel('Core: buongiorno')),
      matchesSemantics(label: 'Core: buongiorno'),
    );
    expect(
      tester.getSemantics(find.bySemanticsLabel('Errore: non riuscito')),
      matchesSemantics(label: 'Errore: non riuscito'),
    );
    handle.dispose();
  });

  testWidgets(
    'la trascrizione della Voce: «Hai detto» e «Core», una bolla sola',
    (tester) async {
      final handle = tester.ensureSemantics();
      tester.view.physicalSize = const Size(1080, 2412);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final sender = _VoiceSender();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            phoneSessionClientProvider.overrideWithValue(FakeSessionClient()),
          ],
          child: MaterialApp(
            home: PhoneMicScreen(
              startInVoice: true,
              channel: _VoiceChannel(),
              sender: sender,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      sender.goStreaming();
      await tester.pumpAndSettle();
      sender.emit({'type': 'heard', 'text': 'ciao'});
      sender.emit({'type': 'reply', 'text': 'buongiorno'});
      await tester.pumpAndSettle();

      expect(
        tester.getSemantics(find.bySemanticsLabel('Hai detto: ciao')),
        matchesSemantics(label: 'Hai detto: ciao'),
      );
      expect(
        tester.getSemantics(find.bySemanticsLabel('Core: buongiorno')),
        matchesSemantics(label: 'Core: buongiorno'),
      );
      handle.dispose();
    },
  );
}
