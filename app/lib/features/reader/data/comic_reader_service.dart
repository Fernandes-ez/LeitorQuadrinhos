import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/config/app_config.dart';
import 'comic_book.dart';
import 'offline_storage_stub.dart'
    if (dart.library.io) 'offline_storage_io.dart' as offline;
import 'reading_progress_store.dart';
import 'remote_cbz_book.dart';

export 'comic_book.dart';
export 'offline_storage_stub.dart'
    if (dart.library.io) 'offline_storage_io.dart' show OfflineComicEntry;

class UnsupportedComicFormatException implements Exception {
  const UnsupportedComicFormatException(this.message);
  final String message;

  @override
  String toString() => message;
}

sealed class LoadedComic {
  const LoadedComic();
}

class CbzComic extends LoadedComic {
  const CbzComic(this.book);
  final ComicBook book;
}

class PdfComic extends LoadedComic {
  const PdfComic({required this.bytes, this.localPath});

  /// Vazio quando [localPath] existe: o visualizador lê direto do disco.
  final Uint8List bytes;
  final String? localPath;
}

/// Decodifica o índice do ZIP e extrai páginas individuais sob demanda
/// com cache LRU limitado em memória e pré-aquecimento das próximas páginas.
class LazyCbzBook implements ComicBook {
  LazyCbzBook._(this._entries, {this._onClose})
      : maxCachedPages = defaultMaxCachedPages;

  @visibleForTesting
  LazyCbzBook.fromEntries(
    this._entries, {
    this.maxCachedPages = defaultMaxCachedPages,
  }) : _onClose = null;

  static const int defaultMaxCachedPages = 16;

  final int maxCachedPages;
  final List<ArchiveFile> _entries;
  final void Function()? _onClose;
  bool _closed = false;
  final LinkedHashMap<int, Uint8List> _pageCache = LinkedHashMap();

  @override
  int get pageCount => _entries.length;

  @override
  bool get isRemote => false;

  /// Libera a memória das páginas e fecha o arquivo no disco.
  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _pageCache.clear();
    _onClose?.call();
  }

  @visibleForTesting
  int get cachedPageCount => _pageCache.length;

  @visibleForTesting
  bool isPageCached(int index) => _pageCache.containsKey(index);

  @override
  Uint8List? getCachedPage(int index) {
    final cached = _pageCache.remove(index);
    if (cached != null) {
      _pageCache[index] = cached;
    }
    return cached;
  }

  Uint8List getPageSync(int index) {
    final cached = getCachedPage(index);
    if (cached != null) return cached;

    if (_closed) throw StateError('O capítulo já foi fechado.');
    // `decompress` com saída própria: `content` guardaria uma cópia de cada
    // página dentro do ArchiveFile, fora do limite deste cache.
    final entry = _entries[index];
    final output = OutputMemoryStream(size: entry.size > 0 ? entry.size : null);
    entry.decompress(output);
    final bytes = output.getBytes();
    while (_pageCache.length >= maxCachedPages && _pageCache.isNotEmpty) {
      _pageCache.remove(_pageCache.keys.first);
    }
    _pageCache[index] = bytes;
    return bytes;
  }

  @override
  Future<Uint8List> getPage(int index) async {
    final cached = getCachedPage(index);
    if (cached != null) {
      prewarmAround(index);
      return cached;
    }
    final bytes = await Future<Uint8List>.microtask(() => getPageSync(index));
    prewarmAround(index);
    return bytes;
  }

  @override
  void prewarmAround(int currentIndex) {
    for (final next in [currentIndex - 1, currentIndex + 1, currentIndex + 2]) {
      if (next >= 0 && next < _entries.length && !_pageCache.containsKey(next)) {
        Future<void>.microtask(() {
          if (!_closed && !_pageCache.containsKey(next)) {
            getPageSync(next);
          }
        });
      }
    }
  }
}

List<ArchiveFile> _decodeZipIndexInIsolate(Uint8List bytes) {
  return _imagePages(ZipDecoder().decodeBytes(bytes, verify: false).files);
}

List<ArchiveFile> _imagePages(List<ArchiveFile> files) {
  return files.where((f) => f.isFile && _isPageName(f.name)).toList()
    ..sort((a, b) => _naturalCompare(a.name, b.name));
}

bool _isPageName(String name) {
  const imageExts = ['.jpg', '.jpeg', '.png', '.webp', '.gif'];
  final lower = name.toLowerCase();
  if (lower.contains('__macosx')) return false;
  return imageExts.any((ext) => lower.endsWith(ext));
}

int _naturalCompare(String a, String b) {
  final reg = RegExp(r'(\d+|\D+)');
  final aParts = reg.allMatches(a.toLowerCase()).map((m) => m.group(0)!).toList();
  final bParts = reg.allMatches(b.toLowerCase()).map((m) => m.group(0)!).toList();
  final len = aParts.length < bParts.length ? aParts.length : bParts.length;

  for (var i = 0; i < len; i++) {
    final ap = aParts[i];
    final bp = bParts[i];
    final an = int.tryParse(ap);
    final bn = int.tryParse(bp);
    final cmp = (an != null && bn != null) ? an.compareTo(bn) : ap.compareTo(bp);
    if (cmp != 0) return cmp;
  }
  return aParts.length.compareTo(bParts.length);
}

class ComicReaderService {
  ComicReaderService({SupabaseClient? client})
      : _client = client ?? Supabase.instance.client;

  final SupabaseClient _client;
  static final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 25),
      receiveTimeout: const Duration(minutes: 4),
    ),
  );
  /// Usado só na Web, que não tem armazenamento local para os capítulos.
  static final Map<String, Uint8List> _memoryCache = {};
  static final Map<String, Future<void>> _inFlight = {};

  /// Garante que o capítulo está disponível: em disco no app, em memória na Web.
  Future<void> downloadChapter({
    required String capituloId,
    required String driveFileId,
    int? expectedBytes,
    void Function(double progress)? onProgress,
  }) async {
    if (await isDownloadedOffline(capituloId)) {
      onProgress?.call(1.0);
      return;
    }

    final ongoing = _inFlight[capituloId];
    if (ongoing != null) {
      onProgress?.call(-1);
      await ongoing;
      onProgress?.call(1.0);
      return;
    }

    if (_client.auth.currentSession == null || !AppConfig.hasSupabaseConfig) {
      throw Exception('Sessão inválida. Faça login novamente.');
    }

    final url = _fileUrl(driveFileId);
    var lastReported = -1.0;
    void report(int received, int? total) {
      final effectiveTotal = total ?? expectedBytes ?? 0;
      if (effectiveTotal <= 0) {
        if (lastReported < 0) onProgress?.call(-1);
        return;
      }
      final value = (received / effectiveTotal).clamp(0.0, 0.99);
      // Redesenha a tela no máximo uma vez a cada 1%.
      if ((value - lastReported).abs() < 0.01) return;
      lastReported = value;
      onProgress?.call(value);
    }

    final future = _download(capituloId, url, report);
    _inFlight[capituloId] = future;
    try {
      await future;
    } finally {
      _inFlight.remove(capituloId);
    }
    onProgress?.call(1.0);
  }

  Future<void> _download(
    String capituloId,
    String url,
    void Function(int received, int? total) report,
  ) async {
    try {
      if (!kIsWeb) {
        await offline.downloadOfflineComic(
          capituloId: capituloId,
          dio: _dio,
          url: url,
          headers: _authHeaders,
          onProgress: report,
        );
        return;
      }

      final response = await _dio.get<List<int>>(
        url,
        options: Options(
          responseType: ResponseType.bytes,
          headers: await _authHeaders(),
        ),
        onReceiveProgress: (received, total) =>
            report(received, total > 0 ? total : null),
      );
      final data = response.data;
      if (data == null || data.isEmpty) {
        throw Exception('Arquivo vazio retornado pelo Google Drive.');
      }
      if (_memoryCache.length >= 2) {
        _memoryCache.remove(_memoryCache.keys.first);
      }
      _memoryCache[capituloId] =
          data is Uint8List ? data : Uint8List.fromList(data);
    } on DioException catch (e) {
      throw _friendlyError(e);
    }
  }

  static String _fileUrl(String driveFileId) =>
      '${AppConfig.supabaseUrl}/functions/v1/drive-file?fileId=${Uri.encodeComponent(driveFileId)}';

  static Exception _friendlyError(DioException e) {
    if (e.response?.statusCode == 404) {
      return Exception(
        'Arquivo não encontrado no Drive. Re-escaneie o acervo no Painel Admin.',
      );
    }
    return switch (e.type) {
      DioExceptionType.connectionTimeout ||
      DioExceptionType.receiveTimeout =>
        Exception(
          'Tempo esgotado ao baixar do Drive. Verifique sua conexão e tente novamente.',
        ),
      DioExceptionType.connectionError => Exception(
          'Sem conexão. Este capítulo ainda não foi baixado neste aparelho.',
        ),
      _ => e,
    };
  }

  /// Próximo capítulo já aberto em segundo plano, à espera do leitor.
  static ({String id, RemoteCbzBook book})? _prepared;

  static RemoteCbzBook? _takePrepared(String capituloId) {
    final prepared = _prepared;
    if (prepared == null) return null;
    _prepared = null;
    if (prepared.id == capituloId) return prepared.book;
    prepared.book.close();
    return null;
  }

  Future<RemoteCbzBook> _openRemote(String driveFileId, int? expectedBytes) {
    if (_client.auth.currentSession == null || !AppConfig.hasSupabaseConfig) {
      throw Exception('Sessão inválida. Faça login novamente.');
    }
    final url = _fileUrl(driveFileId);
    final cancel = CancelToken();
    return RemoteCbzBook.open(
      fetch: (start, end) => fetchRange(
        dio: _dio,
        url: url,
        headers: _authHeaders,
        start: start,
        end: end,
        cancel: cancel,
      ),
      isPage: _isPageName,
      compare: _naturalCompare,
      expectedBytes: expectedBytes,
      onClose: cancel.cancel,
    );
  }

  /// Busca um trecho do arquivo, insistindo em falhas passageiras.
  @visibleForTesting
  static Future<RangeResult> fetchRange({
    required Dio dio,
    required String url,
    required Future<Map<String, String>> Function() headers,
    required int start,
    required int end,
    required CancelToken cancel,
    Duration retryDelay = const Duration(seconds: 1),
  }) async {
    for (var attempt = 1;; attempt++) {
      try {
        final response = await dio.get<ResponseBody>(
          url,
          cancelToken: cancel,
          options: Options(
            responseType: ResponseType.stream,
            receiveTimeout: const Duration(seconds: 30),
            headers: {...await headers(), 'Range': 'bytes=$start-$end'},
          ),
        );
        final body = response.data!;
        final range = RegExp(r'bytes (\d+)-(\d+)/(\d+)')
            .firstMatch(response.headers.value('content-range') ?? '');
        if (response.statusCode != 206 ||
            range == null ||
            int.parse(range.group(1)!) != start) {
          await body.stream.listen((_) {}).cancel();
          throw const RemoteCbzUnsupported('o servidor não entrega trechos');
        }
        final out = BytesBuilder(copy: false);
        await for (final chunk in body.stream) {
          out.add(chunk);
        }
        final expected = int.parse(range.group(2)!) - start + 1;
        if (out.length != expected) {
          throw TimeoutException('Trecho incompleto do arquivo.');
        }
        return (bytes: out.takeBytes(), total: int.parse(range.group(3)!));
      } catch (e) {
        final status = e is DioException ? e.response?.statusCode : null;
        final transient = e is! RemoteCbzUnsupported &&
            !cancel.isCancelled &&
            (status == null || status == 429 || status >= 500);
        if (!transient || attempt >= 3) rethrow;
        await Future<void>.delayed(retryDelay * attempt);
      }
    }
  }

  /// Lidos a cada tentativa: um download longo pode passar da validade do token.
  Future<Map<String, String>> _authHeaders() async {
    var session = _client.auth.currentSession;
    if (session != null && session.isExpired) {
      try {
        session = (await _client.auth.refreshSession()).session ?? session;
      } catch (_) {
        // Segue com o token atual; o servidor decide se ainda vale.
      }
    }
    return {
      'Authorization': 'Bearer ${session?.accessToken ?? ''}',
      'apikey': AppConfig.supabaseAnonKey,
    };
  }

  /// Abre o capítulo: do aparelho, se já baixado; senão, página por página
  /// pela internet. PDF e arquivos fora do padrão ainda são baixados inteiros.
  Future<LoadedComic> loadChapter({
    required String capituloId,
    required String driveFileId,
    int? expectedBytes,
    required void Function(double progress) onProgress,
  }) async {
    final prepared = _takePrepared(capituloId);
    if (await isDownloadedOffline(capituloId)) {
      prepared?.close();
    } else {
      if (prepared != null) return CbzComic(prepared);
      onProgress(1.0);
      try {
        return CbzComic(await _openRemote(driveFileId, expectedBytes));
      } on RemoteCbzUnsupported {
        // Segue para o download completo.
      } on DioException catch (e) {
        // Na Web, uma recusa de CORS chega como erro de conexão.
        if (!kIsWeb || e.type != DioExceptionType.connectionError) {
          throw _friendlyError(e);
        }
      }
      onProgress(0);
    }

    await downloadChapter(
      capituloId: capituloId,
      driveFileId: driveFileId,
      expectedBytes: expectedBytes,
      onProgress: onProgress,
    );

    if (kIsWeb) {
      final bytes = _memoryCache[capituloId]!;
      if (_isPdf(bytes)) return PdfComic(bytes: bytes);
      _rejectCbr(bytes);
      final entries = await compute(_decodeZipIndexInIsolate, bytes);
      return CbzComic(LazyCbzBook._(entries));
    }

    final path = await offline.getOfflineComicPath(capituloId);
    if (path == null) throw Exception('Capítulo não encontrado no aparelho.');
    final header = await offline.readOfflineComicHeader(path);
    if (_isPdf(header)) return PdfComic(bytes: Uint8List(0), localPath: path);
    _rejectCbr(header);
    final zip = offline.openOfflineZip(path);
    return CbzComic(LazyCbzBook._(_imagePages(zip.files), onClose: zip.close));
  }

  static bool _startsWith(Uint8List bytes, List<int> magic) =>
      bytes.length >= magic.length &&
      listEquals(bytes.sublist(0, magic.length), magic);

  static bool _isPdf(Uint8List bytes) =>
      _startsWith(bytes, const [0x25, 0x50, 0x44, 0x46]);

  static void _rejectCbr(Uint8List bytes) {
    if (_startsWith(bytes, const [0x52, 0x61, 0x72, 0x21])) {
      throw const UnsupportedComicFormatException(
        'Este arquivo está em formato CBR (RAR). Use o script scripts/convert_cbr_to_cbz.py para converter para CBZ.',
      );
    }
  }

  /// Abre o próximo capítulo em segundo plano, só com as primeiras páginas.
  Future<void> prefetchChapter(Map<String, dynamic> capitulo) async {
    final id = capitulo['id'] as String?;
    final fileId = (capitulo['drive_file_id'] as String?) ?? '';
    if (id == null || fileId.isEmpty) return;
    try {
      if (_prepared?.id == id || await isDownloadedOffline(id)) return;
      final book = await _openRemote(
        fileId,
        (capitulo['tamanho_bytes'] as num?)?.toInt(),
      );
      _prepared?.book.close();
      _prepared = (id: id, book: book);
      if (book.pageCount > 0) await book.getPage(0);
    } catch (_) {
      // Pré-fetch silencioso não deve interromper a leitura atual
    }
  }

  /// Guarda título, número e saga ao lado do arquivo, para uso sem internet.
  Future<void> rememberOffline(Map<String, dynamic> capitulo) async {
    if (kIsWeb) return;
    final id = capitulo['id'] as String;
    try {
      if (!await offline.hasOfflineComic(id)) return;
      final known = await offline.readOfflineInfo(id);
      await offline.saveOfflineInfo(id, {...?known, ...capitulo});
    } catch (_) {}
  }

  Future<Map<String, dynamic>?> offlineInfo(String capituloId) =>
      offline.readOfflineInfo(capituloId);

  /// Próximo capítulo da mesma saga entre os já baixados.
  Future<Map<String, dynamic>?> nextDownloaded(
    Map<String, dynamic> capitulo,
  ) async {
    final numero = capitulo['numero'];
    if (capitulo['saga_id'] == null || numero is! num) return null;
    Map<String, dynamic>? next;
    for (final e in await offline.listOfflineComics()) {
      final info = await offline.readOfflineInfo(e.capituloId);
      final n = info?['numero'];
      if (info?['saga_id'] != capitulo['saga_id'] || n is! num) continue;
      if (n > numero && (next == null || n < (next['numero'] as num))) {
        next = info;
      }
    }
    return next;
  }

  Future<bool> isDownloadedOffline(String capituloId) async {
    if (kIsWeb) return _memoryCache.containsKey(capituloId);
    return offline.hasOfflineComic(capituloId);
  }

  Future<List<offline.OfflineComicEntry>> listOfflineComics() =>
      offline.listOfflineComics();

  Future<void> deleteOfflineComic(String capituloId) async {
    _memoryCache.remove(capituloId);
    await offline.deleteOfflineComic(capituloId);
  }

  Future<void> clearAllOfflineComics() async {
    _memoryCache.clear();
    await offline.clearAllOfflineComics();
  }

  static ReadingProgressStore? _progress;

  static ReadingProgressStore _progressStore(SupabaseClient client) {
    final existing = _progress;
    if (existing != null) return existing;
    // Envia o progresso quando o app sai da tela; fica ativo com o app.
    AppLifecycleListener(onHide: () => unawaited(syncProgress()));
    return _progress = ReadingProgressStore(SupabaseProgressRemote(client));
  }

  /// Envia o progresso pendente. Chame antes de ler `historico_leitura`.
  static Future<void> syncProgress() async {
    final client = Supabase.instance.client;
    final userId = client.auth.currentUser?.id;
    if (userId == null) return;
    await _progressStore(client).sync(userId);
  }

  Future<int> loadSavedPage(String capituloId) async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return 1;
    return _progressStore(_client).loadPage(userId, capituloId);
  }

  /// Registra a página no aparelho; o envio ao servidor é agrupado.
  ///
  /// Sem [concluido], o capítulo conta como lido ao chegar à última página.
  Future<void> saveProgress({
    required String capituloId,
    required int paginaAtual,
    required int totalPaginas,
    bool? concluido,
  }) async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return;
    await _progressStore(_client).record(
      userId: userId,
      capituloId: capituloId,
      pagina: paginaAtual,
      concluido:
          concluido ?? (totalPaginas > 0 && paginaAtual >= totalPaginas),
    );
  }

  Future<List<int>> loadBookmarks(String capituloId) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList('bookmarks_$capituloId') ?? const [];
    return raw.map(int.tryParse).whereType<int>().toList()..sort();
  }

  Future<List<int>> toggleBookmark(String capituloId, int page) async {
    final prefs = await SharedPreferences.getInstance();
    final current = await loadBookmarks(capituloId);
    if (current.contains(page)) {
      current.remove(page);
    } else {
      current.add(page);
      current.sort();
    }
    await prefs.setStringList(
      'bookmarks_$capituloId',
      current.map((e) => e.toString()).toList(),
    );
    return current;
  }
}
