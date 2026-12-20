import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/core/gateway/gateway_process.dart';
import 'package:brainiac_plus/core/local_services/local_services.dart';
import 'package:brainiac_plus/core/n8n/n8n_client.dart';
import 'package:brainiac_plus/core/seo/seo_catalog.dart';
import 'package:brainiac_plus/core/services/comfyui_client.dart';
import 'package:brainiac_plus/core/whatsapp/openwa_client.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/grafana_links.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:flutter_test/flutter_test.dart';

LocalService _of(String id) => localServiceById(id)!;

void main() {
  test('ids and ports are each used once', () {
    final ids = kLocalServices.map((s) => s.id).toList();
    final ports = kLocalServices.map((s) => s.port).toList();
    expect(ids.toSet().length, ids.length);
    expect(ports.toSet().length, ports.length);
  });

  test('ports agree with the constants the app uses', () {
    expect(_of('whatsapp').port, kWhatsappBaseUrl.port);
    expect(_of('n8n').port, kN8nBaseUrl.port);
    expect(_of('comfyui').port, Uri.parse(ComfyUiClient.defaultBaseUrl).port);
    expect(
      _of('searxng').port,
      Uri.parse(ExtendedAppSettings.defaultSearxng).port,
    );
    expect(_of('gateway').port, kGatewayPort);
    expect(_of('grafana').port, Uri.parse(grafanaBaseUrl).port);
    for (final t in kSeoTools.where((t) => t.kind == SeoToolKind.service)) {
      expect(_of('seo.${t.id.name}').port, t.port, reason: t.name);
    }
  });

  test('a page is only on the loopback', () {
    for (final s in kLocalServices.where((s) => s.hasPage)) {
      final url = s.pageUrl!;
      expect(url.scheme, 'http', reason: s.id);
      expect(kLoopbackHosts, contains(url.host), reason: s.id);
      expect(s.allowsInView('$url'), isTrue, reason: s.id);
    }
  });

  test('the view stays on its own port and host', () {
    final comfy = _of('comfyui');
    expect(comfy.allowsInView('http://127.0.0.1:8188/?template=x'), isTrue);
    expect(comfy.allowsInView('about:blank'), isTrue);
    expect(comfy.allowsInView('http://127.0.0.1:8189/'), isFalse);
    expect(comfy.allowsInView('https://127.0.0.1:8188/'), isFalse);
    expect(comfy.allowsInView('http://localhost:8188/'), isFalse);
    expect(comfy.allowsInView('http://192.168.1.5:8188/'), isFalse);
    expect(comfy.allowsInView('https://github.com/'), isFalse);
    expect(comfy.allowsInView('file:///etc/passwd'), isFalse);
    expect(comfy.allowsInView('javascript:alert(1)'), isFalse);
    expect(comfy.allowsInView('about:config'), isFalse);
  });

  test('Grafana may use localhost, which its root_url sends to', () {
    final g = _of('grafana');
    expect(g.allowsInView('http://localhost:3001/d/x'), isTrue);
    expect(g.allowsInView('http://127.0.0.1:3001/'), isTrue);
    expect(g.allowsInView('http://localhost:3002/'), isFalse);
  });

  test('a host outside the loopback never passes, even if listed', () {
    expect(
      loopbackPageAllows(
        'http://example.com:80/',
        port: 80,
        hosts: const {'example.com'},
      ),
      isFalse,
    );
  });

  test('APIs with no page have no page url', () {
    for (final id in ['ollama', 'ds4', 'gateway', 'device-link', 'otlp']) {
      expect(_of(id).pageUrl, isNull, reason: id);
    }
  });

  test('the workstation container is shown, not driven', () {
    expect(_of('llamacpp-docker').ours, isFalse);
    expect(kLocalServices.where((s) => !s.ours).length, 1);
  });

  test('an unknown id is null', () {
    expect(localServiceById('nope'), isNull);
  });

  test('systemd units and ~/ai/scripts are Linux\'s; containers and the '
      'app\'s doors run on every desktop', () {
    for (final s in kLocalServices) {
      expect(s.runsOn(HostOs.linux), isTrue, reason: s.id);
      final linuxOnly =
          s.runner == LocalServiceRunner.systemd ||
          s.runner == LocalServiceRunner.script;
      expect(s.runsOn(HostOs.macos), !linuxOnly, reason: s.id);
      expect(s.runsOn(HostOs.windows), !linuxOnly, reason: s.id);
    }
    expect(
      kLocalServices.firstWhere((s) => s.id == 'ds4').runsOn(HostOs.macos),
      isFalse,
    );
  });
}
