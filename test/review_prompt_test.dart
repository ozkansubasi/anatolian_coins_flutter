import 'package:anatolian_coins/src/core/review_prompt.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Puan penceresi yalnız bir iş bitince istenir ve sık istenmez (NT-261227-02271074).
void main() {
  late SharedPreferences prefs;
  late int asked;
  late DateTime now;
  const long = Duration(minutes: 1);

  ReviewPrompt prompt({bool supported = true}) =>
      ReviewPrompt(prefs, supported: supported, now: () => now, request: () async => asked++);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    asked = 0;
    now = DateTime(2027, 1, 10);
  });

  test('taramadan açılan sikke kapanınca istenir, ara dolmadan yeniden istenmez', () async {
    await prompt().scanCoinClosed();
    await prompt().scanCoinClosed();
    expect(asked, 1);
    now = now.add(ReviewPrompt.minGap);
    await prompt().scanCoinClosed();
    expect(asked, 2);
  });

  test('üçüncü FARKLI yazıda istenir', () async {
    for (final id in [1, 1, 2]) {
      await prompt().articleClosed(id, long);
    }
    expect(asked, 0);
    await prompt().articleClosed(3, long);
    expect(asked, 1);
  });

  test('kısa açılıp kapanan yazı sayılmaz', () async {
    for (final id in [1, 2, 3, 4]) {
      await prompt().articleClosed(id, const Duration(seconds: 3));
    }
    expect(asked, 0);
  });

  test('iOS dışında hiç istenmez', () async {
    await prompt(supported: false).scanCoinClosed();
    for (final id in [1, 2, 3]) {
      await prompt(supported: false).articleClosed(id, long);
    }
    expect(asked, 0);
  });

  test('mağaza hatası uygulamayı bozmaz', () async {
    await ReviewPrompt(prefs, supported: true, request: () async => throw Exception('x')).scanCoinClosed();
  });
}
