import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';

/// Baixa [url] direto para o disco, sem manter o arquivo na memória.
///
/// O conteúdo vai para `<dest>.part` e só vira [dest] quando está completo.
/// Se a conexão cair, a próxima tentativa (nesta chamada ou em outra) pede ao
/// servidor apenas o trecho que falta.
Future<void> downloadToFile({
  required Dio dio,
  required String url,
  required Future<Map<String, String>> Function() headers,
  required File dest,
  void Function(int received, int? total)? onProgress,
  CancelToken? cancelToken,
  int maxRetries = 4,
  Duration retryDelay = const Duration(seconds: 2),
}) async {
  final part = File('${dest.path}.part');
  final meta = File('${dest.path}.part.json');
  var failures = 0;
  var restarts = 0;

  while (true) {
    var offset = await _resumeOffset(part, meta);
    final startedAt = offset;
    try {
      final response = await dio.get<ResponseBody>(
        url,
        cancelToken: cancelToken,
        options: Options(
          responseType: ResponseType.stream,
          receiveTimeout: const Duration(seconds: 45),
          headers: {
            ...await headers(),
            // Sem compressão, para os tamanhos baterem com os do arquivo.
            HttpHeaders.acceptEncodingHeader: 'identity',
            if (offset > 0) HttpHeaders.rangeHeader: 'bytes=$offset-',
          },
          validateStatus: (s) => s == 200 || s == 206 || s == 416,
        ),
      );
      final body = response.data!;

      int? total;
      var canAppend = response.statusCode == 200;
      if (response.statusCode == 206) {
        final range = RegExp(r'bytes (\d+)-\d+/(\d+)')
            .firstMatch(response.headers.value('content-range') ?? '');
        total = int.tryParse(range?.group(2) ?? '');
        canAppend = int.tryParse(range?.group(1) ?? '') == offset &&
            total == await _savedTotal(meta);
      } else if (response.statusCode == 200) {
        offset = 0;
        total = int.tryParse(response.headers.value('content-length') ?? '');
      }

      if (!canAppend) {
        // O arquivo mudou no Drive ou o trecho salvo não serve: recomeça.
        await body.stream.listen((_) {}).cancel();
        await _deleteIfExists(part);
        await _deleteIfExists(meta);
        if (++restarts > 1) {
          throw const HttpException('O servidor recusou a retomada do download.');
        }
        continue;
      }

      if (offset == 0) {
        if (total != null) {
          await meta.writeAsString(jsonEncode({'total': total}), flush: true);
        } else {
          await _deleteIfExists(meta);
        }
      }

      final file = await part.open(
        mode: offset > 0 ? FileMode.append : FileMode.write,
      );
      var received = offset;
      try {
        await for (final chunk in body.stream) {
          await file.writeFrom(chunk);
          received += chunk.length;
          onProgress?.call(received, total);
        }
      } finally {
        await file.close();
      }

      if (total != null && received != total) {
        throw HttpException('Download incompleto: $received de $total bytes.');
      }
      if (received == 0) {
        throw Exception('Arquivo vazio retornado pelo Google Drive.');
      }

      await part.rename(dest.path);
      await _deleteIfExists(meta);
      return;
    } catch (e) {
      if (!_isTransient(e)) rethrow;
      // Houve avanço: a queda não conta como falha seguida.
      final advanced = await _resumeOffset(part, meta) - startedAt;
      if (advanced >= 64 * 1024) failures = 0;
      if (++failures > maxRetries) rethrow;
      await Future<void>.delayed(retryDelay * failures);
    }
  }
}

bool _isTransient(Object e) {
  if (e is DioException) {
    final status = e.response?.statusCode;
    if (status != null) return status == 429 || status >= 500;
    return e.type != DioExceptionType.cancel &&
        e.error is! FileSystemException;
  }
  return e is HttpException || e is SocketException || e is TimeoutException;
}

Future<int> _resumeOffset(File part, File meta) async {
  final total = await _savedTotal(meta);
  if (total == null || !await part.exists()) return 0;
  final length = await part.length();
  return length < total ? length : 0;
}

Future<int?> _savedTotal(File meta) async {
  try {
    final data = jsonDecode(await meta.readAsString());
    return data is Map ? data['total'] as int? : null;
  } catch (_) {
    return null;
  }
}

Future<void> _deleteIfExists(File file) async {
  if (await file.exists()) await file.delete();
}
