import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/config/app_config.dart';

/// Exibe a capa extraída da 1ª página de um capítulo .cbz/.zip via `drive-cover`,
/// com cache em memória e fila de concorrência para não saturar a rede.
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
  static const int _maxConcurrent = 3;
  static int _activeRequests = 0;
  static final List<Completer<void>> _waitQueue = [];

  static Future<void> _acquireSlot() async {
    if (_activeRequests < _maxConcurrent) {
      _activeRequests++;
      return;
    }
    final completer = Completer<void>();
    _waitQueue.add(completer);
    await completer.future;
  }

  static void _releaseSlot() {
    if (_waitQueue.isNotEmpty) {
      _waitQueue.removeAt(0).complete();
    } else {
      _activeRequests = (_activeRequests - 1).clamp(0, _maxConcurrent);
    }
  }

  static Future<Uint8List?> _fetchCover(String fileId) {
    return _cache.putIfAbsent(fileId, () async {
      final token = Supabase.instance.client.auth.currentSession?.accessToken;
      if (token == null || !AppConfig.hasSupabaseConfig) return null;

      await _acquireSlot();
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
        return Uint8List.fromList(data);
      } catch (_) {
        _cache.remove(fileId);
        return null;
      } finally {
        _releaseSlot();
      }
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
        final bytes = snapshot.data;
        if (bytes == null) return fallback;
        return Image.memory(bytes, fit: BoxFit.cover, gaplessPlayback: true);
      },
    );
  }
}
