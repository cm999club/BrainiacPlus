import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../phone_session_client.dart';
import 'phone_session_providers.dart';

/// Il motore di un progetto, in sola lettura: locale, o un fornitore cloud con
/// modello, tetto e spesa del mese. Mai una chiave: il PC non la manda.
class PhoneProjectEngine {
  final bool cloud;
  final String? provider;
  final String? model;
  final double? capUsd;
  final double? spentUsd;

  const PhoneProjectEngine({
    required this.cloud,
    this.provider,
    this.model,
    this.capUsd,
    this.spentUsd,
  });

  static PhoneProjectEngine? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final cloud = raw['mode'] == 'cloud';
    double? money(Object? v) => v is num ? v.toDouble() : null;
    return PhoneProjectEngine(
      cloud: cloud,
      provider: raw['provider'] is String ? raw['provider'] as String : null,
      model: raw['model'] is String ? raw['model'] as String : null,
      capUsd: money(raw['capUsd']),
      spentUsd: money(raw['spentUsd']),
    );
  }

  /// La riga in italiano: «Motore: locale» oppure fornitore, modello e spesa.
  String get line => lineIn();

  /// La riga nella lingua di [l10n] (italiano senza).
  String lineIn([AppLocalizations? l10n]) {
    final t = l10n ?? italianL10n;
    if (!cloud) return t.ppeLocal;
    final name = switch (provider) {
      'anthropic' => 'Anthropic',
      'openai' => 'OpenAI',
      'gemini' => 'Gemini',
      'openrouter' => 'OpenRouter',
      'meta' => 'Meta Muse',
      _ => provider ?? 'cloud',
    };
    final spend = spentUsd == null || capUsd == null
        ? ''
        : t.ppeSpend(spentUsd!.toStringAsFixed(2), capUsd!.toStringAsFixed(0));
    return t.ppeLine(name, model ?? '—', spend);
  }
}

/// Il motore di un progetto dal PC (`project.engine`). Null se non si legge: la
/// riga non compare, senza un errore in più sulla lista.
final phoneProjectEngineProvider = FutureProvider.autoDispose
    .family<PhoneProjectEngine?, String>((ref, projectPath) async {
      try {
        final result = await ref.read(phoneSessionClientProvider).call(
          'project.engine',
          {'project': projectPath},
        );
        return PhoneProjectEngine.fromJson(result['engine']);
      } on PhoneApiException {
        return null;
      }
    });
