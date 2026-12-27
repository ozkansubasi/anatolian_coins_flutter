import 'package:flutter/material.dart';

import '../../../core/num_colors.dart';
import '../../../l10n/app_localizations.dart';
import '../../../prokit_ui/numistr_colors.dart';

/// Ana sayfadaki "Antik Harita" girişi (NT-261227-02271074): tam genişlik, bölgeler kartıyla aynı dil.
class AncientMapCard extends StatelessWidget {
  final VoidCallback onTap;

  const AncientMapCard({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = context.numColors;
    final isDark = theme.brightness == Brightness.dark;
    final radius = BorderRadius.circular(14);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Semantics(
        button: true,
        child: Material(
          color: isDark ? theme.colorScheme.surfaceContainerLow : const Color(0xFFFDF8EE),
          borderRadius: radius,
          child: InkWell(
            onTap: onTap,
            borderRadius: radius,
            child: Container(
              decoration: BoxDecoration(
                borderRadius: radius,
                border: Border.all(color: numPrimary.withAlpha(70)),
              ),
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: numPrimary.withAlpha(isDark ? 45 : 40),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.map_outlined, color: numPrimary, size: 25),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.translate('ancient_map'),
                          style: theme.textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w600, color: c.text),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          l10n.translate('ancient_map_home_desc'),
                          style: theme.textTheme.bodySmall?.copyWith(color: c.textMuted),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right, size: 20, color: numPrimary.withAlpha(160)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
