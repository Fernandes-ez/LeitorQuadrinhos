import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:leitor_quadrinhos/shared/services/cover_loader.dart';

final _image = Uint8List.fromList(List.filled(10, 1));

CoverLoader _loader({
  CoverFetch? thumbnail,
  CoverFetch? original,
  Map<String, Uint8List>? disk,
  int maxMemoryBytes = 1000,
}) {
  final cache = disk ?? {};
  return CoverLoader(
    fetchThumbnail: thumbnail ?? (_, _) async => _image,
    fetchOriginal: original ?? (_, _) async => null,
    readCache: (key) async => cache[key],
    writeCache: (key, bytes) async => cache[key] = bytes,
    maxMemoryBytes: maxMemoryBytes,
  );
}

void main() {
  test('usa a miniatura, guarda no disco e não pede de novo', () async {
    final asked = <String>[];
    final disk = <String, Uint8List>{};
    final loader = _loader(
      disk: disk,
      thumbnail: (_, id) async {
        asked.add(id);
        return _image;
      },
      original: (_, _) async => fail('não devia buscar o original'),
    );

    expect(await loader.load(CoverSource.chapter, 'a').bytes, _image);
    expect(loader.load(CoverSource.chapter, 'a').ready, _image);
    expect(asked, ['a']);
    expect(disk.keys, ['cov_a']);
  });

  test('sem miniatura, busca o original; se falhar, tenta de novo', () async {
    var attempts = 0;
    final loader = _loader(
      thumbnail: (_, _) async => null,
      original: (_, _) async => ++attempts == 1 ? null : _image,
    );

    expect(await loader.load(CoverSource.image, 'a').bytes, isNull);
    expect(await loader.load(CoverSource.image, 'a').bytes, _image);
  });

  test('capa que saiu da tela não ocupa a fila', () async {
    final asked = <String>[];
    final gate = Completer<void>();
    final loader = _loader(
      thumbnail: (_, id) async {
        asked.add(id);
        await gate.future;
        return _image;
      },
    );

    final requests = [
      for (var i = 0; i < 30; i++) loader.load(CoverSource.chapter, '$i'),
    ];
    await pumpEventQueue();
    expect(asked, hasLength(12));

    for (final r in requests.sublist(12, 29)) {
      r.cancel();
    }
    // Voltou a aparecer antes da sua vez: continua valendo.
    final again = loader.load(CoverSource.chapter, '20');
    gate.complete();

    expect(await requests.last.bytes, _image);
    expect(await again.bytes, _image);
    expect(await requests[15].bytes, isNull);
    expect(asked.sublist(12), ['20', '29']);
  });

  test('original lento não segura as miniaturas', () async {
    final loader = _loader(
      thumbnail: (_, id) async => id.startsWith('lenta') ? null : _image,
      original: (_, _) => Completer<Uint8List?>().future,
    );
    for (var i = 0; i < 40; i++) {
      loader.load(CoverSource.chapter, 'lenta$i');
    }
    expect(await loader.load(CoverSource.chapter, 'pronta').bytes, _image);
  });

  test('libera da memória as capas fora da tela', () async {
    final loader = _loader(maxMemoryBytes: 25);
    final first = loader.load(CoverSource.chapter, 'a');
    final second = loader.load(CoverSource.chapter, 'b');
    await first.bytes;
    await second.bytes;
    first.cancel();
    await loader.load(CoverSource.chapter, 'c').bytes;

    expect(loader.load(CoverSource.chapter, 'a').ready, isNull);
    expect(loader.load(CoverSource.chapter, 'b').ready, _image);
  });
}
