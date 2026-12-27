// Pure Dart: does a version satisfy what the project asks for?

final _number = RegExp(r'^[vV=]?(\d+)(?:\.(\d+|[xX*]))?(?:\.(\d+|[xX*]))?');

/// The numbers of [v] («v22.12.0» → [22, 12, 0]), stopping at the first
/// part that is missing or a wildcard; null when it is not a version.
List<int>? versionParts(String v) {
  final m = _number.firstMatch(v.trim());
  if (m == null) return null;
  final parts = <int>[];
  for (var i = 1; i <= 3; i++) {
    final n = int.tryParse(m.group(i) ?? '');
    if (n == null) break;
    parts.add(n);
  }
  return parts;
}

int _compare(List<int> a, List<int> b) {
  for (var i = 0; i < 3; i++) {
    final d = (i < a.length ? a[i] : 0) - (i < b.length ? b[i] : 0);
    if (d != 0) return d;
  }
  return 0;
}

/// Whether [version] is inside [range], written the way npm, pub, Python,
/// Go or Cargo write it: `>=18`, `^20.19.0 || >=22.12`, `>=3.0.0 <4.0.0`,
/// `>=3.10,<3.13`, `~=3.11`, `22.x`. Null when either is not understood:
/// nobody is told their tool is too old on a guess.
bool? satisfies(String version, String range) {
  final have = versionParts(version);
  if (have == null || have.isEmpty) return null;
  final text = range.trim();
  if (text.isEmpty || text == '*' || text == 'any') return true;
  var understood = true;
  for (final choice in text.split('||')) {
    final ok = _allOf(have, choice);
    if (ok == null) understood = false;
    if (ok == true) return true;
  }
  return understood ? false : null;
}

bool? _allOf(List<int> have, String choice) {
  final hyphen = RegExp(r'^\s*(\S+)\s+-\s+(\S+)\s*$').firstMatch(choice);
  final text = hyphen == null
      ? choice
      : '>=${hyphen.group(1)} <=${hyphen.group(2)}';
  // «>= 18» and «>=18» are the same condition.
  final conditions = text
      .replaceAllMapped(RegExp(r'([<>=~^!]+)\s+'), (m) => m.group(1)!)
      .split(RegExp(r'[\s,]+'))
      .where((c) => c.isNotEmpty);
  if (conditions.isEmpty) return null;
  for (final condition in conditions) {
    final ok = _one(have, condition);
    if (ok != true) return ok;
  }
  return true;
}

bool? _one(List<int> have, String condition) {
  if (condition == '*' || condition == 'x') return true;
  final m = RegExp(r'^(\^|~=|~|>=|<=|==|!=|>|<|=)?(.+)$').firstMatch(condition);
  if (m == null) return null;
  final op = m.group(1) ?? '';
  final want = versionParts(m.group(2)!);
  if (want == null || want.isEmpty) return null;
  final order = _compare(have, want);
  bool sameFirst(int n) {
    for (var i = 0; i < n && i < want.length; i++) {
      if ((i < have.length ? have[i] : 0) != want[i]) return false;
    }
    return true;
  }

  switch (op) {
    case '>=':
      return order >= 0;
    case '>':
      // «>18» leaves out all of 18, as npm reads it.
      return order > 0 && !sameFirst(want.length);
    case '<':
      return order < 0;
    case '<=':
      return order < 0 || sameFirst(want.length);
    case '!=':
      return !sameFirst(want.length);
    case '^':
      // Up to the first number that is not zero.
      final lead = want.indexWhere((n) => n != 0);
      return order >= 0 && sameFirst(lead < 0 ? want.length : lead + 1);
    case '~':
      return order >= 0 && sameFirst(want.length > 1 ? 2 : 1);
    case '~=':
      return order >= 0 && sameFirst(want.length > 2 ? 2 : 1);
    default:
      return sameFirst(want.length);
  }
}

/// True when [latest] is a newer version than [current].
bool isNewer(String latest, String current) {
  final a = versionParts(latest), b = versionParts(current);
  return a != null && b != null && _compare(a, b) > 0;
}

/// True when going from [current] to [latest] crosses a number that by
/// convention may break things (22 → 23, and 0.4 → 0.5).
bool isBigStep(String latest, String current) {
  final a = versionParts(latest), b = versionParts(current);
  if (a == null || b == null || a.isEmpty || b.isEmpty) return false;
  if (a[0] != b[0]) return true;
  return a[0] == 0 && a.length > 1 && b.length > 1 && a[1] != b[1];
}
