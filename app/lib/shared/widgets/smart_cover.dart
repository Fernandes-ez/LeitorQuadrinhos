import 'package:flutter/material.dart';

import 'chapter_cover.dart';
import 'drive_image.dart';

/// Exibe imagem dedicada do Drive (`logo`, `icone`, `capa`) ou faz fallback
/// automático para a capa extraída do primeiro capítulo (.cbz/.zip).
class SmartCover extends StatelessWidget {
  const SmartCover({
    super.key,
    required this.imageDriveId,
    this.fallbackChapterFileId,
    this.fit = BoxFit.cover,
    this.placeholderIcon = Icons.menu_book_rounded,
  });

  final String? imageDriveId;
  final String? fallbackChapterFileId;
  final BoxFit fit;
  final IconData placeholderIcon;

  @override
  Widget build(BuildContext context) {
    if (imageDriveId != null && imageDriveId!.isNotEmpty) {
      return DriveImage(
        fileId: imageDriveId,
        fit: fit,
        placeholderIcon: placeholderIcon,
      );
    }
    if (fallbackChapterFileId != null && fallbackChapterFileId!.isNotEmpty) {
      return ChapterCover(
        driveFileId: fallbackChapterFileId!,
        numero: '',
      );
    }
    return DriveImage(
      fileId: null,
      fit: fit,
      placeholderIcon: placeholderIcon,
    );
  }
}
