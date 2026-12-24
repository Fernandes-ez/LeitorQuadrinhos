import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import 'reader_controls.dart';

/// Quadro do tamanho de uma página, para quando a imagem ainda não está lá.
class _PageFrame extends StatelessWidget {
  const _PageFrame({required this.child, required this.alignment});

  final Widget child;
  final AlignmentGeometry alignment;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: alignment,
      child: AspectRatio(
        aspectRatio: 2 / 3,
        child: ColoredBox(
          color: AppTheme.surfaceElevated,
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Página que ainda está a caminho.
class PagePending extends StatelessWidget {
  const PagePending({
    super.key,
    this.page,
    this.label = 'Buscando esta página',
    this.progress,
    this.alignment = Alignment.center,
  });

  final int? page;
  final String label;

  /// Nulo enquanto não dá para saber quanto falta.
  final double? progress;
  final AlignmentGeometry alignment;

  @override
  Widget build(BuildContext context) {
    // Páginas que já estão no aparelho abrem antes de o quadro aparecer.
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 350),
      curve: const Interval(0.5, 1),
      builder: (context, opacity, child) =>
          Opacity(opacity: opacity, child: child),
      child: _PageFrame(
        alignment: alignment,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (page != null) ...[
              Text(
                '$page',
                style: Theme.of(context).textTheme.headlineLarge?.copyWith(
                      fontSize: 88,
                      height: 1,
                      color: const Color(0xFF8088A0),
                    ),
              ),
              const SizedBox(height: 14),
            ],
            Text(
              label,
              style: const TextStyle(fontSize: 15, color: AppTheme.textMuted),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: 160,
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 4,
                borderRadius: BorderRadius.circular(2),
                color: AppTheme.textPrimary,
                backgroundColor: AppTheme.borderHairline,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

bool isConnectionError(Object error) =>
    error is DioException &&
    switch (error.type) {
      DioExceptionType.connectionError ||
      DioExceptionType.connectionTimeout ||
      DioExceptionType.receiveTimeout ||
      DioExceptionType.sendTimeout =>
        true,
      _ => false,
    };

/// Página que não chegou, com o caminho de volta para o que já dá para ler.
class PageFailed extends StatelessWidget {
  const PageFailed({
    super.key,
    required this.page,
    required this.error,
    required this.readyRange,
    required this.onRetry,
    required this.onGoTo,
    this.alignment = Alignment.center,
  });

  final int page;
  final Object error;

  /// Páginas seguidas, logo antes desta, que continuam disponíveis.
  final (int, int)? readyRange;
  final VoidCallback onRetry;
  final ValueChanged<int> onGoTo;
  final AlignmentGeometry alignment;

  @override
  Widget build(BuildContext context) {
    final offline = isConnectionError(error);
    final range = readyRange;
    final available = switch (range) {
      null => '',
      (final a, final b) when a == b => ' A página $b continua disponível.',
      (final a, final b) => ' As páginas $a a $b continuam disponíveis.',
    };
    return _PageFrame(
      alignment: alignment,
      child: SizedBox(
        width: 326,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: Icon(
                offline ? Icons.wifi_off_rounded : Icons.broken_image_outlined,
                size: 40,
                color: AppTheme.textMuted,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'A página $page não chegou',
              style: Theme.of(context)
                  .textTheme
                  .headlineMedium
                  ?.copyWith(height: 1.2),
            ),
            const SizedBox(height: 12),
            Text(
              '${offline ? 'Parece que você está sem internet.' : 'O arquivo não respondeu como esperado.'}'
              '$available O seu lugar está salvo.',
              style: const TextStyle(
                fontSize: 16,
                height: 1.45,
                color: AppTheme.textMuted,
              ),
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: onRetry,
              style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Tentar de novo'),
            ),
            if (range != null) ...[
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: () => onGoTo(range.$2),
                style: readerSecondaryButton,
                child: Text('Voltar à página ${range.$2}'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Barra que mostra quais páginas já chegaram, logo depois de abrir.
class OpeningProgress extends StatelessWidget {
  const OpeningProgress({
    super.key,
    required this.current,
    required this.ready,
  });

  final int current;
  final List<bool> ready;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: AppTheme.bgInk,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: 6,
                child: CustomPaint(painter: _SegmentsPainter(current, ready)),
              ),
              const SizedBox(height: 14),
              const Flexible(
                child: Text(
                  'Pode começar. As próximas páginas chegam enquanto você lê.',
                  overflow: TextOverflow.fade,
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SegmentsPainter extends CustomPainter {
  _SegmentsPainter(this.current, this.ready);

  final int current;
  final List<bool> ready;

  @override
  void paint(Canvas canvas, Size size) {
    final step = size.width / ready.length;
    final gap = step > 8 ? 4.0 : 0.0;
    for (var i = 0; i < ready.length; i++) {
      final paint = Paint()
        ..color = i == current - 1
            ? AppTheme.textPrimary
            : ready[i]
                ? const Color(0xFF7A839B)
                : AppTheme.borderHairline;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(i * step, 0, step - gap, size.height),
          Radius.circular(gap > 0 ? 3 : 0),
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_SegmentsPainter old) => true;
}
