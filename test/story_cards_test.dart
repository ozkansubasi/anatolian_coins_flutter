import 'package:anatolian_coins/src/core/api_client.dart';
import 'package:anatolian_coins/src/core/locale_provider.dart';
import 'package:anatolian_coins/src/features/articles/editors_pick_card.dart';
import 'package:anatolian_coins/src/features/stories/stories_list_screen.dart';
import 'package:anatolian_coins/src/features/stories/story_cards_screen.dart';
import 'package:anatolian_coins/src/core/navigation.dart';
import 'package:anatolian_coins/src/l10n/app_localizations.dart';
import 'package:anatolian_coins/src/models/story.dart';
import 'package:anatolian_coins/src/prokit_ui/widgets/num_bottom_nav.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

Map<String, dynamic> _story(int id, {bool coin = true}) => {
      'id': id,
      'article_id': id + 1000,
      'question': 'Soru $id?',
      'place': 'Byzantion',
      'modern_place': 'Bugünkü İstanbul',
      'cards': ['Birinci metin.', 'İkinci metin.'],
      'coin': coin
          ? {
              'id': 39036,
              'title': 'x',
              'images': [
                {'thumb_url': 'https://example.test/1.jpg', 'credit': 'Berlin', 'license': 'PDM 1.0'},
                {'thumb_url': 'https://example.test/2.jpg', 'credit': 'Berlin', 'license': 'PDM 1.0'},
              ],
            }
          : null,
    };

/// Ağa çıkmaz: `/stories` listeyi, diğer her şey günün yazısını döner.
class _Api implements ApiClient {
  final Map<String, dynamic>? today;
  final bool available;
  _Api({this.today, this.available = true});

  @override
  late final Dio dio = Dio()
    ..interceptors.add(InterceptorsWrapper(onRequest: (o, h) => h.resolve(Response(requestOptions: o, statusCode: 200, data: {
          'data': o.path == '/stories'
              ? [_story(1), _story(2, coin: false)]
              : {
                  'id': 5, 'title': 'Yazı başlığı', 'intro': '', 'category': 'c', 'category_id': 1,
                  'created': '2026-12-27 00:00:00', 'story': today, 'stories_available': available,
                },
        }))));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Tr extends StateNotifier<Locale> implements LocaleNotifier {
  _Tr() : super(const Locale('tr'));

  @override
  Future<void> setLocale(Locale locale) async => state = locale;
}

Widget _page(String name) => Builder(
    builder: (context) => Scaffold(appBar: AppBar(leading: context.returnLeading), body: Text(name)));

/// Dallar app_router.dart ile aynı düzende.
Future<void> _pump(WidgetTester tester, _Api api, {String at = '/', double scale = 1}) async {
  Widget cards(BuildContext _, GoRouterState s) => StoryCardsScreen(storyId: int.parse(s.pathParameters['id']!));
  final router = GoRouter(initialLocation: at, routes: [
    StatefulShellRoute.indexedStack(builder: (_, __, shell) => NumShellScaffold(navigationShell: shell), branches: [
      StatefulShellBranch(routes: [
        GoRoute(
          path: '/',
          builder: (_, __) => const Scaffold(body: SingleChildScrollView(child: EditorsPickCard())),
          routes: [
            GoRoute(path: 'story/:id', builder: cards),
            GoRoute(
                path: 'stories',
                builder: (_, __) => const StoriesListScreen(),
                routes: [GoRoute(path: ':id', builder: cards)]),
          ],
        ),
      ]),
      StatefulShellBranch(routes: [
        GoRoute(path: '/browse', builder: (_, __) => _page('browse')),
        GoRoute(path: '/variant/:id', builder: (_, s) => _page('sikke ${s.pathParameters['id']}')),
      ]),
      StatefulShellBranch(routes: [GoRoute(path: '/recognition', builder: (_, __) => _page('tara'))]),
      StatefulShellBranch(routes: [GoRoute(path: '/favorites', builder: (_, __) => _page('favori'))]),
      StatefulShellBranch(routes: [
        GoRoute(path: '/account', builder: (_, __) => _page('hesap')),
        GoRoute(path: '/article/:id', builder: (_, s) => _page('yazı ${s.pathParameters['id']}')),
      ]),
    ]),
  ]);
  await tester.pumpWidget(ProviderScope(
    overrides: [apiClientProvider.overrideWithValue(api), localeProvider.overrideWith((ref) => _Tr())],
    child: MaterialApp.router(
      routerConfig: router,
      locale: const Locale('tr'),
      supportedLocales: const [Locale('tr'), Locale('en')],
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
    ),
  ));
  await _settle(tester);
}

/// Görsel yer tutucuları yüzünden `pumpAndSettle` yerine sabit kareler.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _tapPage(WidgetTester tester, {bool back = false}) async {
  final box = tester.getRect(find.byType(PageView));
  await tester.tapAt(Offset(box.left + box.width * (back ? 0.15 : 0.8), box.top + 12));
  await _settle(tester);
}

void main() {
  test('eksik hikâye hiç gösterilmez; https dışı görsel sikkeyi düşürür', () {
    expect(Story.tryParse(null), isNull);
    expect(Story.tryParse({..._story(1), 'question': ' '}), isNull);
    expect(Story.tryParse({..._story(1), 'cards': []}), isNull);
    expect(Story.tryParse({..._story(1), 'coin': {'id': 3, 'images': [{'thumb_url': 'http://x/1.jpg'}]}})!.coin, isNull);
    expect(Story.tryParse(_story(1))!.pageCount, 4);
  });

  testWidgets('hikâyesiz gün: yazı kartı; sunucu hikâye bildirmezse "Tüm hikâyeler" yok', (tester) async {
    await _pump(tester, _Api(available: false));
    expect(find.text('Yazı başlığı'), findsOneWidget);
    expect(find.text('Tüm hikâyeler'), findsNothing);
  });

  testWidgets('ana sayfa → kartlar → sikke → geri aynı karta; yazı → geri hikâyeye; kapat → ana sayfa', (tester) async {
    await _pump(tester, _Api(today: _story(1)));
    expect(find.text('Bugünkü İstanbul · 4 kart'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('story-card')));
    await _settle(tester);
    expect(find.text('Soru 1?'), findsOneWidget);

    await _tapPage(tester);
    expect(find.text('Birinci metin.'), findsOneWidget);
    await _tapPage(tester);
    expect(find.text('İkinci metin.'), findsOneWidget);
    await _tapPage(tester, back: true);
    expect(find.text('Birinci metin.'), findsOneWidget);
    await tester.drag(find.byType(PageView), const Offset(-600, 0));
    await _settle(tester);
    await _tapPage(tester);
    expect(find.text('Görsel: Berlin · PDM 1.0'), findsOneWidget);
    await _tapPage(tester);
    expect(find.text('Sikkeyi incele'), findsOneWidget);

    await tester.tap(find.text('Sikkeyi incele'));
    await _settle(tester);
    expect(find.text('sikke 39036'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await _settle(tester);
    expect(find.text('Sikkeyi incele'), findsOneWidget);

    await tester.tap(find.text('Yazının tamamını oku'));
    await _settle(tester);
    expect(find.text('yazı 1001'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await _settle(tester);
    expect(find.text('Yazının tamamını oku'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.close));
    await _settle(tester);
    expect(find.byKey(const ValueKey('story-card')), findsOneWidget);
  });

  testWidgets('liste → sikkesiz hikâye → kapat listeye döner', (tester) async {
    await _pump(tester, _Api());
    await tester.tap(find.text('Tüm hikâyeler'));
    await _settle(tester);
    await tester.tap(find.text('Soru 2?'));
    await _settle(tester);
    for (var i = 0; i < 3; i++) {
      await _tapPage(tester);
    }
    expect(find.text('Yazının tamamını oku'), findsOneWidget);
    expect(find.text('Sikkeyi incele'), findsNothing);
    await tester.tap(find.byIcon(Icons.close));
    await _settle(tester);
    expect(find.text('Soru 1?'), findsOneWidget);
  });

  testWidgets('bulunamayan hikâye: ileti ve kapatma', (tester) async {
    await _pump(tester, _Api(), at: '/story/99');
    expect(find.text('Bu hikâye şu anda gösterilemiyor.'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close));
    await _settle(tester);
    expect(find.text('Yazı başlığı'), findsOneWidget);
  });

  testWidgets('küçük ekran ve büyük puntoda taşma yok', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _pump(tester, _Api(today: _story(1)), at: '/story/1', scale: 1.6);
    for (var i = 0; i < 4; i++) {
      expect(tester.takeException(), isNull);
      await _tapPage(tester);
    }
  });
}
