import 'dart:typed_data';

class OfflineComicEntry {
  const OfflineComicEntry({required this.capituloId, required this.sizeBytes});
  final String capituloId;
  final int sizeBytes;
}

Future<Uint8List?> readOfflineComic(String capituloId) async => null;

Future<void> saveOfflineComic(String capituloId, Uint8List bytes) async {}

Future<bool> hasOfflineComic(String capituloId) async => false;

Future<String?> getOfflineComicPath(String capituloId) async => null;

Future<List<OfflineComicEntry>> listOfflineComics() async => const [];

Future<void> deleteOfflineComic(String capituloId) async {}

Future<void> clearAllOfflineComics() async {}
