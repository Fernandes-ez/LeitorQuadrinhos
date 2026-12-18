import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

/// Placeholder animado com pulso suave enquanto a capa é carregada.
class CoverSkeleton extends StatefulWidget {
  const CoverSkeleton({super.key, this.label});

  final String? label;

  @override
  State<CoverSkeleton> createState() => _CoverSkeletonState();
}

class _CoverSkeletonState extends State<CoverSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final color = Color.lerp(
          AppTheme.surfaceCard,
          AppTheme.surfaceElevated,
          _controller.value,
        );
        return ColoredBox(
          color: color ?? AppTheme.surfaceCard,
          child: child,
        );
      },
      child: widget.label != null && widget.label!.isNotEmpty
          ? Center(
              child: Text(
                widget.label!,
                style: Theme.of(context)
                    .textTheme
                    .titleSmall
                    ?.copyWith(color: AppTheme.textMuted),
              ),
            )
          : const SizedBox.expand(),
    );
  }
}
