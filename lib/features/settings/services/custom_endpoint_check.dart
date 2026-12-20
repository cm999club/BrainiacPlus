import '../../../core/services/local_ai_presets.dart';

/// What to say about the address typed for «Personalizzato».
///
/// The field kept `http://localhost:8080` for months: the port of the
/// `llamacpp` Docker container, left from before the presets. Nothing warned that it is not an engine of the app.
class CustomEndpointCheck {
  CustomEndpointCheck._();

  static const _loopbackHosts = {'localhost', '127.0.0.1', '::1', '[::1]'};

  /// A note for [url], or null when there is nothing to say.
  static String? noteFor(String? url) {
    final text = url?.trim() ?? '';
    if (text.isEmpty) return null;
    final uri = Uri.tryParse(text.contains('://') ? text : 'http://$text');
    if (uri == null || !_loopbackHosts.contains(uri.host)) return null;
    final port = uri.hasPort ? uri.port : 80;
    if (port == 8080) {
      return '8080 è la porta del container Docker llamacpp: non è un motore '
          'dell\'app. Qwen è su 8081.';
    }
    for (final (backend, base) in [
      (LocalAiBackend.ollama, LocalAiPresets.ollamaBaseUrl),
      (LocalAiBackend.ds4, LocalAiPresets.ds4BaseUrl),
      (LocalAiBackend.llamacpp, LocalAiPresets.llamacppBaseUrl),
    ]) {
      if (Uri.parse(base).port == port) {
        final name = LocalAiPresets.label(backend);
        return 'È l\'indirizzo di $name: sceglilo direttamente, così ha anche '
            'il motore di riserva.';
      }
    }
    return null;
  }
}
