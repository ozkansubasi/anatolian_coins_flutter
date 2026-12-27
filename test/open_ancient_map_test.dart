import 'package:anatolian_coins/src/features/map/ancient_map_widget.dart';
import 'package:anatolian_coins/src/features/map/map_locations_api.dart';
import 'package:anatolian_coins/src/features/map/open_ancient_map.dart';
import 'package:anatolian_coins/src/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import 'helpers/fake_google_maps.dart';

/// Ağ yok: kart yalnız kent adını gösterir.
class _NoLocations implements MapLocationsApi {
  @override
  Future<List<MapLocation>> inBounds({
    required double swLat,
    required double swLng,
    required double neLat,
    required double neLng,
    required String lang,
  }) async =>
      const [];

  @override
  Future<String?> summary(String id, String lang) async => null;
}

/// Ana sayfadan açılan haritada yazı okunup geri dönülünce harita kaldığı yerde açılır (27 Ara 2026).
void main() {
  setUp(() {
    rootBundle.clear();
    FakeGoogleMapsPlatform.install();
  });

  Future<GoRouter> pumpHome(WidgetTester tester) async {
    tester.view.physicalSize = const Size(844, 390);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final router = GoRouter(routes: [
      GoRoute(
        path: '/',
        builder: (context, _) => Scaffold(
          body: TextButton(onPressed: () => openAncientMap(context, isPro: false), child: const Text('home')),
        ),
      ),
      GoRoute(path: '/article/:id', builder: (_, s) => Scaffold(body: Text('article ${s.pathParameters['id']}'))),
    ]);
    await tester.pumpWidget(ProviderScope(
      overrides: [mapLocationsApiProvider.overrideWithValue(_NoLocations())],
      child: MaterialApp.router(
        routerConfig: router,
        locale: const Locale('tr'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: const [Locale('tr'), Locale('en')],
      ),
    ));
    await tester.pump();
    return router;
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
  }

  Future<void> openArticle(WidgetTester tester) async {
    await tester.tap(find.text('home'));
    await settle(tester);
    final page = tester.widget<FullScreenAncientMapPage>(find.byType(FullScreenAncientMapPage));
    page.onOpenArticle!(7, const AncientMapView(center: LatLng(36.9, 34.9), zoom: 9, cityName: 'Tarsus'));
    await settle(tester);
    expect(find.text('article 7'), findsOneWidget);
    expect(find.byType(FullScreenAncientMapPage), findsNothing);
  }

  testWidgets('yazıdan geri: harita aynı yerde, kentin kartı açık; haritadan geri: ana sayfa', (tester) async {
    final router = await pumpHome(tester);
    await openArticle(tester);

    router.pop();
    await settle(tester);
    expect(find.byType(FullScreenAncientMapPage), findsOneWidget);
    final camera = tester.widget<GoogleMap>(find.byType(GoogleMap)).initialCameraPosition;
    expect(camera.target, const LatLng(36.9, 34.9));
    expect(camera.zoom, 9);
    expect(find.text('Tarsus'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.arrow_back));
    await settle(tester);
    expect(find.byType(FullScreenAncientMapPage), findsNothing);
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets('yazıdan başka ekrana gidilirse harita kendiliğinden açılmaz', (tester) async {
    final router = await pumpHome(tester);
    await openArticle(tester);
    router.go('/');
    await settle(tester);
    expect(find.byType(FullScreenAncientMapPage), findsNothing);
    expect(find.text('home'), findsOneWidget);
  });
}
