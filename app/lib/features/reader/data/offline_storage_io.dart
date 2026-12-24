import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';

import 'resumable_download_io.dart';

class OfflineComicEntry {
  const OfflineComicEntry({required this.capituloId, required this.sizeBytes});
  final String capituloId;
  final int sizeBytes;
}

Future<Directory> _getComicsDir() async {
  final dir = await getApplicationDocumentsDirectory();
  final comicsDir = Directory('${dir.path}/comics');
  if (!await comicsDir.exists()) {
    await comicsDir.create(recursive: true);
  }
  return comicsDir;
}

Future<File> _getFile(String capituloId) async {
  final comicsDir = await _getComicsDir();
  return File('${comicsDir.path}/$capituloId.cbz');
}

/// Baixa o capítulo direto para o armazenamento, retomando se foi interrompido.
Future<void> downloadOfflineComic({
  required String capituloId,
  required Dio dio,
  required String url,
  required Future<Map<String, String>> Function() headers,
  void Function(int received, int? total)? onProgress,
}) async {
  await downloadToFile(
    dio: dio,
    url: url,
    headers: headers,
    dest: await _getFile(capituloId),
    onProgress: onProgress,
  );
}

/// Primeiros bytes do arquivo, para identificar o formato sem carregá-lo.
Future<Uint8List> readOfflineComicHeader(String path) async {
  final file = await File(path).open();
  try {
    return await file.read(4);
  } finally {
    await file.close();
  }
}

/// Abre o ZIP lendo só o índice; cada página é lida do disco quando pedida.
({List<ArchiveFile> files, void Function() close}) openOfflineZip(String path) {
  final input = InputFileStream(path);
  try {
    final archive = ZipDecoder().decodeStream(input);
    return (files: archive.files, close: input.closeSync);
  } catch (_) {
    input.closeSync();
    rethrow;
  }
}

Future<File> _getInfoFile(String capituloId) async {
  final comicsDir = await _getComicsDir();
  return File('${comicsDir.path}/$capituloId.json');
}

/// Guarda os dados do capítulo (título, número, saga) para uso sem internet.
Future<void> saveOfflineInfo(
  String capituloId,
  Map<String, dynamic> info,
) async {
  final file = await _getInfoFile(capituloId);
  await file.writeAsString(jsonEncode(info));
}

Future<Map<String, dynamic>?> readOfflineInfo(String capituloId) async {
  try {
    final file = await _getInfoFile(capituloId);
    return Map<String, dynamic>.from(
      jsonDecode(await file.readAsString()) as Map,
    );
  } catch (_) {
    return null;
  }
}

Future<bool> hasOfflineComic(String capituloId) async {
  final file = await _getFile(capituloId);
  return file.exists();
}

Future<String?> getOfflineComicPath(String capituloId) async {
  final file = await _getFile(capituloId);
  if (await file.exists()) return file.path;
  return null;
}

Future<List<OfflineComicEntry>> listOfflineComics() async {
  final dir = await _getComicsDir();
  final entities = await dir.list().toList();
  final result = <OfflineComicEntry>[];

  for (final entity in entities) {
    if (entity is File && entity.path.endsWith('.cbz')) {
      final name = entity.uri.pathSegments.last;
      final capituloId = name.substring(0, name.length - 4);
      final stat = await entity.stat();
      result.add(
        OfflineComicEntry(capituloId: capituloId, sizeBytes: stat.size),
      );
    }
  }
  return result;
}

Future<void> deleteOfflineComic(String capituloId) async {
  final file = await _getFile(capituloId);
  final info = await _getInfoFile(capituloId);
  for (final f in [
    file,
    File('${file.path}.part'),
    File('${file.path}.part.json'),
    info,
  ]) {
    if (await f.exists()) await f.delete();
  }
}

Future<void> clearAllOfflineComics() async {
  final dir = await _getComicsDir();
  if (await dir.exists()) {
    await dir.delete(recursive: true);
  }
}
