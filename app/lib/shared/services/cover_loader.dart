import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/config/app_config.dart';
import 'cover_cache_stub.dart'
    if (dart.library.io) 'cover_cache_io.dart' as cover_cache;

/// De onde vem a imagem original, quando ainda não há miniatura pronta.
enum CoverSource {
  /// Primeira página de um capítulo.
  chapter('drive-cover', 'cov'),

  /// Arquivo de imagem do acervo (`capa`, `icone`, `logo`).
  image('drive-file', 'img');

  const CoverSource(this.function, this.cachePrefix);

  final String function;
  final String cachePrefix;
}

typedef CoverFetch = Future<Uint8List?> Function(CoverSource source, String id);

/// Pedido de uma capa por um widget. Quem pede avisa com [cancel] quando sai da
/// tela, para a capa não ocupar a fila na frente das que estão visíveis.
class CoverRequest {
  CoverRequest._(this._entry);

  final _Entry _entry;
  bool _cancelled = false;

  Future<Uint8List?> get bytes => _entry.completer.future;

  /// A imagem, se já estava na memória.
  Uint8List? get ready => _entry.bytes;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _entry.listeners--;
  }
}

class _Entry {
  final completer = Completer<Uint8List?>();
  int listeners = 0;
  Uint8List? bytes;

  bool get abandoned => listeners == 0;
}

/// Carrega capas: memória, disco, miniatura pronta e, por último, o original.
class CoverLoader {
  CoverLoader({
    required this.fetchThumbnail,
    required this.fetchOriginal,
    this.readCache = cover_cache.readCachedCover,
    this.writeCache = cover_cache.writeCachedCover,
    this.maxMemoryBytes = 48 * 1024 * 1024,
  });

  static final CoverLoader instance = CoverLoader(
    fetchThumbnail: (_, id) => _get(
      'storage/v1/object/authenticated/capas/${Uri.encodeComponent(id)}.webp',
    ),
    fetchOriginal: (source, id) => _get(
      'functions/v1/${source.function}?fileId=${Uri.encodeComponent(id)}',
    ),
  );

  final CoverFetch fetchThumbnail;
  final CoverFetch fetchOriginal;
  final Future<Uint8List?> Function(String key) readCache;
  final Future<void> Function(String key, Uint8List bytes) writeCache;
  final int maxMemoryBytes;

  // Filas separadas: um original demora segundos e não pode segurar miniaturas.
  final _thumbnails = _Queue(12);
  final _originals = _Queue(6);

  /// Em ordem de uso, da mais antiga para a mais recente.
  final Map<String, _Entry> _entries = {};
  int _memoryBytes = 0;

  CoverRequest load(CoverSource source, String id) {
    final key = '${source.cachePrefix}_$id';
    final existing = _entries.remove(key);
    final entry = existing ?? _Entry();
    _entries[key] = entry;
    entry.listeners++;
    if (existing == null) unawaited(_resolve(entry, key, source, id));
    return CoverRequest._(entry);
  }

  Future<void> _resolve(
    _Entry entry,
    String key,
    CoverSource source,
    String id,
  ) async {
    Uint8List? bytes;
    try {
      bytes = await readCache(key);
      if (bytes == null) {
        bytes = await _thumbnails.run(entry, () => fetchThumbnail(source, id));
        if (bytes == null && !entry.abandoned) {
          bytes = await _originals.run(entry, () => fetchOriginal(source, id));
        }
        if (bytes != null) unawaited(writeCache(key, bytes));
      }
    } catch (_) {
      bytes = null;
    }

    if (bytes == null) {
      // Falhou ou foi abandonada: a próxima vez que aparecer tenta de novo.
      _entries.remove(key);
    } else {
      entry.bytes = bytes;
      _memoryBytes += bytes.length;
      _trim();
    }
    entry.completer.complete(bytes);
  }

  void _trim() {
    for (final key in _entries.keys.toList()) {
      if (_memoryBytes <= maxMemoryBytes) return;
      final entry = _entries[key]!;
      final bytes = entry.bytes;
      if (bytes == null || !entry.abandoned) continue;
      _entries.remove(key);
      _memoryBytes -= bytes.length;
    }
  }

  static final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 60),
    ),
  );

  static Future<Uint8List?> _get(String path) async {
    if (!AppConfig.hasSupabaseConfig) return null;
    final token = Supabase.instance.client.auth.currentSession?.accessToken;
    if (token == null) return null;
    try {
      final response = await _dio.get<List<int>>(
        '${AppConfig.supabaseUrl}/$path',
        options: Options(
          responseType: ResponseType.bytes,
          headers: {
            'Authorization': 'Bearer $token',
            'apikey': AppConfig.supabaseAnonKey,
          },
        ),
      );
      final data = response.data;
      if (data == null || data.isEmpty) return null;
      return data is Uint8List ? data : Uint8List.fromList(data);
    } on DioException {
      return null;
    }
  }
}

/// Fila por ordem de chegada que pula os pedidos abandonados.
class _Queue {
  _Queue(this.maxConcurrent);

  final int maxConcurrent;
  final Queue<Completer<void>> _waiting = Queue();
  int _active = 0;

  Future<Uint8List?> run(
    _Entry entry,
    Future<Uint8List?> Function() task,
  ) async {
    if (_active < maxConcurrent) {
      _active++;
    } else {
      final turn = Completer<void>();
      _waiting.add(turn);
      await turn.future;
    }
    try {
      return entry.abandoned ? null : await task();
    } finally {
      if (_waiting.isEmpty) {
        _active--;
      } else {
        _waiting.removeFirst().complete();
      }
    }
  }
}
