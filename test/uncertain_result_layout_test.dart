// Belirsiz tarama sonucunun düzeni (kullanıcı kararı, 6 Ara 2026; pano NT-261206-143455k9).
//
// Tarama birkaç koldan aranır. Eski ekran her belirsiz sonuçta "Kesin eşleşme bulunamadı" uyarısıyla açılıyordu:
// Roma imparatorluk kolunun listesinde doğru tip ilk sıradayken ilk izlenim "tanıyamadı" oluyordu. Yeni kural:
//   - sonuç başka koldan geldiyse İLK mesaj odur; "Anatolian Coins kataloğunda eşleşme yok" rozet olur;
//     dönem kartı listeden SONRA gelir;
//   - başka koldan sonuç yoksa mesaj katalogundur.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:anatolian_coins/src/features/recognition/prokit_recognition_results_screen.dart';
import 'package:anatolian_coins/src/l10n/app_localizations.dart';

void main() {
  group('bölümlerin sırası', () {
    test('Roma tipleri varsa: ilk mesaj + liste, sonra dönem kartı, sonra katalog adayları', () {
      expect(
        uncertainSections(hasReferences: true, outOfCatalog: true, hasIdent: true, hasCandidates: true),
        [
          UncertainSection.referenceLead,
          UncertainSection.references,
          UncertainSection.identification,
          UncertainSection.candidates,
        ],
      );
    });
    test('Roma tipleri varsa katalog uyarı bandı ve uzun kapsam paragrafı gösterilmez', () {
      final s = uncertainSections(hasReferences: true, outOfCatalog: true, hasIdent: false, hasCandidates: false);
      expect(s, [UncertainSection.referenceLead, UncertainSection.references]);
      expect(s, isNot(contains(UncertainSection.catalogBand)));
      expect(s, isNot(contains(UncertainSection.scopeNote)));
    });
    test('başka koldan sonuç yoksa: katalog bandı (+ kapsam notu), kart, adaylar', () {
      expect(
        uncertainSections(hasReferences: false, outOfCatalog: true, hasIdent: true, hasCandidates: true),
        [
          UncertainSection.catalogBand,
          UncertainSection.scopeNote,
          UncertainSection.identification,
          UncertainSection.candidates,
        ],
      );
      expect(uncertainSections(hasReferences: false, outOfCatalog: false, hasIdent: false, hasCandidates: true),
          [UncertainSection.catalogBand, UncertainSection.candidates]);
      expect(uncertainSections(hasReferences: false, outOfCatalog: false, hasIdent: true, hasCandidates: false),
          [UncertainSection.catalogBand, UncertainSection.identification]);
    });
  });

  Widget app(Locale locale, Widget Function(AppLocalizations) build) => MaterialApp(
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: Scaffold(body: Builder(builder: (context) => build(AppLocalizations.of(context)))),
      );

  Widget summaries(AppLocalizations l10n) => Column(children: [
        Text(scanSummary(l10n, uncertain: true, matches: 5, references: 5)),
        Text(scanSummary(l10n, uncertain: true, matches: 0, references: 1)),
        Text(scanSummary(l10n, uncertain: true, matches: 3, references: 0)),
        Text(scanSummary(l10n, uncertain: true, matches: 0, references: 0)),
        Text(scanSummary(l10n, uncertain: false, matches: 2, references: 0)),
      ]);

  testWidgets('üst şerit özeti (TR): sonuç hangi koldan geldiyse onu söyler', (tester) async {
    await tester.pumpWidget(app(const Locale('tr'), summaries));
    await tester.pumpAndSettle();
    expect(find.text('5 Roma imparatorluk tipi'), findsOneWidget); // katalog adayları olsa da Roma sonucu öne geçer
    expect(find.text('1 Roma imparatorluk tipi'), findsOneWidget);
    expect(find.text('3 yakın aday'), findsOneWidget);
    expect(find.text('Anatolian Coins kataloğunda eşleşme yok'), findsOneWidget);
    expect(find.text('2 olası eşleşme'), findsOneWidget);
  });

  testWidgets('üst şerit özeti (EN): tekil / çoğul', (tester) async {
    await tester.pumpWidget(app(const Locale('en'), summaries));
    await tester.pumpAndSettle();
    expect(find.text('5 Roman imperial types'), findsOneWidget);
    expect(find.text('1 Roman imperial type'), findsOneWidget);
    expect(find.text('No match in the Anatolian Coins catalogue'), findsOneWidget);
  });

  testWidgets('ilk mesaj (TR): Roma sonucu bant, katalog bilgisi rozet; uyarı simgesi yok', (tester) async {
    await tester.pumpWidget(app(const Locale('tr'), (l10n) => ReferenceLead(l10n: l10n)));
    await tester.pumpAndSettle();
    expect(find.text('En yakın Roma imparatorluk tipleri bulundu'), findsOneWidget);
    expect(find.text('Anatolian Coins kataloğunda eşleşme yok'), findsOneWidget);
    expect(find.byIcon(Icons.help_outline), findsNothing);
    // bant rozetin üstünde
    final band = tester.getTopLeft(find.text('En yakın Roma imparatorluk tipleri bulundu')).dy;
    final badge = tester.getTopLeft(find.text('Anatolian Coins kataloğunda eşleşme yok')).dy;
    expect(band, lessThan(badge));
  });

  testWidgets('ilk mesaj (EN)', (tester) async {
    await tester.pumpWidget(app(const Locale('en'), (l10n) => ReferenceLead(l10n: l10n)));
    await tester.pumpAndSettle();
    expect(find.text('Closest Roman imperial types found'), findsOneWidget);
    expect(find.text('No match in the Anatolian Coins catalogue'), findsOneWidget);
  });

  testWidgets('başka koldan sonuç yokken bant: katalogda eşleşme yok', (tester) async {
    await tester.pumpWidget(app(const Locale('tr'), (l10n) => NoCatalogMatchBand(l10n: l10n)));
    await tester.pumpAndSettle();
    expect(find.text('Anatolian Coins kataloğunda eşleşme yok'), findsOneWidget);
    expect(find.byIcon(Icons.help_outline), findsOneWidget);
  });

  test('yanlış anlaşılan eski metin dil dosyalarında kalmadı', () {
    for (final lang in ['tr', 'en']) {
      final values = (jsonDecode(File('assets/l10n/$lang.json').readAsStringSync()) as Map).values.join('\n');
      expect(values, isNot(contains('Kesin eşleşme bulunamadı')));
      expect(values, isNot(contains('No certain match found')));
    }
  });

  // Kullanıcı kararı (6 Ara 2026): dönem kartının girişi Roma tipleri bulunsa da bulunmasa da "Tarama sonucu:".
  test('dönem kartının girişi her durumda "Tarama sonucu:"', () {
    for (final entry in {'tr': 'Tarama sonucu:', 'en': 'Scan result:'}.entries) {
      final strings = jsonDecode(File('assets/l10n/${entry.key}.json').readAsStringSync()) as Map;
      expect(strings['ident_intro'], entry.value);
      expect(strings.containsKey('ident_intro_reference'), isFalse);
      final values = strings.values.join('\n');
      expect(values, isNot(contains('fotoğraftan şunlar anlaşılıyor')));
      expect(values, isNot(contains('the photo still tells us')));
    }
  });
}
