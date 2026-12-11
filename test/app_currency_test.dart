import 'package:bed_space/data/services/app_currency.dart';
import 'package:bed_space/presentation/widgets/form_sheet.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() => AppCurrency.use(AppCurrency.fallback));

  test('money uses the chosen workspace currency', () {
    expect(formatMoney(1250), 'AED 1,250');
    AppCurrency.use('SAR');
    expect(formatMoney(1250), 'SAR 1,250');
    expect(formatMoney(499.9999), 'SAR 500');
    expect(formatMoney(-12.5), 'SAR -12.50');
    expect(AppCurrency.format(650, decimals: true), 'SAR 650.00');
    expect(AppCurrency.format(10, currency: 'USD'), 'USD 10');
  });

  test('invalid codes are ignored', () {
    AppCurrency.use('usd');
    AppCurrency.use('DOLLARS');
    AppCurrency.use(null);
    expect(AppCurrency.code, 'AED');
  });

  test('amounts typed with any currency code still parse', () {
    expect(parseMoney('SAR 1,250.50'), 1250.5);
    expect(parseMoney('aed 900'), 900);
    expect(parseMoney('700'), 700);
    expect(parseMoney('-5'), isNull);
  });

  test('every listed currency has a valid code', () {
    for (final option in currencyOptions) {
      expect(AppCurrency.isValid(option.code), isTrue, reason: option.code);
    }
    expect(currencyOptions.map((o) => o.code).toSet().length,
        currencyOptions.length);
  });
}
