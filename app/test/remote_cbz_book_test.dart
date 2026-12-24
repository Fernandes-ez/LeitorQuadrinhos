import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leitor_quadrinhos/features/reader/data/comic_reader_service.dart';
import 'package:leitor_quadrinhos/features/reader/data/remote_cbz_book.dart';

/// Simula o arquivo no Drive e conta o que foi pedido.
class _FakeDrive {
  _FakeDrive(this.bytes);
  Uint8List bytes;
  final requests = <(int, int)>[];
  bool online = true;

  int get downloaded =>
      requests.fold<int>(0, (sum, r) => sum + min<int>(r.$2, bytes.length - 1) - r.$1 + 1);

  Future<RangeResult> fetch(int start, int end) async {
    requests.add((start, end));
    await Future<void>.delayed(Duration.zero);
    if (!online) throw const SocketException('sem rede');
    return (
      bytes: bytes.sublist(start, min(end + 1, bytes.length)),
      total: bytes.length,
    );
  }
}

Uint8List _page(int i, int size) {
  final random = Random(i);
  return Uint8List.fromList(List.generate(size, (_) => random.nextInt(256)));
}

Uint8List _cbz(int count, int size, {bool deflate = false}) {
  final zip = Archive()..addFile(ArchiveFile.string('ComicInfo.xml', '<x/>'));
  for (var i = 0; i < count; i++) {
    final file = ArchiveFile.bytes('p${i + 1}.jpg', _page(i, size));
    file.compression =
        deflate ? CompressionType.deflate : CompressionType.none;
    zip.addFile(file);
  }
  return Uint8List.fromList(ZipEncoder().encode(zip));
}

void main() {
  Future<RemoteCbzBook> open(_FakeDrive drive, {int? expected}) =>
      RemoteCbzBook.open(
        fetch: drive.fetch,
        isPage: (n) => n.endsWith('.jpg'),
        compare: (a, b) => a.length != b.length
            ? a.length.compareTo(b.length)
            : a.compareTo(b),
        expectedBytes: expected,
      );
  Future<void> idle() =>
      Future<void>.delayed(const Duration(milliseconds: 60));

  test('abre no meio baixando só uma parte do arquivo', () async {
    final drive = _FakeDrive(_cbz(60, 300000));
    final book = await open(drive, expected: drive.bytes.length);
    expect(book.pageCount, 60);
    expect(drive.requests, hasLength(2));
    expect(await book.getPage(30), _page(30, 300000));
    await idle();
    expect(book.getCachedPage(31), _page(31, 300000));
    expect(drive.downloaded, lessThan(drive.bytes.length * 0.25));
  });

  test('ler tudo entrega as páginas certas, em poucos pedidos', () async {
    for (final deflate in [false, true]) {
      final drive = _FakeDrive(_cbz(40, 200000, deflate: deflate));
      final book = await open(drive, expected: 123456789);
      for (var i = 0; i < 40; i++) {
        expect(await book.getPage(i), _page(i, 200000), reason: 'página $i');
        await idle();
      }
      expect(drive.requests.length, lessThan(12));
      expect(drive.downloaded, lessThan(drive.bytes.length * 1.1 + 600000));
    }
  });

  test('arquivo pequeno abre com um pedido só', () async {
    final drive = _FakeDrive(_cbz(5, 20000));
    final book = await open(drive, expected: drive.bytes.length);
    expect(await book.getPage(4), _page(4, 20000));
    expect(drive.requests, hasLength(1));
  });

  test('falha de rede não trava a página: pedir de novo funciona', () async {
    final drive = _FakeDrive(_cbz(30, 300000));
    final book = await open(drive);
    drive.online = false;
    await expectLater(book.getPage(20), throwsA(isA<SocketException>()));
    drive.online = true;
    expect(await book.getPage(20), _page(20, 300000));
  });

  test('página danificada não impede de ler as outras', () async {
    // 300 KB por página: a 0 vem na abertura, a 21 vem em um lote.
    final drive = _FakeDrive(_cbz(30, 300000));
    for (final damaged in [0, 21]) {
      final name = 'p${damaged + 1}.jpg'.codeUnits;
      final at = Iterable<int>.generate(drive.bytes.length - 40).firstWhere(
        (i) =>
            drive.bytes[i] == 0x50 &&
            drive.bytes[i + 1] == 0x4b &&
            drive.bytes[i + 2] == 3 &&
            String.fromCharCodes(drive.bytes, i + 30, i + 30 + name.length) ==
                String.fromCharCodes(name),
      );
      // Mantém o "PK" inicial do arquivo, que identifica o ZIP.
      drive.bytes[at + 3] = 9;
    }
    // A primeira entrada do ZIP é o ComicInfo.xml, então o arquivo ainda abre.
    final book = await open(drive);
    await expectLater(book.getPage(0), throwsFormatException);
    expect(await book.getPage(20), _page(20, 300000));
    await idle();
    await expectLater(book.getPage(21), throwsFormatException);
    expect(await book.getPage(22), _page(22, 300000));
  });

  test('arquivo trocado no Drive durante a leitura é recusado', () async {
    final drive = _FakeDrive(_cbz(30, 300000));
    final book = await open(drive);
    drive.bytes = _cbz(30, 310000);
    await expectLater(book.getPage(20), throwsException);
  });

  test('fechar encerra pedidos em espera', () async {
    final drive = _FakeDrive(_cbz(30, 300000));
    final book = await open(drive);
    final waiting = book.getPage(20);
    book.close();
    await expectLater(waiting, throwsStateError);
  });

  test('o que não é ZIP cai para o download completo', () async {
    final pdf = _FakeDrive(Uint8List.fromList([...'%PDF-1.7'.codeUnits, 0, 0]));
    await expectLater(open(pdf), throwsA(isA<RemoteCbzUnsupported>()));
  });

  group('fetchRange', () {
    late HttpServer server;
    late List<int> statuses;
    setUp(() async {
      statuses = [];
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        final status = statuses.isEmpty ? 206 : statuses.removeAt(0);
        req.response.statusCode = status;
        if (status == 206) {
          expect(req.headers.value('range'), 'bytes=10-14');
          req.response.headers.set('content-range', 'bytes 10-14/100');
        }
        req.response.add([1, 2, 3, 4, 5]);
        await req.response.close();
      });
    });
    tearDown(() => server.close(force: true));
    Future<RangeResult> fetch() => ComicReaderService.fetchRange(
          dio: Dio(),
          url: 'http://127.0.0.1:${server.port}/',
          headers: () async => {},
          start: 10,
          end: 14,
          cancel: CancelToken(),
          retryDelay: Duration.zero,
        );

    test('insiste em erro passageiro', () async {
      statuses = [503, 500];
      final r = await fetch();
      expect(r.bytes, [1, 2, 3, 4, 5]);
      expect(r.total, 100);
    });
    test('servidor sem trechos cai para o download completo', () async {
      statuses = [200];
      await expectLater(fetch(), throwsA(isA<RemoteCbzUnsupported>()));
    });
    test('não insiste em arquivo inexistente', () async {
      statuses = [404, 206];
      await expectLater(fetch(), throwsA(isA<DioException>()));
    });
  });
}
