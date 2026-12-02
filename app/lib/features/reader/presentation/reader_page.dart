import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../data/comic_reader_service.dart';

enum ReaderMode { single, doublePage, webtoon }

/// Leitor profissional de quadrinhos: Zoom no ponto do duplo toque, Página Dupla e Webtoon.
class ReaderPage extends StatefulWidget {
  const ReaderPage({
    super.key,
    required this.capitulo,
    this.nextCapitulo,
  });

  final Map<String, dynamic> capitulo;
  final Map<String, dynamic>? nextCapitulo;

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
  bool _isZoomed = false;
  ReaderMode? _modeOverride;
  List<int> _bookmarks = const [];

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
      final bookmarks = await _service.loadBookmarks(_capituloId);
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
        _bookmarks = bookmarks;
      });

      final next = widget.nextCapitulo;
      if (next != null) {
        _service.prefetchChapter(
          capituloId: next['id'] as String,
          driveFileId: (next['drive_file_id'] as String?) ?? '',
        );
      }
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

  Future<void> _toggleBookmark() async {
    final updated = await _service.toggleBookmark(_capituloId, _currentPage);
    if (mounted) setState(() => _bookmarks = updated);
  }

  void _showBookmarksSheet(ReaderMode mode) {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) {
        if (_bookmarks.isEmpty) {
          return const Padding(
            padding: EdgeInsets.all(24),
            child: Text('Nenhuma página marcada neste capítulo.'),
          );
        }
        return ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              'Marcadores',
              style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
            ),
            const SizedBox(height: 8),
            ..._bookmarks.map(
              (page) => ListTile(
                leading: const Icon(Icons.bookmark_rounded),
                title: Text('Página $page'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  setState(() => _currentPage = page);
                  if (mode == ReaderMode.single) {
                    _pageController?.jumpToPage(page - 1);
                  } else if (mode == ReaderMode.doublePage) {
                    _pageController?.jumpToPage((page - 1) ~/ 2);
                  }
                  _persistProgress();
                },
              ),
            ),
          ],
        );
      },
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
            _buildReaderView(pages, mode),

          if (_showControls && pages != null)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: AppBar(
                backgroundColor: Colors.black.withValues(alpha: 0.75),
                title: Text(_titulo, overflow: TextOverflow.ellipsis),
                actions: [
                  IconButton(
                    tooltip: 'Marcar página',
                    icon: Icon(
                      _bookmarks.contains(_currentPage)
                          ? Icons.bookmark_rounded
                          : Icons.bookmark_border_rounded,
                    ),
                    onPressed: _toggleBookmark,
                  ),
                  if (_bookmarks.isNotEmpty)
                    IconButton(
                      tooltip: 'Ver marcadores',
                      icon: const Icon(Icons.bookmarks_outlined),
                      onPressed: () => _showBookmarksSheet(mode),
                    ),
                  PopupMenuButton<ReaderMode>(
                    tooltip: 'Modo de leitura',
                    icon: Icon(switch (mode) {
                      ReaderMode.single => Icons.crop_portrait_rounded,
                      ReaderMode.doublePage => Icons.menu_book_rounded,
                      ReaderMode.webtoon => Icons.view_day_rounded,
                    }),
                    onSelected: (m) => setState(() {
                      _modeOverride = m;
                      _isZoomed = false;
                    }),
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
      return GestureDetector(
        onTap: () => setState(() => _showControls = !_showControls),
        child: ListView.builder(
          itemCount: pages.length,
          itemBuilder: (context, index) {
            return Image.memory(
              pages[index],
              fit: BoxFit.fitWidth,
              gaplessPlayback: true,
            );
          },
        ),
      );
    }

    if (mode == ReaderMode.doublePage) {
      final spreadCount = (pages.length / 2).ceil();
      final controller = PageController(initialPage: (_currentPage - 1) ~/ 2);
      return PageView.builder(
        controller: controller,
        physics: _isZoomed
            ? const NeverScrollableScrollPhysics()
            : const PageScrollPhysics(),
        itemCount: spreadCount,
        onPageChanged: (spreadIdx) {
          setState(() {
            _currentPage = (spreadIdx * 2) + 1;
            _isZoomed = false;
          });
          _persistProgress();
        },
        itemBuilder: (context, spreadIdx) {
          final leftIdx = spreadIdx * 2;
          final rightIdx = leftIdx + 1;
          return _FocalZoomContainer(
            onSingleTap: () => setState(() => _showControls = !_showControls),
            onZoomChanged: (z) {
              if (_isZoomed != z) setState(() => _isZoomed = z);
            },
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

    return PageView.builder(
      controller: _pageController,
      physics: _isZoomed
          ? const NeverScrollableScrollPhysics()
          : const PageScrollPhysics(),
      itemCount: pages.length,
      onPageChanged: (idx) {
        setState(() {
          _currentPage = idx + 1;
          _isZoomed = false;
        });
        _persistProgress();
      },
      itemBuilder: (context, index) {
        return _FocalZoomContainer(
          onSingleTap: () => setState(() => _showControls = !_showControls),
          onZoomChanged: (z) {
            if (_isZoomed != z) setState(() => _isZoomed = z);
          },
          child: Center(
            child: Image.memory(
              pages[index],
              fit: BoxFit.contain,
              gaplessPlayback: true,
            ),
          ),
        );
      },
    );
  }
}

/// Container com pinch-to-zoom e duplo toque que amplia exatamente no ponto tocado.
class _FocalZoomContainer extends StatefulWidget {
  const _FocalZoomContainer({
    required this.child,
    required this.onSingleTap,
    required this.onZoomChanged,
  });

  final Widget child;
  final VoidCallback onSingleTap;
  final ValueChanged<bool> onZoomChanged;

  @override
  State<_FocalZoomContainer> createState() => _FocalZoomContainerState();
}

class _FocalZoomContainerState extends State<_FocalZoomContainer>
    with SingleTickerProviderStateMixin {
  final _transformController = TransformationController();
  late final AnimationController _animController;
  Animation<Matrix4>? _animation;
  TapDownDetails? _doubleTapDetails;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    )..addListener(() {
        if (_animation != null) {
          _transformController.value = _animation!.value;
        }
      });
  }

  @override
  void dispose() {
    _animController.dispose();
    _transformController.dispose();
    super.dispose();
  }

  void _handleDoubleTap() {
    final currentScale = _transformController.value.getMaxScaleOnAxis();
    final Matrix4 target;
    final bool zoomingIn;

    if (currentScale > 1.05) {
      target = Matrix4.identity();
      zoomingIn = false;
    } else {
      final pos = _doubleTapDetails?.localPosition ?? Offset.zero;
      const scale = 2.5;
      target = Matrix4.identity()
        ..translateByDouble(-pos.dx * (scale - 1), -pos.dy * (scale - 1), 0, 1)
        ..scaleByDouble(scale, scale, scale, 1);
      zoomingIn = true;
    }

    _animation = Matrix4Tween(
      begin: _transformController.value,
      end: target,
    ).animate(
      CurvedAnimation(parent: _animController, curve: Curves.easeOutCubic),
    );
    _animController.forward(from: 0);
    widget.onZoomChanged(zoomingIn);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: widget.onSingleTap,
      onDoubleTapDown: (details) => _doubleTapDetails = details,
      onDoubleTap: _handleDoubleTap,
      child: InteractiveViewer(
        transformationController: _transformController,
        minScale: 1.0,
        maxScale: 4.0,
        onInteractionEnd: (_) {
          final zoomed = _transformController.value.getMaxScaleOnAxis() > 1.05;
          widget.onZoomChanged(zoomed);
        },
        child: SizedBox.expand(child: widget.child),
      ),
    );
  }
}
