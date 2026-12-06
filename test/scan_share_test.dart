// Tarama sonucunu paylaşma (M55; kullanıcı kararı 6 Ara 2026: "Tarama sonucunu paylaş").
//
// Kurallar:
//   - paylaşılan kart ve metin, sonuç ekranının söylediğinden fazlasını söylemez: doğrulanmamış sonuçta benzerlik
//     yüzdesi ve "Doğrulandı" rozeti yoktur, başlık ekrandaki ilk mesajdır, ekrandaki uyarı karta da girer;
//   - kart telefonun temasından ve yazı boyutundan bağımsızdır (dışarı giden görsel hep aynı çıkar);
//   - kart telefonda üretilir, 1080 piksel genişliğinde PNG olur; sunucuya bir şey gönderilmez.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image/image.dart' as img;
import 'package:share_plus/share_plus.dart';

import 'package:anatolian_coins/src/core/num_colors.dart';
import 'package:anatolian_coins/src/features/recognition/recognition_service.dart';
import 'package:anatolian_coins/src/features/recognition/scan_share.dart';
import 'package:anatolian_coins/src/features/recognition/scan_share_card.dart';
import 'package:anatolian_coins/src/l10n/app_localizations.dart';

AppLocalizations _l10n(String dil) => AppLocalizations(
      Locale(dil),
      (jsonDecode(File('assets/l10n/$dil.json').readAsStringSync()) as Map<String, dynamic>).cast<String, String>(),
    );

CoinMatch _match(int id, String tr, String en, {double confidence = 0.93, bool verified = false}) => CoinMatch.fromJson({
      'article_id': id,
      'title': en,
      'title_tr': tr,
      'title_en': en,
      'confidence': confidence,
      'region': 'pamphylia-coins',
      'mint_name': 'aspendos',
      'date_from': -400,
      'date_to': -350,
      'verified': verified,
    });

ReferenceMatch _reference(int n) => ReferenceMatch.tryParse({
      'ref': 'ric.2.tr.$n',
      'title': 'RIC II Trajan $n',
      'authority': 'Trajan',
      'denomination': 'Denarius',
      'date_from': 103,
      'date_to': 111,
      'portrait_tr': ['Traianus'],
      'portrait_en': ['Trajan'],
      'confidence': 0.53,
      'url': 'http://numismatics.org/ocre/id/ric.2.tr.$n',
    })!;

final _ident = CoinIdentification.tryParse({
  'level': 'dynasty',
  'dynasty': {'name_tr': 'Nerva-Antoninus Hanedanı', 'name_en': 'Nerva–Antonine dynasty'},
  'date': {'from': 98, 'to': 117},
})!;

/// PNG başlığından genişlik ve yükseklik.
(int, int) _pngSize(Uint8List png) {
  expect(png.sublist(0, 8), [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  final d = ByteData.sublistView(png);
  return (d.getUint32(16), d.getUint32(20));
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  group('içerik', () {
    final tr = _l10n('tr');
    final en = _l10n('en');

    test('doğrulanmış eşleşme: ilk eşleşme, benzerlik, sikkenin sayfası', () {
      final c = buildScanShare(tr,
          uncertain: false,
          matches: [_match(5517, 'Aspendos Stater', 'Aspendos Stater EN', verified: true), _match(2, 'B', 'B')],
          references: const [],
          ident: null)!;
      expect(c.kind, ScanShareKind.match);
      expect(c.heading, 'En yakın eşleşme');
      expect(c.lines.single.title, 'Aspendos Stater');
      expect(c.lines.single.detail, contains('Aspendos'));
      expect(c.verified, isTrue);
      expect(c.similarity, 0.93);
      expect(c.facts, isEmpty);
      expect(c.link.toString(), contains('id=5517'));
      expect(c.link.toString(), contains('lang=tr'));

      final text = scanShareText(c, tr);
      expect(text, startsWith('Anatolian Coins ile taradım. En yakın eşleşme: Aspendos Stater\n'));
      expect(text, contains('id=5517'));
      expect(text, endsWith('Uygulama: https://www.numistr.org/tr/app'));
    });

    test('doğrulanmamış + Roma tipleri: başlık ekrandaki ilk mesaj, en çok üç tip, kaynak bağlantısı', () {
      final c = buildScanShare(tr,
          uncertain: true,
          matches: [_match(7, 'Katalog adayı', 'Catalogue candidate', confidence: 0.99, verified: true)],
          references: [for (var i = 1; i <= 5; i++) _reference(i)],
          ident: _ident)!;
      expect(c.kind, ScanShareKind.references);
      expect(c.heading, 'En yakın Roma imparatorluk tipleri bulundu');
      expect(c.lines.map((l) => l.title), ['RIC II Trajan 1', 'RIC II Trajan 2', 'RIC II Trajan 3']);
      expect(c.lines.first.detail, startsWith('Traianus · Denarius'));
      expect(c.link.toString(), 'http://numismatics.org/ocre/id/ric.2.tr.1');
      expect(c.facts.map((f) => f.title), ['Muhtemel dönem', 'Tahmini tarih']);
      expect(c.facts.first.detail, 'Nerva-Antoninus Hanedanı');
      // katalog adayı kartın sonucu değildir: benzerlik ve rozet yok
      expect(c.similarity, isNull);
      expect(c.verified, isFalse);

      final text = scanShareText(c, tr);
      expect(text, startsWith('Anatolian Coins ile taradım. En yakın Roma imparatorluk tipi: RIC II Trajan 1\n'));
      expect(text, contains('numismatics.org/ocre/id/ric.2.tr.1'));
      expect(text, isNot(contains('Katalog adayı')));
    });

    test('doğrulanmamış + yalnız adaylar: benzerlik, rozet ve sikke bağlantısı yok', () {
      final c = buildScanShare(tr,
          uncertain: true,
          matches: [
            for (var i = 1; i <= 4; i++) _match(i, 'Aday $i', 'Candidate $i', confidence: 0.99, verified: true),
          ],
          references: const [],
          ident: null)!;
      expect(c.kind, ScanShareKind.candidates);
      expect(c.heading, 'En yakın adaylar');
      expect(c.lines.length, scanShareMaxLines);
      expect(c.similarity, isNull);
      expect(c.verified, isFalse);
      expect(c.link, isNull);

      final text = scanShareText(c, tr);
      expect(text, startsWith('Anatolian Coins ile taradım. En yakın aday: Aday 1\n'));
      expect(text, isNot(contains('com_content'))); // ilk adayın sayfası "sikke budur" diye okunurdu
      expect(text, contains('https://www.numistr.org/tr/app'));
    });

    test('yalnız dönem kartı: satır yok, dönem bilgileri var', () {
      final c = buildScanShare(tr, uncertain: true, matches: const [], references: const [], ident: _ident)!;
      expect(c.kind, ScanShareKind.identification);
      expect(c.lines, isEmpty);
      expect(c.facts, isNotEmpty);
      expect(scanShareText(c, tr), startsWith('Anatolian Coins ile taradım.\n'));
    });

    test('paylaşılacak bir şey yoksa içerik yok', () {
      expect(buildScanShare(tr, uncertain: true, matches: const [], references: const [], ident: null), isNull);
      expect(buildScanShare(tr, uncertain: false, matches: const [], references: const [], ident: null), isNull);
    });

    test('ekrandaki uyarı karta taşınır', () {
      final c = buildScanShare(tr,
          uncertain: true,
          matches: [_match(1, 'Aday', 'Candidate')],
          references: const [],
          ident: null,
          caution: 'Fotoğraftaki para güncel bir madeni para olabilir.')!;
      expect(c.caution, 'Fotoğraftaki para güncel bir madeni para olabilir.');
    });

    test('hükümdar satırı kesinlik bildirmez', () {
      final ident = CoinIdentification.tryParse({
        'level': 'ruler',
        'basis': 'obverse',
        'ruler': {'name': 'Trajan', 'name_tr': 'Traianus', 'reign_tr': 'MS 98–117'},
        'mint': {'name': 'roma'},
      })!;
      final facts = identShareFacts(ident, tr);
      expect(facts.first.title, 'Ön yüzdeki portre');
      expect(facts.first.detail, 'Büyük olasılıkla Traianus (MS 98–117)');
      expect(facts[1].title, 'Muhtemel darphane');
    });

    test('İngilizce metinler', () {
      final c = buildScanShare(en,
          uncertain: false,
          matches: [_match(5517, 'Aspendos Stater', 'Aspendos Stater EN')],
          references: const [],
          ident: null)!;
      expect(c.heading, 'Closest match');
      expect(c.lines.single.title, 'Aspendos Stater EN');
      expect(c.link.toString(), contains('lang=en'));
      final text = scanShareText(c, en);
      expect(text, startsWith('Scanned with Anatolian Coins. Closest match: Aspendos Stater EN\n'));
      expect(text, endsWith('Get the app: https://www.numistr.org/en/app'));
    });
  });

  group('kart', () {
    late Directory tmp;
    late File photo;

    setUpAll(() {
      tmp = Directory.systemTemp.createTempSync('scan_share_test');
      final image = img.Image(width: 96, height: 96);
      img.fill(image, color: img.ColorRgb8(139, 105, 20));
      photo = File('${tmp.path}/on.png')..writeAsBytesSync(img.encodePng(image));
    });
    tearDownAll(() => tmp.deleteSync(recursive: true));
    // Önceki sınamada yarıda kalan görsel yüklemesi önbellekte "bekleyen" olarak kalır ve aynı dosyayı isteyen
    // sonraki sınamaya o (hiç bitmeyecek) yükleme verilir: her sınama temiz önbellekle başlar.
    setUp(() {
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
    });

    Widget app(Widget child, {Locale locale = const Locale('tr'), ThemeData? theme, double textScale = 1}) =>
        MaterialApp(
          locale: locale,
          theme: theme,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          builder: (context, widget) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
            child: widget!,
          ),
          home: Scaffold(body: SingleChildScrollView(child: Center(child: SizedBox(width: 360, child: child)))),
        );

    Widget card(ScanShareContent content, {GlobalKey? key, File? reverse}) => Builder(
          builder: (context) => RepaintBoundary(
            key: key,
            child: ScanShareCard(
                content: content, obverse: photo, reverse: reverse, l10n: AppLocalizations.of(context)),
          ),
        );

    final verifiedContent = buildScanShare(_l10n('tr'),
        uncertain: false,
        matches: [_match(5517, 'Aspendos Stater', 'Aspendos Stater EN', verified: true)],
        references: const [],
        ident: null)!;
    final uncertainContent = buildScanShare(_l10n('tr'),
        uncertain: true,
        matches: const [],
        references: [for (var i = 1; i <= 3; i++) _reference(i)],
        ident: _ident,
        caution: 'Fotoğraftaki para güncel bir madeni para olabilir.')!;

    testWidgets('doğrulanmış eşleşme: başlık, ad, rozet, benzerlik, uygulamanın adı', (tester) async {
      await tester.pumpWidget(app(card(verifiedContent)));
      await tester.pumpAndSettle();
      expect(find.text('En yakın eşleşme'), findsOneWidget);
      expect(find.text('Aspendos Stater'), findsOneWidget);
      expect(find.text('Doğrulandı'), findsOneWidget);
      expect(find.text('Benzerlik'), findsOneWidget);
      expect(find.text('%93'), findsOneWidget);
      expect(find.text("Anadolu'nun Sikkeleri"), findsOneWidget);
      expect(find.text('Anatolian Coins ile tarandı'), findsOneWidget);
      expect(find.text('numistr.org'), findsOneWidget);
    });

    testWidgets('doğrulanmamış sonuç: numaralı tipler, dönem bilgisi, uyarı; benzerlik ve rozet yok', (tester) async {
      await tester.pumpWidget(app(card(uncertainContent)));
      await tester.pumpAndSettle();
      expect(find.text('En yakın Roma imparatorluk tipleri bulundu'), findsOneWidget);
      for (final n in ['1.', '2.', '3.']) {
        expect(find.text(n), findsOneWidget);
      }
      expect(find.text('RIC II Trajan 1'), findsOneWidget);
      expect(find.text('Muhtemel dönem'), findsOneWidget);
      expect(find.text('Fotoğraftaki para güncel bir madeni para olabilir.'), findsOneWidget);
      expect(find.text('Benzerlik'), findsNothing);
      expect(find.text('Doğrulandı'), findsNothing);
    });

    testWidgets('kart telefonun temasından ve yazı boyutundan bağımsız', (tester) async {
      final dark = ThemeData(brightness: Brightness.dark, extensions: const [NumColors.dark]);
      await tester.pumpWidget(app(card(verifiedContent), theme: dark, textScale: 2));
      await tester.pumpAndSettle();
      final title = find.text('Aspendos Stater');
      expect(tester.widget<Text>(title).style!.color, NumColors.light.text);
      expect(MediaQuery.textScalerOf(tester.element(title)), TextScaler.noScaling);
    });

    testWidgets('iki yüz gönderildiyse kartta iki fotoğraf', (tester) async {
      Finder photos() => find.byWidgetPredicate((w) => w is Image && w.image is ResizeImage);
      await tester.pumpWidget(app(card(verifiedContent)));
      await tester.pumpAndSettle();
      expect(photos(), findsOneWidget);
      await tester.pumpWidget(app(card(verifiedContent, reverse: photo)));
      await tester.pumpAndSettle();
      expect(photos(), findsNWidgets(2));
    });

    testWidgets('kart 1080 piksel genişliğinde PNG olur', (tester) async {
      final key = GlobalKey();
      await tester.pumpWidget(app(card(uncertainContent, key: key)));
      await tester.pumpAndSettle();
      final png = (await tester.runAsync(() => captureScanShareCard(key)))!;
      final (width, height) = _pngSize(png);
      expect(width, scanShareImageWidth);
      expect(height, greaterThan(900));
    });

    test('kart dosyası: önek + .png; önceki kartlar silinir, başka dosyaya dokunulmaz', () async {
      final dir = Directory('${tmp.path}/gecici')..createSync();
      final other = File('${dir.path}/kullanici-fotografi.jpg')..writeAsStringSync('x');
      final first = await writeScanShareFile(Uint8List.fromList([1, 2, 3]), directory: dir, now: DateTime(2026, 12, 6));
      expect(first.uri.pathSegments.last, startsWith(scanShareFilePrefix));
      expect(first.path, endsWith('.png'));
      final second =
          await writeScanShareFile(Uint8List.fromList([4, 5]), directory: dir, now: DateTime(2026, 12, 6, 0, 0, 1));
      expect(first.existsSync(), isFalse);
      expect(second.readAsBytesSync(), [4, 5]);
      expect(other.existsSync(), isTrue);
    });

    testWidgets('pencere: "Paylaş" kartı görsele çevirir ve metinle birlikte paylaşım penceresine verir',
        (tester) async {
      File? sentImage;
      String? sentText, sentSubject;
      Future<ShareResult> send(File image, String text, String subject, Rect? origin) async {
        sentImage = image;
        sentText = text;
        sentSubject = subject;
        return const ShareResult('test', ShareResultStatus.success);
      }

      // Telefon boyutunda ekran (360 × 800): varsayılan sınama ekranında düğme görünür alanın altında kalır.
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      // Sınamada yerel "geçici klasör" eklentisi yok: kanal sınama klasörünü döndürür.
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      final share = Directory('${tmp.path}/paylasim')..createSync();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, (call) async => share.path);
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, null));

      await tester.pumpWidget(app(Builder(
        builder: (context) => ScanShareSheet(content: verifiedContent, obverse: photo, send: send),
      )));
      // Fotoğraf gerçek dosyadan çözülür (okuma → çözme → kare): her adım sahte zamanın dışında tamamlanır,
      // devamı bir sonraki `pump` ile çalışır.
      await tester.pumpAndSettle(); // dil dosyası yüklenir, pencere çizilir
      final button = find.byWidgetPredicate((w) => w is FilledButton);
      for (var i = 0; i < 20 && tester.widget<FilledButton>(button).onPressed == null; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
      }
      expect(find.text('Sonucu paylaş'), findsOneWidget);
      expect(find.text('Kart telefonunuzda oluşturulur. Fotoğrafınız yalnızca paylaştığınız kişilere gider.'),
          findsOneWidget);

      // (`FilledButton.icon` özel bir alt sınıf üretir: düğme türe göre değil, yüklemle bulunur.)
      expect(find.descendant(of: button, matching: find.text('Paylaş')), findsOneWidget);
      expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
      await tester.ensureVisible(button);
      await tester.pump();
      await tester.tap(button);
      for (var i = 0; i < 40 && sentImage == null; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
      }

      expect(sentImage, isNotNull);
      expect(sentImage!.uri.pathSegments.last, startsWith(scanShareFilePrefix));
      expect(_pngSize(sentImage!.readAsBytesSync()).$1, scanShareImageWidth);
      expect(sentText, contains('En yakın eşleşme: Aspendos Stater'));
      expect(sentSubject, 'Aspendos Stater');
    });
  });
}
