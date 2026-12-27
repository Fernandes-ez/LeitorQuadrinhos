import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../features/reader/presentation/edge_pull_layer.dart'
    show editionLabel;
import '../../features/reader/presentation/reader_page.dart';
import 'catalog_widgets.dart';

/// Saga ou edição citada em um post ou mensagem. Com página, abre a leitura
/// nela; sem página, abre a saga.
class WorkCard extends StatelessWidget {
  const WorkCard({
    super.key,
    required this.saga,
    this.capitulo,
    this.pagina,
    this.color = AppTheme.surfaceCard,
    this.compact = false,
  });

  final Map<String, dynamic> saga;
  final Map<String, dynamic>? capitulo;
  final int? pagina;
  final Color color;

  /// Ocupa só a largura do texto, como em uma mensagem.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final cap = capitulo;
    final detalhe = cap == null
        ? (saga['autor'] as String?) ?? ''
        : [editionLabel(cap), if (pagina != null) 'página $pagina'].join(', ');
    final texto = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          (saga['titulo'] as String?) ?? 'Saga',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 15,
            height: 1.3,
            fontWeight: FontWeight.w700,
          ),
        ),
        if (detalhe.isNotEmpty)
          Text(
            detalhe,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 14, color: AppTheme.textMuted),
          ),
      ],
    );
    return Material(
      color: color,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => cap != null && pagina != null
            ? Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => ReaderPage(
                    capitulo: {...cap, 'sagas': saga},
                    initialPage: pagina,
                  ),
                ),
              )
            : openSaga(context, saga),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
            children: [
              SagaCover(
                saga: saga,
                width: compact ? 40 : 48,
                radius: 7,
                chapterFileId: cap?['drive_file_id'] as String?,
              ),
              const SizedBox(width: 14),
              if (compact)
                Flexible(child: texto)
              else ...[
                Expanded(child: texto),
                const Icon(
                  Icons.chevron_right_rounded,
                  color: AppTheme.textMuted,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
