import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:syncfusion_flutter_pdfviewer/pdfviewer.dart';

Widget buildPlatformPdfViewer({
  required Uint8List bytes,
  required String? localPath,
  required PdfViewerController controller,
  required VoidCallback onTap,
  required void Function(int totalPages) onLoaded,
  required void Function(int newPage) onPageChanged,
}) {
  if (localPath != null && localPath.isNotEmpty) {
    return SfPdfViewer.file(
      File(localPath),
      controller: controller,
      maxZoomLevel: 3.0,
      enableDoubleTapZooming: true,
      pageSpacing: 4,
      onTap: (_) => onTap(),
      onDocumentLoaded: (details) => onLoaded(details.document.pages.count),
      onPageChanged: (details) => onPageChanged(details.newPageNumber),
    );
  }
  return SfPdfViewer.memory(
    bytes,
    controller: controller,
    maxZoomLevel: 3.0,
    enableDoubleTapZooming: true,
    pageSpacing: 4,
    onTap: (_) => onTap(),
    onDocumentLoaded: (details) => onLoaded(details.document.pages.count),
    onPageChanged: (details) => onPageChanged(details.newPageNumber),
  );
}
