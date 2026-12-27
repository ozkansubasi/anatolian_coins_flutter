import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/analytics/app_analytics.dart';
import '../../core/navigation.dart';
import '../../core/num_colors.dart';
import '../../core/num_text.dart';
import '../../l10n/app_localizations.dart';
import '../../models/story.dart';
import '../../prokit_ui/numistr_colors.dart';
import '../../prokit_ui/widgets/num_bottom_nav.dart';
import 'stories_api.dart';
import 'story_coin_image.dart';

/// Hikâye kartları (M62): soru → iki metin kartı → sikke ve bağlantılar.
/// Kaydırarak ya da dokunarak ilerler (sol üçte bir geri); kendiliğinden AKMAZ.
class StoryCardsScreen extends ConsumerWidget {
  final int storyId;

  const StoryCardsScreen({super.key, required this.storyId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final story = ref.watch(storyProvider(storyId));
    final dark = Theme.of(context).brightness == Brightness.dark;
    // Başlık çubuğu yok: saat / pil simgeleri önceki ekrandan kalan renkle zeminde kayboluyordu (simülatör, 27 Ara).
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarBrightness: dark ? Brightness.dark : Brightness.light,
        statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
      ),
      child: Scaffold(
        body: SafeArea(
          bottom: false,
          child: story.when(
            skipLoadingOnReload: true,
            loading: () => const _Notice(child: CircularProgressIndicator()),
            error: (_, __) => _Notice(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(l10n.translate('story_load_error'), textAlign: TextAlign.center, style: context.numText.body),
                TextButton(
                  onPressed: () => ref.invalidate(storiesProvider),
                  child: Text(l10n.translate('retry')),
                ),
              ]),
            ),
            data: (s) => s == null
                ? _Notice(
                    child: Text(l10n.translate('story_not_found'),
                        textAlign: TextAlign.center, style: context.numText.body))
                : StoryCards(key: ValueKey(s.id), story: s),
          ),
        ),
      ),
    );
  }
}

class _CloseButton extends StatelessWidget {
  const _CloseButton();

  @override
  Widget build(BuildContext context) => IconButton(
        icon: const Icon(Icons.close),
        color: context.numColors.textMuted,
        tooltip: AppLocalizations.of(context).translate('close'),
        onPressed: context.popOrGoHome,
      );
}

class _Notice extends StatelessWidget {
  final Widget child;
  const _Notice({required this.child});

  @override
  Widget build(BuildContext context) => Stack(children: [
        Center(child: Padding(padding: const EdgeInsets.all(32), child: child)),
        const PositionedDirectional(top: 8, end: 8, child: _CloseButton()),
      ]);
}

class StoryCards extends StatefulWidget {
  final Story story;
  const StoryCards({super.key, required this.story});

  @override
  State<StoryCards> createState() => _StoryCardsState();
}

class _StoryCardsState extends State<StoryCards> {
  final _pages = PageController();
  int _page = 0;
  bool _completed = false;

  Story get _story => widget.story;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _onPage(int page) {
    setState(() => _page = page);
    if (page == _story.pageCount - 1 && !_completed) {
      _completed = true;
      AppAnalytics.instance.storyComplete(_story.articleId);
    }
  }

  void _step(int by) {
    final target = _page + by;
    if (target < 0 || target >= _story.pageCount) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _pages.jumpToPage(target);
    } else {
      _pages.animateToPage(target, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.numColors;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Semantics(
            label: l10n.translate('story_progress', params: {'n': '${_page + 1}', 'total': '${_story.pageCount}'}),
            liveRegion: true,
            child: Row(children: [
              for (var i = 0; i < _story.pageCount; i++)
                Expanded(
                  child: Container(
                    height: 3,
                    margin: const EdgeInsets.symmetric(horizontal: 2),
                    decoration: BoxDecoration(
                      color: i <= _page ? c.accent : c.border,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
            ]),
          ),
        ),
        const Align(
          alignment: AlignmentDirectional.centerEnd,
          child: Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: _CloseButton()),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: (d) => _step(d.localPosition.dx < box.maxWidth / 3 ? -1 : 1),
              child: PageView(
                controller: _pages,
                onPageChanged: _onPage,
                children: [
                  _QuestionCard(story: _story),
                  for (final text in _story.cards) _TextCard(text: text),
                  _LastCard(story: _story),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Ortalanmış içerik; büyük yazıda ya da küçük ekranda kaydırılır, taşmaz.
class _CardBody extends StatelessWidget {
  final List<Widget> children;
  final CrossAxisAlignment align;

  const _CardBody({required this.children, this.align = CrossAxisAlignment.center});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(28, 8, 28, 24),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: math.max(0, box.maxHeight - 32)),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: align,
                  children: children,
                ),
              ),
            ),
          ),
        ),
      );
}

class _QuestionCard extends StatelessWidget {
  final Story story;
  const _QuestionCard({required this.story});

  @override
  Widget build(BuildContext context) {
    final t = context.numText;
    final size = math.min(230.0, MediaQuery.sizeOf(context).shortestSide * 0.6);
    return _CardBody(children: [
      if (story.coin != null) ...[
        StoryCoinImage(image: story.coin!.images.first, size: size),
        const SizedBox(height: 28),
      ],
      Text(story.question, textAlign: TextAlign.center, style: t.display),
      if (story.modernPlace.isNotEmpty) ...[
        const SizedBox(height: 12),
        Text(story.modernPlace,
            textAlign: TextAlign.center, style: t.body.copyWith(color: context.numColors.textMuted)),
      ],
      const SizedBox(height: 28),
      Text(AppLocalizations.of(context).translate('story_hint'), textAlign: TextAlign.center, style: t.caption),
    ]);
  }
}

class _TextCard extends StatelessWidget {
  final String text;
  const _TextCard({required this.text});

  @override
  Widget build(BuildContext context) => _CardBody(
        align: CrossAxisAlignment.start,
        children: [Text(text, style: context.numText.pageTitle.copyWith(fontWeight: FontWeight.w400, height: 1.5))],
      );
}

class _LastCard extends StatelessWidget {
  final Story story;
  const _LastCard({required this.story});

  /// Kurum adları; aynı atıf bir kez yazılır.
  String _credits(AppLocalizations l10n) => {
        for (final i in story.coin!.images)
          if (i.credit != null)
            i.license == null
                ? l10n.translate('image_credit_no_license', params: {'credit': i.credit!})
                : l10n.translate('image_credit', params: {'credit': i.credit!, 'license': i.license!}),
      }.join('\n');

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.numText;
    final c = context.numColors;
    final coin = story.coin;
    final credits = coin == null ? '' : _credits(l10n);
    const buttonSize = Size.fromHeight(48);
    final buttonShape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
    return _CardBody(align: CrossAxisAlignment.stretch, children: [
      if (coin != null) ...[
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 12,
          runSpacing: 12,
          children: [for (final i in coin.images.take(2)) StoryCoinImage(image: i, size: 124)],
        ),
        const SizedBox(height: 16),
        Text(l10n.translate('story_coin'), textAlign: TextAlign.center, style: t.section),
        if (credits.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(credits, textAlign: TextAlign.center, style: t.caption),
        ],
      ] else
        Text(story.question, textAlign: TextAlign.center, style: t.pageTitle),
      const SizedBox(height: 32),
      FilledButton(
        style: FilledButton.styleFrom(
            backgroundColor: numPrimary,
            foregroundColor: Colors.white,
            minimumSize: buttonSize,
            shape: buttonShape,
            textStyle: t.section),
        onPressed: () {
          AppAnalytics.instance.storyOpen(id: story.articleId, source: 'hikaye_karti');
          context.openRoute('/article/${story.articleId}');
        },
        child: Text(l10n.translate('story_read_article'), textAlign: TextAlign.center),
      ),
      if (coin != null) ...[
        const SizedBox(height: 12),
        OutlinedButton(
          style: OutlinedButton.styleFrom(
              foregroundColor: c.accent,
              side: BorderSide(color: c.accent),
              minimumSize: buttonSize,
              shape: buttonShape,
              textStyle: t.section),
          onPressed: () {
            AppAnalytics.instance.storyOpen(id: coin.id, source: 'hikaye_karti_sikke');
            context.push('/variant/${coin.id}');
          },
          child: Text(l10n.translate('story_view_coin'), textAlign: TextAlign.center),
        ),
      ],
    ]);
  }
}
