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

List<Uint8List> _extractCbzPagesInIsolate(Uint8List bytes) {
  if (bytes.length >= 4 &&
      bytes[0] == 0x25 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x44 &&
      bytes[3] == 0x46) {
    throw const UnsupportedComicFormatException(
      'Este arquivo está em formato PDF. O leitor de PDF será adicionado na próxima atualização.',
    );
  }
  if (bytes.length >= 4 &&
      bytes[0] == 0x52 &&
      bytes[1] == 0x61 &&
      bytes[2] == 0x72 &&
      bytes[3] == 0x21) {
    throw const UnsupportedComicFormatException(
      'Este arquivo está em formato CBR (RAR). Converta para CBZ/ZIP para ler no app.',
    );
  }

  final archive = ZipDecoder().decodeBytes(bytes);
  const imageExts = ['.jpg', '.jpeg', '.png', '.webp', '.gif'];

  final imageFiles = archive.files.where((f) {
    if (!f.isFile) return false;
    final lower = f.name.toLowerCase();
    if (lower.contains('__macosx')) return false;
    return imageExts.any((ext) => lower.endsWith(ext));
  }).toList()
    ..sort((a, b) => _naturalCompare(a.name, b.name));

  return imageFiles
      .map((f) => Uint8List.fromList(f.content as List<int>))
      .toList();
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
  static final Dio _dio = Dio();
  static final Map<String, Uint8List> _memoryCache = {};
  static final Set<String> _prefetching = {};

  Future<Uint8List> downloadAndCacheBytes({
    required String capituloId,
    required String driveFileId,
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

    final token = _client.auth.currentSession?.accessToken;
    if (token == null || !AppConfig.hasSupabaseConfig) {
      throw Exception('Sessão inválida. Faça login novamente.');
    }

    final url =
        '${AppConfig.supabaseUrl}/functions/v1/drive-file?fileId=${Uri.encodeComponent(driveFileId)}';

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
        if (total > 0) {
          onProgress?.call((received / total).clamp(0.0, 1.0));
        }
      },
    );

    final data = response.data;
    if (data == null || data.isEmpty) {
      throw Exception('Arquivo vazio retornado pelo Google Drive.');
    }
    final bytes = Uint8List.fromList(data);
    _memoryCache[capituloId] = bytes;
    await offline.saveOfflineComic(capituloId, bytes);
    return bytes;
  }

  Future<List<Uint8List>> loadChapterPages({
    required String capituloId,
    required String driveFileId,
    required void Function(double progress) onProgress,
  }) async {
    final bytes = await downloadAndCacheBytes(
      capituloId: capituloId,
      driveFileId: driveFileId,
      onProgress: onProgress,
    );
    return compute(_extractCbzPagesInIsolate, bytes);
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
