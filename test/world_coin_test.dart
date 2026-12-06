// M52 (ADR-014 K3 / K5) — başka bir ülkenin güncel madeni parası: yanıt ayrıştırma, başlık ve cümleler.
// Sunucu (AI17, eklenti 1.33.0) `world_coin {level, country, family, unit, denomination, year}` döner:
//   named    → ülke ya da para ailesi yazıdan okundu; yanıt adaysız "katalog dışı"dır → ekran kendi mesajını gösterir
//   possible → yalnız yıl okundu; yanıtın gerisi değişmez → sonuçların üstünde yumuşak bir not
// Okunamayan alan null gelir ve metinden o parça çıkar. Tarama hakkından söz edilmez.
//
// Paranın adı KENDİ ÜLKESİNDEKİ söylenişiyle geçer (kullanıcı kararı, 6 Ara 2026): eklenti 1.33.1 yanıta
// `local_name` + `local_lang` ekler ("quarter" / en, "50 centesimi" / it). Ad arayüz diliyle aynı dildeyse
// cümleye doğrudan girer; değilse tırnak içinde, yanında arayüz dilindeki karşılığıyla. Ad yoksa (ülke
// okunamadı, tabloda yok, eski sunucu) cümle arayüz dilindeki "değer + birim" biçimine düşer.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:anatolian_coins/src/core/analytics/app_analytics.dart';
import 'package:anatolian_coins/src/features/recognition/prokit_recognition_results_screen.dart';
import 'package:anatolian_coins/src/features/recognition/recognition_service.dart';
import 'package:anatolian_coins/src/features/recognition/world_coin_text.dart';
import 'package:anatolian_coins/src/l10n/app_localizations.dart';

Map<String, String> _tablo(String dil) =>
    (jsonDecode(File('assets/l10n/$dil.json').readAsStringSync()) as Map<String, dynamic>).cast<String, String>();

AppLocalizations _l10n(String dil) => AppLocalizations(Locale(dil), _tablo(dil));

RecognitionResponse _yanit(Map<String, dynamic> data) => RecognitionResponse.fromJson({'data': data});

void main() {
  group('yanıt', () {
    test('adlı: world_coin ayrıştırılır, ekran yabancı para mesajına geçer', () {
      final r = _yanit({
        'no_match': true,
        'no_match_reason': 'out_of_catalog',
        'matches': [],
        'near_matches': [],
        'identification': null,
        'modern_coin': null,
        'world_coin': {'level': 'named', 'country': 'us', 'family': null, 'unit': 'dollar', 'denomination': 0.25, 'year': 1998},
      });
      expect(r.isWorldCoin, isTrue);
      expect(r.possibleWorldCoin, isNull);
      expect(r.isModernCoin, isFalse);
      expect(r.worldCoin!.country, 'US'); // küçük harf gelse de büyütülür
      expect(r.worldCoin!.unit, 'dollar');
      expect(r.worldCoin!.denomination, 0.25);
      expect(r.worldCoin!.year, 1998);
    });

    test('olası: yanıtın gerisi yerinde kalır, yalnız not eklenir', () {
      final r = _yanit({
        'no_match': true,
        'no_match_reason': 'below_confidence',
        'matches': [],
        'world_coin': {'level': 'possible', 'country': null, 'family': null, 'unit': null, 'denomination': null, 'year': 2002},
      });
      expect(r.isWorldCoin, isFalse);
      expect(r.possibleWorldCoin, isNotNull);
      expect(r.possibleWorldCoin!.year, 2002);
      expect(r.noMatchReason, 'below_confidence');
    });

    test('eski sunucu / kapı kapalı / bozuk veri → null, eski yanıtlar etkilenmez', () {
      expect(_yanit({'no_match': true, 'no_match_reason': 'out_of_catalog', 'matches': []}).worldCoin, isNull);
      expect(_yanit({'matches': [], 'world_coin': null}).worldCoin, isNull);
      expect(_yanit({'matches': [], 'world_coin': 'named'}).worldCoin, isNull);
      expect(_yanit({'matches': [], 'world_coin': <String, dynamic>{}}).worldCoin, isNull);
      // bilinmeyen düzey (sunucu ileride eklerse) yok sayılır: ekran bugünkü gibi davranır
      expect(_yanit({'matches': [], 'world_coin': {'level': 'likely', 'country': 'US'}}).worldCoin, isNull);
      final r = _yanit({'no_match': true, 'no_match_reason': 'out_of_catalog', 'matches': []});
      expect(r.isWorldCoin, isFalse);
      expect(r.possibleWorldCoin, isNull);
    });

    test('adlı ama aday listesi dolu (beklenmeyen yanıt) → adaylar gösterilir', () {
      final r = _yanit({
        'matches': [
          {'article_id': 3404, 'title': 'x', 'confidence': 0.9}
        ],
        'world_coin': {'level': 'named', 'country': 'US'},
      });
      expect(r.worldCoin, isNotNull);
      expect(r.isWorldCoin, isFalse);
    });

    test('yerel ad ve dili (eklenti 1.33.1): ayrıştırılır; dil küçük harfe çevrilir; boş / eksik → null', () {
      final c = WorldCoin.tryParse({
        'level': 'named', 'country': 'US', 'unit': 'dollar', 'denomination': 0.25, 'year': 1998,
        'local_name': 'quarter', 'local_lang': 'EN',
      })!;
      expect(c.localName, 'quarter');
      expect(c.localLang, 'en');
      final bos = WorldCoin.tryParse({'level': 'named', 'country': 'DE', 'local_name': '', 'local_lang': null})!;
      expect(bos.localName, isNull);
      expect(bos.localLang, isNull);
      // eski sunucu (1.33.0): alanlar hiç gelmez
      final eski = WorldCoin.tryParse({'level': 'named', 'country': 'US', 'unit': 'cent', 'denomination': 25})!;
      expect(eski.localName, isNull);
      expect(eski.localLang, isNull);
      // metin olmayan değer yok sayılır
      expect(WorldCoin.tryParse({'level': 'named', 'local_name': 25, 'local_lang': ['en']})!.localName, isNull);
    });

    test('boş metin ve metin olarak gelen sayı', () {
      final c = WorldCoin.tryParse({'level': 'named', 'country': '', 'family': 'euro', 'unit': '', 'denomination': '2', 'year': '2011'})!;
      expect(c.country, isNull);
      expect(c.unit, isNull);
      expect(c.family, 'euro');
      expect(c.denomination, 2);
      expect(c.year, 2011);
    });
  });

  group('başlık (TR)', () {
    final tr = _l10n('tr');
    test('ülke', () {
      expect(worldCoinTitle(tr, const WorldCoin(level: 'named', country: 'US')),
          'Bu, Amerika Birleşik Devletleri parası gibi görünüyor');
      expect(worldCoinTitle(tr, const WorldCoin(level: 'named', country: 'CA')), 'Bu, Kanada parası gibi görünüyor');
      // ülke, para ailesinden önce gelir
      expect(worldCoinTitle(tr, const WorldCoin(level: 'named', country: 'IT', family: 'euro')),
          'Bu, İtalya parası gibi görünüyor');
    });
    test('para ailesi', () {
      expect(worldCoinTitle(tr, const WorldCoin(level: 'named', family: 'euro')), 'Bu bir avro madeni parası gibi görünüyor');
      expect(worldCoinTitle(tr, const WorldCoin(level: 'named', family: 'dollar_cent')),
          'Bu, dolar ya da sent birimli güncel bir para gibi görünüyor');
      expect(worldCoinTitle(tr, const WorldCoin(level: 'named', family: 'british_crown')),
          'Bu, üzerinde İngiliz hükümdarı bulunan güncel bir para gibi görünüyor');
    });
    test('çevirisi olmayan ülke kodu gösterilmez: aileye, o da yoksa genele düşer', () {
      expect(worldCoinTitle(tr, const WorldCoin(level: 'named', country: 'ZZ', family: 'euro')),
          'Bu bir avro madeni parası gibi görünüyor');
      expect(worldCoinTitle(tr, const WorldCoin(level: 'named', country: 'ZZ')), 'Bu güncel bir madeni para gibi görünüyor');
      expect(worldCoinTitle(tr, const WorldCoin(level: 'named', family: 'bilinmeyen')),
          'Bu güncel bir madeni para gibi görünüyor');
    });
  });

  group('cümle (TR): paranın ülkesindeki adı', () {
    final tr = _l10n('tr');
    test('ad başka dilde → tırnak içinde, yanında Türkçe karşılığı', () {
      expect(
          worldCoinSentence(tr, const WorldCoin(level: 'named', country: 'US', unit: 'dollar', denomination: 0.25, year: 1998,
              localName: 'quarter', localLang: 'en')),
          'Fotoğraftaki para 1998 tarihli “quarter” (çeyrek dolar) gibi görünüyor.');
      expect(
          worldCoinSentence(tr, const WorldCoin(level: 'named', country: 'IT', family: 'euro', unit: 'euro_cent',
              denomination: 50, year: 2002, localName: '50 centesimi', localLang: 'it')),
          'Fotoğraftaki para 2002 tarihli “50 centesimi” (50 avro sent) gibi görünüyor.');
      expect(
          worldCoinSentence(tr, const WorldCoin(level: 'named', country: 'GB', unit: 'pence', denomination: 50,
              localName: 'fifty pence piece', localLang: 'en')),
          'Fotoğraftaki para “fifty pence piece” (50 peni) gibi görünüyor.');
      expect(
          worldCoinSentence(tr, const WorldCoin(level: 'named', country: 'CA', unit: 'dollar', denomination: 1, year: 2012,
              localName: 'loonie', localLang: 'en')),
          'Fotoğraftaki para 2012 tarihli “loonie” (1 dolar) gibi görünüyor.');
    });
    test('Latin dışı yazı olduğu gibi gösterilir', () {
      expect(
          worldCoinSentence(tr, const WorldCoin(level: 'named', country: 'GR', unit: 'euro_cent', denomination: 20, year: 2008,
              localName: '20 λεπτά', localLang: 'el')),
          'Fotoğraftaki para 2008 tarihli “20 λεπτά” (20 avro sent) gibi görünüyor.');
      expect(
          worldCoinSentence(tr, const WorldCoin(level: 'named', country: 'BG', unit: 'euro_cent', denomination: 50,
              localName: '50 стотинки', localLang: 'bg')),
          'Fotoğraftaki para “50 стотинки” (50 avro sent) gibi görünüyor.');
    });
    test('yarım ve çeyrek sözcükle yazılır (simgeyle değil)', () {
      expect(
          worldCoinSentence(tr, const WorldCoin(level: 'named', country: 'US', unit: 'dollar', denomination: 0.5,
              localName: 'half dollar', localLang: 'en')),
          'Fotoğraftaki para “half dollar” (yarım dolar) gibi görünüyor.');
      expect(
          worldCoinSentence(tr, const WorldCoin(level: 'named', country: 'GB', unit: 'crown', denomination: 0.5, year: 1948,
              localName: 'half crown', localLang: 'en')),
          'Fotoğraftaki para 1948 tarihli “half crown” (yarım kron) gibi görünüyor.');
    });
    test('adın dili gelmediyse ad yine tırnak içinde gösterilir', () {
      expect(
          worldCoinSentence(tr, const WorldCoin(level: 'named', country: 'US', unit: 'cent', denomination: 5, localName: 'nickel')),
          'Fotoğraftaki para “nickel” (5 sent) gibi görünüyor.');
    });
    test('mesaj gövdesi: tanıtım cümlesi + görülen para; tarama hakkı geçmez', () {
      const c = WorldCoin(level: 'named', country: 'US', unit: 'cent', denomination: 1, year: 1998,
          localName: 'penny', localLang: 'en');
      expect(worldCoinMessage(tr, c),
          '${tr.translate('modern_coin_desc')} Fotoğraftaki para 1998 tarihli “penny” (1 sent) gibi görünüyor.');
      expect(worldCoinMessage(tr, const WorldCoin(level: 'named', country: 'US')), tr.translate('modern_coin_desc'));
      final metin = '${worldCoinTitle(tr, c)} ${worldCoinMessage(tr, c)}'.toLowerCase();
      expect(metin.contains('hak'), isFalse);
      expect(metin.contains('kota'), isFalse);
    });
  });

  group('cümle (TR): ad yok → Türkçe değer + birim', () {
    final tr = _l10n('tr');
    test('tam; kesirli değer sözcükle', () {
      expect(worldCoinSentence(tr, const WorldCoin(level: 'named', unit: 'dollar', denomination: 0.25, year: 1998)),
          'Fotoğraftaki para 1998 tarihli çeyrek dolar gibi görünüyor.');
      expect(worldCoinSentence(tr, const WorldCoin(level: 'named', unit: 'dollar', denomination: 0.5)),
          'Fotoğraftaki para yarım dolar gibi görünüyor.');
      expect(worldCoinSentence(tr, const WorldCoin(level: 'named', unit: 'euro_cent', denomination: 50, year: 2002)),
          'Fotoğraftaki para 2002 tarihli 50 avro sent gibi görünüyor.');
      expect(worldCoinAmount(tr, const WorldCoin(level: 'named', unit: 'cent', denomination: 5)), '5 sent');
    });
    test('yalnız birim + yıl, yalnız birim', () {
      expect(worldCoinSentence(tr, const WorldCoin(level: 'named', unit: 'pence', year: 1983)),
          'Fotoğraftaki para 1983 tarihli, birimi peni gibi görünüyor.');
      expect(worldCoinSentence(tr, const WorldCoin(level: 'named', unit: 'cent')),
          'Fotoğraftaki paranın birimi sent gibi görünüyor.');
    });
    test('birim yok: yalnız yıl; hiçbiri yoksa cümle yok', () {
      expect(worldCoinSentence(tr, const WorldCoin(level: 'named', country: 'IT', year: 2002)),
          'Fotoğraftaki para 2002 tarihli görünüyor.');
      expect(worldCoinSentence(tr, const WorldCoin(level: 'named', country: 'US')), isNull);
      // birim olmadan değer tek başına söylenmez
      expect(worldCoinSentence(tr, const WorldCoin(level: 'named', denomination: 5)), isNull);
      expect(worldCoinAmount(tr, const WorldCoin(level: 'named', denomination: 5)), isNull);
    });
    test('bilinmeyen birim olduğu gibi yazılır', () {
      expect(worldCoinSentence(tr, const WorldCoin(level: 'named', unit: 'krone', denomination: 5)),
          'Fotoğraftaki para 5 krone gibi görünüyor.');
    });
  });

  group('cümle (EN)', () {
    final en = _l10n('en');
    test('ad İngilizce → cümleye doğrudan girer ("a quarter"), ayraç yok', () {
      expect(
          worldCoinSentence(en, const WorldCoin(level: 'named', country: 'US', unit: 'dollar', denomination: 0.25, year: 1998,
              localName: 'quarter', localLang: 'en')),
          'The coin in the photo appears to be a quarter dated 1998.');
      expect(
          worldCoinSentence(en, const WorldCoin(level: 'named', country: 'US', unit: 'cent', denomination: 1, year: 1998,
              localName: 'penny', localLang: 'en')),
          'The coin in the photo appears to be a penny dated 1998.');
      expect(
          worldCoinSentence(en, const WorldCoin(level: 'named', country: 'CA', unit: 'dollar', denomination: 1,
              localName: 'loonie', localLang: 'en')),
          'The coin in the photo appears to be a loonie.');
      expect(
          worldCoinSentence(en, const WorldCoin(level: 'named', country: 'GB', unit: 'pence', denomination: 50, year: 1997,
              localName: 'fifty pence piece', localLang: 'en')),
          'The coin in the photo appears to be a fifty pence piece dated 1997.');
      expect(
          worldCoinSentence(en, const WorldCoin(level: 'named', country: 'AU', unit: 'cent', denomination: 20, year: 2004,
              localName: 'twenty-cent coin', localLang: 'en')),
          'The coin in the photo appears to be a twenty-cent coin dated 2004.');
    });
    test('ad başka dilde → tırnak içinde + İngilizce karşılığı', () {
      expect(
          worldCoinSentence(en, const WorldCoin(level: 'named', country: 'IT', family: 'euro', unit: 'euro_cent',
              denomination: 50, year: 2002, localName: '50 centesimi', localLang: 'it')),
          'The coin in the photo appears to be a “50 centesimi” coin (50 euro cent) dated 2002.');
      expect(
          worldCoinSentence(en, const WorldCoin(level: 'named', country: 'IT', unit: 'lira_it', denomination: 500, year: 1985,
              localName: '500 lire', localLang: 'it')),
          'The coin in the photo appears to be a “500 lire” coin (500 lira) dated 1985.');
      expect(
          worldCoinSentence(en, const WorldCoin(level: 'named', country: 'NL', unit: 'euro_cent', denomination: 20,
              localName: '20 cent', localLang: 'nl')),
          'The coin in the photo appears to be a “20 cent” coin (20 euro cent).');
      expect(
          worldCoinSentence(en, const WorldCoin(level: 'named', country: 'GR', unit: 'euro', denomination: 2, year: 2002,
              localName: '2 ευρώ', localLang: 'el')),
          'The coin in the photo appears to be a “2 ευρώ” coin (2 euro) dated 2002.');
    });
    test('ad karşılığı zaten içeriyorsa ayraç yazılmaz (büyük / küçük harf, çoğul eki fark etmez)', () {
      expect(
          worldCoinSentence(en, const WorldCoin(level: 'named', country: 'DE', unit: 'pfennig', denomination: 10,
              localName: '10 Pfennig', localLang: 'de')),
          'The coin in the photo appears to be a “10 Pfennig” coin.');
      expect(
          worldCoinSentence(en, const WorldCoin(level: 'named', country: 'FR', unit: 'franc', denomination: 10, year: 1988,
              localName: '10 francs', localLang: 'fr')),
          'The coin in the photo appears to be a “10 francs” coin dated 1988.');
      expect(
          worldCoinSentence(en, const WorldCoin(level: 'named', country: 'ES', unit: 'euro', denomination: 2,
              localName: '2 euros', localLang: 'es')),
          'The coin in the photo appears to be a “2 euros” coin.');
      // Türkçede karşılık farklı sözcük olduğu için ayraç kalır
      expect(
          worldCoinSentence(_l10n('tr'), const WorldCoin(level: 'named', country: 'FR', unit: 'franc', denomination: 10, year: 1988,
              localName: '10 francs', localLang: 'fr')),
          'Fotoğraftaki para 1988 tarihli “10 francs” (10 frank) gibi görünüyor.');
      expect(
          worldCoinSentence(en, const WorldCoin(level: 'named', country: 'FR', unit: 'euro', denomination: 1, year: 2001,
              localName: '1 euro', localLang: 'fr')),
          'The coin in the photo appears to be a “1 euro” coin dated 2001.');
      expect(
          worldCoinSentence(en, const WorldCoin(level: 'named', country: 'DE', unit: 'euro', denomination: 2,
              localName: '2 Euro', localLang: 'de')),
          'The coin in the photo appears to be a “2 Euro” coin.');
    });
    test('ad yok → İngilizce değer + birim; "a ¼ dollar" gibi yapay biçim çıkmaz', () {
      expect(worldCoinSentence(en, const WorldCoin(level: 'named', unit: 'cent', denomination: 25, year: 1998)),
          'The coin in the photo appears to be a 25 cent coin dated 1998.');
      expect(worldCoinSentence(en, const WorldCoin(level: 'named', unit: 'dollar', denomination: 0.25, year: 1998)),
          'The coin in the photo appears to be a quarter dollar coin dated 1998.');
      expect(worldCoinSentence(en, const WorldCoin(level: 'named', unit: 'dollar', denomination: 0.5)),
          'The coin in the photo appears to be a half dollar coin.');
      expect(worldCoinSentence(en, const WorldCoin(level: 'named', unit: 'euro', denomination: 2)),
          'The coin in the photo appears to be a 2 euro coin.');
      expect(worldCoinSentence(en, const WorldCoin(level: 'named', unit: 'pence', year: 1983)),
          'The coin in the photo appears to be dated 1983; its unit appears to be the pence.');
      expect(worldCoinSentence(en, const WorldCoin(level: 'named', unit: 'cent')),
          'The unit of the coin in the photo appears to be the cent.');
      expect(worldCoinSentence(en, const WorldCoin(level: 'named', year: 2002)), 'The coin in the photo appears to be dated 2002.');
      for (final den in [0.25, 0.5]) {
        for (final dil in ['tr', 'en']) {
          final metin = worldCoinSentence(_l10n(dil), WorldCoin(level: 'named', unit: 'dollar', denomination: den, year: 1998))!;
          expect(metin.contains('¼') || metin.contains('½'), isFalse, reason: '$dil $den');
        }
      }
    });
  });

  group('olası notu', () {
    test('TR', () {
      final tr = _l10n('tr');
      expect(worldCoinPossibleNote(tr, const WorldCoin(level: 'possible', year: 2002)),
          'Fotoğraftaki para güncel bir madeni para olabilir: üzerinde 2002 tarihi okundu. ${tr.translate('modern_coin_desc')}');
      expect(worldCoinPossibleNote(tr, const WorldCoin(level: 'possible')),
          'Fotoğraftaki para güncel bir madeni para olabilir. ${tr.translate('modern_coin_desc')}');
    });
    test('EN', () {
      final en = _l10n('en');
      expect(worldCoinPossibleNote(en, const WorldCoin(level: 'possible', year: 2002)),
          'The coin in the photo may be a modern coin: the date 2002 was read on it. ${en.translate('modern_coin_desc')}');
    });
  });

  test('başlık (EN)', () {
    final en = _l10n('en');
    expect(worldCoinTitle(en, const WorldCoin(level: 'named', country: 'US')), 'This looks like a coin from the United States');
    expect(worldCoinTitle(en, const WorldCoin(level: 'named', country: 'NL')), 'This looks like a coin from the Netherlands');
    expect(worldCoinTitle(en, const WorldCoin(level: 'named', family: 'euro')), 'This looks like a euro coin');
    expect(worldCoinTitle(en, const WorldCoin(level: 'named')), 'This looks like a modern coin');
  });

  test('sunucunun gönderebildiği her ülke ve birimin iki dilde adı var', () {
    // dunya_kural.py: tablo sahipleri + işaret ülkeleri (BG) + DEGER_KALIPLARI birimleri
    const ulkeler = ['US', 'GB', 'CA', 'AU', 'NZ', 'DE', 'FR', 'IT', 'ES', 'NL', 'BE', 'AT', 'PT', 'IE', 'FI', 'EE', 'LV', 'LT',
      'SI', 'SK', 'HR', 'MT', 'CY', 'LU', 'AD', 'SM', 'MC', 'VA', 'BG'];
    const birimler = ['dollar', 'cent', 'euro', 'euro_cent', 'pence', 'penny', 'pound', 'crown', 'florin', 'shilling',
      'centime', 'franc', 'lira_it', 'peseta', 'pfennig'];
    const aileler = ['euro', 'dollar_cent', 'british_crown'];
    for (final dil in ['tr', 'en']) {
      final t = _tablo(dil);
      for (final u in ulkeler) {
        expect(t['world_country_$u'], isNotNull, reason: '$dil: world_country_$u');
      }
      for (final b in birimler) {
        expect(t['world_unit_$b'], isNotNull, reason: '$dil: world_unit_$b');
      }
      for (final a in aileler) {
        expect(t['world_coin_title_$a'], isNotNull, reason: '$dil: world_coin_title_$a');
      }
      // cümle anahtarları kodda birleştirilerek kurulur (taban + "_dated"): her biri iki dilde de olmalı
      for (final taban in ['native', 'local', 'local_plain', 'amount', 'unit']) {
        for (final ek in ['', '_dated']) {
          expect(t['world_coin_seen_$taban$ek'], isNotNull, reason: '$dil: world_coin_seen_$taban$ek');
        }
      }
      for (final k in ['world_coin_seen_year_only', 'world_coin_amount', 'world_value_quarter', 'world_value_half']) {
        expect(t[k], isNotNull, reason: '$dil: $k');
      }
    }
  });

  test('ülkesindeki ad her cümlede aynen korunur (çevrilmez, büyük / küçük harfi değişmez)', () {
    const adlar = {
      'quarter': 'en', 'toonie': 'en', '50 centesimi': 'it', '2 Euro': 'de', '20 λεπτά': 'el', '1 стотинка': 'bg',
      '5 ċenteżmi': 'mt', '10 centų': 'lt', '2 eurá': 'sk', '50 senttiä': 'fi',
    };
    for (final dil in ['tr', 'en']) {
      for (final e in adlar.entries) {
        final metin = worldCoinSentence(
            _l10n(dil), WorldCoin(level: 'named', unit: 'euro_cent', denomination: 50, year: 2010, localName: e.key, localLang: e.value))!;
        expect(metin.contains(e.key), isTrue, reason: '$dil: ${e.key}');
        expect(metin.contains('{'), isFalse, reason: '$dil: doldurulmamış yer tutucu — $metin');
      }
    }
  });

  test('analitik: world_coin parametresi olayın adını ve öteki parametreleri değiştirmez', () {
    // İmza: yeni parametre isteğe bağlı ve varsayılanı "no" (eski çağrılar derlenir)
    Future<void> Function({
      required int candidateCount,
      required bool noMatch,
      required bool uncertain,
      required int sides,
      required bool modernCoin,
      String worldCoin,
      double? topConfidence,
    }) f = AppAnalytics.instance.recognitionComplete;
    expect(f, isNotNull);
  });

  Widget uygulama(Locale dil, WorldCoin coin) => MaterialApp(
        locale: dil,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: Scaffold(
          body: Builder(builder: (context) => WorldCoinNotice(coin: coin, l10n: AppLocalizations.of(context))),
        ),
      );

  testWidgets('olası notu (TR): metin ve dünya simgesi', (tester) async {
    await tester.pumpWidget(uygulama(const Locale('tr'), const WorldCoin(level: 'possible', year: 2002)));
    await tester.pumpAndSettle();
    expect(find.textContaining('güncel bir madeni para olabilir'), findsOneWidget);
    expect(find.textContaining('2002'), findsOneWidget);
    expect(find.byIcon(Icons.public), findsOneWidget);
  });

  testWidgets('olası notu (EN)', (tester) async {
    await tester.pumpWidget(uygulama(const Locale('en'), const WorldCoin(level: 'possible', year: 1983)));
    await tester.pumpAndSettle();
    expect(find.textContaining('may be a modern coin'), findsOneWidget);
    expect(find.textContaining('1983'), findsOneWidget);
  });
}
