import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as path;
import 'package:nb_utils/nb_utils.dart';
import '../../l10n/app_localizations.dart';
import '../../prokit_ui/numistr_colors.dart';
import 'capture_processing.dart';

Uint8List _prepareEntry(List<Object?> args) =>
    prepareScanImage(args[0] as Uint8List, args[1] as double, args[2] as PreviewViewport?);

/// "Sikkeyi Tanımla" düğmesinin biçemi.
///
/// Düğme işlem sırasında etkisizdir (`onPressed: null`) ve üstünde "İşleniyor…" yazar. Material etkisiz düğmenin
/// zeminini koyu ve saydam bir tona çevirir; yazı ve dönen halka koyu renk olduğu için koyu zeminde okunmuyordu
/// (kullanıcı, 6 Ara 2026). Etkisiz durumda da altın zemin + koyu yazı korunur (kontrast 4,9 : 1); düğmenin
/// meşgul olduğunu dönen halka gösterir.
@visibleForTesting
ButtonStyle identifyButtonStyle() => ElevatedButton.styleFrom(
      backgroundColor: numPrimaryLight,
      foregroundColor: numTextPrimary,
      disabledBackgroundColor: numPrimaryLight,
      disabledForegroundColor: numTextPrimary,
      padding: const EdgeInsets.symmetric(vertical: 16),
      shape: RoundedRectangleBorder(borderRadius: radius(12)),
      elevation: 4,
    );

/// ProKit-styled preview screen for captured/selected image(s)
/// Modern card-based layout with gradient accents
class ProkitImagePreviewScreen extends ConsumerStatefulWidget {
  final dynamic imageData;

  const ProkitImagePreviewScreen({
    super.key,
    required this.imageData,
  });

  @override
  ConsumerState<ProkitImagePreviewScreen> createState() => _ProkitImagePreviewScreenState();
}

class _ProkitImagePreviewScreenState extends ConsumerState<ProkitImagePreviewScreen> {
  late File? _obverseFile;
  late File? _reverseFile;
  double _obverseRotation = 0;
  double _reverseRotation = 0;
  bool _isProcessing = false;
  int _selectedTab = 0; // 0 = obverse, 1 = reverse
  // BUGFIX (Faz C): her build'de yeni PageController(initialPage:) yaratmak
  // PageView'i guncellemiyordu -> sekmeye basinca gorsel degismiyordu.
  // Kalici controller + animateToPage ile senkron.
  final PageController _pageController = PageController();

  // Yakınlaştırma (2026-11-01): ekranda görünen bölge sunucuya gider. Yüz başına ayrı durum.
  static const double _zoomedAbove = 1.02;
  final List<TransformationController> _zoom = [TransformationController(), TransformationController()];
  final List<Size> _viewSize = [Size.zero, Size.zero];
  final List<bool> _zoomed = [false, false];
  int _pointers = 0; // iki parmak değerken sayfa kaydırması yakınlaştırmayla yarışmasın

  // Faz B: istege bagli koleksiyoner nitelikleri
  String? _metal;
  final TextEditingController _weightCtrl = TextEditingController();
  final TextEditingController _diameterCtrl = TextEditingController();
  bool _showDetails = false;
  // Sıra ve adlar /v1/materials (katalog) ile hizalı — 2026-08-25
  static const List<String> _metals = ['bronze', 'silver', 'gold', 'electrum', 'copper', 'lead', 'iron'];

  void _goToTab(int index) {
    setState(() => _selectedTab = index);
    if (_pageController.hasClients) {
      _pageController.animateToPage(
        index,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeInOut,
      );
    }
  }

  @override
  void dispose() {
    _pageController.dispose();
    for (final c in _zoom) {
      c.dispose();
    }
    _weightCtrl.dispose();
    _diameterCtrl.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();

    if (widget.imageData is Map) {
      final map = widget.imageData as Map<String, dynamic>;
      _obverseFile = File(map['obverse'] as String);
      _reverseFile = File(map['reverse'] as String);
    } else {
      _obverseFile = File(widget.imageData as String);
      _reverseFile = null;
    }
  }

  /// Döndürme adımı: sikkeyi dik hizalamak için 90° kaba kalıyordu (kullanıcı, 2026-09-28).
  static const double _rotateStep = 15;

  /// Açı (-180, 180] aralığında tutulur; gösterge "-15°" gibi okunur.
  void _rotate(int tab, double delta) {
    double norm(double a) {
      final m = (a + delta) % 360;
      return m > 180 ? m - 360 : m;
    }

    setState(() {
      if (tab == 0) {
        _obverseRotation = norm(_obverseRotation);
      } else {
        _reverseRotation = norm(_reverseRotation);
      }
      if (_zoomed[tab]) {
        final m = _zoom[tab].value;
        final scale = m.getMaxScaleOnAxis();
        final t = translationAfterRotation(
          viewWidth: _viewSize[tab].width,
          viewHeight: _viewSize[tab].height,
          scale: scale,
          tx: m.storage[12],
          ty: m.storage[13],
          deltaDegrees: delta,
        );
        _zoom[tab].value = Matrix4.diagonal3Values(scale, scale, 1)
          ..setTranslationRaw(t.tx, t.ty, 0);
      }
    });
  }

  void _syncZoomState(int tab) {
    final zoomed = _zoom[tab].value.getMaxScaleOnAxis() > _zoomedAbove;
    if (zoomed != _zoomed[tab]) setState(() => _zoomed[tab] = zoomed);
  }

  /// Parmaklar kalkınca neredeyse tam ölçekteyse başa döner: görünüm yine tam kare gönderir.
  void _settleZoom(int tab) {
    if (_zoom[tab].value.getMaxScaleOnAxis() <= _zoomedAbove) {
      _zoom[tab].value = Matrix4.identity();
    }
    _syncZoomState(tab);
  }

  PreviewViewport? _viewportFor(int tab) {
    if (!_zoomed[tab]) return null;
    final m = _zoom[tab].value;
    final size = _viewSize[tab];
    return PreviewViewport(
      viewWidth: size.width,
      viewHeight: size.height,
      scale: m.getMaxScaleOnAxis(),
      tx: m.storage[12],
      ty: m.storage[13],
      // Yalnız ekrandaki tarama çerçevesi gider (bkz. _ScanFramePainter).
      window: scanWindowSide(size.width, size.height),
    );
  }

  Future<File?> _compressImage(
      File imageFile, double rotation, PreviewViewport? viewport, String suffix) async {
    try {
      final dir = await getTemporaryDirectory();
      final targetPath = path.join(
        dir.path,
        'compressed_${suffix}_${DateTime.now().millisecondsSinceEpoch}.jpg',
      );

      // FlutterImageCompress yalnız 90'ın katlarını döndürür; 15°'lik adımlar ve yakınlaştırma için
      // görüntü önce isolate'te hazırlanır (yön önizlemedeki Transform.rotate ile aynı).
      var source = imageFile.absolute.path;
      final turn = rotation % 360;
      final transformed = turn != 0 || viewport != null;
      if (transformed) {
        final prepared = await compute(
            _prepareEntry, <Object?>[await imageFile.readAsBytes(), turn, viewport]);
        source = path.join(dir.path, 'rotated_${suffix}_${DateTime.now().millisecondsSinceEpoch}.jpg');
        await File(source).writeAsBytes(prepared, flush: true);
      }

      final result = await FlutterImageCompress.compressAndGetFile(
        source,
        targetPath,
        quality: 85,
        // Döndürülmüş kare boşluk payıyla büyür; 800'e inerse sikke döndürülmemişe göre küçülür.
        minWidth: transformed ? 1200 : 800,
        minHeight: transformed ? 1200 : 800,
      );

      if (result == null) return null;

      return File(result.path);
    } catch (e) {
      debugPrint('Failed to compress image: $e');
      return null;
    }
  }

  Future<void> _uploadAndRecognize() async {
    // İki yüzün çerçevesi düğmeye basıldığı anda alınır. 2026-12-01 hata: arka yüzünki ön yüz
    // sıkıştırıldıktan SONRA okunuyordu; arada ekran "işleniyor" durumuna geçip görsel alanı
    // daraldığından arka yüz kullanıcının çerçevelediğinden yukarı kaymış gidiyordu.
    final obverseView = _viewportFor(0);
    final reverseView = _reverseFile != null ? _viewportFor(1) : null;
    setState(() {
      _isProcessing = true;
    });

    try {
      final compressedObverse = await _compressImage(_obverseFile!, _obverseRotation, obverseView, 'obverse');

      if (compressedObverse == null) {
        throw Exception('Failed to process obverse image');
      }

      final obverseSize = await compressedObverse.length();
      debugPrint('Compressed obverse size: ${obverseSize / 1024 / 1024} MB');

      if (obverseSize > 2 * 1024 * 1024) {
        throw Exception('Obverse image is too large (max 2MB)');
      }

      File? compressedReverse;
      if (_reverseFile != null) {
        compressedReverse = await _compressImage(_reverseFile!, _reverseRotation, reverseView, 'reverse');

        if (compressedReverse == null) {
          throw Exception('Failed to process reverse image');
        }

        final reverseSize = await compressedReverse.length();
        debugPrint('Compressed reverse size: ${reverseSize / 1024 / 1024} MB');

        if (reverseSize > 2 * 1024 * 1024) {
          throw Exception('Reverse image is too large (max 2MB)');
        }
      }

      if (mounted) {
        final extra = <String, dynamic>{
          'obverse': compressedObverse.path,
          if (_reverseFile != null) 'reverse': compressedReverse!.path,
          if (_metal != null) 'metal': _metal,
          if (_weightCtrl.text.trim().isNotEmpty) 'weight_g': _weightCtrl.text.trim(),
          if (_diameterCtrl.text.trim().isNotEmpty) 'diameter_mm': _diameterCtrl.text.trim(),
        };

        context.push('/recognition/results', extra: extra);
      }
    } catch (e) {
      if (mounted) {
        toast(AppLocalizations.of(context).translate('error_prefix', params: {'error': '$e'}),
            bgColor: numError);
      }
    } finally {
      if (mounted) {
        setState(() {
          _isProcessing = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final isDualImage = _reverseFile != null;

    return Scaffold(
      backgroundColor: numScaffoldDark,
      body: SafeArea(
        child: Column(
          children: [
            // Header
            _buildHeader(l10n),

            // Tab selector for dual images
            if (isDualImage) _buildTabSelector(l10n),

            // Image preview
            Expanded(
              child: isDualImage ? _buildDualImagePreview(l10n) : _buildSingleImagePreview(l10n),
            ),

            // Bottom controls
            _buildBottomControls(l10n),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(AppLocalizations l10n) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
      child: Row(
        children: [
          IconButton(
            onPressed: () => GoRouter.of(context).pop(),
            icon: const Icon(Icons.arrow_back_ios, color: white),
          ),
          Expanded(
            child: Text(
              l10n.translate('preview'),
              style: boldTextStyle(size: 18, color: white),
              textAlign: TextAlign.center,
            ),
          ),
          IconButton(
            onPressed: () => _showTipsDialog(l10n),
            icon: Icon(Icons.lightbulb_outline, color: Colors.amber[400]),
          ),
        ],
      ),
    );
  }

  Widget _buildTabSelector(AppLocalizations l10n) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      padding: const EdgeInsets.all(4),
      decoration: boxDecorationWithRoundedCorners(
        backgroundColor: numSurfaceDark,
        borderRadius: radius(12),
      ),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              onTap: () => _goToTab(0),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 12),
                decoration: boxDecorationWithRoundedCorners(
                  backgroundColor: _selectedTab == 0 ? numPrimary : Colors.transparent,
                  borderRadius: radius(8),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.looks_one,
                      size: 18,
                      color: _selectedTab == 0 ? white : Colors.grey[500],
                    ),
                    8.width,
                    Text(
                      l10n.translate('obverse'),
                      style: boldTextStyle(
                        size: 14,
                        color: _selectedTab == 0 ? white : Colors.grey[500],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Expanded(
            child: GestureDetector(
              onTap: () => _goToTab(1),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 12),
                decoration: boxDecorationWithRoundedCorners(
                  backgroundColor: _selectedTab == 1 ? numPrimary : Colors.transparent,
                  borderRadius: radius(8),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.looks_two,
                      size: 18,
                      color: _selectedTab == 1 ? white : Colors.grey[500],
                    ),
                    8.width,
                    Text(
                      l10n.translate('reverse'),
                      style: boldTextStyle(
                        size: 14,
                        color: _selectedTab == 1 ? white : Colors.grey[500],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDualImagePreview(AppLocalizations l10n) {
    final pageLocked = _pointers >= 2 || _zoomed[_selectedTab];
    return Listener(
      onPointerDown: (_) => setState(() => _pointers++),
      onPointerUp: (_) => setState(() => _pointers--),
      onPointerCancel: (_) => setState(() => _pointers--),
      child: PageView(
      controller: _pageController,
      physics: pageLocked ? const NeverScrollableScrollPhysics() : null,
      onPageChanged: (index) => setState(() => _selectedTab = index),
      children: [
        _buildImageCard(
          tab: 0,
          file: _obverseFile!,
          rotation: _obverseRotation,
          label: l10n.translate('obverse'),
          onRotateBy: (d) => _rotate(0, d),
          rotateText: l10n.translate('rotate'),
        ),
        _buildImageCard(
          tab: 1,
          file: _reverseFile!,
          rotation: _reverseRotation,
          label: l10n.translate('reverse'),
          onRotateBy: (d) => _rotate(1, d),
          rotateText: l10n.translate('rotate'),
        ),
      ],
      ),
    );
  }

  Widget _buildSingleImagePreview(AppLocalizations l10n) {
    return _buildImageCard(
      tab: 0,
      file: _obverseFile!,
      rotation: _obverseRotation,
      label: l10n.translate('obverse'),
      onRotateBy: (d) => _rotate(0, d),
      rotateText: l10n.translate('rotate'),
    );
  }

  Widget _buildImageCard({
    required int tab,
    required File file,
    required double rotation,
    required String label,
    required void Function(double delta) onRotateBy,
    required String rotateText,
  }) {
    return Container(
      margin: const EdgeInsets.all(16),
      child: LayoutBuilder(builder: (context, constraints) {
        // Detaylar bölümü/klavye açıkken alan daralır; döndürme çubuğu
        // sığmıyorsa gizlenir (24px RenderFlex overflow fix — 2026-08-25 cihaz testi)
        final bool showRotateBar = constraints.maxHeight >= 240;
        return Column(
        children: [
          // Image card
          Expanded(
            child: Container(
              decoration: boxDecorationWithRoundedCorners(
                backgroundColor: numCardDark,
                borderRadius: radius(20),
                boxShadow: [
                  BoxShadow(
                    color: black.withOpacity(0.3),
                    blurRadius: 20,
                    offset: const Offset(0, 10),
                  ),
                ],
              ),
              child: Stack(
                children: [
                  // Image
                  Positioned.fill(
                    child: ClipRRect(
                    borderRadius: radius(20),
                    child: file.existsSync()
                        ? LayoutBuilder(builder: (context, box) {
                            _viewSize[tab] = box.biggest;
                            return InteractiveViewer(
                              transformationController: _zoom[tab],
                              minScale: 1,
                              maxScale: 8,
                              // Tam ölçekte tek parmak sayfa değiştirir; yakınlaşınca sikke kaydırılır.
                              panEnabled: _zoomed[tab],
                              // Döndürülmüş görselin kutu dışına taşan kısmına da gidilebilsin.
                              boundaryMargin: EdgeInsets.all(box.biggest.longestSide),
                              onInteractionUpdate: (_) => _syncZoomState(tab),
                              onInteractionEnd: (_) => _settleZoom(tab),
                              child: Transform.rotate(
                                angle: rotation * math.pi / 180,
                                child: Image.file(
                                  file,
                                  width: double.infinity,
                                  height: double.infinity,
                                  fit: BoxFit.contain,
                                ),
                              ),
                            );
                          })
                        : Center(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(Icons.broken_image, size: 64, color: Colors.grey),
                                16.height,
                                Text(
                                  AppLocalizations.of(context).translate('image_not_found'),
                                  style: secondaryTextStyle(color: Colors.grey),
                                ),
                              ],
                            ),
                          ),
                    ),
                  ),

                  // Tarama çerçevesi: yakınlaşınca yalnız kare içi gönderilir, dışı karartılır.
                  if (_zoomed[tab] && file.existsSync())
                    Positioned.fill(
                      child: IgnorePointer(
                        child: ClipRRect(
                          borderRadius: radius(20),
                          child: const CustomPaint(painter: _ScanFramePainter()),
                        ),
                      ),
                    ),

                  // Label badge
                  Positioned(
                    top: 16,
                    left: 16,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: boxDecorationWithRoundedCorners(
                        backgroundColor: numPrimary.withOpacity(0.9),
                        borderRadius: radius(20),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.monetization_on, size: 16, color: white),
                          8.width,
                          Text(label, style: boldTextStyle(size: 12, color: white)),
                        ],
                      ),
                    ),
                  ),

                  if (file.existsSync())
                    Positioned(
                      left: 16,
                      right: 16,
                      bottom: 12,
                      child: IgnorePointer(
                        child: Center(
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                            decoration: boxDecorationWithRoundedCorners(
                              backgroundColor: black.withOpacity(0.6),
                              borderRadius: radius(12),
                            ),
                            child: Text(
                              AppLocalizations.of(context).translate(
                                  _zoomed[tab] ? 'preview_frame_hint' : 'preview_zoom_hint'),
                              textAlign: TextAlign.center,
                              style: primaryTextStyle(size: 12, color: white),
                            ),
                          ),
                        ),
                      ),
                    ),

                  // Rotation indicator
                  if (rotation != 0)
                    Positioned(
                      top: 16,
                      right: 16,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: boxDecorationWithRoundedCorners(
                          backgroundColor: black.withOpacity(0.6),
                          borderRadius: radius(12),
                        ),
                        child: Text(
                          '${rotation.toInt()}°',
                          style: boldTextStyle(size: 12, color: white),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),

          if (showRotateBar) ...[
          16.height,

          // Rotation controls
          Container(
            padding: const EdgeInsets.all(12),
            decoration: boxDecorationWithRoundedCorners(
              backgroundColor: numCardDark,
              borderRadius: radius(12),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  '$rotateText:',
                  style: secondaryTextStyle(size: 14, color: Colors.grey[400]),
                ),
                16.width,
                _buildRotateButton(
                  icon: Icons.rotate_left,
                  onTap: _isProcessing ? null : () => onRotateBy(-_rotateStep),
                ),
                12.width,
                _buildRotateButton(
                  icon: Icons.rotate_right,
                  onTap: _isProcessing ? null : () => onRotateBy(_rotateStep),
                ),
              ],
            ),
          ),
          ],
        ],
      );
      }),
    );
  }

  Widget _buildRotateButton({required IconData icon, VoidCallback? onTap}) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 48,
        height: 48,
        decoration: BoxDecoration(
          color: numSurfaceDark,
          shape: BoxShape.circle,
          border: Border.all(color: numPrimaryLight.withOpacity(0.5)),
        ),
        child: Icon(icon, color: numPrimaryLight, size: 24),
      ),
    );
  }

  Widget _buildBottomControls(AppLocalizations l10n) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: boxDecorationWithRoundedCorners(
        backgroundColor: numCardDark,
        borderRadius: radiusOnly(topLeft: 24, topRight: 24),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // İşlenirken ayrı ilerleme çubuğu YOK: panel uzayınca görsel alanı daralıyor,
          // yakınlaştırılmış görsel yukarı kayıyordu (2026-12-01). Düğme zaten "işleniyor" der.

          // Faz B: istege bagli detaylar (metal / agirlik / cap)
          _buildOptionalDetails(l10n),
          12.height,

          // Identify button
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: _isProcessing ? null : _uploadAndRecognize,
              style: identifyButtonStyle(),
              child: _isProcessing
                  ? Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: numTextPrimary,
                          ),
                        ),
                        12.width,
                        Text(
                          l10n.translate('processing'),
                          style: boldTextStyle(size: 16, color: numTextPrimary),
                        ),
                      ],
                    )
                  : Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.search, size: 22),
                        8.width,
                        Text(
                          l10n.translate('identify_coin'),
                          style: boldTextStyle(size: 16, color: numTextPrimary),
                        ),
                      ],
                    ),
            ),
          ),

          12.height,

          // Retake button
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: _isProcessing ? null : () => GoRouter.of(context).pop(),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.grey[400],
                side: BorderSide(color: Colors.grey[600]!),
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: radius(12)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.camera_alt, size: 20),
                  8.width,
                  Text(
                    l10n.translate('retake_photo'),
                    style: primaryTextStyle(size: 14, color: Colors.grey[400]),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOptionalDetails(AppLocalizations l10n) {
    return Container(
      decoration: boxDecorationWithRoundedCorners(
        backgroundColor: numSurfaceDark,
        borderRadius: radius(12),
      ),
      child: Column(
        children: [
          InkWell(
            onTap: () => setState(() => _showDetails = !_showDetails),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  const Icon(Icons.tune, size: 18, color: numPrimaryLight),
                  8.width,
                  Expanded(
                    child: Text(
                      l10n.translate('optional_details'),
                      style: boldTextStyle(size: 14, color: Colors.grey[300]),
                    ),
                  ),
                  Icon(
                    _showDetails ? Icons.expand_less : Icons.expand_more,
                    color: Colors.grey[400],
                  ),
                ],
              ),
            ),
          ),
          if (_showDetails)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Column(
                children: [
                  // Metal seçimi: radio (mobilde dropdown yavaşlatıyor — 2026-08-25 kullanıcı geri bildirimi)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      l10n.translate('attr_metal'),
                      style: secondaryTextStyle(size: 12, color: Colors.grey[400]),
                    ),
                  ),
                  4.height,
                  Wrap(
                    spacing: 2,
                    children: [
                      _buildMetalRadio(null, l10n.translate('attr_metal_none')),
                      ..._metals.map((m) => _buildMetalRadio(m, l10n.translate('metal_' + m))),
                    ],
                  ),
                  10.height,
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _weightCtrl,
                          enabled: !_isProcessing,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          style: primaryTextStyle(size: 14, color: white),
                          decoration: InputDecoration(
                            labelText: l10n.translate('attr_weight'),
                            hintText: '3.85',
                            hintStyle: secondaryTextStyle(size: 12, color: Colors.grey[600]),
                            labelStyle: secondaryTextStyle(size: 12, color: Colors.grey[400]),
                            isDense: true,
                            enabledBorder: OutlineInputBorder(
                              borderRadius: radius(8),
                              borderSide: BorderSide(color: Colors.grey[700]!),
                            ),
                            border: OutlineInputBorder(borderRadius: radius(8)),
                          ),
                        ),
                      ),
                      10.width,
                      Expanded(
                        child: TextField(
                          controller: _diameterCtrl,
                          enabled: !_isProcessing,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          style: primaryTextStyle(size: 14, color: white),
                          decoration: InputDecoration(
                            labelText: l10n.translate('attr_diameter'),
                            hintText: '18',
                            hintStyle: secondaryTextStyle(size: 12, color: Colors.grey[600]),
                            labelStyle: secondaryTextStyle(size: 12, color: Colors.grey[400]),
                            isDense: true,
                            enabledBorder: OutlineInputBorder(
                              borderRadius: radius(8),
                              borderSide: BorderSide(color: Colors.grey[700]!),
                            ),
                            border: OutlineInputBorder(borderRadius: radius(8)),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildMetalRadio(String? value, String label) {
    final bool selected = _metal == value;

    return InkWell(
      onTap: _isProcessing ? null : () => setState(() => _metal = value),
      borderRadius: radius(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
              size: 18,
              color: selected ? numPrimaryLight : Colors.grey[500],
            ),
            4.width,
            Text(
              label,
              style: primaryTextStyle(size: 14, color: selected ? white : Colors.grey[400]),
            ),
          ],
        ),
      ),
    );
  }

  void _showTipsDialog(AppLocalizations l10n) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: numCardDark,
        shape: RoundedRectangleBorder(borderRadius: radius(16)),
        title: Row(
          children: [
            Icon(Icons.lightbulb_outline, color: Colors.amber[400], size: 24),
            12.width,
            Text(
              l10n.translate('tips_title'),
              style: boldTextStyle(size: 18, color: white),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildTipItem(Icons.contrast, l10n.translate('tip_background')),
            12.height,
            _buildTipItem(Icons.wb_sunny_outlined, l10n.translate('tip_lighting')),
            12.height,
            _buildTipItem(Icons.center_focus_strong, l10n.translate('tip_centered')),
            12.height,
            _buildTipItem(Icons.blur_off, l10n.translate('tip_shadows')),
            // 2026-11-25 (FB gerçek seti): uzak çekim ve ekran fotoğrafı tanımayı en çok düşüren iki durum
            12.height,
            _buildTipItem(Icons.crop_free, l10n.translate('tip_fill_frame')),
            12.height,
            _buildTipItem(Icons.tv_off, l10n.translate('tip_no_screen')),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.translate('close'), style: primaryTextStyle(color: numPrimaryLight)),
          ),
        ],
      ),
    );
  }

  Widget _buildTipItem(IconData icon, String text) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: numPrimary.withOpacity(0.2),
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 18, color: numPrimaryLight),
        ),
        12.width,
        Expanded(
          child: Text(
            text,
            style: primaryTextStyle(size: 14, color: Colors.grey[300]),
          ),
        ),
      ],
    );
  }
}

/// Yakınlaştırılmış önizlemede taranacak bölgeyi gösterir: kutu ortasında kare
/// ([scanWindowSide]), dışı karartılmış; içinde sikkenin oturacağı kılavuz daire ve kamera
/// ekranındakiyle aynı köşe işaretleri. Kare, `prepareScanImage`'in gönderdiği bölgenin aynısıdır.
class _ScanFramePainter extends CustomPainter {
  const _ScanFramePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final side = scanWindowSide(size.width, size.height);
    final square = Rect.fromCenter(center: size.center(Offset.zero), width: side, height: side);

    final dim = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRect(square);
    canvas.drawPath(dim, Paint()..color = black.withValues(alpha: 0.55));

    canvas.drawRect(
        square,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = white.withValues(alpha: 0.5));

    canvas.drawCircle(
        square.center,
        side * scanCircleFraction / 2,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = numPrimaryLight.withValues(alpha: 0.9));

    final corner = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round
      ..color = numPrimaryLight;
    final l = math.min(28.0, side / 6);
    for (final c in [square.topLeft, square.topRight, square.bottomLeft, square.bottomRight]) {
      final dx = c.dx == square.left ? l : -l;
      final dy = c.dy == square.top ? l : -l;
      canvas.drawLine(c, c.translate(dx, 0), corner);
      canvas.drawLine(c, c.translate(0, dy), corner);
    }
  }

  @override
  bool shouldRepaint(covariant _ScanFramePainter oldDelegate) => false;
}
