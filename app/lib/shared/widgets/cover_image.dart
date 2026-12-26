import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../services/cover_loader.dart';
import 'cover_skeleton.dart';

/// Mostra uma capa do acervo, com esqueleto enquanto carrega e [fallback] se
/// não houver imagem.
class CoverImage extends StatefulWidget {
  const CoverImage({
    super.key,
    required this.source,
    required this.fileId,
    required this.fallback,
    this.fit = BoxFit.cover,
    this.skeletonLabel,
  });

  final CoverSource source;
  final String fileId;
  final Widget fallback;
  final BoxFit fit;
  final String? skeletonLabel;

  @override
  State<CoverImage> createState() => _CoverImageState();
}

class _CoverImageState extends State<CoverImage> {
  late CoverRequest _request;
  Uint8List? _bytes;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didUpdateWidget(covariant CoverImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.fileId != widget.fileId ||
        oldWidget.source != widget.source) {
      _request.cancel();
      _start();
    }
  }

  @override
  void dispose() {
    _request.cancel();
    super.dispose();
  }

  void _start() {
    final request = CoverLoader.instance.load(widget.source, widget.fileId);
    _request = request;
    _bytes = request.ready;
    _loading = _bytes == null;
    if (!_loading) return;
    request.bytes.then((bytes) {
      if (!mounted || !identical(_request, request)) return;
      setState(() {
        _bytes = bytes;
        _loading = false;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return CoverSkeleton(label: widget.skeletonLabel);
    final bytes = _bytes;
    if (bytes == null) return widget.fallback;
    return Image.memory(
      bytes,
      fit: widget.fit,
      cacheWidth: 480,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => widget.fallback,
    );
  }
}
