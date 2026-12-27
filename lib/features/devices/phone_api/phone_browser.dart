import 'dart:convert';

import '../../../core/browser/remote_browser.dart';
import '../../ai_assistant/services/browser_handoff.dart';
import 'phone_session_api.dart';

/// Il testo più lungo che il telefono scrive in un campo in una volta.
const kPhoneBrowserTextMax = 2000;

/// Quanto si aspetta la pagina dopo un tocco, prima di fotografarla.
const kPhoneBrowserSettle = Duration(milliseconds: 350);

/// La pagina del Chrome di BrainiacPlus sul telefono, mentre l'agente ha
/// passato il controllo alla persona (spec 2026-12-27-browser-handoff).
///
/// Vale **solo** per un passaggio aperto: finito quello (restituito,
/// rifiutato, fermato) ogni richiesta è `gone`, quindi dal telefono non si
/// guida mai il browser di nascosto. Il permesso (`canRunAgent`) lo guarda chi
/// instrada. Quello che si scrive non finisce in nessun registro né in un
/// errore.
class PhoneBrowserApi {
  final BrowserHandoffs _handoffs;
  final Duration settle;

  PhoneBrowserApi(this._handoffs, {this.settle = kPhoneBrowserSettle});

  Future<Map<String, Object?>> handle(
    String method,
    Map<String, Object?> params,
  ) async {
    final target = _handoffs['${params['id']}'];
    if (target == null) {
      throw const PhoneApiError(
        'gone',
        'Il controllo del browser è già tornato all\'agente.',
      );
    }
    final page = target.remote;
    if (page == null) {
      throw const PhoneApiError(
        'unavailable',
        'Questa pagina si usa solo dal computer.',
      );
    }
    try {
      if (method == 'browser.input') {
        await _input(page, params);
        await Future<void>.delayed(settle);
      }
      return _viewJson(await page.view());
    } on RemoteBrowserException catch (e) {
      throw PhoneApiError('unavailable', e.message);
    }
  }

  Future<void> _input(RemoteBrowser page, Map<String, Object?> p) async {
    switch (p['kind']) {
      case 'tap':
        await page.tap(_coordinate(p['x']), _coordinate(p['y']));
      case 'scroll':
        await page.scroll(_number(p['dy']).clamp(-4000, 4000));
      case 'text':
        final text = p['text'];
        if (text is! String ||
            text.isEmpty ||
            text.length > kPhoneBrowserTextMax ||
            _control.hasMatch(text)) {
          throw const PhoneApiError('badText', 'Questo testo non si scrive.');
        }
        await page.type(text);
      case 'key':
        final key = p['key'];
        if (key is! String || !kRemoteKeys.containsKey(key)) throw _bad;
        await page.press(key);
      case 'back':
        await page.back();
      default:
        throw _bad;
    }
  }

  static final _control = RegExp(r'[\u0000-\u001f\u007f]');

  static const _bad = PhoneApiError('badInput', 'Azione non valida.');

  static double _number(Object? v) {
    if (v is! num || !v.isFinite) throw _bad;
    return v.toDouble();
  }

  static double _coordinate(Object? v) {
    final n = _number(v);
    if (n < 0 || n > 20000) throw _bad;
    return n;
  }
}

Map<String, Object?> _viewJson(RemoteView v) => {
  'jpeg': base64Encode(v.jpeg),
  'width': v.width,
  'height': v.height,
  'site': v.site,
  'secure': v.secure,
  'field': v.field,
};
