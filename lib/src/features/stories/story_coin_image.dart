import 'package:flutter/material.dart';

import '../../models/story.dart';
import '../../widgets/fallback_image.dart';

/// Hikâyenin sikkesi: katalog fotoğrafları beyaz zeminli olduğu için beyaz daire içinde, kırpılmadan.
class StoryCoinImage extends StatelessWidget {
  final StoryImage image;
  final double size;

  const StoryCoinImage({super.key, required this.image, required this.size});

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: ClipOval(
          child: Container(
            width: size,
            height: size,
            color: Colors.white,
            child: FallbackImage(
              url: image.url,
              placeholder: const SizedBox.shrink(),
              errorWidget: Icon(Icons.toll_outlined, size: size * 0.4, color: Colors.black26),
            ),
          ),
        ),
      );
}
