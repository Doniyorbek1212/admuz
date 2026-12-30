import 'package:flutter_test/flutter_test.dart';
import 'package:sado/core/store_rules.dart';
import 'package:sado/l10n/balance_strings.dart';
import 'package:sado/l10n/external_payment_strings.dart';
import 'package:sado/l10n/translations.dart';

void main() {
  test('external payment texts have the same keys in every language and reach the non-App-Store build', () {
    expect(externalPaymentsCompiled, isTrue);
    expect(externalPaymentRu.keys, externalPaymentUz.keys);
    expect(externalPaymentEn.keys, externalPaymentUz.keys);
    for (final (language, texts) in [('uz', externalPaymentUz), ('ru', externalPaymentRu), ('en', externalPaymentEn)]) {
      for (final MapEntry(:key, :value) in texts.entries) {
        expect(translations[language]![key], value, reason: '$language $key');
      }
    }
  });

  test('UZARO balance texts have the same keys in every language and reach the non-App-Store build', () {
    expect(uzaroBalanceCompiled, isTrue);
    expect(balanceRu.keys, balanceUz.keys);
    expect(balanceEn.keys, balanceUz.keys);
    for (final (language, texts) in [('uz', balanceUz), ('ru', balanceRu), ('en', balanceEn)]) {
      for (final MapEntry(:key, :value) in texts.entries) {
        expect(translations[language]![key], value, reason: '$language $key');
      }
    }
  });
}
