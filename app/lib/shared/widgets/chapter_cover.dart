import 'package:flutter/material.dart';

import '../services/cover_loader.dart';
import 'cover_image.dart';

/// Capa de um capítulo: a primeira página do arquivo.
class ChapterCover extends StatelessWidget {
  const ChapterCover({
    super.key,
    required this.driveFileId,
    required this.numero,
  });

  final String driveFileId;
  final Object? numero;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return CoverImage(
      source: CoverSource.chapter,
      fileId: driveFileId,
      skeletonLabel: '${numero ?? ''}',
      fallback: Container(
        color: theme.colorScheme.surfaceContainerHighest,
        alignment: Alignment.center,
        child: Text(
          '${numero ?? '?'}',
          style: theme.textTheme.titleSmall
              ?.copyWith(fontWeight: FontWeight.bold),
        ),
      ),
    );
  }
}
