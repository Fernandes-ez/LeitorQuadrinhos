import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

Future<File> _getFile(String capituloId) async {
  final dir = await getApplicationDocumentsDirectory();
  final comicsDir = Directory('${dir.path}/comics');
  if (!await comicsDir.exists()) {
    await comicsDir.create(recursive: true);
  }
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
