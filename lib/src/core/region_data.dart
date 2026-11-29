import '../l10n/app_localizations.dart';

class RegionData {
  /// Bölge kodları (kategori alias'ı). Görünen ad kodda değil, çeviri
  /// dosyasında: `region_<kod>` anahtarı → [name].
  static const List<String> regionCodes = [
    'pisidia-coins',
    'lydia-coins',
    'ionia-coins',
    'caria-coins',
    'lycia-coins',
    'phrygia-coins',
    'mysia-coins',
    'bithynia-coins',
    'pamphylia-coins',
    'cilicia-coins',
    'cappadocia-coins',
    'galatia-coins',
    'aeolis-coins',
    'troas-coins',
    'paphlagonia-coins',
    'pontus-coins',
    'other-ancient-regions-coins',
  ];

  /// Popularity order for regions (based on coin count and user interest)
  /// Higher number = more popular, shows first
  static const Map<String, int> regionPopularity = {
    'lydia-coins': 100,       // En popüler - Croeseid, Sardis
    'ionia-coins': 95,        // Ephesus, Miletus, Smyrna
    'caria-coins': 90,        // Halicarnassus, Knidos, Rhodes
    'lycia-coins': 85,        // Patara, Xanthos
    'phrygia-coins': 80,      // Laodiceia, Hierapolis
    'cilicia-coins': 75,      // Tarsus, Side
    'pamphylia-coins': 70,    // Aspendos, Perge, Side
    'mysia-coins': 65,        // Pergamum, Cyzicus
    'pisidia-coins': 60,      // Selge, Sagalassus
    'bithynia-coins': 55,     // Nicomedia, Nicaea
    'cappadocia-coins': 50,   // Caesarea
    'galatia-coins': 45,      // Ancyra
    'troas-coins': 40,        // Troy
    'aeolis-coins': 35,       // Ailios
    'pontus-coins': 30,       // Pontus
    'paphlagonia-coins': 25,  // Paflagonya
    'other-ancient-regions-coins': 0, // Her zaman en altta
  };

  /// Veritabanındaki gerçek darphane isimleri (nomisma.org formatında)
  static const Map<String, List<String>> mints = {
    'pisidia-coins': [
      'adada',
      'amblada',
      'andeda',
      'antiocheia_pisidia',
      'apollonia_mordiaeum',
      'ariassus',
      'ceraitae',
      'comama',
      'conana',
      'cormasa',
      'cremna',
      'etenna',
      'isinda',
      'malus',
      'parlais',
      'pednelissus',
      'prostanna',
      'sagalassus',
      'seleuceia_sidera',
      'selge',
      'termessus_major',
    ],
    'lydia-coins': [
      'aninetus',
      'apollonis',
      'caystriani',
      'clannudda',
      'heracleia_ad_sipylum',
      'hierocaesareia',
      'magnesia_ad_sipylum',
      'mastaura',
      'mostene',
      'nysa',
      'philadelpheia_lydia',
      'sardes',
      'stratoniceia_hadrianpolis',
      'thyatira',
      'thyessus',
      'tralles',
      'tripolis_ad_maeandrum',
    ],
    'ionia-coins': [
      'aerae',
      'chios',
      'clazomenae',
      'colophon',
      'ephesus',
      'erythrae',
      'heraclea_ad_latmum',
      'lebedus',
      'leucae',
      'magnesia_ad_maeandrum',
      'metropolis_ionia',
      'miletus',
      'myus',
      'naulochus',
      'pedasa',
      'phocaea',
      'phygela',
      'priene',
      'samos',
      'smyrna',
      'teos',
    ],
    'caria-coins': [
      'alabanda',
      'alinda',
      'amyzon',
      'antiocheia_ad_maeandrum',
      'apollonia_salbace',
      'astypalaea',
      'attuda',
      'bargasa',
      'bargylia',
      'callipolis',
      'calynda',
      'caryanda',
      'caunus',
      'ceramus',
      'chersonesus_cariae',
      'cidramus',
      'cnidus',
      'cos',
      'cranaus',
      'cys',
      'euippe',
      'euromus',
      'gordiuteichos',
      'halicarnassus',
      'harpasa',
      'heraclea_salbace',
      'hydisus',
      'iasus',
      'idyma',
      'kasolaba',
      'latmus',
      'mylasa',
      'myndus',
      'neapolis_ad_harpasum',
      'nisyros',
      'orthosia_caria',
      'plarasa',
      'rhodes',
      'stratoniceia',
      'syangela',
      'syme',
      'tabae',
      'telos',
      'termera',
      'thera',
    ],
    'lycia-coins': [
      'antiphellus',
      'aperlae',
      'apollonia_lycia',
      'araxa',
      'arycanda',
      'balbura',
      'bubon',
      'cadyanda',
      'candyba',
      'choma',
      'cibyra',
      'citanaura',
      'cragus',
      'cyane',
      'gagae',
      'limyra',
      'masicytes',
      'myra',
      'nisa_lycia',
      'oenoanda',
      'olympus',
      'patara',
      'phaselis',
      'phellus',
      'phoinix',
      'pinara',
      'podalia',
      'rhodiapolis',
      'sidyma',
      'telmessus',
      'termessus_minor',
      'tlos',
      'trebendae',
      'tymnessus',
      'xanthus',
      'zagaba',
    ],
    'phrygia-coins': [
      'abbaitis',
      'acmoneia',
      'aezanis',
      'amorium',
      'apamea_phrygiae',
      'appia',
      'blaundus',
      'cibyra',
      'colossae',
      'dionysopolis_phrygia',
      'dorylaeum',
      'eriza_phrygia',
      'eumeneia',
      'hieropolis_phrygia',
      'hydrela',
      'kamos',
      'kleonnaeion',
      'laodiceia_ad_lycum',
      'larbenoi',
      'leonnaea',
      'lysias',
      'peltae',
      'philomelium',
      'prymnessus',
      'sanaus',
      'stectorium',
      'synnada',
      'toriaion',
    ],
    'mysia-coins': [
      'adramyteum',
      'apollonia_ad_rhyndacum',
      'astyra_mysia',
      'atarneus',
      'came',
      'cisthene',
      'cyzicus',
      'eleutherion',
      'gambrium',
      'germe',
      'hadrianeia',
      'hadriani_ad_olympum',
      'hadrianothera',
      'harpagion',
      'iolla',
      'lampsacus',
      'miletopolis',
      'parium',
      'pergamum',
      'perperene',
      'placia',
      'poimanenum',
      'priapus',
      'proconnesus',
      'teuthrania',
      'thebe',
      'zeleia',
    ],
    'bithynia-coins': [
      'astacus_bithynia',
      'bithynium',
      'calchedon',
      'cius',
      'dia',
      'heracleia_pontica',
      'myrlea',
      'nicaea_bithynia',
      'nicomedia',
      'prusa_ad_olympum',
      'tium',
    ],
    'pamphylia-coins': [
      'aspendus',
      'attaleia',
      'magydus',
      'perge',
      'side',
      'sillyum',
    ],
    'cilicia-coins': [
      'adana',
      'aegeae_cilicia',
      'alexandreia_ad_issum',
      'anazarbus',
      'anemurium',
      'aphrodisias_cilicia',
      'celenderis',
      'cibyra_minor',
      'coropissus',
      'corycus',
      'elaeusa',
      'epiphaneia_cilicia',
      'hieropolis_castabala',
      'holmi',
      'issus',
      'mallus',
      'mopsus',
      'myriandrus',
      'nagidus',
      'rhosus',
      'seleuceia_ad_calycadnum',
      'soli-pompeiopolis',
      'tarsus',
      'ura',
      'zephyrium',
    ],
    'cappadocia-coins': [
      'anisa',
      'cybistra',
      'eusebeia',
      'morima',
      'tyana',
    ],
    'galatia-coins': [
      'gordion',
      'pessinus',
      'tavium',
    ],
    'aeolis-coins': [
      'aegae_aeolis',
      'attaea',
      'autocane',
      'boeone',
      'cyme_aeolis',
      'elaea',
      'grynium',
      'larisa',
      'myrina_aeolis',
      'neonteichos',
      'olympus_aeolis',
      'pitane',
      'pordosilene',
      'temnus',
      'tisna',
    ],
    'troas-coins': [
      'abydus',
      'achilleion',
      'alexandreia_troas',
      'antandrus',
      'assus',
      'birytis',
      'cebren',
      'colone_troas',
      'dardanus',
      'gargara',
      'gentinus',
      'gergis',
      'hamaxitus',
      'ilium',
      'lamponeia',
      'larissa_troas',
      'neandria',
      'ophrynium',
      'rhoeteium',
      'scamandria',
      'scepsis',
      'sigeum',
      'tenedos',
      'thymbra',
    ],
    'paphlagonia-coins': [
      'abonuteichos',
      'amastris',
      'cromna',
      'pimolisa',
      'pompeiopolis',
      'sesamus',
      'sinope',
    ],
    'pontus-coins': [
      'aemilium',
      'amasia',
      'amisus',
      'cabeira',
      'chabacta',
      'comana',
      'gaziura',
      'laodiceia_pontus',
      'pharnaceia',
      'sarbanissa',
      'taulara',
      'trapezus',
      'zela',
    ],
    'other-ancient-regions-coins': [
      'arkathiokerta',
      'iconium',
      'isaura',
      'laranda',
      'samsosata',
      'savatra',
    ],
  };

  /// Bölgenin arayüz dilindeki adı; bilinmeyen kod olduğu gibi döner.
  static String getRegionName(String? regionCode, AppLocalizations l10n) {
    if (regionCode == null || regionCode.isEmpty) return '-';
    if (!regionCodes.contains(regionCode)) return regionCode;
    return l10n.translate('region_$regionCode');
  }

  static List<String> getMintsForRegion(String? regionCode) {
    if (regionCode == null || regionCode.isEmpty) return [];
    return mints[regionCode] ?? [];
  }

  /// (kod, ad) çiftleri, ada göre alfabetik.
  static List<MapEntry<String, String>> getAllRegions(AppLocalizations l10n) {
    return [for (final c in regionCodes) MapEntry(c, getRegionName(c, l10n))]
      ..sort((a, b) => a.value.compareTo(b.value));
  }

  /// (kod, ad) çiftleri, popülerliğe göre ("diğer" her zaman sonda).
  static List<MapEntry<String, String>> getRegionsByPopularity(AppLocalizations l10n) {
    final entries = [for (final c in regionCodes) MapEntry(c, getRegionName(c, l10n))];
    entries.sort((a, b) {
      final popA = regionPopularity[a.key] ?? 0;
      final popB = regionPopularity[b.key] ?? 0;
      return popB.compareTo(popA); // Descending order
    });
    return entries;
  }

  /// Get popularity score for a region
  static int getRegionPopularity(String? regionCode) {
    if (regionCode == null) return 0;
    return regionPopularity[regionCode] ?? 0;
  }
}
