import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:nb_utils/nb_utils.dart';
import '../../core/app_theme.dart';
import '../../core/coin_format.dart';
import '../../core/region_data.dart';
import '../../prokit_ui/numistr_colors.dart';
import '../../core/num_colors.dart';
import '../../l10n/app_localizations.dart';
import 'map_label_layout.dart';
import 'map_locations_api.dart';
import 'map_marker_icons.dart';
import '../../widgets/pro_feature.dart';
import '../../core/analytics/app_analytics.dart';
import '../../models/article.dart';
import '../articles/articles_api.dart';
import '../articles/story_links.dart';

/// Antik Anadolu haritası için veri modelleri
///
/// Veri dosyası (`assets/data/ancient_map_data.json`) yalnız kimlik ve
/// koordinat taşır; görünen ad/açıklama çeviri dosyalarındadır: bölge adı
/// `region_<kod>` (alt bölge `map_subregion_<ad>`), darphane adı `map_mint_<id>`,
/// açıklaması `map_mint_<id>_desc`.
class AncientMapRegion {
  final double lat;
  final double lng;
  final String regionCode;

  /// "Diğer bölgeler" haritada tek etiket değil, sitedeki gibi alt bölgeleriyle
  /// (Kommagene, İsaurya, Likaonya, Sofene) gösterilir.
  final String? subregion;

  AncientMapRegion({
    required this.lat,
    required this.lng,
    required this.regionCode,
    this.subregion,
  });

  factory AncientMapRegion.fromJson(Map<String, dynamic> json) {
    return AncientMapRegion(
      lat: (json['lat'] ?? 0).toDouble(),
      lng: (json['lng'] ?? 0).toDouble(),
      regionCode: json['regionCode'] ?? '',
      subregion: json['subregion'] as String?,
    );
  }

  /// Etiket kimliği: aynı bölgenin alt bölgeleri ayrı etiketlerdir.
  String get key => subregion ?? regionCode;

  String displayName(AppLocalizations l10n) =>
      subregion != null ? l10n.translate('map_subregion_$subregion') : RegionData.getRegionName(regionCode, l10n);
}

class AncientMapMint {
  final String id;

  /// Latince/kanonik ad — sikkenin darphane adıyla eşleştirmede kullanılır.
  final String name;

  /// Eşleştirmede kabul edilen diğer yazımlar (görüntü metni değil).
  final List<String> aliases;
  final double lat;
  final double lng;
  final String region;

  AncientMapMint({
    required this.id,
    required this.name,
    this.aliases = const [],
    required this.lat,
    required this.lng,
    required this.region,
  });

  factory AncientMapMint.fromJson(Map<String, dynamic> json) {
    return AncientMapMint(
      id: json['id'] ?? '',
      name: json['name'] ?? '',
      aliases: (json['aliases'] as List?)?.cast<String>() ?? const [],
      lat: (json['lat'] ?? 0).toDouble(),
      lng: (json['lng'] ?? 0).toDouble(),
      region: json['region'] ?? '',
    );
  }

  String displayName(AppLocalizations l10n) => l10n.translate('map_mint_$id');
  String description(AppLocalizations l10n) => l10n.translate('map_mint_${id}_desc');

  /// Sikkenin darphane adı bu darphaneye mi ait? (büyük/küçük harf duyarsız)
  bool matches(String mintName) {
    final wanted = mintName.toLowerCase();
    return name.toLowerCase() == wanted || aliases.any((a) => a.toLowerCase() == wanted);
  }
}

class AncientMapData {
  final List<AncientMapRegion> regions;
  final List<AncientMapMint> mints;

  AncientMapData({required this.regions, required this.mints});

  factory AncientMapData.fromJson(Map<String, dynamic> json) {
    return AncientMapData(
      regions: (json['regions'] as List?)
              ?.map((r) => AncientMapRegion.fromJson(r))
              .toList() ??
          [],
      mints: (json['mints'] as List?)
              ?.map((m) => AncientMapMint.fromJson(m))
              .toList() ??
          [],
    );
  }
}

/// Önemli antik kent (sitedeki `majorCities` listesi, `assets/data/ancient_major_cities.json`).
class AncientMapCity {
  final String name;
  final double lat;
  final double lng;

  const AncientMapCity({required this.name, required this.lat, required this.lng});

  factory AncientMapCity.fromJson(Map<String, dynamic> json) => AncientMapCity(
        name: json['name'] as String,
        lat: (json['lat'] as num).toDouble(),
        lng: (json['lng'] as num).toDouble(),
      );

  LatLng get position => LatLng(lat, lng);
}

/// Haritanın kaldığı yer: yazıdan dönünce aynı görünümle açmak için (bkz. `openAncientMap`).
class AncientMapView {
  final LatLng center;
  final double zoom;

  /// Kartı açık olan kentin adı; yoksa null.
  final String? cityName;

  const AncientMapView({required this.center, required this.zoom, this.cityName});
}

/// Haritadan yazı açma isteği: yazı kimliği ve haritanın o anki görünümü.
typedef MapArticleOpener = void Function(int articleId, AncientMapView view);

/// Tam ekrandaki "konuma git" gibi dış komutlar için (eski flutter_map `MapController` yerine).
class AncientMapController {
  _AncientMapWidgetState? _state;

  Future<void> moveTo(LatLng target, double zoom) async => _state?._moveTo(target, zoom);
}

/// Antik harita — sitedeki `/tr/antik-harita` ile aynı yöntem: Google haritası, aynı stil
/// (`assets/data/ancient_map_style.json`: tüm etiketler kapalı, toprak/su renkleri); üstünde
/// antik bölge adları ve `/v1/locations` yerleşimleri. Site arazi türünü kullanır; Android'de
/// stil yalnız normal türde çalıştığı için burada kabartma yok. Güncel yer adları hiç
/// görünmez: güncel harita yalnız Pro'nun "Google Haritalar'da göster" bağlantısıyla açılır.
///
/// Sitenin zoom'a göre katman değiştirmesi yok; harita sikkenin darphanesine odaklanır.
class AncientMapWidget extends ConsumerStatefulWidget {
  /// Odaklanılacak koordinatlar (sikkenin darphanesi)
  final LatLng? focusPoint;

  /// Vurgulanacak darphane adı (kartta başlık)
  final String? highlightMint;

  /// Tam ekran modunda mı (değilse hareketsiz, hafif "lite" önizleme)
  final bool isFullScreen;

  final AncientMapController? controller;

  /// Pro üyede seçilen noktanın kartında "Güncel haritada göster" doğrudan açılır;
  /// ücretsizde PRO rozetiyle görünür ve abonelik penceresi açar (2026-09-27).
  final bool isPro;

  /// Verilirse harita bu görünümle açılır ([focusPoint] yerine).
  final AncientMapView? initialView;

  /// Verilirse yazıyı çağıran açar; verilmezse harita kapanır ve yazı alttaki sayfanın üstüne gelir.
  final MapArticleOpener? onOpenArticle;

  const AncientMapWidget({
    super.key,
    this.focusPoint,
    this.highlightMint,
    this.isFullScreen = false,
    this.controller,
    this.isPro = false,
    this.initialView,
    this.onOpenArticle,
  });

  @override
  ConsumerState<AncientMapWidget> createState() => _AncientMapWidgetState();
}

/// Bilgi kartında gösterilen yer: bir yerleşim ya da sikkenin kendi darphanesi.
class _Selection {
  final String title;
  final MapLocation? location;
  final bool isHighlight;
  final String? summary;
  final bool loadingSummary;

  /// Haritadaki nokta: güncel harita bağlantısı buraya açılır.
  final LatLng? position;

  const _Selection({
    required this.title,
    this.location,
    this.isHighlight = false,
    this.summary,
    this.loadingSummary = false,
    this.position,
  });

  _Selection copyWith({MapLocation? location, String? summary, bool? loadingSummary}) => _Selection(
        title: title,
        location: location ?? this.location,
        isHighlight: isHighlight,
        summary: summary ?? this.summary,
        loadingSummary: loadingSummary ?? this.loadingSummary,
        position: position,
      );
}

class _AncientMapWidgetState extends ConsumerState<AncientMapWidget> {
  static const _anatolia = LatLng(38.5, 32.0);

  /// Sikkenin koordinatına bu kadar yakın darphane kaydı aynı yer sayılır (Cremna → LOC-0368);
  /// bu yakınlıktaki kent de ayrıca çizilmez (sikke işareti zaten orada).
  static const _sameMintKm = 8.0;

  /// Kente tıklanınca ayrıntısı bu yarıçaptaki en yakın yerleşim kaydından gelir.
  static const _cityMatchKm = 5.0;

  AncientMapData? _mapData;
  String? _style;
  bool _loading = true;
  String? _error;
  GoogleMapController? _map;
  double _zoom = 8;
  late LatLng _center;

  // Görüntüleme seçenekleri
  bool _showRegionLabels = true;
  bool _showCities = true;

  /// Lejant varsayılan kapalı; açıkken bilgi kartıyla çakışmasın diye kart
  /// açılınca gizlenir (2026-09-26 cihaz testi: lejant kartın üstüne biniyordu).
  bool _showLegend = false;

  /// Sade harita (2026-09-27 kullanıcı isteği): sitedeki 130 önemli kent; yalnız adı
  /// sığanlar çizilir, sikkenin darphanesine yakın olan önce yerleşir.
  List<AncientMapCity> _cities = const [];
  List<int> _cityOrder = const [];
  Set<int> _shownCities = const {};
  double? _layoutZoom;

  MapLocation? _highlightLocation;
  _Selection? _selected;
  int _selectSeq = 0;

  Map<String, MapIcon> _regionIcons = const {};
  Map<String, MapIcon> _cityIcons = const {};
  MapIcon? _highlightIcon;
  String? _iconsKey;

  String get _lang => Localizations.localeOf(context).languageCode == 'en' ? 'en' : 'tr';

  @override
  void initState() {
    super.initState();
    widget.controller?._state = this;
    _zoom = widget.initialView?.zoom ?? (widget.focusPoint != null ? 8.0 : 6.0);
    _center = widget.initialView?.center ?? widget.focusPoint ?? _anatolia;
    final mint = widget.highlightMint?.trim();
    if (widget.isFullScreen && widget.focusPoint != null && mint != null && mint.isNotEmpty) {
      _selected = _Selection(title: CoinFormat.titleCase(mint), isHighlight: true, position: widget.focusPoint);
    }
    _loadMapData();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _buildIcons();
  }

  @override
  void dispose() {
    if (widget.controller?._state == this) widget.controller?._state = null;
    super.dispose();
  }

  Future<void> _loadMapData() async {
    try {
      final results = await Future.wait([
        rootBundle.loadString('assets/data/ancient_map_data.json'),
        rootBundle.loadString('assets/data/ancient_map_style.json'),
        rootBundle.loadString('assets/data/ancient_major_cities.json'),
      ]);
      if (!mounted) return;
      final cities = [
        for (final c in json.decode(results[2]) as List) AncientMapCity.fromJson(c as Map<String, dynamic>),
      ];
      final origin = widget.focusPoint ?? _anatolia;
      final order = [
        for (var i = 0; i < cities.length; i++)
          if (widget.focusPoint == null || _km(origin, cities[i].position) > _sameMintKm) i,
      ]..sort((a, b) => _km(origin, cities[a].position).compareTo(_km(origin, cities[b].position)));
      setState(() {
        _mapData = AncientMapData.fromJson(json.decode(results[0]));
        _style = results[1];
        _cities = cities;
        _cityOrder = order;
        _loading = false;
      });
      _buildIcons();
      final cityName = widget.initialView?.cityName;
      final city = cityName == null ? null : cities.where((c) => c.name == cityName).firstOrNull;
      if (city != null) _selectCity(city);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  /// Bölge etiketleri dile ve ekran yoğunluğuna göre çizilir; ikisi değişirse yeniden.
  Future<void> _buildIcons() async {
    final data = _mapData;
    if (data == null) return;
    final l10n = AppLocalizations.of(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final font = Theme.of(context).textTheme.bodyMedium?.fontFamily;
    final key = '$_lang|$dpr|$font';
    if (key == _iconsKey) return;
    _iconsKey = key;

    final labels = <String, MapIcon>{};
    for (final r in data.regions) {
      labels[r.key] = await MapMarkerIcons.regionLabel(
        r.displayName(l10n),
        getRegionColor(r.regionCode.replaceAll('-coins', '')),
        dpr,
        fontFamily: font,
      );
    }
    final cities = <String, MapIcon>{};
    for (final c in _cities) {
      cities[c.name] = await MapMarkerIcons.cityMarker(c.name, dpr, fontFamily: font);
    }
    final highlight = await MapMarkerIcons.coinMarker(dpr);
    if (!mounted || key != _iconsKey) return;
    setState(() {
      _regionIcons = labels;
      _cityIcons = cities;
      _highlightIcon = highlight;
      _layoutZoom = null;
    });
    _layoutCities();
  }

  /// Kentleri adlarıyla, birbirinin ve bölge etiketlerinin üstüne binmeden yerleştirir.
  /// Yakınlaştıkça yer açılır, daha çok kent görünür.
  void _layoutCities() {
    final data = _mapData;
    if (data == null || _cityIcons.isEmpty) return;
    final zoom = _zoom;
    if (_layoutZoom != null && (zoom - _layoutZoom!).abs() < 0.05) return;
    _layoutZoom = zoom;

    Rect box(LatLng p, MapIcon icon) {
      final c = worldPixel(p.latitude, p.longitude, zoom);
      final w = icon.size.width;
      final h = icon.size.height;
      return Rect.fromLTWH(c.dx - icon.anchor.dx * w, c.dy - icon.anchor.dy * h, w, h);
    }

    final obstacles = <Rect>[
      if (_showRegionLabels)
        for (final r in data.regions)
          if (_regionIcons[r.key] case final icon?)
            // gölge payı (4 px) çakışmaya sayılmaz
            box(LatLng(r.lat, r.lng), icon).deflate(4),
      if (widget.focusPoint != null && _highlightIcon != null) box(widget.focusPoint!, _highlightIcon!).deflate(8),
    ];
    final shown = placeLabels<int>(
      [
        for (final i in _cityOrder)
          if (_cityIcons[_cities[i].name] case final icon?) MapEntry(i, box(_cities[i].position, icon)),
      ],
      obstacles,
    );
    if (!setEquals(shown, _shownCities)) setState(() => _shownCities = shown);
  }

  void _onMapCreated(GoogleMapController controller) {
    _map = controller;
    // Önizlemede kart yok; darphane kaydı yalnız tam ekranda gerekir.
    if (widget.isFullScreen) _matchHighlight();
  }

  void _onCameraIdle() {
    if (widget.isFullScreen) _layoutCities();
  }

  /// [p] çevresindeki en yakın yerleşim kaydı (site ile aynı `/v1/locations` ucu).
  Future<MapLocation?> _nearestLocation(LatLng p, double maxKm, {bool mintsOnly = false}) async {
    final dLat = maxKm / 111.0;
    final dLng = dLat / math.cos(p.latitude * math.pi / 180);
    final list = await ref.read(mapLocationsApiProvider).inBounds(
          swLat: p.latitude - dLat,
          swLng: p.longitude - dLng,
          neLat: p.latitude + dLat,
          neLng: p.longitude + dLng,
          lang: _lang,
        );
    MapLocation? best;
    var bestKm = maxKm;
    for (final l in list) {
      if (mintsOnly && !l.hasCoins) continue;
      final km = _km(p, LatLng(l.lat, l.lng));
      if (km <= bestKm) {
        best = l;
        bestKm = km;
      }
    }
    return best;
  }

  /// Sikkenin koordinatına en yakın darphane kaydı: kartta onun özeti ve makalesi gösterilir.
  Future<void> _matchHighlight() async {
    final f = widget.focusPoint;
    if (f == null || _highlightLocation != null) return;
    final best = await _nearestLocation(f, _sameMintKm, mintsOnly: true);
    if (best == null || !mounted) return;
    setState(() => _highlightLocation = best);
    final sel = _selected;
    if (sel != null && sel.isHighlight && sel.location == null) _loadSummary(sel.copyWith(location: best));
  }

  /// Kent adı ANINDA gösterilir; ayrıntısı en yakın yerleşim kaydından gelir (sitedeki kartla aynı).
  Future<void> _selectCity(AncientMapCity city) async {
    final seq = ++_selectSeq;
    setState(() {
      _selected = _Selection(title: city.name, loadingSummary: true, position: city.position);
      _showLegend = false;
    });
    final loc = await _nearestLocation(city.position, _cityMatchKm);
    if (!mounted || seq != _selectSeq) return;
    if (loc == null) {
      setState(() => _selected = _Selection(title: city.name, position: city.position));
      return;
    }
    _loadSummary(_Selection(title: city.name, location: loc, position: city.position));
  }

  static double _km(LatLng a, LatLng b) {
    const r = 6371.0;
    final dLat = (b.latitude - a.latitude) * math.pi / 180;
    final dLng = (b.longitude - a.longitude) * math.pi / 180;
    final h = math.pow(math.sin(dLat / 2), 2) +
        math.cos(a.latitude * math.pi / 180) * math.cos(b.latitude * math.pi / 180) * math.pow(math.sin(dLng / 2), 2);
    return 2 * r * math.asin(math.sqrt(h));
  }

  /// Ad ANINDA gösterilir; özet gelince eklenir (sitedeki açılır kartla aynı davranış).
  Future<void> _loadSummary(_Selection sel) async {
    final loc = sel.location;
    if (loc == null) {
      setState(() => _selected = sel);
      return;
    }
    setState(() {
      _selected = sel.copyWith(loadingSummary: true);
      _showLegend = false;
    });
    final summary = await ref.read(mapLocationsApiProvider).summary(loc.id, _lang);
    if (!mounted || _selected?.location?.id != loc.id) return;
    setState(() => _selected = _selected!.copyWith(summary: summary ?? '', loadingSummary: false));
  }

  void _selectHighlight() {
    ++_selectSeq;
    final mint = widget.highlightMint?.trim();
    final title = (mint != null && mint.isNotEmpty)
        ? CoinFormat.titleCase(mint)
        : (_highlightLocation?.name ?? AppLocalizations.of(context).translate('highlighted_mint'));
    _loadSummary(_Selection(title: title, location: _highlightLocation, isHighlight: true, position: widget.focusPoint));
  }

  Future<void> _moveTo(LatLng target, double zoom) async {
    await _map?.animateCamera(CameraUpdate.newLatLngZoom(target, zoom));
  }

  Set<Marker> _markers() {
    final markers = <Marker>{};
    final data = _mapData;
    if (data != null && _showRegionLabels) {
      for (final r in data.regions) {
        final icon = _regionIcons[r.key];
        if (icon == null) continue;
        markers.add(Marker(
          markerId: MarkerId('region_${r.key}'),
          position: LatLng(r.lat, r.lng),
          icon: icon.icon,
          anchor: icon.anchor,
          zIndexInt: 1,
          consumeTapEvents: true,
        ));
      }
    }

    if (_showCities) {
      for (final i in _shownCities) {
        final city = _cities[i];
        final icon = _cityIcons[city.name];
        if (icon == null) continue;
        markers.add(Marker(
          markerId: MarkerId('city_$i'),
          position: city.position,
          icon: icon.icon,
          anchor: icon.anchor,
          zIndexInt: 2,
          consumeTapEvents: true,
          onTap: widget.isFullScreen ? () => _selectCity(city) : null,
        ));
      }
    }

    final f = widget.focusPoint;
    final highlight = _highlightIcon;
    if (f != null && highlight != null) {
      markers.add(Marker(
        markerId: const MarkerId('highlight'),
        position: f,
        icon: highlight.icon,
        anchor: highlight.anchor,
        zIndexInt: 10,
        consumeTapEvents: true,
        onTap: widget.isFullScreen ? _selectHighlight : null,
      ));
    }
    return markers;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(color: numPrimary),
      );
    }

    if (_error != null || _mapData == null) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.error_outline, size: 48, color: Colors.red.shade400),
            16.height,
            Text(
              l10n.translate('map_load_error'),
              style: boldTextStyle(size: 16),
            ),
            8.height,
            Text(
              l10n.translate('error_generic'),
              style: secondaryTextStyle(size: 12),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      );
    }

    return Stack(
      children: [
        // Harita: sitedeki antik harita stili (etiketsiz, aynı renkler). Android'de JSON stil
        // (bulut stili dahil) yalnız normal türde uygulanır; arazi türünde stil tümüyle
        // yok sayılıyor, güncel adlar görünüyordu (2026-09-27 cihaz + Cloud önizleme).
        GoogleMap(
          initialCameraPosition: CameraPosition(target: _center, zoom: _zoom),
          style: _style,
          mapType: MapType.normal,
          liteModeEnabled: !widget.isFullScreen,
          zoomControlsEnabled: false,
          mapToolbarEnabled: false,
          myLocationButtonEnabled: false,
          compassEnabled: false,
          rotateGesturesEnabled: false,
          tiltGesturesEnabled: false,
          scrollGesturesEnabled: widget.isFullScreen,
          zoomGesturesEnabled: widget.isFullScreen,
          minMaxZoomPreference: const MinMaxZoomPreference(4, 12),
          markers: _markers(),
          onMapCreated: _onMapCreated,
          onCameraMove: (position) {
            _zoom = position.zoom;
            _center = position.target;
          },
          onCameraIdle: _onCameraIdle,
          onTap: (_) {
            if (_selected != null) setState(() => _selected = null);
          },
        ),

        // Kontrol paneli (tam ekran modunda). Yatayda yükseklik az: sığmazsa kayar.
        if (widget.isFullScreen)
          Positioned.fill(
            child: SafeArea(
              child: Align(
                alignment: Alignment.topRight,
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  // Sabit genişlik: paneldeki Divider'lar verilen tüm genişliği
                  // kaplıyordu, panel haritanın üstünü örttü (cihazda görüldü).
                  child: SizedBox(
                    width: 52,
                    child: SingleChildScrollView(child: _buildControlPanel(l10n)),
                  ),
                ),
              ),
            ),
          ),

        // Seçili yerin bilgi kartı (yalnız tam ekran; önizlemede 'Haritada
        // göster' katmanıyla çakışıyordu). Yatayda tüm genişliği kaplamasın.
        if (widget.isFullScreen && _selected != null)
          Positioned(
            bottom: 12,
            left: 12,
            child: SafeArea(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 380),
                child: _buildInfoCard(l10n),
              ),
            ),
          ),

        // Lejant: istek üzerine, kart açık değilken
        if (widget.isFullScreen && _showLegend && _selected == null)
          Positioned(
            bottom: 12,
            left: 12,
            child: SafeArea(child: _buildLegend(l10n)),
          ),
      ],
    );
  }

  /// Kontrol paneli
  Widget _buildControlPanel(AppLocalizations l10n) {
    final c = context.numColors;
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: c.card.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.1),
            blurRadius: 8,
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildControlButton(
            icon: Icons.zoom_in,
            onPressed: () => _map?.animateCamera(CameraUpdate.zoomIn()),
          ),
          4.height,
          _buildControlButton(
            icon: Icons.zoom_out,
            onPressed: () => _map?.animateCamera(CameraUpdate.zoomOut()),
          ),
          const Divider(height: 16),
          _buildToggleButton(
            icon: Icons.label,
            isActive: _showRegionLabels,
            onPressed: () {
              setState(() => _showRegionLabels = !_showRegionLabels);
              _layoutZoom = null; // bölge etiketleri kalkınca kentlere yer açılır
              _layoutCities();
            },
            tooltip: l10n.translate('show_regions'),
          ),
          4.height,
          _buildToggleButton(
            icon: Icons.location_city,
            isActive: _showCities,
            onPressed: () => setState(() => _showCities = !_showCities),
            tooltip: l10n.translate('show_cities'),
          ),
          4.height,
          _buildToggleButton(
            icon: Icons.info_outline,
            isActive: _showLegend,
            onPressed: () => setState(() {
              _showLegend = !_showLegend;
              if (_showLegend) _selected = null;
            }),
            tooltip: l10n.translate('legend'),
          ),
          const Divider(height: 16),
          _buildControlButton(
            icon: Icons.center_focus_strong,
            onPressed: () => _moveTo(_anatolia, 6.0),
            tooltip: l10n.translate('reset_view'),
          ),
        ],
      ),
    );
  }

  Widget _buildControlButton({
    required IconData icon,
    required VoidCallback onPressed,
    String? tooltip,
  }) {
    return Tooltip(
      message: tooltip ?? '',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: Colors.brown.shade50,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, size: 20, color: Colors.brown.shade700),
          ),
        ),
      ),
    );
  }

  Widget _buildToggleButton({
    required IconData icon,
    required bool isActive,
    required VoidCallback onPressed,
    String? tooltip,
  }) {
    final c = context.numColors;
    return Tooltip(
      message: tooltip ?? '',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: isActive ? numPrimary : c.surface,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, size: 20, color: isActive ? Colors.white : c.textMuted),
          ),
        ),
      ),
    );
  }

  /// Bilgi kartı: sitedeki açılır kartla aynı içerik — ad, özet, "Ayrıntılı bilgi" (makale).
  Widget _buildInfoCard(AppLocalizations l10n) {
    final sel = _selected;
    if (sel == null) return const SizedBox.shrink();

    final isMint = sel.isHighlight || (sel.location?.hasCoins ?? false);
    final color = sel.isHighlight ? MapMarkerIcons.coinHighlightColor : MapMarkerIcons.settlementColor;
    final c = context.numColors;
    final articleId = sel.location?.articleId;
    final summary = sel.loadingSummary ? l10n.translate('loading') : sel.summary;

    return Container(
      padding: const EdgeInsets.fromLTRB(8, 10, 0, 10),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.15),
            blurRadius: 12,
            offset: const Offset(0, -2),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.1),
              shape: BoxShape.circle,
              border: Border.all(color: color, width: 1.5),
            ),
            child: Icon(isMint ? Icons.account_balance : Icons.place_outlined, color: color, size: 18),
          ),
          10.width,
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                // Kart haritayı az kapatsın (28 Kas, kullanıcı): ad 14, bağlantılar 11, yan boşluklar dar; özet paragrafı 12 kalır.
                Text(sel.title, style: boldTextStyle(size: 14, color: c.text)),
                if (summary != null && summary.isNotEmpty) ...[
                  4.height,
                  Text(
                    summary,
                    style: secondaryTextStyle(size: 12, color: c.textMuted),
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
                Wrap(
                  spacing: 16,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (articleId != null)
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 0, vertical: 2),
                          foregroundColor: c.accent,
                          visualDensity: VisualDensity.compact,
                          textStyle: const TextStyle(fontFamily: AppTheme.fontFamily, fontSize: 11, fontWeight: FontWeight.w600),
                        ),
                        onPressed: () => _openArticle(articleId),
                        icon: const Icon(Icons.article_outlined, size: 13),
                        label: Text(l10n.translate('open_article')),
                      ),
                    if (sel.position != null)
                      TextButton(
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 0, vertical: 2),
                          foregroundColor: c.accent,
                          visualDensity: VisualDensity.compact,
                          textStyle: const TextStyle(fontFamily: AppTheme.fontFamily, fontSize: 11, fontWeight: FontWeight.w600),
                        ),
                        onPressed: () => _openModernMap(sel.position!),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.public, size: 13),
                            6.width,
                            Flexible(
                              child: Text(
                                l10n.translate('show_on_modern_map'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            6.width,
                            const ProBadge(),
                          ],
                        ),
                      ),
                  ],
                ),
                if (sel.location != null) _placeStories(sel.location!.id, l10n),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close),
            onPressed: () => setState(() => _selected = null),
            visualDensity: VisualDensity.compact,
            iconSize: 20,
            color: c.textMuted,
          ),
        ],
      ),
    );
  }

  /// "Bu kentin hikâyeleri" (28 Kas 2026, API 1.31.0): yerleşimin darphanelerine bağlı en çok 2 blog yazısı.
  /// Yüklenirken ya da bağ yokken hiçbir şey çizilmez; kart yüksekliği yalnız hikâye varsa artar.
  Widget _placeStories(String locId, AppLocalizations l10n) {
    final stories = ref.watch(placeStoriesProvider(locId)).valueOrNull ?? const <Article>[];
    if (stories.isEmpty) return const SizedBox.shrink();
    return StoryLinks(
      stories: stories,
      compact: true,
      heading: l10n.translate('place_stories'),
      onOpen: (id) {
        AppAnalytics.instance.storyOpen(id: id, source: 'harita');
        _openArticle(id);
      },
    );
  }

  /// Makale uygulama içinde açılır. Tam ekran harita yatay ve kök navigatörde: önce kapanır,
  /// makale sikke detayının üstüne gelir (geri → sikke).
  void _openArticle(int articleId) {
    final open = widget.onOpenArticle;
    if (open != null) {
      open(articleId, AncientMapView(center: _center, zoom: _zoom, cityName: _selected?.title));
      return;
    }
    final router = GoRouter.of(context);
    Navigator.of(context, rootNavigator: true).maybePop();
    router.push('/article/$articleId');
  }

  /// Güncel harita Pro ayrıcalığı (sikke sayfasındaki düğmeyle aynı kural). Ücretsizde
  /// abonelik penceresi; "Pro'yu al" önce tam ekran haritayı kapatır (abonelik sayfası
  /// haritanın altında açılmasın), sonra abonelik sayfasına gider.
  void _openModernMap(LatLng p) {
    if (widget.isPro) {
      openInModernMap(p.latitude, p.longitude);
      return;
    }
    final router = GoRouter.maybeOf(context);
    showProFeatureDialog(
      context,
      featureName: AppLocalizations.of(context).translate('feature_modern_map'),
      onBuy: () {
        Navigator.of(context, rootNavigator: true).maybePop();
        router?.push('/subscription');
      },
    );
  }

  /// Lejant
  Widget _buildLegend(AppLocalizations l10n) {
    final c = context.numColors;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.card.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.1),
            blurRadius: 8,
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            l10n.translate('legend'),
            style: boldTextStyle(size: 12, color: c.text),
          ),
          8.height,
          _buildLegendItem(Icons.account_balance, MapMarkerIcons.coinHighlightColor, l10n.translate('highlighted_mint')),
          4.height,
          _buildLegendItem(Icons.radio_button_unchecked, MapMarkerIcons.settlementColor,
              l10n.translate('settlement_location')),
          4.height,
          _buildLegendItem(Icons.label, Colors.brown, l10n.translate('region_label')),
        ],
      ),
    );
  }

  Widget _buildLegendItem(IconData icon, Color color, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: color),
        6.width,
        Text(label, style: secondaryTextStyle(size: 10, color: context.numColors.textMuted)),
      ],
    );
  }
}

/// Tam ekran antik harita sayfası - yatay modda gösterim
class FullScreenAncientMapPage extends StatefulWidget {
  final String? coordinates;
  final String? mintName;
  final bool isPro;
  final AncientMapView? initialView;
  final MapArticleOpener? onOpenArticle;

  const FullScreenAncientMapPage({
    super.key,
    this.coordinates,
    this.mintName,
    this.isPro = false,
    this.initialView,
    this.onOpenArticle,
  });

  @override
  State<FullScreenAncientMapPage> createState() => _FullScreenAncientMapPageState();
}

class _FullScreenAncientMapPageState extends State<FullScreenAncientMapPage> {
  LatLng? _focusPoint;
  final AncientMapController _mapController = AncientMapController();

  @override
  void initState() {
    super.initState();
    // Yatay moda zorla; durum çubuğu gizlenir (harita tüm ekranı kullanır).
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);

    // Koordinatları parse et
    if (widget.coordinates != null) {
      try {
        final coords = widget.coordinates!.split(',');
        if (coords.length == 2) {
          final lat = double.parse(coords[0].trim());
          final lng = double.parse(coords[1].trim());
          _focusPoint = LatLng(lat, lng);
        }
      } catch (e) {
        // Parse hatası - varsayılan konum kullan
      }
    }
  }

  @override
  void dispose() {
    // Normal oryantasyona ve sistem çubuklarına geri dön
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    // Uygulamanın varsayılanına dön (main.dart: edgeToEdge). `manual`
    // gezinme çubuğunu siyah bırakıyordu (cihazda görüldü).
    SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.edgeToEdge,
      overlays: [SystemUiOverlay.top, SystemUiOverlay.bottom],
    );
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.numColors;
    final title = widget.mintName != null && widget.mintName!.trim().isNotEmpty
        ? CoinFormat.titleCase(widget.mintName!.trim())
        : l10n.translate('ancient_map');

    // Başlık çubuğu yok: yatayda ekranın ~%20'sini kaplıyordu (2026-09-26
    // cihaz testi). Geri + başlık + konum haritanın üstünde yüzer.
    return Scaffold(
      backgroundColor: const Color(0xFFF5E6D3), // Antik kağıt rengi
      body: Stack(
        children: [
          AncientMapWidget(
            controller: _mapController,
            focusPoint: _focusPoint,
            highlightMint: widget.mintName,
            isFullScreen: true,
            isPro: widget.isPro,
            initialView: widget.initialView,
            onOpenArticle: widget.onOpenArticle,
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _FloatingIconButton(
                    icon: Icons.arrow_back,
                    tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                  8.width,
                  Container(
                    constraints: const BoxConstraints(maxWidth: 260),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: c.card.withValues(alpha: 0.92),
                      borderRadius: BorderRadius.circular(20),
                      boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.12), blurRadius: 6)],
                    ),
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: boldTextStyle(size: 14, color: c.text),
                    ),
                  ),
                  if (_focusPoint != null) ...[
                    8.width,
                    _FloatingIconButton(
                      icon: Icons.my_location,
                      tooltip: l10n.translate('go_to_location'),
                      onPressed: () => _mapController.moveTo(_focusPoint!, 9.0),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Harita üstünde yüzen yuvarlak düğme (geri, konum).
class _FloatingIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  const _FloatingIconButton({required this.icon, required this.tooltip, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    final c = context.numColors;
    return Material(
      color: c.card.withValues(alpha: 0.92),
      shape: const CircleBorder(),
      elevation: 2,
      child: IconButton(
        icon: Icon(icon, color: c.text),
        tooltip: tooltip,
        onPressed: onPressed,
      ),
    );
  }
}
