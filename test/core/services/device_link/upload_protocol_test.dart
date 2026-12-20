import 'package:brainiac_plus/core/services/audio_handshake.dart';
import 'package:brainiac_plus/core/services/device_link/device_link_protocol.dart';
import 'package:brainiac_plus/core/services/device_link/linked_device.dart';
import 'package:flutter_test/flutter_test.dart';

/// L'handshake `upload`: un file dal telefono a un progetto. Entra solo chi
/// ha la credenziale e annuncia un file sensato; un invio per telefono.

final _now = DateTime.utc(2026, 11, 30, 12);
final _phone = LinkedDevice(
  id: '7f3a9c1e',
  name: 'telefono',
  platform: DevicePlatform.android,
  token: 'IZK1BGDq6AO1t0V_DNlFk9j-a65SjZrdrbbF5Ovvhwo',
  pairedAt: _now,
);

Map<String, Object?> _upload({
  String token = 'IZK1BGDq6AO1t0V_DNlFk9j-a65SjZrdrbbF5Ovvhwo',
  Object? project = '/home/u/Progetti/video',
  Object? name = 'VID_20261130.mp4',
  Object? size = 3 * 1024 * 1024 * 1024,
}) => uploadHello(
  deviceId: _phone.id,
  token: token,
  project: '',
  name: '',
  size: 0,
)..addAll({'project': project, 'name': name, 'size': size});

LinkDecision _decide(Object? payload, {int ofDevice = 0, int total = 0}) =>
    decideLink(
      payload: payload,
      devices: [_phone],
      invite: null,
      now: _now,
      uploadsOfDevice: ofDevice,
      uploadsTotal: total,
    );

void main() {
  test('credenziale giusta e file sensato: UploadAccepted col file', () {
    final d = _decide(_upload());
    expect(d, isA<UploadAccepted>());
    d as UploadAccepted;
    expect(d.device.id, _phone.id);
    expect(d.project, '/home/u/Progetti/video');
    expect(d.name, 'VID_20261130.mp4');
    expect(d.size, 3 * 1024 * 1024 * 1024);
    expect(d.replacesOldest, isFalse);
  });

  test('token sbagliato: unknownDevice, prima di guardare il file', () {
    final d = _decide(_upload(token: 'sbagliato', size: -1));
    expect((d as LinkRefused).refusal, HandshakeRefusal.unknownDevice);
  });

  test('file storto: malformed', () {
    for (final bad in [
      _upload(project: ''),
      _upload(project: 3),
      _upload(name: ''),
      _upload(name: ['a']),
      _upload(name: 'x' * (maxUploadNameLength + 1)),
      _upload(size: -1),
      _upload(size: maxUploadBytes + 1),
      _upload(size: 2.5),
      _upload(size: null),
    ]) {
      final d = _decide(bad);
      expect(d, isA<LinkRefused>(), reason: '$bad');
      expect((d as LinkRefused).refusal, HandshakeRefusal.malformed);
    }
  });

  test('un invio per telefono: il secondo prende il posto del primo', () {
    final d = _decide(_upload(), ofDevice: 1, total: 1);
    expect((d as UploadAccepted).replacesOldest, isTrue);
  });

  test('pieni in tutto: sessionLimit a chi ne aprirebbe uno in più', () {
    final d = _decide(_upload(), total: maxUploadsTotal);
    expect((d as LinkRefused).refusal, HandshakeRefusal.sessionLimit);
  });

  test('i frame dell\'invio', () {
    expect(uploadReadyReply(42), {'ok': true, 'offset': 42});
    expect(uploadAckFrame(7), {'ack': 7});
    expect(uploadDoneFrame('inbox/a.mp4', 9), {
      'ok': true,
      'done': true,
      'path': 'inbox/a.mp4',
      'size': 9,
    });
    expect(uploadErrorFrame('noSpace', 'pieno'), {
      'ok': false,
      'error': 'noSpace',
      'reason': 'pieno',
    });
  });
}
