/// A quantity with up to three decimal places, stored as integer thousandths
/// (SRS section 4: NUMERIC(12,3), never floating point).
final class Qty implements Comparable<Qty> {
  const Qty.milli(this.milli);

  const Qty.zero() : milli = 0;

  /// Whole units: `Qty.whole(20)` is 20.000.
  const Qty.whole(int units) : milli = units * 1000;

  /// Thousandths of a unit: 2500 is 2.5.
  final int milli;

  bool get isZero => milli == 0;
  bool get isNegative => milli < 0;

  Qty operator +(Qty other) => Qty.milli(milli + other.milli);
  Qty operator -(Qty other) => Qty.milli(milli - other.milli);
  Qty operator -() => Qty.milli(-milli);

  bool operator <(Qty other) => milli < other.milli;
  bool operator <=(Qty other) => milli <= other.milli;
  bool operator >(Qty other) => milli > other.milli;
  bool operator >=(Qty other) => milli >= other.milli;

  /// Shortest exact text: `20`, `2.5`, `0.25`, `0.001`, `-1.5`.
  String format() {
    final absolute = milli.abs();
    final whole = absolute ~/ 1000;
    final remainder = absolute % 1000;
    final sign = milli < 0 ? '-' : '';
    if (remainder == 0) return '$sign$whole';
    final fraction = remainder
        .toString()
        .padLeft(3, '0')
        .replaceFirst(RegExp(r'0+$'), '');
    return '$sign$whole.$fraction';
  }

  /// Parses an unsigned quantity with up to three decimals: `20`, `2.5`,
  /// `0.001`. Returns null for anything else.
  static Qty? tryParse(String input) {
    final match = RegExp(r'^(\d+)(?:\.(\d{1,3}))?$').firstMatch(input.trim());
    if (match == null) return null;
    final whole = int.tryParse(match.group(1)!);
    if (whole == null) return null;
    final fraction = int.parse((match.group(2) ?? '').padRight(3, '0'));
    return Qty.milli(whole * 1000 + fraction);
  }

  @override
  int compareTo(Qty other) => milli.compareTo(other.milli);

  @override
  bool operator ==(Object other) => other is Qty && other.milli == milli;

  @override
  int get hashCode => milli.hashCode;

  @override
  String toString() => 'Qty(${format()})';
}
