import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

Directory? _cachedDir;

Future<Directory> _getCoversDir() async {
  if (_cachedDir != null) return _cachedDir!;
  final base = await getTemporaryDirectory();
  final dir = Directory('${base.path}/covers');
  if (!await dir.exists()) {
    await dir.create(recursive: true);
  }
  _cachedDir = dir;
  return dir;
}

String _sanitizeKey(String key) =>
    key.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');

Future<Uint8List?> readCachedCover(String key) async {
  try {
    final dir = await _getCoversDir();
    final file = File('${dir.path}/${_sanitizeKey(key)}');
    if (!await file.exists()) return null;
    final bytes = await file.readAsBytes();
    return bytes.isEmpty ? null : bytes;
  } catch (_) {
    return null;
  }
}

Future<void> writeCachedCover(String key, Uint8List bytes) async {
  if (bytes.isEmpty) return;
  try {
    final dir = await _getCoversDir();
    final file = File('${dir.path}/${_sanitizeKey(key)}');
    await file.writeAsBytes(bytes, flush: false);
  } catch (_) {}
}
