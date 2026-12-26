import 'package:flutter/material.dart';

import '../services/cover_loader.dart';
import 'cover_image.dart';

/// Imagem privada do acervo no Google Drive (`capa`, `icone` ou `logo`).
class DriveImage extends StatelessWidget {
  const DriveImage({
    super.key,
    required this.fileId,
    this.fit = BoxFit.cover,
    this.placeholderIcon = Icons.menu_book_rounded,
  });

  final String? fileId;
  final BoxFit fit;
  final IconData placeholderIcon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final placeholder = Container(
      color: theme.colorScheme.surfaceContainerHighest,
      child: Icon(
        placeholderIcon,
        size: 36,
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
    final id = fileId;
    if (id == null || id.isEmpty) return placeholder;
    return CoverImage(
      source: CoverSource.image,
      fileId: id,
      fit: fit,
      fallback: placeholder,
    );
  }
}
