// "Sikkeyi Tanımla" düğmesi işlem sırasında etkisizdir ve "İşleniyor…" yazar. Etkisiz durumda zemin koyulaşıp
// koyu yazı okunmaz olmuştu (kullanıcı, 6 Ara 2026): etkisiz renkler de altın zemin + koyu yazı olmalı.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:anatolian_coins/src/features/recognition/prokit_image_preview_screen.dart';
import 'package:anatolian_coins/src/prokit_ui/numistr_colors.dart';

double _contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  const disabled = <WidgetState>{WidgetState.disabled};
  const enabled = <WidgetState>{};

  test('etkisiz (işleniyor) durumda zemin ve yazı, etkin durumdakiyle aynı', () {
    final style = identifyButtonStyle();
    expect(style.backgroundColor!.resolve(disabled), numPrimaryLight);
    expect(style.foregroundColor!.resolve(disabled), numTextPrimary);
    expect(style.backgroundColor!.resolve(disabled), style.backgroundColor!.resolve(enabled));
    expect(style.foregroundColor!.resolve(disabled), style.foregroundColor!.resolve(enabled));
  });

  test('yazı ile zemin arasındaki kontrast en az 4,5 : 1 (iki durumda da)', () {
    final style = identifyButtonStyle();
    for (final states in [enabled, disabled]) {
      final bg = style.backgroundColor!.resolve(states)!;
      final fg = style.foregroundColor!.resolve(states)!;
      expect(_contrast(fg, bg), greaterThanOrEqualTo(4.5), reason: 'durum: $states');
    }
    // düğmenin içindeki yazı ve dönen halka doğrudan bu rengi kullanır
    expect(_contrast(numTextPrimary, numPrimaryLight), greaterThanOrEqualTo(4.5));
  });
}
