/// The currency the workspace keeps its books in: rent, payments, expenses,
/// receipts, reports and reminders. Bedspace's own membership prices are
/// always in AED and do not use this.
library;

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'saas_service.dart';

/// One currency the owner can pick.
@immutable
class CurrencyOption {
  final String code, name, symbol;
  const CurrencyOption(this.code, this.name, this.symbol);
}

/// Gulf and regional currencies first, then other common ones.
const currencyOptions = [
  CurrencyOption('AED', 'UAE dirham', 'د.إ'),
  CurrencyOption('SAR', 'Saudi riyal', '﷼'),
  CurrencyOption('QAR', 'Qatari riyal', 'ر.ق'),
  CurrencyOption('KWD', 'Kuwaiti dinar', 'د.ك'),
  CurrencyOption('BHD', 'Bahraini dinar', '.د.ب'),
  CurrencyOption('OMR', 'Omani rial', 'ر.ع.'),
  CurrencyOption('EGP', 'Egyptian pound', 'E£'),
  CurrencyOption('JOD', 'Jordanian dinar', 'JD'),
  CurrencyOption('INR', 'Indian rupee', '₹'),
  CurrencyOption('PKR', 'Pakistani rupee', '₨'),
  CurrencyOption('BDT', 'Bangladeshi taka', '৳'),
  CurrencyOption('LKR', 'Sri Lankan rupee', 'Rs'),
  CurrencyOption('NPR', 'Nepalese rupee', 'Rs'),
  CurrencyOption('PHP', 'Philippine peso', '₱'),
  CurrencyOption('MYR', 'Malaysian ringgit', 'RM'),
  CurrencyOption('SGD', 'Singapore dollar', 'S\$'),
  CurrencyOption('USD', 'US dollar', '\$'),
  CurrencyOption('EUR', 'Euro', '€'),
  CurrencyOption('GBP', 'British pound', '£'),
  CurrencyOption('CAD', 'Canadian dollar', 'C\$'),
  CurrencyOption('AUD', 'Australian dollar', 'A\$'),
  CurrencyOption('TRY', 'Turkish lira', '₺'),
  CurrencyOption('ZAR', 'South African rand', 'R'),
  CurrencyOption('KES', 'Kenyan shilling', 'KSh'),
  CurrencyOption('NGN', 'Nigerian naira', '₦'),
];

class AppCurrency {
  AppCurrency._();

  static const fallback = 'AED';
  static const _cacheKey = 'bedspace_currency';
  static final _code = ValueNotifier<String>(fallback);

  /// The current workspace currency, e.g. "AED". Listen to rebuild on change.
  static ValueListenable<String> get listenable => _code;
  static String get code => _code.value;

  static bool isValid(String? code) =>
      code != null && RegExp(r'^[A-Z]{3}$').hasMatch(code);

  static CurrencyOption option(String code) =>
      currencyOptions.firstWhere((option) => option.code == code,
          orElse: () => CurrencyOption(code, code, code));

  /// Uses [code] for this session (e.g. a workspace's currency for staff).
  static void use(String? code) {
    if (isValid(code) && code != _code.value) _code.value = code!;
  }

  /// The currency saved on this device, before the first screen draws.
  static Future<void> restoreCached() async {
    try {
      use((await SharedPreferences.getInstance()).getString(_cacheKey));
    } catch (_) {/* Browser storage may be unavailable. */}
  }

  /// The signed-in owner's currency: saved on this device first (instant,
  /// works offline), then refreshed from their profile.
  static Future<void> load() async {
    await restoreCached();
    final user =
        SaasService.configured ? SaasService.client.auth.currentUser : null;
    if (user == null) return;
    try {
      final rows = await SaasService.client
          .from('profiles')
          .select('currency')
          .eq('user_id', user.id)
          .limit(1)
          .timeout(const Duration(seconds: 8));
      final saved = rows.firstOrNull?['currency'] as String?;
      if (isValid(saved)) {
        use(saved);
        await _cache(saved!);
      }
    } catch (_) {
      // Offline, or the currency column is not deployed yet: keep the cache.
    }
  }

  /// Saves the owner's currency to their profile and this device.
  static Future<void> save(String code) async {
    if (!isValid(code)) throw ArgumentError('Choose a valid currency.');
    final user =
        SaasService.configured ? SaasService.client.auth.currentUser : null;
    if (user != null) {
      try {
        await SaasService.client
            .from('profiles')
            .update({'currency': code}).eq('user_id', user.id);
      } on PostgrestException catch (error) {
        if (['42703', 'PGRST204'].contains(error.code)) {
          throw StateError('Currency settings are not available yet. Ask the '
              'administrator to apply the latest database update.');
        }
        rethrow;
      }
    }
    await _cache(code);
    use(code);
  }

  static Future<void> _cache(String code) async {
    try {
      await (await SharedPreferences.getInstance()).setString(_cacheKey, code);
    } catch (_) {/* Browser storage may be unavailable. */}
  }

  /// "AED 1,250" without decimals when whole, otherwise "AED 1,250.50".
  /// Rounded to cents first, so a prorated 499.9999 (1000 / 30 * 15) shows
  /// as "AED 500". [decimals] always shows two decimal places.
  static String format(num value, {String? currency, bool decimals = false}) {
    final cents = (value * 100).round();
    final whole = NumberFormat('#,##0').format(cents.abs() ~/ 100);
    final sign = cents < 0 ? '-' : '';
    final rest = cents.abs() % 100;
    final text = rest == 0 && !decimals
        ? '$sign$whole'
        : '$sign$whole.${rest.toString().padLeft(2, '0')}';
    return '${currency ?? code} $text';
  }
}
