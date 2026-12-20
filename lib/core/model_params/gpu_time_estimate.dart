/// How long a length of reply keeps the GPU: the «≈ durata» next to every
/// length of the model parameters (spec 2026-10-20-model-params, D16).
library;

/// The time [tokens] take at [tokPerSec], bounded by the reply time limit
/// [cap]: `min(tokens ÷ speed, cap)`.
///
/// - [tokens] null is «Nessun limite»: the server stops at its own
///   context, [serverContext] (65 536 on Qwen, 100 000 on DS4). A length
///   above the context is worth the context (W4).
/// - No usable speed is no estimate (null), cap or not: Ollama has no
///   `/metrics` and nobody measured it, so the screen says tokens only.
/// - With no context to stop at either (Ollama, a custom server) only the
///   [cap] bounds the reply: it is the answer, or null when there is none.
///
/// Callers pass `EngineProfile.tokPerSec`: Qwen's average from llama.cpp's
/// counters, never the per-scrape gauge that is gone (R10), else the
/// measured reference.
Duration? estimateGpuTime({
  required int? tokens,
  required double? tokPerSec,
  Duration? cap,
  int? serverContext,
}) {
  if (tokPerSec == null || !tokPerSec.isFinite || tokPerSec <= 0) return null;
  final int? effective = tokens == null
      ? serverContext
      : (serverContext != null && serverContext < tokens
            ? serverContext
            : tokens);
  if (effective == null) return cap;
  final byTokens = Duration(
    microseconds: (effective / tokPerSec * Duration.microsecondsPerSecond)
        .round(),
  );
  return cap != null && cap < byTokens ? cap : byTokens;
}
