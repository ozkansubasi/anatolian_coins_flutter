// GA4 `sign_up` / `login` ayrımı ve Apple Ads atfı kapısı (Prime NT-261207-014055r5, 7 Ara 2026).
//
// Önce: Apple / Google ile ilk girişte hesap açılsa da `login` gönderiliyordu; GA4'te uygulamadan
// hiç `sign_up` yoktu. Kural: hesap bu girişle oluştuysa `sign_up`, var olan hesapla girildiyse
// `login`; aynı girişte ikisi birden gönderilmez. E-posta ile kayıtta `sign_up` kayıt formunda gider.

import 'dart:io' show HttpDate;
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:anatolian_coins/src/auth/auth_controller.dart';
import 'package:anatolian_coins/src/auth/auth_repository.dart';
import 'package:anatolian_coins/src/core/revenuecat_service.dart';

/// `/user/profile` isteğine hazır yanıt verir; istekleri saklar.
class _ProfileAdapter implements HttpClientAdapter {
  _ProfileAdapter(this._respond);

  final ResponseBody Function(RequestOptions options) _respond;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
      RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    requests.add(options);
    return _respond(options);
  }

  @override
  void close({bool force = false}) {}
}

final _serverNow = DateTime.utc(2026, 12, 7, 10, 0, 0);

String _sql(DateTime utc) =>
    '${utc.year.toString().padLeft(4, '0')}-${utc.month.toString().padLeft(2, '0')}-${utc.day.toString().padLeft(2, '0')} '
    '${utc.hour.toString().padLeft(2, '0')}:${utc.minute.toString().padLeft(2, '0')}:${utc.second.toString().padLeft(2, '0')}';

ResponseBody _profile({
  required String? registered,
  int status = 200,
  bool withDate = true,
  String? rawBody,
}) =>
    ResponseBody.fromString(
      rawBody ??
          '{"data":{"id":947,"subscription":{"type":"free","is_pro":false},'
              '"registered":${registered == null ? 'null' : '"$registered"'},"last_visit":null}}',
      status,
      headers: {
        'content-type': ['application/json; charset=utf-8'],
        if (withDate) 'date': [HttpDate.format(_serverNow)],
      },
    );

final _tokens = AuthTokens(accessToken: 'erisim-belirteci', sub: 'apple|001');

/// [accountJustCreated] sonucunu hazır veren depo; giriş çağrıları belirteç döndürür.
class _FakeRepo implements AuthRepository {
  _FakeRepo({required this.created, this.checkThrows = false});

  final bool created;
  final bool checkThrows;
  int checks = 0;

  @override
  Future<AuthTokens?> load() async => null;

  @override
  Future<AuthTokens?> ensureFresh(AuthTokens? current, {bool force = false}) async => current;

  @override
  Future<AuthTokens?> signIn() async => _tokens;

  @override
  Future<AuthTokens?> signInWithSocial(String connection) async => _tokens;

  @override
  Future<AuthTokens?> signInWithPassword(String email, String password) async =>
      AuthTokens(accessToken: 'tok', email: email, sub: 'auth0|x');

  @override
  Future<void> signUp(String email, String password) async {}

  @override
  Future<bool> accountJustCreated(AuthTokens tokens) async {
    checks++;
    if (checkThrows) throw Exception('ağ yok');
    return created;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _settle() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  group('isRecentRegistration: kayıt tarihi sunucu saatine göre yeni mi', () {
    bool recent(Duration age) => AuthRepository.isRecentRegistration(
          registered: _serverNow.subtract(age),
          serverNow: _serverNow,
          window: AuthRepository.newAccountWindow,
        );

    test('az önce açılan hesap yenidir', () {
      expect(recent(Duration.zero), isTrue);
      expect(recent(const Duration(seconds: 5)), isTrue);
      expect(recent(const Duration(minutes: 2)), isTrue);
    });

    test('pencereden eski hesap yeni değildir', () {
      expect(recent(const Duration(minutes: 2, seconds: 1)), isFalse);
      expect(recent(const Duration(hours: 1)), isFalse);
      expect(recent(const Duration(days: 400)), isFalse);
    });

    test('saat kayması: birkaç saniye ileri tarih yeni sayılır, çok ileri tarih sayılmaz', () {
      expect(recent(const Duration(seconds: -3)), isTrue);
      expect(recent(const Duration(minutes: -10)), isFalse);
    });

    test('tarihlerden biri yoksa yeni değildir', () {
      expect(
        AuthRepository.isRecentRegistration(
            registered: null, serverNow: _serverNow, window: AuthRepository.newAccountWindow),
        isFalse,
      );
      expect(
        AuthRepository.isRecentRegistration(
            registered: _serverNow, serverNow: null, window: AuthRepository.newAccountWindow),
        isFalse,
      );
    });
  });

  group('yanıt okuma', () {
    test('registered alanı UTC olarak okunur', () {
      expect(
        AuthRepository.parseRegistered('{"data":{"registered":"2026-12-07 09:59:55"}}'),
        DateTime.utc(2026, 12, 7, 9, 59, 55),
      );
    });

    test('eksik, boş ya da bozuk gövde null döner', () {
      expect(AuthRepository.parseRegistered(null), isNull);
      expect(AuthRepository.parseRegistered(''), isNull);
      expect(AuthRepository.parseRegistered('{"data":{}}'), isNull);
      expect(AuthRepository.parseRegistered('{"data":{"registered":null}}'), isNull);
      expect(AuthRepository.parseRegistered('{"data":{"registered":"dün"}}'), isNull);
      expect(AuthRepository.parseRegistered('<html>hata</html>'), isNull);
      expect(AuthRepository.parseRegistered('[1,2]'), isNull);
    });

    test('Date başlığı okunur; yoksa ya da bozuksa null', () {
      expect(AuthRepository.parseServerDate(HttpDate.format(_serverNow)), _serverNow);
      expect(AuthRepository.parseServerDate(null), isNull);
      expect(AuthRepository.parseServerDate(''), isNull);
      expect(AuthRepository.parseServerDate('bugün'), isNull);
    });
  });

  group('accountJustCreated: sunucuya sorar', () {
    Future<({bool created, _ProfileAdapter adapter})> ask(ResponseBody Function(RequestOptions) respond) async {
      final adapter = _ProfileAdapter(respond);
      final dio = Dio()..httpClientAdapter = adapter;
      final created = await AuthRepository(httpClient: dio).accountJustCreated(_tokens);
      return (created: created, adapter: adapter);
    }

    test('hesap birkaç saniye önce açıldıysa evet; istek belirteçle profil ucuna gider', () async {
      final result = await ask(
          (_) => _profile(registered: _sql(_serverNow.subtract(const Duration(seconds: 4)))));
      expect(result.created, isTrue);
      expect(result.adapter.requests, hasLength(1));
      final request = result.adapter.requests.single;
      expect(request.method, 'GET');
      expect(request.uri.path, endsWith('/user/profile'));
      expect(request.headers['Authorization'], 'Bearer erisim-belirteci');
    });

    test('eski hesap: hayır', () async {
      final result =
          await ask((_) => _profile(registered: _sql(_serverNow.subtract(const Duration(days: 30)))));
      expect(result.created, isFalse);
    });

    test('emin olunamayan her durumda hayır', () async {
      final fresh = _sql(_serverNow.subtract(const Duration(seconds: 4)));
      expect((await ask((_) => _profile(registered: fresh, withDate: false))).created, isFalse,
          reason: 'Date başlığı yok');
      expect((await ask((_) => _profile(registered: null))).created, isFalse, reason: 'kayıt tarihi yok');
      expect((await ask((_) => _profile(registered: fresh, status: 401))).created, isFalse, reason: '401');
      expect((await ask((_) => _profile(registered: fresh, rawBody: '<html>bakım</html>'))).created, isFalse,
          reason: 'bozuk gövde');
      expect((await ask((_) => throw Exception('bağlantı yok'))).created, isFalse, reason: 'ağ hatası');
      expect((await ask((_) => _profile(registered: fresh, status: 503))).created, isFalse, reason: '503');
    });
  });

  group('AuthController: bir girişte tek olay', () {
    Future<List<String>> run(
      _FakeRepo repo,
      Future<void> Function(AuthController controller) action,
    ) async {
      final events = <String>[];
      final controller = AuthController(repo, events: (event, method) => events.add('$event:$method'));
      addTearDown(controller.dispose);
      await _settle();
      await action(controller);
      await _settle();
      return events;
    }

    test('Apple ile ilk giriş (hesap yeni açıldı) → yalnız sign_up', () async {
      final events = await run(_FakeRepo(created: true), (c) => c.signInWithSocial('apple'));
      expect(events, ['sign_up:apple']);
    });

    test('Google ile var olan hesaba giriş → yalnız login', () async {
      final events = await run(_FakeRepo(created: false), (c) => c.signInWithSocial('google-oauth2'));
      expect(events, ['login:google-oauth2']);
    });

    test('Auth0 sayfasıyla giriş de aynı ayrımı yapar', () async {
      expect(await run(_FakeRepo(created: true), (c) => c.signIn()), ['sign_up:auth0']);
      expect(await run(_FakeRepo(created: false), (c) => c.signIn()), ['login:auth0']);
    });

    test('yoklama başarısız olursa login gönderilir, giriş bozulmaz', () async {
      final repo = _FakeRepo(created: true, checkThrows: true);
      late AuthController controller;
      final events = await run(repo, (c) async {
        controller = c;
        await c.signInWithSocial('apple');
      });
      expect(events, ['login:apple']);
      expect(controller.state.authenticated, isTrue);
    });

    test('şifreli giriş hep login; sunucuya sorulmaz', () async {
      final repo = _FakeRepo(created: true);
      final events = await run(repo, (c) => c.signInWithPassword('a@b.c', 'gizli'));
      expect(events, ['login:password']);
      expect(repo.checks, 0);
    });

    test('e-posta ile kayıt: sign_up kayıt formunda, ardından gelen otomatik girişte ikinci olay yok', () async {
      final repo = _FakeRepo(created: true);
      final events = await run(repo, (c) => c.signUpWithPassword('a@b.c', 'gizli'));
      expect(events, ['sign_up:password']);
      expect(repo.checks, 0);
    });
  });

  group('Apple Ads atfı kapısı', () {
    bool should({required bool isIOS, required bool consent, bool already = false}) =>
        RevenueCatService.shouldEnableAppleAdsAttribution(
            isIOS: isIOS, consentGranted: consent, alreadyEnabled: already);

    test('yalnız iPhone / iPad\'de ve istatistik izni verilmişse açılır', () {
      expect(should(isIOS: true, consent: true), isTrue);
      expect(should(isIOS: true, consent: false), isFalse, reason: 'izin yok');
      expect(should(isIOS: false, consent: true), isFalse, reason: 'Android');
      expect(should(isIOS: false, consent: false), isFalse);
    });

    test('aynı oturumda ikinci kez açılmaz', () {
      expect(should(isIOS: true, consent: true, already: true), isFalse);
    });

    test('iPhone dışında çağrı hiçbir şey yapmaz (SDK\'ya gidilmez)', () async {
      // Sınama makinesi iOS değil: yöntem SDK'yı yapılandırmaya çalışmadan döner, hata vermez.
      await RevenueCatService().enableAppleAdsAttribution(consentGranted: true);
      expect(RevenueCatService().isConfigured, isFalse);
    });
  });
}
