import 'package:flutter_test/flutter_test.dart';
import 'package:vyavahara/core/money/money.dart';

void main() {
  group('Money arithmetic is exact integer paise', () {
    test('10 paise + 20 paise is exactly 30 paise', () {
      expect(
        const Money.paise(10) + const Money.paise(20),
        const Money.paise(30),
      );
    });

    test('rupees constructor multiplies by 100', () {
      expect(const Money.rupees(200).paise, 20000);
    });

    test('subtraction and negation', () {
      expect(
        const Money.paise(500) - const Money.paise(800),
        const Money.paise(-300),
      );
      expect(-const Money.paise(500), const Money.paise(-500));
      expect(const Money.paise(-500).abs(), const Money.paise(500));
    });

    test('sign flags and ordering', () {
      expect(const Money.zero().isZero, isTrue);
      expect(const Money.paise(-1).isNegative, isTrue);
      expect(const Money.paise(1).isPositive, isTrue);
      expect(const Money.paise(1) < const Money.paise(2), isTrue);
      expect(const Money.paise(2) >= const Money.paise(2), isTrue);
      expect(const Money.paise(3).compareTo(const Money.paise(2)), 1);
    });
  });

  group('UI-05 Indian grouping', () {
    final cases = <int, String>{
      0: '₹0',
      5: '₹0.05',
      100: '₹1',
      20000: '₹200',
      100000: '₹1,000',
      9999900: '₹99,999',
      10000000: '₹1,00,000',
      12500000: '₹1,25,000',
      12500050: '₹1,25,000.50',
      1234567800: '₹1,23,45,678',
      -50000: '-₹500',
    };
    cases.forEach((paise, text) {
      test('$paise paise formats as $text', () {
        expect(Money.paise(paise).formatIndian(), text);
      });
    });
  });

  group('tryParseRupees', () {
    final valid = <String, int>{
      '1500': 150000,
      '1,500': 150000,
      '1500.5': 150050,
      '1500.50': 150050,
      '0.05': 5,
      ' 200 ': 20000,
    };
    valid.forEach((text, paise) {
      test('"$text" parses to $paise paise', () {
        expect(Money.tryParseRupees(text), Money.paise(paise));
      });
    });

    for (final bad in ['', 'abc', '-5', '1.234', '1.', '.5', '1 5']) {
      test('"$bad" is rejected', () {
        expect(Money.tryParseRupees(bad), isNull);
      });
    }
  });

  test('SEC-07 toString never contains the amount', () {
    expect(const Money.paise(12345).toString(), isNot(contains('12345')));
  });
}
