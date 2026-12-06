import '../../core/coin_format.dart';
import '../../core/region_data.dart';
import '../../core/web_links.dart';
import '../../l10n/app_localizations.dart';
import 'recognition_service.dart';

/// Tarama sonucunun paylaşımı (M55, kullanıcı kararı 6 Ara 2026: "Tarama sonucunu paylaş").
///
/// Kural: paylaşılan kart ve metin, sonuç ekranının söylediğinden FAZLASINI söylemez.
///  - Doğrulanmış kolda ekrandaki gibi "En yakın eşleşme" + benzerlik yüzdesi.
///  - Doğrulanmamış kolda benzerlik yüzdesi ve "Doğrulandı" rozeti YOK; başlık ekrandaki ilk mesajdır
///    (Roma tipleri bulunduysa onlar, yoksa "En yakın adaylar").
///  - Katalog görseli karta girmez (görsellerin lisans künyesi kartta taşınamaz); yalnız kullanıcının kendi fotoğrafı.
/// Kart telefonda üretilir ve sistemin paylaşım penceresine verilir; sunucuya hiçbir şey gönderilmez.

/// Konum satırı: "Pamfilya · Aspendos · MÖ 400 – MÖ 350".
String matchMetaLine(CoinMatch m, AppLocalizations l10n) {
  final parts = <String>[
    if (RegionData.getRegionName(m.region, l10n) case final r when r != '-') r,
    if (m.mintName != null && m.mintName!.isNotEmpty) CoinFormat.titleCase(m.mintName!),
    if (CoinFormat.dateRange(m.dateFrom, m.dateTo, l10n) case final d?) d,
  ];
  return parts.join(' · ');
}

/// Roma başvuru tipinin alt satırı: portre · birim · tarih.
String referenceMetaLine(ReferenceMatch r, AppLocalizations l10n) => [
      r.portrait(l10n.locale.languageCode == 'en'),
      r.denomination,
      CoinFormat.dateRange(r.dateFrom, r.dateTo, l10n),
    ].whereType<String>().where((x) => x.isNotEmpty).join(' · ');

/// Sonuç hangi koldan geldi (ekrandaki ilk mesajla aynı ayrım).
enum ScanShareKind { match, references, candidates, identification }

/// Karttaki bir satır: başlık + (varsa) alt satır. Dönem bilgilerinde başlık etiket, [detail] değerdir.
class ScanShareLine {
  final String title;
  final String detail;
  const ScanShareLine(this.title, [this.detail = '']);
}

/// Kartta en çok bu kadar tip / aday ve bu kadar dönem bilgisi gösterilir (kart tek ekrana sığsın).
const scanShareMaxLines = 3;
const scanShareMaxFacts = 3;

class ScanShareContent {
  final ScanShareKind kind;

  /// Kartın başlığı: ekrandaki ilk mesajın anahtarıyla aynı metin.
  final String heading;

  /// Tipler / adaylar (doğrulanmış kolda tek satır: ilk eşleşme).
  final List<ScanShareLine> lines;

  /// "Doğrulandı" rozeti: yalnız doğrulanmış kolda ve sunucu ilk eşleşmeyi doğruladıysa.
  final bool verified;

  /// Benzerlik (0–1): yalnız doğrulanmış kolda. Doğrulanmamış adaylarda ekranda da gösterilmez.
  final double? similarity;

  /// Dönem kartından satırlar ("Muhtemel dönem", "Tahmini tarih" …): yalnız doğrulanmamış kolda.
  final List<ScanShareLine> facts;

  /// Sonucun bağlantısı: katalogdaki sikkenin sayfası ya da Roma tipinin kaynak kaydı. Adaylarda yok
  /// (ilk adayın bağlantısı "sikke budur" diye okunurdu).
  final Uri? link;

  /// Ekranda sonucun üstünde duran uyarı ("güncel bir madeni para olabilir", "sonuçlar birbirine çok yakın").
  /// Kart da taşır: paylaşılan sonuç, ekrandakinden daha kesin görünmemeli.
  final String? caution;

  const ScanShareContent({
    required this.kind,
    required this.heading,
    required this.lines,
    this.verified = false,
    this.similarity,
    this.facts = const [],
    this.link,
    this.caution,
  });

  /// Paylaşım penceresinin konu satırı (e-posta vb.).
  String get subject => lines.isNotEmpty ? lines.first.title : heading;
}

/// Dönem kartının paylaşılan satırları. Etiketler ekrandaki kartla aynıdır ve kesinlik bildirmez
/// ("Büyük olasılıkla …", "Muhtemel dönem", "Yaklaşık …"); kartın koşulları `_IdentificationCard` ile aynıdır.
List<ScanShareLine> identShareFacts(CoinIdentification ident, AppLocalizations l10n) {
  final en = l10n.locale.languageCode == 'en';
  final name = (en ? ident.rulerNameEn : ident.rulerNameTr) ?? ident.rulerName;
  final reign = en ? ident.rulerReignEn : ident.rulerReignTr;
  final dynasty = en ? ident.dynastyNameEn : ident.dynastyNameTr;
  final dynastyNote = en ? ident.dynastyNoteEn : ident.dynastyNoteTr;
  final authority = ident.rulerKind == 'official' || ident.rulerKind == 'community';
  final date = CoinFormat.dateRange(ident.dateFrom, ident.dateTo, l10n);
  final rulerTitle = authority
      ? 'ident_title_authority'
      : (ident.basis == 'reverse' ? 'ident_title_ruler_reverse' : 'ident_title_ruler');
  return [
    if (name != null)
      ScanShareLine(l10n.translate(rulerTitle),
          l10n.translate('ident_ruler_line', params: {'name': reign != null ? '$name ($reign)' : name})),
    if (dynasty != null && (name == null || dynastyNote != null))
      ScanShareLine(l10n.translate('ident_title_dynasty'), dynasty),
    if (ident.mint != null && ident.mint!.isNotEmpty)
      ScanShareLine(l10n.translate('ident_title_mint'), CoinFormat.titleCase(ident.mint!)),
    if (date != null)
      ScanShareLine(l10n.translate('ident_title_date'), l10n.translate('ident_date_line', params: {'range': date})),
  ].take(scanShareMaxFacts).toList();
}

/// Sonuç ekranında gösterilenlerden paylaşım içeriği. Girdiler ekranın o an gösterdiği listelerdir
/// (kullanıcının eşiği ve filtreleri uygulanmış). Paylaşılacak bir şey yoksa null.
ScanShareContent? buildScanShare(
  AppLocalizations l10n, {
  required bool uncertain,
  required List<CoinMatch> matches,
  required List<ReferenceMatch> references,
  required CoinIdentification? ident,
  String? caution,
}) {
  final lang = l10n.locale.languageCode;
  final en = lang == 'en';
  if (!uncertain) {
    if (matches.isEmpty) return null;
    final m = matches.first;
    return ScanShareContent(
      kind: ScanShareKind.match,
      heading: l10n.translate('closest_match'),
      lines: [ScanShareLine(m.displayTitle(en), matchMetaLine(m, l10n))],
      verified: m.verified,
      similarity: m.confidence,
      link: coinWebUrl(m.articleId, lang),
      caution: caution,
    );
  }
  final facts = ident == null ? const <ScanShareLine>[] : identShareFacts(ident, l10n);
  if (references.isNotEmpty) {
    final url = references.first.url;
    return ScanShareContent(
      kind: ScanShareKind.references,
      heading: l10n.translate('reference_found'),
      lines: [
        for (final r in references.take(scanShareMaxLines)) ScanShareLine(r.title, referenceMetaLine(r, l10n)),
      ],
      facts: facts,
      link: url == null ? null : Uri.tryParse(url),
      caution: caution,
    );
  }
  if (matches.isNotEmpty) {
    return ScanShareContent(
      kind: ScanShareKind.candidates,
      heading: l10n.translate('near_candidates'),
      lines: [
        for (final m in matches.take(scanShareMaxLines)) ScanShareLine(m.displayTitle(en), matchMetaLine(m, l10n)),
      ],
      facts: facts,
      caution: caution,
    );
  }
  if (facts.isEmpty) return null;
  return ScanShareContent(
    kind: ScanShareKind.identification,
    heading: l10n.translate('recognition_results_title'),
    lines: const [],
    facts: facts,
    caution: caution,
  );
}

/// Görselle birlikte giden metin: tek cümlelik özet + sonucun bağlantısı + uygulamanın sayfası.
String scanShareText(ScanShareContent content, AppLocalizations l10n) {
  final first = content.lines.isNotEmpty ? content.lines.first.title : '';
  final head = switch (content.kind) {
    ScanShareKind.match => l10n.translate('scan_share_text_match', params: {'title': first}),
    ScanShareKind.references => l10n.translate('scan_share_text_reference', params: {'title': first}),
    ScanShareKind.candidates => l10n.translate('scan_share_text_candidates', params: {'title': first}),
    ScanShareKind.identification => l10n.translate('scan_share_text_plain'),
  };
  return [
    head,
    if (content.link != null) content.link.toString(),
    '',
    l10n.translate('scan_share_app_line', params: {'url': appWebUrl(l10n.locale.languageCode).toString()}),
  ].join('\n');
}
