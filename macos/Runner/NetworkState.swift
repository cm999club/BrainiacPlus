import FlutterMacOS
import Foundation
import Network

/// Whether there is a network, as macOS knows it, for the dot on the chat's
/// browser button: `brainiac/network_state`, the same contract as the Linux
/// runner (linux/runner/network_state.h).
///
/// macOS says whether there is a way out, not whether the internet answers
/// beyond the router: a satisfied path is `connected`, never `online`, and
/// the app does not promise more in words.
final class NetworkState {
  private let monitor = NWPathMonitor()
  private let channel: FlutterMethodChannel
  private var started = false
  private var waiting: [FlutterResult] = []
  private var told: String?

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(
      name: "brainiac/network_state", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self, call.method == "start" else {
        result(FlutterMethodNotImplemented)
        return
      }
      self.start(result)
    }
  }

  deinit { monitor.cancel() }

  /// The first path arrives right after the start: `start` answers with it.
  private func start(_ result: @escaping FlutterResult) {
    if let told = told {
      result(told)
      return
    }
    waiting.append(result)
    if started { return }
    started = true
    monitor.pathUpdateHandler = { [weak self] path in
      self?.update(path.status == .satisfied ? "connected" : "offline")
    }
    monitor.start(queue: .main)
  }

  private func update(_ state: String) {
    if state == told { return }
    told = state
    if waiting.isEmpty {
      channel.invokeMethod("changed", arguments: state)
      return
    }
    for result in waiting { result(state) }
    waiting = []
  }
}
