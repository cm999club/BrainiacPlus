// Unicode NFC (UAX #15) in pure Dart, for the vault's path components (F6
// spec §3.3, step 1). The SDK has no normaliser and the vault adds no
// package, so the canonical data is a generated table
// (vault_nfc_data.dart, from tool/gen_vault_nfc_data.py) read once, the
// first time a string needs more than the fast path.

part 'vault_nfc_data.dart';

/// [s] in Normalization Form C: canonical decomposition, canonical order,
/// canonical composition. Text with no code point at or above U+0300 is
/// already NFC and comes back as it is. An unpaired surrogate is kept as a
/// starter that composes with nothing.
String toNfc(String s) {
  var simple = true;
  for (final unit in s.codeUnits) {
    if (unit >= 0x300) {
      simple = false;
      break;
    }
  }
  if (simple) return s;
  final data = _NfcData.instance;
  final decomposed = <int>[];
  for (final rune in s.runes) {
    data.decompose(rune, decomposed);
  }
  data.reorder(decomposed);
  return String.fromCharCodes(data.compose(decomposed));
}

// Hangul syllables (Unicode §3.12): composed and decomposed by arithmetic.
const int _sBase = 0xAC00, _lBase = 0x1100, _vBase = 0x1161, _tBase = 0x11A7;
const int _lCount = 19, _vCount = 21, _tCount = 28;
const int _nCount = _vCount * _tCount, _sCount = _lCount * _nCount;

class _NfcData {
  static final _NfcData instance = _NfcData._();

  final Map<int, List<int>> _decomposition = {};
  final Map<int, int> _combiningClass = {};
  final Map<int, int> _composition = {};

  _NfcData._() {
    for (final entry in _decompositions.split(';')) {
      final parts = [for (final h in entry.split(' ')) int.parse(h, radix: 16)];
      _decomposition[parts.first] = parts.sublist(1);
    }
    for (final entry in _combiningClasses.split(';')) {
      final space = entry.indexOf(' ');
      final range = entry.substring(0, space).split('-');
      final cls = int.parse(entry.substring(space + 1), radix: 16);
      final first = int.parse(range.first, radix: 16);
      final last = int.parse(range.last, radix: 16);
      for (var cp = first; cp <= last; cp++) {
        _combiningClass[cp] = cls;
      }
    }
    final excluded = {
      for (final h in _compositionExclusions.split(';'))
        int.parse(h, radix: 16),
    };
    _decomposition.forEach((composite, parts) {
      if (parts.length == 2 && !excluded.contains(composite)) {
        _composition[_pair(parts[0], parts[1])] = composite;
      }
    });
  }

  static int _pair(int a, int b) => a * 0x110000 + b;

  int combiningClass(int cp) => _combiningClass[cp] ?? 0;

  void decompose(int cp, List<int> out) {
    final s = cp - _sBase;
    if (s >= 0 && s < _sCount) {
      out
        ..add(_lBase + s ~/ _nCount)
        ..add(_vBase + (s % _nCount) ~/ _tCount);
      final t = s % _tCount;
      if (t != 0) out.add(_tBase + t);
      return;
    }
    final parts = _decomposition[cp];
    if (parts == null) {
      out.add(cp);
      return;
    }
    for (final part in parts) {
      decompose(part, out);
    }
  }

  /// Canonical ordering: a stable sort of each run of non-starters by
  /// combining class.
  void reorder(List<int> cps) {
    for (var i = 1; i < cps.length; i++) {
      final cls = combiningClass(cps[i]);
      if (cls == 0) continue;
      var j = i;
      while (j > 0) {
        final prev = combiningClass(cps[j - 1]);
        if (prev <= cls) break;
        final tmp = cps[j];
        cps[j] = cps[j - 1];
        cps[j - 1] = tmp;
        j--;
      }
    }
  }

  int? _composePair(int a, int b) {
    final l = a - _lBase;
    if (l >= 0 && l < _lCount) {
      final v = b - _vBase;
      if (v >= 0 && v < _vCount) return _sBase + (l * _vCount + v) * _tCount;
    }
    final s = a - _sBase;
    if (s >= 0 && s < _sCount && s % _tCount == 0) {
      final t = b - _tBase;
      if (t > 0 && t < _tCount) return a + t;
    }
    return _composition[_pair(a, b)];
  }

  /// Canonical composition: each character joins the last starter unless a
  /// character in between blocks it (class 0, or a class not lower than its
  /// own).
  List<int> compose(List<int> cps) {
    if (cps.isEmpty) return cps;
    final out = <int>[cps.first];
    var starterPos = 0;
    var lastClass = combiningClass(cps.first);
    if (lastClass != 0) lastClass = 256; // a leading non-starter blocks
    for (var i = 1; i < cps.length; i++) {
      final cp = cps[i];
      final cls = combiningClass(cp);
      final composite = _composePair(out[starterPos], cp);
      if (composite != null && (lastClass < cls || lastClass == 0)) {
        out[starterPos] = composite;
        continue;
      }
      if (cls == 0) starterPos = out.length;
      lastClass = cls;
      out.add(cp);
    }
    return out;
  }
}
