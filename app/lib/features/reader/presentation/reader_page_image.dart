import 'dart:ui' as ui;


import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../data/comic_book.dart';

/// Uma página do capítulo, buscada só quando aparece.
class ReaderPageImage extends StatefulWidget {
  const ReaderPageImage({
    super.key,
    required this.book,
    required this.index,
    required this.fit,
    required this.loadingBuilder,
    required this.errorBuilder,
    this.alignment = Alignment.center,
    this.placeholderHeight,
    this.fullResolution = false,
    this.splitHalf,
    this.onDimensions,
    this.onReady,
  });

  final ComicBook book;
  final int index;
  final BoxFit fit;
  final AlignmentGeometry alignment;
  final WidgetBuilder loadingBuilder;
  final Widget Function(
    BuildContext context,
    Object error,
    VoidCallback retry,
  ) errorBuilder;
  final double? placeholderHeight;

  /// Com zoom, decodifica a imagem inteira em vez de ajustá-la à tela.
  final bool fullResolution;
  final int? splitHalf;
  final void Function(int width, int height)? onDimensions;

  /// Chamado quando a imagem já ocupa sua altura final na tela.
  final VoidCallback? onReady;

  @override
  State<ReaderPageImage> createState() => _ReaderPageImageState();
}

class _ReaderPageImageState extends State<ReaderPageImage> {
  late Future<Uint8List> _future;
  bool _reportedDims = false;

  @override
  void initState() {
    super.initState();
    _future = widget.book.getPage(widget.index);
  }

  @override
  void didUpdateWidget(covariant ReaderPageImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index || oldWidget.book != widget.book) {
      _reportedDims = false;
      _future = widget.book.getPage(widget.index);
    }
  }

  void _checkDimensions(Uint8List bytes) {
    final cb = widget.onDimensions;
    if (cb == null || _reportedDims) return;
    _reportedDims = true;
    ui.decodeImageFromList(bytes, (img) {
      cb(img.width, img.height);
      img.dispose();
    });
  }

  /// Decodificar no tamanho da tela poupa memória e trabalho da GPU.
  ImageProvider _provider(Uint8List bytes) {
    final memory = MemoryImage(bytes);
    if (kIsWeb || widget.fullResolution) return memory;

    final media = MediaQuery.of(context);
    final ratio = media.devicePixelRatio < 1 ? 1.0 : media.devicePixelRatio;
    final screenWidth = (media.size.width * ratio).ceil();
    if (widget.fit == BoxFit.fitWidth) {
      return ResizeImage(memory, width: screenWidth);
    }
    return ResizeImage(
      memory,
      // Cada metade de uma página dividida ocupa a largura toda.
      width: widget.splitHalf == null ? screenWidth : screenWidth * 2,
      height: (media.size.height * ratio).ceil(),
      policy: ResizeImagePolicy.fit,
    );
  }

  Widget _buildImage(Uint8List bytes) {
    _checkDimensions(bytes);
    final img = Image(
      image: _provider(bytes),
      fit: widget.fit,
      alignment: widget.alignment,
      semanticLabel: 'Página ${widget.index + 1}',
      gaplessPlayback: true,
      frameBuilder: widget.placeholderHeight == null
          ? null
          : (context, child, frame, wasSynchronouslyLoaded) {
              if (frame == null && !wasSynchronouslyLoaded) {
                return SizedBox(height: widget.placeholderHeight);
              }
              widget.onReady?.call();
              return child;
            },
    );
    final half = widget.splitHalf;
    if (half == null) return img;
    return FittedBox(
      fit: BoxFit.contain,
      child: ClipRect(
        child: Align(
          alignment: half == 0 ? Alignment.centerLeft : Alignment.centerRight,
          widthFactor: 0.5,
          child: img,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final syncBytes = widget.book.getCachedPage(widget.index);
    if (syncBytes != null) {
      widget.book.prewarmAround(widget.index);
      return _buildImage(syncBytes);
    }

    return FutureBuilder<Uint8List>(
      future: _future,
      builder: (context, snapshot) {
        final error = snapshot.error;
        if (error != null &&
            snapshot.connectionState == ConnectionState.done) {
          return SizedBox(
            height: widget.placeholderHeight,
            child: widget.errorBuilder(
              context,
              error,
              () => setState(() {
                _future = widget.book.getPage(widget.index);
              }),
            ),
          );
        }
        final bytes = snapshot.data;
        if (bytes == null || snapshot.connectionState != ConnectionState.done) {
          return SizedBox(
            height: widget.placeholderHeight,
            child: widget.loadingBuilder(context),
          );
        }
        return _buildImage(bytes);
      },
    );
  }
}
