import 'dart:ui' show Locale, PlatformDispatcher;

import '../l10n/app_localizations.dart';

/// Açılış dili (M56, 7 Ara 2026).
///
/// Uygulama önceden telefonun dilini okumuyordu: ilk açılışta herkese Türkçe
/// geliyor, dil yalnız Ayarlar'dan elle değişiyordu. Kural artık şu:
///
/// 1. Kullanıcı Ayarlar'da bir dil seçip sakladıysa o dil geçerlidir.
/// 2. Seçim yoksa telefonun dil sırasında uygulamanın desteklediği İLK dil.
/// 3. Hiçbiri desteklenmiyorsa İngilizce ([AppLocalizations.fallbackLanguage]).
///
/// Örnek (telefonun dil sırası → uygulama): `[tr]` → tr · `[en]` → en ·
/// `[de]` → en · `[de, tr]` → tr · `[de, en, tr]` → en.
///
/// iOS, uygulamanın kendi metinleri (izin pencereleri) için aynı sırayı izler;
/// böylece izin penceresi ile arayüz aynı dilde çıkar. Giriş (Auth0) sayfası da
/// bu kuralı kullanır (`AuthRepository`), arayüzle giriş sayfası ayrışmaz.

/// Telefonun dil sırası: kullanıcının sistem ayarlarında seçtiği diller, tercih sırasıyla.
List<Locale> systemLocales() => PlatformDispatcher.instance.locales;

/// [code] uygulamanın desteklediği bir dil mi (`assets/l10n/<dil>.json` var mı)?
bool isSupportedLanguage(String? code) =>
    code != null && AppLocalizations.supportedLocales.any((l) => l.languageCode == code);

/// Telefonun dil sırasından uygulama dilini seçer (yukarıdaki 2. ve 3. madde).
Locale resolveDeviceLocale(List<Locale> deviceLocales) {
  for (final locale in deviceLocales) {
    final code = locale.languageCode.toLowerCase();
    if (isSupportedLanguage(code)) return Locale(code, '');
  }
  return const Locale(AppLocalizations.fallbackLanguage, '');
}

/// Geçerli dil kodu: saklanan seçim ([saved]) geçerliyse o, değilse telefonun
/// diline göre ([resolveDeviceLocale]).
String effectiveLanguageCode(String? saved, List<Locale> deviceLocales) =>
    isSupportedLanguage(saved) ? saved! : resolveDeviceLocale(deviceLocales).languageCode;
