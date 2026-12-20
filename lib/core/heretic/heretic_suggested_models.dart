import 'heretic_local_models.dart';

/// A model of Hugging Face a first search can start from: free to download
/// (no gate, no token), safetensors, a text model Heretic knows.
class HereticSuggestedModel {
  const HereticSuggestedModel({
    required this.id,
    required this.params,
    required this.license,
  });

  /// The Hugging Face name, «author/name».
  final String id;

  /// Parameters, in billions.
  final double params;

  /// The licence of the model (not Heretic's).
  final String license;

  /// The weights in 16 bits, what a search loads.
  int get loadBytes => (params * 2e9).round();

  /// How it fits a GPU of [vramBytes]: same rule as the models on the PC.
  HereticFit fitOn(int? vramBytes) {
    if (vramBytes == null || vramBytes <= 0) return HereticFit.unknown;
    if (hereticNeedBytes(loadBytes, fourBit: false) <= vramBytes) {
      return HereticFit.fits;
    }
    if (hereticNeedBytes(loadBytes, fourBit: true) <= vramBytes) {
      return HereticFit.fourBitOnly;
    }
    return HereticFit.tooBig;
  }
}

/// The suggested models, smallest first. Checked on Hugging Face on
/// 2026-12-19: none gated, all safetensors with a «…ForCausalLM» model
/// class, permissive licences. Phi-4-mini is left out: it asks for
/// `trust_remote_code`.
const kHereticSuggestedModels = <HereticSuggestedModel>[
  HereticSuggestedModel(
    id: 'HuggingFaceTB/SmolLM3-3B',
    params: 3.1,
    license: 'Apache-2.0',
  ),
  HereticSuggestedModel(
    id: 'Qwen/Qwen3-4B-Instruct-2507',
    params: 4.0,
    license: 'Apache-2.0',
  ),
  HereticSuggestedModel(
    id: 'Qwen/Qwen2.5-7B-Instruct',
    params: 7.6,
    license: 'Apache-2.0',
  ),
  HereticSuggestedModel(
    id: 'Qwen/Qwen3-8B',
    params: 8.2,
    license: 'Apache-2.0',
  ),
  HereticSuggestedModel(
    id: 'Qwen/Qwen3-14B',
    params: 14.8,
    license: 'Apache-2.0',
  ),
];
