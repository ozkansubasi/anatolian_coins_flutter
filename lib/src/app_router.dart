import 'dart:async';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/app_log.dart';
import 'core/analytics/app_analytics.dart';
import 'core/analytics/consent_prompt.dart';
import 'features/stories/stories_list_screen.dart';
import 'features/stories/story_cards_screen.dart';
import 'features/home/prokit_home_screen.dart';
import 'features/variants/prokit_variant_list_page.dart';
import 'features/variants/prokit_variant_detail_page.dart';
import 'features/account/account_screen.dart';
import 'features/account/delete_account_screen.dart';
import 'features/subscription/prokit_subscription_page.dart';
import 'features/subscription/prokit_university_form_screen.dart';
import 'features/recognition/prokit_camera_screen.dart';
import 'features/recognition/prokit_image_preview_screen.dart';
import 'features/recognition/prokit_recognition_results_screen.dart';
import 'features/settings/settings_screen.dart';
import 'features/articles/prokit_blog_list_screen.dart';
import 'features/articles/prokit_article_detail_screen.dart';
import 'features/explore/regions_list_page.dart';
import 'features/explore/mints_list_page.dart';
import 'features/favorites/favorites_page.dart';
import 'features/history/history_page.dart';
import 'features/collections/collections_page.dart';
import 'features/collections/collection_detail_page.dart';
import 'features/auth/login_screen.dart';
import 'features/auth/register_screen.dart';
import 'features/legal/legal.dart';
import 'features/assistant/assistant_screen.dart';
import 'prokit_ui/widgets/num_bottom_nav.dart';

/// Stream -> Listenable köprüsü: stream bir olay yayınlayınca router'ı yeniler.
class GoRouterRefreshStream extends ChangeNotifier {
  late final StreamSubscription<dynamic> _sub;
  GoRouterRefreshStream(Stream<dynamic> stream) {
    _sub = stream.asBroadcastStream().listen((_) => notifyListeners());
  }
  @override
  void dispose() { _sub.cancel(); super.dispose(); }
}

/// Alt çubuğun dalları. Sıra [NumBottomNav] ile birebir aynıdır.
///
/// Kural (2026-09-21): başka sekmelerden de açılan ekranlar (sikke detayı,
/// makale, koleksiyon, Menü sayfaları) bir dala AİT olsa da `context.push` ile
/// açılır. go_router bu durumda sayfayı bulunulan sekmenin ÜSTÜNE koyar: alt
/// çubuk görünür kalır, sekme değişmez, geri tuşu doğru yere döner. `go` ise
/// sahibi olan sekmeye atlar ve geri dönüş kalmaz (ölçüldü: go_router 14.8.1).
enum ShellBranch { home, browse, scan, favorites, menu }

/// Ekranda en üstte duran eşleşmeler. `context.push` ile açılan sayfa yapılandırmada
/// ImperativeRouteMatch olarak durur (kabuk dalının içinde de olabilir) ve RouteMatchList'in
/// `uri` / `fullPath`'inden DIŞLANIR; eskiden günlük ve analitik itilen sayfayı görmüyordu.
@visibleForTesting
RouteMatchList topRouteMatches(RouteMatchList list) {
  RouteMatchBase? m = list.isEmpty ? null : list.matches.last;
  while (m is ShellRouteMatch) {
    m = m.matches.isEmpty ? null : m.matches.last;
  }
  if (m is ImperativeRouteMatch) return topRouteMatches(m.matches);
  return list;
}

/// Tek yönlendirici örneği. Eskiden kök widget her yeniden çizildiğinde
/// `appRouter(ref)` yeni bir GoRouter kuruyordu: dil ya da tema değişince
/// (ve her hot reload'da) gezinme geçmişi sıfırlanıp Ana Sayfa'ya dönülüyordu
/// (2026-09-26 cihaz incelemesi).
final appRouterProvider = Provider<GoRouter>((ref) => appRouter());

Widget _storyCards(BuildContext context, GoRouterState state) =>
    StoryCardsScreen(storyId: int.tryParse(state.pathParameters['id'] ?? '') ?? 0);

GoRouter appRouter() {
  // ❌ REMOVED: GoRouter refresh on auth changes causes navigation loops
  // Each page handles its own auth state with ref.watch()

  final router = GoRouter(
    // No refreshListenable - pages manage their own auth state
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            ConsentGate(child: NumShellScaffold(navigationShell: navigationShell)),
        branches: [
          // --- Ana Sayfa ---
          StatefulShellBranch(routes: [
            GoRoute(
              path: '/',
              builder: (context, state) => const ProkitHomeScreen(),
              // Hikâye kartları (M62): Ana Sayfa'nın altında. `go` ile açılır; adres böylece yığında kalır ve
              // yazıdan geri dönülünce hikâyeye gelinir (`push` edilen sayfa `from` adresine yansımıyor).
              routes: [
                GoRoute(path: 'story/:id', builder: _storyCards),
                GoRoute(
                  path: 'stories',
                  builder: (context, state) => const StoriesListScreen(),
                  routes: [GoRoute(path: ':id', builder: _storyCards)],
                ),
              ],
            ),
          ]),

          // --- Keşfet ---
          StatefulShellBranch(routes: [
            GoRoute(
              path: '/browse',
              builder: (context, state) => const ProkitVariantListPage(),
            ),
            GoRoute(
              path: '/variant/:id',
              builder: (context, state) {
                final id = int.tryParse(state.pathParameters['id'] ?? '') ?? 0;
                return ProkitVariantDetailPage(articleId: id);
              },
            ),
          ]),

          // --- Tara ---
          StatefulShellBranch(routes: [
            GoRoute(
              path: '/recognition',
              builder: (context, state) => const ProkitCameraScreen(),
              routes: [
                GoRoute(
                  path: 'preview',
                  builder: (context, state) {
                    // Can be String (single image) or Map (dual images)
                    final imageData = state.extra;
                    return ProkitImagePreviewScreen(imageData: imageData);
                  },
                ),
                GoRoute(
                  path: 'results',
                  builder: (context, state) {
                    // Can be String (single image) or Map (dual images)
                    final imageData = state.extra;
                    return ProkitRecognitionResultsScreen(imageData: imageData);
                  },
                ),
              ],
            ),
          ]),

          // --- Favoriler (koleksiyonlar ve tarama geçmişi de burada) ---
          StatefulShellBranch(routes: [
            GoRoute(
              path: '/favorites',
              builder: (context, state) => const FavoritesPage(),
            ),
            GoRoute(
              path: '/collections',
              builder: (context, state) => const CollectionsPage(),
            ),
            GoRoute(
              path: '/collection/:id',
              builder: (context, state) {
                final id = int.tryParse(state.pathParameters['id'] ?? '') ?? 0;
                return CollectionDetailPage(collectionId: id);
              },
            ),
            GoRoute(
              path: '/history',
              builder: (context, state) => const HistoryPage(),
            ),
          ]),

          // --- Menü: alt çubukta hedefi yok (Menü bir alt sayfa açar), ama
          // bu rotalar kabuğun içinde kalsın diye bir dala bağlı. ---
          StatefulShellBranch(routes: [
            GoRoute(
              path: '/account',
              builder: (context, state) => const AccountScreen(),
            ),
            // App Store 5.1.1(v): hesabı uygulama içinden silme (Hesabım'dan push)
            GoRoute(
              path: '/delete-account',
              builder: (context, state) => const DeleteAccountScreen(),
            ),
            GoRoute(
              path: '/settings',
              builder: (context, state) => const SettingsScreen(),
            ),
            GoRoute(
              path: '/assistant',
              builder: (context, state) => AssistantScreen(
                initialQuestion: state.uri.queryParameters['q'],
              ),
            ),
            GoRoute(
              path: '/regions',
              builder: (context, state) => const RegionsListPage(),
            ),
            GoRoute(
              path: '/mints',
              builder: (context, state) => const MintsListPage(),
            ),
            GoRoute(
              path: '/blog',
              builder: (context, state) => const ProkitBlogListScreen(),
            ),
            GoRoute(
              path: '/article/:id',
              builder: (context, state) {
                final id = int.tryParse(state.pathParameters['id'] ?? '') ?? 0;
                return ProkitArticleDetailScreen(articleId: id);
              },
            ),
            GoRoute(
              path: '/login',
              builder: (context, state) => const LoginScreen(),
            ),
            GoRoute(
              path: '/register',
              builder: (context, state) => const RegisterScreen(),
            ),
            GoRoute(
              path: '/subscription',
              builder: (context, state) => const ProkitSubscriptionPage(),
            ),
            GoRoute(
              path: '/university-application',
              builder: (context, state) => const ProkitUniversityFormScreen(),
            ),
            // Legal pages
            GoRoute(
              path: '/terms-of-service',
              builder: (context, state) => const TermsOfServicePage(),
            ),
            GoRoute(
              path: '/privacy-policy',
              builder: (context, state) => const PrivacyPolicyPage(),
            ),
            GoRoute(
              path: '/kvkk',
              builder: (context, state) => const KvkkPage(),
            ),
            GoRoute(
              path: '/subscription-agreement',
              builder: (context, state) => const SubscriptionAgreementPage(),
            ),
          ]),
        ],
      ),
    ],
  );
  // Ekran geçişleri hata günlüğüne: bir hatanın hangi ekranda çıktığı görünsün.
  // routerDelegate yalnız go/pop'ta haber veriyor; context.push ile açılan sayfalar
  // (sikke ayrıntısı, yazı) hiç görünmüyordu (cihaz, 13 Kas 2026). Push'ta da haber veren
  // routeInformationProvider eklendi; yapılandırma kare sonunda okunur (o an güncel).
  String? last;
  late void Function() logNavigation;
  void onNavigation() => WidgetsBinding.instance.addPostFrameCallback((_) => logNavigation());
  router.routerDelegate.addListener(onNavigation);
  router.routeInformationProvider.addListener(onNavigation);
  logNavigation = () {
    final config = topRouteMatches(router.routerDelegate.currentConfiguration);
    final loc = config.uri.toString();
    if (loc == last) return;
    appLog('NAV', last = loc);
    // Analitik: ekran adı kalıptır (`/variant/:id`), somut kimlik değil; sikke ve
    // yazı kimliği ayrı olayla gider (katalog kimliği kişisel veri değildir).
    AppAnalytics.instance.screenView(config.fullPath);
    final id = int.tryParse(config.pathParameters['id'] ?? '');
    if (id != null && config.fullPath == '/variant/:id') {
      AppAnalytics.instance.viewItem(id);
    } else if (id != null && config.fullPath == '/article/:id') {
      AppAnalytics.instance.selectArticle(id);
    }
  };
  return router;
}
