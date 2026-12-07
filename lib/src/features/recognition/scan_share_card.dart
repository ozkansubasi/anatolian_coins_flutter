import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/num_colors.dart';
import '../../core/num_text.dart';
import '../../core/share_origin.dart';
import '../../l10n/app_localizations.dart';
import '../../prokit_ui/numistr_colors.dart';
import 'scan_share.dart';

/// Paylaşılan görselin genişliği (piksel). Kart ekranda kaç birim genişlikte çizilirse çizilsin çıktı budur.
const scanShareImageWidth = 1080;

/// Paylaşım kartlarının geçici klasördeki dosya adı öneki.
const scanShareFilePrefix = 'anatolian-coins-scan-';

/// Kartta gösterilen fotoğraf: önizleme ile görsele çevirme aynı çözülmüş görseli kullanır (bir kez çözülür).
ImageProvider scanSharePhoto(File file) => ResizeImage(FileImage(file), width: 720);

/// Tarama sonucunun paylaşım kartı (M55): kullanıcının fotoğrafı + sonuç + uygulamanın adı.
///
/// Kart dışarı giden bir görseldir: telefonun teması (açık / koyu) ve yazı boyutu ne olursa olsun aynı çıkar.
/// İçerik [ScanShareContent]'ten gelir; kart kendisi hüküm üretmez.
class ScanShareCard extends StatelessWidget {
  final ScanShareContent content;
  final File obverse;
  final File? reverse;
  final AppLocalizations l10n;
  const ScanShareCard({super.key, required this.content, required this.obverse, this.reverse, required this.l10n});

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: Theme.of(context).copyWith(extensions: const <ThemeExtension<dynamic>>[NumColors.light]),
      child: MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.noScaling),
        child: Builder(builder: _card),
      ),
    );
  }

  Widget _card(BuildContext context) {
    final c = context.numColors;
    final t = context.numText;
    final faceSize = reverse == null ? 168.0 : 132.0;

    Widget face(File f) => Container(
          width: faceSize,
          height: faceSize,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: c.surface,
            border: Border.all(color: numPrimaryLight, width: 3),
          ),
          child: ClipOval(
            child: Image(
              image: scanSharePhoto(f),
              fit: BoxFit.cover,
              gaplessPlayback: true,
              errorBuilder: (_, __, ___) => Icon(Icons.monetization_on, color: c.hint, size: faceSize * 0.4),
            ),
          ),
        );

    final numbered = content.lines.length > 1;
    Widget line(int i) {
      final item = content.lines[i];
      final text = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(item.title,
              style: numbered ? t.value : t.section, maxLines: 3, overflow: TextOverflow.ellipsis),
          if (item.detail.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(item.detail, style: t.caption, maxLines: 2, overflow: TextOverflow.ellipsis),
          ],
        ],
      );
      return Padding(
        padding: const EdgeInsets.only(top: 10),
        child: numbered
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 20, child: Text('${i + 1}.', style: t.value.copyWith(color: c.accent))),
                  Expanded(child: text),
                ],
              )
            : text,
      );
    }

    final similarity = content.similarity;
    return Container(
      color: numScaffoldLight,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Üst bant: uygulamanın üst çubuğundaki marka (logo + ad)
          Container(
            color: numPrimary,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(0.8),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(7.8)),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(7),
                    child: Image.asset('assets/icon/app_icon.png',
                        height: 28,
                        width: 28,
                        fit: BoxFit.contain,
                        errorBuilder: (_, __, ___) => const SizedBox(height: 28, width: 28)),
                  ),
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    l10n.translate('app_name'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.cinzel(
                        fontSize: 16, fontWeight: FontWeight.w700, letterSpacing: 0.4, color: Colors.white),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                face(obverse),
                if (reverse != null) ...[const SizedBox(width: 16), face(reverse!)],
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: c.card,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: c.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(content.heading, style: t.tag),
                  for (var i = 0; i < content.lines.length; i++) line(i),
                  if (content.verified) ...[
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Icon(Icons.verified, color: c.accent, size: 18),
                        const SizedBox(width: 6),
                        Text(l10n.translate('match_verified'), style: t.value.copyWith(color: c.accent)),
                      ],
                    ),
                  ],
                  if (similarity != null) ...[
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Text(l10n.translate('similarity'), style: t.label),
                        const Spacer(),
                        Text(
                            l10n.translate('percent_value', params: {'value': '${(similarity * 100).round()}'}),
                            style: t.section.copyWith(color: c.accent)),
                      ],
                    ),
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: Container(
                        height: 6,
                        color: c.divider,
                        alignment: Alignment.centerLeft,
                        child: FractionallySizedBox(
                          widthFactor: similarity.clamp(0.0, 1.0).toDouble(),
                          heightFactor: 1,
                          child: ColoredBox(color: c.accent),
                        ),
                      ),
                    ),
                  ],
                  if (content.facts.isNotEmpty) ...[
                    if (content.lines.isNotEmpty)
                      Container(height: 1, color: c.divider, margin: const EdgeInsets.only(top: 12)),
                    for (final fact in content.facts)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(fact.title, style: t.label),
                            const SizedBox(height: 2),
                            Text(fact.detail, style: t.value, maxLines: 2, overflow: TextOverflow.ellipsis),
                          ],
                        ),
                      ),
                  ],
                  if (content.caution != null) ...[
                    const SizedBox(height: 12),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.info_outline, color: c.textMuted, size: 16),
                        const SizedBox(width: 6),
                        Expanded(child: Text(content.caution!, style: t.caption)),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
            child: Row(
              children: [
                Expanded(child: Text(l10n.translate('scan_share_card_footer'), style: t.caption)),
                const SizedBox(width: 12),
                Text('numistr.org', style: t.value.copyWith(color: c.accent)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// [key] ile işaretli `RepaintBoundary`'yi PNG'ye çevirir; çıktı [scanShareImageWidth] piksel genişliğindedir.
Future<Uint8List> captureScanShareCard(GlobalKey key) async {
  final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await boundary.toImage(pixelRatio: scanShareImageWidth / boundary.size.width);
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List();
  } finally {
    image.dispose();
  }
}

/// Kartı geçici klasöre yazar. Önceki paylaşım kartları silinir (klasörde birikmesin); kullanıcının
/// fotoğraflarına dokunulmaz.
Future<File> writeScanShareFile(Uint8List png, {Directory? directory, DateTime? now}) async {
  final dir = directory ?? await getTemporaryDirectory();
  await for (final entry in dir.list()) {
    final name = entry.uri.pathSegments.last;
    if (entry is File && name.startsWith(scanShareFilePrefix) && name.endsWith('.png')) {
      try {
        await entry.delete();
      } catch (_) {
        // Silinemeyen eski kart paylaşımı engellemez.
      }
    }
  }
  final stamp = (now ?? DateTime.now()).millisecondsSinceEpoch;
  final file = File('${dir.path}/$scanShareFilePrefix$stamp.png');
  await file.writeAsBytes(png, flush: true);
  return file;
}

/// Paylaşım penceresi: kartın önizlemesi + "Paylaş". Kullanıcı ne gönderdiğini görür.
Future<void> showScanShareSheet(BuildContext context,
    {required ScanShareContent content, required File obverse, File? reverse}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => ScanShareSheet(content: content, obverse: obverse, reverse: reverse),
  );
}

/// Kartı görsele çevirip sistemin paylaşım penceresine verir. Sınamada değiştirilebilsin diye parametre.
typedef ScanShareSender = Future<ShareResult> Function(File image, String text, String subject, Rect? origin);

Future<ShareResult> _sendWithSystemSheet(File image, String text, String subject, Rect? origin) =>
    Share.shareXFiles([XFile(image.path, mimeType: 'image/png')],
        text: text, subject: subject, sharePositionOrigin: origin);

class ScanShareSheet extends StatefulWidget {
  final ScanShareContent content;
  final File obverse;
  final File? reverse;
  final ScanShareSender send;
  const ScanShareSheet(
      {super.key, required this.content, required this.obverse, this.reverse, this.send = _sendWithSystemSheet});

  @override
  State<ScanShareSheet> createState() => _ScanShareSheetState();
}

class _ScanShareSheetState extends State<ScanShareSheet> {
  final _cardKey = GlobalKey();
  final _buttonKey = GlobalKey();
  bool _photosReady = false;
  bool _precacheStarted = false;
  bool _busy = false;
  bool _failed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_precacheStarted) return;
    _precacheStarted = true;
    // Fotoğraflar çözülmeden "Paylaş"a basılırsa kart boş dairelerle çıkardı.
    Future.wait([
      precacheImage(scanSharePhoto(widget.obverse), context, onError: (_, __) {}),
      if (widget.reverse != null) precacheImage(scanSharePhoto(widget.reverse!), context, onError: (_, __) {}),
    ]).whenComplete(() {
      if (mounted) setState(() => _photosReady = true);
    });
  }

  Future<void> _share() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    final l10n = AppLocalizations.of(context);
    final navigator = Navigator.of(context);
    try {
      final bytes = await captureScanShareCard(_cardKey);
      final file = await writeScanShareFile(bytes);
      final anchor = _buttonKey.currentContext;
      final origin = anchor != null && anchor.mounted ? shareOriginOf(anchor) : null;
      final result = await widget.send(file, scanShareText(widget.content, l10n), widget.content.subject, origin);
      // Kullanıcı paylaşım penceresini kapattıysa önizleme açık kalır (yeniden deneyebilir).
      if (result.status != ShareResultStatus.dismissed && mounted) navigator.pop();
    } catch (e) {
      // Hata bu pencerenin içinde gösterilir: alttaki ekranın bildirimi pencerenin arkasında kalırdı.
      debugPrint('scan share failed: $e');
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final c = context.numColors;
    final t = context.numText;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: Text(l10n.translate('scan_share_title'), style: t.title),
            ),
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Container(
                decoration: BoxDecoration(border: Border.all(color: c.border)),
                child: RepaintBoundary(
                  key: _cardKey,
                  child: ScanShareCard(
                      content: widget.content, obverse: widget.obverse, reverse: widget.reverse, l10n: l10n),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(l10n.translate('scan_share_hint'), style: t.caption, textAlign: TextAlign.center),
            if (_failed) ...[
              const SizedBox(height: 8),
              Text(l10n.translate('scan_share_failed'),
                  style: t.caption.copyWith(color: numError), textAlign: TextAlign.center),
            ],
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                key: _buttonKey,
                onPressed: _photosReady && !_busy ? _share : null,
                icon: _busy
                    ? const SizedBox(
                        width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.share_rounded),
                label: Text(l10n.translate('share')),
                style: FilledButton.styleFrom(
                  backgroundColor: numPrimary,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: numPrimary.withValues(alpha: 0.6),
                  disabledForegroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
