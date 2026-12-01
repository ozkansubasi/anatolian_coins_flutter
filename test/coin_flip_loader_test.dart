// Tarama bekleme animasyonu: ön yüz → yarım tur → arka yüz → yarım tur → ön yüz; arka yüz ayna
// gibi ters görünmez; tek yüzde iki tarafta ön yüz; "hareketi azalt" açıkken dönmez.

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:anatolian_coins/src/features/recognition/coin_flip_loader.dart';

void main() {
  late Directory dir;
  late File on;
  late File ark;

  setUpAll(() {
    dir = Directory.systemTemp.createTempSync('flip_test');
    on = File('${dir.path}/on.jpg')..writeAsBytesSync(img.encodeJpg(img.Image(width: 40, height: 40)));
    ark = File('${dir.path}/ark.jpg')..writeAsBytesSync(img.encodeJpg(img.Image(width: 40, height: 40)));
  });

  tearDownAll(() => dir.deleteSync(recursive: true));

  String shownPath(WidgetTester tester) {
    final image = tester.widget<Image>(find.byType(Image));
    final provider = (image.image as ResizeImage).imageProvider as FileImage;
    return provider.file.path;
  }

  Future<void> pumpLoader(WidgetTester tester, {File? back, bool still = false}) async {
    await tester.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: still),
        child: Scaffold(body: Center(child: CoinFlipLoader(front: on, back: back))),
      ),
    ));
  }

  Finder flips() => find.descendant(of: find.byType(CoinFlipLoader), matching: find.byType(Transform));

  Duration at(double t) =>
      Duration(microseconds: (CoinFlipLoader.period.inMicroseconds * t).round());

  test('açı: yüzlerde bekler, yarım turlarda döner', () {
    expect(CoinFlipLoader.angleAt(0), 0);
    expect(CoinFlipLoader.angleAt(0.29), 0);
    // Curves.easeInOutCubic bir Bézier eğrisi: ortası tam π/2 değil, yakını.
    expect(CoinFlipLoader.angleAt(0.4), closeTo(math.pi / 2, 0.1));
    expect(CoinFlipLoader.angleAt(0.6), math.pi);
    expect(CoinFlipLoader.angleAt(0.9), closeTo(1.5 * math.pi, 0.1));
    expect(CoinFlipLoader.angleAt(0.9999), closeTo(2 * math.pi, 0.01));
  });

  testWidgets('ön yüzle başlar, yarım turdan sonra arka yüz, tur sonunda yine ön yüz', (tester) async {
    await pumpLoader(tester, back: ark);
    expect(shownPath(tester), on.path);

    await tester.pump(at(0.6));
    expect(shownPath(tester), ark.path);
    // Arka yüz ek bir 180° ile düzeltilir (ayna görüntüsü olmasın): iki Transform iç içe.
    expect(flips(), findsNWidgets(2));

    await tester.pump(at(0.4)); // toplam 1,0 tur
    expect(shownPath(tester), on.path);
  });

  testWidgets('tek yüzlü taramada arka tarafta da ön yüz görünür', (tester) async {
    await pumpLoader(tester);
    await tester.pump(at(0.6));
    expect(shownPath(tester), on.path);
  });

  testWidgets('hareketi azalt açıkken döndürme yok, yüzler yerinde değişir', (tester) async {
    await pumpLoader(tester, back: ark, still: true);
    expect(flips(), findsNothing);
    expect(shownPath(tester), on.path);
    await tester.pump(at(0.6));
    expect(flips(), findsNothing);
    expect(shownPath(tester), ark.path);
  });
}
