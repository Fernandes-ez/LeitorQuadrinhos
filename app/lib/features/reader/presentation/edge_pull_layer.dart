import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/widgets/chapter_cover.dart';

/// Texto como "Edição 2", ou "Edição 2, O guardião" quando há título próprio.
String editionLabel(Map<String, dynamic> capitulo, {bool withTitle = false}) {
  final numero = capitulo['numero'];
  final titulo = editionTitle(capitulo);
  if (numero == null) return titulo ?? 'Edição';
  final edition = 'Edição $numero';
  return withTitle && titulo != null ? '$edition, $titulo' : edition;
}

/// O título da edição, ou nulo quando ele só repete o número.
String? editionTitle(Map<String, dynamic> capitulo) {
  final titulo = (capitulo['titulo'] as String?)?.trim() ?? '';
  if (titulo.isEmpty) return null;
  final onlyNumber = RegExp(
    r'^(cap[ií]tulo|cap\.?|edi[cç][aã]o|ed\.?|n[º°.])?\s*#?\s*0*'
    '${RegExp.escape('${capitulo['numero']}')}'
    r'$',
    caseSensitive: false,
  );
  return onlyNumber.hasMatch(titulo) ? null : titulo;
}

/// Afasta a página e revela a edição vizinha enquanto a pessoa puxa além da
/// primeira ou da última página.
class EdgePullLayer extends StatelessWidget {
  const EdgePullLayer({
    super.key,
    required this.pull,
    required this.threshold,
    required this.axis,
    required this.reverse,
    required this.next,
    required this.previous,
    required this.child,
  });

  /// Positivo ao puxar para a próxima, negativo para a anterior.
  final ValueListenable<double> pull;
  final double threshold;
  final Axis axis;

  /// Em mangá, a próxima página fica à esquerda.
  final bool reverse;
  final Map<String, dynamic>? next;
  final Map<String, dynamic>? previous;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: pull,
      child: ColoredBox(color: AppTheme.bgInk, child: child),
      builder: (context, value, child) {
        final horizontal = axis == Axis.horizontal;
        final forward = value > 0;
        const extent = 140.0;
        // No ponto de soltar, a edição vizinha já aparece inteira.
        final distance = value.abs();
        final shift = distance / threshold * extent;
        final atEnd = forward != reverse;
        final target = (atEnd ? -1 : 1) * shift.clamp(0.0, extent);
        return Stack(
          fit: StackFit.expand,
          children: [
            if (distance > 0)
              Align(
                alignment: horizontal
                    ? (atEnd ? Alignment.centerRight : Alignment.centerLeft)
                    : (atEnd ? Alignment.bottomCenter : Alignment.topCenter),
                child: _NeighborPanel(
                  capitulo: forward ? next : previous,
                  forward: forward,
                  progress: (distance / threshold).clamp(0.0, 1.0),
                  axis: axis,
                  extent: extent,
                ),
              ),
            TweenAnimationBuilder<double>(
              tween: Tween(end: target.toDouble()),
              // Durante o arraste a página segue o dedo; ao soltar, volta.
              duration: distance > 0
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              child: child,
              builder: (context, offset, child) => Transform.translate(
                offset: horizontal ? Offset(offset, 0) : Offset(0, offset),
                child: child,
              ),
            ),
          ],
        );
      },
    );
  }
}

class _NeighborPanel extends StatelessWidget {
  const _NeighborPanel({
    required this.capitulo,
    required this.forward,
    required this.progress,
    required this.axis,
    required this.extent,
  });

  final Map<String, dynamic>? capitulo;
  final bool forward;
  final double progress;
  final Axis axis;
  final double extent;

  @override
  Widget build(BuildContext context) {
    final capitulo = this.capitulo;
    final armed = progress >= 1;
    final horizontal = axis == Axis.horizontal;
    final accent = Theme.of(context).colorScheme.primary;
    final fileId = capitulo?['drive_file_id'] as String?;

    final cover = capitulo == null || fileId == null || fileId.isEmpty
        ? null
        : ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox(
              width: horizontal ? 108 : 72,
              height: horizontal ? 162 : 108,
              child: ChapterCover(
                driveFileId: fileId,
                numero: capitulo['numero'],
              ),
            ),
          );
    final hint = capitulo == null
        ? (forward ? 'Não há próxima edição' : 'Não há edição anterior')
        : armed
            ? 'Solte para abrir'
            : 'Puxe mais';
    final info = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          capitulo == null
              ? (forward ? 'Última edição' : 'Primeira edição')
              : editionLabel(capitulo),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.titleLarge?.copyWith(height: 1.2),
        ),
        const SizedBox(height: 8),
        Text(
          hint,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
        if (capitulo != null) ...[
          const SizedBox(height: 10),
          LinearProgressIndicator(
            value: progress,
            minHeight: 6,
            borderRadius: BorderRadius.circular(3),
            color: accent,
            backgroundColor: AppTheme.borderHairline,
          ),
        ],
      ],
    );

    return ColoredBox(
      color: AppTheme.surfaceCard,
      child: SizedBox(
        width: horizontal ? extent : double.infinity,
        height: horizontal ? double.infinity : extent,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: horizontal
              ? Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 12,
                  children: [
                    if (cover != null) Flexible(child: cover),
                    info,
                  ],
                )
              : Row(
                  spacing: 16,
                  children: [
                    ?cover,
                    Expanded(child: info),
                  ],
                ),
        ),
      ),
    );
  }
}
