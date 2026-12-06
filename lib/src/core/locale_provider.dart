import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'device_language.dart';

/// Locale state notifier for managing app language
///
/// Açılış dili telefonun dil sırasından gelir; kullanıcının Ayarlar'da seçip
/// sakladığı dil varsa o geçerlidir (kural: `device_language.dart`, M56).
class LocaleNotifier extends StateNotifier<Locale> {
  static const _storage = FlutterSecureStorage();
  static const _key = 'app_locale';

  /// [deviceLocales] telefonun dil sırasını verir; testte sahtesi geçilir.
  LocaleNotifier({List<Locale> Function() deviceLocales = systemLocales})
      : _deviceLocales = deviceLocales,
        super(resolveDeviceLocale(deviceLocales())) {
    _loadLocale();
  }

  final List<Locale> Function() _deviceLocales;

  /// Kullanıcı bu oturumda dil seçti mi? Seçtiyse süren açılış okuması onu ezmez.
  bool _choseThisSession = false;

  /// Load saved locale from storage
  Future<void> _loadLocale() async {
    String? savedLocale;
    try {
      savedLocale = await _storage.read(key: _key);
    } catch (e) {
      debugPrint('Failed to load locale: $e');
    }
    if (!mounted || _choseThisSession) return;
    if (isSupportedLanguage(savedLocale)) {
      state = Locale(savedLocale!, '');
      return;
    }
    // Kayıtlı seçim yok: telefonun dili bir kez daha okunur. İlk okuma, motor dil
    // sırasını göndermeden yapıldıysa (boş liste → İngilizce) burada düzelir.
    final resolved = resolveDeviceLocale(_deviceLocales());
    if (resolved != state) state = resolved;
  }

  /// Change app locale and persist to storage
  Future<void> setLocale(Locale locale) async {
    _choseThisSession = true;
    state = locale;
    try {
      await _storage.write(key: _key, value: locale.languageCode);
    } catch (e) {
      debugPrint('Failed to save locale: $e');
    }
  }
}

/// Provider for app locale state
final localeProvider = StateNotifierProvider<LocaleNotifier, Locale>((ref) {
  return LocaleNotifier();
});
