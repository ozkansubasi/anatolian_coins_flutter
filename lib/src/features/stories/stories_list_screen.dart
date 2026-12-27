import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/analytics/app_analytics.dart';
import '../../core/num_colors.dart';
import '../../core/num_text.dart';
import '../../l10n/app_localizations.dart';
import '../../models/story.dart';
import 'stories_api.dart';
import 'story_coin_image.dart';

/// "Tüm hikâyeler": yayındaki kart hikâyeleri. Toplam sayı YAZILMAZ (ürün kuralı).
class StoriesListScreen extends ConsumerWidget {
  const StoriesListScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final stories = ref.watch(storiesProvider);
    Widget notice(String key) => Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(l10n.translate(key), textAlign: TextAlign.center, style: context.numText.body),
              TextButton(
                onPressed: () => ref.invalidate(storiesProvider),
                child: Text(l10n.translate('retry')),
              ),
            ]),
          ),
        );
    return Scaffold(
      appBar: AppBar(title: Text(l10n.translate('all_stories'))),
      body: stories.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, __) => notice('story_load_error'),
        data: (list) => list.isEmpty
            ? notice('story_not_found')
            : ListView.separated(
                padding: const EdgeInsets.all(16),
                itemCount: list.length,
                separatorBuilder: (_, __) => const SizedBox(height: 12),
                itemBuilder: (_, i) => _StoryTile(story: list[i]),
              ),
      ),
    );
  }
}

class _StoryTile extends StatelessWidget {
  final Story story;
  const _StoryTile({required this.story});

  @override
  Widget build(BuildContext context) {
    final c = context.numColors;
    final t = context.numText;
    return Material(
      color: c.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: c.border)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          AppAnalytics.instance.storyOpen(id: story.articleId, source: 'tum_hikayeler');
          context.go('/stories/${story.id}');
        },
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(children: [
            if (story.coin != null)
              StoryCoinImage(image: story.coin!.images.first, size: 64)
            else
              SizedBox(width: 64, height: 64, child: Icon(Icons.menu_book_outlined, color: c.accent, size: 32)),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(story.question, style: t.section),
                if (story.modernPlace.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(story.modernPlace, style: t.caption),
                ],
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}
