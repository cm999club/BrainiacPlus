import 'dart:async';
import 'dart:typed_data';

import 'package:grpc/grpc.dart';

import 'emulator_wire.dart';

/// What the screen widget needs from the emulator; faked in tests.
abstract interface class EmulatorScreenSource {
  Stream<EmulatorFrame> screen({required int width, required int height});
  Future<void> touch(int x, int y, {required bool down});
  Future<void> key({String? key, String? text});
  Future<void> close();
}

/// A thin gRPC client for the emulator's controller service: the screen
/// stream and touch/key input. Talks to 127.0.0.1 only — the emulator binds
/// its gRPC port to loopback, and the token from its discovery file rides
/// along as `authorization: Bearer`.
class EmulatorGrpcClient extends Client implements EmulatorScreenSource {
  static const _service = '/android.emulation.control.EmulatorController/';

  final ClientChannel _channel;

  EmulatorGrpcClient._(this._channel, CallOptions options)
    : super(_channel, options: options);

  factory EmulatorGrpcClient({required int port, String? token}) {
    final channel = ClientChannel(
      '127.0.0.1',
      port: port,
      options: const ChannelOptions(
        credentials: ChannelCredentials.insecure(),
        // Frames are megabytes: no idle teardown mid-stream.
        idleTimeout: Duration(minutes: 30),
      ),
    );
    return EmulatorGrpcClient._(
      channel,
      CallOptions(
        metadata: {if (token != null) 'authorization': 'Bearer $token'},
      ),
    );
  }

  static ClientMethod<List<int>, List<int>> _method(String name) =>
      ClientMethod<List<int>, List<int>>('$_service$name', (m) => m, (b) => b);

  static final _streamScreenshot = _method('streamScreenshot');
  static final _getScreenshot = _method('getScreenshot');
  static final _sendTouch = _method('sendTouch');
  static final _sendKey = _method('sendKey');

  /// The screen as RGBA frames fitted inside [width]×[height] (aspect
  /// kept; the emulator scales only when both are given). A new frame
  /// arrives only when the screen changes.
  @override
  Stream<EmulatorFrame> screen({required int width, required int height}) =>
      $createStreamingCall(
            _streamScreenshot,
            Stream.value(encodeImageFormat(width: width, height: height)),
          )
          .map((b) => decodeImage(Uint8List.fromList(b)))
          .where((f) => f != null)
          .cast();

  Future<EmulatorFrame?> screenshot({
    required int width,
    required int height,
  }) async {
    final b = await $createUnaryCall(
      _getScreenshot,
      encodeImageFormat(width: width, height: height),
    );
    return decodeImage(Uint8List.fromList(b));
  }

  /// A touch at device pixels ([x], [y]); pressure 0 lifts the finger.
  @override
  Future<void> touch(int x, int y, {required bool down}) => $createUnaryCall(
    _sendTouch,
    encodeTouchEvent(x: x, y: y, pressure: down ? 1 : 0),
  );

  @override
  Future<void> key({String? key, String? text}) =>
      $createUnaryCall(_sendKey, encodeKeyboardEvent(key: key, text: text));

  @override
  Future<void> close() => _channel.shutdown();
}
