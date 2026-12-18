import 'dart:collection';

import 'package:archive/archive.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/config/app_config.dart';
import 'offline_storage_stub.dart'
    if (dart.library.io) 'offline_storage_io.dart' as offline;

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
  final LazyCbzBook book;
}

class PdfComic extends LoadedComic {
  const PdfComic({required this.bytes, this.localPath});
  final Uint8List bytes;
  final String? localPath;
}

/// Decodifica o índice do ZIP e extrai páginas individuais sob demanda
/// com cache LRU limitado em memória e pré-aquecimento das próximas páginas.
class LazyCbzBook {
  LazyCbzBook._(this._entries) : maxCachedPages = defaultMaxCachedPages;

  @visibleForTesting
  LazyCbzBook.fromEntries(
    this._entries, {
    this.maxCachedPages = defaultMaxCachedPages,
  });

  static const int defaultMaxCachedPages = 16;

  final int maxCachedPages;
  final List<ArchiveFile> _entries;
  final LinkedHashMap<int, Uint8List> _pageCache = LinkedHashMap();

  int get pageCount => _entries.length;

  @visibleForTesting
  int get cachedPageCount => _pageCache.length;

  @visibleForTesting
  bool isPageCached(int index) => _pageCache.containsKey(index);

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

    final bytes = Uint8List.fromList(_entries[index].content as List<int>);
    while (_pageCache.length >= maxCachedPages && _pageCache.isNotEmpty) {
      _pageCache.remove(_pageCache.keys.first);
    }
    _pageCache[index] = bytes;
    return bytes;
  }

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

  void prewarmAround(int currentIndex) {
    for (final next in [currentIndex - 1, currentIndex + 1, currentIndex + 2]) {
      if (next >= 0 && next < _entries.length && !_pageCache.containsKey(next)) {
        Future<void>.microtask(() {
          if (!_pageCache.containsKey(next)) {
            getPageSync(next);
          }
        });
      }
    }
  }
}

List<ArchiveFile> _decodeZipIndexInIsolate(Uint8List bytes) {
  final archive = ZipDecoder().decodeBytes(bytes, verify: false);
  const imageExts = ['.jpg', '.jpeg', '.png', '.webp', '.gif'];

  return archive.files.where((f) {
    if (!f.isFile) return false;
    final lower = f.name.toLowerCase();
    if (lower.contains('__macosx')) return false;
    return imageExts.any((ext) => lower.endsWith(ext));
  }).toList()
    ..sort((a, b) => _naturalCompare(a.name, b.name));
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
  static final Map<String, Uint8List> _memoryCache = {};
  static final Map<String, Future<Uint8List>> _inFlight = {};
  static final Set<String> _prefetching = {};

  Future<Uint8List> downloadAndCacheBytes({
    required String capituloId,
    required String driveFileId,
    int? expectedBytes,
    void Function(double progress)? onProgress,
  }) async {
    final mem = _memoryCache[capituloId];
    if (mem != null) {
      onProgress?.call(1.0);
      return mem;
    }

    final disk = await offline.readOfflineComic(capituloId);
    if (disk != null) {
      _memoryCache[capituloId] = disk;
      onProgress?.call(1.0);
      return disk;
    }

    final ongoing = _inFlight[capituloId];
    if (ongoing != null) {
      onProgress?.call(-1);
      final bytes = await ongoing;
      onProgress?.call(1.0);
      return bytes;
    }

    final token = _client.auth.currentSession?.accessToken;
    if (token == null || !AppConfig.hasSupabaseConfig) {
      throw Exception('Sessão inválida. Faça login novamente.');
    }

    final url =
        '${AppConfig.supabaseUrl}/functions/v1/drive-file?fileId=${Uri.encodeComponent(driveFileId)}';

    final future = () async {
      try {
        final response = await _dio.get<List<int>>(
          url,
          options: Options(
            responseType: ResponseType.bytes,
            headers: {
              'Authorization': 'Bearer $token',
              'apikey': AppConfig.supabaseAnonKey,
            },
          ),
          onReceiveProgress: (received, total) {
            final effectiveTotal =
                total > 0 ? total : (expectedBytes ?? 0);
            if (effectiveTotal > 0) {
              onProgress?.call((received / effectiveTotal).clamp(0.0, 0.99));
            } else if (received > 0) {
              onProgress?.call(-1);
            }
          },
        );

        final data = response.data;
        if (data == null || data.isEmpty) {
          throw Exception('Arquivo vazio retornado pelo Google Drive.');
        }
        final bytes = Uint8List.fromList(data);
        await offline.saveOfflineComic(capituloId, bytes);
        if (_memoryCache.length >= 2) {
          _memoryCache.remove(_memoryCache.keys.first);
        }
        _memoryCache[capituloId] = bytes;
        onProgress?.call(1.0);
        return bytes;
      } on DioException catch (e) {
        if (e.response?.statusCode == 404) {
          throw Exception(
            'Arquivo não encontrado no Drive. Re-escaneie o acervo no Painel Admin.',
          );
        }
        if (e.type == DioExceptionType.connectionTimeout ||
            e.type == DioExceptionType.receiveTimeout) {
          throw Exception(
            'Tempo esgotado ao baixar do Drive. Verifique sua conexão e tente novamente.',
          );
        }
        rethrow;
      } finally {
        _inFlight.remove(capituloId);
      }
    }();

    _inFlight[capituloId] = future;
    return future;
  }

  Future<LoadedComic> loadChapter({
    required String capituloId,
    required String driveFileId,
    int? expectedBytes,
    required void Function(double progress) onProgress,
  }) async {
    final bytes = await downloadAndCacheBytes(
      capituloId: capituloId,
      driveFileId: driveFileId,
      expectedBytes: expectedBytes,
      onProgress: onProgress,
    );

    if (bytes.length >= 4 &&
        bytes[0] == 0x25 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x44 &&
        bytes[3] == 0x46) {
      final localPath =
          kIsWeb ? null : await offline.getOfflineComicPath(capituloId);
      if (localPath != null) {
        _memoryCache.remove(capituloId);
      }
      return PdfComic(bytes: bytes, localPath: localPath);
    }

    if (bytes.length >= 4 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x61 &&
        bytes[2] == 0x72 &&
        bytes[3] == 0x21) {
      throw const UnsupportedComicFormatException(
        'Este arquivo está em formato CBR (RAR). Use o script scripts/convert_cbr_to_cbz.py para converter para CBZ.',
      );
    }

    final entries = await compute(_decodeZipIndexInIsolate, bytes);
    return CbzComic(LazyCbzBook._(entries));
  }

  /// Pré-carrega o próximo capítulo em segundo plano para abertura instantânea.
  Future<void> prefetchChapter({
    required String capituloId,
    required String driveFileId,
  }) async {
    if (_memoryCache.containsKey(capituloId) ||
        _prefetching.contains(capituloId)) {
      return;
    }
    _prefetching.add(capituloId);
    try {
      await downloadAndCacheBytes(
        capituloId: capituloId,
        driveFileId: driveFileId,
      );
    } catch (_) {
      // Pré-fetch silencioso não deve interromper a leitura atual
    } finally {
      _prefetching.remove(capituloId);
    }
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

  Future<int> loadSavedPage(String capituloId) async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return 1;
    final row = await _client
        .from('historico_leitura')
        .select('pagina_atual')
        .eq('usuario_id', userId)
        .eq('capitulo_id', capituloId)
        .maybeSingle();
    return (row?['pagina_atual'] as int?) ?? 1;
  }

  Future<void> saveProgress({
    required String capituloId,
    required int paginaAtual,
    required int totalPaginas,
  }) async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return;
    final concluido = totalPaginas > 0 && paginaAtual >= totalPaginas;

    await _client.from('historico_leitura').upsert({
      'usuario_id': userId,
      'capitulo_id': capituloId,
      'pagina_atual': paginaAtual,
      'concluido': concluido,
      'atualizado_em': DateTime.now().toUtc().toIso8601String(),
    });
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
