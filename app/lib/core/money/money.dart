/// Money as an integer number of paise (SRS section 4: BIGINT paise, never
/// floating point). 1 rupee = 100 paise.
///
/// [toString] is deliberately redacted so that an amount cannot reach a log
/// by accident (SEC-07). Use [paise] or [formatIndian] when a value is needed.
final class Money implements Comparable<Money> {
  const Money.paise(this.paise);

  const Money.zero() : paise = 0;

  /// Whole rupees: `Money.rupees(200)` is 20000 paise.
  const Money.rupees(int rupees) : paise = rupees * 100;

  final int paise;

  bool get isZero => paise == 0;
  bool get isNegative => paise < 0;
  bool get isPositive => paise > 0;

  Money operator +(Money other) => Money.paise(paise + other.paise);
  Money operator -(Money other) => Money.paise(paise - other.paise);
  Money operator -() => Money.paise(-paise);

  bool operator <(Money other) => paise < other.paise;
  bool operator <=(Money other) => paise <= other.paise;
  bool operator >(Money other) => paise > other.paise;
  bool operator >=(Money other) => paise >= other.paise;

  Money abs() => Money.paise(paise.abs());

  /// Indian digit grouping with the rupee sign (UI-05, VA-07), for example
  /// `₹1,25,000`. Paise are shown only when they are not zero: `₹1,25,000.50`.
  String formatIndian() {
    final absolute = paise.abs();
    final rupees = absolute ~/ 100;
    final remainder = absolute % 100;
    final fraction = remainder == 0
        ? ''
        : '.${remainder.toString().padLeft(2, '0')}';
    final sign = paise < 0 ? '-' : '';
    return '$sign₹${_groupIndian(rupees.toString())}$fraction';
  }

  /// Parses rupees typed as digits: `1500`, `1,500`, `1500.5` or `1500.50`.
  /// Commas are ignored. Returns null for anything else (negative numbers,
  /// text, more than two decimals).
  static Money? tryParseRupees(String input) {
    final text = input.trim().replaceAll(',', '');
    final match = RegExp(r'^(\d+)(?:\.(\d{1,2}))?$').firstMatch(text);
    if (match == null) return null;
    final rupees = int.tryParse(match.group(1)!);
    if (rupees == null) return null;
    final fraction = int.parse((match.group(2) ?? '').padRight(2, '0'));
    return Money.paise(rupees * 100 + fraction);
  }

  @override
  int compareTo(Money other) => paise.compareTo(other.paise);

  @override
  bool operator ==(Object other) => other is Money && other.paise == paise;

  @override
  int get hashCode => paise.hashCode;

  @override
  String toString() => 'Money(<redacted>)';
}

/// Groups digits the Indian way: the last three digits, then pairs.
String _groupIndian(String digits) {
  if (digits.length <= 3) return digits;
  final lastThree = digits.substring(digits.length - 3);
  var head = digits.substring(0, digits.length - 3);
  final parts = <String>[];
  while (head.length > 2) {
    parts.insert(0, head.substring(head.length - 2));
    head = head.substring(0, head.length - 2);
  }
  if (head.isNotEmpty) parts.insert(0, head);
  return '${parts.join(',')},$lastThree';
}
