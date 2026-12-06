import '../../l10n/app_localizations.dart';
import 'recognition_service.dart';

/// M52 (ADR-014 K5) — başka bir ülkenin güncel madeni parası için metinler. Bütün metinler l10n
/// anahtarıdır: ülke adı `world_country_<ISO>`, birim adı `world_unit_<birim>`, başlıklar
/// `world_coin_title_*`, cümleler `world_coin_seen_*`. Çevirisi olmayan ülke kodu kullanıcıya
/// gösterilmez: başlık para ailesine, o da yoksa genel başlığa düşer. Tarama hakkından söz edilmez
/// (muafiyet sunucuda uygulanır).
///
/// PARANIN ADI KENDİ ÜLKESİNDEKİ SÖYLENİŞİYLE GEÇER (kullanıcı kararı, 6 Ara 2026). Ad çeviri
/// dosyasında durmaz, sunucudan gelir: `world_coin.local_name` + `local_lang` (eklenti 1.33.1; tablo
/// `helpers/WorldCoinNames.php`). Örnekler: "quarter", "loonie", "fifty pence piece", "50 centesimi",
/// "20 λεπτά". Cümlenin üç biçimi vardır:
///   1. Ad arayüz diliyle aynı dilde → cümleye doğrudan girer:
///      "The coin in the photo appears to be a quarter dated 1998."
///   2. Ad başka bir dilde → tırnak içinde, yanında arayüz dilindeki karşılığı:
///      "Fotoğraftaki para 2002 tarihli “50 centesimi” (50 avro sent) gibi görünüyor."
///   3. Ad yok (ülke okunamadı, tabloda yok ya da eski sunucu) → arayüz dilinde değer + birim:
///      "Fotoğraftaki para 5 sent gibi görünüyor."

String? _lookup(AppLocalizations l10n, String key) {
  final text = l10n.translate(key);
  return text == key ? null : text;
}

/// Ülkenin gösterilecek adı; çevirisi yoksa (ya da ülke okunamadıysa) null.
String? worldCoinCountryName(AppLocalizations l10n, WorldCoin coin) =>
    coin.country == null ? null : _lookup(l10n, 'world_country_${coin.country}');

/// Başlık: ülke > para ailesi (avro, dolar / sent, İngiliz hükümdarlı) > genel.
String worldCoinTitle(AppLocalizations l10n, WorldCoin coin) {
  final country = worldCoinCountryName(l10n, coin);
  if (country != null) {
    return l10n.translate('world_coin_title_country', params: {'country': country});
  }
  final family = coin.family == null ? null : _lookup(l10n, 'world_coin_title_${coin.family}');
  return family ?? l10n.translate('world_coin_title_generic');
}

/// Birimin arayüz dilindeki adı; çevirisi olmayan birim olduğu gibi yazılır.
String _unit(AppLocalizations l10n, String unit) => _lookup(l10n, 'world_unit_$unit') ?? unit;

/// Değer: çeyrek ve yarım sözcükle ("çeyrek dolar" / "quarter dollar"), öteki değerler rakamla.
String _value(AppLocalizations l10n, num den) {
  if (den == 0.25) return l10n.translate('world_value_quarter');
  if (den == 0.5) return l10n.translate('world_value_half');
  return den == den.roundToDouble() ? den.toInt().toString() : den.toString();
}

/// Arayüz dilinde "değer + birim" ("50 avro sent", "quarter dollar"). Değer ya da birim okunamadıysa
/// null: birim olmadan değer tek başına söylenmez.
String? worldCoinAmount(AppLocalizations l10n, WorldCoin coin) {
  if (coin.unit == null || coin.denomination == null) return null;
  return l10n.translate('world_coin_amount', params: {
    'value': _value(l10n, coin.denomination!),
    'unit': _unit(l10n, coin.unit!),
  });
}

/// Paranın ülkesindeki adı arayüz diliyle aynı dilde mi ("quarter", İngilizce arayüzde)?
bool _isNativeName(AppLocalizations l10n, WorldCoin coin) =>
    coin.localLang != null && coin.localLang == l10n.locale.languageCode.toLowerCase();

/// "Fotoğraftaki para … gibi görünüyor" cümlesi. Okunamayan parça (ad / değer / yıl / birim)
/// cümleden çıkar; hiçbiri okunamadıysa cümle kurulmaz (null). Yıl biliniyorsa anahtarın
/// `_dated` biçimi kullanılır.
String? worldCoinSentence(AppLocalizations l10n, WorldCoin coin) {
  final year = coin.year?.toString();
  final amount = worldCoinAmount(l10n, coin);
  final name = coin.localName;
  final params = <String, String>{if (year != null) 'year': year};
  final String key;

  if (name != null) {
    params['name'] = name;
    if (_isNativeName(l10n, coin)) {
      key = 'world_coin_seen_native';
    } else if (amount != null && !name.toLowerCase().startsWith(amount.toLowerCase())) {
      key = 'world_coin_seen_local';
      params['amount'] = amount;
    } else {
      // karşılığı yok ya da ad onu zaten içeriyor ("2 Euro" ↔ "2 euro", "10 francs" ↔ "10 franc"):
      // ayraç aynı şeyi iki kez söylerdi
      key = 'world_coin_seen_local_plain';
    }
  } else if (amount != null) {
    key = 'world_coin_seen_amount';
    params['amount'] = amount;
  } else if (coin.unit != null) {
    key = 'world_coin_seen_unit';
    params['unit'] = _unit(l10n, coin.unit!);
  } else {
    return year == null ? null : l10n.translate('world_coin_seen_year_only', params: params);
  }
  return l10n.translate(year == null ? key : '${key}_dated', params: params);
}

/// Mesaj gövdesi: "… antik Anadolu sikkelerini tanır." + (varsa) görülen para cümlesi.
String worldCoinMessage(AppLocalizations l10n, WorldCoin coin) {
  final intro = l10n.translate('modern_coin_desc');
  final seen = worldCoinSentence(l10n, coin);
  return seen == null ? intro : '$intro $seen';
}

/// "Olası" düzeyin kısa cümlesi: "Fotoğraftaki para güncel bir madeni para olabilir (: üzerinde 1998 tarihi okundu)."
/// Paylaşım kartında da bu cümle durur.
String worldCoinPossibleShort(AppLocalizations l10n, WorldCoin coin) => coin.year == null
    ? l10n.translate('world_coin_possible_note')
    : l10n.translate('world_coin_possible_note_year', params: {'year': '${coin.year}'});

/// "Olası" düzey (yalnız yıl okundu): sonuçların üstünde gösterilen yumuşak not.
String worldCoinPossibleNote(AppLocalizations l10n, WorldCoin coin) =>
    '${worldCoinPossibleShort(l10n, coin)} ${l10n.translate('modern_coin_desc')}';
