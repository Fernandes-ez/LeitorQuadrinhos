import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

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

Future<Uint8List?> readOfflineComic(String capituloId) async {
  final file = await _getFile(capituloId);
  if (await file.exists()) {
    return file.readAsBytes();
  }
  return null;
}

Future<void> saveOfflineComic(String capituloId, Uint8List bytes) async {
  final file = await _getFile(capituloId);
  await file.writeAsBytes(bytes, flush: true);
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
  if (await file.exists()) {
    await file.delete();
  }
}

Future<void> clearAllOfflineComics() async {
  final dir = await _getComicsDir();
  if (await dir.exists()) {
    await dir.delete(recursive: true);
  }
}
