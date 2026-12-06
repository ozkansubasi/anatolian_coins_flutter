import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/analytics/app_analytics.dart';
import 'auth_repository.dart';
import 'resend_verification.dart';

class AuthState {
  final bool loading;
  final bool authenticated;
  final String? accessToken;
  final String? email;

  /// Auth0 `sub` claim — kalıcı kullanıcı kimliği (RevenueCat appUserID için)
  final String? userId;

  /// Görünen ad (Google girişinde ad-soyad; şifreli hesapta null)
  final String? name;

  const AuthState({
    required this.loading,
    required this.authenticated,
    this.accessToken,
    this.email,
    this.userId,
    this.name,
  });

  /// Şifreyle açılmış (Auth0 veritabanı) hesap mı? Şifre değiştirme yalnız
  /// bunlarda anlamlı; Google girişli hesabın şifresi yoktur.
  bool get isPasswordAccount => userId?.startsWith('auth0|') ?? false;

  /// "Apple ile giriş"le açılmış hesap mı (Auth0 `apple` bağlantısı)? Hesap
  /// silinirken Apple Kimliği bağlantısının ayrıca kaldırılabileceği söylenir.
  bool get isAppleAccount => userId?.startsWith('apple|') ?? false;

  AuthState copyWith({bool? loading, bool? authenticated, String? accessToken, String? email, String? userId, String? name}) =>
      AuthState(
        loading: loading ?? this.loading,
        authenticated: authenticated ?? this.authenticated,
        accessToken: accessToken ?? this.accessToken,
        email: email ?? this.email,
        userId: userId ?? this.userId,
        name: name ?? this.name,
      );
}

/// Giriş / kayıt olayının gideceği yer: [event] `login` ya da `sign_up`, [method] giriş yöntemi.
/// Sınamada sahtesi verilir; uygulamada Firebase Analytics'e gider.
typedef AuthEventSink = void Function(String event, String method);

void _sendAuthEventToAnalytics(String event, String method) {
  if (event == AuthController.eventSignUp) {
    AppAnalytics.instance.signUp(method);
  } else {
    AppAnalytics.instance.login(method);
  }
}

class AuthController extends StateNotifier<AuthState> {
  /// [signUpWithPassword] dönüşü: hesap açıldı ama e-posta doğrulanmadığı için
  /// sunucu girişi kabul etmiyor. Kayıt ekranı "e-postanı doğrula" panelini açar.
  static const signupVerifyEmail = 'signup_verify_email';

  /// GA4 önerilen olay adları. Bir girişte ikisinden yalnız biri gönderilir.
  static const eventLogin = 'login';
  static const eventSignUp = 'sign_up';

  final AuthRepository _repo;
  final AuthEventSink _events;

  AuthController(this._repo, {AuthEventSink? events})
      : _events = events ?? _sendAuthEventToAnalytics,
        super(const AuthState(loading: true, authenticated: false)) {
    _init();
  }

  /// Tarayıcılı giriş (Apple, Google, Auth0 sayfası): hesap bu girişle oluştuysa `sign_up`,
  /// var olan hesapla girildiyse `login` (Prime NT-261207-014055r5). Bu yollarda hesap ilk
  /// girişte açılır; e-posta ile kayıtta `sign_up` kayıt formunda gönderilir ve şifreli giriş
  /// hep `login`'dir. Olay girişi bekletmez; yoklama başarısızsa `login` gönderilir.
  Future<void> _logBrowserSignIn(AuthTokens tokens, String method) async {
    var created = false;
    try {
      created = await _repo.accountJustCreated(tokens);
    } catch (e) {
      debugPrint('! Yeni hesap yoklaması atlandı: $e');
    }
    _events(created ? eventSignUp : eventLogin, method);
  }

  AuthState _stateFromTokens(AuthTokens? t) => AuthState(
        loading: false,
        authenticated: t != null,
        accessToken: t?.accessToken,
        email: t?.email,
        userId: t?.sub,
        name: t?.displayName,
      );

  Future<void> _init() async {
    final t = await _repo.load();
    final fresh = await _repo.ensureFresh(t);
    state = _stateFromTokens(fresh);
  }

  /// Original signIn (browser-based Auth0 Universal Login)
  Future<void> signIn() async {
    debugPrint('🔵 AuthController.signIn() started');
    state = state.copyWith(loading: true);

    try {
      final t = await _repo.signIn();
      debugPrint('🔵 AuthController.signIn() returned: token=${t != null}');
      state = _stateFromTokens(t);
      if (t != null) unawaited(_logBrowserSignIn(t, 'auth0'));
    } catch (e) {
      // Hata yukarı gider ama giriş düğmeleri "yükleniyor"da takılı kalmaz.
      state = state.copyWith(loading: false);
      rethrow;
    }
  }

  /// Sign in with email/password (in-app, no browser)
  Future<String?> signInWithPassword(String email, String password) async {
    debugPrint('🔵 AuthController.signInWithPassword() started');
    state = state.copyWith(loading: true);

    try {
      final t = await _repo.signInWithPassword(email, password);
      state = _stateFromTokens(t);
      if (t != null) _events(eventLogin, 'password');
      return null; // Success, no error
    } on AuthException catch (e) {
      state = state.copyWith(loading: false);
      return e.message; // l10n anahtarı
    } catch (e) {
      debugPrint('signInWithPassword failed: $e');
      state = state.copyWith(loading: false);
      return 'login_failed';
    }
  }

  /// In-app signup: hesabı oluşturur, başarılıysa otomatik giriş yapar.
  ///
  /// Dönüş: null = başarı; aksi hâlde l10n anahtarı (signup_user_exists,
  /// signup_weak_password, signup_failed) — UI çevirip gösterir.
  /// [signupVerifyEmail]: hesap açıldı, e-posta doğrulanınca giriş yapılır.
  Future<String?> signUpWithPassword(String email, String password) async {
    debugPrint('🔵 AuthController.signUpWithPassword() started');
    state = state.copyWith(loading: true);

    try {
      await _repo.signUp(email, password);
      _events(eventSignUp, 'password');
      final t = await _repo.signInWithPassword(email, password);
      state = _stateFromTokens(t);
      return null;
    } on SignUpException catch (e) {
      state = state.copyWith(loading: false);
      return e.code;
    } on AuthException catch (e) {
      // Hesap oluştu ama otomatik giriş başarısız — kullanıcı login'den girer.
      state = state.copyWith(loading: false);
      if (e.message == 'login_email_not_verified') return signupVerifyEmail;
      return 'signup_login_failed';
    } catch (e) {
      state = state.copyWith(loading: false);
      return 'signup_failed';
    }
  }

  /// Sign in with social provider (Google, Apple - opens browser)
  Future<void> signInWithSocial(String connection) async {
    debugPrint('🔵 AuthController.signInWithSocial($connection) started');
    state = state.copyWith(loading: true);

    try {
      final t = await _repo.signInWithSocial(connection);
      state = _stateFromTokens(t);
      // Yöntem adı Auth0 bağlantısıdır (google-oauth2, apple); kişisel veri değil.
      if (t != null) unawaited(_logBrowserSignIn(t, connection));
    } catch (e) {
      state = state.copyWith(loading: false);
      rethrow;
    }
  }

  Future<void> signOut() async {
    state = state.copyWith(loading: true);
    await _repo.signOut();
    state = const AuthState(loading: false, authenticated: false, accessToken: null);
  }

  /// Oturum sunucu tarafında geçersiz (401 + refresh başarısız).
  /// Browser logout açmadan yalnızca lokal oturumu kapatır.
  Future<void> sessionExpired() async {
    debugPrint('⚠️ AuthController.sessionExpired() — clearing local session');
    await signOutLocally();
  }

  /// Yalnız bu cihazdaki oturumu kapatır: saklı belirteçler (`auth_tokens`)
  /// silinir, tarayıcıda Auth0 çıkış penceresi AÇILMAZ. Hesap silindikten sonra
  /// da kullanılır — Auth0 kullanıcısı artık yok, çıkış sayfasına gerek yok.
  /// Kurulum kimliği ve dil tercihi aynı depoda durur ama ayrı anahtarlardır;
  /// dokunulmaz.
  Future<void> signOutLocally() async {
    await _repo.save(null);
    state = const AuthState(loading: false, authenticated: false, accessToken: null);
  }

  /// Şifre değiştirme bağlantısını e-postaya gönderir (bkz. AuthRepository).
  Future<bool> requestPasswordReset(String email) => _repo.requestPasswordReset(email);

  /// A23 — doğrulama iletisini yeniden gönderir; oturum durumu değişmez.
  /// Yanlış şifre gibi hatalar `failed` + l10n anahtarı olarak döner.
  Future<ResendVerificationResult> resendVerificationEmail(String email, String password) async {
    try {
      return await _repo.resendVerificationEmail(email, password);
    } on AuthException catch (e) {
      return ResendVerificationResult.failed(errorKey: e.message);
    } catch (e) {
      debugPrint('resendVerificationEmail failed: $e');
      return const ResendVerificationResult.failed();
    }
  }

  Future<String?> getValidAccessToken() async {
    final t = await _repo.load();
    final fresh = await _repo.ensureFresh(t);
    if (fresh != null && fresh.accessToken != state.accessToken) {
      state = state.copyWith(authenticated: true, accessToken: fresh.accessToken, email: fresh.email, userId: fresh.sub);
    }
    return fresh?.accessToken;
  }

  /// 401 sonrası: süreye bakmadan yenilemeyi zorlar.
  /// Yenileme başarısızsa null döner (oturum ölü demektir).
  Future<String?> forceRefreshToken() async {
    final t = await _repo.load();
    final fresh = await _repo.ensureFresh(t, force: true);
    if (fresh != null && fresh.accessToken != state.accessToken) {
      state = state.copyWith(authenticated: true, accessToken: fresh.accessToken, email: fresh.email, userId: fresh.sub);
    }
    return fresh?.accessToken;
  }
}

final authControllerProvider = StateNotifierProvider<AuthController, AuthState>((ref) {
  return AuthController(AuthRepository());
});
