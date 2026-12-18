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

/// Carrega imagens privadas do Google Drive via Edge Function `drive-file`
/// com cache em memória + disco e controle de concorrência.
class DriveImage extends StatefulWidget {
  const DriveImage({
    super.key,
    required this.fileId,
    this.fit = BoxFit.cover,
    this.placeholderIcon = Icons.menu_book_rounded,
    this.cacheWidth = 480,
  });

  final String? fileId;
  final BoxFit fit;
  final IconData placeholderIcon;
  final int? cacheWidth;

  static final Dio _dio = Dio();
  static final Map<String, Future<Uint8List?>> _cache = {};

  static Future<Uint8List?> _fetchBytes(String fileId) {
    return _cache.putIfAbsent(fileId, () async {
      final cached = await cover_cache.readCachedCover('img_$fileId');
      if (cached != null) return cached;

      final token = Supabase.instance.client.auth.currentSession?.accessToken;
      if (token == null || !AppConfig.hasSupabaseConfig) {
        _cache.remove(fileId);
        return null;
      }

      return CoverFetchQueue.run(() async {
        try {
          final url =
              '${AppConfig.supabaseUrl}/functions/v1/drive-file?fileId=${Uri.encodeComponent(fileId)}';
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
          unawaited(cover_cache.writeCachedCover('img_$fileId', bytes));
          return bytes;
        } catch (_) {
          _cache.remove(fileId);
          return null;
        }
      });
    });
  }

  @override
  State<DriveImage> createState() => _DriveImageState();
}

class _DriveImageState extends State<DriveImage> {
  Future<Uint8List?>? _future;

  @override
  void initState() {
    super.initState();
    _initFetch();
  }

  @override
  void didUpdateWidget(covariant DriveImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.fileId != widget.fileId) {
      _initFetch();
    }
  }

  void _initFetch() {
    final id = widget.fileId;
    _future = (id == null || id.isEmpty) ? null : DriveImage._fetchBytes(id);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_future == null) {
      return Container(
        color: theme.colorScheme.surfaceContainerHighest,
        child: Icon(
          widget.placeholderIcon,
          size: 36,
          color: theme.colorScheme.onSurfaceVariant,
        ),
      );
    }

    return FutureBuilder<Uint8List?>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const CoverSkeleton();
        }

        final bytes = snapshot.data;
        if (bytes == null) {
          return Container(
            color: theme.colorScheme.surfaceContainerHighest,
            child: Icon(
              widget.placeholderIcon,
              size: 36,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          );
        }

        return Image.memory(
          bytes,
          fit: widget.fit,
          cacheWidth: widget.cacheWidth,
          gaplessPlayback: true,
        );
      },
    );
  }
}
