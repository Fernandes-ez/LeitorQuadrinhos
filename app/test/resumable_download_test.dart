import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leitor_quadrinhos/features/reader/data/resumable_download_io.dart';

void main() {
  late Directory dir;
  late HttpServer server;
  late File dest;
  late List<int> content;
  late List<String?> ranges;

  /// Quantos bytes enviar antes de derrubar cada conexão (null = até o fim).
  late List<int?> dropAfter;
  int? forcedStatus;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('download_test');
    dest = File('${dir.path}/cap.cbz');
    content = List.generate(300000, (_) => Random().nextInt(256));
    ranges = [];
    dropAfter = [];
    forcedStatus = null;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final range = req.headers.value('range');
      ranges.add(range);
      final drop = dropAfter.isEmpty ? null : dropAfter.removeAt(0);
      final res = req.response;
      if (forcedStatus != null) {
        res.statusCode = forcedStatus!;
        await res.close();
        return;
      }
      final start =
          range == null ? 0 : int.parse(range.substring(6).split('-').first);
      final body = content.sublist(start);
      if (range != null) {
        res.statusCode = 206;
        res.headers.set('content-range',
            'bytes $start-${content.length - 1}/${content.length}');
      }
      res.contentLength = body.length;
      if (drop == null) {
        res.add(body);
        await res.close();
      } else {
        final socket = await res.detachSocket();
        socket.add(body.sublist(0, drop));
        await socket.flush();
        socket.destroy();
      }
    });
  });

  tearDown(() async {
    await server.close(force: true);
    await dir.delete(recursive: true);
  });

  Future<void> run({int maxRetries = 3, void Function(int, int?)? onProgress}) =>
      downloadToFile(
        dio: Dio(),
        url: 'http://127.0.0.1:${server.port}/',
        headers: () async => {},
        dest: dest,
        maxRetries: maxRetries,
        retryDelay: Duration.zero,
        onProgress: onProgress,
      );

  test('retoma do ponto em que a conexão caiu', () async {
    dropAfter = [100000, 70000];
    final progress = <int>[];
    await run(onProgress: (r, _) => progress.add(r));
    expect(await dest.readAsBytes(), content);
    expect(ranges, [null, 'bytes=100000-', 'bytes=170000-']);
    expect(progress, orderedEquals([...progress]..sort()));
    expect(dir.listSync(), hasLength(1));
  });

  test('continua em outra chamada, e o arquivo parcial não conta como baixado',
      () async {
    dropAfter = [100000];
    await expectLater(run(maxRetries: 0), throwsA(anything));
    expect(await dest.exists(), isFalse);
    await run();
    expect(ranges.last, 'bytes=100000-');
    expect(await dest.readAsBytes(), content);
  });

  test('recomeça se o arquivo mudou no servidor', () async {
    dropAfter = [100000];
    await expectLater(run(maxRetries: 0), throwsA(anything));
    content = List.filled(250000, 7);
    await run();
    expect(ranges, [null, 'bytes=100000-', null]);
    expect(await dest.readAsBytes(), content);
  });

  test('não insiste quando o arquivo não existe', () async {
    forcedStatus = 404;
    await expectLater(run(), throwsA(isA<DioException>()));
    expect(ranges, hasLength(1));
  });

  test('cancelar interrompe sem novas tentativas', () async {
    dropAfter = [100000];
    final token = CancelToken();
    await expectLater(
      downloadToFile(
        dio: Dio(),
        url: 'http://127.0.0.1:${server.port}/',
        headers: () async => {},
        dest: dest,
        cancelToken: token,
        retryDelay: Duration.zero,
        onProgress: (_, _) => token.cancel(),
      ),
      throwsA(isA<DioException>()),
    );
    expect(ranges, hasLength(1));
    expect(await dest.exists(), isFalse);
  });
}
