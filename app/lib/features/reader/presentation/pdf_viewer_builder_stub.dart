import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:syncfusion_flutter_pdfviewer/pdfviewer.dart';

Widget buildPlatformPdfViewer({
  required Uint8List bytes,
  required String? localPath,
  required PdfViewerController controller,
  required bool horizontalPaging,
  required VoidCallback onTap,
  required void Function(int totalPages) onLoaded,
  required void Function(int newPage) onPageChanged,
}) {
  return SfPdfViewer.memory(
    bytes,
    controller: controller,
    scrollDirection: horizontalPaging
        ? PdfScrollDirection.horizontal
        : PdfScrollDirection.vertical,
    pageLayoutMode: horizontalPaging
        ? PdfPageLayoutMode.single
        : PdfPageLayoutMode.continuous,
    enableTextSelection: false,
    maxZoomLevel: 3.0,
    enableDoubleTapZooming: true,
    pageSpacing: 4,
    onTap: (_) => onTap(),
    onDocumentLoaded: (details) => onLoaded(details.document.pages.count),
    onPageChanged: (details) => onPageChanged(details.newPageNumber),
  );
}
