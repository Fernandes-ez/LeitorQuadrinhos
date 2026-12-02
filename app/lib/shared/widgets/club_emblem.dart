import 'package:flutter/material.dart';

/// Emblema vetorial exclusivo do Clube de Quadrinhos (quadro inclinado + páginas).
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
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _ClubEmblemPainter(accent: accent),
      ),
    );
  }
}

class _ClubEmblemPainter extends CustomPainter {
  const _ClubEmblemPainter({required this.accent});
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // Moldura de fundo estilo página de HQ
    final bgRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.08, h * 0.08, w * 0.84, h * 0.84),
      Radius.circular(w * 0.22),
    );
    canvas.drawRRect(
      bgRect,
      Paint()..color = const Color(0xFF181B24),
    );
    canvas.drawRRect(
      bgRect,
      Paint()
        ..color = accent.withValues(alpha: 0.6)
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.045,
    );

    // Quadro interno diagonal (efeito painel de HQ)
    final panelPath = Path()
      ..moveTo(w * 0.24, h * 0.28)
      ..lineTo(w * 0.76, h * 0.22)
      ..lineTo(w * 0.72, h * 0.72)
      ..lineTo(w * 0.24, h * 0.76)
      ..close();
    canvas.drawPath(panelPath, Paint()..color = accent);

    // Linhas brancas de página aberta dentro do painel
    final linePaint = Paint()
      ..color = Colors.white
      ..strokeWidth = w * 0.055
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    canvas.drawLine(
      Offset(w * 0.49, h * 0.30),
      Offset(w * 0.48, h * 0.67),
      linePaint,
    );
    canvas.drawLine(
      Offset(w * 0.33, h * 0.42),
      Offset(w * 0.42, h * 0.41),
      linePaint,
    );
    canvas.drawLine(
      Offset(w * 0.56, h * 0.40),
      Offset(w * 0.65, h * 0.39),
      linePaint,
    );
    canvas.drawLine(
      Offset(w * 0.33, h * 0.55),
      Offset(w * 0.42, h * 0.54),
      linePaint,
    );
  }

  @override
  bool shouldRepaint(covariant _ClubEmblemPainter oldDelegate) =>
      oldDelegate.accent != accent;
}
