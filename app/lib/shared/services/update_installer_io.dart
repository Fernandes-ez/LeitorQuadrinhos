import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../../features/reader/data/resumable_download_io.dart';
import 'update_installer.dart';

UpdateInstaller? createUpdateInstaller() => ApkInstaller();

class ApkInstaller implements UpdateInstaller {
  ApkInstaller({this.baseUrl = _releases});

  // O Drive pode responder com uma página de aviso no lugar do APK; o GitHub
  // entrega sempre o arquivo.
  static const _releases =
      'https://github.com/Fernandes-ez/LeitorQuadrinhos/releases/download';
  static const _channel = MethodChannel('com.ezftech.leitor_quadrinhos/update');

  final String baseUrl;
  final _cancel = CancelToken();
  File? _apk;

  @override
  Future<void> download(
    String versao, {
    required void Function(int received, int? total) onProgress,
  }) async {
    // A mesma pasta de res/xml/update_paths.xml.
    final cache = await getTemporaryDirectory();
    final dir = await Directory('${cache.path}/updates').create();
    final name = 'AlexandriaComics-v$versao.apk';
    final apk = File('${dir.path}/$name');

    await for (final old in dir.list()) {
      if (!old.path.startsWith(apk.path)) await old.delete(recursive: true);
    }
    if (!await apk.exists()) {
      final dio = Dio(BaseOptions(connectTimeout: const Duration(seconds: 20)));
      try {
        await downloadToFile(
          dio: dio,
          url: '$baseUrl/v$versao/$name',
          headers: () async => const {},
          dest: apk,
          onProgress: onProgress,
          cancelToken: _cancel,
        );
      } finally {
        dio.close();
      }
    }
    _apk = apk;
  }

  @override
  Future<void> install() async {
    final apk = _apk!;
    try {
      await _channel.invokeMethod<void>('install', apk.path);
    } on PlatformException catch (e) {
      // Arquivo estragado: apaga, para a próxima tentativa baixar de novo.
      if (e.code == 'invalid' && await apk.exists()) await apk.delete();
      rethrow;
    }
  }

  @override
  void cancel() => _cancel.cancel();
}
