/// Hikâye kartı (API 1.35.0, M62): bir soru, iki metin kartı ve varsa hikâyenin sikkesi.
/// Metinler sitedeki "Bu kentin hikâyesi" kutusuyla aynı kayıttan gelir.
class Story {
  /// Kent makalesinin kimliği (dile göre değişir).
  final int id;

  /// "Yazının tamamını oku" hedefi (`/article/:id`).
  final int articleId;
  final String question;

  /// Bugünkü yer ("Bugünkü İstanbul"); yoksa boş.
  final String modernPlace;
  final List<String> cards;
  final StoryCardCoin? coin;

  const Story({
    required this.id,
    required this.articleId,
    required this.question,
    this.modernPlace = '',
    required this.cards,
    this.coin,
  });

  /// Soru + metin kartları + son kart.
  int get pageCount => cards.length + 2;

  /// Eksik kayıt → null (hikâye hiç gösterilmez).
  static Story? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final id = _int(raw['id']);
    final articleId = _int(raw['article_id']);
    final question = '${raw['question'] ?? ''}'.trim();
    final cards = raw['cards'] is List
        ? (raw['cards'] as List).whereType<String>().map((s) => s.trim()).where((s) => s.isNotEmpty).toList()
        : const <String>[];
    if (id <= 0 || articleId <= 0 || question.isEmpty || cards.isEmpty) return null;
    return Story(
      id: id,
      articleId: articleId,
      question: question,
      modernPlace: '${raw['modern_place'] ?? ''}'.trim(),
      cards: cards,
      coin: StoryCardCoin.tryParse(raw['coin']),
    );
  }
}

/// Hikâyenin sikkesi: katalog kimliği (`/variant/:id`) ve ön / arka yüz görselleri.
class StoryCardCoin {
  final int id;
  final List<StoryImage> images;

  const StoryCardCoin({required this.id, required this.images});

  static StoryCardCoin? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final id = _int(raw['id']);
    final images = raw['images'] is List
        ? (raw['images'] as List).map(StoryImage.tryParse).whereType<StoryImage>().toList()
        : const <StoryImage>[];
    return id <= 0 || images.isEmpty ? null : StoryCardCoin(id: id, images: images);
  }
}

class StoryImage {
  final String url;
  final String? credit;
  final String? license;

  const StoryImage({required this.url, this.credit, this.license});

  /// Yalnız https görsel kabul edilir.
  static StoryImage? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final url = raw['thumb_url'];
    if (url is! String || !url.startsWith('https://')) return null;
    String? text(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : null;
    return StoryImage(url: url, credit: text(raw['credit']), license: text(raw['license']));
  }
}

int _int(Object? v) => v is num ? v.toInt() : 0;
