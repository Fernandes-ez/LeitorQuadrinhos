import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

/// Logo oficial do Alexandria Comics.
class ClubEmblem extends StatelessWidget {
  const ClubEmblem({
    super.key,
    this.size = 48,
    this.accentColor,
  });

  final double size;
  final Color? accentColor;

  @override
  Widget build(BuildContext context) {
    final accent = accentColor ?? Theme.of(context).colorScheme.primary;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.24),
        border: Border.all(
          color: accent.withValues(alpha: 0.45),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: accent.withValues(alpha: 0.18),
            blurRadius: size * 0.35,
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(size * 0.22),
        child: Container(
          color: AppTheme.bgInk,
          child: Image.asset(
            'assets/icon/alexandria_logo.png',
            fit: BoxFit.cover,
          ),
        ),
      ),
    );
  }
}
