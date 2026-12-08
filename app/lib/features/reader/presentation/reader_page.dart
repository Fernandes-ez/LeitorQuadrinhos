import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:syncfusion_flutter_pdfviewer/pdfviewer.dart';

import '../data/comic_reader_service.dart';
import 'chapter_comments_sheet.dart';
import 'pdf_viewer_builder_stub.dart'
    if (dart.library.io) 'pdf_viewer_builder_io.dart' as pdf_builder;

enum ReaderMode { single, doublePage, webtoon }

/// Leitor profissional de quadrinhos: CBZ/ZIP (sob demanda) e PDF (pdfrx).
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
  final _pdfController = PdfViewerController();
  final _webtoonController = ScrollController();
  PageController? _pageController;
  PageController? _doublePageController;

  Widget? _cachedPdfWidget;
  ReaderMode? _cachedPdfMode;
  bool _pdfInitialJumped = false;

  LoadedComic? _comic;
  Map<String, dynamic>? _resolvedNextCapitulo;
  String? _error;
  double _progress = 0;
  int _currentPage = 1; // 1-indexed
  int _totalPages = 0;
  static const _modePrefsKey = 'reader_preferred_mode';
  static ReaderMode? _cachedPreferredMode;

  bool _showControls = true;
  bool _isZoomed = false;
  bool _promptedCompletion = false;
  bool _isProgrammaticWebtoonJump = false;
  ReaderMode? _modeOverride = _cachedPreferredMode;
  List<int> _bookmarks = const [];

  String get _capituloId => widget.capitulo['id'] as String;
  String get _driveFileId => widget.capitulo['drive_file_id'] as String;
  String get _titulo => (widget.capitulo['titulo'] as String?) ?? 'Capítulo';

  @override
  void initState() {
    super.initState();
    _resolvedNextCapitulo = widget.nextCapitulo;
    _webtoonController.addListener(_onWebtoonScroll);
    _loadPreferredMode();
    _load();
  }

  Future<void> _loadPreferredMode() async {
    if (_cachedPreferredMode != null) return;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_modePrefsKey);
    if (raw == null) return;
    final parsed = ReaderMode.values.where((m) => m.name == raw).firstOrNull;
    if (parsed != null) {
      _cachedPreferredMode = parsed;
      if (mounted && _modeOverride == null) {
        setState(() => _modeOverride = parsed);
      }
    }
  }

  Future<void> _savePreferredMode(ReaderMode mode) async {
    _cachedPreferredMode = mode;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_modePrefsKey, mode.name);
  }

  @override
  void dispose() {
    _persistProgress();
    _webtoonController.removeListener(_onWebtoonScroll);
    _pageController?.dispose();
    _doublePageController?.dispose();
    _webtoonController.dispose();
    super.dispose();
  }

  void _onWebtoonScroll() {
    if (!mounted ||
        _totalPages <= 0 ||
        !_webtoonController.hasClients ||
        _isProgrammaticWebtoonJump) {
      return;
    }
    final pos = _webtoonController.position;
    if (pos.maxScrollExtent <= 0) return;

    final ratio = (pos.pixels / pos.maxScrollExtent).clamp(0.0, 1.0);
    final atBottom = pos.pixels >= pos.maxScrollExtent - 60;
    final estimated = atBottom
        ? _totalPages
        : (1 + (ratio * (_totalPages - 1)).round()).clamp(1, _totalPages);

    // Evita que a expansão de imagens recém-decodificadas faça a barra pular para trás/frente
    final dir = pos.userScrollDirection;
    if (dir == ScrollDirection.reverse && estimated < _currentPage) return;
    if (dir == ScrollDirection.forward && estimated > _currentPage) return;

    if (estimated != _currentPage) {
      setState(() => _currentPage = estimated);
      if (atBottom) {
        _persistProgress();
      }
    } else if (atBottom && !_promptedCompletion) {
      _persistProgress();
    }
  }

  Future<void> _load() async {
    try {
      final savedPageFuture = _service.loadSavedPage(_capituloId);
      final comic = await _service.loadChapter(
        capituloId: _capituloId,
        driveFileId: _driveFileId,
        expectedBytes: (widget.capitulo['tamanho_bytes'] as num?)?.toInt(),
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
      );
      final savedPage = await savedPageFuture;
      final bookmarks = await _service.loadBookmarks(_capituloId);
      if (!mounted) return;

      switch (comic) {
        case CbzComic(:final book):
          if (book.pageCount == 0) {
            setState(() => _error = 'Nenhuma imagem encontrada neste arquivo.');
            return;
          }
          final initial = savedPage.clamp(1, book.pageCount);
          book.getPageSync(initial - 1);
          book.prewarmAround(initial - 1);
          _pageController = PageController(initialPage: initial - 1);
          _doublePageController =
              PageController(initialPage: (initial - 1) ~/ 2);
          setState(() {
            _comic = comic;
            _currentPage = initial;
            _totalPages = book.pageCount;
            _bookmarks = bookmarks;
          });
        case PdfComic():
          setState(() {
            _comic = comic;
            _currentPage = savedPage.clamp(1, 9999);
            _bookmarks = bookmarks;
          });
      }

      var next = _resolvedNextCapitulo;
      if (next == null) {
        final sagaId = widget.capitulo['saga_id'] as String?;
        final numero = widget.capitulo['numero'];
        if (sagaId != null && numero != null) {
          try {
            final row = await Supabase.instance.client
                .from('capitulos')
                .select()
                .eq('saga_id', sagaId)
                .gt('numero', numero)
                .order('numero', ascending: true)
                .limit(1)
                .maybeSingle();
            if (row != null && mounted) {
              next = Map<String, dynamic>.from(row);
              setState(() => _resolvedNextCapitulo = next);
            }
          } catch (_) {}
        }
      }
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
    if (_totalPages <= 0) return;
    _service.saveProgress(
      capituloId: _capituloId,
      paginaAtual: _currentPage,
      totalPaginas: _totalPages,
    );
    if (_totalPages > 1 &&
        _currentPage >= _totalPages &&
        !_promptedCompletion &&
        mounted) {
      _promptedCompletion = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _showCompletionPrompt();
      });
    }
  }

  Future<void> _saveSagaReaction(int nota) async {
    final userId = Supabase.instance.client.auth.currentUser?.id;
    final sagaId = widget.capitulo['saga_id'] as String?;
    if (userId == null || sagaId == null) return;
    await Supabase.instance.client.from('avaliacoes').upsert({
      'usuario_id': userId,
      'saga_id': sagaId,
      'nota': nota,
      'atualizado_em': DateTime.now().toUtc().toIso8601String(),
    });
  }

  Future<void> _showCompletionPrompt() async {
    final next = _resolvedNextCapitulo;
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Capítulo concluído!',
                style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
              ),
              const SizedBox(height: 4),
              const Text('O que está achando desta saga?'),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ActionChip(
                    label: const Text('❤️ Amei'),
                    onPressed: () async {
                      await _saveSagaReaction(2);
                      if (ctx.mounted) Navigator.of(ctx).pop();
                    },
                  ),
                  ActionChip(
                    label: const Text('👍 Curti'),
                    onPressed: () async {
                      await _saveSagaReaction(1);
                      if (ctx.mounted) Navigator.of(ctx).pop();
                    },
                  ),
                  ActionChip(
                    label: const Text('👎 Não curti'),
                    onPressed: () async {
                      await _saveSagaReaction(-1);
                      if (ctx.mounted) Navigator.of(ctx).pop();
                    },
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      showChapterCommentsSheet(
                        context,
                        capituloId: _capituloId,
                        capituloTitulo: _titulo,
                      );
                    },
                    icon: const Icon(Icons.forum_outlined, size: 18),
                    label: const Text('Comentários'),
                  ),
                  const Spacer(),
                  if (next != null)
                    FilledButton.icon(
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        Navigator.of(context).pushReplacement(
                          MaterialPageRoute(
                            builder: (_) => ReaderPage(capitulo: next),
                          ),
                        );
                      },
                      icon: const Icon(Icons.arrow_forward_rounded, size: 18),
                      label: const Text('Próximo capítulo'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _toggleBookmark() async {
    final updated = await _service.toggleBookmark(_capituloId, _currentPage);
    if (mounted) setState(() => _bookmarks = updated);
  }

  void _jumpToPage(int page, ReaderMode mode) {
    setState(() => _currentPage = page);
    final comic = _comic;
    if (comic is PdfComic) {
      _pdfController.jumpToPage(page);
    } else if (mode == ReaderMode.single) {
      _pageController?.jumpToPage(page - 1);
    } else if (mode == ReaderMode.doublePage) {
      _doublePageController?.jumpToPage((page - 1) ~/ 2);
    } else if (mode == ReaderMode.webtoon) {
      if (_webtoonController.hasClients && _totalPages > 1) {
        final max = _webtoonController.position.maxScrollExtent;
        final target = ((page - 1) / (_totalPages - 1)) * max;
        _isProgrammaticWebtoonJump = true;
        _webtoonController.jumpTo(target.clamp(0.0, max));
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _isProgrammaticWebtoonJump = false;
        });
      }
    }
    _persistProgress();
  }

  void _showBookmarksSheet(ReaderMode mode) {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) {
        return SafeArea(
          top: false,
          child: _bookmarks.isEmpty
              ? const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('Nenhuma página marcada neste capítulo.'),
                )
              : ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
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
                          _jumpToPage(page, mode);
                        },
                      ),
                    ),
                  ],
                ),
        );
      },
    );
  }

  ReaderMode _effectiveMode(BuildContext context) {
    if (_modeOverride != null) {
      if (_comic is PdfComic && _modeOverride == ReaderMode.doublePage) {
        return ReaderMode.single;
      }
      return _modeOverride!;
    }
    final size = MediaQuery.sizeOf(context);
    return size.width >= 840 && size.width > size.height
        ? ReaderMode.doublePage
        : ReaderMode.single;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final comic = _comic;
    final mode = _effectiveMode(context);
    final isPdf = comic is PdfComic;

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
          else if (comic == null)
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
                    _progress < 0
                        ? 'Baixando...'
                        : _progress < 1
                            ? 'Baixando... ${(_progress * 100).toStringAsFixed(0)}%'
                            : 'Abrindo arquivo...',
                    style: const TextStyle(color: Colors.white70),
                  ),
                ],
              ),
            )
          else
            switch (comic) {
              CbzComic(:final book) => _buildCbzView(book, mode),
              PdfComic(:final bytes, :final localPath) =>
                _buildPdfView(bytes, localPath, mode),
            },

          if (_showControls && comic != null)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: AppBar(
                backgroundColor: Colors.black.withValues(alpha: 0.75),
                title: Text(_titulo, overflow: TextOverflow.ellipsis),
                actions: [
                  IconButton(
                    tooltip: 'Comentários',
                    icon: const Icon(Icons.forum_outlined),
                    onPressed: () => showChapterCommentsSheet(
                      context,
                      capituloId: _capituloId,
                      capituloTitulo: _titulo,
                    ),
                  ),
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
                    onSelected: (m) {
                      setState(() {
                        _modeOverride = m;
                        _isZoomed = false;
                      });
                      _savePreferredMode(m);
                    },
                    itemBuilder: (_) => [
                      const PopupMenuItem(
                        value: ReaderMode.single,
                        child: Text('Página Única'),
                      ),
                      if (!isPdf)
                        const PopupMenuItem(
                          value: ReaderMode.doublePage,
                          child: Text('Página Dupla'),
                        ),
                      const PopupMenuItem(
                        value: ReaderMode.webtoon,
                        child: Text('Vertical (Webtoon)'),
                      ),
                    ],
                  ),
                ],
              ),
            ),

          if (_showControls && comic != null && _totalPages > 0)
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
                        '$_currentPage / $_totalPages',
                        style: theme.textTheme.bodyMedium
                            ?.copyWith(color: Colors.white),
                      ),
                      Expanded(
                        child: Slider(
                          value: _currentPage.clamp(1, _totalPages).toDouble(),
                          min: 1,
                          max: _totalPages.toDouble(),
                          divisions: _totalPages > 1 ? _totalPages - 1 : null,
                          onChanged: (val) => _jumpToPage(val.round(), mode),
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

  Widget _buildPdfView(Uint8List bytes, String? localPath, ReaderMode mode) {
    if (_cachedPdfWidget != null && _cachedPdfMode == mode) {
      return _cachedPdfWidget!;
    }
    _cachedPdfMode = mode;
    _pdfInitialJumped = false;
    _cachedPdfWidget = KeyedSubtree(
      key: ValueKey('pdf_${_capituloId}_$mode'),
      child: pdf_builder.buildPlatformPdfViewer(
        bytes: bytes,
        localPath: localPath,
        controller: _pdfController,
        horizontalPaging: mode != ReaderMode.webtoon,
        onTap: () {
          if (mounted) setState(() => _showControls = !_showControls);
        },
        onLoaded: (total) {
          if (!mounted) return;
          if (_totalPages != total) {
            setState(() => _totalPages = total);
          }
          if (!_pdfInitialJumped) {
            _pdfInitialJumped = true;
            if (_currentPage > 1 && _currentPage <= total) {
              _pdfController.jumpToPage(_currentPage);
            }
          }
        },
        onPageChanged: (newPage) {
          if (!mounted || newPage == _currentPage) return;
          setState(() => _currentPage = newPage);
          _persistProgress();
        },
      ),
    );
    return _cachedPdfWidget!;
  }

  Widget _buildWebtoonEndFooter(BuildContext context) {
    final next = _resolvedNextCapitulo;
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 20, 16, 88),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: const Color(0xFF14161D),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF262A36)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Fim do capítulo',
            style: theme.textTheme.titleMedium?.copyWith(
              color: Colors.white,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'O que achou desta saga?',
            style: TextStyle(color: Colors.white70, fontSize: 13),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ActionChip(
                label: const Text('❤️ Amei'),
                onPressed: () {
                  _saveSagaReaction(2);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Avaliação salva!')),
                  );
                },
              ),
              ActionChip(
                label: const Text('👍 Curti'),
                onPressed: () {
                  _saveSagaReaction(1);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Avaliação salva!')),
                  );
                },
              ),
              ActionChip(
                label: const Text('👎 Não curti'),
                onPressed: () {
                  _saveSagaReaction(-1);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Avaliação salva!')),
                  );
                },
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              OutlinedButton.icon(
                onPressed: () => showChapterCommentsSheet(
                  context,
                  capituloId: _capituloId,
                  capituloTitulo: _titulo,
                ),
                icon: const Icon(Icons.forum_outlined, size: 18),
                label: const Text('Comentários'),
              ),
              const Spacer(),
              if (next != null)
                FilledButton.icon(
                  onPressed: () {
                    Navigator.of(context).pushReplacement(
                      MaterialPageRoute(
                        builder: (_) => ReaderPage(capitulo: next),
                      ),
                    );
                  },
                  icon: const Icon(Icons.arrow_forward_rounded, size: 18),
                  label: const Text('Próximo capítulo'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCbzView(LazyCbzBook book, ReaderMode mode) {
    if (mode == ReaderMode.webtoon) {
      return GestureDetector(
        onTap: () => setState(() => _showControls = !_showControls),
        child: ListView.builder(
          key: PageStorageKey('webtoon_$_capituloId'),
          controller: _webtoonController,
          cacheExtent: 1500,
          itemCount: book.pageCount + 1,
          itemBuilder: (context, index) {
            if (index == book.pageCount) {
              return _buildWebtoonEndFooter(context);
            }
            return _LazyCbzImage(
              key: ValueKey('cbz_${_capituloId}_webtoon_$index'),
              book: book,
              index: index,
              fit: BoxFit.fitWidth,
              placeholderHeight: 520,
            );
          },
        ),
      );
    }

    if (mode == ReaderMode.doublePage) {
      final spreadCount = (book.pageCount / 2).ceil();
      return PageView.builder(
        key: PageStorageKey('double_$_capituloId'),
        controller: _doublePageController,
        physics: _isZoomed
            ? const NeverScrollableScrollPhysics()
            : const PageScrollPhysics(),
        itemCount: spreadCount,
        onPageChanged: (spreadIdx) {
          final isLastSpread = spreadIdx >= spreadCount - 1;
          setState(() {
            _currentPage =
                isLastSpread ? book.pageCount : (spreadIdx * 2) + 1;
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
                  child: _LazyCbzImage(
                    book: book,
                    index: leftIdx,
                    fit: BoxFit.contain,
                  ),
                ),
                if (rightIdx < book.pageCount)
                  Expanded(
                    child: _LazyCbzImage(
                      book: book,
                      index: rightIdx,
                      fit: BoxFit.contain,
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
      allowImplicitScrolling: true,
      physics: _isZoomed
          ? const NeverScrollableScrollPhysics()
          : const PageScrollPhysics(),
      itemCount: book.pageCount,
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
            child: _LazyCbzImage(
              book: book,
              index: index,
              fit: BoxFit.contain,
            ),
          ),
        );
      },
    );
  }
}

class _LazyCbzImage extends StatefulWidget {
  const _LazyCbzImage({
    super.key,
    required this.book,
    required this.index,
    required this.fit,
    this.placeholderHeight,
  });

  final LazyCbzBook book;
  final int index;
  final BoxFit fit;
  final double? placeholderHeight;

  @override
  State<_LazyCbzImage> createState() => _LazyCbzImageState();
}

class _LazyCbzImageState extends State<_LazyCbzImage> {
  late Future<Uint8List> _future;

  @override
  void initState() {
    super.initState();
    _future = widget.book.getPage(widget.index);
  }

  @override
  void didUpdateWidget(covariant _LazyCbzImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index || oldWidget.book != widget.book) {
      _future = widget.book.getPage(widget.index);
    }
  }

  @override
  Widget build(BuildContext context) {
    final syncBytes = widget.book.getCachedPage(widget.index);
    if (syncBytes != null) {
      widget.book.prewarmAround(widget.index);
      return Image.memory(
        syncBytes,
        fit: widget.fit,
        gaplessPlayback: true,
      );
    }

    return FutureBuilder<Uint8List>(
      future: _future,
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        if (bytes == null) {
          return SizedBox(
            height: widget.placeholderHeight,
            child: const Center(
              child: SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          );
        }
        return Image.memory(bytes, fit: widget.fit, gaplessPlayback: true);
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
  late final CurvedAnimation _curvedAnim;
  Matrix4 _startMatrix = Matrix4.identity();
  Matrix4 _endMatrix = Matrix4.identity();
  TapDownDetails? _doubleTapDetails;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 380),
    );
    _curvedAnim = CurvedAnimation(
      parent: _animController,
      curve: const Cubic(0.22, 1.0, 0.36, 1.0),
    )..addListener(() {
        final t = _curvedAnim.value;
        final s0 = _startMatrix.getMaxScaleOnAxis();
        final s1 = _endMatrix.getMaxScaleOnAxis();
        final scale = s0 + (s1 - s0) * t;

        final t0 = _startMatrix.getTranslation();
        final t1 = _endMatrix.getTranslation();
        final dx = t0.x + (t1.x - t0.x) * t;
        final dy = t0.y + (t1.y - t0.y) * t;

        _transformController.value = Matrix4.identity()
          ..translateByDouble(dx, dy, 0, 1)
          ..scaleByDouble(scale, scale, scale, 1);
      });
  }

  @override
  void dispose() {
    _curvedAnim.dispose();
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
      final size = context.size ?? Size.zero;
      const scale = 2.5;
      var dx = -pos.dx * (scale - 1);
      var dy = -pos.dy * (scale - 1);
      if (size.width > 0 && size.height > 0) {
        dx = dx.clamp(-size.width * (scale - 1), 0.0);
        dy = dy.clamp(-size.height * (scale - 1), 0.0);
      }
      target = Matrix4.identity()
        ..translateByDouble(dx, dy, 0, 1)
        ..scaleByDouble(scale, scale, scale, 1);
      zoomingIn = true;
    }

    _startMatrix = Matrix4.copy(_transformController.value);
    _endMatrix = target;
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
        interactionEndFrictionCoefficient: 0.000005,
        onInteractionEnd: (_) {
          final zoomed = _transformController.value.getMaxScaleOnAxis() > 1.05;
          widget.onZoomChanged(zoomed);
        },
        child: SizedBox.expand(child: widget.child),
      ),
    );
  }
}
