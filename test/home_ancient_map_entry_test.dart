import 'package:anatolian_coins/src/features/home/widgets/ancient_map_card.dart';
import 'package:anatolian_coins/src/features/map/ancient_map_widget.dart';
import 'package:anatolian_coins/src/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/fake_google_maps.dart';

const _delegates = [
  AppLocalizations.delegate,
  GlobalMaterialLocalizations.delegate,
  GlobalWidgetsLocalizations.delegate,
  GlobalCupertinoLocalizations.delegate,
];

/// Ana sayfadaki "Antik Harita" girişi ve haritanın sikkesiz (Anadolu geneli) açılışı.
void main() {
  setUp(() {
    rootBundle.clear();
    FakeGoogleMapsPlatform.install();
  });

  for (final lang in ['tr', 'en']) {
    testWidgets('$lang: kart dar ekranda ve büyük puntoda taşmaz, dokunulur', (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var taps = 0;
      await tester.pumpWidget(MaterialApp(
        locale: Locale(lang),
        localizationsDelegates: _delegates,
        supportedLocales: const [Locale('tr'), Locale('en')],
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.6)),
          child: child!,
        ),
        home: Scaffold(body: SingleChildScrollView(child: AncientMapCard(onTap: () => taps++))),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.text(lang == 'tr' ? 'Antik Harita' : 'Ancient Map'));
      expect(taps, 1);
    });
  }

  testWidgets('harita koordinatsız açılır: başlık Antik Harita, seçili yer ve konum düğmesi yok', (tester) async {
    tester.view.physicalSize = const Size(844, 390);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const ProviderScope(
      child: MaterialApp(
        locale: Locale('tr'),
        localizationsDelegates: _delegates,
        supportedLocales: [Locale('tr'), Locale('en')],
        home: FullScreenAncientMapPage(),
      ),
    ));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
    expect(find.text('Antik Harita'), findsOneWidget);
    expect(find.byIcon(Icons.my_location), findsNothing);
    expect(find.byIcon(Icons.close), findsNothing);
  });
}
