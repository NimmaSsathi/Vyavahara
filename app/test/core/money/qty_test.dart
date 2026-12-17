import 'package:flutter_test/flutter_test.dart';
import 'package:vyavahara/core/money/qty.dart';

void main() {
  group('Qty arithmetic is exact integer thousandths', () {
    test('0.1 + 0.2 is exactly 0.3', () {
      expect(const Qty.milli(100) + const Qty.milli(200), const Qty.milli(300));
    });

    test('whole units multiply by 1000', () {
      expect(const Qty.whole(20).milli, 20000);
    });

    test('subtraction can go negative (stock may go below zero)', () {
      final result = const Qty.whole(2) - const Qty.whole(5);
      expect(result, const Qty.whole(-3));
      expect(result.isNegative, isTrue);
    });

    test('ordering', () {
      expect(const Qty.milli(1) < const Qty.milli(2), isTrue);
      expect(const Qty.milli(2).compareTo(const Qty.milli(2)), 0);
    });
  });

  group('format', () {
    final cases = <int, String>{
      0: '0',
      20000: '20',
      2500: '2.5',
      250: '0.25',
      1: '0.001',
      -1500: '-1.5',
    };
    cases.forEach((milli, text) {
      test('$milli thousandths formats as $text', () {
        expect(Qty.milli(milli).format(), text);
      });
    });
  });

  group('tryParse', () {
    final valid = <String, int>{
      '20': 20000,
      '2.5': 2500,
      '0.001': 1,
      '0.25': 250,
    };
    valid.forEach((text, milli) {
      test('"$text" parses to $milli', () {
        expect(Qty.tryParse(text), Qty.milli(milli));
      });
    });

    for (final bad in ['', 'x', '-1', '1.2345', '1.', '.5']) {
      test('"$bad" is rejected', () {
        expect(Qty.tryParse(bad), isNull);
      });
    }
  });
}
