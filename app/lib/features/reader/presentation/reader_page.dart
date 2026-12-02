import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:photo_view/photo_view.dart';
import 'package:photo_view/photo_view_gallery.dart';

import '../data/comic_reader_service.dart';

enum ReaderMode { single, doublePage, webtoon }

/// Leitor profissional de quadrinhos: Zoom 3x, Página Dupla e Webtoon Vertical.
class ReaderPage extends StatefulWidget {
  const ReaderPage({
    super.key,
    required this.capitulo,
  });

  final Map<String, dynamic> capitulo;

  @override
  State<ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends State<ReaderPage> {
  final _service = ComicReaderService();
  PageController? _pageController;

  List<Uint8List>? _pages;
  String? _error;
  double _progress = 0;
  int _currentPage = 1; // 1-indexed
  bool _showControls = true;
  ReaderMode? _modeOverride;

  String get _capituloId => widget.capitulo['id'] as String;
  String get _driveFileId => widget.capitulo['drive_file_id'] as String;
  String get _titulo => (widget.capitulo['titulo'] as String?) ?? 'Capítulo';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _persistProgress();
    _pageController?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final savedPageFuture = _service.loadSavedPage(_capituloId);
      final pages = await _service.loadChapterPages(
        capituloId: _capituloId,
        driveFileId: _driveFileId,
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
      );
      final savedPage = await savedPageFuture;
      if (!mounted) return;

      if (pages.isEmpty) {
        setState(() => _error = 'Nenhuma imagem encontrada neste arquivo.');
        return;
      }

      final initial = savedPage.clamp(1, pages.length);
      _pageController = PageController(initialPage: initial - 1);

      setState(() {
        _pages = pages;
        _currentPage = initial;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  void _persistProgress() {
    final total = _pages?.length ?? 0;
    if (total <= 0) return;
    _service.saveProgress(
      capituloId: _capituloId,
      paginaAtual: _currentPage,
      totalPaginas: total,
    );
  }

  ReaderMode _effectiveMode(BuildContext context) {
    if (_modeOverride != null) return _modeOverride!;
    final size = MediaQuery.sizeOf(context);
    return size.width >= 840 && size.width > size.height
        ? ReaderMode.doublePage
        : ReaderMode.single;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pages = _pages;
    final mode = _effectiveMode(context);

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          if (_error != null)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.error_outline_rounded,
                        size: 48, color: Colors.redAccent),
                    const SizedBox(height: 12),
                    Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white),
                    ),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Voltar'),
                    ),
                  ],
                ),
              ),
            )
          else if (pages == null)
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 220,
                    child: LinearProgressIndicator(
                      value: _progress > 0 && _progress < 1 ? _progress : null,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    _progress < 1
                        ? 'Baixando... ${(_progress * 100).toStringAsFixed(0)}%'
                        : 'Abrindo páginas...',
                    style: const TextStyle(color: Colors.white70),
                  ),
                ],
              ),
            )
          else
            GestureDetector(
              onTap: () => setState(() => _showControls = !_showControls),
              child: _buildReaderView(pages, mode),
            ),

          if (_showControls && pages != null)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: AppBar(
                backgroundColor: Colors.black.withValues(alpha: 0.75),
                title: Text(_titulo, overflow: TextOverflow.ellipsis),
                actions: [
                  PopupMenuButton<ReaderMode>(
                    tooltip: 'Modo de leitura',
                    icon: Icon(switch (mode) {
                      ReaderMode.single => Icons.crop_portrait_rounded,
                      ReaderMode.doublePage => Icons.menu_book_rounded,
                      ReaderMode.webtoon => Icons.view_day_rounded,
                    }),
                    onSelected: (m) => setState(() => _modeOverride = m),
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: ReaderMode.single,
                        child: Text('Página Única'),
                      ),
                      PopupMenuItem(
                        value: ReaderMode.doublePage,
                        child: Text('Página Dupla'),
                      ),
                      PopupMenuItem(
                        value: ReaderMode.webtoon,
                        child: Text('Vertical (Webtoon)'),
                      ),
                    ],
                  ),
                ],
              ),
            ),

          if (_showControls && pages != null)
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: Container(
                color: Colors.black.withValues(alpha: 0.75),
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: SafeArea(
                  top: false,
                  child: Row(
                    children: [
                      Text(
                        '$_currentPage / ${pages.length}',
                        style: theme.textTheme.bodyMedium
                            ?.copyWith(color: Colors.white),
                      ),
                      Expanded(
                        child: Slider(
                          value: _currentPage.toDouble(),
                          min: 1,
                          max: pages.length.toDouble(),
                          divisions:
                              pages.length > 1 ? pages.length - 1 : null,
                          onChanged: (val) {
                            final target = val.round();
                            setState(() => _currentPage = target);
                            if (mode == ReaderMode.single) {
                              _pageController?.jumpToPage(target - 1);
                            } else if (mode == ReaderMode.doublePage) {
                              _pageController?.jumpToPage((target - 1) ~/ 2);
                            }
                          },
                          onChangeEnd: (_) => _persistProgress(),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildReaderView(List<Uint8List> pages, ReaderMode mode) {
    if (mode == ReaderMode.webtoon) {
      return ListView.builder(
        itemCount: pages.length,
        itemBuilder: (context, index) {
          return Image.memory(
            pages[index],
            fit: BoxFit.fitWidth,
            gaplessPlayback: true,
          );
        },
      );
    }

    if (mode == ReaderMode.doublePage) {
      final spreadCount = (pages.length / 2).ceil();
      final controller = PageController(initialPage: (_currentPage - 1) ~/ 2);
      return PageView.builder(
        controller: controller,
        itemCount: spreadCount,
        onPageChanged: (spreadIdx) {
          setState(() => _currentPage = (spreadIdx * 2) + 1);
          _persistProgress();
        },
        itemBuilder: (context, spreadIdx) {
          final leftIdx = spreadIdx * 2;
          final rightIdx = leftIdx + 1;
          return InteractiveViewer(
            maxScale: 3.0,
            child: Row(
              children: [
                Expanded(
                  child: Image.memory(
                    pages[leftIdx],
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                  ),
                ),
                if (rightIdx < pages.length)
                  Expanded(
                    child: Image.memory(
                      pages[rightIdx],
                      fit: BoxFit.contain,
                      gaplessPlayback: true,
                    ),
                  )
                else
                  const Spacer(),
              ],
            ),
          );
        },
      );
    }

    return PhotoViewGallery.builder(
      pageController: _pageController,
      itemCount: pages.length,
      backgroundDecoration: const BoxDecoration(color: Colors.black),
      onPageChanged: (idx) {
        setState(() => _currentPage = idx + 1);
        _persistProgress();
      },
      builder: (context, index) {
        return PhotoViewGalleryPageOptions(
          imageProvider: MemoryImage(pages[index]),
          minScale: PhotoViewComputedScale.contained,
          maxScale: PhotoViewComputedScale.contained * 3.0,
        );
      },
    );
  }
}
