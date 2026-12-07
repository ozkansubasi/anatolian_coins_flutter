import 'package:anatolian_coins/src/core/share_origin.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Paylaşım penceresinin bağlanacağı yer.
///
/// Yeni iOS sürümlerinde (iPhone dahil), iPad'de ve Mac'te sistem paylaşım penceresi
/// bağlanacağı dikdörtgeni ister; verilmezse ya da ekranın dışına taşarsa `share_plus`
/// hata döndürür ve hiçbir şey açılmaz (7 Ara 2026: blog ve sikke ayrıntısındaki
/// paylaş düğmeleri tepki vermiyordu).
void main() {
  const screen = Size(375, 667);

  Future<BuildContext> pumpAnchor(WidgetTester tester, {required Widget Function(Widget child) place}) async {
    tester.view.physicalSize = screen;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    late BuildContext anchor;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: place(
            Builder(
              builder: (context) {
                anchor = context;
                return const SizedBox(width: 48, height: 40);
              },
            ),
          ),
        ),
      ),
    );
    return anchor;
  }

  bool insideScreen(Rect r) =>
      r.left >= 0 && r.top >= 0 && r.right <= screen.width && r.bottom <= screen.height && r.width > 0 && r.height > 0;

  group('shareOriginOf', () {
    testWidgets('düğmenin ekrandaki dikdörtgenini verir', (tester) async {
      final anchor = await pumpAnchor(
        tester,
        place: (child) => Stack(children: [Positioned(left: 300, top: 20, child: child)]),
      );

      expect(shareOriginOf(anchor), const Rect.fromLTWH(300, 20, 48, 40));
    });

    testWidgets('ekranın altına taşan düğmede yalnız görünen bölümü verir', (tester) async {
      final anchor = await pumpAnchor(
        tester,
        place: (child) => Stack(clipBehavior: Clip.none, children: [Positioned(left: 10, top: 647, child: child)]),
      );

      final origin = shareOriginOf(anchor);
      expect(origin, const Rect.fromLTRB(10, 647, 58, 667));
      expect(insideScreen(origin), isTrue);
    });

    testWidgets('sağdan taşan düğmede yalnız görünen bölümü verir', (tester) async {
      final anchor = await pumpAnchor(
        tester,
        place: (child) => Stack(clipBehavior: Clip.none, children: [Positioned(left: 350, top: 100, child: child)]),
      );

      final origin = shareOriginOf(anchor);
      expect(origin, const Rect.fromLTRB(350, 100, 375, 140));
      expect(insideScreen(origin), isTrue);
    });

    testWidgets('tümüyle ekran dışındaki düğmede ekranın ortasında dolu bir alan verir', (tester) async {
      final anchor = await pumpAnchor(
        tester,
        place: (child) => Stack(clipBehavior: Clip.none, children: [Positioned(left: 10, top: 900, child: child)]),
      );

      final origin = shareOriginOf(anchor);
      expect(origin.center, screen.center(Offset.zero));
      expect(insideScreen(origin), isTrue);
    });

    testWidgets('boyutsuz düğmede de dolu bir alan verir', (tester) async {
      tester.view.physicalSize = screen;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      late BuildContext anchor;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: Builder(
                builder: (context) {
                  anchor = context;
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        ),
      );

      expect(insideScreen(shareOriginOf(anchor)), isTrue);
    });
  });

  group('shareText', () {
    const channel = MethodChannel('dev.fluttercommunity.plus/share');
    final calls = <MethodCall>[];

    setUp(() {
      calls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return 'dev.fluttercommunity.plus/share/unavailable';
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    });

    testWidgets('metni, konuyu ve düğmenin yerini sistem paylaşımına gönderir', (tester) async {
      final anchor = await pumpAnchor(
        tester,
        place: (child) => Stack(children: [Positioned(left: 300, top: 20, child: child)]),
      );

      await shareText(anchor, 'Başlık\n\nhttps://www.numistr.org/tr/blog/1', subject: 'Başlık');

      expect(calls, hasLength(1));
      expect(calls.single.method, 'share');
      final args = Map<String, dynamic>.from(calls.single.arguments as Map);
      expect(args['text'], 'Başlık\n\nhttps://www.numistr.org/tr/blog/1');
      expect(args['subject'], 'Başlık');
      expect(args['originX'], 300.0);
      expect(args['originY'], 20.0);
      expect(args['originWidth'], 48.0);
      expect(args['originHeight'], 40.0);
    });

    testWidgets('düğme ekran dışındayken de dolu ve ekranın içinde bir yer gönderir', (tester) async {
      final anchor = await pumpAnchor(
        tester,
        place: (child) => Stack(clipBehavior: Clip.none, children: [Positioned(left: 10, top: 900, child: child)]),
      );

      await shareText(anchor, 'metin');

      final args = Map<String, dynamic>.from(calls.single.arguments as Map);
      final origin = Rect.fromLTWH(
        args['originX'] as double,
        args['originY'] as double,
        args['originWidth'] as double,
        args['originHeight'] as double,
      );
      expect(insideScreen(origin), isTrue);
    });
  });
}
