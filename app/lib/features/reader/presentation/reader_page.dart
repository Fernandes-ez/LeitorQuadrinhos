import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:syncfusion_flutter_pdfviewer/pdfviewer.dart';

import '../../../shared/services/network_info.dart';
import '../data/comic_reader_service.dart';
import 'chapter_comments_sheet.dart';
import 'pdf_viewer_builder_stub.dart'
    if (dart.library.io) 'pdf_viewer_builder_io.dart' as pdf_builder;

enum ReaderMode { single, doublePage, webtoon }

typedef _VirtualPage = ({int pageIdx, int? half});

/// Leitor profissional de quadrinhos: CBZ/ZIP (sob demanda) e PDF (pdfrx).
class ReaderPage extends StatefulWidget {
  const ReaderPage({
    super.key,
    required this.capitulo,
    this.nextCapitulo,
    this.initialPage,
  });

  final Map<String, dynamic> capitulo;
  final Map<String, dynamic>? nextCapitulo;
  final int? initialPage;

  @override
  State<ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends State<ReaderPage> {
  final _service = ComicReaderService();
  final _pdfController = PdfViewerController();
  final _webtoonController = ScrollController();
  final _webtoonTransform = TransformationController();
  bool _webtoonZoomed = false;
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
  static const _rtlPrefsKey = 'reader_preferred_rtl';
  static const _tapZonesPrefsKey = 'reader_tap_zones';
  static const _volumeKeysPrefsKey = 'reader_volume_keys';
  static const _keepScreenOnPrefsKey = 'reader_keep_screen_on';
  static const _dimmerPrefsKey = 'reader_dimmer';
  static const _splitDoublePrefsKey = 'reader_split_double';

  static const _readerChannel =
      MethodChannel('com.ezftech.leitor_quadrinhos/reader');
  static const _volumeChannel =
      EventChannel('com.ezftech.leitor_quadrinhos/volume_keys');

  static ReaderMode? _cachedPreferredMode;
  static bool _cachedPreferredRtl = false;

  bool _showControls = true;
  bool _isZoomed = false;
  bool _promptedCompletion = false;
  bool _prefetchedNext = false;

  /// Sem toque por este tempo, a tela volta a poder apagar sozinha.
  static const _screenIdleLimit = Duration(minutes: 5);

  /// Leitor em uso: ao ir direto para o próximo capítulo, o anterior é
  /// descartado depois e não pode desligar a tela e os botões do novo.
  static _ReaderPageState? _active;
  Timer? _screenIdleTimer;
  bool _screenHeld = false;
  bool _isProgrammaticWebtoonJump = false;
  ReaderMode? _modeOverride = _cachedPreferredMode;
  bool _isRtl = _cachedPreferredRtl;
  bool _tapZonesEnabled = true;
  bool _volumeKeysEnabled = true;
  bool _keepScreenOn = true;
  double _dimmerOpacity = 0.0;
  bool _splitDoublePages = false;
  final Map<int, bool> _landscapePages = {};
  StreamSubscription<dynamic>? _volumeSub;
  List<int> _bookmarks = const [];

  String get _capituloId => widget.capitulo['id'] as String;
  String get _driveFileId => widget.capitulo['drive_file_id'] as String;
  String get _titulo => (widget.capitulo['titulo'] as String?) ?? 'Capítulo';

  @override
  void initState() {
    super.initState();
    _active = this;
    _resolvedNextCapitulo = widget.nextCapitulo;
    _webtoonController.addListener(_onWebtoonScroll);
    _loadPreferredMode();
    _load();
  }

  Future<void> _loadPreferredMode() async {
    final prefs = await SharedPreferences.getInstance();
    final rtl = prefs.getBool(_rtlPrefsKey);
    final tapZones = prefs.getBool(_tapZonesPrefsKey);
    final volumeKeys = prefs.getBool(_volumeKeysPrefsKey);
    final keepOn = prefs.getBool(_keepScreenOnPrefsKey);
    final dimmer = prefs.getDouble(_dimmerPrefsKey);
    final splitDouble = prefs.getBool(_splitDoublePrefsKey);

    if (mounted) {
      setState(() {
        if (rtl != null) {
          _cachedPreferredRtl = rtl;
          _isRtl = rtl;
        }
        if (tapZones != null) _tapZonesEnabled = tapZones;
        if (volumeKeys != null) _volumeKeysEnabled = volumeKeys;
        if (keepOn != null) _keepScreenOn = keepOn;
        if (dimmer != null) _dimmerOpacity = dimmer.clamp(0.0, 0.75);
        if (splitDouble != null) _splitDoublePages = splitDouble;
      });
    }
    _applyPlatformReaderFlags();

    if (_cachedPreferredMode != null) return;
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

  void _applyPlatformReaderFlags() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    if (_keepScreenOn) {
      _holdScreen();
    } else {
      _releaseScreen();
    }
    _readerChannel
        .invokeMethod('setVolumeKeysEnabled', {'enabled': _volumeKeysEnabled})
        .catchError((_) {});
    if (_volumeKeysEnabled && _volumeSub == null) {
      _volumeSub = _volumeChannel.receiveBroadcastStream().listen((event) {
        if (!mounted || _comic == null) return;
        _holdScreen();
        final mode = _effectiveMode(context);
        if (event == 'next') {
          _stepPage(1, mode);
        } else if (event == 'prev') {
          _stepPage(-1, mode);
        }
      });
    }
  }

  /// Mantém a tela ligada e reinicia a contagem de inatividade.
  void _holdScreen() {
    if (kIsWeb ||
        defaultTargetPlatform != TargetPlatform.android ||
        !_keepScreenOn) {
      return;
    }
    if (!_screenHeld) {
      _screenHeld = true;
      _readerChannel
          .invokeMethod('setKeepScreenOn', {'enabled': true})
          .catchError((_) {});
    }
    _screenIdleTimer?.cancel();
    _screenIdleTimer = Timer(_screenIdleLimit, _releaseScreen);
  }

  void _releaseScreen() {
    _screenIdleTimer?.cancel();
    if (!_screenHeld) return;
    _screenHeld = false;
    _readerChannel
        .invokeMethod('setKeepScreenOn', {'enabled': false})
        .catchError((_) {});
  }

  Future<void> _savePreferredMode(ReaderMode mode) async {
    _cachedPreferredMode = mode;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_modePrefsKey, mode.name);
  }

  Future<void> _savePreferredRtl(bool rtl) async {
    _cachedPreferredRtl = rtl;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_rtlPrefsKey, rtl);
  }

  void _setControlsVisible(bool visible) {
    if (_showControls == visible) return;
    setState(() => _showControls = visible);
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      SystemChrome.setEnabledSystemUIMode(
        visible ? SystemUiMode.edgeToEdge : SystemUiMode.immersiveSticky,
      );
    }
  }

  @override
  void dispose() {
    _volumeSub?.cancel();
    _screenIdleTimer?.cancel();
    final isActive = identical(_active, this);
    if (isActive) _active = null;
    if (isActive &&
        !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      _releaseScreen();
      _readerChannel
          .invokeMethod('setVolumeKeysEnabled', {'enabled': false})
          .catchError((_) {});
    }
    _persistProgress();
    _webtoonController.removeListener(_onWebtoonScroll);
    _pageController?.dispose();
    _doublePageController?.dispose();
    _webtoonController.dispose();
    _webtoonTransform.dispose();
    if (_comic case CbzComic(:final book)) book.close();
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
      } else {
        _recordProgress();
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
      if (!mounted) {
        if (comic case CbzComic(:final book)) book.close();
        return;
      }
      unawaited(_service.rememberOffline(widget.capitulo));

      switch (comic) {
        case CbzComic(:final book):
          if (book.pageCount == 0) {
            setState(() => _error = 'Nenhuma imagem encontrada neste arquivo.');
            return;
          }
          final initial = (widget.initialPage ?? savedPage).clamp(1, book.pageCount);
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
            _currentPage = (widget.initialPage ?? savedPage).clamp(1, 9999);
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
          } catch (_) {
            next = await _service.nextDownloaded(widget.capitulo);
            if (next != null && mounted) {
              setState(() => _resolvedNextCapitulo = next);
            }
          }
        }
      }
      _maybePrefetchNext();
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  /// Baixa o próximo capítulo só perto do fim e fora de dados móveis.
  Future<void> _maybePrefetchNext() async {
    final next = _resolvedNextCapitulo;
    if (_prefetchedNext || next == null || _totalPages <= 0) return;
    if (_currentPage < _totalPages * 0.7) return;
    _prefetchedNext = true;
    if (await isUnmeteredNetwork()) {
      await _service.prefetchChapter(next);
    } else {
      // Tenta de novo nas próximas páginas, caso entre em um Wi-Fi.
      _prefetchedNext = false;
    }
  }

  void _recordProgress() {
    if (_totalPages <= 0) return;
    _service.saveProgress(
      capituloId: _capituloId,
      paginaAtual: _currentPage,
      totalPaginas: _totalPages,
    );
    if (mounted) _maybePrefetchNext();
  }

  void _persistProgress() {
    if (_totalPages <= 0) return;
    _recordProgress();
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
    final already = _bookmarks.contains(_currentPage);
    final client = Supabase.instance.client;
    final uid = client.auth.currentUser?.id;

    if (already) {
      final updated = await _service.toggleBookmark(_capituloId, _currentPage);
      if (uid != null) {
        await client
            .from('marcadores_leitura')
            .delete()
            .eq('usuario_id', uid)
            .eq('capitulo_id', _capituloId)
            .eq('pagina', _currentPage);
      }
      if (mounted) setState(() => _bookmarks = updated);
      return;
    }

    final noteCtrl = TextEditingController();
    final save = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Marcar página $_currentPage'),
        content: TextField(
          controller: noteCtrl,
          maxLines: 2,
          maxLength: 140,
          decoration: const InputDecoration(
            hintText: 'Nota pessoal (opcional)...',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Salvar'),
          ),
        ],
      ),
    );
    if (save != true || !mounted) return;

    final updated = await _service.toggleBookmark(_capituloId, _currentPage);
    if (uid != null) {
      await client.from('marcadores_leitura').upsert(
        {
          'usuario_id': uid,
          'capitulo_id': _capituloId,
          'pagina': _currentPage,
          'nota': noteCtrl.text.trim(),
        },
        onConflict: 'usuario_id,capitulo_id,pagina',
      );
    }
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
      body: Listener(
        onPointerDown: (_) => _holdScreen(),
        child: Stack(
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

          if (_dimmerOpacity > 0.01)
            Positioned.fill(
              child: IgnorePointer(
                child: ColoredBox(
                  color: Colors.black.withValues(alpha: _dimmerOpacity),
                ),
              ),
            ),

          if (comic != null)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: IgnorePointer(
                ignoring: !_showControls,
                child: AnimatedOpacity(
                  opacity: _showControls ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 180),
                  child: AppBar(
                    backgroundColor: Colors.black.withValues(alpha: 0.78),
                    title: Text(_titulo, overflow: TextOverflow.ellipsis),
                    actions: [
                      if (comic is CbzComic)
                        IconButton(
                          tooltip: 'Grade de páginas',
                          icon: const Icon(Icons.grid_view_rounded),
                          onPressed: () =>
                              _showThumbnailsSheet(comic.book, mode),
                        ),
                      IconButton(
                        tooltip: 'Comentários',
                        icon: const Icon(Icons.forum_outlined),
                        onPressed: () => showChapterCommentsSheet(
                          context,
                          capituloId: _capituloId,
                          capituloTitulo: _titulo,
                          allowSpoilers:
                              _totalPages > 0 && _currentPage >= _totalPages,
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
                      IconButton(
                        tooltip: 'Configurações do leitor',
                        icon: const Icon(Icons.tune_rounded),
                        onPressed: () => _showReaderSettingsSheet(mode, isPdf),
                      ),
                    ],
                  ),
                ),
              ),
            ),

          if (comic != null && _totalPages > 0)
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: IgnorePointer(
                ignoring: !_showControls,
                child: AnimatedOpacity(
                  opacity: _showControls ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 180),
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
                        child: Directionality(
                          textDirection:
                              (_isRtl && !isPdf && mode != ReaderMode.webtoon)
                                  ? TextDirection.rtl
                                  : TextDirection.ltr,
                          child: Slider(
                            value: _currentPage.clamp(1, _totalPages).toDouble(),
                            min: 1,
                            max: _totalPages.toDouble(),
                            divisions: _totalPages > 1 ? _totalPages - 1 : null,
                            onChanged: (val) => _jumpToPage(val.round(), mode),
                            onChangeEnd: (_) => _persistProgress(),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
                ),
              ),
            ),
        ],
        ),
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
          const SizedBox(height: 16),
          _ChapterEndCommentsPreview(capituloId: _capituloId),
        ],
      ),
    );
  }

  Widget _buildCbzView(LazyCbzBook book, ReaderMode mode) {
    if (mode == ReaderMode.webtoon) {
      return GestureDetector(
        onTap: () => _setControlsVisible(!_showControls),
        child: InteractiveViewer(
          minScale: 1.0,
          maxScale: 3.0,
          onInteractionEnd: (_) {
            final zoomed =
                _webtoonTransform.value.getMaxScaleOnAxis() > 1.05;
            if (zoomed != _webtoonZoomed) {
              setState(() => _webtoonZoomed = zoomed);
            }
          },
          transformationController: _webtoonTransform,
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
                fullResolution: _webtoonZoomed,
              );
            },
          ),
        ),
      );
    }

    if (mode == ReaderMode.doublePage) {
      final spreadCount = (book.pageCount / 2).ceil();
      return PageView.builder(
        key: PageStorageKey('double_$_capituloId'),
        controller: _doublePageController,
        reverse: _isRtl,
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
          final firstPage = Expanded(
            child: _LazyCbzImage(
              book: book,
              index: leftIdx,
              fit: BoxFit.contain,
              fullResolution: _isZoomed,
            ),
          );
          final secondPage = rightIdx < book.pageCount
              ? Expanded(
                  child: _LazyCbzImage(
                    book: book,
                    index: rightIdx,
                    fit: BoxFit.contain,
                    fullResolution: _isZoomed,
                  ),
                )
              : const Spacer();
          return _FocalZoomContainer(
            onSingleTap: () => setState(() => _showControls = !_showControls),
            onZoomChanged: (z) {
              if (_isZoomed != z) setState(() => _isZoomed = z);
            },
            child: Row(
              children: _isRtl
                  ? [secondPage, firstPage]
                  : [firstPage, secondPage],
            ),
          );
        },
      );
    }

    List<_VirtualPage> virtualPages = List.generate(
      book.pageCount,
      (i) => (pageIdx: i, half: null),
    );
    if (_splitDoublePages) {
      final expanded = <_VirtualPage>[];
      for (var i = 0; i < book.pageCount; i++) {
        if (_landscapePages[i] == true) {
          expanded.add((pageIdx: i, half: _isRtl ? 1 : 0));
          expanded.add((pageIdx: i, half: _isRtl ? 0 : 1));
        } else {
          expanded.add((pageIdx: i, half: null));
        }
      }
      virtualPages = expanded;
    }

    return PageView.builder(
      controller: _pageController,
      reverse: _isRtl,
      allowImplicitScrolling: true,
      physics: _isZoomed
          ? const NeverScrollableScrollPhysics()
          : const PageScrollPhysics(),
      itemCount: virtualPages.length,
      onPageChanged: (idx) {
        final v = virtualPages[idx];
        setState(() {
          _currentPage = v.pageIdx + 1;
          _isZoomed = false;
        });
        _persistProgress();
      },
      itemBuilder: (context, index) {
        final v = virtualPages[index];
        return _FocalZoomContainer(
          onTapPosition: (dx, width) => _handleTapZone(dx, width, mode),
          onZoomChanged: (z) {
            if (_isZoomed != z) setState(() => _isZoomed = z);
          },
          child: Center(
            child: _LazyCbzImage(
              book: book,
              index: v.pageIdx,
              fit: BoxFit.contain,
              splitHalf: v.half,
              fullResolution: _isZoomed && v.pageIdx == _currentPage - 1,
              onDimensions: _splitDoublePages
                  ? (w, h) {
                      final isLand = w > h * 1.15;
                      if (_landscapePages[v.pageIdx] != isLand) {
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (mounted) {
                            setState(() => _landscapePages[v.pageIdx] = isLand);
                          }
                        });
                      }
                    }
                  : null,
            ),
          ),
        );
      },
    );
  }

  void _handleTapZone(double dx, double width, ReaderMode mode) {
    if (!_tapZonesEnabled || width <= 0 || mode == ReaderMode.webtoon) {
      _setControlsVisible(!_showControls);
      return;
    }
    final ratio = dx / width;
    if (ratio < 0.28) {
      _stepPage(_isRtl ? 1 : -1, mode);
    } else if (ratio > 0.72) {
      _stepPage(_isRtl ? -1 : 1, mode);
    } else {
      _setControlsVisible(!_showControls);
    }
  }

  void _stepPage(int delta, ReaderMode mode) {
    if (_comic is PdfComic) {
      if (delta > 0) {
        _pdfController.nextPage();
      } else {
        _pdfController.previousPage();
      }
      return;
    }
    if (mode == ReaderMode.doublePage) {
      final ctrl = _doublePageController;
      if (ctrl == null || !ctrl.hasClients) return;
      final next = (ctrl.page?.round() ?? 0) + delta;
      final maxPage = ((_totalPages / 2).ceil() - 1).clamp(0, 9999);
      if (next >= 0 && next <= maxPage) {
        ctrl.animateToPage(
          next,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
      return;
    }
    if (mode == ReaderMode.single) {
      final ctrl = _pageController;
      if (ctrl == null || !ctrl.hasClients) return;
      final next = (ctrl.page?.round() ?? 0) + delta;
      if (next >= 0) {
        ctrl.animateToPage(
          next,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    }
  }

  void _showThumbnailsSheet(LazyCbzBook book, ReaderMode mode) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.grey[900],
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.65,
        maxChildSize: 0.9,
        builder: (_, scrollCtrl) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: Text(
                'Páginas (${book.pageCount})',
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                ),
              ),
            ),
            Expanded(
              child: GridView.builder(
                controller: scrollCtrl,
                padding: const EdgeInsets.all(12),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                  childAspectRatio: 0.68,
                ),
                itemCount: book.pageCount,
                itemBuilder: (_, idx) {
                  final pageNum = idx + 1;
                  final isCurrent = pageNum == _currentPage;
                  return InkWell(
                    onTap: () {
                      Navigator.pop(ctx);
                      _jumpToPage(pageNum, mode);
                    },
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: isCurrent
                              ? Theme.of(context).colorScheme.primary
                              : Colors.white24,
                          width: isCurrent ? 2.5 : 1,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          _LazyCbzImage(
                            book: book,
                            index: idx,
                            fit: BoxFit.cover,
                            cacheWidth: 220,
                          ),
                          Positioned(
                            bottom: 4,
                            right: 4,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: Colors.black87,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                '$pageNum',
                                style: const TextStyle(
                                    color: Colors.white, fontSize: 11),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showReaderSettingsSheet(ReaderMode mode, bool isPdf) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.grey[900],
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Configurações do Leitor',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 12),
                SegmentedButton<ReaderMode>(
                  segments: [
                    const ButtonSegment(
                      value: ReaderMode.single,
                      label: Text('Única'),
                      icon: Icon(Icons.crop_portrait_rounded, size: 16),
                    ),
                    if (!isPdf)
                      const ButtonSegment(
                        value: ReaderMode.doublePage,
                        label: Text('Dupla'),
                        icon: Icon(Icons.menu_book_rounded, size: 16),
                      ),
                    const ButtonSegment(
                      value: ReaderMode.webtoon,
                      label: Text('Webtoon'),
                      icon: Icon(Icons.view_day_rounded, size: 16),
                    ),
                  ],
                  selected: {_effectiveMode(context)},
                  onSelectionChanged: (s) {
                    final m = s.first;
                    setState(() {
                      _modeOverride = m;
                      _isZoomed = false;
                    });
                    setSheetState(() {});
                    _savePreferredMode(m);
                  },
                ),
                const SizedBox(height: 8),
                if (!isPdf && _effectiveMode(context) != ReaderMode.webtoon)
                  SwitchListTile(
                    title: const Text('Leitura Direita → Esquerda (Mangá)',
                        style: TextStyle(color: Colors.white)),
                    value: _isRtl,
                    onChanged: (v) {
                      setState(() => _isRtl = v);
                      setSheetState(() {});
                      _savePreferredRtl(v);
                    },
                  ),
                if (mode != ReaderMode.webtoon)
                  SwitchListTile(
                    title: const Text('Toque nas laterais para virar página',
                        style: TextStyle(color: Colors.white)),
                    value: _tapZonesEnabled,
                    onChanged: (v) async {
                      setState(() => _tapZonesEnabled = v);
                      setSheetState(() {});
                      final prefs = await SharedPreferences.getInstance();
                      await prefs.setBool(_tapZonesPrefsKey, v);
                    },
                  ),
                if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
                  SwitchListTile(
                    title: const Text('Botões de volume viram páginas',
                        style: TextStyle(color: Colors.white)),
                    value: _volumeKeysEnabled,
                    onChanged: (v) async {
                      setState(() => _volumeKeysEnabled = v);
                      setSheetState(() {});
                      _applyPlatformReaderFlags();
                      final prefs = await SharedPreferences.getInstance();
                      await prefs.setBool(_volumeKeysPrefsKey, v);
                    },
                  ),
                if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
                  SwitchListTile(
                    title: const Text('Manter tela ligada',
                        style: TextStyle(color: Colors.white)),
                    subtitle: const Text('Pode apagar após 5 min sem toque',
                        style: TextStyle(color: Colors.white54)),
                    value: _keepScreenOn,
                    onChanged: (v) async {
                      setState(() => _keepScreenOn = v);
                      setSheetState(() {});
                      _applyPlatformReaderFlags();
                      final prefs = await SharedPreferences.getInstance();
                      await prefs.setBool(_keepScreenOnPrefsKey, v);
                    },
                  ),
                if (!isPdf && mode == ReaderMode.single)
                  SwitchListTile(
                    title: const Text('Dividir página dupla automaticamente',
                        style: TextStyle(color: Colors.white)),
                    value: _splitDoublePages,
                    onChanged: (v) async {
                      setState(() => _splitDoublePages = v);
                      setSheetState(() {});
                      final prefs = await SharedPreferences.getInstance();
                      await prefs.setBool(_splitDoublePrefsKey, v);
                    },
                  ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      const Text('Filtro noturno',
                          style: TextStyle(color: Colors.white)),
                      Expanded(
                        child: Slider(
                          value: _dimmerOpacity,
                          min: 0.0,
                          max: 0.75,
                          onChanged: (v) {
                            setState(() => _dimmerOpacity = v);
                            setSheetState(() {});
                          },
                          onChangeEnd: (v) async {
                            final prefs = await SharedPreferences.getInstance();
                            await prefs.setDouble(_dimmerPrefsKey, v);
                          },
                        ),
                      ),
                      Text(
                        '${(_dimmerOpacity * 100).round()}%',
                        style: const TextStyle(color: Colors.white70),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          Navigator.pop(ctx);
                          _sharePageToChat();
                        },
                        icon: const Icon(Icons.share_rounded, size: 18),
                        label: const Text('Compartilhar pág.'),
                      ),
                    ),
                    if (_bookmarks.isNotEmpty) ...[
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () {
                            Navigator.pop(ctx);
                            _showBookmarksSheet(mode);
                          },
                          icon: const Icon(Icons.bookmarks_outlined, size: 18),
                          label: Text('Marcadores (${_bookmarks.length})'),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _sharePageToChat() async {
    final client = Supabase.instance.client;
    final userId = client.auth.currentUser?.id;
    if (userId == null) return;

    final memberships = await client
        .from('chat_membros')
        .select('grupo_id, chat_grupos!inner(id, nome, is_dm)')
        .eq('usuario_id', userId);
    if (!mounted) return;

    final groups = (memberships as List<dynamic>)
        .map((r) => Map<String, dynamic>.from(r['chat_grupos'] as Map))
        .toList();

    if (groups.isEmpty) {
      // Ainda permite publicar no Feed mesmo sem participar de chats
    }

    final noteCtrl = TextEditingController();
    var spoiler = false;
    final selectedGroup = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Compartilhar página $_currentPage',
                  style: Theme.of(ctx).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: noteCtrl,
                  decoration: const InputDecoration(
                    hintText: 'Comentário opcional...',
                    border: OutlineInputBorder(),
                  ),
                ),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: spoiler,
                  title: const Text('Marcar como spoiler (para o Feed)'),
                  onChanged: (v) => setSheetState(() => spoiler = v ?? false),
                ),
                FilledButton.icon(
                  onPressed: () => Navigator.pop(ctx, {'_toFeed': true}),
                  icon: const Icon(Icons.dynamic_feed_rounded),
                  label: const Text('Publicar momento no Feed'),
                ),
                if (groups.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Flexible(
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: groups.length,
                      itemBuilder: (_, i) {
                        final g = groups[i];
                        return ListTile(
                          leading: Icon(
                            (g['is_dm'] == true)
                                ? Icons.person_rounded
                                : Icons.forum_rounded,
                          ),
                          title: Text((g['nome'] as String?) ?? 'Chat'),
                          onTap: () => Navigator.pop(ctx, g),
                        );
                      },
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );

    if (selectedGroup == null || !mounted) return;
    final texto = noteCtrl.text.trim();
    if (selectedGroup['_toFeed'] == true) {
      await client.from('feed_posts').insert({
        'usuario_id': userId,
        'tipo': 'momento',
        'texto': texto,
        'saga_id': widget.capitulo['saga_id'],
        'capitulo_id': _capituloId,
        'pagina': _currentPage,
        'contem_spoiler': spoiler,
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Momento publicado no Feed!')),
        );
      }
      return;
    }
    await client.from('chat_mensagens').insert({
      'grupo_id': selectedGroup['id'],
      'usuario_id': userId,
      'texto': texto.isEmpty ? null : texto,
      'saga_id': widget.capitulo['saga_id'],
      'capitulo_id': _capituloId,
      'pagina': _currentPage,
    });
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Página compartilhada no chat!')),
      );
    }
  }
}

class _ChapterEndCommentsPreview extends StatefulWidget {
  const _ChapterEndCommentsPreview({required this.capituloId});

  final String capituloId;

  @override
  State<_ChapterEndCommentsPreview> createState() =>
      _ChapterEndCommentsPreviewState();
}

class _ChapterEndCommentsPreviewState
    extends State<_ChapterEndCommentsPreview> {
  final _client = Supabase.instance.client;
  final _ctrl = TextEditingController();
  late Future<List<Map<String, dynamic>>> _future;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _future = _loadTopComments();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<List<Map<String, dynamic>>> _loadTopComments() async {
    try {
      final rows = await _client
          .from('comentarios')
          .select('id, texto, contem_spoiler, perfis!comentarios_usuario_id_fkey(nome)')
          .eq('capitulo_id', widget.capituloId)
          .isFilter('parent_id', null)
          .order('criado_em', ascending: false)
          .limit(2);
      return (rows as List<dynamic>)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> _sendQuickComment() async {
    final text = _ctrl.text.trim();
    final uid = _client.auth.currentUser?.id;
    if (text.isEmpty || uid == null || _sending) return;
    setState(() => _sending = true);
    try {
      await _client.from('comentarios').insert({
        'usuario_id': uid,
        'capitulo_id': widget.capituloId,
        'texto': text,
        'contem_spoiler': false,
      });
      _ctrl.clear();
      if (mounted) setState(() => _future = _loadTopComments());
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FutureBuilder<List<Map<String, dynamic>>>(
          future: _future,
          builder: (_, snap) {
            final items = snap.data ?? const [];
            if (items.isEmpty) return const SizedBox.shrink();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Comentários recentes',
                  style: TextStyle(color: Colors.white70, fontSize: 12),
                ),
                const SizedBox(height: 6),
                ...items.map((c) {
                  final autor =
                      ((c['perfis'] as Map?)?['nome'] as String?) ?? 'Membro';
                  final isSpoiler = c['contem_spoiler'] == true;
                  return Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 6),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      isSpoiler
                          ? '$autor: [Spoiler oculto]'
                          : '$autor: ${c['texto']}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style:
                          const TextStyle(color: Colors.white, fontSize: 12),
                    ),
                  );
                }),
              ],
            );
          },
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _ctrl,
                style: const TextStyle(color: Colors.white, fontSize: 13),
                decoration: InputDecoration(
                  hintText: 'Comentar este capítulo...',
                  hintStyle: const TextStyle(color: Colors.white54),
                  isDense: true,
                  filled: true,
                  fillColor: Colors.white.withValues(alpha: 0.08),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filled(
              onPressed: _sending ? null : _sendQuickComment,
              icon: const Icon(Icons.send_rounded, size: 18),
            ),
          ],
        ),
      ],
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
    this.cacheWidth,
    this.fullResolution = false,
    this.splitHalf,
    this.onDimensions,
  });

  final LazyCbzBook book;
  final int index;
  final BoxFit fit;
  final double? placeholderHeight;
  final int? cacheWidth;

  /// Com zoom, decodifica a imagem inteira em vez de ajustá-la à tela.
  final bool fullResolution;
  final int? splitHalf;
  final void Function(int width, int height)? onDimensions;

  @override
  State<_LazyCbzImage> createState() => _LazyCbzImageState();
}

class _LazyCbzImageState extends State<_LazyCbzImage> {
  late Future<Uint8List> _future;
  bool _reportedDims = false;

  @override
  void initState() {
    super.initState();
    _future = widget.book.getPage(widget.index);
  }

  @override
  void didUpdateWidget(covariant _LazyCbzImage oldWidget) {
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
    final width = widget.cacheWidth;
    if (width != null) return ResizeImage(memory, width: width);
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
      gaplessPlayback: true,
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
        return _buildImage(bytes);
      },
    );
  }
}

/// Container com pinch-to-zoom e duplo toque que amplia exatamente no ponto tocado.
class _FocalZoomContainer extends StatefulWidget {
  const _FocalZoomContainer({
    required this.child,
    this.onSingleTap,
    this.onTapPosition,
    required this.onZoomChanged,
  });

  final Widget child;
  final VoidCallback? onSingleTap;
  final void Function(double dx, double width)? onTapPosition;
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
      onTapUp: (details) {
        final cb = widget.onTapPosition;
        if (cb != null) {
          cb(details.localPosition.dx, context.size?.width ?? 0);
        } else {
          widget.onSingleTap?.call();
        }
      },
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
