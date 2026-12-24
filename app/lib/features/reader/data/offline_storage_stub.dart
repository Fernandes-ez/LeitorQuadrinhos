import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:dio/dio.dart';

class OfflineComicEntry {
  const OfflineComicEntry({required this.capituloId, required this.sizeBytes});
  final String capituloId;
  final int sizeBytes;
}

Future<void> downloadOfflineComic({
  required String capituloId,
  required Dio dio,
  required String url,
  required Future<Map<String, String>> Function() headers,
  void Function(int received, int? total)? onProgress,
}) async =>
    throw UnsupportedError('Sem armazenamento local nesta plataforma.');

Future<Uint8List> readOfflineComicHeader(String path) async => Uint8List(0);

({List<ArchiveFile> files, void Function() close}) openOfflineZip(
  String path,
) =>
    throw UnsupportedError('Sem armazenamento local nesta plataforma.');

Future<void> saveOfflineInfo(
  String capituloId,
  Map<String, dynamic> info,
) async {}

Future<Map<String, dynamic>?> readOfflineInfo(String capituloId) async => null;

Future<bool> hasOfflineComic(String capituloId) async => false;

Future<String?> getOfflineComicPath(String capituloId) async => null;

Future<List<OfflineComicEntry>> listOfflineComics() async => const [];

Future<void> deleteOfflineComic(String capituloId) async {}

Future<void> clearAllOfflineComics() async {}
