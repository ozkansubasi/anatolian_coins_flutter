import '../../l10n/app_localizations.dart';
import 'recognition_service.dart';

/// M52 (ADR-014 K5) — başka bir ülkenin güncel madeni parası için metinler. Bütün metinler l10n
/// anahtarıdır: ülke adı `world_country_<ISO>`, birim adı `world_unit_<birim>`, başlıklar
/// `world_coin_title_*`. Çevirisi olmayan ülke kodu kullanıcıya gösterilmez: başlık para ailesine,
/// o da yoksa genel başlığa düşer. Tarama hakkından söz edilmez (muafiyet sunucuda uygulanır).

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

String _value(num den) {
  if (den == 0.25) return '¼';
  if (den == 0.5) return '½';
  return den == den.roundToDouble() ? den.toInt().toString() : den.toString();
}

/// "Fotoğraftaki para … gibi görünüyor" cümlesi. Okunamayan parça (değer / yıl / birim) cümleden
/// çıkar; hiçbiri okunamadıysa cümle kurulmaz (null). Türk parası cümlesinin kalıpları kullanılır.
String? worldCoinSentence(AppLocalizations l10n, WorldCoin coin) {
  final unit = coin.unit == null ? null : (_lookup(l10n, 'world_unit_${coin.unit}') ?? coin.unit!);
  final year = coin.year?.toString();
  if (unit == null) {
    return year == null ? null : l10n.translate('world_coin_seen_year_only', params: {'year': year});
  }
  final value = coin.denomination == null ? null : _value(coin.denomination!);
  final key = switch ((value != null, year != null)) {
    (true, true) => 'modern_coin_seen_full',
    (true, false) => 'modern_coin_seen_value',
    (false, true) => 'modern_coin_seen_year',
    (false, false) => 'modern_coin_seen_unit',
  };
  return l10n.translate(key, params: {
    'unit': unit,
    if (value != null) 'value': value,
    if (year != null) 'year': year,
  });
}

/// Mesaj gövdesi: "… antik Anadolu sikkelerini tanır." + (varsa) görülen para cümlesi.
String worldCoinMessage(AppLocalizations l10n, WorldCoin coin) {
  final intro = l10n.translate('modern_coin_desc');
  final seen = worldCoinSentence(l10n, coin);
  return seen == null ? intro : '$intro $seen';
}

/// "Olası" düzey (yalnız yıl okundu): sonuçların üstünde gösterilen yumuşak not.
String worldCoinPossibleNote(AppLocalizations l10n, WorldCoin coin) {
  final note = coin.year == null
      ? l10n.translate('world_coin_possible_note')
      : l10n.translate('world_coin_possible_note_year', params: {'year': '${coin.year}'});
  return '$note ${l10n.translate('modern_coin_desc')}';
}
