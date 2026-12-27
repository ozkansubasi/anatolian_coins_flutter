import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../l10n/app_localizations.dart';
import '../../prokit_ui/numistr_colors.dart';
import '../../core/coin_format.dart';
import '../../core/navigation.dart';
import '../../core/num_colors.dart';
import '../../core/num_text.dart';
import '../../core/review_prompt.dart';
import 'coin_flip_loader.dart';
import 'modern_coin_text.dart';
import 'recognition_service.dart';
import 'scan_share.dart';
import 'scan_share_card.dart';
import 'world_coin_text.dart';
import '../history/scan_history_service.dart';
import '../../widgets/coin_list.dart';
import '../settings/settings_provider.dart';

/// Tarama bekleme metni. Sunucu ilk turda doğrulayamazsa sikkeyi farklı açılarla yeniden arar (AI14,
/// doğrulanmayan tarama ~14 sn); yanıt tek parça geldiği için geçiş süreye bağlıdır: ilk turda
/// doğrulanan tarama genelde bu süreden önce biter ve ikinci metni görmez.
/// Belirsiz (doğrulanmamış) sonuçta ekranın bölümleri.
enum UncertainSection { referenceLead, references, catalogBand, scopeNote, identification, candidates }

/// Belirsiz sonuçta bölümlerin sırası (kullanıcı kararı, 6 Ara 2026; pano NT-261206-143455k9).
///
/// Tarama birkaç koldan aranır. Sonuç başka koldan (Roma imparatorluk tipleri) geldiyse İLK mesaj odur; kendi
/// kataloğumuzda eşleşme olmadığı rozetle söylenir ve dönem kartı listeden SONRA gelir. Eski düzen her durumda
/// "Kesin eşleşme bulunamadı" uyarısıyla açılıyordu: listenin ilk sırasında doğru tip dururken ilk izlenim
/// "tanıyamadı" oluyordu. Başka koldan sonuç yoksa mesaj katalogundur ("Anatolian Coins kataloğunda eşleşme yok").
List<UncertainSection> uncertainSections({
  required bool hasReferences,
  required bool outOfCatalog,
  required bool hasIdent,
  required bool hasCandidates,
}) =>
    [
      if (hasReferences) ...[
        UncertainSection.referenceLead,
        UncertainSection.references,
      ] else ...[
        UncertainSection.catalogBand,
        if (outOfCatalog) UncertainSection.scopeNote,
      ],
      if (hasIdent) UncertainSection.identification,
      if (hasCandidates) UncertainSection.candidates,
    ];

/// Üst şeritteki özet satırı ("Taradığınız sikke"nin altı): sonuç hangi koldan geldiyse onu söyler.
String scanSummary(AppLocalizations l10n, {required bool uncertain, required int matches, required int references}) {
  if (references > 0) {
    return references == 1
        ? l10n.translate('reference_count_one')
        : l10n.translate('reference_count', params: {'n': '$references'});
  }
  if (matches == 0) return l10n.translate('no_catalog_match');
  return l10n.translate(uncertain ? 'near_candidates_count' : 'possible_matches', params: {'n': '$matches'});
}

/// İlk mesaj, sonuç Roma imparatorluk kolundan geldiğinde: bilgi bandı + "kataloğumuzda eşleşme yok" rozeti.
/// Uyarı rengi kullanılmaz (başarısızlık değil); renkler uygulamanın altın tonlarıdır.
class ReferenceLead extends StatelessWidget {
  final AppLocalizations l10n;
  const ReferenceLead({super.key, required this.l10n});

  @override
  Widget build(BuildContext context) {
    final t = context.numText;
    final c = context.numColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: numPrimary.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Icon(Icons.menu_book_outlined, color: c.accent, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text(l10n.translate('reference_found'), style: t.value.copyWith(color: c.text)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: c.border),
          ),
          child: Text(l10n.translate('no_catalog_match'), style: t.caption),
        ),
      ],
    );
  }
}

/// Başka koldan sonuç yokken ilk mesaj: kendi kataloğumuzda eşleşme yok (altında en yakın adaylar listelenir).
class NoCatalogMatchBand extends StatelessWidget {
  final AppLocalizations l10n;
  const NoCatalogMatchBand({super.key, required this.l10n});

  @override
  Widget build(BuildContext context) {
    final t = context.numText;
    final c = context.numColors;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: numWarning.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          const Icon(Icons.help_outline, color: numWarning, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(l10n.translate('no_catalog_match'), style: t.value.copyWith(color: c.text)),
          ),
        ],
      ),
    );
  }
}

/// Sikke sayfasını açar; kullanıcı kapatıp sonuçlara dönünce puan penceresi istenebilir (bkz. [ReviewPrompt]).
Future<void> _openMatch(BuildContext context, int articleId) async {
  final review = ProviderScope.containerOf(context, listen: false).read(reviewPromptProvider);
  await context.push('/variant/$articleId');
  await review.scanCoinClosed();
}

class ScanProgressMessage extends StatefulWidget {
  const ScanProgressMessage({super.key});

  static const Duration secondStageAfter = Duration(seconds: 8);

  @override
  State<ScanProgressMessage> createState() => _ScanProgressMessageState();
}

class _ScanProgressMessageState extends State<ScanProgressMessage> {
  Timer? _timer;
  bool _secondStage = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(ScanProgressMessage.secondStageAfter, () {
      if (mounted) setState(() => _secondStage = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.numText;
    return Semantics(
      liveRegion: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(l10n.translate(_secondStage ? 'analyzing_angles' : 'analyzing_coin'),
              style: t.section, textAlign: TextAlign.center),
          const SizedBox(height: 6),
          Text(l10n.translate(_secondStage ? 'analyzing_angles_wait' : 'analyzing_wait'),
              style: t.caption, textAlign: TextAlign.center),
        ],
      ),
    );
  }
}

/// Tanıma sonuçları (2026-09-21 yeniden tasarım, sikke detayıyla aynı dil).
///
/// Düzen: taranan sikke (kullanıcının fotoğrafı) → en yakın eşleşme (tek büyük
/// kart) → diğer olasılıklar (sade satırlar). Eski ekran "en iyi eşleşme"yi dört
/// kez söylüyordu (bant, sayaç, şerit, altın "1" rozeti), kullanıcının kendi
/// fotoğrafını hiç göstermiyordu, dönemi "-133 - -50" diye basıyordu ve geçerli
/// bir %55 eşleşmeyi hata kırmızısıyla boyuyordu.
class ProkitRecognitionResultsScreen extends ConsumerStatefulWidget {
  final dynamic imageData;

  const ProkitRecognitionResultsScreen({
    super.key,
    required this.imageData,
  });

  @override
  ConsumerState<ProkitRecognitionResultsScreen> createState() =>
      _ProkitRecognitionResultsScreenState();
}

class _ProkitRecognitionResultsScreenState
    extends ConsumerState<ProkitRecognitionResultsScreen> {
  late final File _obverseFile;
  File? _reverseFile;
  Map<String, String> _attrs = const {};

  @override
  void initState() {
    super.initState();
    if (widget.imageData is Map) {
      final map = widget.imageData as Map<String, dynamic>;
      _obverseFile = File(map['obverse'] as String);
      final reversePath = map['reverse'] as String?;
      _reverseFile = reversePath != null ? File(reversePath) : null;
      // Faz B: istege bagli nitelikler (metal / agirlik / cap)
      _attrs = RecognitionService.attrFields(
        metal: map['metal'] as String?,
        weightG: map['weight_g'] as String?,
        diameterMm: map['diameter_mm'] as String?,
      );
    } else {
      _obverseFile = File(widget.imageData as String);
    }
    Future.microtask(_recognize);
  }

  Future<void> _recognize() async {
    try {
      final notifier = ref.read(recognitionControllerProvider.notifier);
      if (_reverseFile != null) {
        await notifier.recognizeDual(_obverseFile, _reverseFile!, attrs: _attrs);
      } else {
        await notifier.recognize(_obverseFile, attrs: _attrs);
      }
      ref.invalidate(scanQuotaProvider);

      // Başarılı sonucu tarama geçmişine kaydet (hata olsa da akışı bozmaz)
      final result = ref.read(recognitionControllerProvider).value;
      if (result != null) {
        await ref.read(scanHistoryServiceProvider).recordScan(
              obverseImage: _obverseFile,
              reverseImage: _reverseFile,
              response: result,
            );
      }
    } catch (e, stack) {
      debugPrint('Recognition error: $e');
      debugPrint('Stack trace: $stack');
    }
  }

  @override
  Widget build(BuildContext context) {
    final recognitionState = ref.watch(recognitionControllerProvider);
    final l10n = AppLocalizations.of(context);

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: MaterialLocalizations.of(context).backButtonTooltip,
          onPressed: () => context.popOrGoHome(),
        ),
        title: Text(l10n.translate('recognition_results_title')),
        actions: [
          IconButton(
            tooltip: l10n.translate('help'),
            icon: const Icon(Icons.help_outline),
            onPressed: () => _showHelpDialog(l10n),
          ),
        ],
      ),
      body: recognitionState.when(
        data: (results) => _buildResults(results, l10n),
        loading: () => _buildLoading(l10n),
        error: (error, _) => _buildError(error, l10n),
      ),
    );
  }

  // --- Durumlar --------------------------------------------------------------

  Widget _buildLoading(AppLocalizations l10n) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Kullanıcının gönderdiği yüzler dönerek gösterilir (ön → arka); 2026-12-01.
            CoinFlipLoader(front: _obverseFile, back: _reverseFile),
            const SizedBox(height: 20),
            const ScanProgressMessage(),
          ],
        ),
      ),
    );
  }

  Widget _buildError(Object error, AppLocalizations l10n) {
    final t = context.numText;
    final c = context.numColors;
    // M17: oturumsuz deneme reddi ya da oturum gereksinimi genel hata değil, ücretsiz hesap daveti.
    if (error is RecognitionException && (error.isTrialEnded || error.isAuthRequired)) {
      final exhausted = error.trialCode == 'TRIAL_EXHAUSTED';
      return _StateMessage(
        icon: Icons.person_add_alt_1_rounded,
        iconColor: c.accent,
        title: l10n.translate(exhausted ? 'scan_trial_ended_title' : 'sign_in_required'),
        message: l10n.translate(exhausted
            ? 'scan_trial_ended_detail'
            : (error.trialCode == 'TRIAL_UNAVAILABLE'
                ? 'scan_trial_unavailable_detail'
                : 'sign_in_to_scan_detail')),
        actions: [
          OutlinedButton.icon(
            onPressed: () => context.popOrGoHome(),
            icon: const Icon(Icons.arrow_back),
            label: Text(l10n.translate('go_back')),
            style: OutlinedButton.styleFrom(
              foregroundColor: c.textMuted,
              side: BorderSide(color: c.border),
            ),
          ),
          const SizedBox(width: 12),
          // Deneme bittiyse metin hesap açmaya davet ediyor: düğme de kayıt ekranına.
          FilledButton.icon(
            onPressed: () => context.push(exhausted ? '/register' : '/login'),
            icon: Icon(exhausted ? Icons.person_add_alt_1_rounded : Icons.login),
            label: Text(l10n.translate(exhausted ? 'scan_trial_create_account' : 'sign_in')),
            style: FilledButton.styleFrom(backgroundColor: numPrimary),
          ),
        ],
        textStyle: t,
      );
    }
    // Ham istisna ("DioException [connection timeout]…") kullanıcıya gösterilmez.
    final s = error.toString().toLowerCase();
    final isNetwork = s.contains('socket') ||
        s.contains('timeout') ||
        s.contains('connection') ||
        s.contains('network');
    return _StateMessage(
      icon: isNetwork ? Icons.wifi_off_rounded : Icons.error_outline,
      iconColor: isNetwork ? c.hint : numError,
      title: l10n.translate('recognition_failed'),
      message: l10n.translate(isNetwork ? 'error_network' : 'recognition_error_generic'),
      actions: [
        OutlinedButton.icon(
          onPressed: () => context.popOrGoHome(),
          icon: const Icon(Icons.arrow_back),
          label: Text(l10n.translate('go_back')),
          style: OutlinedButton.styleFrom(
            foregroundColor: c.textMuted,
            side: BorderSide(color: c.border),
          ),
        ),
        const SizedBox(width: 12),
        FilledButton.icon(
          // Eski: (map['reverse'] as String) — tek yüzlü taramada null → çöküş.
          onPressed: _recognize,
          icon: const Icon(Icons.refresh),
          label: Text(l10n.translate('retry')),
          style: FilledButton.styleFrom(backgroundColor: numPrimary),
        ),
      ],
      textStyle: t,
    );
  }

  Widget _buildNoResults(AppLocalizations l10n,
      [String? reason, bool sameFace = false, WorldCoin? possibleCoin]) {
    final reasonKey = switch (reason) {
      'no_coin_detected' => 'reason_no_coin_detected',
      'low_detail_surface' => 'reason_low_detail_surface',
      'below_confidence' => 'reason_below_confidence',
      // Kapsam (2026-11-25): sunucu zayıf doğrulanmamış adayları göstermiyor; sikke büyük olasılıkla katalog dışı
      'out_of_catalog' => 'reason_out_of_catalog',
      _ => null,
    };
    final icon = switch (reason) {
      'no_coin_detected' => Icons.image_search,
      'low_detail_surface' => Icons.texture,
      'out_of_catalog' => Icons.public_off,
      _ => Icons.search_off,
    };
    return _StateMessage(
      icon: icon,
      iconColor: context.numColors.hint,
      title: l10n.translate(reasonKey ?? 'no_matches'),
      // AI11: iki fotoğraf aynı yüzü gösteriyorsa en yararlı öneri öbür yüzü çekmek
      message: l10n.translate(sameFace
          ? 'same_face_notice'
          : (reasonKey != null ? '${reasonKey}_desc' : 'try_clearer_photo')),
      actions: [
        FilledButton.icon(
          onPressed: _scanAnother,
          icon: const Icon(Icons.photo_camera_outlined),
          label: Text(l10n.translate('take_another_photo')),
          style: FilledButton.styleFrom(backgroundColor: numPrimary),
        ),
      ],
      textStyle: context.numText,
      // M52 (ADR-014): yalnız yıl okundu → "eşleşme yok" mesajının altında yumuşak bir not
      notice: possibleCoin == null ? null : WorldCoinNotice(coin: possibleCoin, l10n: l10n),
    );
  }

  /// M28 (ADR-009 K5): kapsam dışı — fotoğraftaki para günümüz Türk parası.
  Widget _buildModernCoin(AppLocalizations l10n, ModernCoin? coin) {
    final seen = modernCoinSentence(l10n, coin);
    final intro = l10n.translate('modern_coin_desc');
    return _StateMessage(
      icon: Icons.currency_lira,
      iconColor: context.numColors.hint,
      title: l10n.translate('modern_coin_title'),
      message: seen == null ? intro : '$intro $seen',
      actions: [
        FilledButton.icon(
          onPressed: _scanAnother,
          icon: const Icon(Icons.photo_camera_outlined),
          label: Text(l10n.translate('modern_coin_scan_another')),
          style: FilledButton.styleFrom(backgroundColor: numPrimary),
        ),
      ],
      textStyle: context.numText,
    );
  }

  /// M52 (ADR-014 K5): kapsam dışı — fotoğraftaki para başka bir ülkenin güncel parası (adıyla tanındı).
  /// Türk parası ekranıyla aynı düzen; başlık ülkeye, ülke okunamadıysa para ailesine göre kurulur.
  Widget _buildWorldCoin(AppLocalizations l10n, WorldCoin coin) {
    return _StateMessage(
      icon: Icons.public,
      iconColor: context.numColors.hint,
      title: worldCoinTitle(l10n, coin),
      message: worldCoinMessage(l10n, coin),
      actions: [
        FilledButton.icon(
          onPressed: _scanAnother,
          icon: const Icon(Icons.photo_camera_outlined),
          label: Text(l10n.translate('modern_coin_scan_another')),
          style: FilledButton.styleFrom(backgroundColor: numPrimary),
        ),
      ],
      textStyle: context.numText,
    );
  }

  /// Kameraya dön: Tara dalının köküne git. Eski çift `pop()` yığına bağlıydı.
  void _scanAnother() => context.go('/recognition');

  // --- Sonuçlar --------------------------------------------------------------

  /// Belirsiz sonuçtaki bir bölümün parçacıkları (sıra: `uncertainSections`).
  List<Widget> _uncertainSection(UncertainSection section, AppLocalizations l10n,
      {required CoinIdentification? ident,
      required List<ReferenceMatch> references,
      required List<CoinMatch> matches}) {
    final t = context.numText;
    final c = context.numColors;
    BoxDecoration listBox() => BoxDecoration(
          color: c.card,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: c.border),
        );
    switch (section) {
      case UncertainSection.referenceLead:
        return [ReferenceLead(l10n: l10n), const SizedBox(height: 12)];
      case UncertainSection.references:
        return [
          Container(
            decoration: listBox(),
            child: Column(
              children: [
                for (var i = 0; i < references.length; i++)
                  ReferenceTypeRow(item: references[i], l10n: l10n, last: i == references.length - 1),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(l10n.translate('reference_tap_hint'), style: t.caption),
          const SizedBox(height: 16),
        ];
      case UncertainSection.catalogBand:
        return [NoCatalogMatchBand(l10n: l10n), const SizedBox(height: 16)];
      case UncertainSection.scopeNote:
        // Kapsam: neden katalog dışı olabileceğini söyle (kimlik kartı yine gösterilir)
        return [
          Text(l10n.translate('reason_out_of_catalog_desc'), style: t.caption.copyWith(color: c.text)),
          const SizedBox(height: 16),
        ];
      case UncertainSection.identification:
        return [
          _IdentificationCard(ident: ident!, l10n: l10n),
          const SizedBox(height: 16),
        ];
      case UncertainSection.candidates:
        return [
          Text(l10n.translate(references.isNotEmpty ? 'near_candidates_catalog' : 'near_candidates'), style: t.section),
          const SizedBox(height: 10),
          Container(
            decoration: listBox(),
            child: Column(
              children: [
                for (var i = 0; i < matches.length; i++)
                  _CandidateRow(
                      match: matches[i], l10n: l10n, last: i == matches.length - 1, showBasis: true, showScore: false),
              ],
            ),
          ),
        ];
    }
  }

  Widget _buildResults(RecognitionResponse results, AppLocalizations l10n) {
    final confidenceThreshold = ref.watch(recognitionConfidenceThresholdProvider);
    final topK = ref.watch(recognitionTopKProvider);
    final filterRegion = ref.watch(recognitionFilterRegionProvider);
    final filterMaterial = ref.watch(recognitionFilterMaterialProvider);

    // AI4 (2026-09-29): sunucu doğrulamayı bildiriyorsa yalnız doğrulanmış eşleşme "eşleşme"dir.
    // Doğrulanmamış (ya da eşik altı) adaylar "kesin eşleşme yok — en yakın adaylar" olarak ve
    // kullanıcı eşiği UYGULANMADAN gösterilir: eşik onları gizleyip yalnız "sonuç yok" diyordu.
    // verified == null (eklenti < 1.16.5) → eski davranış.
    final uncertain = results.verified == false;
    var matches = uncertain
        ? (results.matches.isNotEmpty ? results.matches : results.nearMatches).toList()
        : results.matches.where((m) => m.confidence >= confidenceThreshold).toList();
    if (filterRegion != null) {
      matches = matches
          .where((m) => m.region?.toLowerCase() == filterRegion.toLowerCase())
          .toList();
    }
    if (filterMaterial != null) {
      // Not: eşleşmede materyal alanı yok; süzgeç başlık metnine bakıyor (sınırlı).
      matches = matches
          .where((m) => m.title.toLowerCase().contains(filterMaterial.toLowerCase()))
          .toList();
    }
    if (matches.length > topK) matches = matches.sublist(0, topK);
    // Hedef 2: aday kalmasa da fotoğraf hükümdar/dönem/darphane/tarih söylüyorsa "sonuç yok" denmez.
    final ident = results.identification;
    final showIdent = uncertain && ident != null && ident.level != 'type' && ident.hasContent;
    // M28: günümüz Türk parası — antik aday gösterilmez, sunucu zaten boş liste döner.
    if (results.isModernCoin) return _buildModernCoin(l10n, results.modernCoin);
    // M52 (ADR-014): adıyla tanınan yabancı para — sunucu aday göndermez (neden "out_of_catalog").
    if (results.isWorldCoin) return _buildWorldCoin(l10n, results.worldCoin!);
    // M52: yalnız yıl okunduysa sonuç aynen gösterilir; üstüne "güncel para olabilir" notu eklenir.
    final possibleCoin = results.possibleWorldCoin;
    // Roma başvuru: katalogda aday kalmasa da katalog dışındaki en yakın tipler gösterilir.
    final references = uncertain ? results.referenceMatches : const <ReferenceMatch>[];
    if (matches.isEmpty && !showIdent && references.isEmpty) {
      return _buildNoResults(l10n, results.noMatchReason, results.sameFace, possibleCoin);
    }

    final t = context.numText;
    final c = context.numColors;
    final isAmbiguous = !uncertain && results.noMatchReason == 'ambiguous_match';
    final others = matches.skip(1).toList();
    // M55: paylaşılan kart ekranın gösterdiğini taşır (aynı listeler, aynı uyarı); fazlasını söylemez.
    final share = buildScanShare(
      l10n,
      uncertain: uncertain,
      matches: matches,
      references: references,
      ident: showIdent ? ident : null,
      caution: possibleCoin != null
          ? worldCoinPossibleShort(l10n, possibleCoin)
          : (isAmbiguous ? l10n.translate('scan_share_ambiguous') : null),
    );
    final actionStyle = OutlinedButton.styleFrom(
      foregroundColor: c.accent,
      side: BorderSide(color: c.accent),
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    );

    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              _ScannedCoinStrip(
                obverse: _obverseFile,
                reverse: _reverseFile,
                label: l10n.translate('scanned_coin'),
                summary: scanSummary(l10n,
                    uncertain: uncertain, matches: matches.length, references: references.length),
              ),
              const SizedBox(height: 16),

              // AI11: iki fotoğraf da aynı yüzü gösteriyordu → sunucu tek fotoğrafla yanıtladı
              if (results.sameFace) ...[
                _SameFaceNotice(l10n: l10n),
                const SizedBox(height: 16),
              ],

              // M52 (ADR-014): yalnız yıl okundu → adaylar yerinde, üstte yumuşak bir not
              if (possibleCoin != null) ...[
                WorldCoinNotice(coin: possibleCoin, l10n: l10n),
                const SizedBox(height: 16),
              ],

              // Belirsiz (doğrulanmamış) sonuç: bölümlerin sırası `uncertainSections` ile belirlenir (kullanıcı kararı,
              // 6 Ara 2026): sonuç başka koldan (Roma imparatorluk tipleri) geldiyse ilk mesaj odur.
              if (uncertain)
                for (final section in uncertainSections(
                    hasReferences: references.isNotEmpty,
                    outOfCatalog: results.noMatchReason == 'out_of_catalog',
                    hasIdent: showIdent,
                    hasCandidates: matches.isNotEmpty))
                  ..._uncertainSection(section, l10n, ident: ident, references: references, matches: matches),

              if (isAmbiguous) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: numWarning.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.info_outline, color: numWarning, size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(l10n.translate('reason_ambiguous_match'),
                            style: t.caption.copyWith(color: c.text)),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
              ],

              if (!uncertain) ...[
                Text(l10n.translate('closest_match'), style: t.tag),
                const SizedBox(height: 8),
                _TopMatchCard(match: matches.first, l10n: l10n),
                // Doğrulanmış tipte hükümdar / dönem notu (Hedef 2)
                if (ident != null && ident.level == 'type' && ident.hasContent) ...[
                  const SizedBox(height: 12),
                  _IdentificationCard(ident: ident, l10n: l10n),
                ],
              ],

              if (!uncertain && others.isNotEmpty) ...[
                const SizedBox(height: 24),
                Text(l10n.translate('other_candidates'), style: t.section),
                const SizedBox(height: 10),
                Container(
                  decoration: BoxDecoration(
                    color: c.card,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: c.border),
                  ),
                  child: Column(
                    children: [
                      for (var i = 0; i < others.length; i++)
                        _CandidateRow(match: others[i], l10n: l10n, last: i == others.length - 1),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        // Alt eylemler: sonucu paylaş (M55) + başka sikke tara
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Row(
              children: [
                if (share != null) ...[
                  OutlinedButton.icon(
                    key: const ValueKey('scan-share'),
                    onPressed: () => showScanShareSheet(context,
                        content: share, obverse: _obverseFile, reverse: _reverseFile),
                    icon: const Icon(Icons.share_rounded),
                    label: Text(l10n.translate('share')),
                    style: actionStyle,
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _scanAnother,
                    icon: const Icon(Icons.photo_camera_outlined),
                    label: Text(l10n.translate('scan_another')),
                    style: actionStyle,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  void _showHelpDialog(AppLocalizations l10n) {
    showDialog(
      context: context,
      builder: (context) {
        final t = context.numText;
        final c = context.numColors;
        Widget section(String title, String text) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: t.value),
                const SizedBox(height: 6),
                Text(text, style: t.body.copyWith(color: c.textMuted)),
              ],
            );
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              Icon(Icons.help_outline, color: c.accent),
              const SizedBox(width: 12),
              Text(l10n.translate('help'), style: t.section),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                section(l10n.translate('help_recognition_title'), l10n.translate('help_recognition_text')),
                const SizedBox(height: 16),
                section(l10n.translate('help_results_title'), l10n.translate('help_results_text')),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              style: TextButton.styleFrom(foregroundColor: c.accent),
              child: Text(l10n.translate('close')),
            ),
          ],
        );
      },
    );
  }
}

// --- Parçalar ----------------------------------------------------------------

/// Taranan sikke: kullanıcının ön/arka yüz fotoğrafları + özet.
/// AI11 (2026-10-10): iki fotoğraf sikkenin aynı yüzünü gösteriyordu; ikinci fotoğraf tanımada kullanılmadı.
class _SameFaceNotice extends StatelessWidget {
  final AppLocalizations l10n;
  const _SameFaceNotice({required this.l10n});

  @override
  Widget build(BuildContext context) {
    final t = context.numText;
    final c = context.numColors;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: numWarning.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.flip, color: numWarning, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(l10n.translate('same_face_notice'), style: t.caption.copyWith(color: c.text)),
          ),
        ],
      ),
    );
  }
}

/// M52 (ADR-014 K5): fotoğrafta yalnız yıl okunabildi — "güncel bir madeni para olabilir" notu.
/// Sonuçların (adaylar, kartlar) yerine geçmez, üstlerinde durur.
class WorldCoinNotice extends StatelessWidget {
  final WorldCoin coin;
  final AppLocalizations l10n;
  const WorldCoinNotice({super.key, required this.coin, required this.l10n});

  @override
  Widget build(BuildContext context) {
    final t = context.numText;
    final c = context.numColors;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.accent.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.public, color: c.accent, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(worldCoinPossibleNote(l10n, coin), style: t.caption.copyWith(color: c.text)),
          ),
        ],
      ),
    );
  }
}

class _ScannedCoinStrip extends StatelessWidget {
  final File obverse;
  final File? reverse;
  final String label;
  final String summary;
  const _ScannedCoinStrip({
    required this.obverse,
    required this.reverse,
    required this.label,
    required this.summary,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.numColors;
    final t = context.numText;
    Widget face(File f) => Container(
          width: 56,
          height: 56,
          margin: const EdgeInsets.only(right: 8),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: c.border, width: 2),
          ),
          child: ClipOval(
            child: Image.file(f, fit: BoxFit.cover, cacheWidth: 168,
                errorBuilder: (_, __, ___) => Icon(Icons.monetization_on, color: c.hint)),
          ),
        );
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.border),
      ),
      child: Row(
        children: [
          face(obverse),
          if (reverse != null) face(reverse!),
          const SizedBox(width: 4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: t.label),
                const SizedBox(height: 2),
                Text(summary, style: t.value),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Benzerlik çubuğu: tek renk (altın). Eskiden %55'lik geçerli bir eşleşme
/// hata kırmızısıyla boyanıyordu; belirsizlik zaten ayrı uyarıyla bildiriliyor.
class _Similarity extends StatelessWidget {
  final double value;
  final String label;
  final bool compact;
  const _Similarity({required this.value, required this.label, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final c = context.numColors;
    final t = context.numText;
    // Yüzde dile göre: TR "%100", EN "100%" (percent_value; 17 Kas 2026 — EN mağaza ekranında "%100" görüldü)
    final pct = AppLocalizations.of(context)
        .translate('percent_value', params: {'value': '${(value * 100).round()}'});
    final bar = ClipRRect(
      borderRadius: BorderRadius.circular(3),
      child: LinearProgressIndicator(
        value: value.clamp(0, 1),
        minHeight: compact ? 4 : 6,
        backgroundColor: c.divider,
        color: c.accent,
      ),
    );
    if (compact) {
      return SizedBox(
        width: 56,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(pct, style: t.value.copyWith(color: c.accent)),
            const SizedBox(height: 4),
            bar,
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(label, style: t.label),
            const Spacer(),
            Text(pct, style: t.section.copyWith(color: c.accent)),
          ],
        ),
        const SizedBox(height: 6),
        bar,
      ],
    );
  }
}

class _TopMatchCard extends StatelessWidget {
  final CoinMatch match;
  final AppLocalizations l10n;
  const _TopMatchCard({required this.match, required this.l10n});

  @override
  Widget build(BuildContext context) {
    final c = context.numColors;
    final t = context.numText;
    final meta = matchMetaLine(match, l10n);
    final faces = [
      if (match.obverseScore != null)
        '${l10n.translate('obverse')} ${l10n.translate('percent_value', params: {'value': '${(match.obverseScore! * 100).round()}'})}',
      if (match.reverseScore != null)
        '${l10n.translate('reverse')} ${l10n.translate('percent_value', params: {'value': '${(match.reverseScore! * 100).round()}'})}',
    ].join('  ·  ');

    return Material(
      color: c.card,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _openMatch(context, match.articleId),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: c.accent.withValues(alpha: 0.6), width: 1.5),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CoinThumb(articleId: match.articleId, size: 104),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(match.displayTitle(l10n.locale.languageCode == 'en'), style: t.section, maxLines: 3, overflow: TextOverflow.ellipsis),
                        if (meta.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(meta, style: t.caption),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (match.verified) ...[
                Row(
                  children: [
                    Icon(Icons.verified, color: c.accent, size: 18),
                    const SizedBox(width: 6),
                    Text(l10n.translate('match_verified'), style: t.value.copyWith(color: c.accent)),
                  ],
                ),
                const SizedBox(height: 8),
              ],
              _Similarity(value: match.confidence, label: l10n.translate('similarity')),
              if (faces.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(faces, style: t.caption),
              ],
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(l10n.translate('view_details'), style: t.value.copyWith(color: c.accent)),
                    Icon(Icons.chevron_right, color: c.accent, size: 20),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CandidateRow extends StatelessWidget {
  final CoinMatch match;
  final AppLocalizations l10n;
  final bool last;

  /// AI4: tek yüze dayanan yakın adayda "yalnız ön/arka yüz fotoğrafına göre" notu.
  final bool showBasis;

  /// Doğrulanmamış adayda yüzde + çubuk GÖSTERİLMEZ (2026-09-29): sayı görsel benzerlik değil,
  /// katalog fotoğrafının kendisine göre ölçeklenmiş güven — aynı tipin başka örneği %30–60'ta kalır.
  /// Gözle %80–90 benzeyen sikkede "%33" yanıltıyordu ve kullanıcı eşiğiyle (ör. %65) çelişiyordu.
  final bool showScore;
  const _CandidateRow(
      {required this.match, required this.l10n, required this.last, this.showBasis = false, this.showScore = true});

  @override
  Widget build(BuildContext context) {
    final c = context.numColors;
    final t = context.numText;
    final meta = matchMetaLine(match, l10n);
    return InkWell(
      onTap: () => _openMatch(context, match.articleId),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
        decoration: BoxDecoration(
          border: last ? null : Border(bottom: BorderSide(color: c.divider)),
        ),
        child: Row(
          children: [
            CoinThumb(articleId: match.articleId, size: 56),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(match.displayTitle(l10n.locale.languageCode == 'en'), style: t.value, maxLines: 2, overflow: TextOverflow.ellipsis),
                  if (meta.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(meta, style: t.caption, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ],
                  if (showBasis && (match.basis == 'obverse' || match.basis == 'reverse')) ...[
                    const SizedBox(height: 3),
                    Text(l10n.translate('basis_${match.basis}'),
                        style: t.caption.copyWith(color: numWarning), maxLines: 1, overflow: TextOverflow.ellipsis),
                  ],
                ],
              ),
            ),
            if (showScore) ...[
              const SizedBox(width: 12),
              _Similarity(value: match.confidence, label: '', compact: true),
            ] else ...[
              const SizedBox(width: 8),
              Icon(Icons.chevron_right, color: c.textMuted, size: 20),
            ],
          ],
        ),
      ),
    );
  }
}

/// Katalog dışındaki başvuru tipi satırı (Roma başvuru): RIC etiketi + portre · birim · tarih. Katalog kaydı
/// olmadığı için ayrıntı sayfası açılmaz; dokununca kaynağın (OCRE) sayfası tarayıcıda açılır. Görsel ve
/// benzerlik yüzdesi gösterilmez (doğrulanmamış adaylarla aynı kural). Test edilebilsin diye açık sınıf.
class ReferenceTypeRow extends StatelessWidget {
  final ReferenceMatch item;
  final AppLocalizations l10n;
  final bool last;
  const ReferenceTypeRow({super.key, required this.item, required this.l10n, required this.last});

  @override
  Widget build(BuildContext context) {
    final c = context.numColors;
    final t = context.numText;
    final meta = referenceMetaLine(item, l10n);
    final url = item.url;
    return InkWell(
      onTap: url == null
          ? null
          : () async {
              final uri = Uri.tryParse(url);
              if (uri != null) await launchUrl(uri, mode: LaunchMode.externalApplication);
            },
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
        decoration: BoxDecoration(
          border: last ? null : Border(bottom: BorderSide(color: c.divider)),
        ),
        child: Row(
          children: [
            Icon(Icons.menu_book_outlined, color: c.accent, size: 20),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(item.title, style: t.value, maxLines: 2, overflow: TextOverflow.ellipsis),
                  if (meta.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(meta, style: t.caption, maxLines: 2, overflow: TextOverflow.ellipsis),
                  ],
                ],
              ),
            ),
            if (url != null) ...[
              const SizedBox(width: 8),
              Icon(Icons.open_in_new, color: c.textMuted, size: 18),
            ],
          ],
        ),
      ),
    );
  }
}

/// Boş / hata durumu: ikon, başlık, açıklama, eylemler.
class _StateMessage extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String message;
  final List<Widget> actions;
  final NumText textStyle;

  /// Mesajın altında, düğmelerin üstünde gösterilen isteğe bağlı not (M52: "güncel para olabilir").
  final Widget? notice;
  const _StateMessage({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.message,
    required this.actions,
    required this.textStyle,
    this.notice,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 88,
              height: 88,
              decoration: BoxDecoration(
                color: iconColor.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 44, color: iconColor),
            ),
            const SizedBox(height: 20),
            Text(title, style: textStyle.section, textAlign: TextAlign.center),
            const SizedBox(height: 8),
            Text(message, style: textStyle.body.copyWith(color: context.numColors.textMuted),
                textAlign: TextAlign.center),
            if (notice != null) ...[const SizedBox(height: 16), notice!],
            const SizedBox(height: 24),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: actions),
          ],
        ),
      ),
    );
  }
}

/// Hedef 2 (2026-10-09): tam tip doğrulanmadığında da fotoğrafın söyledikleri — ön yüzdeki portre
/// (hükümdar + kısa not), dönem, darphane, tahmini tarih ve arka yüzün o hükümdarın varyantlarıyla
/// karşılaştırması. Doğrulanmış tipte yalnız "hükümdar hakkında" notu. Sunucu eşikleri: hükümdar
/// iddiası tip dışlı ölçümde %98 kesin (claudedocs/ai-hukumdar-fizibilite-2026-10-09.md).
class _IdentificationCard extends StatelessWidget {
  final CoinIdentification ident;
  final AppLocalizations l10n;
  const _IdentificationCard({required this.ident, required this.l10n});

  @override
  Widget build(BuildContext context) {
    final c = context.numColors;
    final t = context.numText;
    final en = l10n.locale.languageCode == 'en';
    final reign = en ? ident.rulerReignEn : ident.rulerReignTr;
    final rulerNote = en ? ident.rulerNoteEn : ident.rulerNoteTr;
    final dynasty = en ? ident.dynastyNameEn : ident.dynastyNameTr;
    final dynastyNote = en ? ident.dynastyNoteEn : ident.dynastyNoteTr;
    final isType = ident.level == 'type';
    final date = CoinFormat.dateRange(ident.dateFrom, ident.dateTo, l10n);
    // Katalogdaki kanonik ad (İngilizce, "…, governor of Asia" ekli olabilir) yerine görünen ad; eski sunucuda yok → kanonik.
    final name = (en ? ident.rulerNameEn : ident.rulerNameTr) ?? ident.rulerName;
    final named = name == null ? null : (reign != null ? '$name ($reign)' : name);
    final localAlts = en ? ident.rulerAlternativesEn : ident.rulerAlternativesTr;
    final alts = localAlts.isNotEmpty ? localAlts : ident.rulerAlternatives;
    // Vali, satrap ya da bir halk "hükümdar" değildir: başlık türe göre (sunucu göndermezse hükümdar).
    final kind = ident.rulerKind;
    final authority = kind == 'official' || kind == 'community';
    final rulerTitle = isType
        ? (authority
            ? 'ident_title_type_authority'
            : (kind == 'family' ? 'ident_title_type_family' : 'ident_title_type'))
        : (authority
            ? 'ident_title_authority'
            : (ident.basis == 'reverse' ? 'ident_title_ruler_reverse' : 'ident_title_ruler'));

    Widget block(IconData icon, String title, String main, [String? sub]) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: c.accent, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: t.tag),
                    const SizedBox(height: 2),
                    Text(main, style: t.value.copyWith(color: c.text)),
                    if (sub != null && sub.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(sub, style: t.caption),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );

    final dynastySub = [
      if (dynastyNote != null) dynastyNote,
      if (name == null && alts.isNotEmpty)
        l10n.translate('ident_possible_rulers', params: {'names': alts.join(', ')}),
    ].join('\n');
    final rev = ident.reverseStatus;
    final revText = (name == null || rev == null || isType)
        ? null
        : l10n.translate('ident_reverse_$rev', params: {'name': name});

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 2),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!isType)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(l10n.translate('ident_intro'), style: t.caption),
            ),
          if (named != null)
            block(
              kind == 'community' ? Icons.groups_outlined : Icons.person_outline,
              l10n.translate(rulerTitle),
              isType ? named : l10n.translate('ident_ruler_line', params: {'name': named}),
              rulerNote,
            ),
          // Hükümdar söylendiyse dönem yalnız notu varsa ayrıca gösterilir (tekrar olmasın).
          if (dynasty != null && (name == null || dynastyNote != null))
            // Doğrulanmış tipte dönem kesin: "muhtemel" denmez.
            block(Icons.account_balance_outlined, l10n.translate(isType ? 'ident_title_dynasty_type' : 'ident_title_dynasty'),
                dynasty, dynastySub),
          // Hanedan söylenemiyorsa (adaylar farklı dönemlerden) olası hükümdarlar kendi satırında.
          if (!isType && name == null && dynasty == null && alts.isNotEmpty)
            block(Icons.people_outline, l10n.translate('ident_title_possible_rulers'), alts.join(', ')),
          if (!isType && ident.mint != null)
            block(Icons.place_outlined, l10n.translate('ident_title_mint'), CoinFormat.titleCase(ident.mint!)),
          if (!isType && date != null)
            block(Icons.event_outlined, l10n.translate('ident_title_date'),
                l10n.translate('ident_date_line', params: {'range': date})),
          if (revText != null) ...[
            block(Icons.flip_outlined, l10n.translate('ident_reverse_title'), revText),
            if (rev == 'unverified' && ident.reverseCandidates.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: c.divider),
                  ),
                  child: Column(
                    children: [
                      for (var i = 0; i < ident.reverseCandidates.length; i++)
                        _CandidateRow(
                            match: ident.reverseCandidates[i],
                            l10n: l10n,
                            last: i == ident.reverseCandidates.length - 1,
                            showScore: false),
                    ],
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}
