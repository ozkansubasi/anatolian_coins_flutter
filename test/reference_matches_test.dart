// Roma başvuru (2026-12): sikke katalogda yokken sunucunun gönderdiği katalog dışı en yakın tipler
// (`reference_matches`) ve hanedan söylenemeyen "olası hükümdarlar" kimlik kartı.
// Satırlar katalog kaydı değildir: ayrıntı sayfası yok, yalnız kaynağın (OCRE) adresi açılır.

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:anatolian_coins/src/features/recognition/prokit_recognition_results_screen.dart';
import 'package:anatolian_coins/src/features/recognition/recognition_service.dart';
import 'package:anatolian_coins/src/l10n/app_localizations.dart';

const _row = {
  'ref': 'ric.2.tr.123',
  'title': 'RIC II Trajan 123',
  'authority': 'Trajan',
  'denomination': 'Denarius',
  'material': 'Silver',
  'date_from': 103,
  'date_to': 111,
  'portrait_tr': ['Traianus'],
  'portrait_en': ['Trajan'],
  'confidence': 0.5312,
  'url': 'http://numismatics.org/ocre/id/ric.2.tr.123',
  'rank': 1,
};

void main() {
  test('reference_matches yoksa liste boş (eski sunucu)', () {
    final r = RecognitionResponse.fromJson({
      'data': {'matches': [], 'verified': false, 'no_match_reason': 'out_of_catalog'},
    });
    expect(r.referenceMatches, isEmpty);
  });

  test('reference_matches ayrıştırılır; bozuk satır atlanır', () {
    final r = RecognitionResponse.fromJson({
      'data': {
        'matches': [],
        'verified': false,
        'no_match_reason': 'out_of_catalog',
        'reference_matches': [
          _row,
          {'ref': '', 'title': 'başlıksız kimlik'},
          'bozuk',
          {'ref': 'ric.3.ant.1', 'title': 'RIC III Antoninus Pius 1', 'url': 'javascript:alert(1)'},
        ],
      },
    });
    expect(r.referenceMatches.length, 2);
    final a = r.referenceMatches.first;
    expect(a.ref, 'ric.2.tr.123');
    expect(a.title, 'RIC II Trajan 123');
    expect(a.dateFrom, 103);
    expect(a.dateTo, 111);
    expect(a.portrait(false), 'Traianus');
    expect(a.portrait(true), 'Trajan');
    expect(a.url, 'http://numismatics.org/ocre/id/ric.2.tr.123');
    // http(s) olmayan adres açılmaz
    expect(r.referenceMatches.last.url, isNull);
    // portre adı yoksa otorite; o da yoksa null
    expect(r.referenceMatches.last.portrait(false), isNull);
  });

  test('kimlik kartı: yalnız olası hükümdarlar da içerik sayılır', () {
    final ident = CoinIdentification.tryParse({
      'level': 'ruler',
      'basis': 'obverse',
      'ruler': null,
      'ruler_alternatives': ['Trajan', 'Galba', 'Maxentius'],
      'ruler_alternatives_tr': ['Traianus', 'Galba', 'Maxentius'],
      'ruler_alternatives_en': ['Trajan', 'Galba', 'Maxentius'],
      'dynasty': null,
      'mint': null,
      'date': null,
      'reverse': null,
    });
    expect(ident, isNotNull);
    expect(ident!.hasContent, isTrue);
    expect(ident.rulerAlternativesTr, ['Traianus', 'Galba', 'Maxentius']);
  });

  Widget app(Locale locale, ReferenceMatch item) => MaterialApp(
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: Scaffold(
          body: Builder(
            builder: (context) =>
                ReferenceTypeRow(item: item, l10n: AppLocalizations.of(context), last: true),
          ),
        ),
      );

  testWidgets('satır (TR): RIC etiketi + portre · birim · tarih, dış bağlantı simgesi', (tester) async {
    await tester.pumpWidget(app(const Locale('tr'), ReferenceMatch.tryParse(_row)!));
    await tester.pumpAndSettle();
    expect(find.text('RIC II Trajan 123'), findsOneWidget);
    expect(find.textContaining('Traianus · Denarius · '), findsOneWidget);
    expect(find.textContaining('103'), findsOneWidget);
    expect(find.byIcon(Icons.open_in_new), findsOneWidget);
    // benzerlik yüzdesi gösterilmez
    expect(find.textContaining('%'), findsNothing);
  });

  testWidgets('satır (EN): portre adı İngilizce', (tester) async {
    await tester.pumpWidget(app(const Locale('en'), ReferenceMatch.tryParse(_row)!));
    await tester.pumpAndSettle();
    expect(find.textContaining('Trajan · Denarius · '), findsOneWidget);
  });

  testWidgets('adres yoksa satır dokunulmaz ve dış bağlantı simgesi yok', (tester) async {
    await tester.pumpWidget(app(const Locale('tr'), ReferenceMatch.tryParse({'ref': 'x', 'title': 'RIC X'})!));
    await tester.pumpAndSettle();
    expect(find.text('RIC X'), findsOneWidget);
    expect(find.byIcon(Icons.open_in_new), findsNothing);
    final ink = tester.widget<InkWell>(find.byType(InkWell));
    expect(ink.onTap, isNull);
  });
}
