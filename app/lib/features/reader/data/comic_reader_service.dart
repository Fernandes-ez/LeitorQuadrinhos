import 'package:archive/archive.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/config/app_config.dart';
import 'offline_storage_stub.dart'
    if (dart.library.io) 'offline_storage_io.dart' as offline;

class UnsupportedComicFormatException implements Exception {
  const UnsupportedComicFormatException(this.message);
  final String message;

  @override
  String toString() => message;
}

List<Uint8List> _extractCbzPagesInIsolate(Uint8List bytes) {
  // Detecta assinaturas comuns que não são ZIP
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

  Future<List<Uint8List>> loadChapterPages({
    required String capituloId,
    required String driveFileId,
    required void Function(double progress) onProgress,
  }) async {
    Uint8List? bytes = _memoryCache[capituloId];

    bytes ??= await offline.readOfflineComic(capituloId);

    if (bytes == null) {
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
            onProgress((received / total).clamp(0.0, 1.0));
          }
        },
      );

      final data = response.data;
      if (data == null || data.isEmpty) {
        throw Exception('Arquivo vazio retornado pelo Google Drive.');
      }
      bytes = Uint8List.fromList(data);
      _memoryCache[capituloId] = bytes;
      await offline.saveOfflineComic(capituloId, bytes);
    } else {
      onProgress(1.0);
    }

    return compute(_extractCbzPagesInIsolate, bytes);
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
}
