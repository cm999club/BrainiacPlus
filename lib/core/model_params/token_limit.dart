/// A length in tokens that can be «no limit» — written as such, never as a
/// number nor a null.
///
/// «Nessun limite» is a first-class choice of the model parameters (spec
/// 2026-10-20, D2): on the wire it means the `max_tokens` key is not sent at
/// all (never `-1` nor `0`: DS4 turns `<= 0` into zero tokens). A null that
/// wandered into a settings file must therefore never become one — so the
/// JSON says it with a marker, and anything that is not a readable number
/// or that marker is the field's own default.
library;

/// The marker a settings file holds for «Nessun limite».
const String kUnlimitedMarker = 'unlimited';

/// `limited(n)` or `unlimited`. JSON: an integer, or `"unlimited"`.
sealed class TokenLimit {
  const TokenLimit();

  /// A limit of [tokens]. Not checked here: the interval a screen offers
  /// and the one a request carries are the callers' (`ParamLimits`).
  const factory TokenLimit.limited(int tokens) = LimitedTokens;

  /// No limit: the server stops at its own context.
  static const TokenLimit unlimited = UnlimitedTokens();

  /// The number, or null when there is no limit.
  int? get tokens;

  bool get isUnlimited => tokens == null;

  /// Twice the length; no limit stays no limit.
  TokenLimit doubled();

  /// An integer, or [kUnlimitedMarker].
  Object toJson();

  /// Reads a persisted length. Lenient on purpose: a whole number inside
  /// [min]..[max] or the marker, and anything else — null, a wrong type, a
  /// fraction, a number out of range, another word — is [fallback]. «No
  /// limit» is only ever what was written as such.
  static TokenLimit parse(
    Object? raw, {
    required TokenLimit fallback,
    required int min,
    required int max,
  }) {
    if (raw == kUnlimitedMarker) return unlimited;
    final int? n = switch (raw) {
      final int i => i,
      final double d when d.isFinite && d == d.truncateToDouble() => d.toInt(),
      _ => null,
    };
    if (n == null || n < min || n > max) return fallback;
    return LimitedTokens(n);
  }
}

/// A length with a number.
final class LimitedTokens extends TokenLimit {
  const LimitedTokens(this.tokens);

  @override
  final int tokens;

  @override
  TokenLimit doubled() => LimitedTokens(tokens * 2);

  @override
  Object toJson() => tokens;

  @override
  bool operator ==(Object other) =>
      other is LimitedTokens && other.tokens == tokens;

  @override
  int get hashCode => tokens.hashCode;

  @override
  String toString() => '$tokens token';
}

/// No limit.
final class UnlimitedTokens extends TokenLimit {
  const UnlimitedTokens();

  @override
  int? get tokens => null;

  @override
  TokenLimit doubled() => this;

  @override
  Object toJson() => kUnlimitedMarker;

  @override
  bool operator ==(Object other) => other is UnlimitedTokens;

  @override
  int get hashCode => 0x756e6c69;

  @override
  String toString() => 'nessun limite';
}
