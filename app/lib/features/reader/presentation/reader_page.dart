import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:syncfusion_flutter_pdfviewer/pdfviewer.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/services/network_info.dart';
import '../data/comic_reader_service.dart';
import 'chapter_comments_sheet.dart';
import 'edge_pull_layer.dart';
import 'end_of_edition.dart';
import 'fullscreen_stub.dart' if (dart.library.js_interop) 'fullscreen_web.dart';
import 'pdf_viewer_builder_stub.dart'
    if (dart.library.io) 'pdf_viewer_builder_io.dart' as pdf_builder;
import 'reader_controls.dart';
import 'reader_page_image.dart';
import 'reader_page_status.dart';
import 'reader_sheets.dart';
import 'webtoon_view.dart';

typedef _VirtualPage = ({int pageIdx, int? half});

/// Leitor profissional de quadrinhos: CBZ/ZIP (sob demanda) e PDF (pdfrx).
class ReaderPage extends StatefulWidget {
  const ReaderPage({
    super.key,
    required this.capitulo,
    this.nextCapitulo,
    this.fila,
    this.initialPage,
    @visibleForTesting this.service,
  });

  final Map<String, dynamic> capitulo;
  final Map<String, dynamic>? nextCapitulo;

  /// Sequência de um guia de leitura. Quando presente, define o próximo capítulo.
  final List<Map<String, dynamic>>? fila;
  final ComicReaderService? service;
  final int? initialPage;

  @override
  State<ReaderPage> createState() => _ReaderPageState();
}

/// Capítulo que vem depois de [capituloId] na [fila], ou nulo no fim dela.
@visibleForTesting
Map<String, dynamic>? nextInQueue(
  List<Map<String, dynamic>> fila,
  String capituloId,
) {
  final index = fila.indexWhere((c) => c['id'] == capituloId);
  if (index < 0 || index + 1 >= fila.length) return null;
  return fila[index + 1];
}

/// Página inicial que significa "a última", seja qual for o total.
const _lastPage = 1 << 30;

class _ReaderPageState extends State<ReaderPage> {
  late final _service = widget.service ?? ComicReaderService();
  final _pdfController = PdfViewerController();
  final _webtoonTransform = TransformationController();
  bool _webtoonZoomed = false;
  final _webtoonKey = GlobalKey<WebtoonViewState>();
  PageController? _pageController;
  PageController? _doublePageController;

  Widget? _cachedPdfWidget;
  ReaderMode? _cachedPdfMode;
  bool _pdfInitialJumped = false;

  LoadedComic? _comic;
  Map<String, dynamic>? _resolvedNextCapitulo;
  Map<String, dynamic>? _previousCapitulo;

  /// Quanto a pessoa puxou além da primeira (negativo) ou da última página.
  final _edgePull = ValueNotifier<double>(0);
  static const _edgePullThreshold = 90.0;
  bool _startedAtFirst = false;
  bool _startedAtLast = false;

  String? _error;
  double _progress = 0;
  int _currentPage = 1; // 1-indexed
  int _totalPages = 0;

  // Modo e sentido: o valor da saga vale mais que o geral.
  static const _modePrefsKey = 'reader_preferred_mode';
  static const _rtlPrefsKey = 'reader_preferred_rtl';
  static const _sagaModePrefix = 'reader_saga_mode_';
  static const _sagaDirectionPrefix = 'reader_saga_direction_';
  static const _tapZonesPrefsKey = 'reader_tap_zones';
  static const _volumeKeysPrefsKey = 'reader_volume_keys';
  static const _keepScreenOnPrefsKey = 'reader_keep_screen_on';
  static const _dimmerPrefsKey = 'reader_dimmer';
  static const _splitDoublePrefsKey = 'reader_split_double';

  static const _readerChannel =
      MethodChannel('com.ezftech.leitor_quadrinhos/reader');
  static const _volumeChannel =
      EventChannel('com.ezftech.leitor_quadrinhos/volume_keys');

  /// Nome e tipo das sagas já vistas, para a próxima edição abrir sem espera.
  static final Map<String, Map<String, dynamic>> _sagaCache = {};
  late Map<String, dynamic>? _saga = _sagaCache[_sagaId] ??
      (widget.capitulo['sagas'] as Map?)?.cast<String, dynamic>();

  bool _showControls = true;
  bool _isZoomed = false;

  /// A página fica entre as barras quando elas estão à mostra. Com zoom, esse
  /// espaço não muda, para a imagem não sair de baixo do dedo.
  bool _insetPage = true;
  bool _showEnd = false;
  bool _nextOffline = false;

  /// Logo após abrir pela internet, enquanto as próximas páginas não chegam.
  bool _opening = false;
  Timer? _openingTimer;
  bool _prefetchedNext = false;

  /// Sem toque por este tempo, a tela volta a poder apagar sozinha.
  static const _screenIdleLimit = Duration(minutes: 5);

  /// Leitor em uso: ao ir direto para o próximo capítulo, o anterior é
  /// descartado depois e não pode desligar a tela e os botões do novo.
  static _ReaderPageState? _active;
  Timer? _screenIdleTimer;
  bool _screenHeld = false;
  bool _finished = false;
  bool _isProgrammaticJump = false;
  int? _pdfJumpTarget;
  bool _tallPages = false;
  ReaderMode? _controllersMode;
  DateTime _lastWheelEvent = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastWheelTurn = DateTime.fromMillisecondsSinceEpoch(0);
  ReaderMode? _modeOverride;
  ReaderDirection _direction = ReaderDirection.automatic;
  late final Future<void> _prefsReady;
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
  String? get _sagaId => widget.capitulo['saga_id'] as String?;
  String? get _sagaTitle => _saga?['titulo'] as String?;
  String get _edition => editionLabel(widget.capitulo, withTitle: true);

  bool get _isRtl => switch (_direction) {
        ReaderDirection.western => false,
        ReaderDirection.manga => true,
        ReaderDirection.automatic => _isManga,
      };

  bool get _isManga {
    final personagem = _saga?['personagens'] as Map?;
    return (personagem?['editoras'] as Map?)?['tipo'] == 'manga';
  }

  @override
  void initState() {
    super.initState();
    _active = this;
    _resolvedNextCapitulo = widget.fila == null
        ? widget.nextCapitulo
        : nextInQueue(widget.fila!, _capituloId);
    if (widget.fila != null) {
      _previousCapitulo =
          nextInQueue(widget.fila!.reversed.toList(), _capituloId);
    }
    _prefsReady = _loadPreferences();
    _load();
  }

  Future<void> _loadPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    final rtl = prefs.getBool(_rtlPrefsKey);
    final sagaMode = prefs.getString('$_sagaModePrefix$_sagaId');
    final sagaDirection = prefs.getString('$_sagaDirectionPrefix$_sagaId');
    final mode = sagaMode ?? prefs.getString(_modePrefsKey);
    final tapZones = prefs.getBool(_tapZonesPrefsKey);
    final volumeKeys = prefs.getBool(_volumeKeysPrefsKey);
    final keepOn = prefs.getBool(_keepScreenOnPrefsKey);
    final dimmer = prefs.getDouble(_dimmerPrefsKey);
    final splitDouble = prefs.getBool(_splitDoublePrefsKey);

    if (mounted) {
      setState(() {
        _modeOverride = ReaderMode.values.asNameMap()[mode];
        _direction = ReaderDirection.values.asNameMap()[sagaDirection] ??
            switch (rtl) {
              null => ReaderDirection.automatic,
              true => ReaderDirection.manga,
              false => ReaderDirection.western,
            };
        if (tapZones != null) _tapZonesEnabled = tapZones;
        if (volumeKeys != null) _volumeKeysEnabled = volumeKeys;
        if (keepOn != null) _keepScreenOn = keepOn;
        if (dimmer != null) _dimmerOpacity = dimmer.clamp(0.0, 0.8);
        if (splitDouble != null) _splitDoublePages = splitDouble;
      });
    }
    _applyPlatformReaderFlags();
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

  Future<void> _setMode(ReaderMode mode) async {
    setState(() {
      _modeOverride = mode;
      _isZoomed = false;
    });
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _sagaId == null ? _modePrefsKey : '$_sagaModePrefix$_sagaId',
      mode.name,
    );
  }

  Future<void> _setDirection(ReaderDirection direction) async {
    setState(() => _direction = direction);
    if (_sagaId == null) return _saveGlobalDirection();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('$_sagaDirectionPrefix$_sagaId', direction.name);
  }

  Future<void> _saveGlobalDirection() async {
    final prefs = await SharedPreferences.getInstance();
    if (_direction == ReaderDirection.automatic) {
      await prefs.remove(_rtlPrefsKey);
    } else {
      await prefs.setBool(_rtlPrefsKey, _direction == ReaderDirection.manga);
    }
  }

  /// Leva modo e sentido desta saga para todas, no lugar dos ajustes próprios.
  Future<void> _useSettingsEverywhere() async {
    final prefs = await SharedPreferences.getInstance();
    for (final key in prefs.getKeys().toList()) {
      if (key.startsWith(_sagaModePrefix) ||
          key.startsWith(_sagaDirectionPrefix)) {
        await prefs.remove(key);
      }
    }
    final mode = _modeOverride;
    if (mode == null) {
      await prefs.remove(_modePrefsKey);
    } else {
      await prefs.setString(_modePrefsKey, mode.name);
    }
    await _saveGlobalDirection();
    _showMessage('Ajustes valendo para todas as sagas.');
  }

  void _showMessage(String text, {SnackBarAction? action}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            text,
            style: const TextStyle(color: AppTheme.textPrimary),
          ),
          action: action,
          actionOverflowThreshold: 0.5,
          backgroundColor: AppTheme.surfaceElevated,
          behavior: SnackBarBehavior.floating,
          // Acima dos controles, que ficam embaixo.
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 132),
          duration: const Duration(seconds: 3),
          persist: false,
        ),
      );
  }

  /// Nome e tipo (HQ ou mangá) da saga; o tipo define o sentido automático.
  Future<void> _loadSaga() async {
    final sagaId = _sagaId;
    if (sagaId == null || _sagaCache.containsKey(sagaId)) return;
    try {
      final row = await Supabase.instance.client
          .from('sagas')
          .select('titulo, personagens(editoras(tipo))')
          .eq('id', sagaId)
          .maybeSingle();
      if (row == null) return;
      _sagaCache[sagaId] = row;
      if (mounted) setState(() => _saga = row);
    } catch (_) {
      // Sem conexão, vale o que foi guardado com o capítulo.
    }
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
    _openingTimer?.cancel();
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
    _edgePull.dispose();
    _pageController?.dispose();
    _doublePageController?.dispose();
    _webtoonTransform.dispose();
    if (_comic case CbzComic(:final book)) book.close();
    super.dispose();
  }

  Future<void> _load() async {
    final sagaReady = _loadSaga();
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
      await _prefsReady;
      if (!mounted) {
        if (comic case CbzComic(:final book)) book.close();
        return;
      }
      unawaited(_rememberOffline(sagaReady));

      switch (comic) {
        case CbzComic(:final book):
          if (book.pageCount == 0) {
            setState(() => _error = 'Nenhuma imagem encontrada neste arquivo.');
            return;
          }
          final initial = _initialPage(savedPage, book.pageCount);
          Uint8List? firstPage;
          try {
            firstPage = await book.getPage(initial - 1);
          } catch (_) {
            // A própria página mostra o erro e oferece tentar de novo.
          }
          // Pela internet, a primeira página aparece sem esperar pela amostra.
          var tallPages = false;
          if (_modeOverride == null) {
            tallPages = firstPage != null && await _isTall(firstPage) ||
                !book.isRemote && await _hasTallPages(book, initial);
          }
          if (!mounted) {
            book.close();
            return;
          }
          setState(() {
            _comic = comic;
            _tallPages = tallPages;
            _currentPage = initial;
            _totalPages = book.pageCount;
            _bookmarks = bookmarks;
          });
          if (book.isRemote && firstPage != null) {
            _watchOpening(book);
            if (!tallPages && _modeOverride == null) {
              unawaited(_hasTallPages(book, initial).then((tall) {
                if (tall && mounted) setState(() => _tallPages = true);
              }));
            }
          }
        case PdfComic():
          setState(() {
            _comic = comic;
            _currentPage = widget.initialPage ?? savedPage;
            _bookmarks = bookmarks;
          });
      }

      var next = _resolvedNextCapitulo;
      if (next == null && widget.fila == null) {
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
      _loadPreviousChapter();
      _maybePrefetchNext();
    } catch (e) {
      // Com a edição já na tela, falhar ao procurar a próxima não a esconde.
      if (mounted && _comic == null) {
        setState(() => _error = '$e'.replaceFirst('Exception: ', ''));
      }
    }
  }

  /// Guarda os dados do capítulo já, e os da saga quando a rede responder.
  Future<void> _rememberOffline(Future<void> sagaReady) async {
    await _service.rememberOffline(widget.capitulo);
    await sagaReady;
    if (_saga == null) return;
    await _service.rememberOffline({...widget.capitulo, 'sagas': _saga});
  }

  /// Mostra a chegada das próximas páginas até dar para virar sem esperar.
  void _watchOpening(ComicBook book) {
    final start = _currentPage;
    bool arrived() {
      for (var i = start; i < start + 2 && i < book.pageCount; i++) {
        if (book.getCachedPage(i) == null) return false;
      }
      return true;
    }

    if (arrived()) return;
    setState(() => _opening = true);
    _openingTimer = Timer.periodic(const Duration(milliseconds: 250), (timer) {
      if (arrived() || _currentPage != start || timer.tick > 40) {
        timer.cancel();
        _opening = false;
      }
      setState(() {});
    });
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

  Future<void> _loadPreviousChapter() async {
    final sagaId = widget.capitulo['saga_id'] as String?;
    final numero = widget.capitulo['numero'];
    if (widget.fila != null || sagaId == null || numero == null) return;
    try {
      final row = await Supabase.instance.client
          .from('capitulos')
          .select()
          .eq('saga_id', sagaId)
          .lt('numero', numero)
          .order('numero', ascending: false)
          .limit(1)
          .maybeSingle();
      if (row != null && mounted) {
        setState(() => _previousCapitulo = Map<String, dynamic>.from(row));
      }
    } catch (_) {
      // Sem conexão, só não há atalho para o capítulo anterior.
    }
  }

  /// Um capítulo salvo na última página recomeça do início ao ser reaberto.
  int _initialPage(int savedPage, int total) {
    final requested = widget.initialPage;
    if (requested != null) return requested.clamp(1, total);
    return savedPage >= total ? 1 : savedPage.clamp(1, total);
  }

  /// Tiras verticais (webtoon/manhwa) são bem mais altas que uma página comum.
  Future<bool> _hasTallPages(ComicBook book, int initial) async {
    try {
      // Pela internet, usa a página seguinte, que seria buscada de todo modo.
      final sample = book.isRemote
          ? initial.clamp(0, book.pageCount - 1)
          : book.pageCount ~/ 2;
      final bytes = await book.getPage(sample);
      return await _isTall(bytes);
    } catch (_) {
      return false;
    }
  }

  Future<bool> _isTall(Uint8List bytes) async {
    try {
      final completer = Completer<ui.Image>();
      ui.decodeImageFromList(bytes, completer.complete);
      final image = await completer.future.timeout(const Duration(seconds: 3));
      final tall = image.height >= image.width * 1.8;
      image.dispose();
      return tall;
    } catch (_) {
      return false;
    }
  }

  void _persistProgress() {
    if (_totalPages <= 0) return;
    _service.saveProgress(
      capituloId: _capituloId,
      paginaAtual: _currentPage,
      totalPaginas: _totalPages,
      // Só ler até o fim conclui; um salto para a última página, não.
      concluido: _finished,
    );
    if (mounted) _maybePrefetchNext();
  }

  /// Marca como lido. Só é chamado quando a pessoa chega ao fim lendo,
  /// nunca por um salto da barra, da grade ou de um marcador.
  void _completeChapter({bool showEnd = true}) {
    if (_totalPages <= 0) return;
    if (!_finished) {
      _finished = true;
      _currentPage = _totalPages;
      _persistProgress();
    }
    if (!showEnd) return;
    setState(() => _showEnd = true);
    _checkNextOffline();
  }

  Future<void> _checkNextOffline() async {
    final id = _resolvedNextCapitulo?['id'] as String?;
    if (id == null) return;
    try {
      final offline = await _service.isDownloadedOffline(id);
      if (mounted) setState(() => _nextOffline = offline);
    } catch (_) {
      // Sem a resposta, a tela só deixa de mostrar o aviso.
    }
  }

  void _onPageTurned() {
    if (!_isProgrammaticJump && _currentPage >= _totalPages) {
      // Sem aviso aqui: ele cobriria a última página antes de ser lida.
      _completeChapter(showEnd: false);
    } else {
      _persistProgress();
    }
  }

  void _openNextChapter(Map<String, dynamic> next) {
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => ReaderPage(capitulo: next, fila: widget.fila),
      ),
    );
  }

  /// Volta para a última página do capítulo anterior, como em uma leitura contínua.
  void _openPreviousChapter(Map<String, dynamic> previous) {
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => ReaderPage(
          capitulo: previous,
          fila: widget.fila,
          initialPage: _lastPage,
        ),
      ),
    );
  }

  /// Só conta o arraste que já começou na borda. Na leitura contínua, o embalo
  /// de chegar ao fim abriria a próxima edição sem a pessoa querer.
  void _setEdgePull(double value) {
    _edgePull.value =
        (value > 0 ? _startedAtLast : _startedAtFirst) ? value : 0;
  }

  bool _onEdgeScroll(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    if (notification is ScrollStartNotification) {
      _edgePull.value = 0;
      _startedAtFirst = notification.metrics.extentBefore < 1;
      _startedAtLast = notification.metrics.extentAfter < 1;
    } else if (notification is OverscrollNotification &&
        notification.dragDetails != null) {
      _setEdgePull(_edgePull.value + notification.overscroll);
    } else if (notification is ScrollUpdateNotification) {
      final metrics = notification.metrics;
      if (notification.dragDetails != null) {
        // Com rolagem elástica (iOS), o excesso aparece na própria posição.
        _setEdgePull(
          metrics.outOfRange
              ? metrics.pixels -
                  metrics.pixels
                      .clamp(metrics.minScrollExtent, metrics.maxScrollExtent)
              : 0,
        );
      }
    } else if (notification is ScrollEndNotification) {
      final pull = _edgePull.value;
      final released = pull.abs() >= _edgePullThreshold;
      final target = pull > 0 ? _resolvedNextCapitulo : _previousCapitulo;
      // Ao abrir a edição vizinha, a página fica afastada até ela entrar.
      if (!released || target == null) _edgePull.value = 0;
      if (released) _onEdgePulled(forward: pull > 0);
    }
    return false;
  }

  void _onEdgePulled({required bool forward}) {
    final target = forward ? _resolvedNextCapitulo : _previousCapitulo;
    if (forward) {
      _completeChapter(showEnd: target == null);
    }
    if (target == null) return;
    // Não espera o próximo quadro: com a página parada, ele não viria.
    scheduleMicrotask(() {
      if (!mounted) return;
      forward ? _openNextChapter(target) : _openPreviousChapter(target);
    });
  }

  /// Páginas à mostra: uma, ou duas na página dupla.
  List<int> _visiblePages(ReaderMode mode) {
    if (mode != ReaderMode.doublePage || _comic is! CbzComic) {
      return [_currentPage];
    }
    return [
      for (final i in _spreadPages(_currentPage ~/ 2, _totalPages)) i + 1,
    ];
  }

  Future<void> _toggleBookmark(ReaderMode mode) async {
    final marked = _visiblePages(mode).where(_bookmarks.contains).toList();
    final page = _currentPage;
    final uid = Supabase.instance.client.auth.currentUser?.id;
    var updated = _bookmarks;
    for (final p in marked.isEmpty ? [page] : marked) {
      updated = await _service.toggleBookmark(_capituloId, p);
    }
    if (mounted) setState(() => _bookmarks = updated);
    if (marked.isEmpty) {
      _showMessage(
        'Página $page marcada.',
        action: uid == null
            ? null
            : SnackBarAction(
                label: 'Adicionar nota',
                textColor: AppTheme.textPrimary,
                onPressed: () => _editBookmarkNote(page),
              ),
      );
    }
    if (uid == null) return;
    try {
      if (marked.isEmpty) {
        await _saveBookmark(uid, page, '');
      } else {
        await Supabase.instance.client
            .from('marcadores_leitura')
            .delete()
            .eq('usuario_id', uid)
            .eq('capitulo_id', _capituloId)
            .inFilter('pagina', marked);
      }
    } catch (_) {
      // Sem conexão, a marcação continua guardada neste aparelho.
    }
  }

  Future<void> _saveBookmark(String uid, int page, String nota) =>
      Supabase.instance.client.from('marcadores_leitura').upsert(
        {
          'usuario_id': uid,
          'capitulo_id': _capituloId,
          'pagina': page,
          'nota': nota,
        },
        onConflict: 'usuario_id,capitulo_id,pagina',
      );

  Future<void> _editBookmarkNote(int page) async {
    final uid = Supabase.instance.client.auth.currentUser?.id;
    if (uid == null || !mounted) return;
    var note = '';
    final save = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Nota da página $page'),
        content: TextField(
          autofocus: true,
          onChanged: (v) => note = v,
          maxLines: 2,
          maxLength: 140,
          decoration: const InputDecoration(
            hintText: 'Só você vê esta nota',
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
    if (save != true || note.trim().isEmpty) return;
    try {
      await _saveBookmark(uid, page, note.trim());
    } catch (_) {
      _showMessage('A nota não foi salva. Confira a internet.');
    }
  }

  /// Páginas (a partir de 0) de cada abertura. A capa fica sozinha, como no
  /// impresso, e as seguintes formam os pares 2 e 3, 4 e 5.
  static List<int> _spreadPages(int spread, int total) => [
        for (final i in [spread * 2 - 1, spread * 2])
          if (i >= 0 && i < total) i,
      ];

  void _jumpToPage(int page, ReaderMode mode) {
    setState(() => _currentPage = page);
    final comic = _comic;
    if (comic is PdfComic) {
      _pdfJumpTarget = page;
      _pdfController.jumpToPage(page);
    } else if (mode == ReaderMode.webtoon) {
      _webtoonKey.currentState?.jumpToPage(page);
    } else {
      _isProgrammaticJump = true;
      if (mode == ReaderMode.single) {
        _pageController?.jumpToPage(page - 1);
      } else {
        _doublePageController?.jumpToPage(page ~/ 2);
      }
      _isProgrammaticJump = false;
    }
    _persistProgress();
  }

  ReaderMode _effectiveMode(BuildContext context) {
    if (_modeOverride != null) {
      if (_comic is PdfComic && _modeOverride == ReaderMode.doublePage) {
        return ReaderMode.single;
      }
      return _modeOverride!;
    }
    if (_tallPages) return ReaderMode.webtoon;
    final size = MediaQuery.sizeOf(context);
    return size.width >= readerWideBreakpoint && size.width > size.height
        ? ReaderMode.doublePage
        : ReaderMode.single;
  }

  static const _barHeight = 60.0;
  static const _bottomBarHeight = 116.0;
  static const _wideBarHeight = 64.0;

  @override
  Widget build(BuildContext context) {
    final comic = _comic;
    final mode = _effectiveMode(context);
    final wide = MediaQuery.sizeOf(context).width >= readerWideBreakpoint;
    final safe = MediaQuery.paddingOf(context);
    final topHeight = safe.top + _barHeight;
    final bottomHeight =
        safe.bottom + (wide ? _wideBarHeight : _bottomBarHeight);
    final bars = EdgeInsets.only(top: topHeight, bottom: bottomHeight);
    final showControls = _showControls || comic == null;
    if (!_isZoomed) _insetPage = showControls;

    final Widget content;
    if (_error != null) {
      content = Padding(padding: bars, child: _buildLoadError(_error!));
    } else {
      content = switch (comic) {
        null => Padding(padding: bars, child: _buildLoading()),
        CbzComic(:final book) => _buildPullable(
            mode,
            mode == ReaderMode.webtoon
                ? _buildCbzView(book, mode)
                : AnimatedPadding(
                    padding: _insetPage ? bars : EdgeInsets.zero,
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOut,
                    child: _buildCbzView(book, mode),
                  ),
          ),
        PdfComic(:final bytes, :final localPath) =>
          _buildPdfView(bytes, localPath, mode),
      };
    }

    return PopScope(
      canPop: !_showEnd,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _showEnd = false);
      },
      child: Scaffold(
        backgroundColor: AppTheme.bgInk,
        body: Listener(
          onPointerDown: (_) => _holdScreen(),
          child: Focus(
            autofocus: true,
            onKeyEvent: (_, event) => _handleKey(event, mode),
            child: Stack(
              children: [
                Positioned.fill(child: content),
                if (comic != null &&
                    showControls &&
                    mode != ReaderMode.webtoon &&
                    wide) ...[
                  _buildSideButton(mode, left: true),
                  _buildSideButton(mode, left: false),
                ],
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: _buildFading(
                    showControls,
                    ReaderTopBar(
                      title: _sagaTitle ?? _edition,
                      subtitle: _sagaTitle == null ? '' : _edition,
                      onBack: () => Navigator.of(context).pop(),
                      actions: wide && comic != null
                          ? _buildActions(mode, wide: true)
                          : const [],
                    ),
                  ),
                ),
                if (comic != null && _totalPages > 0)
                  Positioned(
                    bottom: 0,
                    left: 0,
                    right: 0,
                    height: bottomHeight,
                    child: _buildFading(
                      showControls,
                      _buildBottomBar(comic, mode, wide: wide),
                    ),
                  ),
                if (_showEnd) Positioned.fill(child: _buildEndScreen()),
                if (_dimmerOpacity > 0.01)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: ColoredBox(
                        color: Colors.black.withValues(alpha: _dimmerOpacity),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFading(bool visible, Widget child) {
    return IgnorePointer(
      ignoring: !visible,
      child: ExcludeSemantics(
        excluding: !visible,
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: const Duration(milliseconds: 180),
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.2,
            child: child,
          ),
        ),
      ),
    );
  }

  Widget _buildLoading() {
    final p = _progress;
    return PagePending(
      label: p > 0 && p < 1
          ? 'Baixando a edição, ${(p * 100).round()}%'
          : p < 0
              ? 'Baixando a edição'
              : 'Abrindo a edição',
      progress: p > 0 && p < 1 ? p : null,
    );
  }

  Widget _buildLoadError(String message) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Esta edição não abriu',
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              const SizedBox(height: 12),
              Text(
                message,
                style: const TextStyle(
                  fontSize: 16,
                  height: 1.45,
                  color: AppTheme.textMuted,
                ),
              ),
              const SizedBox(height: 24),
              FilledButton.icon(
                onPressed: () {
                  setState(() {
                    _error = null;
                    _progress = 0;
                  });
                  _load();
                },
                style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Tentar de novo'),
              ),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: () => Navigator.of(context).pop(),
                style: readerSecondaryButton,
                child: const Text('Voltar'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPullable(ReaderMode mode, Widget child) {
    final webtoon = mode == ReaderMode.webtoon;
    return EdgePullLayer(
      pull: _edgePull,
      threshold: _edgePullThreshold,
      axis: webtoon ? Axis.vertical : Axis.horizontal,
      reverse: !webtoon && _isRtl,
      next: _resolvedNextCapitulo,
      previous: _previousCapitulo,
      child: NotificationListener<ScrollNotification>(
        onNotification: _onEdgeScroll,
        child: ScrollConfiguration(
          // A página já se afasta ao puxar; o efeito do sistema sobraria.
          behavior:
              ScrollConfiguration.of(context).copyWith(overscroll: false),
          child: child,
        ),
      ),
    );
  }

  List<ReaderAction> _buildActions(ReaderMode mode, {required bool wide}) {
    final marked = _visiblePages(mode).any(_bookmarks.contains);
    return [
      ReaderAction(
        label: 'Páginas',
        icon: Icons.grid_view_rounded,
        onPressed: () => _showPagesSheet(mode),
      ),
      ReaderAction(
        label: marked ? 'Marcada' : 'Marcar',
        icon: marked ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
        active: marked,
        onPressed: () => _toggleBookmark(mode),
      ),
      ReaderAction(
        label: 'Comentários',
        icon: Icons.forum_outlined,
        onPressed: () => showChapterCommentsSheet(
          context,
          capituloId: _capituloId,
          capituloTitulo: _edition,
          allowSpoilers: _totalPages > 0 && _currentPage >= _totalPages,
        ),
      ),
      ReaderAction(
        label: 'Ajustes',
        icon: Icons.tune_rounded,
        onPressed: _showSettingsSheet,
      ),
      if (wide && supportsFullscreen)
        const ReaderAction(
          label: 'Tela cheia',
          icon: Icons.fullscreen_rounded,
          onPressed: toggleFullscreen,
        ),
    ];
  }

  Widget _buildBottomBar(
    LoadedComic comic,
    ReaderMode mode, {
    required bool wide,
  }) {
    if (_opening && comic is CbzComic) {
      return OpeningProgress(
        current: _currentPage,
        ready: [
          for (var i = 0; i < comic.book.pageCount; i++)
            comic.book.getCachedPage(i) != null,
        ],
      );
    }
    return ReaderBottomBar(
      position: '${_visiblePages(mode).join(' e ')} de $_totalPages',
      currentPage: _currentPage,
      totalPages: _totalPages,
      rtl: _isRtl && comic is CbzComic && mode != ReaderMode.webtoon,
      onSeek: (page) => _jumpToPage(page, mode),
      actions: wide ? const [] : _buildActions(mode, wide: false),
      showKeyHints: supportsFullscreen &&
          mode != ReaderMode.webtoon &&
          MediaQuery.sizeOf(context).width >= 1080,
    );
  }

  Widget _buildEnd() {
    final next = _resolvedNextCapitulo;
    return EndOfEdition(
      capitulo: widget.capitulo,
      sagaTitle: _sagaTitle,
      next: next,
      nextOffline: _nextOffline,
      isGuide: widget.fila != null,
      onNext: () {
        if (next == null) return;
        _completeChapter(showEnd: false);
        _openNextChapter(next);
      },
      onExit: () => Navigator.of(context).pop(),
    );
  }

  Widget _buildEndScreen() {
    return EndOfEditionScreen(
      label: widget.capitulo['numero'] == null
          ? 'Leitura concluída'
          : '${editionLabel(widget.capitulo)} lida',
      onClose: () => Navigator.of(context).pop(),
      child: _buildEnd(),
    );
  }

  Widget _buildSideButton(ReaderMode mode, {required bool left}) {
    final rtl = _isRtl && _comic is! PdfComic;
    final forward = left == rtl;
    return Positioned(
      left: left ? 24 : null,
      right: left ? null : 24,
      top: 0,
      bottom: 0,
      child: Center(
        child: ReaderSideButton(
          left: left,
          forward: forward,
          onPressed: () => _stepPage(forward ? 1 : -1, mode),
        ),
      ),
    );
  }

  KeyEventResult _handleKey(KeyEvent event, ReaderMode mode) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    // Não rouba teclas do campo de comentário no fim do capítulo.
    if (FocusManager.instance.primaryFocus?.context?.widget is EditableText) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      Navigator.of(context).maybePop();
      return KeyEventResult.handled;
    }
    if (_comic == null) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.keyF && supportsFullscreen) {
      if (event is KeyDownEvent) toggleFullscreen();
      return KeyEventResult.handled;
    }

    final shift = HardwareKeyboard.instance.isShiftPressed;
    final back = key == LogicalKeyboardKey.pageUp ||
        key == LogicalKeyboardKey.arrowUp ||
        (key == LogicalKeyboardKey.space && shift);
    final forward = key == LogicalKeyboardKey.pageDown ||
        key == LogicalKeyboardKey.arrowDown ||
        (key == LogicalKeyboardKey.space && !shift);

    if (mode == ReaderMode.webtoon && _comic is CbzComic && !_showEnd) {
      if (!back && !forward) return KeyEventResult.ignored;
      final arrow = key == LogicalKeyboardKey.arrowUp ||
          key == LogicalKeyboardKey.arrowDown;
      final amount = arrow ? 0.25 : 0.85;
      _webtoonKey.currentState?.scrollByViewport(back ? -amount : amount);
      return KeyEventResult.handled;
    }

    final int delta;
    if (key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.arrowLeft) {
      final right = key == LogicalKeyboardKey.arrowRight;
      final rtl = _isRtl && _comic is! PdfComic;
      delta = right != rtl ? 1 : -1;
    } else if (back || forward) {
      delta = back ? -1 : 1;
    } else {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent) _stepPage(delta, mode);
    return KeyEventResult.handled;
  }

  void _handleWheel(PointerSignalEvent event, ReaderMode mode) {
    if (event is! PointerScrollEvent ||
        _isZoomed ||
        event.scrollDelta.dy.abs() < 4 ||
        HardwareKeyboard.instance.isControlPressed) {
      return;
    }
    // Um gesto no touchpad gera dezenas de eventos; vira só uma página por gesto.
    final now = DateTime.now();
    final sameGesture =
        now.difference(_lastWheelEvent) < const Duration(milliseconds: 80);
    _lastWheelEvent = now;
    if (sameGesture ||
        now.difference(_lastWheelTurn) < const Duration(milliseconds: 250)) {
      return;
    }
    _lastWheelTurn = now;
    _stepPage(event.scrollDelta.dy > 0 ? 1 : -1, mode);
  }

  /// Recria os controladores ao mudar de modo (inclusive ao girar a tela),
  /// para continuar na página atual e não na página em que o capítulo abriu.
  void _syncControllers(ReaderMode mode) {
    if (_controllersMode == mode) return;
    _controllersMode = mode;
    final old = [_pageController, _doublePageController];
    _pageController =
        PageController(initialPage: _currentPage - 1, keepPage: false);
    _doublePageController =
        PageController(initialPage: _currentPage ~/ 2, keepPage: false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final controller in old) {
        controller?.dispose();
      }
    });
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
            setState(() => _currentPage = _initialPage(_currentPage, total));
            if (_currentPage > 1) {
              _pdfJumpTarget = _currentPage;
              _pdfController.jumpToPage(_currentPage);
            }
          }
        },
        onPageChanged: (newPage) {
          if (!mounted || newPage == _currentPage) return;
          final jumped = newPage == _pdfJumpTarget;
          _pdfJumpTarget = null;
          setState(() => _currentPage = newPage);
          if (jumped) {
            _persistProgress();
          } else {
            _onPageTurned();
          }
        },
      ),
    );
    return _cachedPdfWidget!;
  }

  Widget _buildWebtoonEndFooter() {
    return ColoredBox(
      color: AppTheme.bgInk,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Padding(
            // Sobra embaixo para os controles não cobrirem o último botão.
            padding: const EdgeInsets.fromLTRB(20, 32, 20, 152),
            child: _buildEnd(),
          ),
        ),
      ),
    );
  }

  Widget _buildPageImage(
    ComicBook book,
    int index,
    ReaderMode mode, {
    BoxFit fit = BoxFit.contain,
    AlignmentGeometry alignment = Alignment.center,
    double? placeholderHeight,
    VoidCallback? onReady,
    bool fullResolution = false,
    int? splitHalf,
    void Function(int width, int height)? onDimensions,
  }) {
    return ReaderPageImage(
      book: book,
      index: index,
      fit: fit,
      alignment: alignment,
      placeholderHeight: placeholderHeight,
      onReady: onReady,
      fullResolution: fullResolution,
      splitHalf: splitHalf,
      onDimensions: onDimensions,
      loadingBuilder: (_) => PagePending(page: index + 1, alignment: alignment),
      errorBuilder: (_, error, retry) => PageFailed(
        page: index + 1,
        error: error,
        readyRange: _readyBefore(book, index),
        alignment: alignment,
        onRetry: retry,
        onGoTo: (page) => _jumpToPage(page, mode),
      ),
    );
  }

  /// Páginas seguidas que já chegaram, terminando logo antes de [index].
  (int, int)? _readyBefore(ComicBook book, int index) {
    var first = index;
    while (first > 0 &&
        (!book.isRemote || book.getCachedPage(first - 1) != null)) {
      first--;
    }
    return first == index ? null : (first + 1, index);
  }

  Widget _buildCbzView(ComicBook book, ReaderMode mode) {
    _syncControllers(mode);
    if (mode == ReaderMode.webtoon) {
      return GestureDetector(
        onTap: () => _setControlsVisible(!_showControls),
        child: InteractiveViewer(
          minScale: 1.0,
          maxScale: 3.0,
          // A roda do mouse só rola; o zoom fica com Ctrl + roda ou pinça.
          scaleFactor: double.infinity,
          transformationController: _webtoonTransform,
          onInteractionEnd: (_) {
            final zoomed = _webtoonTransform.value.getMaxScaleOnAxis() > 1.05;
            if (zoomed != _webtoonZoomed) {
              setState(() => _webtoonZoomed = zoomed);
            }
          },
          child: WebtoonView(
            key: _webtoonKey,
            pageCount: book.pageCount,
            initialPage: _currentPage,
            onPageChanged: (page) {
              setState(() => _currentPage = page);
              _persistProgress();
            },
            onReachedEnd: () {
              if (!_finished) setState(() => _completeChapter(showEnd: false));
            },
            footer: _buildWebtoonEndFooter(),
            pageBuilder: (context, index, placeholderHeight, onReady) =>
                _buildPageImage(
              book,
              index,
              mode,
              fit: BoxFit.fitWidth,
              placeholderHeight: placeholderHeight,
              onReady: onReady,
              fullResolution: _webtoonZoomed,
            ),
          ),
        ),
      );
    }

    return Listener(
      onPointerSignal: (event) => _handleWheel(event, mode),
      child: _buildPagedView(book, mode),
    );
  }

  Widget _buildPagedView(ComicBook book, ReaderMode mode) {
    if (mode == ReaderMode.doublePage) {
      final spreadCount = book.pageCount ~/ 2 + 1;
      return PageView.builder(
        key: ValueKey('double_$_capituloId'),
        controller: _doublePageController,
        reverse: _isRtl,
        physics: _isZoomed
            ? const NeverScrollableScrollPhysics()
            : const PageScrollPhysics(),
        itemCount: spreadCount,
        onPageChanged: (spreadIdx) {
          final isLastSpread = spreadIdx >= spreadCount - 1;
          setState(() {
            _currentPage = isLastSpread
                ? book.pageCount
                : _spreadPages(spreadIdx, book.pageCount).first + 1;
            _isZoomed = false;
          });
          _onPageTurned();
        },
        itemBuilder: (context, spreadIdx) {
          final pages = _spreadPages(spreadIdx, book.pageCount);
          final onScreen = _isRtl ? pages.reversed.toList() : pages;
          return _FocalZoomContainer(
            active: spreadIdx == _currentPage ~/ 2,
            onTapPosition: (dx, width) => _handleTapZone(dx, width, mode),
            onSwipe: (dx) => _handleSwipe(dx, mode),
            onZoomChanged: (z) {
              if (_isZoomed != z) setState(() => _isZoomed = z);
            },
            child: Row(
              children: [
                for (final (i, page) in onScreen.indexed)
                  Expanded(
                    child: _buildPageImage(
                      book,
                      page,
                      mode,
                      // As duas páginas se encostam no meio, como no impresso.
                      alignment: onScreen.length == 1
                          ? Alignment.center
                          : i == 0
                              ? Alignment.centerRight
                              : Alignment.centerLeft,
                      fullResolution: _isZoomed,
                    ),
                  ),
              ],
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
      key: ValueKey('single_$_capituloId'),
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
        _onPageTurned();
      },
      itemBuilder: (context, index) {
        final v = virtualPages[index];
        return _FocalZoomContainer(
          active: v.pageIdx == _currentPage - 1,
          onTapPosition: (dx, width) => _handleTapZone(dx, width, mode),
          onSwipe: (dx) => _handleSwipe(dx, mode),
          onZoomChanged: (z) {
            if (_isZoomed != z) setState(() => _isZoomed = z);
          },
          child: Center(
            child: _buildPageImage(
              book,
              v.pageIdx,
              mode,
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
    // Com zoom, tocar na borda não troca de página: a pessoa está movendo a imagem.
    if (!_tapZonesEnabled ||
        _isZoomed ||
        width <= 0 ||
        mode == ReaderMode.webtoon) {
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

  void _handleSwipe(double dx, ReaderMode mode) {
    final forward = (dx < 0) != _isRtl;
    final atEdge = forward ? _isAtLastPage(mode) : _currentPage <= 1;
    if (!atEdge) {
      _stepPage(forward ? 1 : -1, mode);
    } else if (dx.abs() >= _edgePullThreshold) {
      _onEdgePulled(forward: forward);
    }
  }

  bool _isAtLastPage(ReaderMode mode) {
    if (_totalPages <= 0 || _currentPage < _totalPages) return false;
    final ctrl = _pageController;
    if (mode != ReaderMode.single ||
        !_splitDoublePages ||
        ctrl == null ||
        !ctrl.hasClients) {
      return true;
    }
    // Uma página larga dividida ocupa duas posições.
    final halves = _landscapePages.values.where((wide) => wide).length;
    return (ctrl.page?.round() ?? 0) >= _totalPages + halves - 1;
  }

  void _stepPage(int delta, ReaderMode mode) {
    if (_showEnd) {
      final next = _resolvedNextCapitulo;
      if (delta < 0) {
        setState(() => _showEnd = false);
      } else if (next != null) {
        _openNextChapter(next);
      }
      return;
    }
    if (mode == ReaderMode.webtoon && _comic is CbzComic) {
      _webtoonKey.currentState?.scrollByViewport(delta * 0.85);
      return;
    }
    if (delta > 0 && _isAtLastPage(mode)) {
      // Avançar a partir da última página também conclui, mesmo após um salto.
      _completeChapter();
      return;
    }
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
      final maxPage = _totalPages ~/ 2;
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

  void _showPagesSheet(ReaderMode mode) {
    final comic = _comic;
    showReaderSheet(
      context,
      (_) => PagesSheet(
        book: comic is CbzComic ? comic.book : null,
        pageCount: _totalPages,
        currentPage: _currentPage,
        bookmarks: _bookmarks,
        onSelected: (page) => _jumpToPage(page, mode),
      ),
    );
  }

  Future<void> _saveFlag(String key, bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(key, value);
  }

  void _showSettingsSheet() {
    showReaderSheet(
      context,
      (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) {
          // Cada ajuste vale na hora, na folha e na página atrás dela.
          void apply(VoidCallback change) {
            setState(change);
            setSheetState(() {});
          }

          return ReaderSettingsSheet(
            sagaTitle: _sagaTitle,
            isPdf: _comic is PdfComic,
            mode: _effectiveMode(context),
            onMode: (mode) {
              _setMode(mode);
              setSheetState(() {});
            },
            direction: _direction,
            onDirection: (direction) {
              _setDirection(direction);
              setSheetState(() {});
            },
            dimmer: _dimmerOpacity,
            onDimmer: (v) => apply(() => _dimmerOpacity = v),
            onDimmerEnd: (v) async {
              final prefs = await SharedPreferences.getInstance();
              await prefs.setDouble(_dimmerPrefsKey, v);
            },
            tapZones: _tapZonesEnabled,
            onTapZones: (v) {
              apply(() => _tapZonesEnabled = v);
              _saveFlag(_tapZonesPrefsKey, v);
            },
            volumeKeys: _volumeKeysEnabled,
            onVolumeKeys: (v) {
              apply(() => _volumeKeysEnabled = v);
              _applyPlatformReaderFlags();
              _saveFlag(_volumeKeysPrefsKey, v);
            },
            keepScreenOn: _keepScreenOn,
            onKeepScreenOn: (v) {
              apply(() => _keepScreenOn = v);
              _applyPlatformReaderFlags();
              _saveFlag(_keepScreenOnPrefsKey, v);
            },
            splitDouble: _splitDoublePages,
            onSplitDouble: (v) {
              apply(() => _splitDoublePages = v);
              _saveFlag(_splitDoublePrefsKey, v);
            },
            onUseEverywhere: () {
              Navigator.pop(sheetContext);
              _useSettingsEverywhere();
            },
            onShare: () {
              Navigator.pop(sheetContext);
              _sharePageToChat();
            },
          );
        },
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

/// Container com pinch-to-zoom e duplo toque que amplia exatamente no ponto tocado.
class _FocalZoomContainer extends StatefulWidget {
  const _FocalZoomContainer({
    required this.child,
    required this.active,
    required this.onTapPosition,
    required this.onSwipe,
    required this.onZoomChanged,
  });

  final Widget child;

  /// Falso para as páginas vizinhas, que voltam ao tamanho normal.
  final bool active;
  final void Function(double dx, double width) onTapPosition;

  /// Arraste horizontal rápido demais para a lista de páginas reconhecer.
  final ValueChanged<double> onSwipe;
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
  bool _zoomed = false;
  Offset? _swipeStart;
  Offset _swipe = Offset.zero;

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

  /// O zoom vem sempre da transformação real, ou do destino durante a animação.
  /// Antes, um toque no início da animação lia escala 1 e liberava a troca de
  /// página com a imagem ampliada.
  void _syncZoomed() {
    final matrix = _animController.isAnimating
        ? _endMatrix
        : _transformController.value;
    final zoomed = matrix.getMaxScaleOnAxis() > 1.05;
    if (zoomed == _zoomed) return;
    setState(() => _zoomed = zoomed);
    if (widget.active) widget.onZoomChanged(zoomed);
  }

  @override
  void didUpdateWidget(covariant _FocalZoomContainer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active && !widget.active) {
      // Voltar a uma página que ficou ampliada também soltava a troca de página.
      _animController.stop();
      _zoomed = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _transformController.value = Matrix4.identity();
      });
    }
  }

  void _handleDoubleTap() {
    final currentScale = _transformController.value.getMaxScaleOnAxis();
    final Matrix4 target;

    if (currentScale > 1.05) {
      target = Matrix4.identity();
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
    }

    _startMatrix = Matrix4.copy(_transformController.value);
    _endMatrix = target;
    _animController.forward(from: 0);
    _syncZoomed();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapUp: (details) => widget.onTapPosition(
        details.localPosition.dx,
        context.size?.width ?? 0,
      ),
      onDoubleTapDown: (details) => _doubleTapDetails = details,
      onDoubleTap: _handleDoubleTap,
      child: InteractiveViewer(
        transformationController: _transformController,
        minScale: 1.0,
        maxScale: 4.0,
        // Sem zoom, a roda vira a página; com zoom, ela aproxima e afasta.
        scaleFactor:
            _zoomed ? kDefaultMouseScrollToScaleFactor : double.infinity,
        interactionEndFrictionCoefficient: 0.000005,
        onInteractionStart: (details) {
          _swipeStart = _zoomed ? null : details.focalPoint;
          _swipe = Offset.zero;
          // Tocar antes de a animação acabar conclui o zoom pedido, e o arraste
          // já move a imagem no tamanho final.
          if (_animController.isAnimating) _animController.value = 1;
        },
        onInteractionUpdate: (details) {
          _syncZoomed();
          final start = _swipeStart;
          if (_zoomed || details.pointerCount > 1) {
            _swipeStart = null;
          } else if (start != null) {
            _swipe = details.focalPoint - start;
          }
        },
        onInteractionEnd: (_) {
          _syncZoomed();
          // Num arraste muito rápido, o zoom ganha a disputa pelo gesto antes
          // da lista de páginas. Sem zoom, ele ainda vira a página.
          final swipe = _swipe;
          final valid = _swipeStart != null && !_zoomed;
          _swipeStart = null;
          if (valid && swipe.dx.abs() > 40 && swipe.dx.abs() > swipe.dy.abs()) {
            widget.onSwipe(swipe.dx);
          }
        },
        child: SizedBox.expand(child: widget.child),
      ),
    );
  }
}
