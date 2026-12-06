// Açılış dili telefonun diline göre seçilir (M56, 7 Ara 2026).
//
// Önce: uygulama telefonun dilini okumuyordu. İlk açılışta herkese Türkçe geliyor, dil yalnız
// Ayarlar'dan elle değişiyordu; giriş (Auth0) sayfası da seçim yoksa Türkçe açılıyordu.
// Kural: saklanan seçim > telefonun dil sırasında desteklenen ilk dil > İngilizce.

import 'package:flutter/material.dart';
import 'package:flutter_appauth/flutter_appauth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anatolian_coins/main.dart';
import 'package:anatolian_coins/src/auth/auth_repository.dart';
import 'package:anatolian_coins/src/core/device_language.dart';
import 'package:anatolian_coins/src/core/locale_provider.dart';
import 'package:anatolian_coins/src/features/settings/settings_provider.dart';
import 'package:anatolian_coins/src/l10n/app_localizations.dart';

const _tr = Locale('tr', 'TR');
const _enUs = Locale('en', 'US');
const _enGb = Locale('en', 'GB');
const _de = Locale('de', 'DE');
const _fr = Locale('fr', 'FR');

/// Açılıştaki depo okumasının bitmesini bekler.
Future<void> _settle() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

/// Giriş sayfasını açmaz; gönderilen isteği saklar.
class _RecordingAppAuth extends FlutterAppAuth {
  AuthorizationTokenRequest? last;

  @override
  Future<AuthorizationTokenResponse?> authorizeAndExchangeCode(
      AuthorizationTokenRequest request) async {
    last = request;
    return null;
  }
}

void main() {
  group('resolveDeviceLocale: telefonun dil sırasından uygulama dili', () {
    test('Türkçe telefon → Türkçe', () {
      expect(resolveDeviceLocale(const [_tr]), const Locale('tr', ''));
      expect(resolveDeviceLocale(const [Locale('tr')]).languageCode, 'tr');
    });

    test('İngilizce telefon → İngilizce (ülke fark etmez)', () {
      expect(resolveDeviceLocale(const [_enUs]), const Locale('en', ''));
      expect(resolveDeviceLocale(const [_enGb]).languageCode, 'en');
    });

    test('desteklenmeyen dil → İngilizce', () {
      for (final locale in const [_de, _fr, Locale('ar'), Locale('ru', 'RU'), Locale('el', 'GR')]) {
        expect(resolveDeviceLocale([locale]).languageCode, 'en', reason: '$locale');
      }
      expect(
        resolveDeviceLocale(
            const [Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans', countryCode: 'CN')]).languageCode,
        'en',
      );
    });

    test('birden çok dil: sırada desteklenen İLK dil', () {
      expect(resolveDeviceLocale(const [_de, _tr]).languageCode, 'tr');
      expect(resolveDeviceLocale(const [_de, _enGb, _tr]).languageCode, 'en');
      expect(resolveDeviceLocale(const [_de, _tr, _enUs]).languageCode, 'tr');
      expect(resolveDeviceLocale(const [_enUs, _tr]).languageCode, 'en');
      expect(resolveDeviceLocale(const [_tr, _enUs]).languageCode, 'tr');
      expect(resolveDeviceLocale(const [_de, _fr]).languageCode, 'en');
    });

    test('dil sırası boş ya da belirsizse İngilizce', () {
      expect(resolveDeviceLocale(const []).languageCode, 'en');
      expect(resolveDeviceLocale(const [Locale('und')]).languageCode, 'en');
    });

    test('ülke ve yazı ekleri sonucu değiştirmez; sonuç yalnız dil kodudur', () {
      final cyprus = resolveDeviceLocale(const [Locale('tr', 'CY')]);
      expect(cyprus.languageCode, 'tr');
      expect(cyprus.countryCode, anyOf(isNull, isEmpty));
      expect(resolveDeviceLocale(const [Locale('TR', 'TR')]).languageCode, 'tr');
    });

    test('yedek dil desteklenen diller arasında', () {
      expect(isSupportedLanguage(AppLocalizations.fallbackLanguage), isTrue);
      expect(isSupportedLanguage('tr'), isTrue);
      expect(isSupportedLanguage('de'), isFalse);
      expect(isSupportedLanguage(null), isFalse);
    });
  });

  group('effectiveLanguageCode: saklanan seçim önce gelir', () {
    test('saklanan seçim telefonun dilinden bağımsız geçerlidir', () {
      expect(effectiveLanguageCode('tr', const [_enUs]), 'tr');
      expect(effectiveLanguageCode('en', const [_tr]), 'en');
    });

    test('seçim yoksa ya da geçersizse telefonun dili', () {
      expect(effectiveLanguageCode(null, const [_tr]), 'tr');
      expect(effectiveLanguageCode(null, const [_de]), 'en');
      expect(effectiveLanguageCode('', const [_tr]), 'tr');
      expect(effectiveLanguageCode('de', const [_tr]), 'tr');
    });
  });

  group('LocaleNotifier: uygulamanın dili', () {
    LocaleNotifier open(List<Locale> device) {
      final notifier = LocaleNotifier(deviceLocales: () => device);
      addTearDown(notifier.dispose);
      return notifier;
    }

    test('seçim yokken ilk kareden itibaren telefonun dili', () async {
      FlutterSecureStorage.setMockInitialValues({});

      final german = open(const [_de]);
      expect(german.state.languageCode, 'en'); // depo okunmadan önce de Türkçe değil
      await _settle();
      expect(german.state.languageCode, 'en');

      final turkish = open(const [_tr]);
      expect(turkish.state.languageCode, 'tr');
      await _settle();
      expect(turkish.state.languageCode, 'tr');

      final english = open(const [_enUs]);
      await _settle();
      expect(english.state.languageCode, 'en');
    });

    test('saklanan seçim telefonun dilinden önce gelir', () async {
      FlutterSecureStorage.setMockInitialValues({'app_locale': 'tr'});
      final notifier = open(const [_enUs]);
      await _settle();
      expect(notifier.state.languageCode, 'tr');

      FlutterSecureStorage.setMockInitialValues({'app_locale': 'en'});
      final other = open(const [_tr]);
      await _settle();
      expect(other.state.languageCode, 'en');
    });

    test('Ayarlar\'daki seçim saklanır ve sonraki açılışta geçerlidir', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final first = open(const [_enUs]);
      await _settle();
      await first.setLocale(const Locale('tr', ''));
      expect(first.state.languageCode, 'tr');
      expect(await const FlutterSecureStorage().read(key: 'app_locale'), 'tr');

      final second = open(const [_enUs]);
      await _settle();
      expect(second.state.languageCode, 'tr');
    });

    test('seçim yokken hiçbir şey saklanmaz (telefonun dili değişirse uygulama izler)', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final notifier = open(const [_de]);
      await _settle();
      expect(notifier.state.languageCode, 'en');
      expect(await const FlutterSecureStorage().read(key: 'app_locale'), isNull);

      final afterLanguageChange = open(const [_tr]);
      await _settle();
      expect(afterLanguageChange.state.languageCode, 'tr');
    });

    test('dil sırası geç gelirse depo okumasından sonra düzelir', () async {
      FlutterSecureStorage.setMockInitialValues({});
      var calls = 0;
      final notifier = LocaleNotifier(deviceLocales: () => calls++ == 0 ? const [] : const [_tr]);
      addTearDown(notifier.dispose);
      expect(notifier.state.languageCode, 'en');
      await _settle();
      expect(notifier.state.languageCode, 'tr');
    });

    test('açılış okuması sürerken yapılan seçim ezilmez', () async {
      FlutterSecureStorage.setMockInitialValues({'app_locale': 'en'});
      final notifier = open(const [_enUs]);
      await notifier.setLocale(const Locale('tr', ''));
      await _settle();
      expect(notifier.state.languageCode, 'tr');
    });

    test('desteklenmeyen saklı değer yok sayılır', () async {
      FlutterSecureStorage.setMockInitialValues({'app_locale': 'de'});
      final notifier = open(const [_tr]);
      await _settle();
      expect(notifier.state.languageCode, 'tr');
    });
  });

  group('giriş sayfasının dili (Auth0 ui_locales) arayüzle aynı kuralı izler', () {
    Future<String?> uiLocales(List<Locale> device) async {
      final appAuth = _RecordingAppAuth();
      final repository = AuthRepository(appAuth: appAuth, deviceLocales: () => device);
      await repository.signIn();
      return appAuth.last?.additionalParameters?['ui_locales'];
    }

    test('seçim yokken telefonun dili', () async {
      FlutterSecureStorage.setMockInitialValues({});
      expect(await uiLocales(const [_tr]), 'tr');
      expect(await uiLocales(const [_enUs]), 'en');
      expect(await uiLocales(const [_de]), 'en');
      expect(await uiLocales(const [_de, _tr]), 'tr');
    });

    test('saklanan seçim telefonun dilinden önce gelir', () async {
      FlutterSecureStorage.setMockInitialValues({'app_locale': 'tr'});
      expect(await uiLocales(const [_enUs]), 'tr');

      FlutterSecureStorage.setMockInitialValues({'app_locale': 'en'});
      expect(await uiLocales(const [_tr]), 'en');
    });
  });

  group('uygulama kökü', () {
    Future<Locale?> appLocale(WidgetTester tester, List<Locale> device) async {
      FlutterSecureStorage.setMockInitialValues({});
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            localeProvider.overrideWith((ref) => LocaleNotifier(deviceLocales: () => device)),
          ],
          child: const AnatolianCoinsApp(),
        ),
      );
      return tester.widget<MaterialApp>(find.byType(MaterialApp)).locale;
    }

    testWidgets('Almanca telefonda uygulama İngilizce açılır', (tester) async {
      expect((await appLocale(tester, const [_de]))?.languageCode, 'en');
    });

    testWidgets('Türkçe telefonda uygulama Türkçe açılır', (tester) async {
      expect((await appLocale(tester, const [_tr]))?.languageCode, 'tr');
    });
  });
}
