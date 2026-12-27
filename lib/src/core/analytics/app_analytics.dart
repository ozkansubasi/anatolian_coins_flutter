import 'dart:async';
import 'dart:io' show Platform;

import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../revenuecat_service.dart';

/// Kullanıcının analitik onayı.
enum AnalyticsConsent { unknown, granted, denied }

/// Firebase'i başlatıp Analytics örneğini döndürür (sınamada sahtesi verilir).
typedef FirebaseStarter = Future<FirebaseAnalytics?> Function(FirebaseOptions options);

/// Firebase Analytics (GA4 uygulama akışları) — Prime NT-261112-01321879 / -015431th.
///
/// Kurallar (kullanıcı kararları, 12 Kas 2026):
/// - Onay HERKESE ilk açılışta sorulur (KVKK + AEA/UK/CH).
/// - Onaydan önce HİÇ veri gitmez (Consent Mode "temel"): native tarafta toplama
///   kapalı başlar (AndroidManifest / Info.plist), yalnız onayla açılır.
/// - Onay = analytics_storage + ad_storage + ad_user_data (iOS'ta yalnız analytics_storage,
///   14 Kas kararı, bkz. [consentSignals]); ad_personalization HEP kapalı
///   (yeniden hedefleme yok; "reklam yok, veri satılmaz" sözü).
/// - Reklam kimliği yok: Android AD_ID izni manifestten silinir, iOS'ta IDFA/ATT yok.
/// - Olaylarda kişisel veri, fotoğraf, serbest metin YOK.
///
/// Firebase yapılandırması depoda değil (depo herkese açık): `env/firebase.json`
/// (`--dart-define-from-file`, kaynak Drive OTURUM/numistr_firebase/firebase.json).
/// Dosya verilmeyen derlemede (dev) Firebase hiç başlamaz, onay da sorulmaz.
///
/// Firebase YALNIZ ONAYLA BAŞLAR (13 Kas 2026, iOS simülatör bulgusu): toplama kapalıyken
/// bile Firebase başlar başlamaz Analytics paketi Firebase Installations sunucusuna kurulum
/// kimliği kaydı gönderiyordu (genel `FirebaseDataCollectionDefaultEnabled` anahtarı da
/// durdurmadı). Onay yoksa ya da reddedildiyse `Firebase.initializeApp` hiç çağrılmaz;
/// Android'de kendiliğinden başlatan `FirebaseInitProvider` manifestten silindi.
class AppAnalytics {
  AppAnalytics._(this._prefs, this._options, this._starter);

  /// Uygulama genelinde tek örnek; `init` öncesi ve Firebase yokken her çağrı boşa düşer.
  static AppAnalytics instance = AppAnalytics._(null, null, _startFirebase);

  static const consentPrefKey = 'analytics_consent_v1';

  final SharedPreferences? _prefs;
  final FirebaseOptions? _options;
  final FirebaseStarter _starter;
  FirebaseAnalytics? _fa;
  bool _started = false;
  String? _lastScreen;

  /// Firebase bu derlemede yapılandırılmış mı? (Onay penceresi ve ayar anahtarı buna bakar;
  /// Firebase'in başlamış olması onaya bağlıdır.)
  bool get isAvailable => _options != null;

  /// Firebase bu oturumda başlatıldı mı (yalnız onaydan sonra).
  @visibleForTesting
  bool get started => _started;

  AnalyticsConsent get consent {
    switch (_prefs?.getString(consentPrefKey)) {
      case 'granted':
        return AnalyticsConsent.granted;
      case 'denied':
        return AnalyticsConsent.denied;
      default:
        return AnalyticsConsent.unknown;
    }
  }

  bool get _canLog => _fa != null && consent == AnalyticsConsent.granted;

  /// [options] ve [starter] yalnız sınama içindir; uygulamada `env/firebase.json`
  /// değerleri ve gerçek Firebase başlatıcısı kullanılır.
  static Future<AppAnalytics> init(
    SharedPreferences prefs, {
    FirebaseOptions? options,
    FirebaseStarter? starter,
  }) async {
    final service = AppAnalytics._(
      prefs,
      options ?? FirebaseEnv.currentPlatformOptions(),
      starter ?? _startFirebase,
    );
    if (!service.isAvailable) {
      debugPrint('ℹ️ [Analytics] env/firebase.json verilmedi — analitik kapalı');
    } else if (service.consent == AnalyticsConsent.granted) {
      await service._ensureStarted();
      await service._apply(resetOnDeny: false);
    }
    instance = service;
    return service;
  }

  static Future<FirebaseAnalytics?> _startFirebase(FirebaseOptions options) async {
    try {
      await Firebase.initializeApp(options: options);
    } on FirebaseException catch (e) {
      // Varsayılan uygulama yerelde zaten başlamışsa (eski kurulum) aynı ayarlarla onu kullan.
      if (e.code != 'duplicate-app') rethrow;
      Firebase.app();
    }
    return FirebaseAnalytics.instance;
  }

  /// Firebase'i bir kez başlatır (oturumda tek deneme); yalnız onay varken çağrılır.
  Future<void> _ensureStarted() async {
    final options = _options;
    if (_started || options == null) return;
    _started = true;
    try {
      _fa = await _starter(options);
    } catch (e) {
      debugPrint('⚠️ [Analytics] Firebase başlatılamadı: $e');
      _fa = null;
    }
  }

  Future<void> setConsent(bool granted) async {
    final wasGranted = consent == AnalyticsConsent.granted;
    await _prefs?.setString(consentPrefKey, granted ? 'granted' : 'denied');
    if (granted) await _ensureStarted();
    // Geri çekilirse cihazdaki uygulama örneği kimliği de silinir. Hiç başlamamışsa
    // (_fa yok) yapılacak bir şey yok: Firebase'e hiçbir şey gitmedi.
    await _apply(resetOnDeny: wasGranted && !granted);
  }

  /// Onay → Firebase onay sinyalleri. `ad_personalization` her yerde hep kapalı.
  ///
  /// iOS'ta reklam sinyalleri de HEP kapalı (kullanıcı kararı 14 Kas 2026): uygulamada ATT yok;
  /// Apple Geliştirici Sözleşmesi (LYL262 §3.3.3(E)) ve Apple Ads Koşulları (6(r)) izlemeyi ATT
  /// iznine bağlıyor, ATT'siz kullanıcı düzeyinde reklam ölçümü (`ad_user_data`) "izleme"
  /// sayılabilir. iOS'ta yalnız kullanım istatistiği (analytics_storage) gider; App Store
  /// beyanı "izleme için kullanılmaz". Android'de onayla reklam ölçümü açık kalır.
  @visibleForTesting
  static ({bool analytics, bool ads, bool personalization}) consentSignals(
          {required bool granted, required bool ios}) =>
      (analytics: granted, ads: granted && !ios, personalization: false);

  Future<void> _apply({required bool resetOnDeny}) async {
    final fa = _fa;
    if (fa == null) return;
    final granted = consent == AnalyticsConsent.granted;
    final signals = consentSignals(granted: granted, ios: !kIsWeb && Platform.isIOS);
    try {
      await fa.setConsent(
        analyticsStorageConsentGranted: signals.analytics,
        adStorageConsentGranted: signals.ads,
        adUserDataConsentGranted: signals.ads,
        adPersonalizationSignalsConsentGranted: signals.personalization,
      );
      await fa.setAnalyticsCollectionEnabled(granted);
      if (resetOnDeny) await fa.resetAnalyticsData();
    } catch (e) {
      debugPrint('⚠️ [Analytics] onay uygulanamadı: $e');
    }
  }

  Future<void> _log(String name, [Map<String, Object>? params]) async {
    if (!_canLog) return;
    try {
      await _fa!.logEvent(name: name, parameters: params);
    } catch (e) {
      debugPrint('⚠️ [Analytics] $name gönderilemedi: $e');
    }
  }

  /// Ekran adı: GoRouter kalıbı (`/variant/:id`), kimlik değil. Ardışık tekrar atılır.
  Future<void> screenView(String screenName) async {
    if (!_canLog || screenName.isEmpty || screenName == _lastScreen) return;
    _lastScreen = screenName;
    try {
      await _fa!.logScreenView(screenName: screenName, screenClass: 'Flutter');
    } catch (_) {}
  }

  /// Tanıma tamamlandı. Fotoğraf ya da benzerlik değerinin kendisi gitmez; yalnız kova.
  Future<void> recognitionComplete({
    required int candidateCount,
    required bool noMatch,
    required bool uncertain,
    required int sides,
    required bool modernCoin,
    String worldCoin = 'no', // M52 (ADR-014): named | possible | no — başka ülkenin güncel parası
    double? topConfidence,
  }) =>
      _log('recognition_complete', {
        'candidate_count': candidateCount,
        'no_match': noMatch ? 'yes' : 'no',
        'uncertain': uncertain ? 'yes' : 'no',
        'sides': sides,
        'modern_coin': modernCoin ? 'yes' : 'no',
        'world_coin': worldCoin,
        'score_bucket': scoreBucket(topConfidence),
      });

  Future<void> login(String method) async {
    if (!_canLog) return;
    try {
      await _fa!.logLogin(loginMethod: method);
    } catch (_) {}
  }

  Future<void> signUp(String method) async {
    if (!_canLog) return;
    try {
      await _fa!.logSignUp(signUpMethod: method);
    } catch (_) {}
  }

  /// Sikke ayrıntısı (katalog kimliği kişisel veri değildir).
  Future<void> viewItem(int variantId) async {
    if (!_canLog) return;
    try {
      await _fa!.logViewItem(
        items: [AnalyticsEventItem(itemId: '$variantId', itemCategory: 'coin')],
      );
    } catch (_) {}
  }

  /// Blog yazısı açıldı.
  Future<void> selectArticle(int articleId) async {
    if (!_canLog) return;
    try {
      await _fa!.logSelectContent(contentType: 'article', itemId: '$articleId');
    } catch (_) {}
  }

  /// Hikâye bağlantısına dokunuldu (28 Kas 2026): hangi yüzeyin yazıya taşıdığını ölçer.
  /// [source]: `sikke` (Kaynak sekmesi) · `harita` (bilgi ekranı) · `gunun_hikayesi` (ana sayfa) ·
  /// `hikaye_sikkesi` (günün hikâyesi kartındaki sikke) · `tum_hikayeler` (liste) · `hikaye_karti` ve
  /// `hikaye_karti_sikke` (son karttan yazıya / sikkeye geçiş, M62). Yazının açılışı ayrıca `select_content` olarak düşer.
  Future<void> storyOpen({required int id, required String source}) =>
      _log('story_open', {'kaynak': source, 'item_id': '$id'});

  /// Hikâye kartlarında son karta ulaşıldı (M62); açılış başına bir kez.
  Future<void> storyComplete(int articleId) => _log('story_complete', {'item_id': '$articleId'});

  /// Asistana soru soruldu; sorunun metni GİTMEZ.
  Future<void> assistantQuestion(String lang) => _log('assistant_question', {'lang': lang});

  /// Pro abonelik başladı (RevenueCat satın alması başarılı).
  /// Play/StoreKit'in kendiliğinden `in_app_purchase` olayından farklı ad: dönüşüm
  /// olarak yalnız `purchase` işaretlenir, çift sayım olmaz.
  Future<void> purchase({
    required String productId,
    required double value,
    required String currency,
  }) async {
    if (!_canLog) return;
    try {
      await _fa!.logPurchase(
        currency: currency,
        value: value,
        items: [AnalyticsEventItem(itemId: productId, itemCategory: 'subscription')],
      );
    } catch (_) {}
  }

  /// Benzerlik değerini (sunucuda 0–1) kaba kovaya çevirir; değerin kendisi gitmez.
  @visibleForTesting
  static String scoreBucket(double? confidence) {
    if (confidence == null) return 'none';
    final pct = confidence * 100;
    if (pct < 40) return '0-40';
    if (pct < 60) return '40-60';
    if (pct < 80) return '60-80';
    return '80-100';
  }
}

/// `--dart-define-from-file=env/firebase.json` değerleri.
class FirebaseEnv {
  static const projectId = String.fromEnvironment('FIREBASE_PROJECT_ID');
  static const senderId = String.fromEnvironment('FIREBASE_SENDER_ID');
  static const storageBucket = String.fromEnvironment('FIREBASE_STORAGE_BUCKET');
  static const androidAppId = String.fromEnvironment('FIREBASE_ANDROID_APP_ID');
  static const androidApiKey = String.fromEnvironment('FIREBASE_ANDROID_API_KEY');
  static const iosAppId = String.fromEnvironment('FIREBASE_IOS_APP_ID');
  static const iosApiKey = String.fromEnvironment('FIREBASE_IOS_API_KEY');
  static const iosBundleId = String.fromEnvironment('FIREBASE_IOS_BUNDLE_ID');

  static FirebaseOptions? currentPlatformOptions() {
    if (kIsWeb || projectId.isEmpty || senderId.isEmpty) return null;
    if (Platform.isAndroid && androidAppId.isNotEmpty && androidApiKey.isNotEmpty) {
      return FirebaseOptions(
        apiKey: androidApiKey,
        appId: androidAppId,
        messagingSenderId: senderId,
        projectId: projectId,
        storageBucket: storageBucket.isEmpty ? null : storageBucket,
      );
    }
    if (Platform.isIOS && iosAppId.isNotEmpty && iosApiKey.isNotEmpty) {
      return FirebaseOptions(
        apiKey: iosApiKey,
        appId: iosAppId,
        messagingSenderId: senderId,
        projectId: projectId,
        storageBucket: storageBucket.isEmpty ? null : storageBucket,
        iosBundleId: iosBundleId.isEmpty ? null : iosBundleId,
      );
    }
    return null;
  }
}

/// Arayüz için onay durumu (ayarlardaki anahtar + ilk açılış penceresi).
class AnalyticsConsentNotifier extends StateNotifier<AnalyticsConsent> {
  AnalyticsConsentNotifier() : super(AppAnalytics.instance.consent);

  Future<void> set(bool granted) async {
    await AppAnalytics.instance.setConsent(granted);
    state = AppAnalytics.instance.consent;
    // Apple Ads atfı da aynı izne bağlı (iOS): izin verildiği an açılır.
    if (granted) {
      unawaited(RevenueCatService().enableAppleAdsAttribution(consentGranted: true));
    }
  }
}

final analyticsConsentProvider =
    StateNotifierProvider<AnalyticsConsentNotifier, AnalyticsConsent>(
  (ref) => AnalyticsConsentNotifier(),
);
