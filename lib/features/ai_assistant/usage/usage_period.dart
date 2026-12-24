/// The stretch of time the «Consumi e risparmio» page looks at, and how its
/// chart cuts it. Pure Dart; calendar arithmetic only, never a number of
/// hours: a day is 23 or 25 hours long when the clocks change.
library;

/// What a bar of the chart covers.
enum UsageGrain { hour, day, month }

enum UsagePeriod {
  today(UsageGrain.hour),
  week(UsageGrain.day),
  month(UsageGrain.day),
  year(UsageGrain.month),
  ever(UsageGrain.month);

  const UsagePeriod(this.grain);

  final UsageGrain grain;

  /// When the period begins, seen from [now]; null for [ever].
  DateTime? start(DateTime now) => switch (this) {
    today => DateTime(now.year, now.month, now.day),
    week => DateTime(now.year, now.month, now.day - 6),
    month => DateTime(now.year, now.month, now.day - 29),
    year => DateTime(now.year),
    ever => null,
  };

  /// The period before, only as far as this one has come: at noon today is
  /// compared with yesterday until noon, not with the whole of it. Null for
  /// [ever], which has nothing before.
  UsageSpan? before(DateTime now) {
    DateTime back(int years, int days) => DateTime(
      now.year - years,
      now.month,
      now.day - days,
      now.hour,
      now.minute,
      now.second,
    );
    return switch (this) {
      today => UsageSpan(
        DateTime(now.year, now.month, now.day - 1),
        back(0, 1),
      ),
      week => UsageSpan(
        DateTime(now.year, now.month, now.day - 13),
        back(0, 7),
      ),
      month => UsageSpan(
        DateTime(now.year, now.month, now.day - 59),
        back(0, 30),
      ),
      year => UsageSpan(DateTime(now.year - 1), back(1, 0)),
      ever => null,
    };
  }

  /// The bars, oldest first, today's included. [first] is the oldest record:
  /// [ever] starts at its month, and shows at least six.
  List<UsageSpan> buckets(DateTime now, {DateTime? first}) {
    switch (this) {
      case today:
        return [
          for (var h = 0; h < 24; h++)
            UsageSpan(
              DateTime(now.year, now.month, now.day, h),
              DateTime(now.year, now.month, now.day, h + 1),
            ),
        ];
      case week || month:
        final from = start(now)!;
        return [
          for (var d = 0; d < (this == week ? 7 : 30); d++)
            UsageSpan(
              DateTime(from.year, from.month, from.day + d),
              DateTime(from.year, from.month, from.day + d + 1),
            ),
        ];
      case year:
        return [for (var m = 1; m <= 12; m++) _month(now.year, m)];
      case ever:
        final f = first ?? now;
        final back = (now.year - f.year) * 12 + now.month - f.month;
        return [
          for (var i = back < 5 ? 5 : back; i >= 0; i--)
            _month(now.year, now.month - i),
        ];
    }
  }

  static UsageSpan _month(int y, int m) =>
      UsageSpan(DateTime(y, m), DateTime(y, m + 1));
}

/// From [from] (included) to [to] (excluded).
class UsageSpan {
  const UsageSpan(this.from, this.to);

  final DateTime from;
  final DateTime to;

  bool holds(DateTime at) => !at.isBefore(from) && at.isBefore(to);

  @override
  bool operator ==(Object other) =>
      other is UsageSpan && other.from == from && other.to == to;

  @override
  int get hashCode => Object.hash(from, to);
}
