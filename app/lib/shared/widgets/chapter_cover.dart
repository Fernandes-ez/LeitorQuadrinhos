import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/config/app_config.dart';
import '../services/cover_cache_stub.dart'
    if (dart.library.io) '../services/cover_cache_io.dart' as cover_cache;
import '../services/cover_fetch_queue.dart';
import 'cover_skeleton.dart';

/// Exibe a capa extraída da 1ª página de um capítulo .cbz/.zip via `drive-cover`,
/// com cache em memória + disco e fila de concorrência para não saturar a rede.
class ChapterCover extends StatefulWidget {
  const ChapterCover({
    super.key,
    required this.driveFileId,
    required this.numero,
  });

  final String driveFileId;
  final Object? numero;

  static final Dio _dio = Dio();
  static final Map<String, Future<Uint8List?>> _cache = {};

  static Future<Uint8List?> _fetchCover(String fileId) {
    return _cache.putIfAbsent(fileId, () async {
      final cached = await cover_cache.readCachedCover('cov_$fileId');
      if (cached != null) return cached;

      final token = Supabase.instance.client.auth.currentSession?.accessToken;
      if (token == null || !AppConfig.hasSupabaseConfig) {
        _cache.remove(fileId);
        return null;
      }

      return CoverFetchQueue.run(() async {
        try {
          final url =
              '${AppConfig.supabaseUrl}/functions/v1/drive-cover?fileId=${Uri.encodeComponent(fileId)}';
          final response = await _dio.get<List<int>>(
            url,
            options: Options(
              responseType: ResponseType.bytes,
              headers: {
                'Authorization': 'Bearer $token',
                'apikey': AppConfig.supabaseAnonKey,
              },
            ),
          );
          final data = response.data;
          if (data == null || data.isEmpty) {
            _cache.remove(fileId);
            return null;
          }
          final bytes = Uint8List.fromList(data);
          unawaited(cover_cache.writeCachedCover('cov_$fileId', bytes));
          return bytes;
        } catch (_) {
          _cache.remove(fileId);
          return null;
        }
      });
    });
  }

  @override
  State<ChapterCover> createState() => _ChapterCoverState();
}

class _ChapterCoverState extends State<ChapterCover> {
  late Future<Uint8List?> _future;

  @override
  void initState() {
    super.initState();
    _future = ChapterCover._fetchCover(widget.driveFileId);
  }

  @override
  void didUpdateWidget(covariant ChapterCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.driveFileId != widget.driveFileId) {
      _future = ChapterCover._fetchCover(widget.driveFileId);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fallback = Container(
      color: theme.colorScheme.surfaceContainerHighest,
      alignment: Alignment.center,
      child: Text(
        '${widget.numero ?? '?'}',
        style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
      ),
    );

    return FutureBuilder<Uint8List?>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return CoverSkeleton(label: '${widget.numero ?? ''}');
        }
        final bytes = snapshot.data;
        if (bytes == null) return fallback;
        return Image.memory(
          bytes,
          fit: BoxFit.cover,
          cacheWidth: 480,
          gaplessPlayback: true,
        );
      },
    );
  }
}
