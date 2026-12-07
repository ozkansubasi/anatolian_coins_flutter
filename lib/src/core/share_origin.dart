import 'package:flutter/widgets.dart';
import 'package:share_plus/share_plus.dart';

/// Sistem paylaşım penceresinin bağlanacağı dikdörtgen.
///
/// Yeni iOS sürümlerinde iPhone'da da, iPad'de ve Mac'te (uygulama oralarda
/// iPhone boyutunda bir pencerede çalışır) sistem paylaşım penceresi bağlanacağı
/// yeri ister. Yer verilmezse ya da ekranın dışına taşarsa `share_plus` 10.1.4
/// hata döndürür ve hiçbir şey açılmaz: 7 Ara 2026'da iOS 27.0 simülatöründe
/// (iPhone ve iPad) ve Mac'teki TestFlight derlemesinde ölçüldü; `share_plus`
/// sürüm notlarına göre iPhone'da iOS 26'dan beri böyle. Android'de bu değer
/// kullanılmaz.
///
/// [anchor] paylaş düğmesinin kendi bağlamıdır. Dönen dikdörtgen her zaman
/// doludur ve ekranın içindedir: düğmenin görünen bölümü, o okunamıyorsa
/// ekranın ortasında bir noktalık alan.
Rect shareOriginOf(BuildContext anchor) {
  final size = MediaQuery.maybeSizeOf(anchor);
  final screen = size == null || size.isEmpty ? null : Offset.zero & size;

  final box = anchor.findRenderObject();
  if (box is RenderBox && box.attached && box.hasSize) {
    final button = box.localToGlobal(Offset.zero) & box.size;
    final visible = screen == null ? button : button.intersect(screen);
    if (visible.width > 0 && visible.height > 0) return visible;
  }

  if (screen == null) return const Rect.fromLTWH(0, 0, 1, 1);
  return Rect.fromCenter(center: screen.center, width: 1, height: 1);
}

/// [text] metnini sistem paylaşım penceresiyle paylaşır.
///
/// [anchor] paylaş düğmesinin kendi bağlamı olmalıdır (bkz. [shareOriginOf]).
Future<ShareResult> shareText(BuildContext anchor, String text, {String? subject}) =>
    Share.share(text, subject: subject, sharePositionOrigin: shareOriginOf(anchor));
