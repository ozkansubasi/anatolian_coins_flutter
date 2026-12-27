import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/analytics/app_analytics.dart';
import 'ancient_map_widget.dart';

/// Antik haritayı Anadolu geneliyle açar (ana sayfa girişi). Kök navigatörde, alt çubuğun üstünde;
/// GoRouter'dan geçmediği için ekran adı elle bildirilir.
///
/// Haritadan bir yazı açılınca harita kapanır (yatay ve kök navigatörde olduğu için yazı altında
/// kalırdı); yazıdan geri dönülünce harita [view] ile, kaldığı yerde yeniden açılır. Kullanıcı yazıdan
/// geri tuşu yerine başka bir ekrana giderse harita açılmaz (go_router `push`u yalnız geri dönüşte tamamlar).
void openAncientMap(BuildContext context, {required bool isPro, AncientMapView? view}) {
  AppAnalytics.instance.screenView('/ancient-map');
  Navigator.of(context, rootNavigator: true).push(
    MaterialPageRoute<void>(
      builder: (mapContext) => FullScreenAncientMapPage(
        isPro: isPro,
        initialView: view,
        onOpenArticle: (articleId, current) async {
          Navigator.of(mapContext).pop();
          await context.push('/article/$articleId');
          if (context.mounted) openAncientMap(context, isPro: isPro, view: current);
        },
      ),
    ),
  );
}
