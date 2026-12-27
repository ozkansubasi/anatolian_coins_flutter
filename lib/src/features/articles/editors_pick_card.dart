import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../prokit_ui/widgets/num_bottom_nav.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../core/num_colors.dart';
import '../../core/num_text.dart';
import '../../models/story.dart';
import '../stories/story_coin_image.dart';
import '../../l10n/app_localizations.dart';
import '../../models/article.dart';
import 'articles_api.dart';
import '../../core/analytics/app_analytics.dart';

/// Günün hikâyesi kartı (28 Kas 2026; eski adı Editor's Pick): API 1.31.0 `/articles/featured` o sabah
/// yayımlanan yazıyı, yoksa sikkeye bağlı yazılarda günlük dönüşümü verir; varsa hikâyenin sikkesi de görünür.
class EditorsPickCard extends ConsumerWidget {
  const EditorsPickCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);

    // Future ARTIK build() icinde kurulmuyor (bkz. featuredArticleProvider yorumu).
    final featured = ref.watch(featuredArticleProvider);

    return featured.when(
      loading: () => _LoadingCard(l10n: l10n, theme: theme),
      error: (error, _) => _ErrorCard(
        l10n: l10n,
        theme: theme,
        error: error.toString(),
        onRetry: () => ref.invalidate(featuredArticleProvider),
      ),
      data: (article) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (article.story case final story?)
            _StoryCard(story: story)
          else
            _ArticleCard(article: article, l10n: l10n, theme: theme),
          if (article.storiesAvailable)
            Align(
              child: TextButton(
                onPressed: () => context.go('/stories'),
                style: TextButton.styleFrom(foregroundColor: context.numColors.accent),
                child: Text(l10n.translate('all_stories')),
              ),
            ),
        ],
      ),
    );
  }
}

/// O günün yazısının kart hikâyesi varsa (API 1.35.0): sikke, soru, yer; dokununca kartlar açılır.
class _StoryCard extends StatelessWidget {
  final Story story;

  const _StoryCard({required this.story});

  @override
  Widget build(BuildContext context) {
    final t = context.numText;
    final cards = AppLocalizations.of(context).translate('story_card_count', params: {'n': '${story.pageCount}'});
    return Material(
      elevation: 1,
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        key: const ValueKey('story-card'),
        borderRadius: BorderRadius.circular(16),
        onTap: () {
          AppAnalytics.instance.storyOpen(id: story.articleId, source: 'gunun_hikayesi');
          context.go('/story/${story.id}');
        },
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (story.coin != null) ...[
                Center(child: StoryCoinImage(image: story.coin!.images.first, size: 150)),
                const SizedBox(height: 16),
              ],
              Text(story.question, style: t.pageTitle),
              const SizedBox(height: 6),
              Text([if (story.modernPlace.isNotEmpty) story.modernPlace, cards].join(' · '), style: t.caption),
            ],
          ),
        ),
      ),
    );
  }
}

/// Article Card Widget
class _ArticleCard extends StatelessWidget {
  final Article article;
  final AppLocalizations l10n;
  final ThemeData theme;

  const _ArticleCard({
    required this.article,
    required this.l10n,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    final dateFormat = DateFormat.yMMMd(l10n.locale.languageCode);
    final formattedDate = dateFormat.format(article.created);

    // GERCEK KART: onceden hem dis Container hem bu Material vardi ve ikisi de
    // seffafti; blok "kart" gibi degil, sayfaya yapisik bir metin blogu gibi
    // duruyordu. Artik yuzey rengi + hafif yukselti tasiyor.
    return Material(
      elevation: 1,
      color: theme.colorScheme.surfaceContainerLow,
      shadowColor: theme.colorScheme.shadow,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: () {
          AppAnalytics.instance.storyOpen(id: article.id, source: 'gunun_hikayesi');
          context.openRoute('/article/${article.id}');
        },
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // SIRA: once KONU BASLIGI, sonra kategori etiketi (2026-09-20).
              // Kategori rozeti basligin ustundeydi; kart once "Semboller" diye
              // aciliyor, asil konu ikinci planda kaliyordu.
              // ("Editör'den" basligi burada YOK: bolum basligiyla ayni metin.)
              Text(
                article.title,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: theme.colorScheme.onSurface,
                  height: 1.2,
                  fontSize: 16,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),

              const SizedBox(height: 8),

              // Kategori etiketi (tag) -- basliktan SONRA
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: theme.colorScheme.secondary.withOpacity(0.18),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  article.category,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.secondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),

              const SizedBox(height: 8),

              // Article Intro (preview text)
              if (article.intro != null && article.intro!.isNotEmpty)
                Text(
                  article.intro!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    height: 1.3,
                    fontSize: 12,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),

              // Hikâyenin sikkesi (API 1.31.0): yazıdaki ilk görselli sikke; dokununca sikke detayı.
              if (article.coin != null) ...[
                const SizedBox(height: 12),
                _StoryCoinRow(coin: article.coin!, label: l10n.translate('story_coin'), theme: theme),
              ],

              const SizedBox(height: 12),

              // Footer - Date and Read More
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  // Published date
                  Row(
                    children: [
                      Icon(
                        Icons.schedule_rounded,
                        size: 12,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        formattedDate,
                        style: TextStyle(
                          fontSize: 12,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                  // Read More button
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        l10n.translate('read_more'),
                        style: TextStyle(
                          fontSize: 12,
                          color: theme.colorScheme.primary,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        Icons.arrow_forward_rounded,
                        size: 14,
                        color: theme.colorScheme.primary,
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Günün hikâyesindeki sikke: küçük görsel + "Hikâyenin sikkesi" + katalog adı; dokununca sikke detayı.
class _StoryCoinRow extends StatelessWidget {
  final StoryCoin coin;
  final String label;
  final ThemeData theme;

  const _StoryCoinRow({required this.coin, required this.label, required this.theme});

  @override
  Widget build(BuildContext context) {
    final muted = theme.colorScheme.onSurfaceVariant;
    return InkWell(
      key: const ValueKey('story-coin'),
      onTap: () {
        AppAnalytics.instance.storyOpen(id: coin.id, source: 'hikaye_sikkesi');
        context.openRoute('/variant/${coin.id}');
      },
      borderRadius: BorderRadius.circular(10),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              width: 48,
              height: 48,
              child: coin.thumbUrl == null
                  ? ColoredBox(color: theme.colorScheme.surfaceContainerHighest,
                      child: Icon(Icons.toll_outlined, color: muted, size: 22))
                  : CachedNetworkImage(
                      imageUrl: coin.thumbUrl!,
                      fit: BoxFit.cover,
                      errorWidget: (_, __, ___) => ColoredBox(color: theme.colorScheme.surfaceContainerHighest,
                          child: Icon(Icons.toll_outlined, color: muted, size: 22)),
                    ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: theme.textTheme.labelSmall?.copyWith(color: muted, fontWeight: FontWeight.w600)),
                if (coin.title.isNotEmpty)
                  Text(
                    coin.title,
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurface),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
          Icon(Icons.chevron_right, size: 18, color: muted),
        ],
      ),
    );
  }
}

/// Loading State Card
class _LoadingCard extends StatelessWidget {
  final AppLocalizations l10n;
  final ThemeData theme;

  const _LoadingCard({
    required this.l10n,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      elevation: 2,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.outlineVariant,
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  width: 120,
                  height: 20,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.outlineVariant,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Container(
              width: double.infinity,
              height: 24,
              decoration: BoxDecoration(
                color: theme.colorScheme.outlineVariant,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              height: 24,
              decoration: BoxDecoration(
                color: theme.colorScheme.outlineVariant,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              height: 16,
              decoration: BoxDecoration(
                color: theme.colorScheme.outlineVariant,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              height: 16,
              decoration: BoxDecoration(
                color: theme.colorScheme.outlineVariant,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            const SizedBox(height: 6),
            Container(
              width: MediaQuery.of(context).size.width * 0.6,
              height: 16,
              decoration: BoxDecoration(
                color: theme.colorScheme.outlineVariant,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Error State Card
class _ErrorCard extends StatelessWidget {
  final AppLocalizations l10n;
  final ThemeData theme;
  final String error;
  final VoidCallback onRetry;

  const _ErrorCard({
    required this.l10n,
    required this.theme,
    required this.error,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      elevation: 1,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: theme.colorScheme.errorContainer.withOpacity(0.3),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          children: [
            Icon(
              Icons.error_outline_rounded,
              color: theme.colorScheme.error,
              size: 32,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.translate('editors_pick'),
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: theme.colorScheme.onErrorContainer,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    l10n.translate('error_loading_article'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onErrorContainer.withOpacity(0.8),
                    ),
                  ),
                  // Gercek hata metni: onceki surumde `error` alani aliniyor ama
                  // HIC gosterilmiyordu -- hata sessizce yutuluyordu.
                  const SizedBox(height: 4),
                  Text(
                    error,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onErrorContainer.withOpacity(0.6),
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            // Dokunma hedefi: IconButton varsayilan olarak 48x48 saglar.
            IconButton(
              onPressed: onRetry,
              tooltip: l10n.translate('retry'),
              icon: Icon(
                Icons.refresh_rounded,
                color: theme.colorScheme.error,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
