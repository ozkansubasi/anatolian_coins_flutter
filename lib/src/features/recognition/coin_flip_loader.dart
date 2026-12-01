import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/num_colors.dart';

/// Tarama beklerken sikke kendi ekseninde döner: ön yüz → arka yüz → ön yüz (2026-12-01,
/// kullanıcı: yalnız ön yüz ve dönen halka gösteriliyordu). Gösterilen görseller sunucuya
/// gönderilen kırpımların kendisidir. Tek yüzlü taramada iki tarafta da ön yüz görünür.
/// "Hareketi azalt" açıksa dönmez; yüzler yerinde değişir.
class CoinFlipLoader extends StatefulWidget {
  final File front;
  final File? back;
  final double size;

  const CoinFlipLoader({super.key, required this.front, this.back, this.size = 132});

  /// Bir tam tur. Her yüz [hold] kadar bekler, yarım tur [turn] sürer (hold·2 + turn·2 = 1).
  static const Duration period = Duration(milliseconds: 2400);
  static const double hold = 0.3;
  static const double turn = 0.2;

  /// Döngünün [t] (0–1) anındaki Y ekseni açısı (radyan, 0–2π).
  static double angleAt(double t) {
    double ease(double x) => Curves.easeInOutCubic.transform(x.clamp(0.0, 1.0));
    if (t < hold) return 0;
    if (t < hold + turn) return math.pi * ease((t - hold) / turn);
    if (t < 2 * hold + turn) return math.pi;
    return math.pi + math.pi * ease((t - 2 * hold - turn) / turn);
  }

  @override
  State<CoinFlipLoader> createState() => _CoinFlipLoaderState();
}

class _CoinFlipLoaderState extends State<CoinFlipLoader> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: CoinFlipLoader.period)..repeat();

  ImageProvider _provider(File f, double dpr) =>
      ResizeImage(FileImage(f), width: (widget.size * dpr).round());

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // İlk dönüşte arka yüz geç çözülüp boş kare görünmesin.
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2;
    for (final f in [widget.front, if (widget.back != null) widget.back!]) {
      precacheImage(_provider(f, dpr), context, onError: (_, __) {});
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.numColors;
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2;
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final s = widget.size;

    Widget face(File f) => Container(
          width: s,
          height: s,
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(shape: BoxShape.circle, color: c.accent),
          child: ClipOval(
            child: Image(
              image: _provider(f, dpr),
              fit: BoxFit.cover,
              gaplessPlayback: true,
              errorBuilder: (_, __, ___) => ColoredBox(
                  color: c.surface, child: Icon(Icons.monetization_on, size: s * 0.42, color: c.hint)),
            ),
          ),
        );

    return ExcludeSemantics(
      child: SizedBox(
        width: s,
        height: s + 18,
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) {
            final back = widget.back ?? widget.front;
            if (still) {
              return Align(
                  alignment: Alignment.topCenter, child: face(_c.value < 0.5 ? widget.front : back));
            }
            final a = CoinFlipLoader.angleAt(_c.value);
            final showBack = math.cos(a) < 0;
            final edgeOn = math.cos(a).abs(); // 1 = yüz karşıda, 0 = sikke yan
            return Column(
              children: [
                Transform(
                  alignment: Alignment.center,
                  transform: Matrix4.identity()
                    ..setEntry(3, 2, 0.0015)
                    ..rotateY(a),
                  // Arka yüz ayna gibi ters görünmesin.
                  child: showBack
                      ? Transform(
                          alignment: Alignment.center,
                          transform: Matrix4.rotationY(math.pi),
                          child: face(back))
                      : face(widget.front),
                ),
                const SizedBox(height: 8),
                // Gölge: sikke yana döndükçe daralır.
                Container(
                  width: s * (0.35 + 0.4 * edgeOn),
                  height: 10,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(5),
                    color: Colors.black.withValues(alpha: 0.10 + 0.08 * edgeOn),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
