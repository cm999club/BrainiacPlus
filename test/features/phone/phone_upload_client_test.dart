import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:brainiac_plus/core/services/device_link/device_link_server.dart';
import 'package:brainiac_plus/core/services/device_link/link_identity.dart';
import 'package:brainiac_plus/core/services/device_link/link_upload.dart';
import 'package:brainiac_plus/core/services/device_link/linked_device.dart';
import 'package:brainiac_plus/core/services/device_link/phone_inbox.dart';
import 'package:brainiac_plus/features/phone/phone_session_client.dart';
import 'package:brainiac_plus/features/phone/phone_upload_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../core/services/device_link/tls_support.dart';

/// Un file dal telefono al computer, sul TLS vero: il client del telefono
/// contro il server del computer, con la cartella inbox su disco.

final _phone = LinkedDevice(
  id: '7f3a9c1e',
  name: 'telefono',
  platform: DevicePlatform.android,
  token: 'IZK1BGDq6AO1t0V_DNlFk9j-a65SjZrdrbbF5Ovvhwo',
  pairedAt: DateTime(2026, 11, 30),
);

void main() {
  late LinkIdentity tls;
  late Directory tmp;
  late String project;
  late DeviceLinkServer server;
  late PhoneInbox inbox;
  LinkUploadOpener? opener;

  setUpAll(() async => tls = await testLinkIdentity());

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('phone_upload_');
    project = p.join(tmp.path, 'video');
    Directory(project).createSync();
    inbox = PhoneInbox(
      partsDir: p.join(tmp.path, '.brainiac', 'uploads'),
      freeBytes: (_) async => null,
      verdict: ({required missingBytes, required freeBytes}) => null,
    );
    opener = (deviceId, proj, name, size) async {
      if (proj != project) {
        throw const SessionRequestError('badProject', 'Non è un progetto.');
      }
      return inbox.open(
        deviceId: deviceId,
        projectPath: proj,
        name: name,
        size: size,
      );
    };
    server = DeviceLinkServer(
      bindAddresses: [InternetAddress.loopbackIPv4],
      devices: () => [_phone],
      invite: () => null,
      onPaired: (_) async {},
      onUpload: (d, pr, n, s) => opener!(d, pr, n, s),
      security: tls.context(),
      port: 0,
    );
    await server.open();
  });

  tearDown(() async {
    await server.dispose();
    tmp.deleteSync(recursive: true);
  });

  PhoneUploadTarget target({String? token}) => (
    host: '127.0.0.1',
    port: server.boundPort!,
    deviceId: _phone.id,
    token: token ?? _phone.token,
    fingerprint: tls.fingerprint,
  );

  List<int> bytes(int n) {
    final r = Random(7);
    return List<int>.generate(n, (_) => r.nextInt(256));
  }

  test('un file di qualche MB arriva intero in inbox/, a pezzi e con le '
      'conferme', () async {
    final data = bytes(3 * 1024 * 1024 + 17);
    final confirmed = <int>[];
    final saved =
        await PhoneUploadClient(chunkBytes: 64 * 1024, window: 256 * 1024).send(
          target: target(),
          project: project,
          name: 'VID_1.mp4',
          size: data.length,
          read: (offset) => Stream.value(data.sublist(offset)),
          onProgress: confirmed.add,
        );
    expect(saved, 'inbox/VID_1.mp4');
    expect(File(p.join(project, 'inbox', 'VID_1.mp4')).readAsBytesSync(), data);
    expect(confirmed.first, 0);
    expect(confirmed.last, data.length);
  });

  test('fermato a metà, riprende da dove il computer era arrivato', () async {
    final data = bytes(2 * 1024 * 1024);
    final cancel = PhoneUploadCancel();
    final client = PhoneUploadClient(chunkBytes: 64 * 1024, window: 128 * 1024);
    await expectLater(
      client.send(
        target: target(),
        project: project,
        name: 'lungo.mov',
        size: data.length,
        read: (offset) => Stream.value(data.sublist(offset)),
        onProgress: (n) {
          if (n >= 512 * 1024) cancel.cancel();
        },
        cancel: cancel,
      ),
      throwsA(
        isA<PhoneApiException>().having((e) => e.code, 'code', 'cancelled'),
      ),
    );
    // Il computer chiude il parziale dopo la caduta del socket.
    await Future<void>.delayed(const Duration(milliseconds: 200));

    int? resumedAt;
    final saved = await client.send(
      target: target(),
      project: project,
      name: 'lungo.mov',
      size: data.length,
      read: (offset) {
        resumedAt = offset;
        return Stream.value(data.sublist(offset));
      },
    );
    expect(resumedAt, greaterThan(0));
    expect(saved, 'inbox/lungo.mov');
    expect(File(p.join(project, 'inbox', 'lungo.mov')).readAsBytesSync(), data);
  });

  test('un progetto che il computer non conosce: il motivo arriva al '
      'telefono', () async {
    await expectLater(
      PhoneUploadClient().send(
        target: target(),
        project: '/etc',
        name: 'a.mp4',
        size: 1,
        read: (_) => Stream.value([1]),
      ),
      throwsA(
        isA<PhoneApiException>().having((e) => e.code, 'code', 'badProject'),
      ),
    );
    expect(Directory('/etc/inbox').existsSync(), isFalse);
  });

  test('token sbagliato: unknownDevice, nessun file', () async {
    await expectLater(
      PhoneUploadClient().send(
        target: target(token: 'sbagliato'),
        project: project,
        name: 'a.mp4',
        size: 1,
        read: (_) => Stream.value([1]),
      ),
      throwsA(
        isA<PhoneApiException>().having((e) => e.code, 'code', 'unknownDevice'),
      ),
    );
    expect(Directory(p.join(project, 'inbox')).existsSync(), isFalse);
  });

  test('un file vuoto arriva lo stesso', () async {
    final saved = await PhoneUploadClient().send(
      target: target(),
      project: project,
      name: 'vuoto.txt',
      size: 0,
      read: (_) => const Stream.empty(),
    );
    expect(saved, 'inbox/vuoto.txt');
    expect(File(p.join(project, 'inbox', 'vuoto.txt')).lengthSync(), 0);
  });

  test('il computer senza ricezione dei file lo dice', () async {
    await server.dispose();
    server = DeviceLinkServer(
      bindAddresses: [InternetAddress.loopbackIPv4],
      devices: () => [_phone],
      invite: () => null,
      onPaired: (_) async {},
      security: tls.context(),
      port: 0,
    );
    await server.open();
    await expectLater(
      PhoneUploadClient().send(
        target: target(),
        project: project,
        name: 'a.mp4',
        size: 1,
        read: (_) => Stream.value([1]),
      ),
      throwsA(
        isA<PhoneApiException>().having((e) => e.code, 'code', 'unknownMethod'),
      ),
    );
  });
}
