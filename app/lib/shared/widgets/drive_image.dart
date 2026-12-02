import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/config/app_config.dart';

/// Carrega imagens privadas do Google Drive via Edge Function `drive-file` com cache em memória.
class DriveImage extends StatefulWidget {
  const DriveImage({
    super.key,
    required this.fileId,
    this.fit = BoxFit.cover,
    this.placeholderIcon = Icons.menu_book_rounded,
  });

  final String? fileId;
  final BoxFit fit;
  final IconData placeholderIcon;

  static final Dio _dio = Dio();
  static final Map<String, Future<Uint8List?>> _cache = {};

  static Future<Uint8List?> _fetchBytes(String fileId) {
    return _cache.putIfAbsent(fileId, () async {
      final token = Supabase.instance.client.auth.currentSession?.accessToken;
      if (token == null || !AppConfig.hasSupabaseConfig) return null;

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
        if (data == null || data.isEmpty) return null;
        return Uint8List.fromList(data);
      } catch (_) {
        _cache.remove(fileId);
        return null;
      }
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
          return Container(
            color: theme.colorScheme.surfaceContainerHighest,
            child: const Center(
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          );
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
          gaplessPlayback: true,
        );
      },
    );
  }
}
